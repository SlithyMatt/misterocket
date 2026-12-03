// MiSTeRocket - video demo testbench
//
// Loads build/video.R88 (demo/video.asm, built by the Makefile) and checks:
//   1. the sky: each line above the mountains is mostly its band's gradient
//      color and never another band's, so the raster interrupt chain changes
//      the backdrop on the right lines (in both modes)
//   2. the rocket moves right while the D-pad is held
//   3. Start switches to 640x480 and back
// plus the CPU timing and SDRAM checks. Saves video.ppm and video_hires.ppm.
// From the sim directory:
//   make video

`timescale 1ns/1ps

module tb_video;

harness h();

localparam SKY_LINES = 144;			// the highest mountain and pillar tops
localparam [23:0] ROCKET_BODY = 24'hD8D8E8;

function [23:0] sky(input integer band);
	sky = {8'd16 + 8'd8 * band[7:0], 8'd24 + 8'd5 * band[7:0], 8'd96 + band[7:0]};
endfunction

// Every line above the mountains: at least a third of it the band's color,
// and no pixel in any other band's color
task check_sky(input [8*32-1:0] what);
	integer x, y, k, band, lines, good, wrong, bad;
	reg [23:0] p;
	begin
		lines = (h.lw == 640) ? 16 : 8;
		bad = 0;
		for (y = 0; y < SKY_LINES; y = y + 1) begin
			band = y / lines;
			good = 0;
			wrong = 0;
			for (x = 0; x < h.lw; x = x + 1) begin
				p = h.last[y * h.lw + x];
				if (p == sky(band)) good = good + 1;
				else for (k = 0; k < 30; k = k + 1)
					if (p == sky(k)) wrong = wrong + 1;
			end
			if (good < h.lw / 3 || wrong != 0) begin
				if (bad < 5) $display("FAIL %0s: line %0d has %0d pixels of band %0d and %0d of other bands",
					what, y, good, band, wrong);
				bad = bad + 1;
			end
		end
		h.check(what, bad, 0);
	end
endtask

// Leftmost X of the rocket's body color, or -1
function integer rocket_x;
	input dummy;
	integer n;
	begin
		rocket_x = -1;
		for (n = 0; n < h.lw * h.lh; n = n + 1)
			if (h.last[n] == ROCKET_BODY && (rocket_x < 0 || n % h.lw < rocket_x)) rocket_x = n % h.lw;
	end
endfunction

integer fd, size, x0, x1;

initial begin
	fd = $fopen("build/video.R88", "rb");
	if (fd == 0) begin
		$display("FAIL: can't open build/video.R88");
		$finish;
	end
	size = $fread(h.file, fd);
	$fclose(fd);

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- download video.R88 (%0d bytes)", size);
	h.download(size);
	wait (h.running);
	wait (h.dut.vdp.ctrl[3]);		// the demo has drawn everything and turned the layers on

	$display("--- 320x240");
	h.wait_frames(3);
	h.save_ppm("video.ppm");
	h.check("320x240", h.lw, 320);
	check_sky("sky in 320x240");

	$display("--- the rocket flies right");
	x0 = rocket_x(0);
	h.joy0 <= 32'h0000_0001;		// right
	h.wait_frames(5);
	h.joy0 <= 32'h0000_0000;
	h.wait_frames(1);
	x1 = rocket_x(0);
	$display("rocket at x = %0d, then %0d", x0, x1);
	h.check("rocket found", x0 >= 0, 1);
	h.check("rocket moved right", x1 >= x0 + 8, 1);

	$display("--- Start: 640x480");
	h.joy0 <= 32'h0000_0800;		// Start
	h.wait_frames(1);
	h.joy0 <= 32'h0000_0000;
	wait (h.hires);
	h.wait_frames(2);
	h.save_ppm("video_hires.ppm");
	h.check("640x480", h.lw, 640);
	check_sky("sky in 640x480");

	$display("--- Start: back to 320x240");
	h.joy0 <= 32'h0000_0800;
	h.wait_frames(1);
	h.joy0 <= 32'h0000_0000;
	wait (!h.hires);
	h.wait_frames(2);
	h.check("320x240 again", h.lw, 320);
	check_sky("sky in 320x240 again");

	h.report;
end

endmodule
