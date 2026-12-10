/* MiSTeRocket emulator - bus, MMU, system registers, DMA, Save RAM, data
 * disk, NMI timer, input and scheduling (see machine.h) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include "machine.h"
#include "gdbstub.h"

#define SYS_ID  0x52
#define SYS_VER 0x02

/* Save RAM is written back after half a second with no writes */
#define SAVE_QUIET ((uint64_t)MR_CLOCK / 2)

/* Time for one data disk block: 220 us. On a MiSTer the streaming demo reads
 * a little over 2 MB/s at full speed (it varies with the SD card and MiSTer's
 * ARM side); with this, it reads about 2.1 MB/s here too. */
#define DISK_BLOCK_CLOCKS 22000

/* The CPU runs in slices of at most this many clocks between device updates */
#define SLICE 256

/* Regions of the page space */
enum { R_SDRAM, R_VRAM, R_TABLES, R_SAVE, R_DISK, R_OPEN };

static int region(uint16_t page)
{
	if ((page >> 12) == 0) return R_SDRAM;
	if ((page >> 4) == 0x800) return R_VRAM;
	if ((page >> 1) == 0x4100) return R_TABLES;
	if ((page >> 2) == 0x2040) return R_SAVE;
	if ((page >> 1) == 0x4180) return R_DISK;
	return R_OPEN;
}

static void update_irq(mr_machine *m);
static void dma_sync(mr_machine *m);
static void disk_sync(mr_machine *m);

/* ------------------------------------------------------------------------
 * Physical memory, by page and offset (offset 13 bits)
 * ---------------------------------------------------------------------- */
static uint8_t phys_read(mr_machine *m, uint16_t page, uint16_t off)
{
	switch (region(page)) {
	case R_SDRAM:  return m->sdram[((uint32_t)(page & 0xFFF) << 13) | off];
	case R_VRAM:   return mr_vdp_read_mem(m, 0, ((uint32_t)(page & 15) << 13) | off);
	case R_TABLES: return mr_vdp_read_mem(m, 1, ((uint32_t)(page & 1) << 13) | off);
	case R_SAVE:   return m->save[((page & 3) << 13) | off];
	case R_DISK:   return m->disk.buf[((page & 1) << 13) | off];
	default:       return 0xFF;
	}
}

static void phys_write(mr_machine *m, uint16_t page, uint16_t off, uint8_t v)
{
	switch (region(page)) {
	case R_SDRAM:  m->sdram[((uint32_t)(page & 0xFFF) << 13) | off] = v; break;
	case R_VRAM:   mr_vdp_write_mem(m, 0, ((uint32_t)(page & 15) << 13) | off, v); break;
	case R_TABLES: mr_vdp_write_mem(m, 1, ((uint32_t)(page & 1) << 13) | off, v); break;
	case R_SAVE:
		m->save[((page & 3) << 13) | off] = v;
		m->save_dirty = 1;
		m->save_quiet = m->t + SAVE_QUIET;
		break;
	case R_DISK:   m->disk.buf[((page & 1) << 13) | off] = v; break;
	default: break;
	}
}

/* ------------------------------------------------------------------------
 * System registers
 * ---------------------------------------------------------------------- */
static uint8_t irq_status(mr_machine *m)
{
	return (uint8_t)(m->irq_frame | ((m->kbd_count != 0) << 1) | (m->irq_raster << 2) |
	                 (mr_apu_pcm_irq(m) << 3) | (mr_apu_fm_irq(m) << 4) |
	                 (m->irq_dma[0] << 5) | (m->irq_dma[1] << 6) | (m->irq_disk << 7));
}

static void update_irq(mr_machine *m)
{
	m->cpu.irq = (irq_status(m) & m->irq_enable) != 0;
}

static uint8_t lfsr_read(mr_machine *m)
{
	/* The LFSR steps every clock; catch it up (its period is 65535) */
	uint64_t n = (m->t - m->lfsr_t) % 65535;
	uint16_t l = m->lfsr;
	m->lfsr_t = m->t;
	while (n--) {
		int bit = ((l >> 15) ^ (l >> 13) ^ (l >> 12) ^ (l >> 10)) & 1;
		l = (uint16_t)((l << 1) | bit);
	}
	m->lfsr = l;
	return (uint8_t)l;
}

