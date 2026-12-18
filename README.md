# misterocket
Original Rocket88-based gaming core for the MiSTer

MiSTeRocket is a bare-metal game console core for the MiSTer (DE10-Nano) built around the [ROCKET88](https://github.com/SlithyMatt/rocket88) 8-bit CPU. It has no boot ROM and no resident OS. Each program is loaded from the OSD into memory at a fixed address, execution begins at CPU address $0000, and the program brings its own kernel.

The hardware: 32 MB of banked SDRAM, a tile/sprite video processor with 240p and 480p modes and 512 sprites, 16-voice PSG + 8-voice FM + 8-channel PCM stereo audio, two DMA channels, up to 6 controllers plus keyboard and mouse, save data backed by the SD card, a data file on the SD card for streaming, and an optional timer for NMI.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the design.

## Getting the Source
The ROCKET88 CPU is included as a git submodule in `rtl/rocket88`. Clone with:
```
git clone --recursive https://github.com/SlithyMatt/misterocket.git
```
or, in an existing clone, run `git submodule update --init`.

## Status
Phase 1 (bring-up) is complete and runs on hardware. The CPU, the 8-slot MMU over 32 MB SDRAM, the program loader, frame interrupts, 6 controllers and the keyboard all work. Phase 2 (video) is complete and runs on hardware: three tile/bitmap layers with scrolling and line scroll tables, 128 sprites, the 640×480 mode and the raster interrupt. Phase 3 (audio) is complete and runs on hardware: a 16-voice PSG, an 8-channel FM synthesizer (a YM2151, using [jt51](https://github.com/jotego/jt51)), 8 PCM channels that play samples from SDRAM, a mixer, and interrupts for the end of a sample and the FM timers. Phase 4 is complete and runs on hardware: DMA, 32 KB of Save RAM kept in a save file for each program (written back to the SD card by itself after every save), an NMI interval timer, and the mouse. Phase 5 is complete and runs on hardware: a second DMA channel, a sprite multiplexer (512 sprites, with SPR_BASE and SPR_COUNT choosing which are scanned for each line), and a data disk, a file chosen in the OSD with **Mount Data** that programs read and write in 512-byte blocks. [docs/IO.md](docs/IO.md) is the programmer's reference for what exists now. [docs/ROCKET88_Datasheet.pdf](docs/ROCKET88_Datasheet.pdf) is the CPU's: its instruction set and assembler, all of ROCKET88's docs in one PDF. The [SDK](sdk) for assembly programs and the [emulator](emu) are done too: the demos are built with the SDK, and run on hardware and in the emulator.

## Building
Open `MiSTeRocket.qpf` in Quartus Prime 17.0.x (the MiSTer standard) and compile. The output is `output_files/MiSTeRocket.rbf`, and after each successful compile [rbf_date.tcl](rbf_date.tcl) also copies it to `output_files/MiSTeRocket_YYYYMMDD.rbf`, the dated name MiSTer expects. The build meets timing with no critical warnings. Copy the dated file to `_Console` on the MiSTer's SD card, and put `.R88` programs in `games/MiSTeRocket`.

[GitHub Actions](.github/workflows/build.yml) compiles the core with the same Quartus version (and fails if it misses timing), builds and tests the emulator for Linux, macOS and Windows, and runs the `core`, `reload`, `p4`, `p5`, `vdp` and `apu` testbenches (see [Simulation](#simulation)). Pushing a `v*` tag publishes those builds as a [release](https://github.com/SlithyMatt/misterocket/releases).

`sys/` is the MiSTer framework from [Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer) (commit d6324f2), unmodified.

## Writing Programs
The [SDK](sdk) has everything for writing programs in assembly: the hardware definitions, startup code, and a library of routines for interrupts, arithmetic, memory, text, input, video, sound, the data disk and Save RAM. Start from [sdk/template.asm](sdk/template.asm), and see [sdk/README.md](sdk/README.md). All the demos except the bring-up test are built with it, and run on hardware and in the emulator.

For C, see the [C API reference](sdk/C_API.md) and the [r88-backends toolchains](https://github.com/SlithyMatt/r88-backends/releases/tag/v1.0-beta.4). The MiSTeRocket release bundle includes the beta 4 C SDK and Starfall example; the compilers are separate downloads.

Assemble with `r88asm` from the ROCKET88 repository (in `rtl/rocket88/tools/r88asm`; `make` builds it), with the SDK on the include path:
```
r88asm -I sdk -o game.R88 game.asm
```
A program that doesn't use the SDK can list the files instead: the hardware definitions first, then the program (starting with `.org $0000`), then any library files such as the font:
```
r88asm -o game.R88 sdk/misterocket.inc game.asm sdk/font8x8.asm
```

## Emulator
[emu](emu) has `mremu`, an emulator of the whole core for Linux, macOS and Windows, written in C with SDL2. Each [release](https://github.com/SlithyMatt/misterocket/releases) has it built for all three. To build it yourself, run `make` in `emu` (it needs SDL2), then run a program with `./mremu game.R88`. See [emu/README.md](emu/README.md) for its options, keys and accuracy.

## Klondike
[examples/klondike](examples/klondike) is Klondike solitaire, written as an example of the SDK: it plays with a controller, a mouse or a keyboard, in either video mode, with FM and PSG music, PCM sound effects, drop-down menus and a high score table in Save RAM. Build it with `r88asm -I sdk -o klondike.R88 examples/klondike/klondike.asm`, and see its [README](examples/klondike/README.md) for how to play.

## Demos
The demos below use the [SDK](sdk), so they also serve as examples of it.

## Hello, World! Demo
[demo/hello.asm](demo/hello.asm) is a smoke test for a new build. It shows "Hello, World!" with its color cycling. Each new button press on any controller, or key press on the keyboard, changes the background color. A prebuilt `hello.R88` is attached to each [GitHub release](https://github.com/SlithyMatt/misterocket/releases); `.R88` binaries are not kept in the repository. To build it yourself, from the repository root:
```
r88asm -I sdk -o demo/hello.R88 demo/hello.asm
```
or, in `sim`, run `make demo`.

To try it on a MiSTer:
1. Copy the dated core, such as `output_files/MiSTeRocket_20261205.rbf`, to `_Console` on the SD card.
2. Copy `hello.R88` (from a release, or built as above) to `games/MiSTeRocket`.
3. Load the core. The OSD opens by itself after about a second; choose **Load Program** and pick `hello.R88`.

Until a program is running, the core shows a test screen:
* a gradient from left to right: no program loaded, and the video output works;
* solid red: the SDRAM self-test failed (it runs once at power-on, before a program is loaded, and writes and reads back bytes across the whole 32 MB);
* a gradient from top to bottom: a program is loaded but the CPU has not started.

The user LED is on while the CPU runs a program.

## Video Demo
[demo/video.asm](demo/video.asm) shows off the phase 2 video hardware: a sunset with a sky gradient made by raster interrupts, far mountains and rippling water on a scrolling tile layer with a line scroll table, brick pillars on a faster layer of 16×16 tiles, a text layer, 32 bouncing ball sprites at every priority, and a rocket to fly with the D-pad. **A** (or **W** on the keyboard) turns the ripples on and off, and **Start** (or **H**) switches between 320×240 and 640×480. Build it with `r88asm -I sdk -o demo/video.R88 demo/video.asm` (or `make demo` in `sim`) and load it like `hello.R88`.

## Sound Demo
[demo/audio.asm](demo/audio.asm) shows off the phase 3 audio hardware. It makes two samples in SDRAM at startup (a snare drum and one cycle of a bass), then plays a looping tune: an FM organ playing the chords, a PSG pulse melody and a noise hi-hat, a PCM bass line and a PCM snare. **A** (or **1** on the keyboard) plays a snare on another PCM channel, **B** (or **2**) rings an FM bell, **X** (or **3**) fires a PSG laser, and **Y** (or **4**) stops and starts the music. Build it with `r88asm -I sdk -o demo/audio.R88 demo/audio.asm` (or `make demo` in `sim`) and load it like `hello.R88`.

## System Demo
[demo/system.asm](demo/system.asm) shows off phase 4. It counts how many times it has been started, and how many times you click (the left mouse button, or **A**), in Save RAM, so the counts carry on the next time you load it. It shows the seconds since it started, counted by the NMI timer, and a cursor that follows the mouse or the D-pad. DMA loads its font, clears the screen and draws the cursor. Build it with `r88asm -I sdk -o demo/system.R88 demo/system.asm` (or `make demo` in `sim`) and load it like `hello.R88`; its save file is `saves/MiSTeRocket/system.sav`.

## Streaming Demo
[demo/stream.asm](demo/stream.asm) shows off phase 5. It streams a picture from the data disk into the lower part of the screen, 2 KB at a time, while 448 snowflake sprites fall over it. DMA channel 0 copies each 4 blocks from the disk buffer to the bitmap, and DMA channel 1 copies the whole 512-entry sprite table from SDRAM every frame. **A** switches between scanning all 512 sprite entries and only the first 128, which leaves just the slowest, dimmest flakes. **B** switches the stream between paced (4 blocks a frame) and full speed, and the screen shows the speed in KB/s. It also counts how many times it has started, in the file.

It needs its own data file of at least 81 KB. A core can't create files, so make an empty one on a PC first, for example `fsutil file createnew stream.DAT 1048576` on Windows or `truncate -s 1M stream.DAT` on Linux or macOS. Copy it to `games/MiSTeRocket`, and choose it with **Mount Data** in the OSD (MiSTer mounts it again whenever the core starts). The first time, the demo asks to set the file up: **Start** writes its picture to the first 81 KB. Build the demo with `r88asm -I sdk -o demo/stream.R88 demo/stream.asm` (or `make demo` in `sim`) and load it like `hello.R88`.

## Picture Demo
[demo/picture.asm](demo/picture.asm) shows a full-screen picture at 320×240 in 256 colors, chosen from the 16.7 million the palette can hold: the most color the VDP can put on the screen (a 640×480 bitmap at 8 bpp would need 300 KB of VRAM, which has 256 KB). The picture's 75 KB is more than the CPU's 64 KB, so it's assembled at $10000, past the program, and DMA copies it from SDRAM into VRAM. Build it with `r88asm -I sdk -o demo/picture.R88 demo/picture.asm` (or `make demo` in `sim`) and load it like `hello.R88`. [tools/make_picture.py](tools/make_picture.py) makes its palette and pixels (`demo/picture.pal`, `demo/picture.pix`) from any image, from [demo/picture.png](demo/picture.png) by default; it needs Pillow.

## High-res Picture Demo
[demo/hires.asm](demo/hires.asm) shows a full-screen picture at 640×480 in 16 colors. Its 150 KB bitmap needs the 256 KB of VRAM of core version 3, and an older core shows a message instead. Build it with `r88asm -I sdk -o demo/hires.R88 demo/hires.asm` (or `make demo` in `sim`) and load it like `hello.R88`. `tools/make_picture.py --hires` makes its palette and pixels (`demo/hires.pal`, `demo/hires.pix`) from any image, from [demo/hires.png](demo/hires.png) by default. An image that is already 640×480 with at most 16 colors is used exactly as it is.

## Bring-up Test
[demo/bringup.asm](demo/bringup.asm) checks the core one step at a time and shows how far it got as the color of the whole screen, without using the palette or VRAM. Unlike the other demos, it doesn't use the SDK, so that it depends on as little of the core as possible. Build it with `r88asm -o demo/bringup.R88 sdk/misterocket.inc demo/bringup.asm` and load it like any program:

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

## Simulation
With Icarus Verilog installed:
```
cd sim
make
```
This builds the assembler and runs both testbenches, which share [sim/harness.sv](sim/harness.sv): the core with a timing-checking SDRAM model, the MiSTer download interface, frame capture and a CPU timing monitor.
* `make core` runs [sim/tb_core.sv](sim/tb_core.sv), which runs [sim/test_prog.asm](sim/test_prog.asm) and checks memory mapping, readback, interrupts, input, every pixel of a frame (saved as `sim/frame.ppm`) and reset. It takes about a minute.
* `make hello` runs [sim/tb_hello.sv](sim/tb_hello.sv), which loads the assembled `hello.R88` and checks every pixel of its picture (saved as `sim/hello.ppm`), the color cycling, and the response to a button, a key press, a key release and an extended key. It takes about 20 minutes, mostly simulating the YM2151.

* `make bringup` runs [sim/tb_bringup.sv](sim/tb_bringup.sv), which loads the bring-up test and checks that it reaches green, and that a button press shows white.
* `make top` runs [sim/tb_top.sv](sim/tb_top.sv), which runs the whole `emu` module from power-on with no program, and checks the picture at the video outputs and the SDRAM self-test. The framework's `hps_io` and `video_mixer` are replaced by simple stand-ins ([sim/top_stubs.sv](sim/top_stubs.sv)), and the PLL by [sim/pll_sim.v](sim/pll_sim.v). It has been run in ModelSim, not yet in Icarus Verilog.
* `make vdp` runs [sim/tb_vdp.sv](sim/tb_vdp.sv), which runs the VDP on its own with random VRAM, palette and sprite contents, and checks every pixel of frames in both video modes against a reference model: tile layers in each depth, tile size and map size, with scrolling and line scroll tables; bitmaps; sprites of each size, depth, flip and priority, including the 64-sprite limit; and the sprite overflow and collision flags. It has been run in ModelSim and in Icarus Verilog.
* `make video` runs [sim/tb_video.sv](sim/tb_video.sv), which loads the video demo and checks the sky gradient line by line in both modes (saving `sim/video.ppm` and `sim/video_hires.ppm`), that the rocket flies right while the D-pad is held, and that Start switches to 640×480 and back. It has been run in ModelSim and in Icarus Verilog (about 20 minutes).
* `make apu` runs [sim/tb_apu.sv](sim/tb_apu.sv), which runs the APU on its own with random register settings and samples, and checks every output sample against a reference model of the PSG, the PCM channels (with fetches answered after random delays) and the mixer; it also checks that the FM makes sound, its busy flag, and a timer interrupt. It has been run in ModelSim and in Icarus Verilog.
* `make p4` runs [sim/tb_p4.sv](sim/tb_p4.sv), which runs [sim/test_p4.asm](sim/test_p4.asm) and checks DMA (fills, copies between SDRAM, VRAM, the palette and Save RAM, column and reversed steps, the vblank start, the interrupt and stopping), Save RAM and its save file (loading, writing back after a save, keeping it over a restart, and clearing it with no file), the NMI timer's period and the mouse. It has been run in ModelSim and in Icarus Verilog.
* `make p5` runs [sim/tb_p5.sv](sim/tb_p5.sv), which runs [sim/test_p5.asm](sim/test_p5.asm) and checks both DMA channels running at once (between SDRAM, VRAM, Save RAM, the disk buffer and the 512-entry sprite table), the data disk (status and size, reads that wrap around the buffer, writes, the end of the file, a read-only file and the interrupt), and the picture with SPR_COUNT 128 and 512, SPR_BASE 256, and SPR_BASE switched part way down the screen. It has been run in ModelSim and in Icarus Verilog.
* `make system` runs [sim/tb_system.sv](sim/tb_system.sv), which loads the system demo with a save file and checks the counts in Save RAM and in the file, the cursor following the mouse and stopping at the screen's edges, and the NMI clock. It has been run in ModelSim and in Icarus Verilog (about 20 minutes).
* `make stream` runs [sim/tb_stream.sv](sim/tb_stream.sv), which loads the streaming demo and checks the snow (all three kinds of flake with 512 sprite entries scanned, only the dim ones with 128), setting up a blank data file (the signature, the start count and all 160 blocks of the picture), the picture streamed into the bitmap (saved as `sim/stream.ppm`), paced and full-speed streaming, and a second start counted in the file. It has been run in ModelSim and in Icarus Verilog (about 45 minutes).
* `make reload` runs [sim/tb_reload.sv](sim/tb_reload.sv), which loads a program that runs the NMI timer, then loads another over it, and checks that the second program takes no NMI (from the timer left running, or one the CPU saw while held in reset during the download). It has been run in ModelSim and in Icarus Verilog.
* `make audio` runs [sim/tb_audio.sv](sim/tb_audio.sv), which loads the sound demo, checks that each part of the tune plays and that each button does what it should, and saves the output as `sim/audio.raw` (16-bit little-endian stereo at 48828 Hz). It has been run in ModelSim and in Icarus Verilog (about 45 minutes).

`make core` and `make hello` also check that every CPU step is at least 8 clocks, that the CPU's inputs are stable for 3 clocks before each step (what the timing constraints in `MiSTeRocket.sdc` assume), and that the SDRAM protocol and timing are correct.
