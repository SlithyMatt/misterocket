// MiSTeRocket - SDRAM controller
//
// Byte-wide, single-requester controller for the MiSTer 32 MB SDRAM module
// (16M x 16, 4 banks x 8192 rows x 512 columns).
//
// Every access is a single ACTIVE + READ/WRITE with auto-precharge, so no row
// is ever left open and accesses are independent. The command timing follows
// the proven MiSTer controllers by Sorgelig (Genesis/NES cores): the SDRAM
// clock is clk inverted through a DDR output cell, CAS latency is 2, and read
// data is taken from the (fast input register) DQ pins three clocks after the
// READ command leaves its register. All SDRAM_* outputs are driven straight
// from registers so they pack into the I/O cells.
//
// Request interface: pulse `start` for one clock with addr/we/wdata valid
// while `busy` is low. `busy` rises on the next clock and falls with `done`,
// which pulses for one clock when the access completes; for a read, `rdata`
// is valid from then until the next read completes. A read takes 7 clocks
// from `start` to `done` when the controller is idle. Refresh is internal: a
// request that arrives while a refresh is due waits for it.
//
// Timing at 100 MHz (10 ns): ACTIVE -> READ/WRITE 2 clocks (tRCD 20 ns),
// ACTIVE -> next ACTIVE 7 clocks (tRC 70 ns), refresh every 750 clocks
// (7.5 us; 8192 rows in 61 ms).

module mr_sdram #(
	parameter INIT_WAIT = 15'd20000,		// clocks before initialization (200 us at 100 MHz)
	parameter REFRESH_INTERVAL = 10'd750
)(
	input             clk,
	input             reset,				// restarts initialization

	output reg        ready = 1'b0,		// initialization complete

	input             start,
	input             we,
	input      [24:0] addr,				// byte address
	input       [7:0] wdata,
	output      [7:0] rdata,
	output     [15:0] rword,				// the whole word of the last read (byte 0 in bits 7-0)
	output reg        busy = 1'b0,
	output reg        done = 1'b0,

	output            SDRAM_CLK,
	output            SDRAM_CKE,
	output reg [12:0] SDRAM_A = 13'd0,
	output reg  [1:0] SDRAM_BA = 2'd0,
	inout      [15:0] SDRAM_DQ,
	output reg        SDRAM_DQML = 1'b1,
	output reg        SDRAM_DQMH = 1'b1,
	output            SDRAM_nCS,
	output reg        SDRAM_nRAS = 1'b1,
	output reg        SDRAM_nCAS = 1'b1,
	output reg        SDRAM_nWE = 1'b1
);

assign SDRAM_nCS = 1'b0;
assign SDRAM_CKE = 1'b1;

// Mode register: burst length 1, sequential, CAS latency 2, single writes
localparam [12:0] MODE = 13'b000_1_00_010_0_000;

localparam [2:0] CMD_NOP       = 3'b111;
localparam [2:0] CMD_ACTIVE    = 3'b011;
localparam [2:0] CMD_READ      = 3'b101;
localparam [2:0] CMD_WRITE     = 3'b100;
localparam [2:0] CMD_PRECHARGE = 3'b010;
localparam [2:0] CMD_REFRESH   = 3'b001;
localparam [2:0] CMD_LOAD_MODE = 3'b000;

// Access sequence: one state per clock, START issues ACTIVE (or REFRESH),
// CONT issues READ/WRITE, READY captures read data. LAST returns to idle.
localparam [2:0] ST_IDLE  = 3'd0;
localparam [2:0] ST_START = 3'd1;
localparam [2:0] ST_CONT  = 3'd3;			// START + tRCD (2 clocks)
localparam [2:0] ST_READY = 3'd6;			// CONT + CAS latency + 1
localparam [2:0] ST_LAST  = 3'd6;

// ---------------------------------------------------------------------------
// Initialization: wait, precharge all, 8 refreshes, load mode
// ---------------------------------------------------------------------------
reg [14:0] init_wait = 15'd0;
reg  [3:0] init_step = 4'd0;				// 0 precharge, 1-8 refresh, 9 mode, 10 done
reg        init_go = 1'b0;

// ---------------------------------------------------------------------------
// Request and sequencing
// ---------------------------------------------------------------------------
reg  [2:0] state = ST_IDLE;
reg  [9:0] rfs_cnt = 10'd0;
reg        rfs_due = 1'b0;

reg        pend = 1'b0;						// request accepted, not yet started
reg        p_we = 1'b0;
reg [24:0] p_addr = 25'd0;
reg  [7:0] p_wdata = 8'h00;

reg        is_access = 1'b0;				// current sequence is a read/write (vs refresh/init)
reg  [2:0] start_cmd = CMD_NOP;			// command for ST_START (init/refresh/active)

// DQ: one output-enable register per pin so each packs into its I/O cell
reg [15:0] dq_out = 16'h0000;
reg [15:0] dq_oe = 16'h0000;
genvar gi;
generate
	for (gi = 0; gi < 16; gi = gi + 1) begin : dq_buf
		assign SDRAM_DQ[gi] = dq_oe[gi] ? dq_out[gi] : 1'bz;
	end