/* ------------------------------------------------------------------------
 * DMA ($FE20-$FE31, $FEA0-$FEB1)
 * ---------------------------------------------------------------------- */
static int dma_region(uint32_t a) { return region((uint16_t)(a >> 13)); }

/* Clocks x 10 per byte, as measured in simulation (docs/IO.md) */
static uint64_t dma_cost(mr_dma *d)
{
	int s = (d->fill_mode) ? R_OPEN : dma_region(d->src);
	int t = dma_region(d->dst);
	if (t == R_SDRAM) return (s == R_SDRAM) ? 326 : 226;
	if (s == R_SDRAM) return 126;
	if (s == R_OPEN) return 30;
	return 60;
}

static void dma_start(mr_machine *m, mr_dma *d)
{
	(void)m;
	d->busy = 1;
	d->stop = 0;
	d->vb_wait = d->vb_mode;
	d->next = m->t * 10 + dma_cost(d);
}

/* One byte of a transfer; ends the transfer when it is the last */
static void dma_byte(mr_machine *m, int ch)
{
	mr_dma *d = &m->dma[ch];
	uint8_t v;
	if (d->len == 0 || d->stop) {
		if (!d->stop) m->irq_dma[ch] = 1;
		d->busy = 0;
		return;
	}
	if (d->fill_mode) v = d->fill;
	else v = phys_read(m, (uint16_t)(d->src >> 13), d->src & 0x1FFF);
	phys_write(m, (uint16_t)(d->dst >> 13), d->dst & 0x1FFF, v);
	if (!d->fill_mode) d->src = (d->src + (uint32_t)(int32_t)(int16_t)d->src_step) & 0x1FFFFFFF;
	d->dst = (d->dst + (uint32_t)(int32_t)(int16_t)d->dst_step) & 0x1FFFFFFF;
	d->len = (d->len - 1) & 0xFFFFFF;
	if (d->len == 0) {
		m->irq_dma[ch] = 1;
		d->busy = 0;
	}
}

static void dma_sync(mr_machine *m)
{
	uint64_t now = m->t * 10;
	for (;;) {
		int ch = -1, both = m->dma[0].busy && !m->dma[0].vb_wait &&
		                    m->dma[1].busy && !m->dma[1].vb_wait;
		int i;
		for (i = 0; i < 2; i++) {
			mr_dma *d = &m->dma[i];
			if (d->busy && !d->vb_wait && d->next <= now &&
			    (ch < 0 || d->next < m->dma[ch].next)) ch = i;
		}
		if (ch < 0) break;
		dma_byte(m, ch);
		/* The channels take turns at each memory: about half speed each */
		m->dma[ch].next += dma_cost(&m->dma[ch]) * (both ? 2 : 1);
	}
	update_irq(m);
}

static uint8_t dma_reg_read(mr_machine *m, int ch, int r)
{
	mr_dma *d = &m->dma[ch];
	dma_sync(m);
	switch (r) {
	case 0x00: return (uint8_t)d->src;
	case 0x01: return (d->src >> 8) & 0x1F;
	case 0x02: return (uint8_t)(d->src >> 13);
	case 0x03: return (uint8_t)(d->src >> 21);
	case 0x04: return (uint8_t)d->dst;
	case 0x05: return (d->dst >> 8) & 0x1F;
	case 0x06: return (uint8_t)(d->dst >> 13);
	case 0x07: return (uint8_t)(d->dst >> 21);
	case 0x08: return (uint8_t)d->src_step;
	case 0x09: return (uint8_t)(d->src_step >> 8);
	case 0x0A: return (uint8_t)d->dst_step;
	case 0x0B: return (uint8_t)(d->dst_step >> 8);
	case 0x0C: return (uint8_t)d->len;
	case 0x0D: return (uint8_t)(d->len >> 8);
	case 0x0E: return (uint8_t)(d->len >> 16);
	case 0x0F: return d->fill;
	case 0x10: return (uint8_t)((d->vb_mode << 1) | d->fill_mode);
	case 0x11: return (uint8_t)((d->busy << 7) | ((d->busy && d->vb_wait) << 6));
	default: return 0;
	}
}

static void set_bits(uint32_t *r, int shift, uint32_t mask, uint8_t v)
{
	*r = (*r & ~(mask << shift)) | (((uint32_t)v & mask) << shift);
}

