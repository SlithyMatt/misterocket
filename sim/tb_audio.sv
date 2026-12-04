// MiSTeRocket - sound demo testbench
//
// Loads build/audio.R88 (demo/audio.asm, built by the Makefile) and checks,
// on the whole core:
//   1. the music plays: the bass (looping PCM), the FM chord and the PSG
//      melody are on, and the output isn't silent
//   2. the snare (PCM channel 1) plays on beat 2
//   3. A plays the snare on PCM channel 2, X the laser on PSG voice 2, and
//      B the bell on FM channel 7
//   4. Y stops the music
// plus the CPU timing and SDRAM checks, with PCM fetches sharing the SDRAM.
// The output is written to audio.raw: 16-bit signed little-endian stereo at
// 48828 Hz. From the sim directory:
//   make audio

`timescale 1ns/1ps

module tb_audio;

harness h();

// The output, and its loudest sample
integer raw, peak = 0, samples = 0;
initial raw = $fopen("audio.raw", "wb");
always @(posedge h.clk) begin
	if (h.dut.apu.tick == 11'd0 && h.running) begin
		$fwrite(raw, "%c%c%c%c", h.audio_l[7:0], h.audio_l[15:8], h.audio_r[7:0], h.audio_r[15:8]);
		samples = samples + 1;
		if ($signed(h.audio_l) > peak) peak = $signed(h.audio_l);
		if (-$signed(h.audio_l) > peak) peak = -$signed(h.audio_l);
	end
end

task press(input [31:0] button);
	begin
		h.joy0 <= button;			// held for 2 frames: a press can start mid-frame,
		h.wait_frames(2);			// after the demo has read the controls
		h.joy0 <= 32'd0;
		h.wait_frames(2);
	end
endtask

// YM2151 writes: the register last selected, and a key-on of all four
// operators of channel 7 (register $08 = $7F)
reg [7:0] fm_reg = 8'd0;
reg       bell_keyed = 1'b0;
always @(posedge h.clk)
	if (h.dut.apu.fm_we) begin
		if (!h.dut.apu.reg_addr[0]) fm_reg <= h.dut.apu.reg_wdata;
		else if (fm_reg == 8'h08 && h.dut.apu.reg_wdata == 8'h7F) bell_keyed <= 1'b1;
	end

integer fd, size;
integer fm_peak = 0;
always @(posedge h.clk)
	if ($signed(h.dut.apu.fm_l) > fm_peak) fm_peak = $signed(h.dut.apu.fm_l);

initial begin
	fd = $fopen("build/audio.R88", "rb");
	if (fd == 0) begin
		$display("FAIL: can't open build/audio.R88");
		$finish;
	end
	size = $fread(h.file, fd);
	$fclose(fd);

	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- download audio.R88 (%0d bytes)", size);
	h.download(size);
	wait (h.running);

	$display("--- the music");
	h.wait_frames(8);
	h.check("bass playing (PCM channel 0)", h.dut.apu.pcm_play[0], 1);
	h.check("bass loops (end flag 0)", h.dut.apu.pcm_end[0], 1);
	h.check("bass is 16-bit and loops", {h.dut.apu.pcm_16[0], h.dut.apu.pcm_lp[0]}, 2'b11);
	h.check("melody on (PSG voice 0)", h.dut.apu.psg_vol[0][7:6] == 2'b11 && h.dut.apu.psg_vol[0][5:0] != 0, 1);
	$display("FM peak %0d, output peak %0d", fm_peak, peak);
	h.check("FM chord sounds", fm_peak > 500, 1);
	h.check("output not silent", peak > 2000, 1);

	$display("--- the snare on beat 2");
	wait (h.dut.apu.pcm_play[1]);
	h.check("snare playing (PCM channel 1)", h.dut.apu.pcm_play[1], 1);
	$display("snare from frame %0d", h.frames);

	$display("--- buttons");
	press(32'h0000_0010);			// A
	h.check("A: snare on PCM channel 2", h.dut.apu.pcm_play[2], 1);
	press(32'h0000_0040);			// X
	h.check("X: laser on PSG voice 2", h.dut.apu.psg_vol[2][5:0] != 0, 1);
	fm_peak = 0;
	press(32'h0000_0020);			// B
	h.check("B: key on FM channel 7", bell_keyed, 1);
	press(32'h0000_0080);			// Y
	h.check("Y: music off, bass stopped", h.dut.apu.pcm_play[0], 0);

	$display("%0d samples in audio.raw", samples);
	$fclose(raw);
	h.report;
end

endmodule
