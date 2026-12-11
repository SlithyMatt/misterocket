/* MiSTeRocket emulator - ROCKET88 CPU (see cpu.h) */
#include "cpu.h"
#include <stddef.h>

/* Microcode steps per opcode, from the decoder's microcode table
 * (rtl/rocket88/verilog/sim/microcode_dump.v): 2 for the opcode fetch, 4 for
 * an absolute operand, and the instruction's own steps. Conditional jumps and
 * calls use step_taken when the condition holds. */
static const uint8_t steps[256] = {
	2,2,2,2,4,6,2,2,2,2,2,2,4,2,2,2,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,2,2,2,4,8,6,2,4,2,2,2,8,10,8,2,
	4,2,2,2,4,8,4,2,4,2,2,2,4,8,4,2,
	4,2,2,2,4,8,4,2,4,2,2,2,4,8,4,2,
	4,2,2,2,4,8,4,2,4,2,2,2,4,8,4,2,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,2,4,4,4,4,8,4,4,
	2,4,4,4,4,8,4,4,2,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,4,4,8,4,12,6,6,4,6,4,4,4,4,4,2,
};
static const uint8_t steps_taken[256] = {
	2,2,2,2,4,6,2,2,2,2,2,2,4,2,2,2,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,2,2,2,4,8,6,2,4,2,2,2,8,10,8,2,
	4,2,2,2,4,8,6,2,4,2,2,2,8,10,8,2,
	4,2,2,2,4,8,6,2,4,2,2,2,8,10,8,2,
	4,2,2,2,4,8,6,2,4,2,2,2,8,10,8,2,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,2,4,4,4,4,8,4,4,
	2,4,4,4,4,8,4,4,2,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,4,4,4,4,4,4,8,4,4,
	4,4,4,4,4,8,4,6,4,4,4,4,4,8,4,6,
	4,4,4,8,4,12,6,6,4,6,4,4,4,4,4,2,
};
#define STEPS_INT 12		/* IRQ or NMI entry, like BRK */

#define RD(a)    (cpu->read(cpu->ctx, (uint16_t)(a)))
#define WR(a, v) (cpu->write(cpu->ctx, (uint16_t)(a), (uint8_t)(v)))

static uint8_t fetch(r88_cpu *cpu) { return RD(cpu->pc++); }

static uint16_t fetch16(r88_cpu *cpu)
{
	uint8_t lo = fetch(cpu);
	return (uint16_t)(lo | (fetch(cpu) << 8));
}

static uint16_t read16(r88_cpu *cpu, uint16_t a)
{
	uint8_t lo = RD(a);
	return (uint16_t)(lo | (RD((uint16_t)(a + 1)) << 8));
}

static void push(r88_cpu *cpu, uint8_t v) { cpu->sp--; WR(cpu->sp, v); }
static uint8_t pull(r88_cpu *cpu) { return RD(cpu->sp++); }

static uint8_t sz(r88_cpu *cpu, uint8_t v)
{
	cpu->s = v >> 7;
	cpu->z = (v == 0);
	return v;
}

uint8_t r88_get_p(const r88_cpu *cpu)
{
	return (uint8_t)((cpu->s << 7) | (cpu->z << 6) | (cpu->carry << 5) |
	                 (cpu->i << 4) | (cpu->d << 3) | (cpu->v << 1));
}

static void set_p(r88_cpu *cpu, uint8_t p)
{
	cpu->s = (p >> 7) & 1;
	cpu->z = (p >> 6) & 1;
	cpu->carry = (p >> 5) & 1;
	cpu->i = (p >> 4) & 1;
	cpu->d = (p >> 3) & 1;
	cpu->v = (p >> 1) & 1;
	/* K is cleared again by the next opcode fetch, so it isn't kept */
}

void r88_power_on(r88_cpu *cpu)
{
	cpu->on_call = NULL;
	cpu->hold = 0;
	cpu->a = 0x00;
	cpu->b = 0xFF;
	cpu->c = 0xFE;
	cpu->dd = 0xFFFF;
	cpu->ee = 0x0000;
	cpu->pc = 0x0000;
	cpu->sp = 0xFFF9;
	cpu->s = 0;
	cpu->z = 1;
	cpu->carry = 0;
	cpu->i = 0;
	cpu->d = 0;
	cpu->v = 0;
	cpu->halted = 0;
	cpu->nmi = 0;
}

