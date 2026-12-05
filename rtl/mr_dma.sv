// MiSTeRocket - DMA
//
// A channel that copies or fills bytes between physical addresses, given as
// a page and an offset like the MMU's (page $0000-$0FFF SDRAM, $8000-$800F
// VRAM, $8100-$8103 Save RAM, $8200-$8201 the sprite table and palette,
// $8300-$8301 the disk buffer; anything else reads $FF and ignores writes).
// The core has two. Each address is 29 bits, {page, offset}:
// stepping past the end of an 8 KB page carries into the page number.
//
// Registers ($FE20 + reg_addr for channel 0, $FEA0 + reg_addr for channel 1):
//   $00-$01  DMA_SRC     source offset (13 bits)
//   $02-$03  DMA_SRC_PG  source page
//   $04-$05  DMA_DST     destination offset (13 bits)
//   $06-$07  DMA_DST_PG  destination page
//   $08-$09  DMA_SRC_STEP  added to the source after each byte, signed; 1 at reset
//   $0A-$0B  DMA_DST_STEP  added to the destination, signed; 1 at reset
//   $0C-$0E  DMA_LEN     number of bytes (24 bits)
//   $0F      DMA_FILL    the byte written in fill mode
//   $10      DMA_CTRL    bit 0: fill (write DMA_FILL; the source is not used),
//                        bit 1: wait for the start of vertical blank
//   $11      DMA_START   write bit 0 = 1: start; 0: stop after the current byte.
//                        read: bit 7 busy, bit 6 waiting for vertical blank
// The address and length registers count as the transfer runs, so they read
// back its progress and, at the end, where it stopped. Don't write them while
// it is busy. `done` pulses when a transfer ends (not when it is stopped).
//
// Memory: SDRAM through the core's arbiter (sd_*: hold sd_req until sd_ack;
// sd_done pulses with sd_rdata when the access ends), and the VDP and Save
// RAM through the CPU's local port (l_*: hold l_req; l_grant says it was taken
// this clock; read data is on l_rdata two clocks after the grant).

module mr_dma (
	input             clk,
	input             reset,
	input             run,				// the CPU is running; DMA stops when it isn't
	input             vblank,				// pulse at the start of vertical blank

	input       [4:0] reg_addr,
	input             reg_we,
	input       [7:0] reg_wdata,
	output reg  [7:0] reg_rdata,

	output reg        sd_req = 1'b0,
	output reg        sd_we = 1'b0,
	output reg [24:0] sd_addr = 25'd0,
	output reg  [7:0] sd_wdata = 8'd0,
	input             sd_ack,
	input             sd_done,
	input       [7:0] sd_rdata,

	output reg        l_req = 1'b0,
	output reg  [1:0] l_tgt = 2'd0,		// 0: VRAM, 1: sprite table and palette, 2: Save RAM, 3: disk buffer
	output reg [16:0] l_addr = 17'd0,
	output reg        l_we = 1'b0,
	output reg  [7:0] l_wdata = 8'd0,
	input             l_grant,
	input       [7:0] l_rdata,

	output reg        done = 1'b0
);

reg [28:0] src = 29'd0, dst = 29'd0;
reg [15:0] src_step = 16'd1, dst_step = 16'd1;
reg [23:0] len = 24'd0;
reg  [7:0] fill = 8'd0;
reg        fill_mode = 1'b0, vb_mode = 1'b0;

