/* cputrace: runs a program on mremu's CPU (cpu.c) with the same command line
 * and output as the Verilog core's testbench, rtl/rocket88/verilog/sim/
 * tb_program.v, so that tools/check_doc_examples.py can check it:
 *
 *   cputrace +hex=<file> +stop=<hex address> [+max=<clocks>]
 *
 *   F <PC> <A> <B> <C> <DD> <EE> <SP> <S> <Z> <C> <D> <I> <V> <clock>  at each opcode fetch
 *   W <address> <data>                                            at each memory write
 *   END | TIMEOUT
 *
 * <clock> counts microcode steps, as the testbench's clock does.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../cpu.h"

static uint8_t mem[65536];

static uint8_t rd(void *ctx, uint16_t a) { (void)ctx; return mem[a]; }
static void wr(void *ctx, uint16_t a, uint8_t d)
{
	(void)ctx;
	printf("W %04x %02x\n", a, d);
	mem[a] = d;
}

int main(int argc, char **argv)
{
	const char *hex = NULL;
	unsigned stop = 0xFFFF, a, d;
	long max = 20000, clocks = 0;
	char line[256];
	FILE *f;
	r88_cpu cpu;
	int i;

	for (i = 1; i < argc; i++) {
		if (!strncmp(argv[i], "+hex=", 5)) hex = argv[i] + 5;
		else if (!strncmp(argv[i], "+stop=", 6)) stop = (unsigned)strtoul(argv[i] + 6, NULL, 16);
		else if (!strncmp(argv[i], "+max=", 5)) max = atol(argv[i] + 5);
	}
	if (!hex || !(f = fopen(hex, "r"))) {
		printf("usage: +hex=<file> +stop=<address>\n");
		return 1;
	}
	while (fgets(line, sizeof(line), f))
		if (sscanf(line, "@%x %x", &a, &d) == 2) mem[a & 0xFFFF] = (uint8_t)d;
	fclose(f);

	memset(&cpu, 0, sizeof(cpu));
	cpu.read = rd;
	cpu.write = wr;
	r88_power_on(&cpu);
	r88_reset(&cpu);
	clocks = 2;		/* the reset microcode */

	for (;;) {
		printf("F %04x %02x %02x %02x %04x %04x %04x %d %d %d %d %d %d %ld\n",
		       cpu.pc, cpu.a, cpu.b, cpu.c, cpu.dd, cpu.ee, cpu.sp,
		       cpu.s, cpu.z, cpu.carry, cpu.d, cpu.i, cpu.v, clocks);
		if (cpu.pc == stop) {
			printf("END\n");
			return 0;
		}
		if (clocks >= max) break;
		{
			int s = r88_step(&cpu);
			if (s == 0) break;		/* halted, with no interrupt to come */
			clocks += s;
		}
	}
	printf("TIMEOUT\n");
	return 0;
}