static void dma_reg_write(mr_machine *m, int ch, int r, uint8_t v)
{
	mr_dma *d = &m->dma[ch];
	dma_sync(m);
	switch (r) {
	case 0x00: set_bits(&d->src, 0, 0xFF, v); break;
	case 0x01: set_bits(&d->src, 8, 0x1F, v); break;
	case 0x02: set_bits(&d->src, 13, 0xFF, v); break;
	case 0x03: set_bits(&d->src, 21, 0xFF, v); break;
	case 0x04: set_bits(&d->dst, 0, 0xFF, v); break;
	case 0x05: set_bits(&d->dst, 8, 0x1F, v); break;
	case 0x06: set_bits(&d->dst, 13, 0xFF, v); break;
	case 0x07: set_bits(&d->dst, 21, 0xFF, v); break;
	case 0x08: d->src_step = (uint16_t)((d->src_step & 0xFF00) | v); break;
	case 0x09: d->src_step = (uint16_t)((d->src_step & 0x00FF) | (v << 8)); break;
	case 0x0A: d->dst_step = (uint16_t)((d->dst_step & 0xFF00) | v); break;
	case 0x0B: d->dst_step = (uint16_t)((d->dst_step & 0x00FF) | (v << 8)); break;
	case 0x0C: set_bits(&d->len, 0, 0xFF, v); break;
	case 0x0D: set_bits(&d->len, 8, 0xFF, v); break;
	case 0x0E: set_bits(&d->len, 16, 0xFF, v); break;
	case 0x0F: d->fill = v; break;
	case 0x10:
		d->fill_mode = v & 1;
		d->vb_mode = (v >> 1) & 1;
		break;
	case 0x11:
		if (v & 1) {
			if (!d->busy) dma_start(m, d);
		}
		else if (d->busy && d->vb_wait) d->busy = 0;
		else if (d->busy) d->stop = 1;
		break;
	default: break;
	}
}

/* ------------------------------------------------------------------------
 * Data disk ($FEE0-$FEEB)
 * ---------------------------------------------------------------------- */
static void disk_block(mr_machine *m)
{
	mr_disk *k = &m->disk;
	uint8_t *p = &k->buf[(k->buf_blk & 31) * 512];
	uint64_t pos = (uint64_t)k->lba * 512;
	if (k->x_write) {
		/* The file is never made longer */
		uint64_t n = (pos + 512 <= k->bytes) ? 512 : (pos < k->bytes ? k->bytes - pos : 0);
		if (n && fseek(k->f, (long)pos, SEEK_SET) == 0) {
			fwrite(p, 1, (size_t)n, k->f);
			fflush(k->f);
		}
	}
	else {
		size_t got = 0;
		if (fseek(k->f, (long)pos, SEEK_SET) == 0) got = fread(p, 1, 512, k->f);
		if (got < 512) memset(p + got, 0, 512 - got);
	}
}

static void disk_sync(mr_machine *m)
{
	mr_disk *k = &m->disk;
	while (k->busy && k->next <= m->t) {
		/* The block in flight is moved even when stopping */
		disk_block(m);
		if (k->stop) {
			k->busy = 0;
			k->stop = 0;
			break;
		}
		k->lba++;
		k->buf_blk = (k->buf_blk + 1) & 31;
		k->count--;
		if (k->count == 0) {
			k->busy = 0;
			m->irq_disk = 1;
		}
		else if (k->lba >= k->size) {
			k->busy = 0;
			k->err = 1;
			m->irq_disk = 1;
		}
		else k->next += DISK_BLOCK_CLOCKS;
	}
	update_irq(m);
}

static uint8_t disk_reg_read(mr_machine *m, int r)
{
	mr_disk *k = &m->disk;
	disk_sync(m);
	switch (r) {
	case 0x0: case 0x1: case 0x2: case 0x3: return (uint8_t)(k->lba >> (8 * r));
	case 0x4: return k->buf_blk;
	case 0x5: return k->count;
	case 0x6: return (uint8_t)((k->busy << 7) | (k->err << 6));
	case 0x7: return (uint8_t)((k->ro << 1) | k->mounted);
	case 0x8: case 0x9: case 0xA: case 0xB: return (uint8_t)(k->size >> (8 * (r - 8)));
	default: return 0;
	}
}