void r88_reset(r88_cpu *cpu)
{
	cpu->halted = 0;
	cpu->nmi = 0;
	cpu->pc = read16(cpu, 0xFFFE);
}

/* ALU, as r88_alu.v. Carry in and out of subtraction are borrows;
 * V is signed overflow, always clear in decimal mode. */
static uint8_t alu_add(r88_cpu *cpu, uint8_t l, uint8_t r, int cin)
{
	uint8_t res;
	if (cpu->d) {
		int lo = (l & 15) + (r & 15) + cin;
		int hi;
		if (lo > 9) lo += 6;
		hi = (l >> 4) + (r >> 4) + ((lo >> 4) & 1);
		if (hi > 9) hi += 6;
		res = (uint8_t)(((hi & 15) << 4) | (lo & 15));
		cpu->carry = (hi >> 4) & 1;
		cpu->v = 0;
	}
	else {
		int t = l + r + cin;
		res = (uint8_t)t;
		cpu->carry = (t >> 8) & 1;
		cpu->v = ((~(l ^ r) & (l ^ res)) >> 7) & 1;
	}
	return sz(cpu, res);
}

static uint8_t alu_sub(r88_cpu *cpu, uint8_t l, uint8_t r, int bin)
{
	uint8_t res;
	if (cpu->d) {
		int lo = (l & 15) - (r & 15) - bin;
		int blo = (lo >> 4) & 1;		/* 5-bit result, as the hardware */
		int hi, bhi;
		lo &= 31;
		if (blo) lo = (lo - 6) & 31;
		hi = ((l >> 4) - (r >> 4) - blo) & 31;
		bhi = (hi >> 4) & 1;
		if (bhi) hi = (hi - 6) & 31;
		res = (uint8_t)(((hi & 15) << 4) | (lo & 15));
		cpu->carry = (uint8_t)bhi;
		cpu->v = 0;
	}
	else {
		int t = l - r - bin;
		res = (uint8_t)t;
		cpu->carry = (t < 0);
		cpu->v = (((l ^ r) & (l ^ res)) >> 7) & 1;
	}
	return sz(cpu, res);
}

/* Compare: always binary; carry set when there is no borrow */
static void alu_cmp(r88_cpu *cpu, uint8_t l, uint8_t r)
{
	uint8_t res = sz(cpu, (uint8_t)(l - r));
	cpu->carry = (l >= r);
	cpu->v = (((l ^ r) & (l ^ res)) >> 7) & 1;
}

static uint8_t inc8(r88_cpu *cpu, uint8_t v)
{
	cpu->carry = (v == 0xFF);
	cpu->v = (v == 0x7F);
	return sz(cpu, (uint8_t)(v + 1));
}

static uint8_t dec8(r88_cpu *cpu, uint8_t v)
{
	cpu->carry = (v == 0x00);
	cpu->v = (v == 0x80);
	return sz(cpu, (uint8_t)(v - 1));
}

/* Shifts and rotates: op 0 LSR, 1 ROR, 2 ASL, 3 ROL */
static uint8_t shift(r88_cpu *cpu, int op, uint8_t v)
{
	uint8_t res;
	if (op < 2) {
		res = (uint8_t)((v >> 1) | ((op == 1 && cpu->carry) ? 0x80 : 0));
		cpu->carry = v & 1;
	}
	else {
		res = (uint8_t)((v << 1) | ((op == 3 && cpu->carry) ? 1 : 0));
		cpu->carry = v >> 7;
	}
	return sz(cpu, res);
}

/* Push PC, P, A, B, C, set I and jump through a vector (BRK, IRQ, NMI) */
static void interrupt(r88_cpu *cpu, uint16_t vector, int brk)
{
	push(cpu, (uint8_t)(cpu->pc >> 8));
	push(cpu, (uint8_t)cpu->pc);
	push(cpu, (uint8_t)(r88_get_p(cpu) | (brk ? R88_K : 0)));
	push(cpu, cpu->a);
	push(cpu, cpu->b);
	push(cpu, cpu->c);
	cpu->i = 1;
	cpu->pc = read16(cpu, vector);
}

