// MiSTeRocket - bring-up test testbench
//
// Loads build/bringup.R88 (demo/bringup.asm) and follows the backdrop color it
// sets as it goes through its checks: red, blue, cyan, then green once 30
// frame interrupts have arrived. Then a controller button must show white,
// and releasing it green again. From the sim directory:
//   make bringup

`timescale 1ns/1ps

module tb_bringup;

harness h();

localparam [7:0] RED = 8'hE0, BLUE = 8'h03, CYAN = 8'h1F, GREEN = 8'h1C, WHITE = 8'hFF;

wire [7:0] backdrop = h.dut.vdp.backdrop;

// Log every color the program shows
always @(backdrop) if (h.running) $display("  backdrop %h at %0t", backdrop, $realtime);

integer fd, size;

initial begin
	fd = $fopen("build/bringup.R88", "rb");
	if (fd == 0) begin
		$display("FAIL: can't open build/bringup.R88");
		$finish;
	end
	size = $fread(h.file, fd);
	$fclose(fd);

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- download bringup.R88 (%0d bytes)", size);
	h.download(size);
	wait (h.running);

	$display("--- checks before the interrupts");
	h.wait_frames(1);
	h.check("layer 0 off", h.dut.vdp.ctrl[0], 0);
	h.check("cyan: data reads, SDRAM write, call", backdrop, CYAN);

	$display("--- 30 frame interrupts");
	h.wait_frames(31);
	h.check("green: frame interrupts", backdrop, GREEN);

	$display("--- input");
	h.joy0 <= 32'h0000_0010;		// A pressed
	h.wait_frames(2);
	h.check("white while a button is down", backdrop, WHITE);
	h.joy0 <= 32'h0000_0000;
	h.wait_frames(2);
	h.check("green after the button is released", backdrop, GREEN);

	h.report;
end

endmodule
