// Simulation stand-in for rtl/pll.v: 100 MHz and 50 MHz, in phase, locked
// after 1 us. (The real PLL is an altera_pll from the Quartus IP.)
`timescale 1ns/1ps
module pll (
	input  wire refclk,
	input  wire rst,
	output reg  outclk_0 = 1'b0,
	output reg  outclk_1 = 1'b0,
	output reg  locked = 1'b0
);
	always #5 outclk_0 = ~outclk_0;
	always #10 outclk_1 = ~outclk_1;
	initial #1000 locked = 1'b1;
endmodule
