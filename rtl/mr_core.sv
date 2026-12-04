// MiSTeRocket - core
//
// ROCKET88 CPU, bus and MMU, system registers, interrupts, program loader,
// and the VDP, input and audio blocks. Everything runs on one 100 MHz
// clock; this module has no MiSTer framework dependencies so it can be
// simulated alone.
//
// ---------------------------------------------------------------------------
// CPU bus timing
// ---------------------------------------------------------------------------
// The CPU takes one microcode step on each clock where cpu_en is high. `cnt`
// counts clocks since the last step:
//   cnt 1 -> 2   the request (address, read, write, data) is latched, and an
//                SDRAM access starts if the controller is free; the CPU's
//                outputs have had 2 clocks to settle
//   cnt 2 -> 3   dispatch: I/O accesses happen and I/O read data is latched,
//                a VDP request is registered, a queued SDRAM access waits for
//                the controller
//   cnt 3 -> 4   the registered VDP request reaches VRAM or the palette
//   cnt 5        VDP read data is latched
//   ...          SDRAM read data arrives
//   >= 7         cpu_en rises once the data has been in for 2 clocks, so the
//                CPU sees it stable for 3
// A step is 8 clocks (12.5 MHz) for I/O, VRAM writes, SDRAM writes and steps
// with no access, 9 for a VRAM read and 11 for an SDRAM read; a refresh can
// add up to 7 more.
// Paths from the CPU's registers to the request registers, the loader's
// registers and the SDRAM controller have 2 clocks; paths from rdata, din_sd,
// the controller's read data, cpu_reset_n and cpu_irq_n to the CPU have 3;
// paths inside the CPU have 8 (see MiSTeRocket.sdc).
//
// ---------------------------------------------------------------------------
// Boot
// ---------------------------------------------------------------------------
// The CPU is held in reset until a program has been loaded. When a download
// ends, or the core is reset with a program loaded, the registers return to
// their defaults, VRAM is cleared and the palette reloaded; then the CPU is
// released. Its reset-vector fetch reads $00 $00 from $FFFE-$FFFF (the boot
// vector), so execution starts at $0000, which is the first byte of the file.

module mr_core (
	input             clk,
	input             reset,				// held high: stop the CPU; falling: restart the program

	// Program download (MiSTer ioctl)
	input             ioctl_download,
	input      [15:0] ioctl_index,
	input             ioctl_wr,
	input      [26:0] ioctl_addr,
	input       [7:0] ioctl_dout,
	output reg        ioctl_wait = 1'b0,

	// Input
	input      [31:0] joy0, joy1, joy2, joy3, joy4, joy5,
	input      [15:0] ana0, ana1, ana2, ana3, ana4, ana5,
	input      [10:0] ps2_key,

	// SDRAM controller
	input             sd_ready,
	output            sd_start,
	output            sd_we,
	output     [24:0] sd_addr,
	output      [7:0] sd_wdata,
	input       [7:0] sd_rdata,
	input      [15:0] sd_rword,			// the whole word of the last read
	input             sd_busy,
	input             sd_done,

	// Video
	output            ce_pix,
	output      [7:0] R, G, B,
	output            HSync, VSync, HBlank, VBlank,

	// Audio, 16-bit signed
	output     [15:0] audio_l,
	output     [15:0] audio_r,

	output reg        loaded = 1'b0,		// a program is in memory
	output            running,			// the CPU is running it
	output            hires					// the video is 640x480 (31 kHz)
);

// ---------------------------------------------------------------------------
// CPU
// ---------------------------------------------------------------------------
wire  [7:0] cpu_dout;
wire [15:0] cpu_a;
wire        cpu_rd, cpu_wr;
reg   [7:0] rdata = 8'h00;
reg         cpu_en = 1'b0;
reg         cpu_reset_n = 1'b0;
reg         cpu_irq_n = 1'b1;

// SDRAM read data goes to the CPU straight from the controller's capture
// register (din_sd); everything else comes through rdata
reg         din_sd = 1'b0;
wire  [7:0] cpu_din = din_sd ? sd_rdata : rdata;

