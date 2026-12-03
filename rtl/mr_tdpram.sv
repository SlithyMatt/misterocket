// MiSTeRocket - true dual-port RAM, one clock
//
// Written to Intel's template so Quartus builds it from block RAM: each port
// reads and writes, and a write returns its new data on that port.

module mr_tdpram #(
	parameter DW = 8,
	parameter AW = 10
)(
	input               clk,

	input               we_a,
	input      [AW-1:0] addr_a,
	input      [DW-1:0] d_a,
	output reg [DW-1:0] q_a,

	input               we_b,
	input      [AW-1:0] addr_b,
	input      [DW-1:0] d_b,
	output reg [DW-1:0] q_b
);

reg [DW-1:0] ram [0:(1 << AW) - 1];

always @(posedge clk) begin
	if (we_a) begin
		ram[addr_a] <= d_a;
		q_a <= d_a;
	end
	else q_a <= ram[addr_a];
end

always @(posedge clk) begin
	if (we_b) begin
		ram[addr_b] <= d_b;
		q_b <= d_b;
	end
	else q_b <= ram[addr_b];
end

endmodule
