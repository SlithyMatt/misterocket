// MiSTeRocket - "Hello, World!" demo testbench
//
// Loads build/hello.R88 (demo/hello.asm, built by the Makefile) and checks:
//   1. the picture: the three lines of text from the font, on the background
//      color, with every other pixel the background (written to hello.ppm)
//   2. the title changes color over time
//   3. a controller button, a key press, a key release (no change) and an
//      extended key press change the background as expected
// plus the CPU timing and SDRAM checks. From the sim directory:
//   make hello

`timescale 1ns/1ps

module tb_hello;

harness h();

localparam W = 320, H = 240;

// The demo's text and colors (see demo/hello.asm)
localparam [8*21-1:0] NAME  = "MiSTeRocket";
localparam [8*21-1:0] HELLO = "Hello, World!";
localparam [8*21-1:0] INFO  = "Press a button or key";
localparam [23:0] WHITE = 24'hFFFFFF;

function [23:0] bg_color(input integer n);
	case (n)
		0: bg_color = 24'h000060;
		1: bg_color = 24'h004000;
		2: bg_color = 24'h500000;
		3: bg_color = 24'h400050;
		4: bg_color = 24'h004050;
		5: bg_color = 24'h503000;
		6: bg_color = 24'h303030;
		default: bg_color = 24'h000000;
	endcase
endfunction

// Font, as the demo's font8x8.asm was made from it
reg [7:0] font [0:2047];

// Expected picture: 0 background, 1 white text, 2 title
reg [1:0] layout [0:W*H-1];

task place(input [8*21-1:0] text, input integer len, input integer y0, input [1:0] kind);
	integer i, r, c, x0;
	reg [7:0] ch, bits;
	begin
		x0 = (W - len * 8) / 2;
		for (i = 0; i < len; i = i + 1) begin
			ch = text[8 * (len - 1 - i) +: 8];
			for (r = 0; r < 8; r = r + 1) begin
				bits = font[ch * 8 + r];
				for (c = 0; c < 8; c = c + 1)
					if (bits[7 - c]) layout[(y0 + r) * W + x0 + i * 8 + c] = kind;
			end
		end
	end
endtask

// Check the last frame against the layout with the given background. Returns
// the title color found (or X if the title isn't one uniform color).
integer bad;
reg [23:0] title_rgb;
task check_picture(input [23:0] bg, input [8*32-1:0] what);
	integer n;
	reg [23:0] want;
	begin
		bad = 0;
		title_rgb = 24'hxxxxxx;
		for (n = 0; n < W * H; n = n + 1) begin
			case (layout[n])
				2'd0: want = bg;
				2'd1: want = WHITE;
				default: begin
					if (title_rgb === 24'hxxxxxx) title_rgb = h.last[n];
					want = title_rgb;
				end
			endcase
			if (h.last[n] !== want) begin
				if (bad < 5) $display("FAIL %0s: pixel (%0d,%0d) is %h, expected %h", what, n % W, n / W, h.last[n], want);
				bad = bad + 1;
			end
		end
		h.check(what, bad, 0);
	end
endtask

function is_rainbow(input [23:0] c);
	is_rainbow = (c == 24'hFF0000) || (c == 24'hFF6000) || (c == 24'hFFC000) || (c == 24'hC0FF00) ||
	             (c == 24'h60FF00) || (c == 24'h00FF00) || (c == 24'h00FF60) || (c == 24'h00FFC0) ||
	             (c == 24'h00C0FF) || (c == 24'h0060FF) || (c == 24'h0000FF) || (c == 24'h6000FF) ||
	             (c == 24'hC000FF) || (c == 24'hFF00C0) || (c == 24'hFF0060) || (c == 24'hFF4040);
endfunction

integer fd, size, n;
reg [23:0] first_title;

initial begin
	$readmemh("../rtl/rocket88/verilog/system/font.mem", font);
	for (n = 0; n < W * H; n = n + 1) layout[n] = 2'd0;
	place(NAME, 11, 88, 2'd1);
	place(HELLO, 13, 112, 2'd2);
	place(INFO, 21, 136, 2'd1);

	fd = $fopen("build/hello.R88", "rb");
	if (fd == 0) begin
		$display("FAIL: can't open build/hello.R88");
		$finish;
	end
	size = $fread(h.file, fd);
	$fclose(fd);

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- download hello.R88 (%0d bytes)", size);
	h.download(size);
	wait (h.running);

	$display("--- picture");
	h.wait_frames(3);
	check_picture(bg_color(0), "picture");
	h.check("title is a rainbow color", is_rainbow(title_rgb), 1);
	h.save_ppm("hello.ppm");
	first_title = title_rgb;

	$display("--- title color changes");
	h.wait_frames(10);
	check_picture(bg_color(0), "picture 10 frames later");
	h.check("title color changed", (title_rgb !== first_title) && is_rainbow(title_rgb), 1);

	$display("--- input changes the background");
	h.joy0 <= 32'h0000_0010;		// A pressed
	h.wait_frames(3);
	check_picture(bg_color(1), "after a button press");
	h.joy0 <= 32'h0000_0000;
	h.wait_frames(2);
	check_picture(bg_color(1), "after the button is released");

	h.key(1'b0, 1'b1, 8'h1C);		// A pressed
	h.wait_frames(2);
	check_picture(bg_color(2), "after a key press");
	h.key(1'b0, 1'b0, 8'h1C);		// A released
	h.wait_frames(2);
	check_picture(bg_color(2), "after a key release");
	h.key(1'b1, 1'b1, 8'h74);		// right arrow pressed (extended)
	h.wait_frames(2);
	check_picture(bg_color(3), "after an extended key press");

	h.report;
end

endmodule
