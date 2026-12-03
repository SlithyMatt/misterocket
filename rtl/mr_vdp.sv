// MiSTeRocket - Video Display Processor (phase 1)
//
// 320x240 at 60 Hz with 15.6 kHz line rate (240p), one pixel per 16 clocks of
// the 100 MHz system clock (6.25 MHz). Phase 1 has one layer: an 8 bpp bitmap
// in VRAM, 320 bytes per line, drawn through the 256-entry palette. With the
// bitmap off, the whole picture is the backdrop color.
//
// Memories (all on-chip, dual-ported so the display never waits):
//   VRAM      128 KB, CPU pages $8000-$800F
//   Palette   256 x RGB888, CPU page $8200 offset $400-$7FF, 4 bytes per entry
//             (R, G, B, unused); the unused byte reads 0
//
// CPU memory port: pulse mem_req with mem_pal (0 = VRAM, 1 = page $8200),
// mem_addr and mem_we. Read data is on mem_rdata two clocks later and stays
// there until the next request.
//
// Registers ($FE40 + reg_addr):
//   0 CTRL      bit 0: bitmap on (1 at reset)
//   1 BACKDROP  palette index shown where no layer draws (0 at reset)
//   2-4 BASE    VRAM address of the bitmap's top-left pixel (17 bits), taken
//               at the start of each frame (0 at reset)
//   5-6 LINE    current line, 0-261 (0-239 visible) (read only)
//   7 STATUS    bit 0: in vertical blank (read only)
//
// init clears VRAM to 0 and loads the default palette (RGB 3-3-2: index bits
// 7-5 red, 4-2 green, 1-0 blue). It takes 131072 clocks (1.3 ms), during which
// init_busy is high and CPU requests are ignored. mr_core also requests it
// once at power-on, so the test patterns have colors before any program is
// loaded.
//
// test_mode replaces the picture with a diagnostic pattern drawn through the
// palette: 1 is a gradient from left to right (no program loaded), 2 a
// gradient from top to bottom (loaded, but the CPU has not started), 3 solid
// red (the SDRAM self-test failed).

module mr_vdp (
	input             clk,
	input             reset,				// registers to defaults
	input             init,				// pulse: clear VRAM, load default palette
	output reg        init_busy = 1'b0,
	input       [1:0] test_mode,			// 0: normal, 1-3: test patterns (below)
	input             dbg_on,				// draw the debug overlay
	input     [127:0] dbg,					// overlay contents: 2 lines of 16 hex digits

	// CPU memory port
	input             mem_req,
	input             mem_pal,
	input      [16:0] mem_addr,
	input             mem_we,
	input       [7:0] mem_wdata,
	output      [7:0] mem_rdata,

	// CPU registers
	input       [5:0] reg_addr,
	input             reg_we,
	input       [7:0] reg_wdata,
	output reg  [7:0] reg_rdata,

	output reg        vblank_irq = 1'b0,	// pulse at the start of vertical blank

	// Video
	output reg        ce_pix = 1'b0,
	output reg  [7:0] R = 8'd0,
	output reg  [7:0] G = 8'd0,
	output reg  [7:0] B = 8'd0,
	output reg        HSync = 1'b0,		// positive pulses
	output reg        VSync = 1'b0,
	output reg        HBlank = 1'b1,
	output reg        VBlank = 1'b1
);

// ---------------------------------------------------------------------------
// Timing: 400 x 262 total
// ---------------------------------------------------------------------------
localparam H_ACTIVE = 9'd320;
localparam HS_START = 9'd336;		// 16 front porch
localparam HS_END   = 9'd368;		// 32 sync, 32 back porch
localparam H_TOTAL  = 9'd400;
localparam V_ACTIVE = 9'd240;
localparam VS_START = 9'd244;		// 4 front porch
localparam VS_END   = 9'd247;		// 3 sync, 15 back porch
localparam V_TOTAL  = 9'd262;

// ---------------------------------------------------------------------------
// Registers
// ---------------------------------------------------------------------------
reg        bmp_on = 1'b1;
reg  [7:0] backdrop = 8'd0;
reg [16:0] bmp_base = 17'd0;

