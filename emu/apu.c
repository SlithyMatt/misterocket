/* MiSTeRocket emulator - audio processing unit (rtl/mr_apu.sv)
 *
 * PSG, PCM and mixer are bit-exact with the RTL. The YM2151 is Nuked-OPM,
 * clocked like jt51 at 3.579545 MHz (one OPM_Clock per two input clocks).
 */
#include <string.h>
#include "machine.h"

#define FM_CLOCK 3579545
#define OPM_TICK ((int64_t)2 * MR_CLOCK)		/* opm_acc units per OPM_Clock */

static void opm_clock(mr_apu *a)
{
	int32_t out[2];
	OPM_Clock(&a->opm, out, NULL, NULL, NULL);
	a->fm_out[0] = out[0];
	a->fm_out[1] = out[1];
	if (a->fm_busy) a->fm_busy--;
	if (a->fm_rst) a->fm_rst--;
}

/* Run the OPM up to clock t */
static void opm_sync(mr_apu *a, uint64_t t)
{
	if (t <= a->opm_last) return;
	a->opm_acc += (int64_t)(t - a->opm_last) * FM_CLOCK;
	a->opm_last = t;
	while (a->opm_acc >= OPM_TICK) {
		opm_clock(a);
		a->opm_acc -= OPM_TICK;
	}
}

void mr_apu_reset(mr_machine *m)
{
	mr_apu *a = &m->apu;
	int i;
	a->psg_sel = 0;
	a->mix_psg = a->mix_fm = a->mix_pcm = 0xFF;
	for (i = 0; i < 16; i++) {
		a->psg_freq[i] = 0;
		a->psg_vol[i] = 0;
		a->psg_wave[i] = 0;
		a->psg_width[i] = 0x80;
	}
	a->pcm_sel = 0;
	a->pcm_play = a->pcm_lp = a->pcm_16 = a->pcm_end = 0;
	for (i = 0; i < 8; i++) {
		a->pcm_start[i] = a->pcm_len[i] = a->pcm_loop[i] = 0;
		a->pcm_pitch[i] = 0x1000;
		a->pcm_vol_l[i] = a->pcm_vol_r[i] = 0;
	}
	/* The YM2151 is reset: as with jt51, writes are ignored (and the status
	 * reads busy) for 127 of its cycles */
	opm_sync(a, m->t);
	OPM_Reset(&a->opm, opm_flags_none);
	a->fm_rst = 127;
	a->fm_busy = 0;
}

static int16_t sat16(int32_t v)
{
	return (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v);
}

