// MiSTeRocket - behavioral model of the MiSTer SDRAM (16M x 16, 4 banks)
//
// Checks the command protocol and the main timing parameters, counting each
// violation in `errors`:
//   - initialization: no command before T_INIT, precharge and two refreshes
//     before LOAD MODE, LOAD MODE before the first ACTIVE; mode must be
//     CAS latency 2, burst length 1
//   - ACTIVE only on an idle bank; READ/WRITE only on an open bank, at least
//     tRCD after ACTIVE; ACTIVE to ACTIVE on a bank at least tRC
//   - REFRESH only with all banks idle; nothing within tRFC of a REFRESH;
//     refreshes no more than T_REFI apart once running
//
// Read data (CAS latency 2) is driven on DQ only while it would be valid at
// the FPGA: from one clock after the READ plus tAC to two clocks after plus
// tOH, both delayed by T_BOARD for the round trip of the clock and data.
// Outside that window DQ is X, so a capture on the wrong clock reads X.
// T_BOARD is chosen within the range implied by the proven MiSTer
// controllers, which capture on this clock at both 86 and 107 MHz.
//
// Byte masks: on the MiSTer SDRAM boards the chips' DQML and DQMH pins are
// wired to A11 and A12, which are unused in READ and WRITE commands, so the
// model takes the masks from A11/A12 there. The FPGA's own DQML/DQMH pins
// reach the chips only on old boards; they must carry the same values.
//
// Only the first 2^WORDS_LOG2 words are stored; accesses above that count as
// errors. Memory starts as X: a program must not rely on SDRAM contents it
// did not load or write.

