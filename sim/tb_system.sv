// MiSTeRocket - system demo testbench
//
// Loads build/system.R88 (demo/system.asm, built by the Makefile) with a save
// file holding earlier counts, and checks:
//   1. the start is counted in Save RAM, and the picture has the cursor
//      (saved as system.ppm)
//   2. the cursor follows the mouse, and stops at the screen's edge
//   3. a click is counted in Save RAM
//   4. the NMI timer counts hundredths of a second
//   5. the new counts reach the save file
// plus the CPU timing and SDRAM checks.
// From the sim directory:
//   make system

`timescale 1ns/1ps

module tb_system;

harness h();

localparam [24:0] POS_X = 25'h2004, POS_Y = 25'h2006, HUND = 25'h2001;
localparam [23:0] YELLOW = 24'hFFFF20;

function [15:0] peek16(input [24:0] a);
	peek16 = {h.chip.peek(a + 1), h.chip.peek(a)};
endfunction

function [15:0] save16(input integer a);
	save16 = {h.dut.save.ram.ram[a + 1], h.dut.save.ram.ram[a]};
endfunction

// The cursor's top left corner in the last frame: the first yellow pixel is
// one to the right of it, since the diagonal makes the corner white (-1 if
// there is none)
integer cur_x, cur_y;
task find_cursor;
	integer n;
	begin
		cur_x = -1;
		cur_y = -1;
		for (n = h.lw * h.lh - 1; n >= 0; n = n - 1)
			if (h.last[n] == YELLOW) begin
				cur_x = n % h.lw - 1;
				cur_y = n / h.lw;
			end
	end
endtask

task mouse(input integer dx, input integer dy, input [2:0] btn);
	reg [7:0] x8, y8;
	begin
		x8 = dx;
		y8 = -dy;						// PS/2 counts up
		@(posedge h.clk);
		h.ps2_mouse <= {~h.ps2_mouse[24], y8, x8, 2'b00, y8[7], x8[7], 1'b1, btn};
		repeat (2000) @(posedge h.clk);
	end
endtask

integer fd, size, h1, h2, i;

initial begin
	fd = $fopen("build/system.R88", "rb");
	if (fd == 0) begin
		$display("FAIL: can't open build/system.R88");
		$finish;
	end
	size = $fread(h.file, fd);
	$fclose(fd);

	// A save file from earlier runs: 41 starts, 7 clicks
	for (i = 0; i < 32768; i = i + 1) h.sav[i] = 8'h00;
	h.sav[0] = "M";
	h.sav[1] = "R";
	h.sav[2] = 8'd41;
	h.sav[4] = 8'd7;
	h.sav_size = 32768;
	h.sav_mount = 1'b1;

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- download system.R88 (%0d bytes)", size);
	h.download(size);
	wait (h.running);
	wait (h.dut.vdp.ctrl[3]);		// sprites on: the demo has drawn everything

	$display("--- start");
	h.wait_frames(3);
	h.save_ppm("system.ppm");
	h.check("start counted", save16(2), 16'd42);
	h.check("clicks as saved", save16(4), 16'd7);
	find_cursor;
	$display("cursor at %0d, %0d", cur_x, cur_y);
	h.check("cursor in the middle", cur_x == 156 && cur_y == 116, 1);

	$display("--- mouse");
	mouse(40, 20, 3'd0);
	h.wait_frames(2);
	find_cursor;
	$display("cursor at %0d, %0d", cur_x, cur_y);
	h.check("cursor X follows", peek16(POS_X), 16'd196);
	h.check("cursor Y follows", peek16(POS_Y), 16'd136);
	h.check("sprite moved", cur_x == 196 && cur_y == 136, 1);
	mouse(-120, -120, 3'd0);
	mouse(-120, -120, 3'd0);
	h.wait_frames(2);
	h.check("stops at the left edge", peek16(POS_X), 16'd0);
	h.check("stops at the top", peek16(POS_Y), 16'd0);
	mouse(127, 127, 3'd0);
	mouse(127, 127, 3'd0);
	mouse(127, 127, 3'd0);
	h.wait_frames(2);
	h.check("stops at the right edge", peek16(POS_X), 16'd312);
	h.check("stops at the bottom", peek16(POS_Y), 16'd232);

	$display("--- click");
	mouse(0, 0, 3'd1);
	h.wait_frames(2);
	mouse(0, 0, 3'd0);
	h.wait_frames(1);
	h.check("click counted", save16(4), 16'd8);

	$display("--- NMI timer");
	h1 = h.chip.peek(HUND);
	h.wait_frames(6);					// 100 ms
	h2 = h.chip.peek(HUND);
	$display("hundredths %0d, then %0d", h1, h2);
	h.check("10 ms ticks", ((h2 - h1 + 100) % 100) >= 9 && ((h2 - h1 + 100) % 100) <= 11, 1);

	$display("--- save file");
	i = 0;
	while ((h.sav_wr_blocks == 0 || h.saving) && i < 3_000_000) begin
		@(posedge h.clk);
		i = i + 1;
	end
	h.check("written back", h.sav_wr_blocks >= 64, 1);
	h.check("starts in the file", {h.sav[3], h.sav[2]}, 16'd42);
	h.check("clicks in the file", {h.sav[5], h.sav[4]}, 16'd8);

	h.report;
end

endmodule