static void disk_reg_write(mr_machine *m, int r, uint8_t v)
{
	mr_disk *k = &m->disk;
	disk_sync(m);
	if (k->busy) return;
	switch (r) {
	case 0x0: case 0x1: case 0x2: case 0x3:
		k->lba = (k->lba & ~(0xFFu << (8 * r))) | ((uint32_t)v << (8 * r));
		break;
	case 0x4: k->buf_blk = v & 31; break;
	case 0x5: k->count = v; break;
	case 0x6:
		if (v != 1 && v != 2) break;
		if (k->count == 0) {
			k->err = 0;
			m->irq_disk = 1;
		}
		else if (!k->mounted || (v == 2 && k->ro) || k->lba >= k->size) {
			k->err = 1;
			m->irq_disk = 1;
		}
		else {
			k->err = 0;
			k->busy = 1;
			k->stop = 0;
			k->x_write = (v == 2);
			k->next = m->t + DISK_BLOCK_CLOCKS;
		}
		update_irq(m);
		break;
	default: break;
	}
}

int mr_mount_disk(mr_machine *m, const char *path, int readonly)
{
	mr_disk *k = &m->disk;
	FILE *f = NULL;
	if (!readonly) f = fopen(path, "r+b");
	if (!f) {
		f = fopen(path, "rb");
		readonly = 1;
	}
	if (!f) return -1;
	if (k->f) fclose(k->f);
	fseek(f, 0, SEEK_END);
	k->bytes = (uint64_t)ftell(f);
	k->f = f;
	k->ro = readonly;
	k->mounted = (k->bytes != 0);
	k->size = (uint32_t)((k->bytes + 511) / 512);
	return 0;
}

/* ------------------------------------------------------------------------
 * Input ($FEC0-$FEDF)
 * ---------------------------------------------------------------------- */
static void kbd_push(mr_machine *m, uint8_t b)
{
	if (m->kbd_count == 16) {
		m->kbd_overflow = 1;
		return;
	}
	m->kbd_fifo[(m->kbd_rp + m->kbd_count) & 15] = b;
	m->kbd_count++;
}

void mr_key_event(mr_machine *m, int ext, int release, uint8_t code)
{
	if (!m->running) return;
	if (ext) kbd_push(m, 0xE0);
	if (release) kbd_push(m, 0xF0);
	kbd_push(m, code);
	update_irq(m);
}

void mr_mouse_move(mr_machine *m, int dx, int dy)
{
	m->mouse_x = (uint16_t)(m->mouse_x + dx);
	m->mouse_y = (uint16_t)(m->mouse_y + dy);
}

void mr_mouse_wheel(mr_machine *m, int dz)
{
	m->mouse_wheel = (uint8_t)(m->mouse_wheel + dz);
}

static uint8_t input_reg_read(mr_machine *m, int r)
{
	uint8_t v;
	if (r < 0x18) {
		int n = r >> 2;
		switch (r & 3) {
		case 0: return (uint8_t)m->joy[n];
		case 1: return (uint8_t)((m->joy[n] >> 8) & 0x0F);
		case 2: return (uint8_t)m->ana_x[n];
		default: return (uint8_t)m->ana_y[n];
		}
	}
	switch (r) {
	case 0x18:
		if (!m->kbd_count) return 0;
		v = m->kbd_fifo[m->kbd_rp];
		m->kbd_rp = (m->kbd_rp + 1) & 15;
		m->kbd_count--;
		update_irq(m);
		return v;
	case 0x19: return (uint8_t)((m->kbd_overflow << 2) | (m->kbd_count != 0));
	case 0x1A:
		v = (uint8_t)m->mouse_x;
		m->mouse_xh = (uint8_t)(m->mouse_x >> 8);
		m->mouse_x = 0;
		return v;
	case 0x1B: return m->mouse_xh;
	case 0x1C:
		v = (uint8_t)m->mouse_y;
		m->mouse_yh = (uint8_t)(m->mouse_y >> 8);
		m->mouse_y = 0;
		return v;
	case 0x1D: return m->mouse_yh;
	case 0x1E: return m->mouse_btn & 7;
	case 0x1F:
		v = m->mouse_wheel;
		m->mouse_wheel = 0;
		return v;
	default: return 0;
	}
}

