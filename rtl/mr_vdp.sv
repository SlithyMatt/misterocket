// MiSTeRocket - Video Display Processor
//
// Two modes, both 60 Hz:
//   low-res   320x240, 400x262 total, 15.7 kHz (240p), one pixel per 16 clocks
//   high-res  640x480, 800x525 total, 31.5 kHz (480p), one pixel per 4 clocks
// of the 100 MHz system clock. VID_CTRL bit 7 selects the mode; a change takes
// effect at the next frame.
//
// The picture is the backdrop color, three layers drawn back to front (layer
// 0 at the back) and up to 512 sprites, each placed behind, between or in
// front of the layers by its priority. Each layer is a tile map (8x8 or 16x16
// tiles, 1/2/4/8 bpp, maps of 32-128 tiles each way, X/Y scroll, an optional
// per-line X scroll table) or a bitmap as wide as the screen (1/2/4/8 bpp).
// Pixel value 0 is transparent in layers and sprites. Programs see the
// registers in docs/IO.md; this header describes the hardware.
//
// Line rendering: each visible line is drawn into a line buffer while the
// line before it is displayed (line 0 during the last line of the frame).
// The renderer runs at one pixel per clock: the enabled layers one after
// another into the layer buffer (a palette index and the layer's level, so
// a higher layer overwrites a lower one where it is opaque), then the sprites
// into the sprite buffer (index, priority and a valid bit; the first sprite
// to cover a pixel keeps it). The display reads both buffers, picks the
// sprite pixel if its priority is at least the layer level (0 = backdrop,
// 1-3 = layers 0-2), and clears the entries it has read for the next use.
// Registers are taken when a line's rendering starts, one line before it is
// shown; bitmap addresses are taken at the start of each frame.
//
// Sprites: an evaluation pass scans SPR_COUNT entries of the sprite table,
// from entry SPR_BASE on (wrapping at 512), one per clock while the layers are
// drawn, and lists the first 64 on the line; the sprite pass then fetches and
// draws each one. If the line has more than 64 sprites, or the line time runs
// out, the rest are dropped and the overflow flag is set for that frame.
// SPR_BASE and SPR_COUNT are taken when a line starts, like the other
// registers, so a raster interrupt can switch to another set of sprites for
// the lines below (a sprite multiplexer); the defaults, 0 and 128, scan the
// table that page $8200 shows.
//
// Memories (all on-chip):
//   VRAM      256 KB in four byte-wide banks: the CPU reads and writes bytes,
//             the renderer reads 32-bit words
//   Sprites   512 x 8 bytes: entries 0-127 at CPU page $8200 offset
//             $000-$3FF, and all 512 at page $8201 offset $000-$FFF
//   Palette   256 x RGB888, CPU page $8200 offset $400-$7FF, 4 bytes per entry
//             (R, G, B, unused); the unused byte reads 0
//   Line buffers, two lines each (one drawn, one displayed)
//
// CPU memory port: pulse mem_req with mem_pal (0 = VRAM, 1 = pages $8200-$8201,
// with mem_addr[13] selecting $8201),
// mem_addr and mem_we. Read data is on mem_rdata two clocks later and stays
// there until the next request.
//
// init clears VRAM and the sprite table to 0 and loads the default palette
// (RGB 3-3-2: index bits 7-5 red, 4-2 green, 1-0 blue). It takes 65536 clocks
// (0.66 ms), during which init_busy is high and CPU requests are ignored.
//
// test_mode replaces the picture with a diagnostic pattern drawn through the
// palette: 1 is a gradient from left to right (no program loaded), 2 a
// gradient from top to bottom (loaded, but the CPU has not started), 3 solid
// red (the SDRAM self-test failed).

module mr_vdp (
	input             clk,
	input             reset,				// registers to defaults
	input             init,				// pulse: clear VRAM and sprites, load default palette
	output reg        init_busy = 1'b0,
	input       [1:0] test_mode,			// 0: normal, 1-3: test patterns (above)

	// CPU memory port
	input             mem_req,
	input             mem_pal,
	input      [17:0] mem_addr,
	input             mem_we,
	input       [7:0] mem_wdata,
	output      [7:0] mem_rdata,

	// CPU registers ($FE40 + reg_addr)
	input       [5:0] reg_addr,
	input             reg_we,
	input       [7:0] reg_wdata,
	output reg  [7:0] reg_rdata,

	output reg        vblank_irq = 1'b0,	// pulse at the start of vertical blank
	output reg        raster_irq = 1'b0,	// pulse at the start of line IRQ_LINE
	output reg        hires = 1'b0,		// the current frame is 640x480

	// Video: outputs change at the end of the clock where ce_pix is high
	output reg        ce_pix = 1'b0,
	output reg  [7:0] R = 8'd0,
	output reg  [7:0] G = 8'd0,
	output reg  [7:0] B = 8'd0,
	output reg        HSync = 1'b0,		// positive pulses
	output reg        VSync = 1'b0,
	output reg        HBlank = 1'b1,
	output reg        VBlank = 1'b1
);

integer k;

// ---------------------------------------------------------------------------
// Timing
// ---------------------------------------------------------------------------
reg  [3:0] div = 4'd0;
reg  [9:0] h = 10'd0;
reg  [9:0] v = 10'd0;
reg        next_hires = 1'b0;			// mode of the next frame, taken when its line 0 is drawn

wire [9:0] HA  = hires ? 10'd640 : 10'd320;
wire [9:0] HSS = hires ? 10'd656 : 10'd336;	// front porch 16
wire [9:0] HSE = hires ? 10'd752 : 10'd368;	// sync 96 / 32
wire [9:0] HT  = hires ? 10'd800 : 10'd400;
wire [9:0] VA  = hires ? 10'd480 : 10'd240;
wire [9:0] VSS = hires ? 10'd490 : 10'd244;
wire [9:0] VSE = hires ? 10'd492 : 10'd247;
wire [9:0] VT  = hires ? 10'd525 : 10'd262;

