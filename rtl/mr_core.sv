// MiSTeRocket - core
//
// ROCKET88 CPU, bus and MMU, system registers, interrupts, the NMI timer,
// program loader, and the VDP, input, audio, DMA, Save RAM and data disk blocks. Everything runs on one 100 MHz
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
	input      [24:0] ps2_mouse,
	input      [15:0] ps2_mouse_ext,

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

	// Save file (hps_io SD image 0)
	input             img_mounted,
	input             img_readonly,
	input      [63:0] img_size,
	output     [31:0] sd_lba,
	output            sd_rd,
	output            sd_wr,
	input             sd_ack,
	input       [8:0] sd_buff_addr,		// (shared with the data disk)
	input       [7:0] sd_buff_dout,
	output      [7:0] sd_buff_din,
	input             sd_buff_wr,
	output            saving,				// Save RAM is being written to the SD card

	// Data disk (hps_io SD image 1); img_readonly and img_size are shared
	input             disk_mounted,
	output     [31:0] disk_lba,
	output            disk_rd,
	output            disk_wr,
	input             disk_ack,
	output      [7:0] disk_buff_din,
	output            disk_active,			// a data disk transfer is running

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
reg         cpu_nmi_n = 1'b1;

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
	.nmiReq(cpu_nmi_n),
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
wire       save_busy;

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
		else if (!vdp_init_busy && sd_ready && !save_busy) begin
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
wire        rq_vram = !rq_io && (rq_page[15:5] == 11'h400);	// pages $8000-$801F
wire        rq_palp = !rq_io && (rq_page[15:1] == 15'h4100);	// pages $8200-$8201
wire        rq_save = !rq_io && (rq_page[15:2] == 14'h2040);	// pages $8100-$8103
wire        rq_disk = !rq_io && (rq_page[15:1] == 15'h4180);	// pages $8300-$8301
wire        rq_bootv = boot_vec && rq_rd && (rq_a[15:1] == 15'h7FFF);
wire [24:0] rq_sd_addr = {rq_page[11:0], rq_a[12:0]};
wire [17:0] rq_vdp_addr = (rq_palp || rq_disk) ? {4'd0, rq_page[0], rq_a[12:0]} : rq_save ? {3'd0, rq_page[1:0], rq_a[12:0]} : {rq_page[4:0], rq_a[12:0]};

// Interrupt and system state (registers described below)
reg  [7:0] irq_enable = 8'h00;
reg        irq_frame = 1'b0, irq_raster = 1'b0, irq_dma0 = 1'b0, irq_dma1 = 1'b0, irq_disk = 1'b0;
wire       kbd_ready, pcm_irq, fm_irq;
wire [7:0] irq_status = {irq_disk, irq_dma1, irq_dma0, fm_irq, pcm_irq, irq_raster, kbd_ready, irq_frame};
reg        nmi_pend = 1'b0;				// the NMI timer has fired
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

// DMA takes the controller the same way, after PCM, one access at a time;
// the two channels take turns. While DMA runs, the CPU's SDRAM accesses often
// wait for one of its accesses to end.
wire        d0_sd_req, d0_sd_we, d1_sd_req, d1_sd_we;
wire [24:0] d0_sd_addr, d1_sd_addr;
wire  [7:0] d0_sd_wdata, d1_sd_wdata;
reg         dma_active = 1'b0;
reg         dma_owner = 1'b0;			// the channel whose access is in flight
reg         sd_rr = 1'b0;				// channel 1 went last
wire        dsd_1 = d1_sd_req && (!d0_sd_req || !sd_rr);	// channel 1's turn
wire        dma_go = (d0_sd_req || d1_sd_req) && !dma_active && !pcm_req && cpu_run && sd_ready && !sd_busy && (cnt != 4'd1) && !sd_queued;
wire        d0_go = dma_go && !dsd_1;
wire        d1_go = dma_go && dsd_1;
wire        d0_sd_done = dma_active && !dma_owner && sd_done;
wire        d1_sd_done = dma_active && dma_owner && sd_done;
wire        dma_sd_we    = dsd_1 ? d1_sd_we : d0_sd_we;
wire [24:0] dma_sd_addr  = dsd_1 ? d1_sd_addr : d0_sd_addr;
wire  [7:0] dma_sd_wdata = dsd_1 ? d1_sd_wdata : d0_sd_wdata;
always @(posedge clk) begin
	if (dma_go) begin
		dma_active <= 1'b1;
		dma_owner <= dsd_1;
		sd_rr <= dsd_1;
	end
	else if (sd_done) dma_active <= 1'b0;
end

assign sd_start = cpu_sd_direct || sd_queued_go || ld_go || bist_go || pcm_go || dma_go;
assign sd_we    = cpu_sd_direct ? cpu_wr : sd_queued ? rq_wr : bist_go ? !bist_rd : pcm_go ? 1'b0 : dma_go ? dma_sd_we : 1'b1;
assign sd_addr  = cpu_sd_direct ? {cpu_page[11:0], cpu_a[12:0]} : sd_queued ? rq_sd_addr : bist_go ? bist_addr : pcm_go ? pcm_addr : dma_go ? dma_sd_addr : ld_addr;
assign sd_wdata = cpu_sd_direct ? cpu_dout : sd_queued ? rq_wd : bist_go ? bist_data : dma_go ? dma_sd_wdata : ld_data;

always @(posedge clk) begin
	// (old_dl covers the clock where a download has just ended but loaded
	// isn't set yet: starting then would overwrite the program's first byte)
	if (prog_dl || old_dl || loaded || reset) bist_run <= 1'b0;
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

// Local memory requests: VRAM, the sprite table and palette, Save RAM and the
// disk buffer.
// The request is decoded at dispatch and registered, so the memory sees it
// one clock later (cnt 3): the page lookup and region decode then don't share
// a clock with the RAMs' write-enable decode. Read data is back two clocks
// after that. DMA uses the same port on any clock the CPU doesn't, the two
// channels taking turns.
wire        vdp_req = act && (rq_vram || rq_palp || rq_save || rq_disk);
wire  [7:0] vdp_mem_rdata, save_rdata, disk_rdata;
reg         vq_req = 1'b0, vq_pal = 1'b0, vq_save = 1'b0, vq_disk = 1'b0, vq_we = 1'b0;
reg  [17:0] vq_addr = 18'd0;
reg   [7:0] vq_wd = 8'h00;

always @(posedge clk) begin
	vq_req  <= vdp_req;
	vq_pal  <= rq_palp;
	vq_save <= rq_save;
	vq_disk <= rq_disk;
	vq_addr <= rq_vdp_addr;
	vq_we   <= rq_wr;
	vq_wd   <= rq_wd;
end

// Targets: 0 VRAM, 1 sprite table and palette, 2 Save RAM, 3 disk buffer
wire        d0_l_req, d0_l_we, d1_l_req, d1_l_we;
wire  [1:0] d0_l_tgt, d1_l_tgt;
wire [17:0] d0_l_addr, d1_l_addr;
wire  [7:0] d0_l_wdata, d1_l_wdata;
reg         l_rr = 1'b0;				// channel 1 went last
wire        dl_1 = d1_l_req && (!d0_l_req || !l_rr);	// channel 1's turn
wire        dl_grant = (d0_l_req || d1_l_req) && !vq_req;
wire        d0_l_grant = dl_grant && !dl_1;
wire        d1_l_grant = dl_grant && dl_1;
wire  [1:0] dl_tgt   = dl_1 ? d1_l_tgt : d0_l_tgt;
wire [17:0] dl_addr  = dl_1 ? d1_l_addr : d0_l_addr;
wire        dl_we    = dl_1 ? d1_l_we : d0_l_we;
wire  [7:0] dl_wdata = dl_1 ? d1_l_wdata : d0_l_wdata;

// Read data comes back two clocks after a grant; the target of each grant is
// carried along with it, so data for back-to-back grants (one from each
// channel) comes from the right memory
reg   [1:0] dl_sel1 = 2'd0, dl_sel2 = 2'd0;
always @(posedge clk) begin
	if (dl_grant) begin
		dl_sel1 <= dl_tgt;
		l_rr <= dl_1;
	end
	dl_sel2 <= dl_sel1;
end
wire  [7:0] dma_l_rdata = (dl_sel2 == 2'd2) ? save_rdata : (dl_sel2 == 2'd3) ? disk_rdata : vdp_mem_rdata;

wire        lm_req  = vq_req ? (!vq_save && !vq_disk) : (dl_grant && !dl_tgt[1]);	// to the VDP
wire        lm_pal  = vq_req ? vq_pal : (dl_tgt == 2'd1);
wire [17:0] lm_addr = vq_req ? vq_addr : dl_addr;
wire        lm_we   = vq_req ? vq_we : dl_we;
wire  [7:0] lm_wd   = vq_req ? vq_wd : dl_wdata;
wire        save_we = vq_req ? (vq_save && vq_we) : (dl_grant && dl_tgt == 2'd2 && dl_we);
wire        disk_we = vq_req ? (vq_disk && vq_we) : (dl_grant && dl_tgt == 2'd3 && dl_we);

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
		// NMI: low for one step per expiry, and never while the CPU is stopped.
		// The CPU keeps an NMI it sees while held in reset, and its reset doesn't
		// clear it, so a timer still running from the last program (it stops only
		// when a download ends) would otherwise send the new program to the old
		// one's NMI vector as it starts.
		cpu_nmi_n <= !(cpu_run && nmi_pend && cpu_nmi_n);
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
		else if (rq_vram || rq_palp || rq_save || rq_disk) vdp_wait <= 1'b1;
		else begin
			if (rq_rd) rdata <= 8'hFF;			// open bus
			data_ok <= 1'b1;
		end
	end

	if (sd_queued_go) sd_queued <= 1'b0;
	if (sd_step_done) sd_wait <= 1'b0;

	if (vdp_wait && cnt == 4'd5 && rq_rd) rdata <= rq_save ? save_rdata : rq_disk ? disk_rdata : vdp_mem_rdata;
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
//   $FE18 IRQ_STATUS  bit 0 frame, bit 2 raster line, bit 5 DMA 0 done, bit 6
//                     DMA 1 done, bit 7 disk command done (write 1 to clear);
//                     bit 1 keyboard data, bit 3 PCM end, bit 4 FM timer
//                     (cleared at their sources)
//   $FE19 IRQ_ENABLE  the same bits; IRQ is requested while (STATUS & ENABLE) != 0
//   $FE1A NMI_CTRL    bit 0: run the NMI timer (writing 1 when stopped starts a
//                     new period)
//   $FE1B-$FE1D       NMI_PERIOD, in microseconds (24 bits; 0 acts as 1)
localparam [7:0] SYS_ID  = 8'h52;
localparam [7:0] SYS_VER = 8'h03;	// 3: 256 KB of VRAM; 2: two DMA channels, 512 sprites, the data disk

reg        nmi_run = 1'b0;
reg [23:0] nmi_period = 24'd0, nmi_cnt = 24'd0;
reg  [6:0] nmi_us = 7'd0;				// clocks into the current microsecond
wire       dma0_done, dma1_done, disk_done;


always @(posedge clk) begin
	lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};

	if (sys_reset) begin
		for (pi = 0; pi < 8; pi = pi + 1) page[pi] <= 16'(pi);
		irq_enable <= 8'h00;
		irq_frame <= 1'b0;
		irq_raster <= 1'b0;
		irq_dma0 <= 1'b0;
		irq_dma1 <= 1'b0;
		irq_disk <= 1'b0;
		frame_cnt <= 16'd0;
		frame_hi <= 8'd0;
		nmi_run <= 1'b0;
		nmi_period <= 24'd0;
		nmi_pend <= 1'b0;
	end
	else begin
		// NMI timer: count microseconds; at the end of each period, NMI (the
		// bus pulls the CPU's NMI input low for one step at the next dispatch)
		if (dispatch && nmi_pend && cpu_nmi_n) nmi_pend <= 1'b0;
		if (nmi_run) begin
			if (nmi_us != 7'd99) nmi_us <= nmi_us + 7'd1;
			else begin
				nmi_us <= 7'd0;
				if (nmi_cnt > 24'd1) nmi_cnt <= nmi_cnt - 24'd1;
				else begin
					nmi_cnt <= nmi_period;
					nmi_pend <= 1'b1;
				end
			end
		end
		if (io_we && rq_a[7:0] == 8'h1A) begin
			nmi_run <= rq_wd[0];
			if (rq_wd[0] && !nmi_run) begin
				nmi_us <= 7'd0;
				nmi_cnt <= nmi_period;
			end
		end
		if (io_we && rq_a[7:0] == 8'h1B) nmi_period[7:0] <= rq_wd;
		if (io_we && rq_a[7:0] == 8'h1C) nmi_period[15:8] <= rq_wd;
		if (io_we && rq_a[7:0] == 8'h1D) nmi_period[23:16] <= rq_wd;

		if (dma0_done) irq_dma0 <= 1'b1;
		if (dma1_done) irq_dma1 <= 1'b1;
		if (disk_done) irq_disk <= 1'b1;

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
		if (io_we && rq_a[7:0] == 8'h18 && rq_wd[5]) irq_dma0 <= 1'b0;
		if (io_we && rq_a[7:0] == 8'h18 && rq_wd[6]) irq_dma1 <= 1'b0;
		if (io_we && rq_a[7:0] == 8'h18 && rq_wd[7]) irq_disk <= 1'b0;
		if (io_we && rq_a[7:0] == 8'h19) irq_enable <= rq_wd;
		if (io_rd && rq_a[7:0] == 8'h12) frame_hi <= frame_cnt[15:8];
	end
end

wire [7:0] vdp_reg_rdata, in_reg_rdata, apu_reg_rdata, dma0_reg_rdata, dma1_reg_rdata, disk_reg_rdata;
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
		8'h18: io_rdata = irq_status;
		8'h19: io_rdata = irq_enable;
		8'h1A: io_rdata = {7'd0, nmi_run};
		8'h1B: io_rdata = nmi_period[7:0];
		8'h1C: io_rdata = nmi_period[15:8];
		8'h1D: io_rdata = nmi_period[23:16];
		8'b001?_????: io_rdata = dma0_reg_rdata;
		8'b01??_????: io_rdata = vdp_reg_rdata;
		8'b100?_????: io_rdata = apu_reg_rdata;
		8'b101?_????: io_rdata = dma1_reg_rdata;
		8'b110?_????: io_rdata = in_reg_rdata;
		8'b1110_????: io_rdata = disk_reg_rdata;
		default: io_rdata = 8'h00;
	endcase
end

// ---------------------------------------------------------------------------
// VDP ($FE40-$FE7F) and input ($FEC0-$FEDF)
// ---------------------------------------------------------------------------
mr_vdp vdp (
	.clk(clk),
	.reset(sys_reset),
	.init(vdp_init),
	.init_busy(vdp_init_busy),
	.test_mode(cpu_run ? 2'd0 : loaded ? 2'd2 : bist_fail ? 2'd3 : 2'd1),

	.mem_req(lm_req),
	.mem_pal(lm_pal),
	.mem_addr(lm_addr),
	.mem_we(lm_we),
	.mem_wdata(lm_wd),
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
	.ps2_mouse(ps2_mouse),
	.ps2_mouse_ext(ps2_mouse_ext),
	.reg_addr(rq_a[5:0]),
	.reg_we(io_we && rq_a[7:6] == 2'b11),
	.reg_rd(io_rd && rq_a[7:6] == 2'b11),
	.reg_wdata(rq_wd),
	.reg_rdata(in_reg_rdata),
	.kbd_ready(kbd_ready)
);

// ---------------------------------------------------------------------------
// APU ($FE80-$FE9F)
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

// ---------------------------------------------------------------------------
// DMA channels 0 ($FE20-$FE3F) and 1 ($FEA0-$FEBF), Save RAM, and the data
// disk ($FEE0-$FEEF)
// ---------------------------------------------------------------------------
mr_dma dma0 (
	.clk(clk),
	.reset(sys_reset),
	.run(cpu_run),
	.vblank(vblank_irq),
	.reg_addr(rq_a[4:0]),
	.reg_we(io_we && rq_a[7:5] == 3'b001),
	.reg_wdata(rq_wd),
	.reg_rdata(dma0_reg_rdata),
	.sd_req(d0_sd_req),
	.sd_we(d0_sd_we),
	.sd_addr(d0_sd_addr),
	.sd_wdata(d0_sd_wdata),
	.sd_ack(d0_go),
	.sd_done(d0_sd_done),
	.sd_rdata(sd_rdata),
	.l_req(d0_l_req),
	.l_tgt(d0_l_tgt),
	.l_addr(d0_l_addr),
	.l_we(d0_l_we),
	.l_wdata(d0_l_wdata),
	.l_grant(d0_l_grant),
	.l_rdata(dma_l_rdata),
	.done(dma0_done)
);

mr_dma dma1 (
	.clk(clk),
	.reset(sys_reset),
	.run(cpu_run),
	.vblank(vblank_irq),
	.reg_addr(rq_a[4:0]),
	.reg_we(io_we && rq_a[7:5] == 3'b101),
	.reg_wdata(rq_wd),
	.reg_rdata(dma1_reg_rdata),
	.sd_req(d1_sd_req),
	.sd_we(d1_sd_we),
	.sd_addr(d1_sd_addr),
	.sd_wdata(d1_sd_wdata),
	.sd_ack(d1_go),
	.sd_done(d1_sd_done),
	.sd_rdata(sd_rdata),
	.l_req(d1_l_req),
	.l_tgt(d1_l_tgt),
	.l_addr(d1_l_addr),
	.l_we(d1_l_we),
	.l_wdata(d1_l_wdata),
	.l_grant(d1_l_grant),
	.l_rdata(dma_l_rdata),
	.done(dma1_done)
);

mr_save save (
	.clk(clk),
	.prog_dl(prog_dl),
	.dl_end(old_dl && !prog_dl),
	.a_addr(lm_addr[14:0]),
	.a_we(save_we),
	.a_wdata(lm_wd),
	.a_rdata(save_rdata),
	.busy(save_busy),
	.saving(saving),
	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(sd_lba),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr)
);

mr_disk disk (
	.clk(clk),
	.reset(sys_reset),
	.run(cpu_run),
	.reg_addr(rq_a[3:0]),
	.reg_we(io_we && rq_a[7:4] == 4'hE),
	.reg_wdata(rq_wd),
	.reg_rdata(disk_reg_rdata),
	.a_addr(lm_addr[13:0]),
	.a_we(disk_we),
	.a_wdata(lm_wd),
	.a_rdata(disk_rdata),
	.done(disk_done),
	.active(disk_active),
	.img_mounted(disk_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(disk_lba),
	.sd_rd(disk_rd),
	.sd_wr(disk_wr),
	.sd_ack(disk_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(disk_buff_din),
	.sd_buff_wr(sd_buff_wr)
);

endmodule