/* ------------------------------------------------------------------------
 * Semihosting, in the "Reserved / debug" range $FEF0-$FEFF, for tests:
 *   $FEF0 W  putchar to standard output
 *   $FEF1 R  getchar from standard input ($FF at the end)
 *   $FEF2 R  bit 0: standard input has ended
 *   $FEF3 W  exit with this byte as the exit code
 *   $FEF4-$FEF7 R  CPU cycle counter, low byte first; reading $FEF4 latches
 *            the rest
 * ---------------------------------------------------------------------- */
static uint8_t semihost_read(mr_machine *m, uint8_t a)
{
	uint32_t cycles;
	int c;
	switch (a) {
	case 0xF1:
		if (m->sh_eof) return 0xFF;
		fflush(stdout);
		c = getchar();
		if (c == EOF) {
			m->sh_eof = 1;
			return 0xFF;
		}
		return (uint8_t)c;
	case 0xF2: return (uint8_t)m->sh_eof;
	case 0xF4:
		/* Cycles before the instruction that reads it */
		cycles = (uint32_t)(m->steps / 2);
		m->sh_latch = cycles;
		return (uint8_t)cycles;
	case 0xF5: return (uint8_t)(m->sh_latch >> 8);
	case 0xF6: return (uint8_t)(m->sh_latch >> 16);
	case 0xF7: return (uint8_t)(m->sh_latch >> 24);
	default: return 0;
	}
}

static void semihost_write(mr_machine *m, uint8_t a, uint8_t v)
{
	switch (a) {
	case 0xF0:
		putchar(v);
		if (v == '\n') fflush(stdout);
		break;
	case 0xF3:
		fflush(stdout);
		m->sh_exit = v;
		m->running = 0;
		break;
	default: break;
	}
}

/* ------------------------------------------------------------------------
 * The I/O page
 * ---------------------------------------------------------------------- */
static uint8_t io_read(mr_machine *m, uint8_t a)
{
	if (a < 0x10) return (a & 1) ? (uint8_t)(m->page[a >> 1] >> 8) : (uint8_t)m->page[a >> 1];
	if (a < 0x20) {
		switch (a) {
		case 0x10: return SYS_ID;
		case 0x11: return SYS_VER;
		case 0x12:
			m->frame_hi = (uint8_t)(m->frame_cnt >> 8);
			return (uint8_t)m->frame_cnt;
		case 0x13: return m->frame_hi;
		case 0x14: return m->fixed_random >= 0 ? (uint8_t)m->fixed_random : lfsr_read(m);
		case 0x15: return (uint8_t)m->load_size;
		case 0x16: return (uint8_t)(m->load_size >> 8);
		case 0x17: return (uint8_t)(m->load_size >> 16);
		case 0x18:
			mr_apu_sync(m);
			return irq_status(m);
		case 0x19: return m->irq_enable;
		case 0x1A: return (uint8_t)m->nmi_run;
		case 0x1B: return (uint8_t)m->nmi_period;
		case 0x1C: return (uint8_t)(m->nmi_period >> 8);
		case 0x1D: return (uint8_t)(m->nmi_period >> 16);
		default: return 0;
		}
	}
	if (a < 0x40) return dma_reg_read(m, 0, a & 0x1F);
	if (a < 0x80) return mr_vdp_reg_read(m, a & 0x3F);
	if (a < 0xA0) return mr_apu_reg_read(m, a & 0x3F);
	if (a < 0xC0) return dma_reg_read(m, 1, a & 0x1F);
	if (a < 0xE0) return input_reg_read(m, a & 0x3F);
	if (a < 0xF0) return disk_reg_read(m, a & 0x0F);
	if (m->semihost) return semihost_read(m, a);
	return 0;
}

