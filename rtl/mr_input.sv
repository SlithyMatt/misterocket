// MiSTeRocket - Input
//
// Registers ($FEC0 + reg_addr):
//   $00 + 4n   JOYn_L     player n (0-5) buttons, 1 = pressed: bit 0 right,
//                         1 left, 2 down, 3 up, 4 A, 5 B, 6 X, 7 Y
//   $01 + 4n   JOYn_H     bit 0 L, 1 R, 2 Select, 3 Start; bits 7-4 are 0
//   $02 + 4n   JOYn_AX    left analog stick X, signed -127..127
//   $03 + 4n   JOYn_AY    left analog stick Y, signed -127..127
//   $18        KBD_DATA   read: oldest byte in the keyboard FIFO (0 if empty)
//   $19        KBD_STATUS bit 0: data ready, bit 2: overflow (bytes were lost).
//                         Any write clears the overflow bit.
//
// The keyboard FIFO holds 16 bytes of raw PS/2 set 2 scan codes, rebuilt from
// MiSTer's key events: E0 for an extended key, F0 for a release, then the
// key's code.

module mr_input (
	input             clk,
	input             reset,

	input      [31:0] joy0, joy1, joy2, joy3, joy4, joy5,
	input      [15:0] ana0, ana1, ana2, ana3, ana4, ana5,	// [15:8] Y, [7:0] X
	input      [10:0] ps2_key,

	input       [5:0] reg_addr,
	input             reg_we,
	input             reg_rd,		// pulse: a CPU read of this register completed
	input       [7:0] reg_wdata,
	output reg  [7:0] reg_rdata,

	output            kbd_ready		// FIFO not empty (keyboard IRQ source)
);

// ---------------------------------------------------------------------------
// Controllers
// ---------------------------------------------------------------------------
reg [15:0] joy_btn;
reg [15:0] joy_ana;
always @(*) begin
	case (reg_addr[4:2])
		3'd0: begin joy_btn = {4'd0, joy0[11:0]}; joy_ana = ana0; end
		3'd1: begin joy_btn = {4'd0, joy1[11:0]}; joy_ana = ana1; end
		3'd2: begin joy_btn = {4'd0, joy2[11:0]}; joy_ana = ana2; end
		3'd3: begin joy_btn = {4'd0, joy3[11:0]}; joy_ana = ana3; end
		3'd4: begin joy_btn = {4'd0, joy4[11:0]}; joy_ana = ana4; end
		default: begin joy_btn = {4'd0, joy5[11:0]}; joy_ana = ana5; end
	endcase
end

// ---------------------------------------------------------------------------
// Keyboard FIFO
// ---------------------------------------------------------------------------
reg [7:0] fifo [0:15];
reg [3:0] wp = 4'd0, rp = 4'd0;
reg [4:0] count = 5'd0;
reg       overflow = 1'b0;
assign kbd_ready = (count != 5'd0);

// Bytes waiting to be pushed for the current key event: E0, F0, code
reg       old_toggle = 1'b0;
reg       q_e0 = 1'b0, q_f0 = 1'b0, q_code = 1'b0;
reg [7:0] code = 8'h00;

wire       pop = reg_rd && (reg_addr == 6'h18) && kbd_ready;
wire       push = q_e0 || q_f0 || q_code;
wire [7:0] push_byte = q_e0 ? 8'hE0 : (q_f0 ? 8'hF0 : code);
wire       push_ok = push && (count != 5'd16 || pop);

always @(posedge clk) begin
	if (reset) begin
		wp <= 4'd0;
		rp <= 4'd0;
		count <= 5'd0;
		overflow <= 1'b0;
		q_e0 <= 1'b0;
		q_f0 <= 1'b0;
		q_code <= 1'b0;
		old_toggle <= ps2_key[10];
	end
	else begin
		old_toggle <= ps2_key[10];
		if (ps2_key[10] != old_toggle) begin
			// A new event replaces any bytes of the previous one still queued
			// (they are pushed one per clock, so this cannot happen in practice)
			q_e0 <= ps2_key[8];
			q_f0 <= ~ps2_key[9];
			q_code <= 1'b1;
			code <= ps2_key[7:0];
		end
		else if (push) begin
			if (q_e0) q_e0 <= 1'b0;
			else if (q_f0) q_f0 <= 1'b0;
			else q_code <= 1'b0;
		end

		if (push_ok) begin
			fifo[wp] <= push_byte;
			wp <= wp + 4'd1;
		end
		else if (push) overflow <= 1'b1;
		if (pop) rp <= rp + 4'd1;
		count <= count + (push_ok ? 5'd1 : 5'd0) - (pop ? 5'd1 : 5'd0);

		if (reg_we && reg_addr == 6'h19) overflow <= 1'b0;
	end
end

// ---------------------------------------------------------------------------
// Register reads
// ---------------------------------------------------------------------------
always @(*) begin
	if (reg_addr < 6'h18) begin
		case (reg_addr[1:0])
			2'd0: reg_rdata = joy_btn[7:0];
			2'd1: reg_rdata = joy_btn[15:8];
			2'd2: reg_rdata = joy_ana[7:0];
			default: reg_rdata = joy_ana[15:8];
		endcase
	end
	else if (reg_addr == 6'h18) reg_rdata = kbd_ready ? fifo[rp] : 8'h00;
	else if (reg_addr == 6'h19) reg_rdata = {5'd0, overflow, 1'b0, kbd_ready};
	else reg_rdata = 8'h00;
end

endmodule
