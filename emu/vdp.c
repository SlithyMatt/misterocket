/* MiSTeRocket emulator - video display processor (rtl/mr_vdp.sv)
 *
 * Like the hardware, each visible line is drawn at the start of the line
 * before it (line 0 at the start of the frame's last line), with the
 * registers as they are then, and its palette indices become colors at the
 * start of the line itself, with the palette as it is then.
 */
#include <string.h>
#include "machine.h"

#define VA(v) ((v)->hires ? 480 : 240)
#define VT(v) ((v)->hires ? 525 : 262)

int mr_vdp_line_clocks(const mr_machine *m) { return m->vdp.hires ? 800 * 4 : 400 * 16; }
int mr_vdp_lines(const mr_machine *m) { return m->vdp.hires ? 525 : 262; }

/* ------------------------------------------------------------------------
 * Registers ($FE40-$FE7F)
 * ---------------------------------------------------------------------- */
void mr_vdp_reset(mr_machine *m)
{
	mr_vdp *v = &m->vdp;
	int k;
	v->ctrl = 0x01;
	v->backdrop = 0;
	v->irq_line = 0;
	v->spr_base = 0;
	v->spr_count = 128;
	for (k = 0; k < 3; k++) {
		v->l_ctrl[k] = (k == 0) ? 0x07 : 0x00;
		v->l_opt[k] = 0;
		v->l_map[k] = v->l_tiles[k] = v->l_ls[k] = 0;
		v->l_hs[k] = v->l_vs[k] = 0;
	}
}

/* Clear VRAM and the sprite table, and load the default palette (RGB 3-3-2) */
void mr_vdp_init_mem(mr_machine *m)
{
	mr_vdp *v = &m->vdp;
	int i;
	memset(v->vram, 0, sizeof(v->vram));
	memset(v->sat, 0, sizeof(v->sat));
	for (i = 0; i < 256; i++) {
		int r = (i >> 5) & 7, g = (i >> 2) & 7, b = i & 3;
		v->pal[i][0] = (uint8_t)((r << 5) | (r << 2) | (r >> 1));
		v->pal[i][1] = (uint8_t)((g << 5) | (g << 2) | (g >> 1));
		v->pal[i][2] = (uint8_t)(b * 0x55);
	}
}

uint8_t mr_vdp_reg_read(mr_machine *m, int r)
{
	mr_vdp *v = &m->vdp;
	if (r < 0x10) {
		switch (r) {
		case 0x0: return v->ctrl;
		case 0x1: return v->backdrop;
		case 0x5: return (uint8_t)v->v;
		case 0x6: return (uint8_t)((v->v >> 8) & 3);
		case 0x7: return (uint8_t)((v->hires << 3) | (v->st_col << 2) | (v->st_ovf << 1) |
		                           (v->v >= VA(v)));
		case 0x8: return (uint8_t)v->irq_line;
		case 0x9: return (uint8_t)((v->irq_line >> 8) & 3);
		case 0xA: return (uint8_t)v->spr_base;
		case 0xB: return (uint8_t)((v->spr_base >> 8) & 1);
		case 0xC: return (uint8_t)v->spr_count;
		case 0xD: return (uint8_t)((v->spr_count >> 8) & 3);
		default: return 0;
		}
	}
	else {
		int l = (r >> 4) - 1;
		switch (r & 15) {
		case 0x0: return v->l_ctrl[l];
		case 0x1: return v->l_opt[l];
		case 0x2: return (uint8_t)v->l_map[l];
		case 0x3: return (uint8_t)(v->l_map[l] >> 8);
		case 0x4: return (uint8_t)((v->l_map[l] >> 16) & 1);
		case 0x5: return (uint8_t)v->l_tiles[l];
		case 0x6: return (uint8_t)(v->l_tiles[l] >> 8);
		case 0x7: return (uint8_t)((v->l_tiles[l] >> 16) & 1);
		case 0x8: return (uint8_t)v->l_hs[l];
		case 0x9: return (uint8_t)((v->l_hs[l] >> 8) & 15);
		case 0xA: return (uint8_t)v->l_vs[l];
		case 0xB: return (uint8_t)((v->l_vs[l] >> 8) & 15);
		case 0xC: return (uint8_t)v->l_ls[l];
		case 0xD: return (uint8_t)(v->l_ls[l] >> 8);
		case 0xE: return (uint8_t)((v->l_ls[l] >> 16) & 1);
		default: return 0;
		}
	}
}

static void set17(uint32_t *r, int byte, uint8_t d)
{
	if (byte == 0) *r = (*r & 0x1FF00) | d;
	else if (byte == 1) *r = (*r & 0x100FF) | ((uint32_t)d << 8);
	else *r = (*r & 0x0FFFF) | ((uint32_t)(d & 1) << 16);
}

