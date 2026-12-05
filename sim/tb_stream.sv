// MiSTeRocket - streaming demo testbench
//
// Loads build/stream.R88 (demo/stream.asm, built by the Makefile) and checks:
//   1. with no data file, it says so, and the snow falls: all three kinds of
//      flake are on screen with all 512 sprite entries scanned
//   2. once a blank file is mounted, it offers to set it up; START writes the
//      signature, a start count of 1 and the film to blocks 1-160
//   3. it streams the film into the bitmap (saved as stream.ppm), 4 blocks a
//      frame
//   4. A scans 128 entries, which leaves only the dim flakes; B streams at
//      full speed
//   5. loaded again, it counts a second start in the file, and streams
//      without writing the film again
// plus the CPU timing and SDRAM checks.
// From the sim directory:
//   make stream

`timescale 1ns/1ps

module tb_stream;

harness h();

localparam [24:0] STATE = 25'h2001, FAST = 25'h2004, STARTS = 25'h2013;
localparam [23:0] DIM = {8'd110, 8'd120, 8'd150};
localparam [23:0] MID = {8'd180, 8'd190, 8'd220};
localparam [23:0] BRIGHT = {8'd240, 8'd248, 8'd255};
localparam WINDOW = 32'hA400;		// VRAM address of bitmap line 80

function [15:0] peek16(input [24:0] a);
	peek16 = {h.chip.peek(a + 1), h.chip.peek(a)};
endfunction

function [7:0] vram(input integer a);
	case (a & 3)
		0: vram = h.dut.vdp.vram_lane[0].ram[a >> 2];
		1: vram = h.dut.vdp.vram_lane[1].ram[a >> 2];
		2: vram = h.dut.vdp.vram_lane[2].ram[a >> 2];
		default: vram = h.dut.vdp.vram_lane[3].ram[a >> 2];
	endcase
endfunction

// Byte l of the film (blocks 1-160 of the file): line y, pixel x
function [7:0] film(input integer l);
	film = ((l % 320) & 127) ^ ((l / 320) & 127) | 8'h80;
endfunction

// Pixels of each flake color in the last frame
integer n_dim, n_mid, n_bright;
task count_flakes;
	integer k;
	begin
		n_dim = 0;
		n_mid = 0;
		n_bright = 0;
		for (k = 0; k < h.lw * h.lh; k = k + 1) begin
			if (h.last[k] == DIM) n_dim = n_dim + 1;
			if (h.last[k] == MID) n_mid = n_mid + 1;
			if (h.last[k] == BRIGHT) n_bright = n_bright + 1;
		end
		$display("flake pixels: dim %0d, mid %0d, bright %0d", n_dim, n_mid, n_bright);
	end
endtask

// The demo reads the buttons once a frame
task press(input [31:0] button);
	begin
		@(posedge h.clk);
		h.joy0 <= button;
		h.wait_frames(2);
		h.joy0 <= 32'd0;
		h.wait_frames(1);
	end
endtask

task wait_for(input [24:0] a, input [7:0] value, input integer frames);
	integer target;
	begin
		target = h.frames + frames;
		while (h.chip.peek(a) !== value && h.frames < target) @(posedge h.clk);
		if (h.chip.peek(a) !== value) $display("timed out waiting for $%h = %0d", a, value);
	end
endtask

integer fd, size, i, bad, r0, w0;
reg [63:0] sig = "MRSTREAM";

initial begin
	fd = $fopen("build/stream.R88", "rb");
	if (fd == 0) begin
		$display("FAIL: can't open build/stream.R88");
		$finish;
	end
	size = $fread(h.file, fd);
	$fclose(fd);
	for (i = 0; i < 262144; i = i + 1) h.dsk[i] = 8'h00;

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- download stream.R88 (%0d bytes), no data file", size);
	h.download(size);
	wait (h.running);
	wait (h.dut.vdp.ctrl[3]);		// sprites on: it has drawn everything
	h.wait_frames(3);
	h.check("no file", h.chip.peek(STATE), 0);
	h.check("512 entries scanned", h.dut.vdp.spr_count, 512);
	count_flakes;
	h.check("all three kinds of flake", n_dim > 0 && n_mid > 0 && n_bright > 0, 1);
	h.check("no sprite overflow", h.dut.vdp.st_ovf, 0);

	$display("--- a blank data file (512 blocks)");
	h.mount_disk(262144, 1'b0);
	wait_for(STATE, 1, 3);
	h.check("offers to set it up", h.chip.peek(STATE), 1);
	press(32'h0000_0800);			// START
	wait_for(STATE, 2, 30);
	h.check("set up, streaming", h.chip.peek(STATE), 2);
	h.check("blocks written", h.dsk_wr_blocks, 161);
	bad = 0;
	for (i = 0; i < 8; i = i + 1)
		if (h.dsk[i] !== sig[8 * (7 - i) +: 8]) bad = bad + 1;
	h.check("signature: bad bytes", bad, 0);
	h.check("start count 1", {h.dsk[9], h.dsk[8]}, 16'd1);
	bad = 0;
	for (i = 0; i < 160 * 512; i = i + 1)
		if (h.dsk[512 + i] !== film(i)) bad = bad + 1;
	h.check("film in blocks 1-160: bad bytes", bad, 0);

	$display("--- streaming");
	h.wait_frames(6);
	h.save_ppm("stream.ppm");
	bad = 0;
	for (i = 0; i < 4 * 2048; i = i + 1)
		if (vram(WINDOW + i) !== film(i)) bad = bad + 1;
	h.check("first 16 blocks in the bitmap: bad bytes", bad, 0);
	r0 = h.dsk_rd_blocks;
	h.wait_frames(5);
	$display("paced: %0d blocks in 5 frames", h.dsk_rd_blocks - r0);
	h.check("paced: 4 blocks a frame", h.dsk_rd_blocks - r0 >= 16 && h.dsk_rd_blocks - r0 <= 24, 1);

	$display("--- A: 128 entries scanned");
	press(32'h0000_0010);
	h.check("128 entries scanned", h.dut.vdp.spr_count, 128);
	h.wait_frames(1);
	count_flakes;
	h.check("only the dim flakes", n_dim > 0 && n_mid == 0 && n_bright == 0, 1);
	press(32'h0000_0010);
	h.check("512 again", h.dut.vdp.spr_count, 512);

	$display("--- B: full speed");
	press(32'h0000_0020);
	h.check("full speed", h.chip.peek(FAST), 1);
	r0 = h.dsk_rd_blocks;
	h.wait_frames(2);
	$display("full speed: %0d blocks in 2 frames", h.dsk_rd_blocks - r0);
	h.check("faster than paced", h.dsk_rd_blocks - r0 > 100, 1);
	h.check("no sprite overflow", h.dut.vdp.st_ovf, 0);

	$display("--- loaded again");
	w0 = h.dsk_wr_blocks;
	h.download(size);
	wait_for(STARTS, 2, 10);
	h.check("second start counted", peek16(STARTS), 16'd2);
	h.check("start count 2 in the file", {h.dsk[9], h.dsk[8]}, 16'd2);
	h.check("only block 0 written", h.dsk_wr_blocks - w0, 1);
	r0 = h.dsk_rd_blocks;
	h.wait_frames(2);
	h.check("streaming", h.chip.peek(STATE), 2);
	h.check("reading again", h.dsk_rd_blocks > r0, 1);

	h.report;
end

endmodule
