// MiSTeRocket - phase 5 testbench: the second DMA channel, the sprite
// multiplexer and the data disk
//
// Runs test_p5.asm on the core (see harness.sv):
//   1. mounts a data disk of 128 blocks, then downloads the program, with 256
//      bytes of test data at SDRAM $10000
//   2. checks copies made by both DMA channels at once, between SDRAM, VRAM,
//      Save RAM, the disk buffer and the 512-entry sprite table
//   3. checks the data disk: its status and size, a read that wraps around the
//      buffer, a write, reads past the end, its interrupts, and a read-only
//      file
//   4. checks the picture in each sprite phase: SPR_COUNT 128 and 512,
//      SPR_BASE 256, and SPR_BASE switched part way down the screen
//   5. checks the CPU's step timing and the SDRAM protocol
// From the sim directory (see Makefile):
//   make p5

`timescale 1ns/1ps

module tb_p5;

harness h();

localparam FILE_SIZE = 32'h10100;
localparam [24:0] RESULT = 25'h1F00;
localparam [23:0] RED = 24'hFF0000;

function [7:0] result(input integer n);
	result = h.chip.peek(RESULT + n);
endfunction

task wait_progress(input [7:0] value, input integer timeout);
	integer t;
	begin
		t = 0;
		while (result(30) !== value && t < timeout) begin
			@(posedge h.clk);
			t = t + 1;
		end
		if (t >= timeout) $display("timed out waiting for progress %0d", value);
	end
endtask

task press_a;
	begin
		@(posedge h.clk);
		h.joy0 <= 32'h0000_0010;
		repeat (20000) @(posedge h.clk);
		h.joy0 <= 32'd0;
		repeat (20000) @(posedge h.clk);
	end
endtask

// Is the sprite with its top left corner at (x, y) in the last frame?
function shown(input integer x, input integer y);
	shown = (h.last[(y + 3) * h.lw + x + 3] == RED);
endfunction

task sprites(input [8*24-1:0] name, input s5, input s6, input s300, input s261);
	begin
		h.wait_frames(3);
		$display("%0s: 5 %0d, 6 %0d, 300 %0d, 261 %0d", name, shown(50, 10), shown(90, 150), shown(10, 10), shown(50, 150));
		h.check({name, ": sprites shown"}, {shown(50, 10), shown(90, 150), shown(10, 10), shown(50, 150)}, {s5, s6, s300, s261});
	end
endtask

// The two channels ran at the same time
reg both = 1'b0;
always @(posedge h.clk)
	if (h.dut.dma0.st != 3'd0 && h.dut.dma1.st != 3'd0) both <= 1'b1;

integer i, bad, wr0;

initial begin
	$readmemh("test_p5.mem", h.file);
	for (i = 0; i < 256; i = i + 1) h.file[32'h10000 + i] = i ^ 8'h37;
	for (i = 0; i < 65536; i = i + 1) h.dsk[i] = (i * 7 + i / 512) & 8'hFF;

	repeat (20) @(posedge h.clk);
	h.reset = 1'b0;
	repeat (20) @(posedge h.clk);

	// MiSTer mounts the remembered data file when the core starts
	h.mount_disk(65536, 1'b0);

	$display("--- download");
	h.download(FILE_SIZE);
	wait_progress(1, 10_000_000);

	$display("--- two DMA channels");
	h.check("both channels ran at once", both, 1);
	h.check("both done interrupts", result(0), 8'h60);
	bad = 0;
	for (i = 0; i < 1024; i = i + 1)
		if (h.chip.peek(25'h12000 + i) !== ((i & 255) ^ 8'h37)) bad = bad + 1;
	h.check("VRAM, Save RAM, disk buffer, sprite table and back: bad bytes", bad, 0);

	$display("--- data disk");
	h.check("DISK_STATUS: mounted", result(1), 8'h01);
	h.check("DISK_SIZE", {result(5), result(4), result(3), result(2)}, 32'd128);
	h.check("busy just after a read starts", result(6), 8'h80);
	h.check("done, no error", result(7), 8'h00);
	h.check("DISK_LBA after blocks 10-13", {result(11), result(10), result(9), result(8)}, 32'd14);
	h.check("DISK_BUF after (wrapped)", result(12), 8'd2);
	h.check("DISK_COUNT after", result(13), 8'd0);
	h.check("CPU reads the buffer", result(14), h.dsk[10 * 512]);
	bad = 0;
	for (i = 0; i < 1024; i = i + 1)
		if (h.dut.disk.ram.ram[30 * 512 + i] !== h.dsk[10 * 512 + i]) bad = bad + 1;
	h.check("blocks 10-11 in buffer blocks 30-31: bad bytes", bad, 0);
	bad = 0;
	for (i = 0; i < 512; i = i + 1)
		if (h.chip.peek(25'h12400 + i) !== h.dsk[12 * 512 + i]) bad = bad + 1;
	h.check("block 12 (buffer block 0) to SDRAM by DMA: bad bytes", bad, 0);
	h.check("one block written", h.dsk_wr_blocks, 1);
	bad = (h.dsk[100 * 512] !== 8'h3C);
	for (i = 1; i < 512; i = i + 1)
		if (h.dsk[100 * 512 + i] !== 8'hA5) bad = bad + 1;
	h.check("block 100 written: bad bytes", bad, 0);
	h.check("block 99 untouched", h.dsk[99 * 512 + 5], (99 * 512 + 5) * 7 + 99 & 8'hFF);
	h.check("past the end: error", result(16), 8'h40);
	h.check("past the end: stopped at block 128", result(17), 8'd128);
	h.check("past the end: one block left", result(18), 8'd1);
	h.check("block 200: error", result(19), 8'h40);

	$display("--- sprites");
	sprites("SPR_COUNT 128", 1, 1, 0, 0);
	press_a;
	wait_progress(2, 1_000_000);
	sprites("SPR_COUNT 512", 1, 1, 1, 1);
	press_a;
	wait_progress(3, 1_000_000);
	sprites("SPR_BASE 256", 0, 0, 1, 1);
	press_a;
	wait_progress(4, 1_000_000);
	sprites("switched at line 100", 1, 0, 0, 1);
	h.check("no overflow", h.dut.vdp.st_ovf, 0);
	press_a;

	$display("--- read-only data file");
	wait_progress(5, 1_000_000);
	wr0 = h.dsk_wr_blocks;
	h.mount_disk(65536, 1'b1);
	press_a;
	wait_progress(6, 1_000_000);
	h.check("DISK_STATUS: mounted, read-only", result(20), 8'h03);
	h.check("write: error", result(21), 8'h40);
	h.check("nothing written", h.dsk_wr_blocks, wr0);
	h.check("disk interrupts", result(15), 8'd5);

	h.report;
end

endmodule