void mr_vdp_reg_write(mr_machine *m, int r, uint8_t d)
{
	mr_vdp *v = &m->vdp;
	if (r < 0x10) {
		switch (r) {
		case 0x0: v->ctrl = d; break;
		case 0x1: v->backdrop = d; break;
		case 0x8: v->irq_line = (uint16_t)((v->irq_line & 0x300) | d); break;
		case 0x9: v->irq_line = (uint16_t)((v->irq_line & 0xFF) | ((d & 3) << 8)); break;
		case 0xA: v->spr_base = (uint16_t)((v->spr_base & 0x100) | d); break;
		case 0xB: v->spr_base = (uint16_t)((v->spr_base & 0xFF) | ((d & 1) << 8)); break;
		case 0xC: v->spr_count = (uint16_t)((v->spr_count & 0x300) | d); break;
		case 0xD: v->spr_count = (uint16_t)((v->spr_count & 0xFF) | ((d & 3) << 8)); break;
		default: break;
		}
	}
	else {
		int l = (r >> 4) - 1;
		switch (r & 15) {
		case 0x0: v->l_ctrl[l] = d; break;
		case 0x1: v->l_opt[l] = d; break;
		case 0x2: case 0x3: case 0x4: set17(&v->l_map[l], (r & 15) - 2, d); break;
		case 0x5: case 0x6: case 0x7: set17(&v->l_tiles[l], (r & 15) - 5, d); break;
		case 0x8: v->l_hs[l] = (uint16_t)((v->l_hs[l] & 0xF00) | d); break;
		case 0x9: v->l_hs[l] = (uint16_t)((v->l_hs[l] & 0xFF) | ((d & 15) << 8)); break;
		case 0xA: v->l_vs[l] = (uint16_t)((v->l_vs[l] & 0xF00) | d); break;
		case 0xB: v->l_vs[l] = (uint16_t)((v->l_vs[l] & 0xFF) | ((d & 15) << 8)); break;
		case 0xC: case 0xD: case 0xE: set17(&v->l_ls[l], (r & 15) - 0xC, d); break;
		default: break;
		}
	}
}

/* ------------------------------------------------------------------------
 * Memory: VRAM (tables = 0), or pages $8200-$8201 (tables = 1, addr bit 13
 * selecting $8201)
 * ---------------------------------------------------------------------- */
uint8_t mr_vdp_read_mem(mr_machine *m, int tables, uint32_t a)
{
	mr_vdp *v = &m->vdp;
	if (!tables) return v->vram[a & (VRAM_SIZE - 1)];
	if (a & 0x2000) return v->sat[a & 0xFFF];					/* all 512, mirrored */
	if (a & 0x400) {
		int c = a & 3;
		return (c == 3) ? 0 : v->pal[(a >> 2) & 255][c];		/* mirrored every 2 KB */
	}
	return v->sat[a & 0x3FF];									/* sprites 0-127 */
}

void mr_vdp_write_mem(mr_machine *m, int tables, uint32_t a, uint8_t d)
{
	mr_vdp *v = &m->vdp;
	if (!tables) v->vram[a & (VRAM_SIZE - 1)] = d;
	else if (a & 0x2000) v->sat[a & 0xFFF] = d;
	else if (a & 0x400) {
		int c = a & 3;
		if (c != 3) v->pal[(a >> 2) & 255][c] = d;
	}
	else v->sat[a & 0x3FF] = d;
}

/* ------------------------------------------------------------------------
 * Line rendering
 * ---------------------------------------------------------------------- */
#define VB(a) (v->vram[(a) & (VRAM_SIZE - 1)])

/* Pixel i of packed pixels at a, depth d (1 << d bits) */
static uint8_t pix(const mr_vdp *v, uint32_t a, int d, int i)
{
	switch (d) {
	case 3: return VB(a + i);
	case 2: return (uint8_t)((i & 1) ? VB(a + (i >> 1)) & 15 : VB(a + (i >> 1)) >> 4);
	case 1: return (uint8_t)((VB(a + (i >> 2)) >> (6 - 2 * (i & 3))) & 3);
	default: return (uint8_t)((VB(a + (i >> 3)) >> (7 - (i & 7))) & 1);
	}
}

/* Line buffers: layer level (0 = nothing) and index, and sprite pixels */
static uint8_t lb_lvl[FB_W], lb_idx[FB_W];
static uint8_t sb_v[FB_W], sb_pri[FB_W], sb_idx[FB_W];

