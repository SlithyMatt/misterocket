/* MiSTeRocket emulator - the machine
 *
 * Everything but the host: the CPU, MMU, I/O registers, VDP, APU, DMA, Save
 * RAM, data disk, NMI timer and input state. Time is counted in clocks of the
 * core's 100 MHz system clock. The frontend (main.c) feeds input in, runs the
 * machine a frame at a time, and takes out pictures and sound.
 *
 * docs/IO.md is the reference for what the program sees; the RTL in rtl/ is
 * the reference for the details it leaves out.
 */
#ifndef MR_MACHINE_H
#define MR_MACHINE_H

#include <stdint.h>
#include <stdio.h>
#include "cpu.h"
#include "nuked-opm/opm.h"

#define MR_CLOCK        100000000
#define SDRAM_SIZE      (32 * 1024 * 1024)
#define VRAM_SIZE       (128 * 1024)
#define SAVE_SIZE       (32 * 1024)
#define DISK_BUF_SIZE   (16 * 1024)

#define FB_W 640
#define FB_H 480

#define AUDIO_RATE_NUM  MR_CLOCK		/* one sample per 2048 clocks */
#define AUDIO_DIV       2048
#define AUDIO_RING      16384			/* stereo frames */

/* ---------------------------------------------------------------- VDP */
typedef struct {
	uint8_t vram[VRAM_SIZE];
	uint8_t sat[512 * 8];
	uint8_t pal[256][3];

	uint8_t ctrl, backdrop;
	uint16_t irq_line, spr_base, spr_count;
	uint8_t l_ctrl[3], l_opt[3];
	uint32_t l_map[3], l_tiles[3], l_ls[3];
	uint16_t l_hs[3], l_vs[3];

	int hires, next_hires;			/* the current frame's mode, and the next's */
	int v;							/* current line */
	uint32_t fbase[3];				/* bitmap addresses, taken as line 0 is drawn */
	int st_ovf, st_col, ovf_acc, col_acc;

	/* Drawn lines, as palette indices; each is drawn one line early */
	uint8_t line_idx[FB_H][FB_W];
	int line_hi[FB_H];				/* the line was drawn in high-res */

	/* The finished picture */
	uint32_t fb[FB_H][FB_W];		/* 0x00RRGGBB */
	int frame_hires;				/* mode of the lines in fb */
	int frame_ready;
	int hide_lo, hide_hi;			/* testing: sprites hide_lo-hide_hi aren't drawn */
} mr_vdp;

/* ---------------------------------------------------------------- APU */
typedef struct {
	uint8_t psg_sel;
	uint16_t psg_freq[16];
	uint8_t psg_vol[16], psg_wave[16], psg_width[16];
	uint16_t psg_acc[16];
	uint32_t psg_lfsr[16];
	uint8_t mix_psg, mix_fm, mix_pcm;

	uint8_t pcm_sel;
	uint32_t pcm_start[8], pcm_len[8], pcm_loop[8];
	uint16_t pcm_pitch[8];
	uint8_t pcm_vol_l[8], pcm_vol_r[8];
	uint8_t pcm_play, pcm_lp, pcm_16, pcm_end;
	uint64_t pcm_pos[8];			/* 24.12 */

	opm_t opm;
	uint64_t opm_last;				/* clock the OPM has been run up to */
	int64_t opm_acc;				/* 100 MHz clocks x 3579545, toward the next OPM clock */
	int fm_busy, fm_rst;			/* in OPM clocks (cen_p1) */
	int32_t fm_out[2];

	uint64_t next_sample;			/* clock of the next output sample */
	int16_t ring[AUDIO_RING][2];
	volatile uint32_t ring_w, ring_r;
} mr_apu;

/* ---------------------------------------------------------------- DMA */
typedef struct {
	uint32_t src, dst;				/* 29-bit {page, offset} */
	uint16_t src_step, dst_step;
	uint32_t len;
	uint8_t fill, fill_mode, vb_mode;
	int busy, vb_wait, stop;
	uint64_t next;					/* clock x 10 when the next byte is done */
} mr_dma;

/* ---------------------------------------------------------------- disk */
typedef struct {
	FILE *f;
	int mounted, ro;
	uint32_t size;					/* blocks */
	uint64_t bytes;
	uint32_t lba;
	uint8_t buf_blk, count;
	int err, busy, x_write, stop;
	uint64_t next;					/* clock when the block in flight ends */
	uint8_t buf[DISK_BUF_SIZE];
} mr_disk;

