/* MiSTeRocket emulator - ROCKET88 CPU
 *
 * An instruction-level model of the ROCKET88 core in rtl/rocket88, with the
 * same flags, stack order, interrupt behavior and microcode step counts as
 * its decoder. It knows nothing about the rest of the system: memory goes
 * through the read and write callbacks, and the caller drives the IRQ level
 * and NMI edges.
 */
#ifndef R88_CPU_H
#define R88_CPU_H

#include <stdint.h>

/* Bits of P, as PHP pushes it: S Z C I D K V - */
#define R88_S 0x80
#define R88_Z 0x40
#define R88_C 0x20
#define R88_I 0x10
#define R88_D 0x08
#define R88_K 0x04
#define R88_V 0x02

typedef struct r88_cpu {
	uint8_t a, b, c;
	uint16_t dd, ee, pc, sp;
	uint8_t s, z, carry, i, d, v;	/* flags, each 0 or 1 */
	int halted;				/* HLT is waiting for an interrupt */
	int irq;				/* IRQ level: 1 = requested */
	int nmi;				/* an NMI edge is waiting to be serviced */
	int hold;				/* a debugger's single step: interrupts wait */

	/* Memory, with the user's context */
	void *ctx;
	uint8_t (*read)(void *ctx, uint16_t addr);
	void (*write)(void *ctx, uint16_t addr, uint8_t data);
	void (*on_call)(void *ctx, uint16_t target);
} r88_cpu;

/* Power-on register values, as the Verilog core starts */
void r88_power_on(r88_cpu *cpu);

/* The RESET pin: PC from the vector at $FFFE, nothing else changes */
void r88_reset(r88_cpu *cpu);

/* Run one instruction, or one interrupt entry, or (while halted) nothing.
 * Returns the microcode steps taken; a halted CPU returns 0. */
int r88_step(r88_cpu *cpu);

uint8_t r88_get_p(const r88_cpu *cpu);

#endif