static void io_write(mr_machine *m, uint8_t a, uint8_t v)
{
	if (a < 0x10) {
		uint16_t *p = &m->page[a >> 1];
		*p = (a & 1) ? (uint16_t)((*p & 0x00FF) | (v << 8)) : (uint16_t)((*p & 0xFF00) | v);
		return;
	}
	if (a < 0x20) {
		switch (a) {
		case 0x18:
			if (v & 0x01) m->irq_frame = 0;
			if (v & 0x04) m->irq_raster = 0;
			if (v & 0x20) m->irq_dma[0] = 0;
			if (v & 0x40) m->irq_dma[1] = 0;
			if (v & 0x80) m->irq_disk = 0;
			break;
		case 0x19: m->irq_enable = v; break;
		case 0x1A:
			if ((v & 1) && !m->nmi_run) {
				uint32_t p = m->nmi_period ? m->nmi_period : 1;
				m->nmi_next = m->t + (uint64_t)p * 100;
			}
			m->nmi_run = v & 1;
			break;
		case 0x1B: m->nmi_period = (m->nmi_period & 0xFFFF00) | v; break;
		case 0x1C: m->nmi_period = (m->nmi_period & 0xFF00FF) | ((uint32_t)v << 8); break;
		case 0x1D: m->nmi_period = (m->nmi_period & 0x00FFFF) | ((uint32_t)v << 16); break;
		default: break;
		}
		update_irq(m);
		return;
	}
	if (a < 0x40) dma_reg_write(m, 0, a & 0x1F, v);
	else if (a < 0x80) mr_vdp_reg_write(m, a & 0x3F, v);
	else if (a < 0xA0) mr_apu_reg_write(m, a & 0x3F, v);
	else if (a < 0xC0) dma_reg_write(m, 1, a & 0x1F, v);
	else if (a < 0xE0) {
		if (a == 0xD9) m->kbd_overflow = 0;
	}
	else if (a < 0xF0) disk_reg_write(m, a & 0x0F, v);
	else if (m->semihost) semihost_write(m, a, v);
	update_irq(m);
}

/* ------------------------------------------------------------------------
 * The CPU's bus
 * ---------------------------------------------------------------------- */
static uint8_t cpu_read(void *ctx, uint16_t addr)
{
	mr_machine *m = (mr_machine *)ctx;
	uint16_t page;
	int r;
	if ((addr >> 8) == 0xFE) return io_read(m, (uint8_t)addr);
	page = m->page[addr >> 13];
	r = region(page);
	/* A step that reads SDRAM takes 11 clocks, a local memory 9, else 8
	 * (as sim/tb_hello.sv measures on the RTL) */
	if (r == R_SDRAM) m->penalty += 3;
	else if (r != R_OPEN) m->penalty += 1;
	return phys_read(m, page, addr & 0x1FFF);
}

static void cpu_write(void *ctx, uint16_t addr, uint8_t data)
{
	mr_machine *m = (mr_machine *)ctx;
	if ((addr >> 8) == 0xFE) io_write(m, (uint8_t)addr, data);
	else phys_write(m, m->page[addr >> 13], addr & 0x1FFF, data);
}

static uint32_t call_profile_hash(uint32_t address)
{
	address ^= address >> 16;
	address *= 0x7FEB352D;
	address ^= address >> 15;
	address *= 0x846CA68B;
	return address ^ (address >> 16);
}

static int call_profile_grow(mr_machine *m)
{
	size_t i, capacity = m->call_profile_capacity ? m->call_profile_capacity * 2 : 128;
	mr_call_profile_entry *entries = (mr_call_profile_entry *)calloc(capacity, sizeof(*entries));
	if (!entries) return -1;
	for (i = 0; i < m->call_profile_capacity; i++) {
		mr_call_profile_entry old = m->call_profile[i];
		size_t slot;
		if (!old.used) continue;
		slot = call_profile_hash(old.address) & (capacity - 1);
		while (entries[slot].used) slot = (slot + 1) & (capacity - 1);
		entries[slot] = old;
	}
	free(m->call_profile);
	m->call_profile = entries;
	m->call_profile_capacity = capacity;
	return 0;
}

static void cpu_call(void *ctx, uint16_t target)
{
	mr_machine *m = (mr_machine *)ctx;
	uint32_t address = (uint32_t)m->page[target >> 13] * 0x2000u + (target & 0x1FFFu);
	size_t slot;
	if (m->call_profile_error) return;
	if (!m->call_profile_capacity ||
	    (m->call_profile_count + 1) * 10 >= m->call_profile_capacity * 7) {
		if (call_profile_grow(m)) {
			m->call_profile_error = 1;
			return;
		}
	}
	slot = call_profile_hash(address) & (m->call_profile_capacity - 1);
	while (m->call_profile[slot].used && m->call_profile[slot].address != address)
		slot = (slot + 1) & (m->call_profile_capacity - 1);
	if (!m->call_profile[slot].used) {
		m->call_profile[slot].used = 1;
		m->call_profile[slot].address = address;
		m->call_profile_count++;
	}
	m->call_profile[slot].count++;
}