typedef struct {
	uint32_t address;
	uint64_t count;
	int used;
} mr_call_profile_entry;

struct mr_gdb_stub;

/* ---------------------------------------------------------------- machine */
typedef struct mr_machine {
	r88_cpu cpu;
	uint64_t t;						/* clocks since power-on */
	int penalty;					/* extra clocks from the instruction's memory reads */

	uint8_t *sdram;
	uint16_t page[8];
	uint32_t load_size;
	int running;					/* a program is loaded and running */
	struct mr_gdb_stub *gdb;

	/* System */
	uint8_t irq_enable;
	int irq_frame, irq_raster, irq_dma[2], irq_disk;
	uint16_t frame_cnt;
	uint8_t frame_hi;
	uint16_t lfsr;
	uint64_t lfsr_t;
	int fixed_random;				/* testing: RANDOM reads this (-1: the LFSR) */
	int nmi_run;
	uint32_t nmi_period;
	uint64_t nmi_next;

	/* Video timing */
	uint64_t line_start;			/* clock the current line started */

	/* Input */
	uint16_t joy[6];				/* MiSTer bits 11-0: R L D U A B X Y L R Sel Start */
	int8_t ana_x[6], ana_y[6];
	uint8_t kbd_fifo[16];
	int kbd_rp, kbd_count, kbd_overflow;
	uint16_t mouse_x, mouse_y;
	uint8_t mouse_xh, mouse_yh, mouse_btn, mouse_wheel;

	/* Save RAM */
	uint8_t save[SAVE_SIZE];
	char *save_path;
	int save_dirty;
	uint64_t save_quiet;			/* clock to write it back */

	/* Semihosting at $FEF0-$FEF7 (off: they read 0, as on the core) */
	int semihost;
	int sh_eof;						/* standard input has ended */
	int sh_exit;					/* exit code the program wrote, or -1 */
	uint64_t steps;					/* CPU microcode steps (2 a cycle) */
	uint32_t sh_latch;				/* cycle counter latched by reading $FEF4 */
	mr_call_profile_entry *call_profile;
	size_t call_profile_count, call_profile_capacity;
	int call_profile_error;

	mr_vdp vdp;
	mr_apu apu;
	mr_dma dma[2];
	mr_disk disk;
} mr_machine;

/* Set up a powered-on machine with no program */
void mr_init(mr_machine *m);
void mr_free(mr_machine *m);

/* Load a program file (and its save file) and start it. Returns 0 on success. */
int mr_load(mr_machine *m, const char *path, const char *save_path);

/* Mount a data disk file. Returns 0 on success. */
int mr_mount_disk(mr_machine *m, const char *path, int readonly);

/* OSD Reset: restart the program, keeping SDRAM and Save RAM */
void mr_reset(mr_machine *m);

/* Record call targets and write them as physical-address counts. */
void mr_enable_call_profile(mr_machine *m);
int mr_write_call_profile(mr_machine *m, const char *path);

/* Run until the VDP finishes a frame (or about a frame's time passes).
 * Returns 0 if a debugger has the machine stopped, with its time too. */
int mr_run_frame(mr_machine *m);

/* Write Save RAM back now if it has changed */
void mr_flush_save(mr_machine *m);

/* Input from the host */
void mr_key_event(mr_machine *m, int ext, int release, uint8_t code);
void mr_mouse_move(mr_machine *m, int dx, int dy);
void mr_mouse_wheel(mr_machine *m, int dz);

/* Internal, shared between the machine's files */
uint8_t mr_vdp_read_mem(mr_machine *m, int tables, uint32_t addr);
void mr_vdp_write_mem(mr_machine *m, int tables, uint32_t addr, uint8_t v);
uint8_t mr_vdp_reg_read(mr_machine *m, int reg);
void mr_vdp_reg_write(mr_machine *m, int reg, uint8_t v);
void mr_vdp_reset(mr_machine *m);
void mr_vdp_init_mem(mr_machine *m);
void mr_vdp_line_start(mr_machine *m);		/* at the start of each line */
int mr_vdp_line_clocks(const mr_machine *m);
int mr_vdp_lines(const mr_machine *m);

void mr_apu_reset(mr_machine *m);
void mr_apu_sync(mr_machine *m);
uint8_t mr_apu_reg_read(mr_machine *m, int reg);
void mr_apu_reg_write(mr_machine *m, int reg, uint8_t v);
int mr_apu_pcm_irq(mr_machine *m);
int mr_apu_fm_irq(mr_machine *m);

#endif