/* Draw one layer; returns the clocks the hardware takes */
static int draw_layer(mr_vdp *v, int n, int line, int W, int hi)
{
	uint8_t c = v->l_ctrl[n], o = v->l_opt[n];
	int d = c & 3, bm = (c >> 2) & 1, t16 = (c >> 3) & 1;
	int mw = (c >> 4) & 3, mh = (c >> 6) & 3;
	int lvl = n + 1, pal = o & 15, x;
	int clocks = 6;
	if (mw == 3) mw = 2;
	if (mh == 3) mh = 2;

	if (bm) {
		/* Bitmap: as wide as the screen; ignores the scroll registers */
		uint32_t a = (v->fbase[n] & ~3u) + ((uint32_t)(line * 5) << (d + 3 + hi));
		int per = (d == 3) ? 4 : (d == 2) ? 8 : 16;		/* pixels per chunk */
		for (x = 0; x < W; x++) {
			uint8_t p = pix(v, a, d, x);
			if (p) {
				lb_lvl[x] = (uint8_t)lvl;
				lb_idx[x] = (d == 3) ? p : (uint8_t)((pal << 4) | p);
			}
		}
		/* Each chunk: an address, a read and its wait, then emitted */
		clocks += (W / per) * ((per + 1 > 5) ? per + 1 : 5);
		return clocks;
	}
	else {
		int tsh = t16 ? 4 : 3, tmask = t16 ? 15 : 7, tn = 1 << tsh;
		int ybits = 5 + mh + tsh, xbits = 5 + mw + tsh;
		int cmask = (32 << mw) - 1;
		int rbl = tsh + d - 3, tbl = tsh + rbl;
		int nw = (rbl <= 2) ? 1 : (rbl == 3) ? 2 : 4;
		uint32_t lsv = 0, rowbase;
		int ys, xs, fy, col, ex;
		if ((o & 0x10)) {
			uint32_t la = (v->l_ls[n] & ~1u) + (uint32_t)line * 2;
			lsv = (uint32_t)(VB(la) | (VB(la + 1) << 8));
		}
		ys = (line + v->l_vs[n]) & ((1 << ybits) - 1);
		xs = (int)((v->l_hs[n] + (lsv & 0xFFF)) & ((1u << xbits) - 1));
		fy = ys & tmask;
		col = (xs >> tsh) & cmask;
		ex = -(xs & tmask);
		rowbase = (v->l_map[n] & ~1u) + ((uint32_t)(ys >> tsh) << (6 + mw));
		while (ex < W) {
			uint32_t ea = rowbase + (uint32_t)col * 2;
			uint16_t e = (uint16_t)(VB(ea) | (VB(ea + 1) << 8));
			int hf = (e >> 10) & 1, vf = (e >> 11) & 1, tp = e >> 12;
			int row = vf ? tmask - fy : fy, k;
			uint32_t ta = (v->l_tiles[n] & ~3u) + ((uint32_t)(e & 0x3FF) << tbl) +
			              ((uint32_t)row << rbl);
			for (k = 0; k < tn; k++) {
				int xx = ex + k;
				uint8_t p;
				if (xx < 0 || xx >= W) continue;
				p = pix(v, ta, d, hf ? tn - 1 - k : k);
				if (p) {
					lb_lvl[xx] = (uint8_t)lvl;
					lb_idx[xx] = (d == 3) ? p : (uint8_t)((tp << 4) | p);
				}
			}
			ex += tn;
			col = (col + 1) & cmask;
			/* Fetch (map entry, address, reads, wait) overlaps the emitter */
			clocks += (tn + 1 > 7 + nw) ? tn + 1 : 7 + nw;
		}
		return clocks;
	}
}

