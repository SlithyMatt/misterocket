// MiSTeRocket - simulation harness shared by the testbenches
//
// mr_core with the SDRAM controller and the checking SDRAM model, plus:
//   - download(size): sends file[0..size-1] the way hps_io does
//   - frame capture: `last` holds the most recent complete frame, `frames`
//     counts them, wait_frames(n) waits for n more, save_ppm writes `last`
//   - a CPU step monitor: step lengths, and a check that the CPU's inputs are
//     stable for 3 clocks before each step (the multicycle constraints)
//   - check() and report(), which adds the timing and SDRAM checks
//   - a save file: with sav_mount set, download() mounts it (as MiSTer does
//     for "FS" entries), and the core's SD reads and writes go to sav[], of
//     sav_size bytes (0: a new, empty file); sav_wr_blocks counts writes
//   - a data disk: mount_disk(size, ro) mounts dsk[] (up to 256 KB) as SD
//     image 1; the core's reads and writes go to it, and dsk_rd_blocks and
//     dsk_wr_blocks count them
// A testbench instantiates it as `h` and drives reset, joy0, ps2_key and
// ps2_mouse.

`timescale 1ns/1ps

module harness;

reg clk = 1'b0;
always #5 clk = ~clk;			// 100 MHz

// ---------------------------------------------------------------------------
// DUT
// ---------------------------------------------------------------------------
reg         reset = 1'b1;
reg         ioctl_download = 1'b0;
reg  [15:0] ioctl_index = 16'd0;
reg         ioctl_wr = 1'b0;
reg  [26:0] ioctl_addr = 27'd0;
reg   [7:0] ioctl_dout = 8'h00;
wire        ioctl_wait;
reg  [31:0] joy0 = 32'd0;
reg  [10:0] ps2_key = 11'd0;
reg  [24:0] ps2_mouse = 25'd0;
reg  [15:0] ps2_mouse_ext = 16'd0;

// Save file
reg         sav_mount = 1'b0;
integer     sav_size = 0;
integer     sav_wr_blocks = 0, sav_rd_blocks = 0;
reg   [7:0] sav [0:32767];
reg         img_mounted = 1'b0;
reg         img_readonly = 1'b0;
reg  [63:0] img_size = 64'd0;
wire [31:0] ss_lba;
wire        ss_rd, ss_wr;
reg         ss_ack = 1'b0;

// Data disk
reg   [7:0] dsk [0:262143];
integer     dsk_size = 0;
integer     dsk_wr_blocks = 0, dsk_rd_blocks = 0;
reg         dsk_mounted = 1'b0;
wire [31:0] dk_lba;
wire        dk_rd, dk_wr;
reg         dk_ack = 1'b0;
wire  [7:0] dk_buff_din;
wire        disk_active;
reg   [8:0] ss_buff_addr = 9'd0;
reg   [7:0] ss_buff_dout = 8'd0;
wire  [7:0] ss_buff_din;
reg         ss_buff_wr = 1'b0;
wire        saving;

wire        sd_ready, sd_start, sd_we, sd_busy, sd_done;
wire [24:0] sd_addr;
wire  [7:0] sd_wdata, sd_rdata;
wire [15:0] sd_rword;
wire [15:0] audio_l, audio_r;

wire        ce_pix, HSync, VSync, HBlank, VBlank;
wire  [7:0] R, G, B;
wire        loaded, running, hires;

mr_core dut (
	.clk(clk),
	.reset(reset),
	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),
	.joy0(joy0), .joy1(32'd0), .joy2(32'd0), .joy3(32'd0), .joy4(32'd0), .joy5(32'd0),
	.ana0(16'd0), .ana1(16'd0), .ana2(16'd0), .ana3(16'd0), .ana4(16'd0), .ana5(16'd0),
	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),
	.ps2_mouse_ext(ps2_mouse_ext),
	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(ss_lba),
	.sd_rd(ss_rd),
	.sd_wr(ss_wr),
	.sd_ack(ss_ack),
	.sd_buff_addr(ss_buff_addr),
	.sd_buff_dout(ss_buff_dout),
	.sd_buff_din(ss_buff_din),
	.sd_buff_wr(ss_buff_wr),
	.saving(saving),
	.disk_mounted(dsk_mounted),
	.disk_lba(dk_lba),
	.disk_rd(dk_rd),
	.disk_wr(dk_wr),
	.disk_ack(dk_ack),
	.disk_buff_din(dk_buff_din),
	.disk_active(disk_active),
	.sd_ready(sd_ready),
	.sd_start(sd_start),
	.sd_we(sd_we),
	.sd_addr(sd_addr),
	.sd_wdata(sd_wdata),
	.sd_rdata(sd_rdata),
	.sd_rword(sd_rword),
	.sd_busy(sd_busy),
	.sd_done(sd_done),
	.ce_pix(ce_pix),
	.R(R), .G(G), .B(B),
	.HSync(HSync), .VSync(VSync), .HBlank(HBlank), .VBlank(VBlank),
	.audio_l(audio_l),
	.audio_r(audio_r),
	.loaded(loaded),
	.running(running),
	.hires(hires)
);

wire        SDRAM_CLK, SDRAM_CKE, SDRAM_nCS, SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE;
wire        SDRAM_DQML, SDRAM_DQMH;
wire [12:0] SDRAM_A;
wire  [1:0] SDRAM_BA;
wire [15:0] SDRAM_DQ;

mr_sdram #(.INIT_WAIT(15'd500)) sdram (
	.clk(clk),
	.reset(1'b0),
	.ready(sd_ready),
	.start(sd_start),
	.we(sd_we),
	.addr(sd_addr),
	.wdata(sd_wdata),
	.rdata(sd_rdata),
	.rword(sd_rword),
	.busy(sd_busy),
	.done(sd_done),
	.SDRAM_CLK(SDRAM_CLK),
	.SDRAM_CKE(SDRAM_CKE),
	.SDRAM_A(SDRAM_A),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_nWE(SDRAM_nWE)
);

sdram_model #(.T_INIT(4000.0)) chip (
	.clk(SDRAM_CLK),
	.cke(SDRAM_CKE),
	.cs_n(SDRAM_nCS),
	.ras_n(SDRAM_nRAS),
	.cas_n(SDRAM_nCAS),
	.we_n(SDRAM_nWE),
	.ba(SDRAM_BA),
	.a(SDRAM_A),
	.dqml(SDRAM_DQML),
	.dqmh(SDRAM_DQMH),
	.dq(SDRAM_DQ)
);

// ---------------------------------------------------------------------------
// Checks
// ---------------------------------------------------------------------------
integer errors = 0;
integer checks = 0;

task check(input [8*48-1:0] name, input [31:0] actual, input [31:0] expected);
	begin
		checks = checks + 1;
		if (actual !== expected) begin
			errors = errors + 1;
			$display("FAIL %0s: got $%0h, expected $%0h", name, actual, expected);
		end
	end
endtask

// ---------------------------------------------------------------------------
// CPU step timing
// ---------------------------------------------------------------------------
integer k;
integer steps = 0, step_clocks = 0, min_gap = 999, gap = 0;
integer hist [0:31];
integer unstable = 0;
reg [9:0] cpu_in_prev = 10'd0;		// CPU inputs one clock earlier
reg [9:0] cpu_in_prev2 = 10'd0;		// and two clocks earlier
initial for (k = 0; k < 32; k = k + 1) hist[k] = 0;

always @(posedge clk) begin
	gap = gap + 1;
	if (dut.cpu_en) begin
		if (running && steps > 0 && gap < min_gap) min_gap = gap;
		if (running) begin
			steps = steps + 1;
			step_clocks = step_clocks + gap;
			hist[gap > 31 ? 31 : gap] = hist[gap > 31 ? 31 : gap] + 1;
		end
		gap = 0;
		// The CPU's inputs must not have changed in the 3 clocks before this
		// edge (the multicycle paths in MiSTeRocket.sdc). Data matters only
		// for reads.
		if ((dut.cpu_rd && (dut.cpu_din !== cpu_in_prev[9:2] || dut.cpu_din !== cpu_in_prev2[9:2])) ||
		    {dut.cpu_reset_n, dut.cpu_irq_n} !== cpu_in_prev[1:0] ||
		    {dut.cpu_reset_n, dut.cpu_irq_n} !== cpu_in_prev2[1:0]) begin
			if (unstable < 5) $display("FAIL CPU input changed less than 3 clocks before its step at %0t", $realtime);
			unstable = unstable + 1;
		end
	end
	cpu_in_prev2 = cpu_in_prev;
	cpu_in_prev = {dut.cpu_din, dut.cpu_reset_n, dut.cpu_irq_n};
end

// ---------------------------------------------------------------------------
// Frame capture: the most recent complete frame, 320x240 or 640x480, as
// lw x lh pixels in `last`
// ---------------------------------------------------------------------------
localparam W = 640, H = 480;
reg [23:0] cur  [0:W*H-1];
reg [23:0] last [0:W*H-1];
integer lw = 320, lh = 240;
integer fsize;
integer px = 0;
integer frames = 0;
reg old_vblank = 1'b1;

always @(posedge clk) begin
	if (ce_pix) begin
		if (!HBlank && !VBlank) begin
			if (px < W*H) cur[px] = {R, G, B};
			px = px + 1;
		end
		if (VBlank && !old_vblank) begin
			fsize = hires ? 640*480 : 320*240;
			if (px == fsize) begin
				for (k = 0; k < fsize; k = k + 1) last[k] = cur[k];
				lw = hires ? 640 : 320;
				lh = hires ? 480 : 240;
				frames = frames + 1;
			end
			else if (frames > 0 || px != 0) $display("note: partial frame of %0d pixels", px);
			px = 0;
		end
		old_vblank = VBlank;
	end
end

task save_ppm(input [8*64-1:0] name);
	integer fd, n;
	begin
		fd = $fopen(name, "w");
		$fwrite(fd, "P3\n%0d %0d\n255\n", lw, lh);
		for (n = 0; n < lw * lh; n = n + 1)
			$fwrite(fd, "%0d %0d %0d\n", last[n][23:16], last[n][15:8], last[n][7:0]);
		$fclose(fd);
	end
endtask

// ---------------------------------------------------------------------------
// Program download
// ---------------------------------------------------------------------------
localparam FILE_MAX = 32'h20000;
reg [7:0] file [0:FILE_MAX-1];
initial for (k = 0; k < FILE_MAX; k = k + 1) file[k] = 8'h00;

task download(input integer size);
	integer n;
	begin
		@(posedge clk);
		ioctl_index <= 16'd1;
		ioctl_download <= 1'b1;
		for (n = 0; n < size; n = n + 1) begin
			@(posedge clk);
			ioctl_addr <= n;
			ioctl_dout <= file[n];
			ioctl_wr <= 1'b1;
			@(posedge clk);
			ioctl_wr <= 1'b0;
			@(posedge clk);
			while (ioctl_wait) @(posedge clk);
		end
		if (sav_mount) begin
			// MiSTer mounts the save file at the end of the download
			@(posedge clk);
			img_size <= sav_size;
			img_mounted <= 1'b1;
			@(posedge clk);
			img_mounted <= 1'b0;
		end
		@(posedge clk);
		ioctl_download <= 1'b0;
	end
endtask

// Mount the data disk (MiSTer does this from the OSD, or at start-up)
task mount_disk(input integer size, input ro);
	begin
		@(posedge clk);
		dsk_size = size;
		img_size <= size;
		img_readonly <= ro;
		dsk_mounted <= 1'b1;
		@(posedge clk);
		dsk_mounted <= 1'b0;
		img_readonly <= 1'b0;
	end
endtask

// The HPS side of both SD images: one 512-byte block per request, like
// hps_io (its ack while the block moves, sd_buff_wr for each byte read; the
// buffer signals are shared, and one image is served at a time)
initial begin : sd_image
	integer i, base;
	reg wr, d;
	forever begin
		@(posedge clk);
		if (ss_rd || ss_wr || dk_rd || dk_wr) begin
			d = !(ss_rd || ss_wr);
			wr = d ? dk_wr : ss_wr;
			base = d ? dk_lba * 512 : ss_lba[5:0] * 512;
			repeat (20) @(posedge clk);
			if (d) dk_ack <= 1'b1;
			else ss_ack <= 1'b1;
			for (i = 0; i < 512; i = i + 1) begin
				ss_buff_addr <= i;
				if (!wr) begin
					if (d) ss_buff_dout <= (base + i < dsk_size) ? dsk[base + i] : 8'h00;
					else ss_buff_dout <= (base + i < sav_size) ? sav[base + i] : 8'hFF;
					ss_buff_wr <= 1'b1;
					@(posedge clk);
					ss_buff_wr <= 1'b0;
					repeat (2) @(posedge clk);
				end
				else begin
					repeat (3) @(posedge clk);
					if (d) dsk[base + i] = dk_buff_din;
					else sav[base + i] = ss_buff_din;
				end
			end
			dk_ack <= 1'b0;
			ss_ack <= 1'b0;
			if (d) begin
				if (wr) dsk_wr_blocks = dsk_wr_blocks + 1;
				else dsk_rd_blocks = dsk_rd_blocks + 1;
			end
			else if (wr) begin
				sav_wr_blocks = sav_wr_blocks + 1;
				if (sav_size < base + 512) sav_size = base + 512;
			end
			else sav_rd_blocks = sav_rd_blocks + 1;
			repeat (2) @(posedge clk);
		end
	end
end

task wait_frames(input integer n);
	integer target;
	begin
		target = frames + n;
		while (frames < target) @(posedge clk);
	end
endtask

task key(input ext, input pressed, input [7:0] code);
	begin
		@(posedge clk);
		ps2_key <= {~ps2_key[10], pressed, ext, code};
		repeat (20000) @(posedge clk);		// let the IRQ handler take it
	end
endtask

// Timing and SDRAM checks, then the summary; ends the simulation
task report;
	begin
		$display("--- CPU timing");
		$display("%0d steps, %0.2f clocks per step on average (%0.2f MHz), shortest %0d",
			steps, step_clocks * 1.0 / steps, 100.0 * steps / step_clocks, min_gap);
		$display("step lengths (clocks: count): 8: %0d, 9: %0d, 10: %0d, 11: %0d, 12-16: %0d, 17+: %0d",
			hist[8], hist[9], hist[10], hist[11], hist[12] + hist[13] + hist[14] + hist[15] + hist[16],
			steps - hist[8] - hist[9] - hist[10] - hist[11] - hist[12] - hist[13] - hist[14] - hist[15] - hist[16]);
		check("shortest step is 8 clocks", min_gap, 8);
		check("no 10-clock steps", hist[10], 0);
		check("SDRAM reads take 11 clocks", hist[11] > hist[12] + hist[13] + hist[14] + hist[15] + hist[16], 1);
		check("CPU inputs stable 3 clocks before each step", unstable, 0);
		$display("SDRAM model: %0d reads, %0d writes, %0d refreshes", chip.reads, chip.writes, chip.refreshes);
		check("SDRAM protocol/timing errors", chip.errors, 0);

		if (errors == 0) $display("PASS: all %0d checks passed", checks);
		else $display("FAIL: %0d of %0d checks failed", errors, checks);
		$finish;
	end
endtask

initial begin
	#1_000_000_000;
	$display("FAIL: timeout");
	$finish;
end

endmodule
