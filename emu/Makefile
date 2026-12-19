# mremu - MiSTeRocket emulator
#   make        build mremu (needs SDL2 and its sdl2-config)
#   make test   run the headless checks against the demos
#   make clean  remove the build

CC = gcc
CFLAGS ?= -std=c99 -Wall -Wextra -O2
SDL_CFLAGS := $(shell sdl2-config --cflags)
SDL_LIBS := $(shell sdl2-config --libs)

SRC = main.c machine.c gdbstub.c cpu.c vdp.c apu.c
HDR = machine.h gdbstub.h cpu.h nuked-opm/opm.h

# The GDB stub's sockets; kept out of SDL_LIBS, which builds set on the
# command line (a command-line value would drop an append here)
# (found with uname: MSYS2 shells don't always pass on $(OS))
ifneq (,$(filter MINGW% MSYS% CYGWIN%,$(shell uname -s)))
SYS_LIBS := -lws2_32
endif

mremu: $(SRC) $(HDR) opm.o
	$(CC) $(CFLAGS) $(SDL_CFLAGS) -o $@ $(SRC) opm.o $(SDL_LIBS) $(SYS_LIBS)

# Nuked-OPM, as published (its unused variables are not our warnings)
opm.o: nuked-opm/opm.c nuked-opm/opm.h
	$(CC) $(CFLAGS) -w -c -o $@ nuked-opm/opm.c

test: mremu
	sh tests/run.sh

clean:
	rm -f mremu mremu.exe opm.o
	rm -rf tests/out

.PHONY: test clean