static void render_line(mr_machine *m, int line)
{
	mr_vdp *v = &m->vdp;
	int hi = v->line_hi[line] = (line == 0) ? (v->ctrl >> 7) & 1 : v->hires;
	int W = hi ? 640 : 320;
	int budget = (hi ? 800 * 4 : 400 * 16) - 4;
	int clocks = 0, n, x;
	uint8_t bd = v->backdrop;
	uint8_t *out = v->line_idx[line];

	if (line == 0)
		for (n = 0; n < 3; n++) v->fbase[n] = v->l_map[n];

	memset(lb_lvl, 0, (size_t)W);
	memset(sb_v, 0, (size_t)W);

	for (n = 0; n < 3; n++)
		if (v->ctrl & (1 << n)) clocks += draw_layer(v, n, line, W, hi);

	if (v->ctrl & 8) {
		/* Evaluation: scan SPR_COUNT entries from SPR_BASE, one per clock
		 * alongside the layers, listing the first 64 on the line */
		int count = v->spr_count > 512 ? 512 : v->spr_count;
		int list[64], dys[64], nl = 0, i, j;
		for (i = 0; i < count; i++) {
			int num = (v->spr_base + i) & 511;
			const uint8_t *s = &v->sat[num * 8];
			int y = s[2] | ((s[3] & 3) << 8);
			int dy = (line - y) & 1023;
			int h = 8 << ((s[6] >> 2) & 3);
			if ((s[7] & 0x80) && dy < h && !(num >= v->hide_lo && num <= v->hide_hi)) {
				if (nl < 64) {
					dys[nl] = dy;
					list[nl++] = num;
				}
				else v->ovf_acc = 1;
			}
		}
		if (clocks < count + 3) clocks = count + 3;

		/* Drawing: the first sprite to cover a pixel keeps it */
		for (j = 0; j < nl; j++) {
			const uint8_t *s = &v->sat[list[j] * 8];
			int sx = s[0] | ((s[1] & 3) << 8);
			uint32_t gfx = (uint32_t)(s[4] | ((s[5] & 15) << 8)) << 5;
			int ws = s[6] & 3, hs = (s[6] >> 2) & 3;
			int b8 = (s[6] >> 4) & 1, hf = (s[6] >> 5) & 1, vf = (s[6] >> 6) & 1;
			int spal = s[7] & 15, pri = (s[7] >> 4) & 3;
			int w = 8 << ws, h = 8 << hs;
			int rbl = b8 ? 3 + ws : 2 + ws;
			int row = vf ? h - 1 - dys[j] : dys[j];
			uint32_t a = gfx + ((uint32_t)row << rbl);
			int k;
			clocks += 7 + (1 << (rbl - 2)) - 1;		/* entry, address, reads */
			for (k = 0; k < w; k++) {
				int src = hf ? w - 1 - k : k;
				uint8_t p = b8 ? VB(a + src) : (uint8_t)((src & 1) ? VB(a + (src >> 1)) & 15
				                                                  : VB(a + (src >> 1)) >> 4);
				int ex = (sx + k) & 1023;
				if (++clocks > budget) break;
				if (!p || ex >= W) continue;
				if (sb_v[ex]) v->col_acc = 1;
				else {
					sb_v[ex] = 1;
					sb_pri[ex] = (uint8_t)pri;
					sb_idx[ex] = b8 ? p : (uint8_t)((spal << 4) | p);
				}
			}
			if (clocks > budget) {
				/* Out of time: the rest of the line's sprites are lost */
				v->ovf_acc = 1;
				break;
			}
		}
	}

	for (x = 0; x < W; x++) {
		if (sb_v[x] && sb_pri[x] >= lb_lvl[x]) out[x] = sb_idx[x];
		else if (lb_lvl[x]) out[x] = lb_idx[x];
		else out[x] = bd;
	}
}

/* Turn a drawn line into colors, with the palette as it is now */
static void display_line(mr_vdp *v, int line)
{
	uint32_t *dst = v->fb[line];
	const uint8_t *src = v->line_idx[line];
	int x;
	if (v->line_hi[line]) {
		for (x = 0; x < 640; x++) {
			const uint8_t *c = v->pal[src[x]];
			dst[x] = ((uint32_t)c[0] << 16) | ((uint32_t)c[1] << 8) | c[2];
		}
	}
	else {
		for (x = 0; x < 320; x++) {
			const uint8_t *c = v->pal[src[x]];
			dst[x] = ((uint32_t)c[0] << 16) | ((uint32_t)c[1] << 8) | c[2];
		}
	}
}

/* A line has ended: start the next one */
void mr_vdp_line_start(mr_machine *m)
{
	mr_vdp *v = &m->vdp;
	int va = VA(v), vt = VT(v);
	int last = (v->v == vt - 1);
	int nv = last ? 0 : v->v + 1;

	/* Draw the line after this one (line 0 during the frame's last line) */
	if (nv < va - 1) render_line(m, nv + 1);
	else if (nv == vt - 1) render_line(m, 0);

	if (nv == va) {
		/* Vertical blank: the frame's sprite flags, and the picture is done */
		v->st_ovf = v->ovf_acc;
		v->st_col = v->col_acc;
		v->ovf_acc = v->col_acc = 0;
		v->frame_ready = 1;
	}
	if (nv == vt - 1) v->next_hires = (v->ctrl >> 7) & 1;
	if (last) v->hires = v->next_hires;
	v->v = nv;
	if (nv == 0) v->frame_hires = v->hires;
	if (nv < VA(v)) display_line(v, nv);
}