/* One output sample */
static void sample(mr_machine *m)
{
	mr_apu *a = &m->apu;
	int32_t psg_l = 0, psg_r = 0;
	int64_t pcm_sl = 0, pcm_sr = 0;
	int32_t pcm_l, pcm_r, sum_l, sum_r;
	int i;

	/* PSG: the level comes from each voice's phase before it steps */
	for (i = 0; i < 16; i++) {
		uint16_t pa = a->psg_acc[i];
		uint32_t nx = (uint32_t)pa + a->psg_freq[i];
		int w, lvl;
		switch (a->psg_wave[i]) {
		case 0: w = ((pa >> 8) < a->psg_width[i]) ? 0xFF : 0x00; break;
		case 1: w = pa >> 8; break;
		case 2: w = (pa & 0x8000) ? (~(pa >> 7)) & 0xFF : (pa >> 7) & 0xFF; break;
		default: w = a->psg_lfsr[i] & 0xFF; break;
		}
		a->psg_acc[i] = (uint16_t)nx;
		/* Noise steps each time the phase passes half way */
		if ((pa ^ nx) & 0x8000) {
			uint32_t l = a->psg_lfsr[i];
			a->psg_lfsr[i] = ((l << 1) | (((l >> 16) ^ (l >> 13)) & 1)) & 0x1FFFF;
		}
		lvl = (w - 128) * (a->psg_vol[i] & 63);
		if (a->psg_vol[i] & 0x40) psg_l += lvl;
		if (a->psg_vol[i] & 0x80) psg_r += lvl;
	}

	/* PCM */
	for (i = 0; i < 8; i++) {
		int32_t smp = 0;
		int bit = 1 << i;
		while (a->pcm_play & bit) {
			uint32_t ci = (uint32_t)(a->pcm_pos[i] >> 12);
			if (ci >= a->pcm_len[i]) {
				/* The end: go round again from the loop point, or stop */
				a->pcm_end |= (uint8_t)bit;
				if ((a->pcm_lp & bit) && a->pcm_loop[i] < a->pcm_len[i]) {
					a->pcm_pos[i] = ((uint64_t)(ci - a->pcm_len[i] + a->pcm_loop[i]) << 12) |
					                (a->pcm_pos[i] & 0xFFF);
					continue;
				}
				a->pcm_play &= (uint8_t)~bit;
				break;
			}
			else {
				uint32_t addr = (a->pcm_start[i] + ((a->pcm_16 & bit) ? ci * 2 : ci)) & 0x1FFFFFF;
				uint32_t w = addr & ~1u;
				uint16_t word = (uint16_t)(m->sdram[w] | (m->sdram[w + 1] << 8));
				if (a->pcm_16 & bit) smp = (int16_t)word;
				else smp = (int16_t)(((addr & 1) ? (word >> 8) : (word & 0xFF)) << 8);
				a->pcm_pos[i] = (a->pcm_pos[i] + a->pcm_pitch[i]) & 0xFFFFFFFFFull;
				break;
			}
		}
		pcm_sl += (int64_t)smp * a->pcm_vol_l[i];
		pcm_sr += (int64_t)smp * a->pcm_vol_r[i];
	}
	pcm_l = (int32_t)(pcm_sl >> 8);
	pcm_r = (int32_t)(pcm_sr >> 8);

	/* Mixer: each group times its volume / 256 */
	sum_l = ((psg_l * a->mix_psg) >> 8) + ((int32_t)(int16_t)a->fm_out[0] * a->mix_fm >> 8) +
	        (int32_t)(((int64_t)pcm_l * a->mix_pcm) >> 8);
	sum_r = ((psg_r * a->mix_psg) >> 8) + ((int32_t)(int16_t)a->fm_out[1] * a->mix_fm >> 8) +
	        (int32_t)(((int64_t)pcm_r * a->mix_pcm) >> 8);

	if (((a->ring_w - a->ring_r) & 0xFFFFFFFFu) < AUDIO_RING) {
		int16_t *s = a->ring[a->ring_w % AUDIO_RING];
		s[0] = m->running ? sat16(sum_l) : 0;
		s[1] = m->running ? sat16(sum_r) : 0;
		a->ring_w++;
	}
}

void mr_apu_sync(mr_machine *m)
{
	mr_apu *a = &m->apu;
	while (a->next_sample <= m->t) {
		opm_sync(a, a->next_sample);
		sample(m);
		a->next_sample += AUDIO_DIV;
	}
	opm_sync(a, m->t);
}

int mr_apu_pcm_irq(mr_machine *m) { return m->apu.pcm_end != 0; }
int mr_apu_fm_irq(mr_machine *m) { return OPM_ReadIRQ(&m->apu.opm) != 0; }

