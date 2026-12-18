// MiSTeRocket - audio processing unit
//
// Three sources, mixed to 16-bit stereo at 48828 Hz (100 MHz / 2048):
//   PSG  16 voices: pulse (with a width), sawtooth, triangle or noise, with a
//        16-bit frequency, a 6-bit volume and left/right enables. The
//        waveforms and frequency scale are the Rocket88 Computer's: a voice
//        plays at frequency * 48828 / 65536 Hz (0.745 Hz per step).
//   FM   a YM2151, jotego's jt51, clocked at 3.579545 MHz
//   PCM  8 channels of 8- or 16-bit signed samples read from SDRAM, each with
//        a start, length and loop point, a 4.12 pitch step and left/right
//        volumes. A channel's end flag is set each time it reaches its end.
// Each group has a mixer volume, and the sum is saturated to 16 bits.
//
// Registers (reg_addr = I/O address - $FE80):
//   $00 PSG_SEL    voice for $01-$05 (0-15)
//   $01 PSG_FREQ_L $02 PSG_FREQ_H
//   $03 PSG_VOL    bits 5-0 volume, 6 left on, 7 right on
//   $04 PSG_WAVE   bits 1-0: 0 pulse, 1 sawtooth, 2 triangle, 3 noise
//   $05 PSG_WIDTH  pulse width: high while the phase's top byte < this ($80)
//   $08 MIX_PSG    $09 MIX_FM   $0A MIX_PCM   group volumes ($FF = full)
//   $0C FM_ADDR    write: YM2151 register number; read: status
//   $0D FM_DATA    write: YM2151 register data;   read: status
//                  status: bit 7 busy, bit 1 timer B, bit 0 timer A
//   $10 PCM_SEL    channel for $11-$1E (0-7)
//   $11-$13 PCM_START  SDRAM byte address of the first sample
//   $14-$16 PCM_LEN    length in samples
//   $17-$19 PCM_LOOP   sample where a looping channel starts again
//   $1A-$1B PCM_PITCH  samples per output sample, 4.12 ($1000 = 48828 Hz)
//   $1C PCM_VOL_L  $1D PCM_VOL_R
//   $1E PCM_CTRL   bit 0 play (write 1: start from the first sample; 0: stop;
//                  reads 1 while playing), bit 1 loop, bit 2 16-bit samples
//   $1F PCM_END    bit n: channel n reached its end (write 1 to clear)
//
// PCM samples are fetched through `pcm_req`: hold it with `pcm_addr` until
// `pcm_ack`; `pcm_done` pulses when `pcm_word` holds the 16-bit word that
// contains the byte at pcm_addr (the byte at an even address in bits 7-0).

module mr_apu (
	input             clk,
	input             reset,
	input             run,				// a program is running; otherwise silent and idle

	input       [5:0] reg_addr,
	input             reg_we,
	input       [7:0] reg_wdata,
	output reg  [7:0] reg_rdata,

	output reg        pcm_req = 1'b0,
	output reg [24:0] pcm_addr = 25'd0,
	input             pcm_ack,
	input             pcm_done,
	input      [15:0] pcm_word,

	output            pcm_irq,			// a PCM end flag is set
	output            fm_irq,			// a YM2151 timer flag (as enabled in its register $14)

	output reg [15:0] audio_l = 16'd0,
	output reg [15:0] audio_r = 16'd0
);

integer i;

// ---------------------------------------------------------------------------
// Sample clock: one output sample every 2048 clocks
// ---------------------------------------------------------------------------
reg [10:0] tick = 11'd0;
always @(posedge clk) tick <= tick + 11'd1;

// ---------------------------------------------------------------------------
// Registers
// ---------------------------------------------------------------------------
reg  [3:0] psg_sel = 4'd0;
reg [15:0] psg_freq [0:15];
reg  [7:0] psg_vol [0:15];
reg  [1:0] psg_wave [0:15];
reg  [7:0] psg_width [0:15];

