// MiSTeRocket - APU testbench
//
// Runs the APU alone, with a memory model in place of the SDRAM controller
// that answers PCM fetches after random delays, and checks every output
// sample against a reference model of the PSG, PCM and mixer:
//   1. PSG voices with random frequencies, volumes, pans, waveforms and widths
//   2. PCM channels with random 8- and 16-bit samples, lengths, loop points,
//      pitches and volumes, with the end flags and IRQ, and key-off
//   3. the group volumes, including saturation
// then the FM: a YM2151 patch makes sound, the busy flag, and a timer IRQ.
// From the sim directory:
//   make apu

`timescale 1ns/1ps

module tb_apu;

reg clk = 1'b0;
always #5 clk = ~clk;

reg         reset = 1'b1;
reg         run = 1'b0;
reg   [5:0] reg_addr = 6'd0;
reg         reg_we = 1'b0;
reg   [7:0] reg_wdata = 8'd0;
wire  [7:0] reg_rdata;
wire        pcm_req;
wire [24:0] pcm_addr;
reg         pcm_ack = 1'b0, pcm_done = 1'b0;
reg  [15:0] pcm_word = 16'd0;
wire        pcm_irq, fm_irq;
wire [15:0] audio_l, audio_r;

mr_apu dut (
	.clk(clk), .reset(reset), .run(run),
	.reg_addr(reg_addr), .reg_we(reg_we), .reg_wdata(reg_wdata), .reg_rdata(reg_rdata),
	.pcm_req(pcm_req), .pcm_addr(pcm_addr), .pcm_ack(pcm_ack), .pcm_done(pcm_done), .pcm_word(pcm_word),
	.pcm_irq(pcm_irq), .fm_irq(fm_irq),
	.audio_l(audio_l), .audio_r(audio_r)
);

integer errors = 0, checks = 0;
task check(input [8*48-1:0] name, input [31:0] actual, input [31:0] expected);
	begin
		checks = checks + 1;
		if (actual !== expected) begin
			errors = errors + 1;
			$display("FAIL %0s: got %0d ($%h), expected %0d ($%h)", name, actual, actual, expected, expected);
		end
	end
endtask

// ---------------------------------------------------------------------------
// Memory: 128 KB of random words, answering fetches after random delays
// ---------------------------------------------------------------------------
reg [15:0] mem [0:65535];
integer k;
initial for (k = 0; k < 65536; k = k + 1) mem[k] = $random;

integer fetches = 0;
always begin
	@(posedge clk);
	if (pcm_req && !pcm_ack) begin
		repeat ($urandom % 12) @(posedge clk);
		pcm_ack <= 1'b1;
		@(posedge clk);
		pcm_ack <= 1'b0;
		repeat (6) @(posedge clk);
		pcm_word <= mem[pcm_addr[16:1]];
		pcm_done <= 1'b1;
		fetches = fetches + 1;
		@(posedge clk);
		pcm_done <= 1'b0;
	end
end

// ---------------------------------------------------------------------------
// Register writes, with a shadow copy for the model
// ---------------------------------------------------------------------------
reg [15:0] m_freq [0:15];
reg  [7:0] m_vol [0:15], m_width [0:15];
reg  [1:0] m_wave [0:15];
reg [15:0] m_acc [0:15];
reg [16:0] m_lfsr [0:15];
reg  [7:0] m_mix_psg = 8'hFF, m_mix_fm = 8'hFF, m_mix_pcm = 8'hFF;
reg [23:0] m_start [0:7], m_len [0:7], m_loop [0:7];
reg [15:0] m_pitch [0:7];
reg  [7:0] m_vl [0:7], m_vr [0:7];
reg  [7:0] m_play = 0, m_lp = 0, m_16 = 0, m_end = 0;
reg [35:0] m_pos [0:7];
reg  [3:0] m_psel = 0;
reg  [2:0] m_csel = 0;
initial for (k = 0; k < 16; k = k + 1) begin
	m_freq[k] = 0; m_vol[k] = 0; m_width[k] = 8'h80; m_wave[k] = 0;
	m_acc[k] = 0; m_lfsr[k] = 17'h1FFFF;
end
initial for (k = 0; k < 8; k = k + 1) begin
	m_start[k] = 0; m_len[k] = 0; m_loop[k] = 0; m_pitch[k] = 16'h1000;
	m_vl[k] = 0; m_vr[k] = 0; m_pos[k] = 0;
end

task reg_w(input [5:0] a, input [7:0] d);
	begin
		@(posedge clk);
		reg_addr <= a;
		reg_wdata <= d;
		reg_we <= 1'b1;
		@(posedge clk);
		reg_we <= 1'b0;
		// Shadow
		case (a)
			6'h00: m_psel = d[3:0];
			6'h01: m_freq[m_psel][7:0] = d;
			6'h02: m_freq[m_psel][15:8] = d;
			6'h03: m_vol[m_psel] = d;
			6'h04: m_wave[m_psel] = d[1:0];
			6'h05: m_width[m_psel] = d;
			6'h08: m_mix_psg = d;
			6'h09: m_mix_fm = d;
			6'h0A: m_mix_pcm = d;
			6'h10: m_csel = d[2:0];
			6'h11: m_start[m_csel][7:0] = d;
			6'h12: m_start[m_csel][15:8] = d;
			6'h13: m_start[m_csel][23:16] = d;
			6'h14: m_len[m_csel][7:0] = d;
			6'h15: m_len[m_csel][15:8] = d;
			6'h16: m_len[m_csel][23:16] = d;
			6'h17: m_loop[m_csel][7:0] = d;
			6'h18: m_loop[m_csel][15:8] = d;
			6'h19: m_loop[m_csel][23:16] = d;
			6'h1A: m_pitch[m_csel][7:0] = d;
			6'h1B: m_pitch[m_csel][15:8] = d;
			6'h1C: m_vl[m_csel] = d;
			6'h1D: m_vr[m_csel] = d;
			6'h1E: begin
				m_play[m_csel] = d[0];
				m_lp[m_csel] = d[1];
				m_16[m_csel] = d[2];
				if (d[0]) m_pos[m_csel] = 0;
			end
			6'h1F: m_end = m_end & ~d;
			default: ;
		endcase
	end
endtask

// Register read: rv = the register's value
reg [7:0] rv;
task rd(input [5:0] a);
	begin
		@(posedge clk);
		reg_addr <= a;
		@(posedge clk);
		#1 rv = reg_rdata;
	end
endtask

// Writes go in the quiet part of a sample period, after the PCM engine
task quiet;
	begin
		while (dut.tick != 11'd600) @(posedge clk);
	end
endtask

// ---------------------------------------------------------------------------
// Model of one sample period
// ---------------------------------------------------------------------------
reg signed [17:0] e_psg_l, e_psg_r;
reg signed [27:0] e_pcm_l, e_pcm_r;
reg signed [15:0] e_l, e_r;

function signed [15:0] sat(input signed [31:0] v);
	sat = (v > 32767) ? 16'sh7FFF : (v < -32768) ? 16'sh8000 : v[15:0];
endfunction

task model_period(input signed [15:0] fm_l, input signed [15:0] fm_r);
	integer v, c;
	reg [7:0] w;
	reg [16:0] nx;
	reg signed [15:0] lvl, s;
	reg [23:0] pint;
	reg [24:0] ad;
	reg [15:0] wd;
	reg signed [31:0] sl, sr;
	reg done;
	begin
		e_psg_l = 0; e_psg_r = 0;
		for (v = 0; v < 16; v = v + 1) begin
			case (m_wave[v])
				0: w = (m_acc[v][15:8] < m_width[v]) ? 8'hFF : 8'h00;
				1: w = m_acc[v][15:8];
				2: w = m_acc[v][15] ? ~m_acc[v][14:7] : m_acc[v][14:7];
				default: w = m_lfsr[v][7:0];
			endcase
			lvl = ($signed({8'd0, w}) - 128) * $signed({10'd0, m_vol[v][5:0]});
			if (m_vol[v][6]) e_psg_l = e_psg_l + lvl;
			if (m_vol[v][7]) e_psg_r = e_psg_r + lvl;
			nx = m_acc[v] + m_freq[v];
			if (m_acc[v][15] != nx[15]) m_lfsr[v] = {m_lfsr[v][15:0], m_lfsr[v][16] ^ m_lfsr[v][13]};
			m_acc[v] = nx[15:0];
		end

		e_pcm_l = 0; e_pcm_r = 0;
		for (c = 0; c < 8; c = c + 1) begin
			s = 0;
			done = 0;
			while (m_play[c] && !done) begin
				pint = m_pos[c][35:12];
				if (pint >= m_len[c]) begin
					m_end[c] = 1;
					if (m_lp[c] && m_loop[c] < m_len[c])
						m_pos[c] = {pint - m_len[c] + m_loop[c], m_pos[c][11:0]};
					else m_play[c] = 0;
				end
				else begin
					ad = {1'b0, m_start[c]} + (m_16[c] ? {pint, 1'b0} : {1'b0, pint});
					wd = mem[ad[16:1]];
					s = m_16[c] ? wd : {ad[0] ? wd[15:8] : wd[7:0], 8'h00};
					m_pos[c] = m_pos[c] + m_pitch[c];
					done = 1;
				end
			end
			e_pcm_l = e_pcm_l + s * $signed({1'b0, m_vl[c]});
			e_pcm_r = e_pcm_r + s * $signed({1'b0, m_vr[c]});
		end

	end
endtask

task model_mix(input signed [15:0] fm_l, input signed [15:0] fm_r);
	reg signed [31:0] sl, sr;
	begin
		sl = ((e_psg_l * $signed({1'b0, m_mix_psg})) >>> 8) + ((fm_l * $signed({1'b0, m_mix_fm})) >>> 8) +
		     (((e_pcm_l >>> 8) * $signed({1'b0, m_mix_pcm})) >>> 8);
		sr = ((e_psg_r * $signed({1'b0, m_mix_psg})) >>> 8) + ((fm_r * $signed({1'b0, m_mix_fm})) >>> 8) +
		     (((e_pcm_r >>> 8) * $signed({1'b0, m_mix_pcm})) >>> 8);
		e_l = sat(sl);
		e_r = sat(sr);
	end
endtask

// The model steps every sample period: the PSG and PCM at the start (after
// any register writes, which are made at tick 600 or later), the FM when the
// APU takes it, and the output is compared when it comes out, while
// comparing is on
reg     cmp = 1'b0;
integer bad = 0;
reg [8*40-1:0] cmp_what;
initial begin
	@(negedge reset);
	forever begin
		while (dut.tick != 11'd1) @(posedge clk);
		model_period(0, 0);
		while (dut.tick != 11'd1001) @(posedge clk);
		model_mix(dut.fm_hold_l, dut.fm_hold_r);
		while (dut.tick != 11'd0) @(posedge clk);	// the sample came out at tick 2047
		if (cmp) begin
			if (audio_l !== e_l || audio_r !== e_r) begin
				if (bad < 5) $display("FAIL %0s: sample is %0d/%0d, expected %0d/%0d",
					cmp_what, $signed(audio_l), $signed(audio_r), e_l, e_r);
				bad = bad + 1;
			end
			check_end();
		end
	end
end

task run_samples(input integer n, input [8*40-1:0] what);
	begin
		while (dut.tick != 11'd0) @(posedge clk);
		bad = 0;
		cmp_what = what;
		cmp = 1'b1;
		repeat (n) begin
			@(posedge clk);
			while (dut.tick != 11'd0) @(posedge clk);
		end
		cmp = 1'b0;
		check(what, bad, 0);
	end
endtask

integer end_bad = 0;
task check_end;
	begin
		if (dut.pcm_end !== m_end || dut.pcm_play !== m_play || pcm_irq !== (m_end != 0)) begin
			if (end_bad < 5) $display("FAIL: end flags %b, playing %b, irq %b; expected %b, %b",
				dut.pcm_end, dut.pcm_play, pcm_irq, m_end, m_play);
			end_bad = end_bad + 1;
		end
	end
endtask

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------
task random_psg(input integer voices);
	integer v;
	begin
		quiet();
		for (v = 0; v < 16; v = v + 1) begin
			reg_w(6'h00, v);
			reg_w(6'h01, $random);
			reg_w(6'h02, $urandom % 24);		// up to about 13 kHz
			reg_w(6'h03, (v < voices) ? $random : 8'h00);
			reg_w(6'h04, $random);
			reg_w(6'h05, $random);
		end
	end
endtask

task random_pcm(input integer chans);
	integer c;
	reg [23:0] len;
	begin
		quiet();
		for (c = 0; c < 8; c = c + 1) begin
			len = 1 + $urandom % 3000;
			reg_w(6'h10, c);
			reg_w(6'h11, $random);
			reg_w(6'h12, $random);
			reg_w(6'h13, $urandom % 2);
			reg_w(6'h14, len[7:0]);
			reg_w(6'h15, len[15:8]);
			reg_w(6'h16, 8'h00);
			reg_w(6'h17, $urandom % (len + 2));	// sometimes past the end: no loop
			reg_w(6'h18, 8'h00);
			reg_w(6'h19, 8'h00);
			reg_w(6'h1A, $random);
			reg_w(6'h1B, $urandom % 64);		// up to 16 samples per sample
			reg_w(6'h1C, $random);
			reg_w(6'h1D, $random);
			if (c < chans) reg_w(6'h1E, 8'h01 | ($random & 8'h06));
		end
	end
endtask

// YM2151 register write, waiting for busy to clear first
task fm_w(input [7:0] r, input [7:0] d);
	begin
		rd(6'h0C);
		while (rv & 8'h80) rd(6'h0C);
		reg_w(6'h0C, r);
		reg_w(6'h0D, d);
	end
endtask

integer t, peak;
initial begin
	repeat (10) @(posedge clk);
	reset <= 1'b0;
	run <= 1'b1;

	$display("--- reset values");
	rd(6'h05); check("PSG width", rv, 8'h80);
	rd(6'h08); check("mixer PSG", rv, 8'hFF);
	rd(6'h1B); check("PCM pitch high", rv, 8'h10);
	check("silent", {audio_l, audio_r}, 32'd0);

	$display("--- 1: PSG");
	random_psg(16);
	run_samples(300, "PSG, 16 voices");
	random_psg(5);
	run_samples(200, "PSG, 5 voices");

	$display("--- 2: PCM");
	random_pcm(8);
	run_samples(1500, "PCM, 8 channels with PSG");
	random_psg(0);
	random_pcm(3);
	run_samples(800, "PCM, 3 channels alone");
	rd(6'h10); check("PCM_SEL readback", rv, m_csel);
	rd(6'h11); check("PCM_START readback", rv, m_start[m_csel][7:0]);
	rd(6'h1C); check("PCM_VOL_L readback", rv, m_vl[m_csel]);
	rd(6'h1F); check("PCM_END reads the flags", rv, m_end);
	quiet();
	reg_w(6'h1F, 8'hFF);
	@(posedge clk); #1;
	check("end flags cleared", dut.pcm_end, 0);
	check("PCM IRQ cleared", pcm_irq, 0);
	quiet();
	for (t = 0; t < 8; t = t + 1) begin
		reg_w(6'h10, t);
		reg_w(6'h1E, 8'h00);
	end
	run_samples(5, "key off");
	check("all channels stopped", dut.pcm_play, 0);

	$display("--- 3: mixer");
	random_psg(16);
	random_pcm(8);
	quiet();
	reg_w(6'h08, 8'h40);
	reg_w(6'h0A, 8'hFF);
	for (t = 0; t < 8; t = t + 1) begin			// loud: saturates
		reg_w(6'h10, t);
		reg_w(6'h1C, 8'hFF);
		reg_w(6'h1D, 8'hFF);
		reg_w(6'h1E, 8'h07);
	end
	run_samples(300, "mixer, saturating");
	quiet();
	reg_w(6'h08, 8'hC0);
	reg_w(6'h0A, 8'h10);
	run_samples(300, "mixer, scaled");

	$display("--- 4: FM");
	quiet();
	reg_w(6'h08, 8'h00);
	reg_w(6'h0A, 8'h00);
	reg_w(6'h0C, 8'h20);
	reg_w(6'h0D, 8'hC7);			// channel 0: both sides, algorithm 7
	rd(6'h0C); check("busy after a data write", rv >> 7, 1);
	t = 4;
	while (rv & 8'h80) begin
		rd(6'h0C);
		t = t + 2;
	end
	$display("busy for %0d clocks", t);
	check("busy for about 18 us", (t > 1600) && (t < 2000), 1);
	fm_w(8'h28, 8'h4A);			// key code: A4
	fm_w(8'h40, 8'h01);			// M1: MUL 1
	fm_w(8'h60, 8'h00);			// M1: TL 0
	fm_w(8'h68, 8'h7F);			// C1, M2, C2 silent
	fm_w(8'h70, 8'h7F);
	fm_w(8'h78, 8'h7F);
	fm_w(8'h80, 8'h1F);			// M1: AR 31
	fm_w(8'hE0, 8'h0F);			// M1: D1L 0, RR 15
	fm_w(8'h08, 8'h08);			// key on M1 of channel 0
	peak = 0;
	for (t = 0; t < 400; t = t + 1) begin
		while (dut.tick != 11'd0) @(posedge clk);
		@(posedge clk);
		if ($signed(audio_l) > peak) peak = $signed(audio_l);
		if (audio_l !== audio_r) peak = -100000;
	end
	$display("FM peak %0d", peak);
	check("FM makes sound (both sides alike)", (peak > 1000), 1);
	quiet();
	reg_w(6'h09, 8'h00);
	run_samples(3, "FM muted by its volume");

	fm_w(8'h10, 8'hFF);			// timer A: 1024 - 1020 = 4 ticks
	fm_w(8'h11, 8'h00);
	check("no FM IRQ yet", fm_irq, 0);
	fm_w(8'h14, 8'h05);			// load and enable IRQ for timer A
	t = 0;
	while (!fm_irq && t < 100000) begin
		@(posedge clk);
		t = t + 1;
	end
	check("FM timer IRQ", fm_irq, 1);
	rd(6'h0C); check("FM status flag A", rv & 8'h03, 1);
	fm_w(8'h14, 8'h15);			// reset flag A
	repeat (200) @(posedge clk);
	check("FM IRQ cleared", fm_irq, 0);

	$display("--- stopped: silent and idle");
	random_pcm(8);
	quiet();
	reg_w(6'h0A, 8'hFF);
	run <= 1'b0;
	repeat (5000) @(posedge clk);
	check("silent when stopped", {audio_l, audio_r}, 32'd0);
	check("no PCM playing when stopped", dut.pcm_play, 0);

	$display("%0d PCM fetches", fetches);
	check("end flags and playing state match", end_bad, 0);
	if (errors == 0) $display("PASS: all %0d checks passed", checks);
	else $display("FAIL: %0d of %0d checks failed", errors, checks);
	$finish;
end

endmodule
