// MiSTeRocket - core testbench
//
// Runs test_prog.asm on the core (see harness.sv):
//   1. downloads test_prog (plus test data at $10000) the way hps_io does
//   2. checks the program's results: MMU (SDRAM page 8, VRAM, palette),
//      readback, the boot vector and SYS_ID
//   3. checks frame interrupts and the joystick
//   4. checks keyboard bytes for a press, a release and an extended key
//   5. captures a frame and checks every pixel against VRAM and the palette
//      (written to frame.ppm)
//   6. resets the core and checks that the program starts again
//   7. checks the CPU's step timing and the SDRAM protocol
// From the sim directory (see Makefile):
//   make core

`timescale 1ns/1ps

module tb_core;

harness h();

localparam W = 320, H = 240;
localparam FILE_SIZE = 32'h10004;
localparam [24:0] RESULT = 25'h1F00;

function [7:0] result(input integer n);
	result = h.chip.peek(RESULT + n);
endfunction

task wait_result(input integer n, input [7:0] value, input integer timeout);
	integer t;
	begin
		t = 0;
		while (result(n) !== value && t < timeout) begin
			@(posedge h.clk);
			t = t + 1;
		end
	end
endtask

// Expected color of VRAM index n after the program runs
function [23:0] expected_rgb(input integer n);
	reg [7:0] idx;
	begin
		idx = (n < 8192) ? n[7:0] : 8'd0;
		if (idx == 8'd1) expected_rgb = 24'h123456;
		else expected_rgb = {idx[7:5], idx[7:5], idx[7:6],
		                     idx[4:2], idx[4:2], idx[4:3],
		                     idx[1:0], idx[1:0], idx[1:0], idx[1:0]};
	end
endfunction

integer n, x, y, bad;
reg [23:0] want;

initial begin
	$readmemh("test_prog.mem", h.file);
	h.file[32'h10000] = 8'hA5;
	h.file[32'h10001] = 8'h5A;
	h.file[32'h10002] = 8'hC3;
	h.file[32'h10003] = 8'h3C;

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;
	repeat (20) @(posedge h.clk);
	h.check("CPU held before a program is loaded", h.running, 0);

	$display("--- download (%0d bytes)", FILE_SIZE);
	h.download(FILE_SIZE);
	repeat (4) @(posedge h.clk);
	h.check("loaded", h.loaded, 1);
	h.check("SDRAM $00000", h.chip.peek(0), h.file[0]);
	h.check("SDRAM $0FFFF", h.chip.peek(25'h0FFFF), h.file[16'hFFFF]);
	h.check("SDRAM $10003", h.chip.peek(25'h10003), 8'h3C);

	$display("--- boot and program results");
	wait (h.running);
	wait_result(4, 8'h52, 2000000);
	h.check("SDRAM page 8 byte 0", result(0), 8'hA5);
	h.check("SDRAM page 8 byte 3", result(1), 8'h3C);
	h.check("palette readback", result(2), 8'h34);
	h.check("VRAM readback", result(3), 8'h23);
	h.check("SYS_ID (boot vector reached $0000)", result(4), 8'h52);

	$display("--- frame IRQ and joystick");
	h.joy0 <= 32'h0000_0019;		// right, up, A
	h.wait_frames(2);
	repeat (2000) @(posedge h.clk);
	h.check("frames counted by IRQ", (result(5) >= 1) && (result(5) <= 3), 1);
	h.check("JOY0_L", result(6), 8'h19);
	h.check("one raster IRQ per frame", (result(16) >= 1) && (result(16) + 1 >= result(5)) && (result(16) <= result(5) + 1), 1);
	h.check("raster IRQ seen on line 100", result(17), 8'd100);

	$display("--- keyboard");
	h.key(1'b0, 1'b1, 8'h1C);		// A pressed
	h.key(1'b0, 1'b0, 8'h1C);		// A released
	h.key(1'b1, 1'b1, 8'h74);		// right arrow pressed (extended)
	h.check("keyboard byte count", result(7), 5);
	h.check("key byte 0", result(8), 8'h1C);
	h.check("key byte 1", result(9), 8'hF0);
	h.check("key byte 2", result(10), 8'h1C);
	h.check("key byte 3", result(11), 8'hE0);
	h.check("key byte 4", result(12), 8'h74);

	$display("--- picture");
	h.wait_frames(1);
	bad = 0;
	for (y = 0; y < H; y = y + 1)
		for (x = 0; x < W; x = x + 1) begin
			want = expected_rgb(y * W + x);
			if (h.last[y * W + x] !== want) begin
				if (bad < 5) $display("FAIL pixel (%0d,%0d): got %h, expected %h", x, y, h.last[y * W + x], want);
				bad = bad + 1;
			end
		end
	h.check("mismatched pixels", bad, 0);
	h.save_ppm("frame.ppm");

	$display("--- reset restarts the program");
	h.chip.poke(RESULT + 4, 8'h00);
	@(posedge h.clk) h.reset <= 1'b1;
	repeat (100) @(posedge h.clk);
	h.check("CPU stopped while reset is held", h.running, 0);
	@(posedge h.clk) h.reset <= 1'b0;
	wait (h.running);
	wait_result(4, 8'h52, 2000000);
	h.check("SYS_ID after reset", result(4), 8'h52);

	h.report;
end

endmodule