`timescale 1ns/1ps

module sdram_model #(
	parameter WORDS_LOG2 = 18,
	parameter real T_CK    = 10.0,
	parameter real T_AC    = 5.4,
	parameter real T_OH    = 2.7,
	parameter real T_BOARD = 5.0,
	parameter real T_INIT  = 100000.0,	// ns of power-up before the first command
	parameter real T_RCD   = 15.0,
	parameter real T_RC    = 60.0,
	parameter real T_RFC   = 60.0,
	parameter real T_REFI  = 7812.5
)(
	input         clk,
	input         cke,
	input         cs_n,
	input         ras_n,
	input         cas_n,
	input         we_n,
	input   [1:0] ba,
	input  [12:0] a,
	input         dqml,
	input         dqmh,
	inout  [15:0] dq
);

reg [15:0] mem [0:(1 << WORDS_LOG2) - 1];

integer errors = 0;
integer reads = 0, writes = 0, refreshes = 0;

reg        bank_open [0:3];
reg [12:0] bank_row  [0:3];
realtime   t_act     [0:3];
realtime   t_last_rfs = 0.0;
realtime   t_busy_until = 0.0;		// nothing may be issued before this (tRFC)
integer    init_pre = 0, init_rfs = 0;
reg        mode_set = 1'b0;
reg        running = 1'b0;			// first ACTIVE seen
integer    i;

reg [15:0] dq_drv = 16'hxxxx;
reg        dq_en = 1'b0;
assign dq = dq_en ? dq_drv : 16'hzzzz;

initial for (i = 0; i < 4; i = i + 1) begin
	bank_open[i] = 1'b0;
	t_act[i] = -1000.0;
end

task fail(input [8*48-1:0] msg);
	begin
		errors = errors + 1;
		if (errors <= 20) $display("SDRAM ERROR at %0t: %0s", $realtime, msg);
	end
endtask

function [23:0] word_of(input [12:0] row, input [1:0] bank, input [8:0] col);
	word_of = {row, bank, col};
endfunction

// Testbench access to the contents, by byte address
function [7:0] peek(input [24:0] byte_addr);
	reg [15:0] w;
	begin
		w = mem[byte_addr[WORDS_LOG2:1]];
		peek = byte_addr[0] ? w[15:8] : w[7:0];
	end
endfunction

task poke(input [24:0] byte_addr, input [7:0] value);
	begin
		if (byte_addr[0]) mem[byte_addr[WORDS_LOG2:1]][15:8] = value;
		else mem[byte_addr[WORDS_LOG2:1]][7:0] = value;
	end
endtask

wire [2:0] cmd = {ras_n, cas_n, we_n};
localparam [2:0] NOP = 3'b111, ACTIVE = 3'b011, READ = 3'b101, WRITE = 3'b100,
                 PRECHARGE = 3'b010, REFRESH = 3'b001, LOAD_MODE = 3'b000;

reg [23:0] w;

always @(posedge clk) begin
	if (!cke) fail("CKE low");
	if (!cs_n && cmd != NOP) begin
		if ($realtime < T_INIT) fail("command before power-up time");
		if ($realtime < t_busy_until) fail("command within tRFC of REFRESH");

		case (cmd)
			PRECHARGE: begin
				if (a[10]) for (i = 0; i < 4; i = i + 1) bank_open[i] = 1'b0;
				else bank_open[ba] = 1'b0;
				if (!mode_set) init_pre = init_pre + 1;
			end

			REFRESH: begin
				for (i = 0; i < 4; i = i + 1)
					if (bank_open[i]) fail("REFRESH with a bank open");
				if (running && ($realtime - t_last_rfs > T_REFI)) fail("refresh interval too long");
				t_last_rfs = $realtime;
				t_busy_until = $realtime + T_RFC;
				refreshes = refreshes + 1;
				if (!mode_set) begin
					if (init_pre == 0) fail("REFRESH before initial PRECHARGE");
					init_rfs = init_rfs + 1;
				end
			end

			LOAD_MODE: begin
				if (init_pre == 0 || init_rfs < 2) fail("LOAD MODE before PRECHARGE + 2 REFRESH");
				for (i = 0; i < 4; i = i + 1)
					if (bank_open[i]) fail("LOAD MODE with a bank open");
				if (a[6:4] != 3'd2) fail("mode: CAS latency is not 2");
				if (a[2:0] != 3'd0) fail("mode: burst length is not 1");
				mode_set = 1'b1;
			end

			ACTIVE: begin
				if (!mode_set) fail("ACTIVE before LOAD MODE");
				if (bank_open[ba]) fail("ACTIVE on an open bank");
				if ($realtime - t_act[ba] < T_RC) fail("ACTIVE to ACTIVE less than tRC");
				bank_open[ba] = 1'b1;
				bank_row[ba] = a;
				t_act[ba] = $realtime;
				if (!running) begin
					running = 1'b1;
					t_last_rfs = $realtime;
				end
			end

			READ, WRITE: begin
				if (!bank_open[ba]) fail("READ/WRITE on a closed bank");
				if ({dqmh, dqml} !== a[12:11]) fail("DQMH/DQML differ from A12/A11 at READ/WRITE");
				if ($realtime - t_act[ba] < T_RCD) fail("READ/WRITE less than tRCD after ACTIVE");
				w = word_of(bank_row[ba], ba, a[8:0]);
				if (w >= (1 << WORDS_LOG2)) fail("address beyond the model");
				else if (cmd == WRITE) begin
					// The chips' DQML/DQMH are wired to A11/A12 (see the header)
					if (!a[11]) mem[w][7:0] = dq[7:0];
					if (!a[12]) mem[w][15:8] = dq[15:8];
					writes = writes + 1;
				end
				else begin
					// Valid from one clock + tAC to two clocks + tOH, plus the board delay;
					// a byte masked by A11/A12 at the READ is not driven (X)
					dq_en <= #(T_CK + T_AC + T_BOARD) 1'b1;
					dq_drv <= #(T_CK + T_AC + T_BOARD) {a[12] ? 8'hxx : mem[w][15:8], a[11] ? 8'hxx : mem[w][7:0]};
					dq_drv <= #(2.0 * T_CK + T_OH + T_BOARD) 16'hxxxx;
					dq_en <= #(2.0 * T_CK + T_OH + T_BOARD + 1.0) 1'b0;
					reads = reads + 1;
				end
				if (a[10]) bank_open[ba] = 1'b0;		// auto-precharge
				else fail("READ/WRITE without auto-precharge");
			end

			default: fail("unsupported command");
		endcase
	end
end

endmodule
