// MiSTeRocket - phase 4 testbench: DMA, Save RAM, the NMI timer and the mouse
//
// Runs test_p4.asm on the core (see harness.sv):
//   1. downloads it, with 256 bytes of test data at SDRAM $10000, and mounts a
//      save file
//   2. checks the DMA results: fills, copies between SDRAM, VRAM, the palette
//      and Save RAM, column and reversed steps, an unmapped source, the busy
//      and vblank flags, the interrupt, and stopping
//   3. checks Save RAM: loaded from the file, written by DMA and the CPU, and
//      written back to the file once writes stop
//   4. checks the NMI timer's period, and the mouse's movement, wheel and
//      buttons
//   5. restarts the program: Save RAM is kept, not loaded again
//   6. downloads it again with no save file: Save RAM is cleared, and nothing
//      is written back
//   7. checks the CPU's step timing and the SDRAM protocol
// From the sim directory (see Makefile):
//   make p4

`timescale 1ns/1ps

module tb_p4;

harness h();

localparam FILE_SIZE = 32'h10100;
localparam [24:0] RESULT = 25'h1F00;

function [7:0] result(input integer n);
	result = h.chip.peek(RESULT + n);
endfunction

function [7:0] save_ram(input integer a);
	save_ram = h.dut.save.ram.ram[a];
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

// The NMI timer: the times of the CPU's NMI input falling
time nmi_t [0:15];
integer nmi_n = 0;
always @(negedge h.dut.cpu_nmi_n) begin
	if (nmi_n < 16) nmi_t[nmi_n] = $time;
	nmi_n = nmi_n + 1;
end

// DMA speed: clocks per byte of each transfer that runs to its end
integer dma_t0 = 0, dma_clk = 0, dma_len0 = 0;
always @(posedge h.clk) begin
	dma_clk = dma_clk + 1;
	if (h.dut.dma0.st == 3'd2 && h.dut.dma0.len != 0 && dma_t0 == 0) begin
		dma_t0 = dma_clk;
		dma_len0 = h.dut.dma0.len;
		$display("DMA start: %h -> %h, %0d bytes, steps %h %h, ctrl %b", h.dut.dma0.src, h.dut.dma0.dst, h.dut.dma0.len, h.dut.dma0.src_step, h.dut.dma0.dst_step, {h.dut.dma0.vb_mode, h.dut.dma0.fill_mode});
	end
	if (h.dut.dma0.done) begin
		if (dma_len0 > 0)
			$display("DMA: %0d bytes in %0d clocks, %0.1f per byte", dma_len0, dma_clk - dma_t0, (dma_clk - dma_t0) * 1.0 / dma_len0);
		dma_t0 = 0;
	end
	if (h.dut.dma0.st == 3'd0) dma_t0 = 0;
end


// One mouse packet, as hps_io presents it
task mouse(input integer dx, input integer dy, input [2:0] btn, input [7:0] wheel);
	reg [7:0] x8, y8;
	begin
		x8 = dx;
		y8 = dy;
		@(posedge h.clk);
		h.ps2_mouse_ext <= {8'd0, wheel};
		h.ps2_mouse <= {~h.ps2_mouse[24], y8, x8, 2'b00, dy < 0, dx < 0, 1'b1, btn};
		repeat (2000) @(posedge h.clk);
	end
endtask

integer i, bad, wr0, rd0;
reg [23:0] left;

initial begin
	$readmemh("test_p4.mem", h.file);
	for (i = 0; i < 256; i = i + 1) h.file[32'h10000 + i] = i ^ 8'h37;
	for (i = 0; i < 32768; i = i + 1) h.sav[i] = (i * 7 + 3) & 8'hFF;
	h.sav_size = 32768;
	h.sav_mount = 1'b1;

	repeat (20) @(posedge h.clk);
	h.reset = 1'b0;
	repeat (20) @(posedge h.clk);

	$display("--- download, with a save file");
	h.download(FILE_SIZE);
	wait_progress(1, 5_000_000);
	h.check("save file read: 64 blocks", h.sav_rd_blocks, 64);
	h.check("program's first byte intact (no self-test write)", h.chip.peek(0), h.file[0]);

	$display("--- DMA");
	h.check("busy just after a start", result(0), 8'h80);
	h.check("fill: VRAM $0100", result(1), 8'h5A);
	h.check("fill: VRAM $022B", result(2), 8'h5A);
	h.check("fill: VRAM $00FF untouched", result(3), 8'h00);
	h.check("fill: VRAM $022C untouched", result(4), 8'h00);

	bad = 0;
	for (i = 0; i < 256; i = i + 1)
		if (h.chip.peek(25'h12000 + i) !== (i ^ 8'h37)) bad = bad + 1;
	h.check("SDRAM -> VRAM -> SDRAM: bad bytes", bad, 0);
	bad = 0;
	for (i = 0; i < 16; i = i + 1)
		if (h.chip.peek(25'h12100 + i) !== (i ^ 8'h37)) bad = bad + 1;
	h.check("a VRAM column (step 128) and back: bad bytes", bad, 0);
	bad = 0;
	for (i = 0; i < 256; i = i + 1)
		if (h.chip.peek(25'h12600 + i) !== (i ^ 8'h37)) bad = bad + 1;
	h.check("VRAM -> VRAM -> SDRAM: bad bytes", bad, 0);
	bad = 0;
	for (i = 0; i < 256; i = i + 1)
		if (h.chip.peek(25'h12700 + i) !== (i ^ 8'h37)) bad = bad + 1;
	h.check("DMA across VRAM pages $800F-$8010 and back: bad bytes", bad, 0);
	h.check("VRAM page $8010", result(22), 8'hB7);
	h.check("VRAM page $801F readback", result(23), 8'hA6);
	h.check("VRAM page $800F is separate", result(24), 8'h48);
	h.check("page $8020 is open bus", result(25), 8'hFF);
	bad = 0;
	for (i = 0; i < 256; i = i + 1)
		if (h.chip.peek(25'h12200 + i) !== ((255 - i) ^ 8'h37)) bad = bad + 1;
	h.check("reversed (step -1): bad bytes", bad, 0);
	bad = 0;
	for (i = 0; i < 4; i = i + 1)
		if (h.chip.peek(25'h12300 + i) !== 8'hFF) bad = bad + 1;
	h.check("unmapped source reads $FF: bad bytes", bad, 0);
	h.check("palette entry 0", {result(7), result(8), result(9)}, 24'h373635);
	h.check("one DMA interrupt", result(10), 1);
	h.check("busy and waiting just after a start on vblank", result(11), 8'hC0);
	h.check("vblank transfer done", h.chip.peek(25'h1200F) === (15 ^ 8'h37) && h.chip.peek(25'h1250F) === (15 ^ 8'h37), 1);
	left = {result(14), result(13), result(12)};
	$display("stopped with %0d bytes left", left);
	h.check("stopped part way", left > 0 && left < 60000, 1);

	$display("--- Save RAM");
	h.check("loaded from the file", result(5), 8'h03);
	h.check("CPU write and read back", result(6), 8'hC5);
	bad = 0;
	for (i = 0; i < 32; i = i + 1)
		if (save_ram(16'h1FF0 + i) !== (i ^ 8'h37)) bad = bad + 1;
	h.check("DMA across pages $8100-$8101: bad bytes", bad, 0);

	wait_progress(2, 2_000_000);
	$display("--- NMI timer");
	h.check("NMIs counted", result(15) >= 10 && result(15) <= 11, 1);
	$display("NMI period %0t", nmi_t[2] - nmi_t[1]);
	h.check("period 50 us (to a CPU step)", (nmi_t[2] - nmi_t[1] > 49_800) && (nmi_t[2] - nmi_t[1] < 50_200), 1);

	$display("--- mouse");
	mouse(10, 5, 3'd0, 8'd1);			// right 10, up 5
	mouse(-3, -2, 3'd0, 8'd2);			// left 3, down 2
	mouse(0, 0, 3'd1, 8'd0);				// left button
	wait_progress(3, 1_000_000);
	h.check("MOUSE_X", {result(17), result(16)}, 16'd7);
	h.check("MOUSE_Y (down positive)", {result(19), result(18)}, 16'hFFFD);
	h.check("MOUSE_WHEEL", result(20), 8'd3);
	h.check("MOUSE_BTN", result(21), 8'd1);

	$display("--- save write-back");
	i = 0;
	while ((h.sav_wr_blocks < 64 || h.saving) && i < 2_000_000) begin
		@(posedge h.clk);
		i = i + 1;
	end
	h.check("blocks written", h.sav_wr_blocks, 64);
	bad = 0;
	for (i = 0; i < 32; i = i + 1)
		if (h.sav[16'h1FF0 + i] !== (i ^ 8'h37)) bad = bad + 1;
	h.check("DMA's bytes in the file: bad bytes", bad, 0);
	h.check("CPU's byte in the file", h.sav[16'h0010], 8'hC5);
	h.check("other bytes kept", h.sav[16'h4000] === ((16'h4000 * 7 + 3) & 8'hFF), 1);

	$display("--- restart");
	rd0 = h.sav_rd_blocks;
	@(posedge h.clk);
	h.reset = 1'b1;
	repeat (100) @(posedge h.clk);
	h.reset = 1'b0;
	wait_progress(0, 1_000_000);
	wait_progress(1, 5_000_000);
	h.check("not read again", h.sav_rd_blocks, rd0);
	h.check("Save RAM kept: the CPU's byte", result(5) === 8'h03 && save_ram(16'h0010) === 8'hC5, 1);

	$display("--- download, no save file");
	wr0 = h.sav_wr_blocks;
	h.sav_mount = 1'b0;
	h.download(FILE_SIZE);
	wait_progress(1, 5_000_000);
	h.check("Save RAM cleared", result(5), 8'h00);
	h.check("Save RAM $4000 cleared", save_ram(16'h4000), 8'h00);
	repeat (200_000) @(posedge h.clk);
	h.check("nothing written back", h.sav_wr_blocks, wr0);

	h.report;
end

endmodule