wire       pt = hires ? (div[1:0] == 2'd3) : (div == 4'd15);	// pixel tick
wire       line_end = pt && (h == HT - 10'd1);
wire       last_line = (v == VT - 10'd1);
wire [9:0] nv = last_line ? 10'd0 : v + 10'd1;		// the line that starts after line_end
wire       in_vblank = (v >= VA);

// Rendering starts with each line: the next visible line, or line 0 during
// the frame's last line
wire       r_start = line_end && ((nv < VA - 10'd1) || (nv == VT - 10'd1));
wire [9:0] r_start_line = (nv == VT - 10'd1) ? 10'd0 : nv + 10'd1;
wire       vb_start = line_end && (nv == VA);

// ---------------------------------------------------------------------------
// Registers
// ---------------------------------------------------------------------------
reg  [7:0] ctrl = 8'h01;				// bits 0-2 layers on, 3 sprites on, 7 high-res
reg  [7:0] backdrop = 8'd0;
reg  [7:0] bd_r = 8'd0, bd_d = 8'd0;		// backdrop for the line being drawn, and shown
reg  [9:0] irq_line = 10'd0;
reg  [7:0] l_ctrl  [0:2];				// bits 1-0 depth, 2 bitmap, 3 16x16 tiles, 5-4 map width, 7-6 map height
reg  [7:0] l_opt   [0:2];				// bits 3-0 bitmap palette offset, 4 line scroll table on
reg [17:0] l_map   [0:2];				// tile map, or bitmap
reg [17:0] l_tiles [0:2];
reg [11:0] l_hs    [0:2];
reg [11:0] l_vs    [0:2];
reg [17:0] l_ls    [0:2];				// line scroll table
reg        st_ovf = 1'b0, st_col = 1'b0;	// sprite overflow / collision in the last frame
reg  [8:0] spr_base = 9'd0;				// first sprite table entry scanned
reg  [9:0] spr_count = 10'd128;			// entries scanned (above 512 acts as 512)

initial begin
	for (k = 0; k < 3; k = k + 1) begin
		l_ctrl[k] = (k == 0) ? 8'h07 : 8'h00;		// layer 0: 8 bpp bitmap
		l_opt[k] = 8'd0;
		l_map[k] = 18'd0;
		l_tiles[k] = 18'd0;
		l_hs[k] = 12'd0;
		l_vs[k] = 12'd0;
		l_ls[k] = 18'd0;
	end
end

wire [1:0] rl = reg_addr[5:4] - 2'd1;	// layer of registers $FE50-$FE7F

always @(posedge clk) begin
	if (reset) begin
		ctrl <= 8'h01;
		backdrop <= 8'd0;
		irq_line <= 10'd0;
		spr_base <= 9'd0;
		spr_count <= 10'd128;
		for (k = 0; k < 3; k = k + 1) begin
			l_ctrl[k] <= (k == 0) ? 8'h07 : 8'h00;
			l_opt[k] <= 8'd0;
			l_map[k] <= 18'd0;
			l_tiles[k] <= 18'd0;
			l_hs[k] <= 12'd0;
			l_vs[k] <= 12'd0;
			l_ls[k] <= 18'd0;
		end
	end
	else if (reg_we) begin
		if (reg_addr[5:4] == 2'd0) begin
			case (reg_addr[3:0])
				4'h0: ctrl <= reg_wdata;
				4'h1: backdrop <= reg_wdata;
				4'h8: irq_line[7:0] <= reg_wdata;
				4'h9: irq_line[9:8] <= reg_wdata[1:0];
				4'hA: spr_base[7:0] <= reg_wdata;
				4'hB: spr_base[8] <= reg_wdata[0];
				4'hC: spr_count[7:0] <= reg_wdata;
				4'hD: spr_count[9:8] <= reg_wdata[1:0];
				default: ;
			endcase
		end
		else begin
			case (reg_addr[3:0])
				4'h0: l_ctrl[rl] <= reg_wdata;
				4'h1: l_opt[rl] <= reg_wdata;
				4'h2: l_map[rl][7:0] <= reg_wdata;
				4'h3: l_map[rl][15:8] <= reg_wdata;
				4'h4: l_map[rl][17:16] <= reg_wdata[1:0];
				4'h5: l_tiles[rl][7:0] <= reg_wdata;
				4'h6: l_tiles[rl][15:8] <= reg_wdata;
				4'h7: l_tiles[rl][17:16] <= reg_wdata[1:0];
				4'h8: l_hs[rl][7:0] <= reg_wdata;
				4'h9: l_hs[rl][11:8] <= reg_wdata[3:0];
				4'hA: l_vs[rl][7:0] <= reg_wdata;
				4'hB: l_vs[rl][11:8] <= reg_wdata[3:0];
				4'hC: l_ls[rl][7:0] <= reg_wdata;
				4'hD: l_ls[rl][15:8] <= reg_wdata;
				4'hE: l_ls[rl][17:16] <= reg_wdata[1:0];
				default: ;
			endcase
		end
	end
end

always @(*) begin
	reg_rdata = 8'd0;
	if (reg_addr[5:4] == 2'd0) begin
		case (reg_addr[3:0])
			4'h0: reg_rdata = ctrl;
			4'h1: reg_rdata = backdrop;
			4'h5: reg_rdata = v[7:0];
			4'h6: reg_rdata = {6'd0, v[9:8]};
			4'h7: reg_rdata = {4'd0, hires, st_col, st_ovf, in_vblank};
			4'h8: reg_rdata = irq_line[7:0];
			4'h9: reg_rdata = {6'd0, irq_line[9:8]};
			4'hA: reg_rdata = spr_base[7:0];
			4'hB: reg_rdata = {7'd0, spr_base[8]};
			4'hC: reg_rdata = spr_count[7:0];
			4'hD: reg_rdata = {6'd0, spr_count[9:8]};
			default: ;
		endcase
	end
	else begin
		case (reg_addr[3:0])
			4'h0: reg_rdata = l_ctrl[rl];
			4'h1: reg_rdata = l_opt[rl];
			4'h2: reg_rdata = l_map[rl][7:0];
			4'h3: reg_rdata = l_map[rl][15:8];
			4'h4: reg_rdata = {6'd0, l_map[rl][17:16]};
			4'h5: reg_rdata = l_tiles[rl][7:0];
			4'h6: reg_rdata = l_tiles[rl][15:8];
			4'h7: reg_rdata = {6'd0, l_tiles[rl][17:16]};
			4'h8: reg_rdata = l_hs[rl][7:0];
			4'h9: reg_rdata = {4'd0, l_hs[rl][11:8]};
			4'hA: reg_rdata = l_vs[rl][7:0];
			4'hB: reg_rdata = {4'd0, l_vs[rl][11:8]};
			4'hC: reg_rdata = l_ls[rl][7:0];
			4'hD: reg_rdata = l_ls[rl][15:8];
			4'hE: reg_rdata = {6'd0, l_ls[rl][17:16]};
			default: ;
		endcase
	end