void mr_enable_call_profile(mr_machine *m)
{
	m->cpu.on_call = cpu_call;
}

int mr_write_call_profile(mr_machine *m, const char *path)
{
	FILE *f;
	size_t i;
	if (m->call_profile_error) {
		errno = ENOMEM;
		return -1;
	}
	f = fopen(path, "w");
	if (!f) return -1;
	if (fprintf(f, "# physical-address call-count\n") < 0) goto fail;
	for (i = 0; i < m->call_profile_capacity; i++) {
		const mr_call_profile_entry *entry = &m->call_profile[i];
		if (entry->used &&
		    fprintf(f, "0x%08X %llu\n", entry->address,
		            (unsigned long long)entry->count) < 0)
			goto fail;
	}
	if (fclose(f)) return -1;
	return 0;
fail:
	fclose(f);
	return -1;
}

/* ------------------------------------------------------------------------
 * Save RAM
 * ---------------------------------------------------------------------- */
void mr_flush_save(mr_machine *m)
{
	FILE *f;
	if (!m->save_dirty || !m->save_path) return;
	m->save_dirty = 0;
	f = fopen(m->save_path, "wb");
	if (!f) {
		fprintf(stderr, "can't write the save file %s\n", m->save_path);
		return;
	}
	fwrite(m->save, 1, SAVE_SIZE, f);
	fclose(f);
}

static void load_save(mr_machine *m)
{
	FILE *f;
	memset(m->save, 0, SAVE_SIZE);
	m->save_dirty = 0;
	if (!m->save_path) return;
	f = fopen(m->save_path, "rb");
	if (!f) return;
	if (fread(m->save, 1, SAVE_SIZE, f) == 0) memset(m->save, 0, SAVE_SIZE);
	fclose(f);
}

/* ------------------------------------------------------------------------
 * Reset, loading and power
 * ---------------------------------------------------------------------- */
static void sys_reset(mr_machine *m)
{
	int i;
	for (i = 0; i < 8; i++) m->page[i] = (uint16_t)i;
	m->irq_enable = 0;
	m->irq_frame = m->irq_raster = m->irq_disk = 0;
	m->irq_dma[0] = m->irq_dma[1] = 0;
	m->frame_cnt = 0;
	m->frame_hi = 0;
	m->nmi_run = 0;
	m->nmi_period = 0;
	for (i = 0; i < 2; i++) {
		mr_dma *d = &m->dma[i];
		memset(d, 0, sizeof(*d));
		d->src_step = d->dst_step = 1;
	}
	/* Disk registers to defaults; a command in flight ends after its block */
	if (m->disk.busy) m->disk.stop = 1;
	m->disk.lba = 0;
	m->disk.buf_blk = 0;
	m->disk.count = 0;
	m->disk.err = 0;
	m->kbd_rp = m->kbd_count = m->kbd_overflow = 0;
	m->mouse_x = m->mouse_y = 0;
	m->mouse_xh = m->mouse_yh = m->mouse_wheel = 0;
	mr_vdp_reset(m);
	mr_vdp_init_mem(m);
	mr_apu_reset(m);
}

static void start_cpu(mr_machine *m)
{
	sys_reset(m);
	/* The CPU's reset-vector fetch reads $0000: it starts at the first
	 * byte of the file. Registers other than PC keep their values. */
	m->cpu.halted = 0;
	m->cpu.nmi = 0;
	m->cpu.pc = 0x0000;
	m->running = 1;
	update_irq(m);
}

void mr_init(mr_machine *m)
{
	memset(m, 0, sizeof(*m));
	m->sdram = (uint8_t *)calloc(SDRAM_SIZE, 1);
	m->cpu.ctx = m;
	m->cpu.read = cpu_read;
	m->cpu.write = cpu_write;
	r88_power_on(&m->cpu);
	m->lfsr = 0xACE1;
	m->fixed_random = -1;
	m->sh_exit = -1;
	OPM_Reset(&m->apu.opm, opm_flags_none);
	sys_reset(m);
	m->apu.next_sample = AUDIO_DIV;
	m->line_start = 0;
}