reg  [7:0] mix_psg = 8'hFF, mix_fm = 8'hFF, mix_pcm = 8'hFF;

reg  [2:0] pcm_sel = 3'd0;
reg [23:0] pcm_start [0:7];
reg [23:0] pcm_len [0:7];
reg [23:0] pcm_loop [0:7];
reg [15:0] pcm_pitch [0:7];
reg  [7:0] pcm_vol_l [0:7];
reg  [7:0] pcm_vol_r [0:7];
reg  [7:0] pcm_play = 8'd0, pcm_lp = 8'd0, pcm_16 = 8'd0;
reg  [7:0] pcm_end = 8'd0;
reg [35:0] pcm_pos [0:7];			// 24.12

initial begin
	for (i = 0; i < 16; i = i + 1) begin
		psg_freq[i] = 16'd0;
		psg_vol[i] = 8'd0;
		psg_wave[i] = 2'd0;
		psg_width[i] = 8'h80;
	end
	for (i = 0; i < 8; i = i + 1) begin
		pcm_start[i] = 24'd0;
		pcm_len[i] = 24'd0;
		pcm_loop[i] = 24'd0;
		pcm_pitch[i] = 16'h1000;
		pcm_vol_l[i] = 8'd0;
		pcm_vol_r[i] = 8'd0;
		pcm_pos[i] = 36'd0;
	end
end

assign pcm_irq = |pcm_end;