static void call(r88_cpu *cpu, uint16_t target)
{
	if (cpu->on_call) cpu->on_call(cpu->ctx, target);
	push(cpu, (uint8_t)(cpu->pc >> 8));
	push(cpu, (uint8_t)cpu->pc);
	cpu->pc = target;
}

int r88_step(r88_cpu *cpu)
{
	uint8_t op, lo, v = 0;
	int mode, taken = 0, hold = cpu->hold;
	uint16_t bc, nn = 0;

	if (cpu->halted) {
		/* HLT waits for an IRQ (even a masked one) or an NMI */
		if (!cpu->irq && !cpu->nmi) return 0;
		cpu->halted = 0;
		hold = 0;
	}

	/* Interrupts are taken between instructions, the NMI first */
	if (cpu->nmi && !hold) {
		cpu->nmi = 0;
		interrupt(cpu, 0xFFFC, 0);
		return STEPS_INT;
	}
	if (cpu->irq && !cpu->i && !hold) {
		interrupt(cpu, 0xFFFA, 0);
		return STEPS_INT;
	}

	op = fetch(cpu);
	lo = op & 7;
	bc = (uint16_t)((cpu->b << 8) | cpu->c);

	/* Most opcodes: bits 2-0 are the operand. Fetch it for the regular
	 * columns; the special opcodes in them are handled first. */
	switch (op) {
	/* ----- Load, compare, store, push and pull for A, B and C ----- */
	case 0x10: case 0x11: case 0x12: case 0x13: case 0x14: case 0x15: case 0x16:
	case 0x20: case 0x21: case 0x22: case 0x23: case 0x24: case 0x25: case 0x26:
	case 0x30: case 0x31: case 0x32: case 0x33: case 0x34: case 0x35: case 0x36:
	case 0x18: case 0x19: case 0x1A: case 0x1B: case 0x1C:
	case 0x28: case 0x29: case 0x2A: case 0x2B: case 0x2C:
	case 0x38: case 0x39: case 0x3A: case 0x3B: case 0x3C:
	case 0x80: case 0x81: case 0x82: case 0x83: case 0x84: case 0x85: case 0x86:
	case 0x88: case 0x89: case 0x8A: case 0x8B: case 0x8C: case 0x8D: case 0x8E:
	case 0x90: case 0x91: case 0x92: case 0x93: case 0x94: case 0x95: case 0x96:
	case 0x98: case 0x99: case 0x9A: case 0x9B: case 0x9C: case 0x9D: case 0x9E:
	case 0xC0: case 0xC1: case 0xC2: case 0xC3: case 0xC4: case 0xC5: case 0xC6:
	case 0xC8: case 0xC9: case 0xCA: case 0xCB: case 0xCC: case 0xCD: case 0xCE:
	case 0xD0: case 0xD1: case 0xD2: case 0xD3: case 0xD4: case 0xD5: case 0xD6:
	case 0xD8: case 0xD9: case 0xDA: case 0xDB: case 0xDC: case 0xDD: case 0xDE:
	case 0xE0: case 0xE1: case 0xE2: case 0xE3: case 0xE4: case 0xE5: case 0xE6:
	case 0xE8: case 0xE9: case 0xEA: case 0xEB: case 0xEC: case 0xED: case 0xEE:
		switch (lo) {
		case 0: v = 0; break;
		case 1: v = cpu->a; break;
		case 2: v = cpu->b; break;
		case 3: v = cpu->c; break;
		case 4: v = fetch(cpu); break;
		case 5: v = RD(fetch16(cpu)); break;
		default: v = RD(bc); break;
		}
		mode = op & 0xF8;
		switch (mode) {
		case 0x10: cpu->a = sz(cpu, v); break;
		case 0x20: cpu->b = sz(cpu, v); break;
		case 0x30: cpu->c = sz(cpu, v); break;
		case 0x18: alu_cmp(cpu, cpu->a, v); break;
		case 0x28: alu_cmp(cpu, cpu->b, v); break;
		case 0x38: alu_cmp(cpu, cpu->c, v); break;
		case 0x80: cpu->a = alu_add(cpu, cpu->a, v, 0); break;
		case 0x88: cpu->a = alu_add(cpu, cpu->a, v, cpu->carry); break;
		case 0x90: cpu->a = alu_sub(cpu, cpu->a, v, 0); break;
		case 0x98: cpu->a = alu_sub(cpu, cpu->a, v, cpu->carry); break;
		case 0xC0: cpu->a = sz(cpu, cpu->a | v); break;
		case 0xC8: cpu->a = sz(cpu, (uint8_t)~(cpu->a | v)); break;
		case 0xD0: cpu->a = sz(cpu, cpu->a & v); break;
		case 0xD8: cpu->a = sz(cpu, (uint8_t)~(cpu->a & v)); break;
		case 0xE0: cpu->a = sz(cpu, cpu->a ^ v); break;
		default:   cpu->a = sz(cpu, (uint8_t)~(cpu->a ^ v)); break;
		}
		break;

	case 0x1D: WR(fetch16(cpu), cpu->a); break;
	case 0x2D: WR(fetch16(cpu), cpu->b); break;
	case 0x3D: WR(fetch16(cpu), cpu->c); break;
	case 0x1E: WR(bc, cpu->a); break;
	case 0x2E: WR(bc, cpu->b); break;
	case 0x3E: WR(bc, cpu->c); break;
	case 0x1F: push(cpu, cpu->a); break;
	case 0x2F: push(cpu, cpu->b); break;
	case 0x3F: push(cpu, cpu->c); break;
	case 0xE7: push(cpu, r88_get_p(cpu)); break;
	case 0x17: cpu->a = sz(cpu, pull(cpu)); break;
	case 0x27: cpu->b = sz(cpu, pull(cpu)); break;
	case 0x37: cpu->c = sz(cpu, pull(cpu)); break;
	case 0xEF: set_p(cpu, pull(cpu)); break;

	/* ----- DD and EE ----- */
	case 0x40: case 0x48: {
		uint16_t t = (op == 0x40) ? cpu->dd : cpu->ee;
		if (op == 0x40) cpu->dd = bc; else cpu->ee = bc;
		cpu->b = (uint8_t)(t >> 8);
		cpu->c = (uint8_t)t;
		cpu->z = (t == 0);
		break;
	}
	case 0x50: cpu->a = sz(cpu, RD(cpu->dd)); break;
	case 0x58: WR(cpu->dd, cpu->a); break;
	case 0x60: cpu->dd++; cpu->z = (cpu->dd == 0); break;
	case 0x68: cpu->dd--; cpu->z = (cpu->dd == 0); break;
	case 0x70: cpu->ee++; cpu->z = (cpu->ee == 0); break;
	case 0x78: cpu->ee--; cpu->z = (cpu->ee == 0); break;

	/* ----- Jumps and calls: rows 4-7 are always, Z, S, C. The relative
	 * forms in rows 5-7 test the opposite (JPNZ, JMPP, JPNC). ----- */
	case 0x44: case 0x54: case 0x64: case 0x74:
	case 0x4C: case 0x5C: case 0x6C: case 0x7C: {
		int8_t rel = (int8_t)fetch(cpu);
		int row = op >> 4;
		taken = (row == 4) || (row == 5 && !cpu->z) || (row == 6 && !cpu->s) ||
		        (row == 7 && !cpu->carry);
		if (taken) {
			uint16_t t = (uint16_t)(cpu->pc + rel);
			if (op & 8) call(cpu, t); else cpu->pc = t;
		}
		break;
	}
	case 0x45: case 0x55: case 0x65: case 0x75:
	case 0x4D: case 0x5D: case 0x6D: case 0x7D:
	case 0x46: case 0x56: case 0x66: case 0x76:
	case 0x4E: case 0x5E: case 0x6E: case 0x7E: {
		int row = op >> 4;
		if (lo == 5) nn = fetch16(cpu);
		taken = (row == 4) || (row == 5 && cpu->z) || (row == 6 && cpu->s) ||
		        (row == 7 && cpu->carry);
		if (taken) {
			if (lo == 6) nn = read16(cpu, bc);
			if (op & 8) call(cpu, nn); else cpu->pc = nn;
		}
		break;
	}

	/* ----- Increment, decrement, negate, invert ----- */
	case 0x87: cpu->a = inc8(cpu, cpu->a); break;
	case 0x8F: cpu->b = inc8(cpu, cpu->b); break;
	case 0x97: cpu->c = inc8(cpu, cpu->c); break;
	case 0xBF: WR(bc, inc8(cpu, RD(bc))); break;
	case 0x9F: cpu->a = dec8(cpu, cpu->a); break;
	case 0xA7: cpu->b = dec8(cpu, cpu->b); break;
	case 0xAF: cpu->c = dec8(cpu, cpu->c); break;
	case 0xFD: case 0xFE:
		bc = (uint16_t)(op == 0xFD ? bc + 1 : bc - 1);
		cpu->b = (uint8_t)(bc >> 8);
		cpu->c = (uint8_t)bc;
		cpu->z = (bc == 0);
		break;
	case 0xB7: {
		uint8_t old = cpu->a;
		cpu->a = sz(cpu, (uint8_t)(0 - old));
		cpu->carry = (old != 0);
		cpu->v = (old == 0x80);
		break;
	}
	case 0xC7: cpu->b = sz(cpu, (uint8_t)~cpu->b); break;
	case 0xCF: cpu->c = sz(cpu, (uint8_t)~cpu->c); break;

	/* ----- LDA P (no flags change), JPVS and JPVC ----- */
	case 0xA0: cpu->a = r88_get_p(cpu); break;
	case 0xA4: case 0xAC: {
		int8_t rel = (int8_t)fetch(cpu);
		if (cpu->v == (op == 0xA4)) cpu->pc = (uint16_t)(cpu->pc + rel);
		break;
	}

	/* ----- Shifts: A0 LSR, A8 ROR, B0 ASL, B8 ROL ----- */
	case 0xA1: case 0xA2: case 0xA3: case 0xA5: case 0xA6:
	case 0xA9: case 0xAA: case 0xAB: case 0xAD: case 0xAE:
	case 0xB1: case 0xB2: case 0xB3: case 0xB5: case 0xB6:
	case 0xB9: case 0xBA: case 0xBB: case 0xBD: case 0xBE: {
		int sop = ((op >> 4) == 0xB ? 2 : 0) + ((op & 8) ? 1 : 0);
		switch (lo) {
		case 1: cpu->a = shift(cpu, sop, cpu->a); break;
		case 2: cpu->b = shift(cpu, sop, cpu->b); break;
		case 3: cpu->c = shift(cpu, sop, cpu->c); break;
		case 5: nn = fetch16(cpu); WR(nn, shift(cpu, sop, RD(nn))); break;
		default: WR(bc, shift(cpu, sop, RD(bc))); break;
		}
		break;
	}

	/* ----- Flags and control ----- */
	case 0xD7: cpu->d = 1; break;
	case 0xDF: cpu->d = 0; break;
	case 0xF0: cpu->i = 1; break;
	case 0xF1: cpu->i = 0; break;
	case 0xFB: cpu->carry = 0; break;
	case 0xFC: cpu->carry = 1; break;
	case 0xF2: {
		uint8_t l = pull(cpu);
		cpu->pc = (uint16_t)(l | (pull(cpu) << 8));
		break;
	}
	case 0xF3: {
		uint8_t l;
		cpu->c = pull(cpu);
		cpu->b = pull(cpu);
		cpu->a = pull(cpu);
		set_p(cpu, pull(cpu));
		l = pull(cpu);
		cpu->pc = (uint16_t)(l | (pull(cpu) << 8));
		break;
	}
	case 0xF4:
		/* Stops until an IRQ or NMI is requested; one already requested
		 * (even a masked IRQ) ends it straight away */
		if (!cpu->irq && !cpu->nmi) cpu->halted = 1;
		break;
	case 0xF5: interrupt(cpu, 0xFFFA, 1); break;
	case 0xF6: cpu->pc = read16(cpu, 0xFFFE); break;
	case 0xF7: cpu->sp = fetch16(cpu); break;
	case 0xF8: cpu->sp = bc; break;
	case 0xF9: cpu->sp = read16(cpu, bc); break;
	case 0xFA:
		cpu->b = (uint8_t)(cpu->sp >> 8);
		cpu->c = (uint8_t)cpu->sp;
		break;

	/* ----- Undocumented NOPs: the immediate and absolute columns fetch
	 * their operands and ignore them ----- */
	default:
		if (lo == 4 && op < 0x40) (void)fetch(cpu);			/* 04, 0C */
		else if (lo == 4) (void)fetch(cpu);				/* B4, BC */
		else if (op == 0x05 || op == 0x0D) (void)fetch16(cpu);
		break;
	}

	return taken ? steps_taken[op] : steps[op];
}
