# mremu: the MiSTeRocket emulator

`mremu` runs MiSTeRocket programs (`.R88` files) on a PC, so you can write and test them without a MiSTer. It is portable C with SDL2 and builds with gcc on Linux, macOS and Windows (MSYS2/MinGW), like the [assembler](../rtl/rocket88/tools/r88asm).

It emulates everything in [docs/IO.md](../docs/IO.md): the ROCKET88 CPU, the MMU and 32 MB of SDRAM, the VDP (both video modes, three layers, 512 sprites with the multiplexer, raster effects), the APU (PSG, a YM2151, PCM, mixer), both DMA channels, Save RAM with its save file, the data disk, the NMI timer, six controllers, the keyboard and the mouse.

## Building
Each [release](https://github.com/SlithyMatt/misterocket/releases) has `mremu` built for Windows (64-bit), macOS (Apple Silicon) and Linux (x86-64). To build it yourself:

You need gcc, make and SDL2 with its `sdl2-config`:
* Debian/Ubuntu: `sudo apt install build-essential libsdl2-dev`
* Fedora: `sudo dnf install gcc make SDL2-devel`
* macOS: `brew install sdl2` (and the Xcode command line tools)
* Windows: in an MSYS2 MinGW shell, `pacman -S mingw-w64-x86_64-gcc make mingw-w64-x86_64-SDL2`

Then, in `emu`:
```
make
```
`make test` runs headless checks (it needs python3): the CPU against every example and cycle count in the ROCKET88 instruction docs (with `rtl/rocket88/tools/check_doc_examples.py`), loading and resetting over a program that runs the NMI timer (as `sim/tb_reload.sv` does on the RTL), and the emulator against the demos.

## Running
```
./mremu program.R88
```
The program loads at SDRAM address 0 and starts at $0000, as it does after **Load Program** on the MiSTer.

| Option | |
|---|---|
| `-d`, `--disk FILE` | Mount `FILE` as the data disk (**Mount Data**). It is written in place, like the file on the SD card, so use a copy of anything you want to keep. |
| `--disk-ro` | Mount the data disk read-only (a file you can't write is mounted read-only anyway). |
| `-s`, `--save FILE` | The save file. By default it is the program's path with `.sav` in place of `.R88`, so `game.R88` saves to `game.sav`. |
| `--no-save` | Don't read or write a save file: Save RAM starts cleared every time. |
| `--gdb PORT` | Listen on `127.0.0.1:PORT` for a GDB remote connection. The CPU pauses until the debugger resumes it. |
| `-k`, `--kbjoy` | The keyboard is always player 1's controller (see below). |
| `--keyboard` | The keyboard is always the keyboard. |
| `-f`, `--fullscreen` | Start full screen. |
| `--scale N` | Window size as a multiple of 640×480 (default 2, or 1.5 if that does not fit the screen). The window can also be resized. |
| `--no-audio` | No sound. |

To debug a program, start mremu with its `.R88` image and the GDB stub enabled,
then connect the R88-enabled GDB to the matching ELF file:
```
./mremu --gdb 1234 program.R88
r88-elf-gdb program.elf
(gdb) target remote 127.0.0.1:1234
```
After `detach` (or quitting GDB) the program runs on, and GDB can connect again.
If the connection is lost instead, the program stays paused until GDB reconnects.

While the program is stopped, so are the machine's time and its interrupts. An
interrupt that comes due during a single step waits until the program continues,
so a step doesn't stop in its handler. (A loop that waits for one, stepped over
with `next`, waits forever: use a breakpoint after it.)

Use the ELF file for symbols and source lines; mremu loads the corresponding
raw `.R88` image.

For example, to try the streaming demo with a copy of the example data file:
```
cp ../demo/stream.DAT /tmp/stream.DAT
./mremu -d /tmp/stream.DAT ../demo/stream.R88
```

### Keys
| Key | |
|---|---|
| F12 | Reset (**Reset** in the OSD): the program restarts with SDRAM and Save RAM as they are |
| F11 | Full screen on and off |
| F10 | Release the mouse |
| F9 | Switch the keyboard between being player 1's controller and being the keyboard |

These four keys are never sent to the program.

While no game controller is connected, the keyboard is player 1's controller; when one is connected, the keyboard is the keyboard. F9 switches to the other (and stays there whatever is connected), as do `-k` and `--keyboard`. The window's title shows which it is. As a controller, only the keys below are buttons; every other key still goes to the program as a key, so a program's hotkeys work in either mode.

As the keyboard, every key is sent as PS/2 set 2 scan codes, as on the MiSTer (held keys don't repeat). On a Mac, the Option keys are Alt and the Command keys are the Windows keys. As a controller: arrow keys for the D-pad, **Z** A, **X** B, **A** X, **S** Y, **Q** L, **W** R, **Backspace** or **Right Shift** Select, **Enter** Start.

### Controllers and mouse
Game controllers become players 1-6 in the order they are connected. SDL's A, B, X and Y buttons are the core's A, B, X and Y, the shoulder buttons are L and R, and Back and Start are Select and Start. The left stick gives JOYn_AX and JOYn_AY, and also works the D-pad, as on MiSTer.

Click in the window to capture the mouse for the program; F10 (or switching to another window) releases it.

## Accuracy
The CPU is modeled instruction by instruction, with the flags, decimal mode, stack order and interrupt behavior of the Verilog core, and each instruction takes the microcode steps listed by `rtl/rocket88/verilog/sim/microcode_dump.v`: 8 clocks of 100 MHz per step, plus 3 for a step that reads SDRAM and 1 for one that reads VRAM, the tables, Save RAM or the disk buffer. Programs therefore run at the core's speed, about 12 MHz.

The VDP draws each line one line ahead with the registers as they are then, as the hardware does, so raster interrupts, line scroll tables, SPR_BASE changes and palette changes take effect on the same lines. The 64-sprites-per-line limit and the overflow and collision flags are exact; the point where a line runs out of time for sprites is estimated from the hardware's fetch timing.

The PSG, PCM channels and mixer follow the RTL bit for bit. The YM2151 is [Nuked-OPM](nuked-opm/README.txt), a cycle-accurate emulation of the chip, as jt51 is a cycle-accurate implementation of it, clocked at the same 3.579545 MHz. FM_STATUS's busy flag and the reset time after a program starts behave as in the core.

What is approximate:
* DMA runs at the speeds measured in simulation (docs/IO.md), but doesn't slow the CPU's own SDRAM accesses.
* The data disk moves a block every 220 µs, so the streaming demo reads about 2.1 MB/s at full speed, as it does on a MiSTer (where it varies a little, with the SD card and the ARM side, but is usually over 2 MB/s).
* SDRAM refresh and PCM fetches don't delay the CPU.
* Save RAM is written to the save file half a second after the last write to it, as on the MiSTer, and also when the emulator quits.

## Testing without a display
`--headless` runs without a window, sound or pacing, as fast as it can. With it:

| Option | |
|---|---|
| `--frames N` | Quit after N frames |
| `--screenshot FILE` | On quitting, write the last frame to FILE (PPM, 320×240 or 640×480) |
| `--wav FILE` | Write all the sound to FILE (16-bit stereo, 48828 Hz) |
| `--event N,joyP,HEX` | From frame N on, player P's (0-5) buttons are HEX, in the bit order of JOYn_L and JOYn_H (`10` is A, `800` Start) |
| `--event N,key,HEX` | At frame N, press the key with PS/2 code HEX (add 100 for an extended key: `174` is the right arrow) |
| `--event N,keyup,HEX` | At frame N, release it |
| `--event N,mousex,HEX` | At frame N, move the mouse right by HEX, a 16-bit value (`FFF6` is 10 to the left); `mousey` moves it down |
| `--event N,mousebtn,HEX` | From frame N, the mouse buttons are HEX (bit 0 left, 1 right, 2 middle) |
| `--hide-sprites A-B` | Don't draw sprites A to B (for comparing pictures with sprites placed at random) |
| `--fixed-random V` | RANDOM always reads V, so a program that uses it does the same every run |
| `--semihost` | Turn on the semihosting registers (below) |
| `--profile FILE` | Record physical call-target addresses and counts for the compiler backends' `r88-profile` tool |

For example, this checks that the bring-up test turns white while a button is held:
```
./mremu --headless --no-save --frames 45 --event 40,joy0,10 --screenshot out.ppm ../demo/bringup.R88
```
`--frames`, `--screenshot`, `--wav`, `--event` and `--semihost` also work with a window.
`--profile` writes lines of `physical-address count`; use the linked ELF from the same
build with `bsp/r88-profile` in the Rocket88 compiler backends to resolve function names
for `r88-bank --profile`.

### Semihosting
With `--semihost`, a test program can print, read input, stop and time itself through registers in `$FEF0-$FEF7`, part of the range the I/O map leaves "Reserved / debug". Compiled test suites and benchmarks use them (the Rocket88 compiler backends' tests, for example). Without the option, these addresses read 0 and ignore writes, as on the core, so a program that uses them runs the same on the MiSTer and just prints nothing.

| Address | R/W | |
|---|---|---|
| `$FEF0` | W | Write a byte to standard output |
| `$FEF1` | R | The next byte of standard input, `$FF` at the end (read `$FEF2` to tell `$FF` from the end). Waits for input. |
| `$FEF2` | R | Bit 0: standard input has ended |
| `$FEF3` | W | Stop the emulator, with this byte as its exit code |
| `$FEF4-$FEF7` | R | CPU cycles since power-on, low byte first (32 bits). Reading `$FEF4` latches the other three. The count is up to the start of the instruction that reads `$FEF4`. |

A cycle is two microcode steps, as the instruction docs count them; the extra clocks for reading SDRAM aren't counted. The emulator's exit code is 0 if the program didn't write `$FEF3` (for example when `--frames` ran out). For example, [tests/semihost.asm](tests/semihost.asm):
```
printf 'abc\n' | ./mremu --headless --no-save --semihost tests/out/semihost.R88
```
prints `Hi` and `abc`, and exits with code 18, the cycles between its two reads of the counter.

## Source
| File | |
|---|---|
| [cpu.c](cpu.c) | The ROCKET88 CPU. It has no other dependencies, so it can be used in other emulators. |
| [machine.c](machine.c) | The MMU, I/O registers, DMA, Save RAM, data disk, NMI timer, input and scheduling |
| [vdp.c](vdp.c) | The VDP |
| [apu.c](apu.c) | The APU |
| [main.c](main.c) | The SDL frontend |
| [nuked-opm](nuked-opm) | Nuked-OPM by Nuke.YKT (LGPL 2.1 or later), unmodified |
