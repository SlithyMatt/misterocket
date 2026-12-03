# misterocket
Original Rocket88-based gaming core for the MiSTer

MiSTeRocket is a bare-metal game console core for the MiSTer (DE10-Nano) built around the [ROCKET88](https://github.com/SlithyMatt/rocket88) 8-bit CPU. It has no boot ROM and no resident OS. Each program is loaded from the OSD into memory at a fixed address, execution begins at CPU address $0000, and the program brings its own kernel.

Planned hardware: 32 MB of banked SDRAM, a tile/sprite video processor with 240p and 480p modes, 16-voice PSG + 8-voice FM + 8-channel PCM stereo audio, DMA, up to 6 controllers plus keyboard and mouse, and save data backed by the SD card.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the draft design.

## Getting the Source
The ROCKET88 CPU is included as a git submodule in `rtl/rocket88`. Clone with:
```
git clone --recursive https://github.com/SlithyMatt/misterocket.git
```
or, in an existing clone, run `git submodule update --init`.

## Status
Phase 1 (bring-up) is implemented and passes simulation; it has not yet been built or run on hardware. The CPU, the 8-slot MMU over 32 MB SDRAM, the program loader, a 320×240 8 bpp bitmap with a 256-color palette, frame interrupts, 6 controllers and the keyboard all work. [docs/IO.md](docs/IO.md) is the programmer's reference for what exists now.

## Building
Open `MiSTeRocket.qpf` in Quartus Prime 17.0.x (the MiSTer standard) and compile. The output is `output_files/MiSTeRocket.rbf`, and after each successful compile [rbf_date.tcl](rbf_date.tcl) also copies it to `output_files/MiSTeRocket_YYYYMMDD.rbf`, the dated name MiSTer expects. Copy the dated file to `_Console` on the MiSTer's SD card, and put `.R88` programs in `games/MiSTeRocket`.

`sys/` is the MiSTer framework from [Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer) (commit d6324f2), unmodified.

## Writing Programs
Assemble with `r88asm` from the ROCKET88 repository (in `rtl/rocket88/tools/r88asm`; `make` builds it). Pass the hardware definitions first, and any library files such as the font after your program:
```
r88asm -o game.R88 sdk/misterocket.inc game.asm sdk/font8x8.asm
```
Start the program with `.org $0000`.

## Hello, World! Demo
[demo/hello.asm](demo/hello.asm) is a smoke test for a new build. It shows "Hello, World!" with its color cycling. Each new button press on any controller, or key press on the keyboard, changes the background color. A prebuilt `hello.R88` is attached to each [GitHub release](https://github.com/SlithyMatt/misterocket/releases); `.R88` binaries are not kept in the repository. To build it yourself, from the repository root:
```
r88asm -o demo/hello.R88 sdk/misterocket.inc demo/hello.asm sdk/font8x8.asm
```
or, in `sim`, run `make demo`.

To try it on a MiSTer:
1. Copy the dated core, such as `output_files/MiSTeRocket_20261130.rbf`, to `_Console` on the SD card.
2. Copy `hello.R88` (from a release, or built as above) to `games/MiSTeRocket`.
3. Load the core. The OSD opens by itself after about a second; choose **Load Program** and pick `hello.R88`.

Until a program is running, the core shows a test screen:
* a gradient from left to right: no program loaded, and the video output works;
* solid red: the SDRAM self-test failed (it runs once at power-on, before a program is loaded, and writes and reads back bytes across the whole 32 MB);
* a gradient from top to bottom: a program is loaded but the CPU has not started.

The user LED is on while the CPU runs a program.

## Bring-up Test
[demo/bringup.asm](demo/bringup.asm) checks the core one step at a time and shows how far it got as the color of the whole screen, without using the palette or VRAM. Build it with `r88asm -o demo/bringup.R88 sdk/misterocket.inc demo/bringup.asm` and load it like any program:

| Color | Meaning |
|---|---|
| red | the CPU runs and I/O writes work, but it stopped there |
| yellow | FAIL: a data read with an absolute address returned a wrong byte |
| orange | FAIL: a data read through BC returned a wrong byte |
| magenta | FAIL: a byte written to SDRAM read back wrong |
| blue | stuck: a subroutine call (stack in SDRAM) didn't return |
| cyan | stuck: frame interrupts don't arrive |
| green | PASS: everything above works |
| white | (after green) a controller button is down or a keyboard byte arrived |

## Debug Overlay
While bring-up is in progress, the core draws two lines of hex digits in the top-left corner, straight to the video output (not through the palette). Turn them off with **Debug info** in the OSD. From left to right, in 4-digit groups:

| Line | Group 1 | Group 2 | Group 3 | Group 4 |
|---|---|---|---|---|
| 1 | CPU address | last byte read (high), byte written (low) | CPU clock steps / 4096 (counts even before a program runs) | flags |
| 2 | program size (low 16 bits) | first 2 bytes the CPU read | next 2 bytes | SDRAM self-test errors (low 16 bits) |

The flag bits, from the top: power-on, booting, loaded, CPU running; SDRAM ready, self-test running, self-test done, self-test failed; downloading, download waiting, CPU read, CPU write; read from SDRAM, CPU out of reset, IRQ line (high = idle), boot vector.

## Simulation
With Icarus Verilog installed:
```
cd sim
make
```
This builds the assembler and runs both testbenches, which share [sim/harness.sv](sim/harness.sv): the core with a timing-checking SDRAM model, the MiSTer download interface, frame capture and a CPU timing monitor.
* `make core` runs [sim/tb_core.sv](sim/tb_core.sv), which runs [sim/test_prog.asm](sim/test_prog.asm) and checks memory mapping, readback, interrupts, input, every pixel of a frame (saved as `sim/frame.ppm`) and reset. It takes about a minute.
* `make hello` runs [sim/tb_hello.sv](sim/tb_hello.sv), which loads the assembled `hello.R88` and checks every pixel of its picture (saved as `sim/hello.ppm`), the color cycling, and the response to a button, a key press, a key release and an extended key. It takes several minutes.

* `make bringup` runs [sim/tb_bringup.sv](sim/tb_bringup.sv), which loads the bring-up test and checks that it reaches green, and that a button press shows white.
* `make top` runs [sim/tb_top.sv](sim/tb_top.sv), which runs the whole `emu` module from power-on with no program, and checks the picture at the video outputs and the SDRAM self-test. The framework's `hps_io` and `video_mixer` are replaced by simple stand-ins ([sim/top_stubs.sv](sim/top_stubs.sv)), and the PLL by [sim/pll_sim.v](sim/pll_sim.v). It has been run in ModelSim, not yet in Icarus Verilog.

`make core` and `make hello` also check that every CPU step is at least 8 clocks, that the CPU's inputs are stable for 3 clocks before each step (what the timing constraints in `MiSTeRocket.sdc` assume), and that the SDRAM protocol and timing are correct.
