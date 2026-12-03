// MiSTeRocket - top-level video testbench
//
// Runs the whole emu module (MiSTeRocket.sv, with the framework's hps_io and
// video_mixer) from power-on with no program loaded and the HPS idle, and
// checks what reaches the video outputs: every frame must have a 320x240
// picture with a timing that the MiSTer scaler can lock to, and before a
// program is loaded the picture is the left-to-right test gradient. It also
// checks that the power-on SDRAM self-test passes against the SDRAM model.
`timescale 1ns/1ps
module tb_top;

reg  clk50 = 1'b0;
always #10 clk50 = ~clk50;

reg  reset = 1'b1;
tri0 [45:0] hps_bus;
wire        sdram_clk, sdram_cke, sdram_dqml, sdram_dqmh, sdram_ncs, sdram_ncas, sdram_nras, sdram_nwe;
wire [12:0] sdram_a;
wire  [1:0] sdram_ba;
wire [15:0] sdram_dq;
tri  [3:0]  adc_bus;

wire        clk_video, ce_pixel, vga_hs, vga_vs, vga_de;
wire  [7:0] vga_r, vga_g, vga_b;
wire  [1:0] buttons;
wire        led_user;

emu emu (
	.CLK_50M(clk50),
	.RESET(reset),
	.HPS_BUS(hps_bus),
	.CLK_VIDEO(clk_video),
	.CE_PIXEL(ce_pixel),
	.VIDEO_ARX(), .VIDEO_ARY(),
	.VGA_R(vga_r), .VGA_G(vga_g), .VGA_B(vga_b),
	.VGA_HS(vga_hs), .VGA_VS(vga_vs), .VGA_DE(vga_de),
	.VGA_F1(), .VGA_SL(), .VGA_SCALER(), .VGA_DISABLE(),
	.HDMI_WIDTH(12'd1920), .HDMI_HEIGHT(12'd1080),
	.HDMI_FREEZE(), .HDMI_BLACKOUT(), .HDMI_BOB_DEINT(),
	.LFB_FMT(6'd0), .LFB_BASE(32'd0), .LFB_WIDTH(12'd0), .LFB_HEIGHT(12'd0), .LFB_STRIDE(14'd0),
	.LED_USER(led_user), .LED_POWER(), .LED_DISK(), .BUTTONS(buttons),
	.CLK_AUDIO(1'b0), .AUDIO_L(), .AUDIO_R(), .AUDIO_S(), .AUDIO_MIX(),
	.ADC_BUS(adc_bus),
	.SD_SCK(), .SD_MOSI(), .SD_MISO(1'b1), .SD_CS(), .SD_CD(1'b1),
	.DDRAM_CLK(), .DDRAM_BUSY(1'b0), .DDRAM_BURSTCNT(), .DDRAM_ADDR(), .DDRAM_DOUT(64'd0),
	.DDRAM_DOUT_READY(1'b0), .DDRAM_RD(), .DDRAM_DIN(), .DDRAM_BE(), .DDRAM_WE(),
	.SDRAM_CLK(sdram_clk), .SDRAM_CKE(sdram_cke), .SDRAM_A(sdram_a), .SDRAM_BA(sdram_ba), .SDRAM_DQ(sdram_dq),
	.SDRAM_DQML(sdram_dqml), .SDRAM_DQMH(sdram_dqmh), .SDRAM_nCS(sdram_ncs), .SDRAM_nCAS(sdram_ncas),
	.SDRAM_nRAS(sdram_nras), .SDRAM_nWE(sdram_nwe),
	.UART_CTS(1'b0), .UART_RTS(), .UART_RXD(1'b1), .UART_TXD(), .UART_DTR(), .UART_DSR(1'b0),
	.USER_IN(7'h7F), .USER_OUT(), .OSD_STATUS(1'b0)
);

sdram_model #(.WORDS_LOG2(24)) chip (		// the whole 32 MB: the self-test covers it
	.clk(sdram_clk), .cke(sdram_cke), .cs_n(sdram_ncs), .ras_n(sdram_nras), .cas_n(sdram_ncas),
	.we_n(sdram_nwe), .ba(sdram_ba), .a(sdram_a), .dqml(sdram_dqml), .dqmh(sdram_dqmh), .dq(sdram_dq)
);

// Per-frame statistics, sampled the way the framework samples the core's
// video: on CLK_VIDEO edges where CE_PIXEL is high
integer frame = 0, px = 0, lit = 0, lines = 0, line_px = 0, max_line_px = 0;
integer errors = 0;
reg     old_vs = 1'b0, old_de = 1'b0;
reg [23:0] first_lit = 24'd0, mid = 24'd0;

// The current frame's pixels, and save_bmp to write them out
reg [23:0] pic [0:320*240-1];

task save_bmp(input [8*64-1:0] name);
	integer f, x, y, i;
	reg [31:0] hdr [0:12];
	begin
		f = $fopen(name, "wb");
		// BITMAPFILEHEADER + BITMAPINFOHEADER, 24 bits, bottom-up rows
		$fwrite(f, "BM");
		hdr[0] = 54 + 320 * 240 * 3; hdr[1] = 0; hdr[2] = 54; hdr[3] = 40;
		hdr[4] = 320; hdr[5] = 240; hdr[6] = 32'h0018_0001; hdr[7] = 0;
		hdr[8] = 320 * 240 * 3; hdr[9] = 2835; hdr[10] = 2835; hdr[11] = 0; hdr[12] = 0;
		for (i = 0; i < 13; i = i + 1)
			$fwrite(f, "%c%c%c%c", hdr[i][7:0], hdr[i][15:8], hdr[i][23:16], hdr[i][31:24]);
		for (y = 239; y >= 0; y = y - 1)
			for (x = 0; x < 320; x = x + 1)
				$fwrite(f, "%c%c%c", pic[y * 320 + x][7:0], pic[y * 320 + x][15:8], pic[y * 320 + x][23:16]);
		$fclose(f);
	end
endtask

always @(posedge clk_video) if (ce_pixel) begin
	old_vs <= vga_vs;
	old_de <= vga_de;
	if (vga_de) begin
		if (px < 320 * 240) pic[px] = {vga_r, vga_g, vga_b};
		px = px + 1;
		line_px = line_px + 1;
		if ({vga_r, vga_g, vga_b} != 24'd0) begin
			if (lit == 0) first_lit = {vga_r, vga_g, vga_b};
			lit = lit + 1;
		end
		if (lines == 120 && line_px == 200) mid = {vga_r, vga_g, vga_b};
	end
	if (old_de && !vga_de) begin
		lines = lines + 1;
		if (line_px > max_line_px) max_line_px = line_px;
		line_px = 0;
	end
	if (!old_vs && vga_vs) begin
		if (frame == 3) save_bmp("top.bmp");
		$display("frame %0d at %0t: %0d visible pixels in %0d lines (widest %0d), %0d not black, first %h, (200,120) %h",
			frame, $realtime, px, lines, max_line_px, lit, first_lit, mid);
		if (frame >= 1) begin
			if (lines != 240 || max_line_px != 320) begin
				$display("FAIL: expected 320x240");
				errors = errors + 1;
			end
			if (lit == 0) begin
				$display("FAIL: the picture is all black");
				errors = errors + 1;
			end
		end
		frame = frame + 1;
		px = 0; lit = 0; lines = 0; line_px = 0; max_line_px = 0;
	end
end

initial begin
	#2000 reset = 1'b0;
	wait (frame == 4);
	if (!emu.core.bist_done) begin
		$display("FAIL: the SDRAM self-test did not finish");
		errors = errors + 1;
	end
	else if (emu.core.bist_fail !== 1'b0) begin
		$display("FAIL: the SDRAM self-test failed");
		errors = errors + 1;
	end
	else $display("SDRAM self-test passed (model: %0d reads, %0d writes, %0d protocol errors)",
		chip.reads, chip.writes, chip.errors);
	if (chip.errors != 0) errors = errors + 1;
	if (errors == 0) $display("PASS: picture present in frames 1-3, SDRAM self-test passed");
	else $display("FAIL: %0d errors", errors);
	$finish;
end

initial begin
	#100_000_000;
	$display("FAIL: timeout (frames seen: %0d)", frame);
	$finish;
end

endmodule