uint8_t mr_apu_reg_read(mr_machine *m, int r)
{
	mr_apu *a = &m->apu;
	int p = a->pcm_sel;
	mr_apu_sync(m);
	switch (r) {
	case 0x00: return a->psg_sel;
	case 0x01: return (uint8_t)a->psg_freq[a->psg_sel];
	case 0x02: return (uint8_t)(a->psg_freq[a->psg_sel] >> 8);
	case 0x03: return a->psg_vol[a->psg_sel];
	case 0x04: return a->psg_wave[a->psg_sel];
	case 0x05: return a->psg_width[a->psg_sel];
	case 0x08: return a->mix_psg;
	case 0x09: return a->mix_fm;
	case 0x0A: return a->mix_pcm;
	case 0x0C: case 0x0D:
		return (uint8_t)(((a->fm_busy || a->fm_rst) << 7) | (OPM_Read(&a->opm, 1) & 3));
	case 0x10: return a->pcm_sel;
	case 0x11: return (uint8_t)a->pcm_start[p];
	case 0x12: return (uint8_t)(a->pcm_start[p] >> 8);
	case 0x13: return (uint8_t)(a->pcm_start[p] >> 16);
	case 0x14: return (uint8_t)a->pcm_len[p];
	case 0x15: return (uint8_t)(a->pcm_len[p] >> 8);
	case 0x16: return (uint8_t)(a->pcm_len[p] >> 16);
	case 0x17: return (uint8_t)a->pcm_loop[p];
	case 0x18: return (uint8_t)(a->pcm_loop[p] >> 8);
	case 0x19: return (uint8_t)(a->pcm_loop[p] >> 16);
	case 0x1A: return (uint8_t)a->pcm_pitch[p];
	case 0x1B: return (uint8_t)(a->pcm_pitch[p] >> 8);
	case 0x1C: return a->pcm_vol_l[p];
	case 0x1D: return a->pcm_vol_r[p];
	case 0x1E: return (uint8_t)((((a->pcm_16 >> p) & 1) << 2) | (((a->pcm_lp >> p) & 1) << 1) |
	                            ((a->pcm_play >> p) & 1));
	case 0x1F: return a->pcm_end;
	default: return 0;
	}
}

static void set24(uint32_t *r, int byte, uint8_t v)
{
	*r = (*r & ~(0xFFu << (8 * byte))) | ((uint32_t)v << (8 * byte));
}

void mr_apu_reg_write(mr_machine *m, int r, uint8_t v)
{
	mr_apu *a = &m->apu;
	int p = a->pcm_sel, s = a->psg_sel;
	mr_apu_sync(m);
	switch (r) {
	case 0x00: a->psg_sel = v & 15; break;
	case 0x01: a->psg_freq[s] = (uint16_t)((a->psg_freq[s] & 0xFF00) | v); break;
	case 0x02: a->psg_freq[s] = (uint16_t)((a->psg_freq[s] & 0x00FF) | (v << 8)); break;
	case 0x03: a->psg_vol[s] = v; break;
	case 0x04: a->psg_wave[s] = v & 3; break;
	case 0x05: a->psg_width[s] = v; break;
	case 0x08: a->mix_psg = v; break;
	case 0x09: a->mix_fm = v; break;
	case 0x0A: a->mix_pcm = v; break;
	case 0x0C: case 0x0D:
		if (a->fm_rst) break;
		OPM_Write(&a->opm, (uint32_t)(r & 1), v);
		if (r & 1) a->fm_busy = 33;
		/* Let the chip take the write before another can replace it: two
		 * of its clocks now, taken back from the schedule */
		opm_clock(a);
		opm_clock(a);
		a->opm_acc -= 2 * OPM_TICK;
		break;
	case 0x10: a->pcm_sel = v & 7; break;
	case 0x11: case 0x12: case 0x13: set24(&a->pcm_start[p], r - 0x11, v); break;
	case 0x14: case 0x15: case 0x16: set24(&a->pcm_len[p], r - 0x14, v); break;
	case 0x17: case 0x18: case 0x19: set24(&a->pcm_loop[p], r - 0x17, v); break;
	case 0x1A: a->pcm_pitch[p] = (uint16_t)((a->pcm_pitch[p] & 0xFF00) | v); break;
	case 0x1B: a->pcm_pitch[p] = (uint16_t)((a->pcm_pitch[p] & 0x00FF) | (v << 8)); break;
	case 0x1C: a->pcm_vol_l[p] = v; break;
	case 0x1D: a->pcm_vol_r[p] = v; break;
	case 0x1E: {
		uint8_t bit = (uint8_t)(1 << p);
		a->pcm_play = (uint8_t)((a->pcm_play & ~bit) | ((v & 1) ? bit : 0));
		a->pcm_lp = (uint8_t)((a->pcm_lp & ~bit) | ((v & 2) ? bit : 0));
		a->pcm_16 = (uint8_t)((a->pcm_16 & ~bit) | ((v & 4) ? bit : 0));
		if (v & 1) a->pcm_pos[p] = 0;
		break;
	}
	case 0x1F: a->pcm_end &= (uint8_t)~v; break;
	default: break;
	}
}