// ---------------------------------------------------------------------------
// FM: jt51 with clock enables at 3.579545 MHz (cen) and half that (cen_p1)
// ---------------------------------------------------------------------------
reg  [31:0] fm_phase = 32'd0;
reg         fm_cen = 1'b0, fm_cen_p1 = 1'b0, fm_half = 1'b0;
always @(posedge clk) begin
	{fm_cen, fm_phase} <= {1'b0, fm_phase} + 33'd153740287;	// 3579545 / 100e6 * 2^32
	fm_cen_p1 <= 1'b0;
	if ({1'b0, fm_phase} + 33'd153740287 > 33'hFFFFFFFF) begin
		fm_half <= ~fm_half;
		fm_cen_p1 <= fm_half;
	end
end

// jt51's shift registers take their reset values only while reset is held
// for a whole pass through them, so its reset lasts 128 of its cycles
// (about 70 us). Writes are ignored and the status reads busy until then.
reg  [6:0] fm_rst_cnt = 7'd127;
wire       fm_rst = fm_rst_cnt != 7'd0;
always @(posedge clk) begin
	if (reset) fm_rst_cnt <= 7'd127;
	else if (fm_rst && fm_cen_p1) fm_rst_cnt <= fm_rst_cnt - 7'd1;
end

wire        fm_we = reg_we && (reg_addr[5:1] == 5'b00110) && !fm_rst;	// $0C, $0D
wire  [7:0] fm_dout;
wire        fm_irq_n;
wire signed [15:0] fm_l, fm_r;
assign fm_irq = ~fm_irq_n;

jt51 fm (
	.rst(fm_rst),
	.clk(clk),
	.cen(fm_cen),
	.cen_p1(fm_cen_p1),
	.cs_n(~fm_we),
	.wr_n(~fm_we),
	.a0(reg_addr[0]),
	.din(reg_wdata),
	.dout(fm_dout),
	.ct1(),
	.ct2(),
	.irq_n(fm_irq_n),
	.sample(),
	.left(),
	.right(),
	.xleft(fm_l),
	.xright(fm_r)
);

// jt51 sets its busy flag only for a write that coincides with its clock
// enable, so the flag is kept here: busy for 32 of its cycles after a data
// write, as on the YM2151
reg  [5:0] fm_busy = 6'd0;
always @(posedge clk) begin
	if (reset) fm_busy <= 6'd0;
	else if (fm_we && reg_addr[0]) fm_busy <= 6'd33;
	else if (fm_cen_p1 && fm_busy != 6'd0) fm_busy <= fm_busy - 6'd1;
end
wire [7:0] fm_status = {fm_busy != 6'd0 || fm_rst, 5'd0, fm_dout[1:0]};

// ---------------------------------------------------------------------------
// PSG: the 16 voices are updated one per clock at the start of each sample
// ---------------------------------------------------------------------------
reg [15:0] psg_acc [0:15];
reg [16:0] psg_lfsr [0:15];
initial for (i = 0; i < 16; i = i + 1) begin
	psg_acc[i] = 16'd0;
	psg_lfsr[i] = 17'h1FFFF;
end

// Three stages, one voice per clock: (1) the waveform level from the phase,
// and the phase and noise update; (2) times the volume; (3) added to the mix
reg  [4:0] pv = 5'd16;				// voice in stage 1; 16 = done
reg  [7:0] s1_w = 8'd0;
reg  [5:0] s1_vol = 6'd0;
reg  [1:0] s1_pan = 2'd0, s2_pan = 2'd0;
reg signed [15:0] s2_lvl = 16'sd0;
reg signed [17:0] psg_sum_l = 18'sd0, psg_sum_r = 18'sd0;
reg signed [17:0] psg_l = 18'sd0, psg_r = 18'sd0;

wire  [3:0] pvi = pv[3:0];
wire [15:0] pa = psg_acc[pvi];
wire [16:0] pa_next = {1'b0, pa} + {1'b0, psg_freq[pvi]};
reg   [7:0] pw;
always @(*) begin
	case (psg_wave[pvi])
		2'd0: pw = (pa[15:8] < psg_width[pvi]) ? 8'hFF : 8'h00;
		2'd1: pw = pa[15:8];
		2'd2: pw = pa[15] ? ~pa[14:7] : pa[14:7];
		default: pw = psg_lfsr[pvi][7:0];
	endcase
end

always @(posedge clk) begin
	// Stage 1
	s1_pan <= 2'b00;
	if (tick == 11'd0) pv <= 5'd0;
	else if (!pv[4]) begin
		psg_acc[pvi] <= pa_next[15:0];
		// Noise steps each time the phase passes half way
		if (pa[15] != pa_next[15])
			psg_lfsr[pvi] <= {psg_lfsr[pvi][15:0], psg_lfsr[pvi][16] ^ psg_lfsr[pvi][13]};
		s1_w <= pw;
		s1_vol <= psg_vol[pvi][5:0];
		s1_pan <= psg_vol[pvi][7:6];
		pv <= pv + 5'd1;
	end

	// Stage 2: (waveform - 128) * volume
	s2_lvl <= ($signed({1'b0, s1_w}) - 9'sd128) * $signed({1'b0, s1_vol});
	s2_pan <= s1_pan;

	// Stage 3
	if (tick == 11'd0) begin
		psg_sum_l <= 18'sd0;
		psg_sum_r <= 18'sd0;
	end
	else begin
		if (s2_pan[0]) psg_sum_l <= psg_sum_l + s2_lvl;
		if (s2_pan[1]) psg_sum_r <= psg_sum_r + s2_lvl;
	end
	if (tick == 11'd24) begin
		psg_l <= psg_sum_l;
		psg_r <= psg_sum_r;
	end
end

// ---------------------------------------------------------------------------
// PCM: each channel in turn, once per sample: check for its end, fetch the
// sample at its position, advance, and mix
// ---------------------------------------------------------------------------
localparam [2:0] C_IDLE = 3'd0, C_CHECK = 3'd1, C_FETCH = 3'd2, C_MIX = 3'd3, C_DONE = 3'd4, C_LOAD = 3'd5;
reg  [2:0] cs = C_IDLE;
reg  [2:0] pc = 3'd0;
reg signed [15:0] smp = 16'sd0;
reg signed [27:0] pcm_sum_l = 28'sd0, pcm_sum_r = 28'sd0;
reg signed [19:0] pcm_l = 20'sd0, pcm_r = 20'sd0;

wire [35:0] cpos = pcm_pos[pc];

// The channel's settings, latched in C_LOAD so that C_CHECK's arithmetic
// starts from registers rather than through the channel select. A CPU write
// to the PCM registers in C_LOAD makes C_CHECK load them again.
reg [35:0] r_pos = 36'd0;
reg [23:0] r_start = 24'd0, r_len = 24'd0, r_loop = 24'd0;
reg        r_play = 1'b0, r_lp = 1'b0, r_16 = 1'b0, r_stale = 1'b0;
wire [23:0] cint = r_pos[35:12];
wire        cstart = (tick == 11'd32);

// The channel's volumes, registered so that C_MIX's multiply and add don't
// share a clock with the channel select. pc last changed at least two clocks
// before C_MIX, so these are always the current channel's.
reg  [7:0] r_vol_l = 8'd0, r_vol_r = 8'd0;
always @(posedge clk) begin
	r_vol_l <= pcm_vol_l[pc];
	r_vol_r <= pcm_vol_r[pc];
end

// CPU register write strobes
wire w_pcm = reg_we && reg_addr[5:4] == 2'b01;

always @(posedge clk) begin
	case (cs)
		C_IDLE: begin
			pcm_req <= 1'b0;
			if (cstart && run) begin
				pc <= 3'd0;
				pcm_sum_l <= 28'sd0;
				pcm_sum_r <= 28'sd0;
				cs <= C_LOAD;
			end
		end

		C_LOAD: begin
			r_pos <= cpos;
			r_start <= pcm_start[pc];
			r_len <= pcm_len[pc];
			r_loop <= pcm_loop[pc];
			r_play <= pcm_play[pc];
			r_lp <= pcm_lp[pc];
			r_16 <= pcm_16[pc];
			r_stale <= w_pcm;
			cs <= C_CHECK;
		end

		C_CHECK: begin
			smp <= 16'sd0;
			if (r_stale) cs <= C_LOAD;
			else if (!r_play) cs <= C_MIX;
			else if (cint >= r_len) begin
				// The end: go round again from the loop point, or stop
				pcm_end[pc] <= 1'b1;
				if (r_lp && r_loop < r_len) begin
					pcm_pos[pc] <= {cint - r_len + r_loop, r_pos[11:0]};
					cs <= C_LOAD;
				end
				else begin
					pcm_play[pc] <= 1'b0;
					cs <= C_MIX;
				end
			end
			else begin
				pcm_addr <= {1'b0, r_start} + (r_16 ? {cint, 1'b0} : {1'b0, cint});
				pcm_req <= 1'b1;
				cs <= C_FETCH;
			end
		end

		C_FETCH: begin
			if (pcm_ack) pcm_req <= 1'b0;
			if (pcm_done) begin
				if (pcm_16[pc]) smp <= pcm_word;
				else smp <= {pcm_addr[0] ? pcm_word[15:8] : pcm_word[7:0], 8'h00};
				pcm_pos[pc] <= cpos + {20'd0, pcm_pitch[pc]};
				cs <= C_MIX;
			end
		end

		C_MIX: begin
			pcm_sum_l <= pcm_sum_l + smp * $signed({1'b0, r_vol_l});
			pcm_sum_r <= pcm_sum_r + smp * $signed({1'b0, r_vol_r});
			pc <= pc + 3'd1;
			cs <= (pc == 3'd7) ? C_DONE : C_LOAD;
		end

		default: begin		// C_DONE
			pcm_l <= pcm_sum_l[27:8];
			pcm_r <= pcm_sum_r[27:8];
			cs <= C_IDLE;
		end
	endcase

	if (!run) begin
		pcm_play <= 8'd0;
		pcm_l <= 20'sd0;
		pcm_r <= 20'sd0;
	end

	// CPU writes (after the engine, so a key-on wins over its update)
	if (w_pcm) begin
		case (reg_addr[3:0])
			4'h0: pcm_sel <= reg_wdata[2:0];
			4'h1: pcm_start[pcm_sel][7:0] <= reg_wdata;
			4'h2: pcm_start[pcm_sel][15:8] <= reg_wdata;
			4'h3: pcm_start[pcm_sel][23:16] <= reg_wdata;
			4'h4: pcm_len[pcm_sel][7:0] <= reg_wdata;
			4'h5: pcm_len[pcm_sel][15:8] <= reg_wdata;
			4'h6: pcm_len[pcm_sel][23:16] <= reg_wdata;
			4'h7: pcm_loop[pcm_sel][7:0] <= reg_wdata;
			4'h8: pcm_loop[pcm_sel][15:8] <= reg_wdata;
			4'h9: pcm_loop[pcm_sel][23:16] <= reg_wdata;
			4'hA: pcm_pitch[pcm_sel][7:0] <= reg_wdata;
			4'hB: pcm_pitch[pcm_sel][15:8] <= reg_wdata;
			4'hC: pcm_vol_l[pcm_sel] <= reg_wdata;
			4'hD: pcm_vol_r[pcm_sel] <= reg_wdata;
			4'hE: begin
				pcm_play[pcm_sel] <= reg_wdata[0];
				pcm_lp[pcm_sel] <= reg_wdata[1];
				pcm_16[pcm_sel] <= reg_wdata[2];
				if (reg_wdata[0]) pcm_pos[pcm_sel] <= 36'd0;
			end
			default: pcm_end <= pcm_end & ~reg_wdata;
		endcase
	end

	if (reset) begin
		cs <= C_IDLE;
		pcm_req <= 1'b0;
		pcm_sel <= 3'd0;
		pcm_play <= 8'd0;
		pcm_lp <= 8'd0;
		pcm_16 <= 8'd0;
		pcm_end <= 8'd0;
		pcm_l <= 20'sd0;
		pcm_r <= 20'sd0;
		for (i = 0; i < 8; i = i + 1) begin
			pcm_start[i] <= 24'd0;
			pcm_len[i] <= 24'd0;
			pcm_loop[i] <= 24'd0;
			pcm_pitch[i] <= 16'h1000;
			pcm_vol_l[i] <= 8'd0;
			pcm_vol_r[i] <= 8'd0;
		end
	end
end

// ---------------------------------------------------------------------------
// PSG and mixer registers
// ---------------------------------------------------------------------------
always @(posedge clk) begin
	if (reset) begin
		psg_sel <= 4'd0;
		mix_psg <= 8'hFF;
		mix_fm <= 8'hFF;
		mix_pcm <= 8'hFF;
		for (i = 0; i < 16; i = i + 1) begin
			psg_freq[i] <= 16'd0;
			psg_vol[i] <= 8'd0;
			psg_wave[i] <= 2'd0;
			psg_width[i] <= 8'h80;
		end
	end
	else if (reg_we && reg_addr[5:4] == 2'b00) begin
		case (reg_addr[3:0])
			4'h0: psg_sel <= reg_wdata[3:0];
			4'h1: psg_freq[psg_sel][7:0] <= reg_wdata;
			4'h2: psg_freq[psg_sel][15:8] <= reg_wdata;
			4'h3: psg_vol[psg_sel] <= reg_wdata;
			4'h4: psg_wave[psg_sel] <= reg_wdata[1:0];
			4'h5: psg_width[psg_sel] <= reg_wdata;
			4'h8: mix_psg <= reg_wdata;
			4'h9: mix_fm <= reg_wdata;
			4'hA: mix_pcm <= reg_wdata;
			default: ;
		endcase
	end
end

// Register reads
always @(*) begin
	case (reg_addr)
		6'h00: reg_rdata = {4'd0, psg_sel};
		6'h01: reg_rdata = psg_freq[psg_sel][7:0];
		6'h02: reg_rdata = psg_freq[psg_sel][15:8];
		6'h03: reg_rdata = psg_vol[psg_sel];
		6'h04: reg_rdata = {6'd0, psg_wave[psg_sel]};
		6'h05: reg_rdata = psg_width[psg_sel];
		6'h08: reg_rdata = mix_psg;
		6'h09: reg_rdata = mix_fm;
		6'h0A: reg_rdata = mix_pcm;
		6'h0C, 6'h0D: reg_rdata = fm_status;
		6'h10: reg_rdata = {5'd0, pcm_sel};
		6'h11: reg_rdata = pcm_start[pcm_sel][7:0];
		6'h12: reg_rdata = pcm_start[pcm_sel][15:8];
		6'h13: reg_rdata = pcm_start[pcm_sel][23:16];
		6'h14: reg_rdata = pcm_len[pcm_sel][7:0];
		6'h15: reg_rdata = pcm_len[pcm_sel][15:8];
		6'h16: reg_rdata = pcm_len[pcm_sel][23:16];
		6'h17: reg_rdata = pcm_loop[pcm_sel][7:0];
		6'h18: reg_rdata = pcm_loop[pcm_sel][15:8];
		6'h19: reg_rdata = pcm_loop[pcm_sel][23:16];
		6'h1A: reg_rdata = pcm_pitch[pcm_sel][7:0];
		6'h1B: reg_rdata = pcm_pitch[pcm_sel][15:8];
		6'h1C: reg_rdata = pcm_vol_l[pcm_sel];
		6'h1D: reg_rdata = pcm_vol_r[pcm_sel];
		6'h1E: reg_rdata = {5'd0, pcm_16[pcm_sel], pcm_lp[pcm_sel], pcm_play[pcm_sel]};
		6'h1F: reg_rdata = pcm_end;
		default: reg_rdata = 8'h00;
	endcase
end

// ---------------------------------------------------------------------------
// Mixer: each group times its volume / 256, summed and saturated
// ---------------------------------------------------------------------------
reg signed [15:0] fm_hold_l = 16'sd0, fm_hold_r = 16'sd0;

function signed [15:0] sat16(input signed [21:0] v);
	sat16 = (v > 22'sd32767) ? 16'sh7FFF : (v < -22'sd32768) ? 16'sh8000 : v[15:0];
endfunction

// Pipelined over the last ticks of the period: the products at tick 2045,
// their sum at 2046, and the saturated output at 2047
reg signed [26:0] m_psg_l = 27'sd0, m_psg_r = 27'sd0;
reg signed [24:0] m_fm_l = 25'sd0, m_fm_r = 25'sd0;
reg signed [28:0] m_pcm_l = 29'sd0, m_pcm_r = 29'sd0;
reg signed [21:0] sum_l = 22'sd0, sum_r = 22'sd0;

always @(posedge clk) begin
	if (tick == 11'd1000) begin
		fm_hold_l <= fm_l;
		fm_hold_r <= fm_r;
	end
	if (tick == 11'd2045) begin
		m_psg_l <= psg_l * $signed({1'b0, mix_psg});
		m_psg_r <= psg_r * $signed({1'b0, mix_psg});
		m_fm_l  <= fm_hold_l * $signed({1'b0, mix_fm});
		m_fm_r  <= fm_hold_r * $signed({1'b0, mix_fm});
		m_pcm_l <= pcm_l * $signed({1'b0, mix_pcm});
		m_pcm_r <= pcm_r * $signed({1'b0, mix_pcm});
	end
	if (tick == 11'd2046) begin
		sum_l <= $signed(m_psg_l[26:8]) + $signed(m_fm_l[24:8]) + $signed(m_pcm_l[28:8]);
		sum_r <= $signed(m_psg_r[26:8]) + $signed(m_fm_r[24:8]) + $signed(m_pcm_r[28:8]);
	end
	if (tick == 11'd2047) begin
		audio_l <= run ? sat16(sum_l) : 16'd0;
		audio_r <= run ? sat16(sum_r) : 16'd0;
	end
end

endmodule
