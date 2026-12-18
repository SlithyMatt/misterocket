// MiSTeRocket - VDP testbench
//
// Runs mr_vdp on its own and compares whole frames against a reference
// model of the picture. VRAM, the palette and the sprite table are filled
// with random data, so tile maps, tiles, line scroll tables and sprite
// graphics are all random; each test sets up the layers and sprites and
// checks every pixel of a frame, plus the sprite overflow and collision
// flags. From the sim directory:
//   make vdp
`timescale 1ns/1ps

module tb_vdp;

reg clk = 1'b0;
always #5 clk = ~clk;

reg         init = 1'b0;
reg         mem_req = 1'b0, mem_pal = 1'b0, mem_we = 1'b0;
reg  [17:0] mem_addr = 18'd0;
reg   [7:0] mem_wdata = 8'd0;
reg   [5:0] reg_addr = 6'd0;
reg         reg_we = 1'b0;
reg   [7:0] reg_wdata = 8'd0;
wire  [7:0] mem_rdata, reg_rdata;
wire        init_busy, vblank_irq, raster_irq, hires, ce_pix, HSync, VSync, HBlank, VBlank;
wire  [7:0] R, G, B;

mr_vdp dut (
	.clk(clk), .reset(1'b0), .init(init), .init_busy(init_busy), .test_mode(2'd0),
	.mem_req(mem_req), .mem_pal(mem_pal), .mem_addr(mem_addr), .mem_we(mem_we),
	.mem_wdata(mem_wdata), .mem_rdata(mem_rdata),
	.reg_addr(reg_addr), .reg_we(reg_we), .reg_wdata(reg_wdata), .reg_rdata(reg_rdata),
	.vblank_irq(vblank_irq), .raster_irq(raster_irq), .hires(hires),
	.ce_pix(ce_pix), .R(R), .G(G), .B(B),
	.HSync(HSync), .VSync(VSync), .HBlank(HBlank), .VBlank(VBlank)
);

integer errors = 0, checks = 0;

task check(input [8*48-1:0] what, input integer got, input integer want);
	begin
		checks = checks + 1;
		if (got !== want) begin
			$display("FAIL %0s: got %0d, expected %0d", what, got, want);
			errors = errors + 1;
		end
	end
endtask

// ---------------------------------------------------------------------------
// Shadow state: what the model draws from
// ---------------------------------------------------------------------------
reg  [7:0] vram [0:262143];
reg  [7:0] sat  [0:1023];
reg  [7:0] palr [0:255], palg [0:255], palb [0:255];
reg  [7:0] s_ctrl = 8'h01, s_back = 8'd0;
reg  [7:0] s_lctrl [0:2], s_lopt [0:2];
reg [17:0] s_lmap [0:2], s_ltiles [0:2], s_lls [0:2];
reg [11:0] s_lhs [0:2], s_lvs [0:2];

task reg_w(input [5:0] a, input [7:0] d);
	begin
		@(posedge clk);
		reg_addr <= a;
		reg_wdata <= d;
		reg_we <= 1'b1;
		@(posedge clk);
		reg_we <= 1'b0;
	end
endtask

task mem_w(input pal, input [17:0] a, input [7:0] d);
	begin
		@(posedge clk);
		mem_req <= 1'b1;
		mem_pal <= pal;
		mem_addr <= a;
		mem_we <= 1'b1;
		mem_wdata <= d;
		@(posedge clk);
		mem_req <= 1'b0;
		mem_we <= 1'b0;
	end
endtask

task set_ctrl(input [7:0] c, input [7:0] back);
	begin
		s_ctrl = c;
		s_back = back;
		reg_w(6'h00, c);
		reg_w(6'h01, back);
	end
endtask

task set_layer(input integer n, input [7:0] c, input [7:0] opt, input [17:0] map, input [17:0] tiles,
               input [11:0] hs, input [11:0] vs, input [17:0] ls);
	reg [5:0] b;
	begin
		s_lctrl[n] = c; s_lopt[n] = opt; s_lmap[n] = map; s_ltiles[n] = tiles;
		s_lhs[n] = hs; s_lvs[n] = vs; s_lls[n] = ls;
		b = 6'h10 + 6'h10 * n;
		reg_w(b + 0, c);
		reg_w(b + 1, opt);
		reg_w(b + 2, map[7:0]);
		reg_w(b + 3, map[15:8]);
		reg_w(b + 4, {6'd0, map[17:16]});
		reg_w(b + 5, tiles[7:0]);
		reg_w(b + 6, tiles[15:8]);
		reg_w(b + 7, {6'd0, tiles[17:16]});
		reg_w(b + 8, hs[7:0]);
		reg_w(b + 9, {4'd0, hs[11:8]});
		reg_w(b + 10, vs[7:0]);
		reg_w(b + 11, {4'd0, vs[11:8]});
		reg_w(b + 12, ls[7:0]);
		reg_w(b + 13, ls[15:8]);
		reg_w(b + 14, {6'd0, ls[17:16]});
	end
endtask

// One sprite: X, Y, graphics address / 32, size and flags (table byte 6),
// palette/priority/on (byte 7)
task set_sprite(input integer i, input [9:0] x, input [9:0] y, input [12:0] gfx, input [7:0] b6, input [7:0] b7);
	reg [7:0] e [0:7];
	integer j;
	begin
		e[0] = x[7:0]; e[1] = {6'd0, x[9:8]}; e[2] = y[7:0]; e[3] = {6'd0, y[9:8]};
		e[4] = gfx[7:0]; e[5] = {3'd0, gfx[12:8]}; e[6] = b6; e[7] = b7;
		for (j = 0; j < 8; j = j + 1) begin
			sat[i * 8 + j] = e[j];
			mem_w(1'b1, i * 8 + j, e[j]);
		end
	end
endtask

task clear_sprites;
	integer i;
	begin
		for (i = 0; i < 128; i = i + 1) begin
			sat[i * 8 + 7] = 8'd0;
			mem_w(1'b1, i * 8 + 7, 8'd0);
		end
	end
endtask

// Fill VRAM with random bytes, straight into the DUT's memories
task random_vram(input integer seed);
	integer a, s;
	reg [7:0] d;
	begin
		s = seed;
		for (a = 0; a < 262144; a = a + 1) begin
			d = $random(s);
			vram[a] = d;
			case (a % 4)
				0: dut.vram_lane[0].ram[a / 4] = d;
				1: dut.vram_lane[1].ram[a / 4] = d;
				2: dut.vram_lane[2].ram[a / 4] = d;
				3: dut.vram_lane[3].ram[a / 4] = d;
			endcase
		end
	end
endtask

task random_palette(input integer seed);
	integer i, s;
	begin
		s = seed;
		for (i = 0; i < 256; i = i + 1) begin
			palr[i] = $random(s); palg[i] = $random(s); palb[i] = $random(s);
			mem_w(1'b1, 18'h400 + i * 4, palr[i]);
			mem_w(1'b1, 18'h401 + i * 4, palg[i]);
			mem_w(1'b1, 18'h402 + i * 4, palb[i]);
		end
	end
endtask

// ---------------------------------------------------------------------------
// Reference model
// ---------------------------------------------------------------------------
function [7:0] vb(input integer a);
	vb = vram[a & 32'h3FFFF];
endfunction

// Pixel n of packed pixels starting at byte address a (leftmost pixel in the
// high bits of each byte)
function [7:0] packed_pix(input integer a, input integer n, input integer bpp);
	reg [7:0] byt;
	integer sh;
	begin
		byt = vb(a + (n * bpp) / 8);
		sh = 8 - bpp - ((n * bpp) % 8);
		packed_pix = (byt >> sh) & ((1 << bpp) - 1);
	end
endfunction

integer m_W;								// screen width for the frame being modelled

// Layer n at (x, y): returns {opaque, index}
function [8:0] layer_pix(input integer n, input integer x, input integer y);
	integer d, bpp, T, mw, mh, wpx, hpx, lsv, px, py, col, row, fx, fy, ea, ent, tile, rx, ry, rb, a, p;
	reg [7:0] c;
	reg [7:0] idx;
	begin
		c = s_lctrl[n];
		d = c[1:0];
		bpp = 1 << d;
		layer_pix = 9'd0;
		if (c[2]) begin
			// Bitmap
			a = (s_lmap[n] & 32'h3FFFC) + y * (m_W * bpp / 8);
			p = packed_pix(a, x, bpp);
			idx = (d == 3) ? p : {s_lopt[n][3:0], p[3:0]};
		end
		else begin
			T = c[3] ? 16 : 8;
			mw = (c[5:4] == 3) ? 2 : c[5:4];
			mh = (c[7:6] == 3) ? 2 : c[7:6];
			wpx = (32 << mw) * T;
			hpx = (32 << mh) * T;
			lsv = 0;
			if (s_lopt[n][4]) begin
				ea = (s_lls[n] & 32'h3FFFE) + 2 * y;
				lsv = vb(ea) | (vb(ea + 1) << 8);
			end
			py = ((s_lvs[n] + y) & 12'hFFF) & (hpx - 1);
			// (the hardware masks the scroll sum to the map size before adding x)
			px = ((((s_lhs[n] + lsv) & 12'hFFF) & (wpx - 1)) + x) & (wpx - 1);
			col = px / T; fx = px % T;
			row = py / T; fy = py % T;
			ea = (s_lmap[n] & 32'h3FFFE) + 2 * (row * (32 << mw) + col);
			ent = vb(ea) | (vb(ea + 1) << 8);
			tile = ent & 10'h3FF;
			rx = ent[10] ? T - 1 - fx : fx;
			ry = ent[11] ? T - 1 - fy : fy;
			rb = T * bpp / 8;
			a = (s_ltiles[n] & 32'h3FFFC) + tile * T * rb + ry * rb;
			p = packed_pix(a, rx, bpp);
			idx = (d == 3) ? p : {ent[15:12], p[3:0]};
		end
		if (p != 0) layer_pix = {1'b1, idx};
	end
endfunction

// The sprites listed on line y (first 64 visible, in number order)
integer m_list [0:63];
integer m_nlist;
reg     m_ovf, m_col;

task list_sprites(input integer y);
	integer i, dy, hh;
	begin
		m_nlist = 0;
		for (i = 0; i < 128; i = i + 1) begin
			hh = 8 << sat[i * 8 + 6][3:2];
			dy = (y - {sat[i * 8 + 3][1:0], sat[i * 8 + 2]}) & 1023;
			if (sat[i * 8 + 7][7] && dy < hh) begin
				if (m_nlist < 64) begin
					m_list[m_nlist] = i;
					m_nlist = m_nlist + 1;
				end
				else m_ovf = 1'b1;
			end
		end
	end
endtask

// Sprite pixel at (x, y) from the listed sprites: {found, priority, index}
function [10:0] sprite_pix(input integer x, input integer y);
	integer j, i, sx, sy, w, hh, k, dy, ry, src, bpp, rb, a, p, found;
	reg [7:0] b6, b7;
	reg [7:0] idx;
	begin
		sprite_pix = 11'd0;
		found = 0;
		for (j = 0; j < m_nlist; j = j + 1) begin
			i = m_list[j];
			b6 = sat[i * 8 + 6];
			b7 = sat[i * 8 + 7];
			sx = {sat[i * 8 + 1][1:0], sat[i * 8]};
			sy = {sat[i * 8 + 3][1:0], sat[i * 8 + 2]};
			w = 8 << b6[1:0];
			hh = 8 << b6[3:2];
			k = (x - sx) & 1023;
			if (k < w) begin
				dy = (y - sy) & 1023;
				ry = b6[6] ? hh - 1 - dy : dy;
				src = b6[5] ? w - 1 - k : k;
				bpp = b6[4] ? 8 : 4;
				rb = w * bpp / 8;
				a = {sat[i * 8 + 5][4:0], sat[i * 8 + 4]} * 32 + ry * rb;
				p = packed_pix(a, src, bpp);
				if (p != 0) begin
					if (found) m_col = 1'b1;
					else begin
						idx = b6[4] ? p : {b7[3:0], p[3:0]};
						sprite_pix = {1'b1, b7[5:4], idx};
						found = 1;
					end
				end
			end
		end
	end
endfunction

function [23:0] model_rgb(input integer x, input integer y);
	integer n, lvl;
	reg [8:0] lp;
	reg [10:0] sp;
	reg [7:0] idx;
	begin
		lvl = 0;
		idx = s_back;
		for (n = 0; n < 3; n = n + 1)
			if (s_ctrl[n]) begin
				lp = layer_pix(n, x, y);
				if (lp[8]) begin
					lvl = n + 1;
					idx = lp[7:0];
				end
			end
		if (s_ctrl[3]) begin
			sp = sprite_pix(x, y);
			if (sp[10] && sp[9:8] >= lvl) idx = sp[7:0];
		end
		model_rgb = {palr[idx], palg[idx], palb[idx]};
	end
endfunction

// ---------------------------------------------------------------------------
// Frame capture
// ---------------------------------------------------------------------------
reg  [23:0] pic [0:640*480-1];
integer     cx = 0, cy = 0, frames = 0, fw = 0, fh = 0, lw = 0;
reg         ce_d = 1'b0, old_vb = 1'b1, old_hb = 1'b1;

always @(posedge clk) begin
	ce_d <= ce_pix;
	if (ce_d) begin
		old_hb <= HBlank;
		old_vb <= VBlank;
		if (!HBlank && !VBlank) begin
			if (cx < 640 && cy < 480) pic[cy * 640 + cx] = {R, G, B};
			cx = cx + 1;
		end
		if (!old_hb && HBlank && !VBlank) begin
			lw = cx;
			cx = 0;
			cy = cy + 1;
		end
		if (!old_vb && VBlank) begin
			fw = lw;
			fh = cy;
			cy = 0;
			cx = 0;
			frames = frames + 1;
		end
	end
end

task wait_frames(input integer n);
	integer t;
	begin
		t = frames + n;
		while (frames < t) @(posedge clk);
	end
endtask

// Capture a frame and compare it with the model
task check_frame(input [8*40-1:0] name);
	integer x, y, bad, W, H;
	reg [23:0] want;
	begin
		wait_frames(2);			// registers and mode settled
		wait_frames(1);			// this frame is checked
		W = s_ctrl[7] ? 640 : 320;
		H = s_ctrl[7] ? 480 : 240;
		m_W = W;
		check("frame width", fw, W);
		check("frame height", fh, H);
		bad = 0;
		m_ovf = 1'b0;
		m_col = 1'b0;
		for (y = 0; y < H; y = y + 1) begin
			if (s_ctrl[3]) list_sprites(y);
			for (x = 0; x < W; x = x + 1) begin
				want = model_rgb(x, y);
				if (pic[y * 640 + x] !== want) begin
					if (bad < 8) $display("FAIL %0s pixel (%0d,%0d): got %h, expected %h", name, x, y, pic[y * 640 + x], want);
					bad = bad + 1;
				end
			end
		end
		$display("%0s: %0d of %0d pixels differ", name, bad, W * H);
		check("mismatched pixels", bad, 0);
		// The flags describe the frame before the one being read
		check("sprite overflow flag", dut.st_ovf, m_ovf);
		check("sprite collision flag", dut.st_col, m_col);
	end
endtask

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------
integer i, s;

initial begin
	for (i = 0; i < 3; i = i + 1) begin
		s_lctrl[i] = (i == 0) ? 8'h07 : 8'h00;
		s_lopt[i] = 0; s_lmap[i] = 0; s_ltiles[i] = 0; s_lhs[i] = 0; s_lvs[i] = 0; s_lls[i] = 0;
	end
	for (i = 0; i < 1024; i = i + 1) sat[i] = 8'd0;

	repeat (10) @(posedge clk);
	init <= 1'b1;
	@(posedge clk) init <= 1'b0;
	@(posedge clk);
	wait (!init_busy);

	random_vram(1);
	random_palette(2);

	$display("--- 1: low-res, three tile/bitmap layers and 40 sprites");
	set_layer(0, 8'b01_01_0_0_10, 8'h00, 18'h00100, 18'h04000, 12'd37, 12'd21, 18'd0);	// 8x8 4bpp, 64x32
	set_layer(1, 8'b00_00_1_0_11, 8'h10, 18'h10002, 18'h08000, 12'd5, 12'd300, 18'h1F000);	// 16x16 8bpp, 32x32, line scroll
	set_layer(2, 8'b00_00_0_1_01, 8'h05, 18'h18000, 18'd0, 12'd0, 12'd0, 18'd0);		// bitmap 2bpp, palette 5
	s = 100;
	for (i = 0; i < 40; i = i + 1)
		set_sprite(i, $random(s), $random(s) % 280, $random(s), $random(s) & 8'h7F, $random(s) | 8'h80);
	set_ctrl(8'h0F, 8'h42);
	check_frame("test 1");

	$display("--- 2: high-res, 1bpp bitmap, 2bpp and 8bpp tiles, 30 sprites");
	clear_sprites;
	set_layer(0, 8'b00_00_0_1_00, 8'h03, 18'h00004, 18'd0, 12'd0, 12'd0, 18'd0);		// bitmap 1bpp, palette 3
	set_layer(1, 8'b01_10_1_0_01, 8'h10, 18'h02000, 18'h0C000, 12'd1500, 12'd77, 18'h1E002);	// 16x16 2bpp, 128x64, line scroll
	set_layer(2, 8'b00_00_0_0_11, 8'h00, 18'h14000, 18'h06000, 12'd3, 12'd250, 18'd0);	// 8x8 8bpp, 32x32
	s = 200;
	for (i = 0; i < 30; i = i + 1)
		set_sprite(i * 4, $random(s) % 700, $random(s) % 520, $random(s), $random(s) & 8'h7F, $random(s) | 8'h80);
	set_ctrl(8'h8F, 8'h99);
	check_frame("test 2");

	$display("--- 3: low-res, 4bpp bitmap, 2bpp and 1bpp tiles, map sizes 128x128 and 32x128");
	clear_sprites;
	set_layer(0, 8'b00_00_0_1_10, 8'h0C, 18'h00008, 18'd0, 12'd0, 12'd0, 18'd0);		// bitmap 4bpp
	set_layer(1, 8'b10_10_0_0_01, 8'h00, 18'h04000, 18'h12000, 12'd999, 12'd1023, 18'd0);	// 8x8 2bpp, 128x128
	set_layer(2, 8'b10_00_1_0_00, 8'h00, 18'h1C000, 18'h1A000, 12'd4000, 12'd17, 18'd0);	// 16x16 1bpp, 32x128
	set_ctrl(8'h07, 8'h00);
	check_frame("test 3");

	$display("--- 4: 70 sprites on one line: the first 64 are drawn");
	s = 300;
	for (i = 0; i < 70; i = i + 1)
		set_sprite(i, $random(s) % 330, 10'd100, $random(s), $random(s) & 8'h70, ($random(s) & 8'h0F) | 8'hB0);
	set_ctrl(8'h09, 8'h11);
	check_frame("test 4");

	$display("--- 5: the default: an 8bpp bitmap, layer 0 only");
	clear_sprites;
	set_layer(0, 8'h07, 8'h00, 18'h00000, 18'd0, 12'd0, 12'd0, 18'd0);
	set_ctrl(8'h01, 8'h00);
	check_frame("test 5");

	$display("--- 6: VRAM above 128 KB: a bitmap across $20000, tiles, line scroll, sprites, wrapping at 256 KB");
	set_layer(0, 8'h07, 8'h00, 18'h18000, 18'd0, 12'd0, 12'd0, 18'd0);						// bitmap 8bpp
	set_layer(1, 8'b01_01_0_0_10, 8'h10, 18'h3F000, 18'h3C000, 12'd37, 12'd21, 18'h2E002);	// 8x8 4bpp, 64x64, both wrap
	set_layer(2, 8'b00_00_1_0_01, 8'h00, 18'h2A000, 18'h31000, 12'd5, 12'd300, 18'd0);		// 16x16 2bpp
	s = 400;
	for (i = 0; i < 40; i = i + 1)
		set_sprite(i, $random(s), $random(s) % 280, $random(s) | 13'h1000, $random(s) & 8'h7F, $random(s) | 8'h80);
	set_ctrl(8'h0F, 8'h42);
	check_frame("test 6");

	if (errors == 0) $display("PASS: all %0d checks passed", checks);
	else $display("FAIL: %0d of %0d checks failed", errors, checks);
	$finish;
end

initial begin
	#2_000_000_000;
	$display("FAIL: timeout");
	$finish;
end

endmodule