end

// ---------------------------------------------------------------------------
// Initialization
// ---------------------------------------------------------------------------
reg [15:0] init_cnt = 16'd0;

always @(posedge clk) begin
	if (init) begin
		init_busy <= 1'b1;
		init_cnt <= 16'd0;
	end
	else if (init_busy) begin
		init_cnt <= init_cnt + 16'd1;
		if (&init_cnt) init_busy <= 1'b0;
	end
end

wire [7:0] init_idx = init_cnt[7:0];
wire [7:0] def_r = {init_idx[7:5], init_idx[7:5], init_idx[7:6]};
wire [7:0] def_g = {init_idx[4:2], init_idx[4:2], init_idx[4:3]};
wire [7:0] def_b = {4{init_idx[1:0]}};

// ---------------------------------------------------------------------------
// VRAM: four byte lanes; port A for the CPU (and init), port B for the renderer
// For synthesis, each lane is an explicit true dual-port altsyncram: from the
// behavioral code, Quartus builds a second copy of the whole RAM for port B,
// or runs out of memory making port A from registers. Simulation uses the
// behavioral code, which acts the same.
// ---------------------------------------------------------------------------
wire        cpu_vram = mem_req && !mem_pal && !init_busy;
wire [15:0] va_addr  = init_busy ? init_cnt : mem_addr[17:2];
wire  [7:0] va_wdata = init_busy ? 8'd0 : mem_wdata;
wire  [7:0] va_q [0:3];
reg  [15:0] vb_addr = 16'd0;			// renderer word address
wire [31:0] vb_q;						// its data, two clocks after vb_addr is set

genvar gi;
generate
	for (gi = 0; gi < 4; gi = gi + 1) begin : vram_lane
		wire      we = init_busy || (cpu_vram && mem_we && (mem_addr[1:0] == gi));
`ifdef SIMULATION
		reg [7:0] ram [0:65535];
		reg [7:0] qa = 8'd0, qb = 8'd0;
		always @(posedge clk) begin
			if (we) begin
				ram[va_addr] <= va_wdata;
				qa <= va_wdata;
			end
			else qa <= ram[va_addr];
		end
		always @(posedge clk) qb <= ram[vb_addr];
`else
		wire [7:0] qa, qb;
		altsyncram #(
			.intended_device_family("Cyclone V"),
			.lpm_type("altsyncram"),
			.operation_mode("BIDIR_DUAL_PORT"),
			.ram_block_type("M10K"),
			.width_a(8), .widthad_a(16), .numwords_a(65536), .width_byteena_a(1),
			.width_b(8), .widthad_b(16), .numwords_b(65536), .width_byteena_b(1),
			.address_reg_b("CLOCK0"),
			.indata_reg_b("CLOCK0"),
			.wrcontrol_wraddress_reg_b("CLOCK0"),
			.outdata_reg_a("UNREGISTERED"),
			.outdata_reg_b("UNREGISTERED"),
			.read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"),
			.read_during_write_mode_port_b("NEW_DATA_NO_NBE_READ"),
			.read_during_write_mode_mixed_ports("OLD_DATA"),
			.power_up_uninitialized("FALSE")
		) ram (
			.clock0(clk), .clock1(1'b1),
			.clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1),
			.aclr0(1'b0), .aclr1(1'b0),
			.addressstall_a(1'b0), .addressstall_b(1'b0),
			.byteena_a(1'b1), .byteena_b(1'b1),
			.rden_a(1'b1), .rden_b(1'b1),
			.address_a(va_addr), .data_a(va_wdata), .wren_a(we), .q_a(qa),
			.address_b(vb_addr), .data_b(8'd0), .wren_b(1'b0), .q_b(qb),
			.eccstatus()
		);
