#ifndef MR_GDBSTUB_H
#define MR_GDBSTUB_H

struct mr_machine;

int mr_gdb_init(struct mr_machine *m, int port);
void mr_gdb_free(struct mr_machine *m);
int mr_gdb_poll(struct mr_machine *m);
void mr_gdb_after_step(struct mr_machine *m, int steps);

#endif