reg  [8:0] h = 9'd0;
reg  [8:0] v = 9'd0;
wire       in_vblank = (v >= V_ACTIVE);

always @(posedge clk) begin
	if (reset) begin
		bmp_on <= 1'b1;
		backdrop <= 8'd0;
		bmp_base <= 17'd0;
	end
	else if (reg_we) begin
		case (reg_addr)
			6'd0: bmp_on <= reg_wdata[0];
			6'd1: backdrop <= reg_wdata;
			6'd2: bmp_base[7:0] <= reg_wdata;
			6'd3: bmp_base[15:8] <= reg_wdata;
			6'd4: bmp_base[16] <= reg_wdata[0];
			default: ;
		endcase
	end
end

always @(*) begin
	case (reg_addr)
		6'd0: reg_rdata = {7'd0, bmp_on};
		6'd1: reg_rdata = backdrop;
		6'd2: reg_rdata = bmp_base[7:0];
		6'd3: reg_rdata = bmp_base[15:8];
		6'd4: reg_rdata = {7'd0, bmp_base[16]};
		6'd5: reg_rdata = v[7:0];
		6'd6: reg_rdata = {7'd0, v[8]};
		6'd7: reg_rdata = {7'd0, in_vblank};
		default: reg_rdata = 8'd0;
	endcase
end

// ---------------------------------------------------------------------------
// Initialization
// ---------------------------------------------------------------------------
reg [16:0] init_cnt = 17'd0;