void mr_free(mr_machine *m)
{
	mr_flush_save(m);
	if (m->disk.f) fclose(m->disk.f);
	free(m->sdram);
	free(m->save_path);
	free(m->call_profile);
	m->sdram = NULL;
}

static char *dup_str(const char *s)
{
	char *d = (char *)malloc(strlen(s) + 1);
	if (d) strcpy(d, s);
	return d;
}

int mr_load(mr_machine *m, const char *path, const char *save_path)
{
	FILE *f = fopen(path, "rb");
	size_t n;
	if (!f) return -1;
	mr_flush_save(m);
	n = fread(m->sdram, 1, SDRAM_SIZE, f);
	fclose(f);
	m->load_size = (uint32_t)n;
	free(m->save_path);
	m->save_path = save_path ? dup_str(save_path) : NULL;
	load_save(m);
	start_cpu(m);
	return 0;
}

void mr_reset(mr_machine *m)
{
	if (!m->load_size && !m->running) return;
	start_cpu(m);
}

/* ------------------------------------------------------------------------
 * Running
 * ---------------------------------------------------------------------- */

/* Device events due at the current time */
static void devices(mr_machine *m)
{
	/* Lines (and with them the frame and raster interrupts, and DMA's
	 * wait for vertical blank) */
	while (m->t >= m->line_start + (uint64_t)mr_vdp_line_clocks(m)) {
		int was_vb;
		m->line_start += (uint64_t)mr_vdp_line_clocks(m);
		was_vb = m->vdp.v >= (m->vdp.hires ? 480 : 240);
		mr_vdp_line_start(m);
		if (!was_vb && m->vdp.v == (m->vdp.hires ? 480 : 240) && m->running) {
			int i;
			m->irq_frame = 1;
			m->frame_cnt++;
			for (i = 0; i < 2; i++) {
				if (m->dma[i].busy && m->dma[i].vb_wait) {
					m->dma[i].vb_wait = 0;
					m->dma[i].next = m->line_start * 10 + dma_cost(&m->dma[i]);
				}
			}
		}
		if (m->running && m->vdp.v == m->vdp.irq_line) m->irq_raster = 1;
	}

	/* NMI timer */
	if (m->running && m->nmi_run && m->t >= m->nmi_next) {
		uint32_t p = m->nmi_period ? m->nmi_period : 1;
		m->cpu.nmi = 1;
		while (m->nmi_next <= m->t) m->nmi_next += (uint64_t)p * 100;
	}

	dma_sync(m);
	disk_sync(m);
	mr_apu_sync(m);

	if (m->save_dirty && m->t >= m->save_quiet) mr_flush_save(m);
	update_irq(m);
}

void mr_run_frame(mr_machine *m)
{
	/* About one frame: stop at the end of the frame, or after 2 frames' time
	 * if video timing somehow never gets there */
	uint64_t limit = m->t + 2 * 1700000;
	m->vdp.frame_ready = 0;
	while (!m->vdp.frame_ready && m->t < limit) {
		uint64_t end = m->t + SLICE;
		uint64_t next_line = m->line_start + (uint64_t)mr_vdp_line_clocks(m);
		if (next_line < end) end = next_line;
		if (m->running && m->nmi_run && m->nmi_next < end) end = m->nmi_next;
		if (m->apu.next_sample < end) end = m->apu.next_sample;
		if (end <= m->t) end = m->t + 1;

		while (m->t < end) {
			int steps;
			if (!mr_gdb_poll(m)) {
				m->t = end;
				break;
			}
			if (!m->running) {
				m->t = end;
				break;
			}
			m->penalty = 0;
			steps = r88_step(&m->cpu);
			if (steps == 0) {
				mr_gdb_after_step(m, 0);
				/* Halted: nothing happens until the next event */
				m->t = end;
				break;
			}
			m->t += (uint64_t)(steps * 8 + m->penalty);
			m->steps += (uint64_t)steps;
			mr_gdb_after_step(m, steps);
		}
		devices(m);
	}
}