Rocket88 cpu (
	.dIn(cpu_din),
	.dOut(cpu_dout),
	.readMem(cpu_rd),
	.writeMem(cpu_wr),
	.resetReq(cpu_reset_n),
	.nmiReq(1'b1),
	.irq(cpu_irq_n),
	.sysClock(clk),
	.clkEn(cpu_en),
	.extA(cpu_a)
);

// ---------------------------------------------------------------------------
// Boot control
// ---------------------------------------------------------------------------
reg        cpu_run = 1'b0;				// release the CPU from reset
reg        boot_vec = 1'b0;				// the next reads of $FFFE/$FFFF return 0
reg        sys_reset = 1'b1;				// registers to defaults
reg        vdp_init = 1'b0;
reg        booting = 1'b0;
reg  [2:0] boot_delay = 3'd0;
reg        old_reset = 1'b1;
reg        old_dl = 1'b0;
reg        por = 1'b1;					// power-on: the VDP has not been initialized
wire       vdp_init_busy;

wire       prog_dl = ioctl_download && (ioctl_index[5:0] == 6'd1);
assign     running = cpu_run;

always @(posedge clk) begin
	sys_reset <= 1'b0;
	vdp_init <= 1'b0;
	old_reset <= reset;
	old_dl <= prog_dl;

	if (prog_dl || reset) begin
		cpu_run <= 1'b0;
		booting <= 1'b0;
		if (prog_dl && !old_dl) loaded <= 1'b0;
	end
	else if ((old_dl && !prog_dl) || (old_reset && loaded)) begin
		// Download finished, or reset released: restart the program
		if (old_dl) loaded <= 1'b1;
		sys_reset <= 1'b1;
		vdp_init <= 1'b1;
		booting <= 1'b1;
		boot_delay <= 3'd0;
	end
	else if (booting) begin
		if (boot_delay != 3'd7) boot_delay <= boot_delay + 3'd1;
		else if (!vdp_init_busy && sd_ready) begin
			booting <= 1'b0;
			cpu_run <= 1'b1;
		end
	end

	// Initialize the VDP (default palette, clear VRAM) once after power-on, at
	// the end of the first reset, so the test pattern shows before a program
	// is loaded. The top level holds reset until the PLL is locked, so the
	// palette isn't written while the clock is still settling.
	if (por && !reset) begin
		por <= 1'b0;
		vdp_init <= 1'b1;
	end
end

// ---------------------------------------------------------------------------
// MMU: eight 8 KB slots, each with a 16-bit page number
// ---------------------------------------------------------------------------
reg [15:0] page [0:7];
integer    pi;

// Request latched from the CPU
reg [15:0] rq_a = 16'h0000;
reg        rq_rd = 1'b0, rq_wr = 1'b0;
reg  [7:0] rq_wd = 8'h00;

wire [15:0] rq_page = page[rq_a[15:13]];
wire        rq_io   = (rq_a[15:8] == 8'hFE);
wire        rq_sd   = !rq_io && (rq_page[15:12] == 4'h0);
wire        rq_vram = !rq_io && (rq_page[15:4] == 12'h800);
wire        rq_palp = !rq_io && (rq_page == 16'h8200);
wire        rq_bootv = boot_vec && rq_rd && (rq_a[15:1] == 15'h7FFF);
wire [24:0] rq_sd_addr = {rq_page[11:0], rq_a[12:0]};
wire [16:0] rq_vdp_addr = rq_palp ? {4'd0, rq_a[12:0]} : {rq_page[3:0], rq_a[12:0]};

// Interrupt and system state (registers described below)
reg  [4:0] irq_enable = 5'b00000;
reg        irq_frame = 1'b0, irq_raster = 1'b0;
wire       kbd_ready, pcm_irq, fm_irq;
wire [4:0] irq_status = {fm_irq, pcm_irq, irq_raster, kbd_ready, irq_frame};
reg [15:0] frame_cnt = 16'd0;
reg  [7:0] frame_hi = 8'd0;
reg [15:0] lfsr = 16'hACE1;
wire       vblank_irq, raster_irq;

// ---------------------------------------------------------------------------
// Bus sequencing
// ---------------------------------------------------------------------------
reg  [3:0] cnt = 4'd0;
reg        data_ok = 1'b0;				// this step's access is complete
reg        vdp_wait = 1'b0;
reg        sd_wait = 1'b0;				// this step waits for an SDRAM access
reg        sd_queued = 1'b0;			// CPU SDRAM access waiting for the controller
reg        rq_sd_started = 1'b0;		// this step's SDRAM access started from the CPU directly
reg        rq_acc_wait = 1'b0;			// the controller's current access ends a CPU step

wire dispatch = (cnt == 4'd2);
wire access   = rq_rd || rq_wr;
wire act      = dispatch && access && cpu_run && !rq_bootv;	// accesses with effects

wire io_we = act && rq_io && rq_wr;
wire io_rd = act && rq_io && rq_rd;

// Data from the I/O page (combinational from rq_a)
reg  [7:0] io_rdata;

// SDRAM requests. A CPU access starts straight from the CPU's outputs at
// cnt 1 (when they have settled, as the request is latched) if the controller
// is free; otherwise it is queued at dispatch and starts when the controller
// is free. The loader uses the controller while the CPU is stopped.
wire [15:0] cpu_page = page[cpu_a[15:13]];
wire        cpu_sd_direct = (cnt == 4'd1) && cpu_run && (cpu_rd || cpu_wr) &&
                            (cpu_a[15:8] != 8'hFE) && (cpu_page[15:12] == 4'h0) &&
                            !(boot_vec && cpu_rd && cpu_a[15:1] == 15'h7FFF) &&
                            !sd_busy && !sd_queued;

reg        ld_pend = 1'b0, ld_active = 1'b0;
reg [24:0] ld_addr = 25'd0;
reg  [7:0] ld_data = 8'h00;
wire       sd_queued_go = sd_queued && !sd_busy;

// SDRAM self-test: runs once after power-on, before any program is loaded.
// It writes 65536 bytes spread over the whole 32 MB (every row, bank and
// column address bit changes, and both bytes of each word it uses are written,
// with different values, so a byte write that clobbers its neighbor fails),
// then reads them back. A mismatch turns the test screen red. It stops when a download
// starts; the loader then has the controller.
reg        bist_run = 1'b0, bist_done = 1'b0, bist_fail = 1'b0;
reg        bist_rd = 1'b0;				// 0: write pass, 1: read pass
reg        bist_wait = 1'b0;			// an access is in flight
reg [16:0] bist_i = 17'd0;				// bit 16: end of the pass
wire [15:0] bist_n = bist_i[15:0];
wire [24:0] bist_addr = {bist_n[9:1], bist_n[15:1], bist_n[0]};	// n and n^1: the two bytes of one word
wire  [7:0] bist_data = bist_n[7:0] ^ bist_n[15:8] ^ 8'hA5;
wire       bist_go = bist_run && !bist_wait && !bist_i[16] && !sd_busy;

wire       ld_go = ld_pend && !sd_busy && sd_ready && !sd_wait && !cpu_sd_direct && !sd_queued && !bist_go;

// PCM sample fetches for the APU take the controller when the CPU does not
// need it: at most 8 reads per audio sample (every 2048 clocks), so a CPU
// access waits for one now and then, by up to 7 clocks. A fetch never starts
// at cnt 1, when a CPU access may start directly, so the choice does not
// depend on the CPU's outputs (which have 2 clocks to settle).
wire        pcm_req;
wire [24:0] pcm_addr;
reg         pcm_active = 1'b0;
wire        pcm_go = pcm_req && !pcm_active && cpu_run && sd_ready && !sd_busy && (cnt != 4'd1) && !sd_queued;
wire        pcm_done = pcm_active && sd_done;
always @(posedge clk) begin
	if (pcm_go) pcm_active <= 1'b1;
	else if (sd_done) pcm_active <= 1'b0;
end

assign sd_start = cpu_sd_direct || sd_queued_go || ld_go || bist_go || pcm_go;
assign sd_we    = cpu_sd_direct ? cpu_wr : sd_queued ? rq_wr : bist_go ? !bist_rd : !pcm_go;
assign sd_addr  = cpu_sd_direct ? {cpu_page[11:0], cpu_a[12:0]} : sd_queued ? rq_sd_addr : bist_go ? bist_addr : pcm_go ? pcm_addr : ld_addr;
assign sd_wdata = cpu_sd_direct ? cpu_dout : sd_queued ? rq_wd : bist_go ? bist_data : ld_data;

always @(posedge clk) begin
	if (prog_dl || loaded || reset) bist_run <= 1'b0;
	else if (!bist_run && !bist_done && !por && !vdp_init_busy && sd_ready) begin
		bist_run <= 1'b1;
		bist_rd <= 1'b0;
		bist_i <= 17'd0;
		bist_fail <= 1'b0;
	end
	else if (bist_run && bist_i[16] && !bist_wait) begin
		bist_i <= 17'd0;
		if (!bist_rd) bist_rd <= 1'b1;
		else begin
			bist_run <= 1'b0;
			bist_done <= 1'b1;
		end
	end

	if (bist_go) bist_wait <= 1'b1;
	if (bist_wait && sd_done) begin
		bist_wait <= 1'b0;
		bist_i <= bist_i + 17'd1;
		// (written as an OR so that, in simulation, unknown read data marks
		// the test as failed instead of being ignored)
		if (bist_rd) bist_fail <= bist_fail | (sd_rdata != bist_data);
	end
end

// A CPU step ends when its SDRAM access does: a read, or a queued write.
// (A write started directly is posted: its step does not wait for it.)
wire sd_step_done = sd_done && rq_acc_wait && sd_wait;

// VDP memory requests. The request is decoded at dispatch and registered, so
// the VDP sees it one clock later: the page lookup and region decode then
// don't share a clock with the VRAM's write-enable decode.
wire        vdp_req = act && (rq_vram || rq_palp);
wire  [7:0] vdp_mem_rdata;
reg         vq_req = 1'b0, vq_pal = 1'b0, vq_we = 1'b0;
reg  [16:0] vq_addr = 17'd0;
reg   [7:0] vq_wd = 8'h00;

always @(posedge clk) begin
	vq_req  <= vdp_req;
	vq_pal  <= rq_palp;
	vq_addr <= rq_vdp_addr;
	vq_we   <= rq_wr;
	vq_wd   <= rq_wd;
end

always @(posedge clk) begin
	cpu_en <= 1'b0;
	if (cpu_en) cnt <= 4'd0;
	else if (cnt != 4'd15) cnt <= cnt + 4'd1;

	if (cnt == 4'd1) begin
		rq_a <= cpu_a;
		rq_rd <= cpu_rd;
		rq_wr <= cpu_wr;
		rq_wd <= cpu_dout;
		rq_sd_started <= cpu_sd_direct;
	end

	if (sd_start) rq_acc_wait <= (cpu_sd_direct && cpu_rd) || sd_queued_go;

	if (dispatch) begin
		cpu_reset_n <= cpu_run;
		cpu_irq_n <= ~|(irq_status & irq_enable);
		din_sd <= 1'b0;

		if (!access) data_ok <= 1'b1;
		else if (!cpu_run || rq_bootv) begin
			// Stopped: no effects. The reset vector reads as the boot vector.
			rdata <= ((rq_a[15:1] == 15'h7FFF) && (rq_bootv || !cpu_run)) ? 8'h00 : 8'hFF;
			data_ok <= 1'b1;
			if (rq_bootv && rq_a[0]) boot_vec <= 1'b0;
		end
		else if (rq_io) begin
			if (rq_rd) rdata <= io_rdata;
			data_ok <= 1'b1;
		end
		else if (rq_sd) begin
			if (rq_rd) din_sd <= 1'b1;
			if (!rq_sd_started) begin
				sd_queued <= 1'b1;
				sd_wait <= 1'b1;
			end
			else if (rq_rd) sd_wait <= 1'b1;
			else data_ok <= 1'b1;			// posted write
		end
		else if (rq_vram || rq_palp) vdp_wait <= 1'b1;
		else begin
			if (rq_rd) rdata <= 8'hFF;			// open bus
			data_ok <= 1'b1;
		end
	end

	if (sd_queued_go) sd_queued <= 1'b0;
	if (sd_step_done) sd_wait <= 1'b0;

	if (vdp_wait && cnt == 4'd5 && rq_rd) rdata <= vdp_mem_rdata;
	if (vdp_wait && cnt == 4'd6) begin
		vdp_wait <= 1'b0;
		data_ok <= 1'b1;
	end

	// The step ends once its access is complete: cpu_en rises on the clock
	// after data_ok does. Read data is stable for at least 3 clocks before the
	// CPU's edge: rdata from I/O changes at dispatch and from the VDP at cnt 5
	// (data_ok at 6, cpu_en at 8); SDRAM read data is in the controller's
	// register from the clock done rises (data_ok the clock after done, then
	// cpu_en). The CPU's path from its data input to its flags needs the time.
	if (data_ok && cnt >= 4'd6 && !cpu_en) begin
		cpu_en <= 1'b1;
		data_ok <= 1'b0;
	end
	else if (sd_step_done) data_ok <= 1'b1;

	if (!cpu_run) boot_vec <= 1'b1;
end

// ---------------------------------------------------------------------------
// Program loader: each byte of the file goes to SDRAM at its file offset
// ---------------------------------------------------------------------------
reg [24:0] load_size = 25'd0;

always @(posedge clk) begin
	if (prog_dl && ioctl_wr) begin
		if (ioctl_addr[26:25] == 2'b00) begin
			ld_pend <= 1'b1;
			ld_addr <= ioctl_addr[24:0];
			ld_data <= ioctl_dout;
			ioctl_wait <= 1'b1;
			load_size <= ioctl_addr[24:0] + 25'd1;
		end
	end
	if (prog_dl && !old_dl) load_size <= 25'd0;

	if (ld_go) begin
		ld_pend <= 1'b0;
		ld_active <= 1'b1;
	end
	if (ld_active && sd_done) begin
		ld_active <= 1'b0;
		ioctl_wait <= 1'b0;
	end
end

// ---------------------------------------------------------------------------
// System registers ($FE10-$FE1F) and interrupts
// ---------------------------------------------------------------------------
//   $FE10 SYS_ID      $52 ('R')
//   $FE11 SYS_VER     core version
//   $FE12 FRAME_L     frame counter low byte; reading it latches FRAME_H
//   $FE13 FRAME_H     frame counter high byte, as latched
//   $FE14 RANDOM      free-running pseudo-random byte
//   $FE15-$FE17       LOAD_SIZE, size of the loaded file in bytes (24 bits)
//   $FE18 IRQ_STATUS  bit 0 frame, bit 2 raster line (write 1 to clear);
//                     bit 1 keyboard data, bit 3 PCM end, bit 4 FM timer
//                     (cleared at their sources)
//   $FE19 IRQ_ENABLE  the same bits; IRQ is requested while (STATUS & ENABLE) != 0
localparam [7:0] SYS_ID  = 8'h52;
localparam [7:0] SYS_VER = 8'h01;


always @(posedge clk) begin
	lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};

	if (sys_reset) begin
		for (pi = 0; pi < 8; pi = pi + 1) page[pi] <= 16'(pi);
		irq_enable <= 5'b00000;
		irq_frame <= 1'b0;
		irq_raster <= 1'b0;
		frame_cnt <= 16'd0;
		frame_hi <= 8'd0;
	end
	else begin
		if (vblank_irq) begin
			irq_frame <= 1'b1;
			frame_cnt <= frame_cnt + 16'd1;
		end
		if (raster_irq) irq_raster <= 1'b1;
		if (io_we && rq_a[7:4] == 4'h0) begin
			if (rq_a[0]) page[rq_a[3:1]][15:8] <= rq_wd;
			else page[rq_a[3:1]][7:0] <= rq_wd;
		end
		if (io_we && rq_a[7:0] == 8'h18 && rq_wd[0]) irq_frame <= 1'b0;
		if (io_we && rq_a[7:0] == 8'h18 && rq_wd[2]) irq_raster <= 1'b0;
		if (io_we && rq_a[7:0] == 8'h19) irq_enable <= rq_wd[4:0];
		if (io_rd && rq_a[7:0] == 8'h12) frame_hi <= frame_cnt[15:8];
	end
end

wire [7:0] vdp_reg_rdata, in_reg_rdata, apu_reg_rdata;
wire [15:0] io_page = page[rq_a[3:1]];

always @(*) begin
	casez (rq_a[7:0])
		8'b0000_????: io_rdata = rq_a[0] ? io_page[15:8] : io_page[7:0];
		8'h10: io_rdata = SYS_ID;
		8'h11: io_rdata = SYS_VER;
		8'h12: io_rdata = frame_cnt[7:0];
		8'h13: io_rdata = frame_hi;
		8'h14: io_rdata = lfsr[7:0];
		8'h15: io_rdata = load_size[7:0];
		8'h16: io_rdata = load_size[15:8];
		8'h17: io_rdata = load_size[23:16];
		8'h18: io_rdata = {3'd0, irq_status};
		8'h19: io_rdata = {3'd0, irq_enable};
		8'b01??_????: io_rdata = vdp_reg_rdata;
		8'b10??_????: io_rdata = apu_reg_rdata;
		8'b11??_????: io_rdata = in_reg_rdata;
		default: io_rdata = 8'h00;
	endcase
end

// ---------------------------------------------------------------------------
// VDP ($FE40-$FE7F) and input ($FEC0-$FEFF)
// ---------------------------------------------------------------------------
mr_vdp vdp (
	.clk(clk),
	.reset(sys_reset),
	.init(vdp_init),
	.init_busy(vdp_init_busy),
	.test_mode(cpu_run ? 2'd0 : loaded ? 2'd2 : bist_fail ? 2'd3 : 2'd1),

	.mem_req(vq_req),
	.mem_pal(vq_pal),
	.mem_addr(vq_addr),
	.mem_we(vq_we),
	.mem_wdata(vq_wd),
	.mem_rdata(vdp_mem_rdata),

	.reg_addr(rq_a[5:0]),
	.reg_we(io_we && rq_a[7:6] == 2'b01),
	.reg_wdata(rq_wd),
	.reg_rdata(vdp_reg_rdata),

	.vblank_irq(vblank_irq),
	.raster_irq(raster_irq),
	.hires(hires),

	.ce_pix(ce_pix),
	.R(R), .G(G), .B(B),
	.HSync(HSync), .VSync(VSync), .HBlank(HBlank), .VBlank(VBlank)
);

mr_input input_regs (
	.clk(clk),
	.reset(sys_reset),
	.joy0(joy0), .joy1(joy1), .joy2(joy2), .joy3(joy3), .joy4(joy4), .joy5(joy5),
	.ana0(ana0), .ana1(ana1), .ana2(ana2), .ana3(ana3), .ana4(ana4), .ana5(ana5),
	.ps2_key(ps2_key),
	.reg_addr(rq_a[5:0]),
	.reg_we(io_we && rq_a[7:6] == 2'b11),
	.reg_rd(io_rd && rq_a[7:6] == 2'b11),
	.reg_wdata(rq_wd),
	.reg_rdata(in_reg_rdata),
	.kbd_ready(kbd_ready)
);

// ---------------------------------------------------------------------------
// APU ($FE80-$FEBF)
// ---------------------------------------------------------------------------
mr_apu apu (
	.clk(clk),
	.reset(sys_reset),
	.run(cpu_run),
	.reg_addr(rq_a[5:0]),
	.reg_we(io_we && rq_a[7:6] == 2'b10),
	.reg_wdata(rq_wd),
	.reg_rdata(apu_reg_rdata),
	.pcm_req(pcm_req),
	.pcm_addr(pcm_addr),
	.pcm_ack(pcm_go),
	.pcm_done(pcm_done),
	.pcm_word(sd_rword),
	.pcm_irq(pcm_irq),
	.fm_irq(fm_irq),
	.audio_l(audio_l),
	.audio_r(audio_r)
);

endmodule