// Regions: 0 SDRAM, 1 VRAM, 2 sprite table and palette, 3 Save RAM, 4 disk
// buffer, 7 open. Regions 1-4 are local-port targets 0-3.
localparam [2:0] R_OPEN = 3'd7;
function [2:0] region(input [28:0] a);
	if (a[28:25] == 4'h0) region = 3'd0;
	else if (a[28:17] == 12'h800) region = 3'd1;
	else if (a[28:14] == 15'h4100) region = 3'd2;
	else if (a[28:15] == 14'h2040) region = 3'd3;
	else if (a[28:14] == 15'h4180) region = 3'd4;
	else region = R_OPEN;
endfunction

// Local-port address for each region
function [16:0] laddr(input [2:0] r, input [28:0] a);
	case (r)
		3'd1: laddr = a[16:0];
		3'd3: laddr = {2'd0, a[14:0]};
		default: laddr = {3'd0, a[13:0]};
	endcase
endfunction

function [1:0] ltgt(input [2:0] r);
	ltgt = r[1:0] - 2'd1;
endfunction

localparam [2:0] S_IDLE = 3'd0, S_VB = 3'd1, S_RD = 3'd2, S_RD_SD = 3'd3,
                 S_RD_L = 3'd4, S_WR = 3'd5, S_WR_SD = 3'd6, S_WR_L = 3'd7;
reg  [2:0] st = S_IDLE;
reg  [7:0] data = 8'd0;
reg  [1:0] l_wait = 2'd0;			// clocks until local read data arrives
reg        stop = 1'b0;

wire [2:0] src_r = region(src);
wire [2:0] dst_r = region(dst);
wire       busy = (st != S_IDLE);

always @(posedge clk) begin
	done <= 1'b0;
	if (sd_ack) sd_req <= 1'b0;

	case (st)
		S_IDLE: ;

		S_VB: if (vblank) st <= S_RD;

		// Get the next byte, or end
		S_RD: begin
			if (len == 24'd0 || stop) begin
				if (!stop) done <= 1'b1;
				st <= S_IDLE;
			end
			else if (fill_mode || src_r == R_OPEN) begin
				data <= fill_mode ? fill : 8'hFF;
				st <= S_WR;
			end
			else if (src_r == 3'd0) begin
				sd_req <= 1'b1;
				sd_we <= 1'b0;
				sd_addr <= src[24:0];
				st <= S_RD_SD;
			end
			else begin
				l_req <= 1'b1;
				l_tgt <= ltgt(src_r);
				l_addr <= laddr(src_r, src);
				l_we <= 1'b0;
				l_wait <= 2'd0;
				st <= S_RD_L;
			end
		end

		S_RD_SD: if (sd_done) begin
			data <= sd_rdata;
			st <= S_WR;
		end

		S_RD_L: begin
			if (l_req) begin
				if (l_grant) begin
					l_req <= 1'b0;
					l_wait <= 2'd2;
				end
			end
			else if (l_wait != 2'd1) l_wait <= l_wait - 2'd1;
			else begin
				data <= l_rdata;
				st <= S_WR;
			end
		end

		// Write it, then step
		S_WR: begin
			if (dst_r == 3'd0) begin
				sd_req <= 1'b1;
				sd_we <= 1'b1;
				sd_addr <= dst[24:0];
				sd_wdata <= data;
				st <= S_WR_SD;
			end
			else if (dst_r != R_OPEN) begin
				l_req <= 1'b1;
				l_tgt <= ltgt(dst_r);
				l_addr <= laddr(dst_r, dst);
				l_we <= 1'b1;
				l_wdata <= data;
				st <= S_WR_L;
			end
			else st <= S_WR_L;		// open: nothing to write
		end

		S_WR_SD, S_WR_L: if ((st == S_WR_SD) ? sd_done : (!l_req || l_grant)) begin
			l_req <= 1'b0;
			if (!fill_mode) src <= src + {{13{src_step[15]}}, src_step};
			dst <= dst + {{13{dst_step[15]}}, dst_step};
			len <= len - 24'd1;
			st <= S_RD;
		end
	endcase

	// CPU writes (after the engine, so they win)
	if (reg_we) begin
		case (reg_addr)
			5'h00: src[7:0] <= reg_wdata;
			5'h01: src[12:8] <= reg_wdata[4:0];
			5'h02: src[20:13] <= reg_wdata;
			5'h03: src[28:21] <= reg_wdata;
			5'h04: dst[7:0] <= reg_wdata;
			5'h05: dst[12:8] <= reg_wdata[4:0];
			5'h06: dst[20:13] <= reg_wdata;
			5'h07: dst[28:21] <= reg_wdata;
			5'h08: src_step[7:0] <= reg_wdata;
			5'h09: src_step[15:8] <= reg_wdata;
			5'h0A: dst_step[7:0] <= reg_wdata;
			5'h0B: dst_step[15:8] <= reg_wdata;
			5'h0C: len[7:0] <= reg_wdata;
			5'h0D: len[15:8] <= reg_wdata;
			5'h0E: len[23:16] <= reg_wdata;
			5'h0F: fill <= reg_wdata;
			5'h10: begin
				fill_mode <= reg_wdata[0];
				vb_mode <= reg_wdata[1];
			end
			5'h11: begin
				if (reg_wdata[0]) begin
					if (!busy) begin
						st <= vb_mode ? S_VB : S_RD;
						stop <= 1'b0;
					end
				end
				else if (st == S_VB) st <= S_IDLE;
				else if (busy) stop <= 1'b1;
			end
			default: ;
		endcase
	end

	if (reset || !run) begin
		// An SDRAM access in flight still ends with sd_done, which the core
		// counts against DMA; nothing here waits for it
		st <= S_IDLE;
		sd_req <= 1'b0;
		l_req <= 1'b0;
		stop <= 1'b0;
	end
	if (reset) begin
		src <= 29'd0;
		dst <= 29'd0;
		src_step <= 16'd1;
		dst_step <= 16'd1;
		len <= 24'd0;
		fill <= 8'd0;
		fill_mode <= 1'b0;
		vb_mode <= 1'b0;
	end
end

always @(*) begin
	case (reg_addr)
		5'h00: reg_rdata = src[7:0];
		5'h01: reg_rdata = {3'd0, src[12:8]};
		5'h02: reg_rdata = src[20:13];
		5'h03: reg_rdata = src[28:21];
		5'h04: reg_rdata = dst[7:0];
		5'h05: reg_rdata = {3'd0, dst[12:8]};
		5'h06: reg_rdata = dst[20:13];
		5'h07: reg_rdata = dst[28:21];
		5'h08: reg_rdata = src_step[7:0];
		5'h09: reg_rdata = src_step[15:8];
		5'h0A: reg_rdata = dst_step[7:0];
		5'h0B: reg_rdata = dst_step[15:8];
		5'h0C: reg_rdata = len[7:0];
		5'h0D: reg_rdata = len[15:8];
		5'h0E: reg_rdata = len[23:16];
		5'h0F: reg_rdata = fill;
		5'h10: reg_rdata = {6'd0, vb_mode, fill_mode};
		5'h11: reg_rdata = {busy, st == S_VB, 6'd0};
		default: reg_rdata = 8'h00;
	endcase
end

endmodule