endgenerate

// Read data: the whole word is captured straight from the pins (so it packs
// into the fast input registers), and the byte is selected afterwards
reg [15:0] dq_in = 16'h0000;
reg        rd_hi = 1'b0;
assign rdata = rd_hi ? dq_in[15:8] : dq_in[7:0];
assign rword = dq_in;

// Word address split: row = word[23:11], bank = word[10:9], column = word[8:0]
wire [23:0] p_word = p_addr[24:1];

always @(posedge clk) begin
	done <= 1'b0;
	{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} <= CMD_NOP;
	dq_oe <= 16'h0000;

	if (rfs_cnt == REFRESH_INTERVAL) begin
		rfs_cnt <= 10'd0;
		rfs_due <= 1'b1;
	end
	else rfs_cnt <= rfs_cnt + 10'd1;

	// Accept a request at any time when not busy. If the controller is idle
	// and no refresh is due, the access starts at once (ACTIVE on the next
	// clock); otherwise it waits in `pend`.
	if (start && !busy) begin
		busy <= 1'b1;
		p_we <= we;
		p_addr <= addr;
		p_wdata <= wdata;
		if (state == ST_IDLE && ready && !rfs_due) begin
			is_access <= 1'b1;
			start_cmd <= CMD_ACTIVE;
			state <= ST_START;
		end
		else pend <= 1'b1;
	end

	if (reset) begin
		ready <= 1'b0;
		init_wait <= 15'd0;
		init_step <= 4'd0;
		init_go <= 1'b0;
		state <= ST_IDLE;
		busy <= 1'b0;
		pend <= 1'b0;
		rfs_due <= 1'b0;
		SDRAM_DQML <= 1'b1;
		SDRAM_DQMH <= 1'b1;
	end
	else begin
		case (state)
			ST_IDLE: begin
				if (!ready) begin
					if (!init_go) begin
						if (init_wait == INIT_WAIT) init_go <= 1'b1;
						else init_wait <= init_wait + 15'd1;
					end
					else begin
						is_access <= 1'b0;
						if (init_step == 4'd0) start_cmd <= CMD_PRECHARGE;
						else if (init_step == 4'd9) start_cmd <= CMD_LOAD_MODE;
						else start_cmd <= CMD_REFRESH;
						state <= ST_START;
					end
				end
				else if (rfs_due) begin
					rfs_due <= 1'b0;
					is_access <= 1'b0;
					start_cmd <= CMD_REFRESH;
					state <= ST_START;
				end
				else if (pend) begin
					pend <= 1'b0;
					is_access <= 1'b1;
					start_cmd <= CMD_ACTIVE;
					state <= ST_START;
				end
			end

			ST_START: begin
				{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} <= start_cmd;
				SDRAM_BA <= is_access ? p_word[10:9] : 2'b00;
				case (start_cmd)
					CMD_ACTIVE:    SDRAM_A <= p_word[23:11];
					CMD_PRECHARGE: SDRAM_A <= 13'b0010000000000;	// A10: all banks
					CMD_LOAD_MODE: SDRAM_A <= MODE;
					default:       SDRAM_A <= 13'd0;
				endcase
				state <= state + 3'd1;
			end

			ST_CONT: begin
				if (is_access) begin
					{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} <= p_we ? CMD_WRITE : CMD_READ;
					// A10 = auto-precharge; column in A8-A0
					// Writes mask the other byte; reads take both. The masks go on
					// A12 (DQMH) and A11 (DQML) as well as the DQM pins: on the
					// MiSTer SDRAM boards the chips' DQM pins are wired to A12/A11.
					SDRAM_A <= {p_we & ~p_addr[0], p_we & p_addr[0], 1'b1, 1'b0, p_word[8:0]};
					SDRAM_DQML <= p_we & p_addr[0];
					SDRAM_DQMH <= p_we & ~p_addr[0];
					dq_out <= {p_wdata, p_wdata};
					dq_oe <= {16{p_we}};
				end
				state <= state + 3'd1;
			end

			ST_READY: begin		// also ST_LAST
				if (is_access) begin
					if (!p_we) begin
						dq_in <= SDRAM_DQ;
						rd_hi <= p_addr[0];
					end
					busy <= 1'b0;
					done <= 1'b1;
				end
				else if (!ready) begin
					if (init_step == 4'd9) ready <= 1'b1;
					init_step <= init_step + 4'd1;
				end
				state <= ST_IDLE;
			end

			default: state <= state + 3'd1;
		endcase
	end
end

// ---------------------------------------------------------------------------
// SDRAM clock: clk inverted, from a DDR output register
// ---------------------------------------------------------------------------
`ifdef SIMULATION
assign SDRAM_CLK = ~clk;
`else
altddio_out #(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
) sdramclk_ddr (
	.datain_h(1'b0),
	.datain_l(1'b1),
	.outclock(clk),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);
`endif

endmodule
