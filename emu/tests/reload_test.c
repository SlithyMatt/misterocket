/* reload_test: a program that runs the NMI timer must not leave an NMI
 * behind for the next one, as sim/tb_reload.sv checks on the RTL.
 *
 *   reload_test reload_a.R88 reload_b.R88
 *
 * Program A (sim/reload_a.asm) runs the NMI timer every 5 us. Program B
 * (sim/reload_b.asm) sets no NMI vector, writes $5A to $1F00 and loops. For
 * both ways a program restarts, loading and the OSD's Reset, with an NMI
 * pending at that moment, B must take no NMI (no read of the vector at
 * $FFFC), find the timer stopped, and run.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../machine.h"

static mr_machine M;
static uint8_t (*bus_read)(void *, uint16_t);
static long vec_reads;

static uint8_t counting_read(void *ctx, uint16_t addr)
{
	if (addr == 0xFFFC) vec_reads++;
	return bus_read(ctx, addr);
}

static int fails;
static void check(int ok, const char *what)
{
	printf("%s  %s\n", ok ? "pass" : "FAIL", what);
	if (!ok) fails++;
}

static void frames(int n)
{
	while (n--) mr_run_frame(&M);
}

int main(int argc, char **argv)
{
	FILE *f;
	static uint8_t b[65536];
	size_t nb;
	if (argc != 3) {
		fprintf(stderr, "usage: reload_test reload_a.R88 reload_b.R88\n");
		return 2;
	}
	f = fopen(argv[2], "rb");
	if (!f) return 2;
	nb = fread(b, 1, sizeof(b), f);
	fclose(f);

	mr_init(&M);
	bus_read = M.cpu.read;
	M.cpu.read = counting_read;

	/* Loading B over A */
	if (mr_load(&M, argv[1], NULL)) return 2;
	vec_reads = 0;
	frames(3);
	check(vec_reads > 1000, "program A takes NMIs from the timer");
	M.cpu.nmi = 1;                      /* one arrives just as B loads */
	if (mr_load(&M, argv[2], NULL)) return 2;
	vec_reads = 0;
	frames(3);
	check(vec_reads == 0, "loaded over A, program B takes no NMI");
	check(!M.nmi_run, "the NMI timer is stopped");
	check(M.sdram[0x1F00] == 0x5A, "program B runs");

	/* The OSD's Reset with B in memory, after A ran (Reset doesn't reload) */
	if (mr_load(&M, argv[1], NULL)) return 2;
	frames(3);
	memcpy(M.sdram, b, nb);
	M.sdram[0x1F00] = 0;
	M.cpu.nmi = 1;                      /* one arrives just as it resets */
	mr_reset(&M);
	vec_reads = 0;
	frames(3);
	check(vec_reads == 0, "after Reset, program B takes no NMI");
	check(!M.nmi_run, "the NMI timer is stopped");
	check(M.sdram[0x1F00] == 0x5A, "program B runs");

	mr_free(&M);
	return fails ? 1 : 0;
}