`endif
		assign va_q[gi] = qa;
		assign vb_q[8*gi +: 8] = qb;
	end
endgenerate

// ---------------------------------------------------------------------------
// Sprite table: 512 x 8 bytes in eight byte lanes; port A for the CPU (and
// init), port B for the renderer. Page $8200 offset $000-$3FF is entries
// 0-127; page $8201 (mem_addr[13]) is all 512, mirrored at $1000.
// ---------------------------------------------------------------------------
//   +0     X, bits 7-0          +1  bits 1-0: X bits 9-8 (X wraps at 1024)
//   +2     Y, bits 7-0          +3  bits 1-0: Y bits 9-8 (Y wraps at 1024)
//   +4     graphics address / 32, bits 7-0
//   +5     bits 4-0: graphics address / 32, bits 12-8
//   +6     bits 1-0 width, 3-2 height (8/16/32/64), 4: 8 bpp (else 4 bpp),
//          5 H flip, 6 V flip
//   +7     bits 3-0 palette offset (4 bpp), 5-4 priority, 7 on
wire        cpu_sat  = mem_req && mem_pal && !init_busy && (mem_addr[13] || !mem_addr[10]);
wire        sat_init = init_busy && (init_cnt[15:9] == 7'd0);
wire  [8:0] saa      = init_busy ? init_cnt[8:0] : mem_addr[13] ? mem_addr[11:3] : {2'd0, mem_addr[9:3]};
wire  [7:0] sa_qa [0:7];
reg   [8:0] sa_addr = 9'd0;			// renderer entry
wire [63:0] sa_q;						// its data, two clocks later

generate
	for (gi = 0; gi < 8; gi = gi + 1) begin : sat_lane
		reg [7:0] ram [0:511];
		reg [7:0] qa = 8'd0, qb = 8'd0;
		wire      we = sat_init || (cpu_sat && mem_we && (mem_addr[2:0] == gi));
		always @(posedge clk) begin
			if (we) ram[saa] <= init_busy ? 8'd0 : mem_wdata;
			qa <= ram[saa];
		end
		always @(posedge clk) qb <= ram[sa_addr];
		assign sa_qa[gi] = qa;
		assign sa_q[8*gi +: 8] = qb;
	end
endgenerate

// ---------------------------------------------------------------------------
// Palette: one RAM per component, port A for the CPU, port B for the display
// ---------------------------------------------------------------------------
reg [7:0] pal_r [0:255];
reg [7:0] pal_g [0:255];
reg [7:0] pal_b [0:255];

wire       cpu_pal = mem_req && mem_pal && !init_busy && !mem_addr[13] && mem_addr[10];
wire       pa_init = init_busy && (init_cnt[15:8] == 8'd0);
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
reg        rd_pal = 1'b0;
reg  [2:0] rd_lane = 3'd0;
reg        rd_palrange = 1'b0;
reg  [7:0] mem_q;
always @(posedge clk) begin
	if (mem_req) begin
		rd_pal <= mem_pal;
		rd_lane <= mem_addr[2:0];
		rd_palrange <= mem_addr[10] && !mem_addr[13];
	end
end
always @(*) begin
	if (!rd_pal) mem_q = va_q[rd_lane[1:0]];
	else if (!rd_palrange) mem_q = sa_qa[rd_lane];
	else case (rd_lane[1:0])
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
// Line buffers: 2 x 1024 entries; port A written by the renderer, port B read
// and cleared by the display
// ---------------------------------------------------------------------------

reg        lba_we = 1'b0;
reg [10:0] lba_addr = 11'd0;
reg  [9:0] lba_d = 10'd0;
reg        sba_we = 1'b0;
reg [10:0] sba_addr = 11'd0;
reg [10:0] sba_d = 11'd0;

reg [10:0] db_addr = 11'd0;
wire       db_we;
wire [9:0] lbb_q;						// {layer level, palette index}; level 0: nothing drawn
wire [10:0] sbb_q;						// {valid, priority, palette index}

mr_tdpram #(.DW(10), .AW(11)) lbuf (
	.clk(clk),
	.we_a(lba_we), .addr_a(lba_addr), .d_a(lba_d), .q_a(),
	.we_b(db_we), .addr_b(db_addr), .d_b(10'd0), .q_b(lbb_q)
);
mr_tdpram #(.DW(11), .AW(11)) sbuf (
	.clk(clk),
	.we_a(sba_we), .addr_a(sba_addr), .d_a(sba_d), .q_a(),
	.we_b(db_we), .addr_b(db_addr), .d_b(11'd0), .q_b(sbb_q)
);

// ---------------------------------------------------------------------------
// Renderer
// ---------------------------------------------------------------------------
// Pixel n of a row of packed pixels (byte j at bits 8j+7..8j; within a byte
// the leftmost pixel is in the high bits)
function [7:0] pix(input [127:0] rb, input [1:0] d, input [3:0] i);
	case (d)
		2'd3: pix = rb[8*i +: 8];
		2'd2: pix = {4'd0, i[0] ? rb[8*(i>>1) +: 4] : rb[8*(i>>1) + 4 +: 4]};
		2'd1: pix = {6'd0, rb[8*(i>>2) + 6 - 2*i[1:0] +: 2]};
		default: pix = {7'd0, rb[8*(i>>3) + 7 - i[2:0]]};
	endcase
endfunction

localparam [3:0] P_IDLE = 4'd0, P_LSEL = 4'd1, P_LSET = 4'd2, P_LSW1 = 4'd3, P_LSW2 = 4'd4,
                 P_LC1 = 4'd5, P_LC2 = 4'd6, P_LRUN = 4'd7, P_SWAIT = 4'd8, P_SA = 4'd9,
                 P_SA1 = 4'd10, P_SA2 = 4'd11, P_SC = 4'd12, P_SF = 4'd13, P_SW = 4'd14, P_SE = 4'd15;
localparam [2:0] F_IDLE = 3'd0, F_MAP = 3'd1, F_MW = 3'd2, F_ME = 3'd3, F_ADDR = 3'd4,
                 F_DAT = 3'd5, F_WAIT = 3'd6, F_HOLD = 3'd7;

reg  [3:0] ph = P_IDLE;
reg  [9:0] r_line = 10'd0;
reg        r_half = 1'b0;
reg        r_hi = 1'b0;
reg  [1:0] r_layer = 2'd0;
reg        r_spr = 1'b0;
wire [9:0] r_W = r_hi ? 10'd640 : 10'd320;
reg [17:0] fbase [0:2];					// bitmap addresses for this frame
reg        ovf_acc = 1'b0, col_acc = 1'b0;

// The layer being drawn
reg  [1:0] ly_d = 2'd0;					// depth: 1 << ly_d bits per pixel
reg        ly_bm = 1'b0, ly_t16 = 1'b0, ly_lse = 1'b0;
reg  [1:0] ly_mw = 2'd0, ly_mh = 2'd0;
reg  [3:0] ly_pal = 4'd0;
reg [17:0] ly_map = 18'd0, ly_tiles = 18'd0, ly_ls = 18'd0;
reg [11:0] ly_hs = 12'd0, ly_vs = 12'd0;
reg [15:0] ly_lsv = 16'd0;				// this line's entry in the line scroll table
reg  [1:0] ly_lvl = 2'd0;
reg [11:0] ly_xs = 12'd0, ly_ys = 12'd0;
reg  [6:0] t_row = 7'd0, t_col = 7'd0;
reg  [3:0] t_fy = 4'd0, t_fx = 4'd0;
reg [17:0] t_rowbase = 18'd0;

wire [2:0] tsh   = ly_t16 ? 3'd4 : 3'd3;				// log2 tile size
wire [3:0] tmask = ly_t16 ? 4'd15 : 4'd7;
wire [3:0] ybits = 4'd5 + {2'd0, ly_mh} + {1'b0, tsh};	// map height in pixels, log2
wire [3:0] xbits = 4'd5 + {2'd0, ly_mw} + {1'b0, tsh};
wire [6:0] cmask = (7'd32 << ly_mw) - 7'd1;			// map width in tiles - 1
wire [2:0] rbl   = tsh + {1'b0, ly_d} - 3'd3;			// log2 bytes per tile row (0-4)
wire [3:0] tbl   = {1'b0, tsh} + {1'b0, rbl};			// log2 bytes per tile (3-8)
wire [3:0] t_nw  = (rbl <= 3'd2) ? 4'd1 : (rbl == 3'd3) ? 4'd2 : 4'd4;	// words per tile row

// Fetcher: fills the next chunk (a tile row, or 2-4 bytes of a bitmap)
reg  [2:0] fs = F_IDLE;
reg  [6:0] f_col = 7'd0;				// map column of the next tile
reg [17:0] f_baddr = 18'd0;				// bitmap: address of the next chunk
reg        f_half = 1'b0;
reg [15:0] f_ent = 16'd0;
reg  [1:0] f_boff = 2'd0;
reg  [3:0] f_nw = 4'd0, f_wi = 4'd0, f_wr = 4'd0;
reg [127:0] f_row = 128'd0;
reg        f_hf = 1'b0;
reg  [3:0] f_pal = 4'd0;
reg  [4:0] f_n = 5'd0;
reg        iss_v1 = 1'b0, iss_v2 = 1'b0;	// word reads in flight, and their slots
reg  [3:0] iss_i1 = 4'd0, iss_i2 = 4'd0;

// The next chunk, decoded
reg  [7:0] Pn [0:15];
reg  [4:0] Pn_n = 5'd0;
reg        Pn_hf = 1'b0;
reg  [3:0] Pn_pal = 4'd0;
reg        nx_v = 1'b0;

// Emitter: the chunk being drawn
reg  [7:0] Pc [0:15];
reg  [4:0] ec_n = 5'd0;
reg        ec_hf = 1'b0;
reg  [3:0] ec_pal = 4'd0;
reg        ec_v = 1'b0;
reg  [3:0] ek = 4'd0;
reg signed [11:0] ex = 12'sd0;			// x of the next pixel (negative: scrolled off)
wire       last_px = ({1'b0, ek} == ec_n - 5'd1);
wire       take = (ph == P_LRUN) && nx_v && (!ec_v || last_px);
wire [3:0] e_src = ec_hf ? (ec_n[3:0] - 4'd1 - ek) : ek;
reg        w_v = 1'b0;					// emitted pixel
reg signed [11:0] w_x = 12'sd0;
reg  [7:0] w_p = 8'd0;
reg  [7:0] w_idx = 8'd0;
reg  [1:0] w_lvl = 2'd0;

// Sprite evaluation: lists the sprites on the line
reg        ev_run = 1'b0, ev_done = 1'b0;
reg  [9:0] ev_i = 10'd0;				// entries scanned
reg  [9:0] ev_len = 10'd0;				// entries to scan
reg  [8:0] ev_base = 9'd0;
reg        ev_v1 = 1'b0, ev_v2 = 1'b0;
reg  [8:0] ev_n1 = 9'd0, ev_n2 = 9'd0;
reg  [6:0] ev_cnt = 7'd0;
reg  [8:0] sl_num [0:63];
reg  [5:0] sl_dy  [0:63];
wire [9:0] ev_y   = {sa_q[25:24], sa_q[23:16]};
wire [9:0] ev_dy  = r_line - ev_y;
wire [6:0] ev_hpx = 7'd8 << sa_q[51:50];
wire       ev_vis = sa_q[63] && (ev_dy < {3'd0, ev_hpx});

// Sprite pass
reg  [6:0] sp_j = 7'd0;
reg  [5:0] s_dy = 6'd0;
reg  [9:0] s_x = 10'd0;
reg [12:0] s_gfx = 13'd0;
reg  [1:0] s_ws = 2'd0, s_hs = 2'd0, s_pri = 2'd0;
reg        s_b8 = 1'b0, s_hf = 1'b0, s_vf = 1'b0;
reg  [3:0] s_pal = 4'd0;
reg  [4:0] s_nw = 5'd0, s_wi = 5'd0, s_wr = 5'd0;
reg [511:0] s_row = 512'd0;
reg        s_iss1 = 1'b0, s_iss2 = 1'b0;
reg  [3:0] s_i1 = 4'd0, s_i2 = 4'd0;
reg  [5:0] s_k = 6'd0;
wire [6:0] s_w    = 7'd8 << s_ws;
wire [6:0] s_hpx  = 7'd8 << s_hs;
wire [2:0] s_rbl  = s_b8 ? (3'd3 + {1'b0, s_ws}) : (3'd2 + {1'b0, s_ws});
wire [5:0] s_src  = s_hf ? (s_w[5:0] - 6'd1 - s_k) : s_k;
wire [7:0] s_byte = s_row[8*s_src[5:0] +: 8];
wire [7:0] s_nib  = s_row[8*s_src[5:1] +: 8];
wire [7:0] s_p    = s_b8 ? s_byte : {4'd0, s_src[0] ? s_nib[3:0] : s_nib[7:4]};
reg        e_v = 1'b0;					// emitted sprite pixel
reg  [9:0] e_x = 10'd0;
reg  [7:0] e_p = 8'd0, e_idx = 8'd0;
reg  [1:0] e_pri = 2'd0;
reg [639:0] occ = 640'd0;				// pixels of this line already taken by a sprite

always @(posedge clk) begin
	lba_we <= 1'b0;
	sba_we <= 1'b0;
	w_v <= 1'b0;
	e_v <= 1'b0;

	// Word reads in flight (layers and sprites): the data is on vb_q two
	// clocks after the address is set
	iss_v2 <= iss_v1;
	iss_i2 <= iss_i1;
	iss_v1 <= 1'b0;
	if (iss_v2) begin
		f_row[32*iss_i2 +: 32] <= vb_q;
		f_wr <= f_wr + 4'd1;
	end
	s_iss2 <= s_iss1;
	s_i2 <= s_i1;
	s_iss1 <= 1'b0;
	if (s_iss2) begin
		s_row[32*s_i2 +: 32] <= vb_q;
		s_wr <= s_wr + 5'd1;
	end

	// Sprite evaluation, alongside the layers
	ev_v1 <= 1'b0;
	ev_v2 <= ev_v1;
	ev_n2 <= ev_n1;
	if (ev_run) begin
		if (ev_i != ev_len) begin
			sa_addr <= ev_base + ev_i[8:0];
			ev_v1 <= 1'b1;
			ev_n1 <= ev_base + ev_i[8:0];
			ev_i <= ev_i + 10'd1;
		end
		else if (!ev_v1 && !ev_v2) begin
			ev_run <= 1'b0;
			ev_done <= 1'b1;
		end
	end
	if (ev_v2 && ev_vis) begin
		if (!ev_cnt[6]) begin
			sl_num[ev_cnt[5:0]] <= ev_n2;
			sl_dy[ev_cnt[5:0]] <= ev_dy[5:0];
			ev_cnt <= ev_cnt + 7'd1;
		end
		else ovf_acc <= 1'b1;
	end

	// Emitted pixels into the layer buffer
	if (w_v && (w_p != 8'd0) && !w_x[11] && (w_x[10:0] < {1'b0, r_W})) begin
		lba_we <= 1'b1;
		lba_addr <= {r_half, w_x[9:0]};
		lba_d <= {w_lvl, w_idx};
	end

	// Emitted sprite pixels into the sprite buffer: the first sprite wins
	if (e_v && (e_p != 8'd0) && (e_x < r_W)) begin
		if (occ[e_x]) col_acc <= 1'b1;
		else begin
			occ[e_x] <= 1'b1;
			sba_we <= 1'b1;
			sba_addr <= {r_half, e_x};
			sba_d <= {1'b1, e_pri, e_idx};
		end
	end

	case (ph)
		P_IDLE: ;

		// Next enabled layer, or the sprites
		P_LSEL: begin
			fs <= F_IDLE;
			nx_v <= 1'b0;
			ec_v <= 1'b0;
			if (r_layer == 2'd3) ph <= P_SWAIT;
			else if (ctrl[r_layer]) ph <= P_LSET;
			else r_layer <= r_layer + 2'd1;
		end

		P_LSET: begin
			ly_d <= l_ctrl[r_layer][1:0];
			ly_bm <= l_ctrl[r_layer][2];
			ly_t16 <= l_ctrl[r_layer][3];
			ly_mw <= (l_ctrl[r_layer][5:4] == 2'd3) ? 2'd2 : l_ctrl[r_layer][5:4];
			ly_mh <= (l_ctrl[r_layer][7:6] == 2'd3) ? 2'd2 : l_ctrl[r_layer][7:6];
			ly_pal <= l_opt[r_layer][3:0];
			ly_lse <= l_opt[r_layer][4] && !l_ctrl[r_layer][2];
			ly_map <= l_map[r_layer];
			ly_tiles <= l_tiles[r_layer];
			ly_hs <= l_hs[r_layer];
			ly_vs <= l_vs[r_layer];
			ly_ls <= l_ls[r_layer];
			ly_lvl <= r_layer + 2'd1;
			ly_lsv <= 16'd0;
			// Line scroll entry: a 16-bit word at table + 2 * line
			vb_addr <= ({l_ls[r_layer][17:1], 1'b0} + {6'd0, r_line, 1'b0}) >> 2;
			ph <= P_LSW1;
		end
		P_LSW1: begin
			f_half <= ly_ls[1] ^ r_line[0];
			ph <= P_LSW2;
		end
		P_LSW2: begin
			if (ly_lse) ly_lsv <= f_half ? vb_q[31:16] : vb_q[15:0];
			ph <= P_LC1;
		end

		P_LC1: begin
			ly_ys <= ({2'd0, r_line} + ly_vs) & ((12'd1 << ybits) - 12'd1);
			ly_xs <= (ly_hs + ly_lsv[11:0]) & ((12'd1 << xbits) - 12'd1);
			// Bitmap: line address = frame address + line * bytes per line
			// (bytes per line = 5 << (depth + 3), x2 in high-res)
			f_baddr <= {fbase[r_layer][17:2], 2'b00} + (({7'd0, r_line} * 18'd5) << ({1'b0, ly_d} + 3'd3 + {2'd0, r_hi}));
			ph <= P_LC2;
		end
		P_LC2: begin
			t_row <= ly_ys >> tsh;
			t_fy <= ly_ys[3:0] & tmask;
			t_col <= ly_xs >> tsh;
			t_fx <= ly_xs[3:0] & tmask;
			f_col <= (ly_xs >> tsh) & cmask;
			t_rowbase <= {ly_map[17:1], 1'b0} + ({10'd0, ly_ys >> tsh} << (4'd6 + {2'd0, ly_mw}));
			ex <= ly_bm ? 12'sd0 : -$signed({8'd0, ly_xs[3:0] & tmask});
			fs <= ly_bm ? F_ADDR : F_MAP;
			f_wr <= 4'd0;
			ph <= P_LRUN;
		end

		P_LRUN: begin
			if (ex >= $signed({2'd0, r_W})) begin
				r_layer <= r_layer + 2'd1;
				ph <= P_LSEL;
			end
		end

		// Sprites
		P_SWAIT: begin
			if (!r_spr) ph <= P_IDLE;
			else if (ev_done) begin
				sp_j <= 7'd0;
				occ <= 640'd0;
				ph <= (ev_cnt == 7'd0) ? P_IDLE : P_SA;
			end
		end
		P_SA: begin
			sa_addr <= sl_num[sp_j[5:0]];
			s_dy <= sl_dy[sp_j[5:0]];
			ph <= P_SA1;
		end
		P_SA1: ph <= P_SA2;
		P_SA2: begin
			s_x <= {sa_q[9:8], sa_q[7:0]};
			s_gfx <= {sa_q[44:40], sa_q[39:32]};
			s_ws <= sa_q[49:48];
			s_hs <= sa_q[51:50];
			s_b8 <= sa_q[52];
			s_hf <= sa_q[53];
			s_vf <= sa_q[54];
			s_pal <= sa_q[59:56];
			s_pri <= sa_q[61:60];
			ph <= P_SC;
		end
		P_SC: begin
			// Row address = graphics + row * bytes per row; then 1-16 words
			vb_addr <= ({s_gfx, 5'd0} + ({11'd0, s_vf ? (s_hpx[5:0] - 6'd1 - s_dy) : s_dy} << s_rbl)) >> 2;
			s_nw <= 5'd1 << (s_rbl - 3'd2);
			s_wi <= 5'd1;
			s_wr <= 5'd0;
			s_iss1 <= 1'b1;
			s_i1 <= 4'd0;
			s_k <= 6'd0;
			ph <= ((5'd1 << (s_rbl - 3'd2)) == 5'd1) ? P_SW : P_SF;
		end
		P_SF: begin
			vb_addr <= vb_addr + 16'd1;
			s_iss1 <= 1'b1;
			s_i1 <= s_wi[3:0];
			s_wi <= s_wi + 5'd1;
			if (s_wi == s_nw - 5'd1) ph <= P_SW;
		end
		P_SW: if (s_wr == s_nw) ph <= P_SE;
		P_SE: begin
			e_v <= 1'b1;
			e_x <= s_x + {4'd0, s_k};
			e_p <= s_p;
			e_idx <= s_b8 ? s_p : {s_pal, s_p[3:0]};
			e_pri <= s_pri;
			s_k <= s_k + 6'd1;
			if ({1'b0, s_k} == s_w - 7'd1) begin
				sp_j <= sp_j + 7'd1;
				ph <= (sp_j + 7'd1 == ev_cnt) ? P_IDLE : P_SA;
			end
		end
	endcase

	// Layer fetcher and emitter (in P_LRUN)
	if (ph == P_LRUN) begin
		case (fs)
			F_MAP: begin
				vb_addr <= (t_rowbase + {9'd0, f_col, 1'b0}) >> 2;
				f_half <= t_rowbase[1] ^ f_col[0];
				fs <= F_MW;
			end
			F_MW: fs <= F_ME;
			F_ME: begin
				f_ent <= f_half ? vb_q[31:16] : vb_q[15:0];
				fs <= F_ADDR;
			end
			F_ADDR: begin
				if (ly_bm) begin
					vb_addr <= f_baddr[17:2];
					f_boff <= f_baddr[1:0];
					f_nw <= 4'd1;
					f_hf <= 1'b0;
					f_pal <= ly_pal;
					f_n <= (ly_d == 2'd3) ? 5'd4 : (ly_d == 2'd2) ? 5'd8 : 5'd16;
					f_baddr <= f_baddr + ((ly_d == 2'd0) ? 18'd2 : 18'd4);
				end
				else begin
					vb_addr <= ({ly_tiles[17:2], 2'b00} + ({7'd0, f_ent[9:0]} << tbl)
					           + ({13'd0, f_ent[11] ? (tmask - t_fy) : t_fy} << rbl)) >> 2;
					f_boff <= ({2'd0, f_ent[11] ? (tmask - t_fy) : t_fy} << rbl);
					f_nw <= t_nw;
					f_hf <= f_ent[10];
					f_pal <= f_ent[15:12];
					f_n <= ly_t16 ? 5'd16 : 5'd8;
					f_col <= (f_col + 7'd1) & cmask;
				end
				iss_v1 <= 1'b1;
				iss_i1 <= 4'd0;
				f_wi <= 4'd1;
				f_wr <= 4'd0;
				fs <= (!ly_bm && t_nw != 4'd1) ? F_DAT : F_WAIT;
			end
			F_DAT: begin
				vb_addr <= vb_addr + 16'd1;
				iss_v1 <= 1'b1;
				iss_i1 <= f_wi;
				f_wi <= f_wi + 4'd1;
				if (f_wi == f_nw - 4'd1) fs <= F_WAIT;
			end
			F_WAIT: begin
				if (f_wr == f_nw) begin
					for (k = 0; k < 16; k = k + 1)
						Pn[k] <= pix(f_row >> {f_boff, 3'd0}, ly_d, k[3:0]);
					Pn_n <= f_n;
					Pn_hf <= f_hf;
					Pn_pal <= f_pal;
					nx_v <= 1'b1;
					fs <= F_HOLD;
				end
			end
			F_HOLD: if (take) fs <= ly_bm ? F_ADDR : F_MAP;
			default: ;
		endcase

		w_v <= ec_v;
		if (ec_v) begin
			w_x <= ex;
			w_p <= Pc[e_src];
			w_idx <= (ly_d == 2'd3) ? Pc[e_src] : {ec_pal, Pc[e_src][3:0]};
			w_lvl <= ly_lvl;
			ex <= ex + 12'sd1;
			ek <= ek + 4'd1;
			if (last_px) ec_v <= 1'b0;
		end
		if (take) begin
			for (k = 0; k < 16; k = k + 1) Pc[k] <= Pn[k];
			ec_n <= Pn_n;
			ec_hf <= Pn_hf;
			ec_pal <= Pn_pal;
			ek <= 4'd0;
			ec_v <= 1'b1;
			nx_v <= 1'b0;
		end
	end

	// A new line: start drawing it, abandoning the last one if it isn't done
	if (r_start) begin
		if (ph != P_IDLE || ev_run) ovf_acc <= 1'b1;
		r_line <= r_start_line;
		r_half <= r_start_line[0];
		r_hi <= (r_start_line == 10'd0) ? ctrl[7] : hires;
		bd_r <= backdrop;
		r_layer <= 2'd0;
		r_spr <= ctrl[3];
		ph <= P_LSEL;
		fs <= F_IDLE;
		nx_v <= 1'b0;
		ec_v <= 1'b0;
		ev_run <= ctrl[3];
		ev_done <= 1'b0;
		ev_i <= 10'd0;
		ev_len <= (spr_count > 10'd512) ? 10'd512 : spr_count;
		ev_base <= spr_base;
		ev_cnt <= 7'd0;
		if (r_start_line == 10'd0)
			for (k = 0; k < 3; k = k + 1) fbase[k] <= l_map[k];
	end

	if (vb_start) begin
		st_ovf <= ovf_acc;
		st_col <= col_acc;
		ovf_acc <= 1'b0;
		col_acc <= 1'b0;
	end
end

// ---------------------------------------------------------------------------
// Display
// ---------------------------------------------------------------------------
// At each pixel tick the line buffers are addressed for the pixel at (h, v).
// Two clocks later their data is merged into a palette index (and the entries
// cleared), and two clocks after that the color is ready; it is output at the
// next pixel tick, with the sync and blank signals for that pixel.
reg  [4:0] dc = 5'd0;					// clocks since the pixel tick
reg        d_act = 1'b0, d_hb = 1'b1, d_vb = 1'b1, d_hs = 1'b0, d_vs = 1'b0;
reg  [9:0] d_x = 10'd0, d_y = 10'd0;

assign db_we = (dc == 5'd2) && d_act;

wire       m_sv = sbb_q[10];
wire [1:0] m_sp = sbb_q[9:8];
wire [1:0] m_lv = lbb_q[9:8];

always @(posedge clk) begin
	div <= div + 4'd1;
	ce_pix <= hires ? (div[1:0] == 2'd2) : (div == 4'd14);
	vblank_irq <= 1'b0;
	raster_irq <= 1'b0;
	if (dc != 5'd31) dc <= dc + 5'd1;

	if (dc == 5'd2) begin
		case (test_mode)
			2'd1:    pb_idx <= d_x[8:1];
			2'd2:    pb_idx <= d_y[7:0];
			2'd3:    pb_idx <= 8'hE0;			// red
			default: pb_idx <= (m_sv && m_sp >= m_lv) ? sbb_q[7:0] :
			                   (m_lv != 2'd0) ? lbb_q[7:0] : bd_d;
		endcase
	end

	if (pt) begin
		// Output the pixel addressed at the last tick
		HBlank <= d_hb;
		VBlank <= d_vb;
		HSync <= d_hs;
		VSync <= d_vs;
		R <= d_act ? pb_r : 8'd0;
		G <= d_act ? pb_g : 8'd0;
		B <= d_act ? pb_b : 8'd0;

		// Address this one
		db_addr <= {v[0], h};
		d_x <= h;
		d_y <= v;
		d_act <= (h < HA) && (v < VA);
		d_hb <= (h >= HA);
		d_vb <= (v >= VA);
		d_hs <= (h >= HSS) && (h < HSE);
		d_vs <= (v >= VSS) && (v < VSE);
		dc <= 5'd1;

		if (line_end) begin
			h <= 10'd0;
			v <= nv;
			bd_d <= bd_r;
			if (last_line) hires <= next_hires;
			if (nv == VA) vblank_irq <= 1'b1;
			if (nv == irq_line) raster_irq <= 1'b1;
			if (nv == VT - 10'd1) next_hires <= ctrl[7];
		end
		else h <= h + 10'd1;
	end
end

endmodule