always @(posedge clk) begin
	if (init) begin
		init_busy <= 1'b1;
		init_cnt <= 17'd0;
	end
	else if (init_busy) begin
		init_cnt <= init_cnt + 17'd1;
		if (init_cnt == 17'h1FFFF) init_busy <= 1'b0;
	end
end

wire [7:0] init_idx = init_cnt[7:0];
wire [7:0] def_r = {init_idx[7:5], init_idx[7:5], init_idx[7:6]};
wire [7:0] def_g = {init_idx[4:2], init_idx[4:2], init_idx[4:3]};
wire [7:0] def_b = {4{init_idx[1:0]}};

// ---------------------------------------------------------------------------
// VRAM: port A for the CPU (and init), port B for the display
// ---------------------------------------------------------------------------
reg [7:0] vram [0:131071];

wire        cpu_vram = mem_req && !mem_pal && !init_busy;
wire        va_we    = init_busy || (cpu_vram && mem_we);
wire [16:0] va_addr  = init_busy ? init_cnt : mem_addr;
wire  [7:0] va_wdata = init_busy ? 8'd0 : mem_wdata;
reg   [7:0] va_q = 8'd0;

always @(posedge clk) begin
	if (va_we) vram[va_addr] <= va_wdata;
	va_q <= vram[va_addr];
end

reg  [16:0] vb_addr = 17'd0;
reg   [7:0] vb_q = 8'd0;
always @(posedge clk) vb_q <= vram[vb_addr];

// ---------------------------------------------------------------------------
// Palette: one RAM per component, port A for the CPU, port B for the display
// ---------------------------------------------------------------------------
reg [7:0] pal_r [0:255];
reg [7:0] pal_g [0:255];
reg [7:0] pal_b [0:255];

// Page $8200: $000-$3FF sprite attributes (phase 2), $400-$7FF palette
wire       cpu_pal = mem_req && mem_pal && !init_busy && mem_addr[10];
wire       pa_init = init_busy && (init_cnt[16:8] == 9'd0);
wire [7:0] pa_idx  = init_busy ? init_idx : mem_addr[9:2];
wire       pa_we_r = pa_init || (cpu_pal && mem_we && mem_addr[1:0] == 2'd0);
wire       pa_we_g = pa_init || (cpu_pal && mem_we && mem_addr[1:0] == 2'd1);
wire       pa_we_b = pa_init || (cpu_pal && mem_we && mem_addr[1:0] == 2'd2);
reg  [7:0] pa_qr = 8'd0, pa_qg = 8'd0, pa_qb = 8'd0;

always @(posedge clk) begin
	if (pa_we_r) pal_r[pa_idx] <= init_busy ? def_r : mem_wdata;
	if (pa_we_g) pal_g[pa_idx] <= init_busy ? def_g : mem_wdata;
	if (pa_we_b) pal_b[pa_idx] <= init_busy ? def_b : mem_wdata;
	pa_qr <= pal_r[pa_idx];
	pa_qg <= pal_g[pa_idx];
	pa_qb <= pal_b[pa_idx];
end

reg  [7:0] pb_idx = 8'd0;
reg  [7:0] pb_r = 8'd0, pb_g = 8'd0, pb_b = 8'd0;
always @(posedge clk) begin
	pb_r <= pal_r[pb_idx];
	pb_g <= pal_g[pb_idx];
	pb_b <= pal_b[pb_idx];
end

// CPU read data: registered once more so it is valid two clocks after mem_req
reg        rd_pal = 1'b0, rd_pal2 = 1'b0;
reg  [1:0] rd_comp = 2'd0;
reg        rd_palrange = 1'b0;
reg  [7:0] mem_q = 8'd0;
always @(posedge clk) begin
	if (mem_req) begin
		rd_pal <= mem_pal;
		rd_comp <= mem_addr[1:0];
		rd_palrange <= mem_addr[10];
	end
	rd_pal2 <= rd_pal;
end
always @(*) begin
	if (!rd_pal) mem_q = va_q;
	else if (!rd_palrange) mem_q = 8'd0;			// sprite attributes: phase 2
	else case (rd_comp)
		2'd0: mem_q = pa_qr;
		2'd1: mem_q = pa_qg;
		2'd2: mem_q = pa_qb;
		default: mem_q = 8'd0;
	endcase
end
reg [7:0] mem_rdata_r = 8'd0;
reg       mem_req_d = 1'b0;
always @(posedge clk) begin
	mem_req_d <= mem_req;
	if (mem_req_d) mem_rdata_r <= mem_q;
end
assign mem_rdata = mem_rdata_r;

// ---------------------------------------------------------------------------
// Debug overlay: two lines of 16 hex digits (dbg[127:64], then dbg[63:0]) at
// the top left, in groups of 4, white on black. It is drawn at the output, so
// it doesn't depend on the palette or VRAM. Digits are 3x5 pixels doubled, in
// 8-pixel cells; line 0 is at y 8-17, line 1 at y 20-29, from x 8.
// ---------------------------------------------------------------------------
function [14:0] hex_glyph(input [3:0] n);		// 5 rows of 3 pixels, top row first
	case (n)
		4'h0: hex_glyph = 15'b111_101_101_101_111;
		4'h1: hex_glyph = 15'b010_110_010_010_111;
		4'h2: hex_glyph = 15'b111_001_111_100_111;
		4'h3: hex_glyph = 15'b111_001_111_001_111;
		4'h4: hex_glyph = 15'b101_101_111_001_001;
		4'h5: hex_glyph = 15'b111_100_111_001_111;
		4'h6: hex_glyph = 15'b111_100_111_101_111;
		4'h7: hex_glyph = 15'b111_001_001_001_001;
		4'h8: hex_glyph = 15'b111_101_111_101_111;
		4'h9: hex_glyph = 15'b111_101_111_001_111;
		4'hA: hex_glyph = 15'b111_101_111_101_101;
		4'hB: hex_glyph = 15'b110_101_110_101_110;
		4'hC: hex_glyph = 15'b111_100_100_100_111;
		4'hD: hex_glyph = 15'b110_101_101_101_110;
		4'hE: hex_glyph = 15'b111_100_111_100_111;
		default: hex_glyph = 15'b111_100_111_100_100;
	endcase
endfunction

wire [8:0] ov_x = h - 9'd8;
wire [8:0] ov_y = v - 9'd8;
wire       ov_line = (ov_y >= 9'd12);
wire [8:0] ov_ly = ov_line ? ov_y - 9'd12 : ov_y;
wire [4:0] ov_slot = ov_x[7:3];				// 19 cells: 4 digits, a gap, 4 digits, ...
reg  [3:0] ov_digit;
reg        ov_isdigit;
always @(*) begin
	ov_isdigit = 1'b1;
	if (ov_slot < 5'd4) ov_digit = ov_slot[3:0];
	else if (ov_slot >= 5'd5 && ov_slot < 5'd9) ov_digit = ov_slot[3:0] - 4'd1;
	else if (ov_slot >= 5'd10 && ov_slot < 5'd14) ov_digit = ov_slot[3:0] - 4'd2;
	else if (ov_slot >= 5'd15 && ov_slot < 5'd19) ov_digit = ov_slot[3:0] - 4'd3;
	else begin
		ov_digit = 4'd0;
		ov_isdigit = 1'b0;
	end
end
wire [63:0] ov_word = ov_line ? dbg[63:0] : dbg[127:64];

reg        ov_box = 1'b0, ov_dig = 1'b0, ov_show = 1'b0, ov_px = 1'b0;
reg  [3:0] ov_nib = 4'd0;
reg  [2:0] ov_row = 3'd0;
reg  [1:0] ov_col = 2'd0;
wire [14:0] ov_glyph = hex_glyph(ov_nib);

// ---------------------------------------------------------------------------
// Display
// ---------------------------------------------------------------------------
// Each pixel period is 16 clocks. At the clock where div is 15 the pixel at
// (h, v) is output and the counters advance; the next pixel is then fetched:
//   div 1: VRAM address    div 3: palette index    div 5: color ready
reg  [3:0] div = 4'd0;
reg [16:0] line_addr = 17'd0;

always @(posedge clk) begin
	div <= div + 4'd1;
	ce_pix <= (div == 4'd14);
	vblank_irq <= 1'b0;

	if (div == 4'd1) begin
		vb_addr <= line_addr + {8'd0, h};
		// Overlay, stage 1: which digit and which of its pixels
		ov_box <= dbg_on && (ov_y < 9'd22) && (ov_ly < 9'd10) && (ov_x < 9'd152);
		ov_dig <= ov_isdigit;
		ov_nib <= ov_word[(4'd15 - ov_digit) * 4 +: 4];
		ov_row <= ov_ly[3:1];
		ov_col <= ov_x[2:1];
	end
	if (div == 4'd2) begin
		// Overlay, stage 2: the pixel (column 3 is the gap between digits)
		ov_show <= ov_box;
		ov_px <= ov_box && ov_dig && (ov_col != 2'd3) && ov_glyph[14 - ov_row * 3 - ov_col];
	end
	if (div == 4'd3) begin
		case (test_mode)
			2'd1:    pb_idx <= h[8:1];
			2'd2:    pb_idx <= v[7:0];
			2'd3:    pb_idx <= 8'hE0;			// red
			default: pb_idx <= bmp_on ? vb_q : backdrop;
		endcase
	end

	if (div == 4'd15) begin
		HBlank <= (h >= H_ACTIVE);
		VBlank <= (v >= V_ACTIVE);
		HSync <= (h >= HS_START) && (h < HS_END);
		VSync <= (v >= VS_START) && (v < VS_END);
		if ((h < H_ACTIVE) && (v < V_ACTIVE) && ov_show) begin
			R <= {8{ov_px}};
			G <= {8{ov_px}};
			B <= {8{ov_px}};
		end
		else if ((h < H_ACTIVE) && (v < V_ACTIVE)) begin
			R <= pb_r;
			G <= pb_g;
			B <= pb_b;
		end
		else begin
			R <= 8'd0;
			G <= 8'd0;
			B <= 8'd0;
		end

		if (h == H_TOTAL - 9'd1) begin
			h <= 9'd0;
			if (v == V_TOTAL - 9'd1) begin
				v <= 9'd0;
				line_addr <= bmp_base;
			end
			else begin
				v <= v + 9'd1;
				line_addr <= line_addr + 17'd320;
				if (v == V_ACTIVE - 9'd1) vblank_irq <= 1'b1;
			end
		end
		else h <= h + 9'd1;
	end
end

endmodule
