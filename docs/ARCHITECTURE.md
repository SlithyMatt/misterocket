# MiSTeRocket Architecture

MiSTeRocket is an original game console core for the [MiSTer](https://github.com/MiSTer-devel) (DE10-Nano) built around the [ROCKET88](https://github.com/SlithyMatt/rocket88) CPU. Unlike the Rocket88 Computer reference system, it has **no boot ROM and no resident OS**. The user loads a program file from the OSD, the core copies it into memory at a fixed address, and the CPU starts running it there. Each program brings its own "kernel": interrupt handlers, drivers and any library code it needs.

The design aims to give an 8-bit CPU as much memory, video and sound as the DE10-Nano can provide. It does this through hardware that does the heavy lifting: banked memory, a tile/sprite video processor, DMA, and audio hardware that streams samples from memory.

---

## 1. Design Goals

1. **Bare metal, single program.** Nothing runs before the program, and nothing stays resident apart from it. The hardware state at entry is documented and deterministic.
2. **Gaming first.** Up to 6 game controllers, plus keyboard and mouse, a frame IRQ and a raster IRQ, sprites, scrolling, and a hardware mixer.
3. **Maximum resources.** The full 32 MB SDRAM is reachable through banking, and large program images load in one step.
4. **Deterministic timing.** The CPU speed is fixed, so a game runs the same on every MiSTer. Memory contention stalls the CPU predictably and never corrupts data.
5. **CRT and HDMI friendly.** The native modes work on a 15 kHz CRT through the analog I/O board, and the MiSTer scaler handles HDMI.
6. **Same ISA as upstream.** It uses the unmodified ROCKET88 instruction set, so `r88asm` and emulators of ROCKET88, such as the one in `emu`, work as they are.

---

## 2. Top-Level Block Diagram

```
                 ┌──────────────────────── emu (MiSTeRocket.sv) ────────────────────────┐
  hps_io ───────►│ ioctl (program load) ──► Loader ──┐                                  │
  (OSD, joy,     │ joystick/ps2/mouse ─────► Input   │                                  │
   kbd, mouse,   │ sd_* (save file)  ◄────► SaveCtl  │                                  │
   saves)        │                                   ▼                                  │
                 │  ROCKET88 ◄──► Bus/MMU ◄──► SDRAM arbiter ◄──► SDRAM (32 MB)         │
                 │   CPU          │   ▲              ▲   ▲                              │
                 │                │   │              │   │                              │
                 │                ▼   │              │   │                              │
                 │             I/O regs  DMA engine ─┘   │                              │
                 │                │      │               │                              │
                 │                ▼      ▼               │                              │
                 │              VDP (VRAM in BRAM) ──────┼──► VGA_R/G/B, HS, VS, DE     │
                 │              APU (PSG + FM + PCM) ────┘──► AUDIO_L/R                 │
                 └──────────────────────────────────────────────────────────────────────┘
```

Everything shown is in the `emu` module. The MiSTer `sys/` framework (from `Template_MiSTer`) handles HDMI scaling, the OSD, the analog output and the HPS link, and is used unmodified.

---

## 3. Clocks and CPU Speed

| Clock | Frequency | Used for |
|-------|-----------|----------|
| `clk_sys` | 100 MHz | Bus, MMU, VDP, APU, SDRAM controller |
| SDRAM clock | `clk_sys`, phase-shifted | SDRAM chip |
| CPU step enable | at most `clk_sys` / 8 = **12.5 MHz** | One ROCKET88 microcode step per enable |
| Pixel enable | `clk_sys` / 16 = 6.25 MHz (low-res), / 4 = 25 MHz (high-res) | Video timing |

ROCKET88 runs one microcode step per clock, and a typical instruction takes 2 cycles (4 steps). At 12.5 MHz that is about **3.1 million instructions per second**. Its 16-bit register pairs and DD/EE shadow registers make it roughly comparable to a 6502 at 8-10 MHz for game code.

**Wait states:** ROCKET88 has no READY pin, so the bus stalls the CPU by withholding its step enable. A step never starts until its memory access is complete. An SDRAM access starts as soon as the CPU's outputs have settled (2 clocks into the step), and the CPU takes the read data straight from the SDRAM controller's capture register. SDRAM reads therefore take 11 clocks, and reads of VRAM, the tables, Save RAM and the disk buffer take 9. All other steps take 8, including SDRAM writes, which are posted. An access that collides with a refresh waits up to 7 more clocks. The core's test program averages **11.8 MHz** in simulation.

**CPU interface:** the `Rocket88` module has a `clkEn` input and a split data bus (`dIn`/`dOut`). The core is clocked directly by `clk_sys`, and the bus asserts `clkEn` once per step, so there is no derived clock. The ISA and microcode are the same as the original ROCKET88's.

---

## 4. Memory

### 4.1 Physical Memory

| Region | Size | Technology | Notes |
|--------|------|-----------|-------|
| Main RAM | 32 MB | SDRAM | The program image is loaded at physical address 0. Everything after it is free RAM. 32 MB is the standard MiSTer module and also the cap: larger modules work, but only their first 32 MB is used. |
| VRAM | 256 KB | BRAM | Tiles, maps, bitmaps and sprite graphics. It is dual-ported, so the VDP never waits. |
| Sprite attribute table | 4 KB | BRAM | 512 sprites × 8 bytes |
| Palette | 1 KB | BRAM | 256 colors × RGB888, at a 4-byte stride |
| Save RAM | 32 KB | BRAM | Backed by a `.sav` file on the SD card through the MiSTer save mechanism |
| Data disk buffer | 16 KB | BRAM | 32 blocks of 512 bytes, moved to and from a data file on the SD card (section 9) |

Data too big for SDRAM is streamed from a data file on the SD card (section 9) rather than kept in the DE10-Nano's DDR3, so the DDR3 is not used.

### 4.2 CPU Address Space (64 KB)

The 64 KB CPU space is divided into **eight 8 KB slots**. Each slot has a 16-bit **page register** that selects which 8 KB physical page appears there.

| CPU address | Slot | Reset mapping |
|-------------|------|---------------|
| $0000-$1FFF | 0 | SDRAM page 0 (program bytes $0000-$1FFF) |
| $2000-$3FFF | 1 | SDRAM page 1 |
| $4000-$5FFF | 2 | SDRAM page 2 |
| $6000-$7FFF | 3 | SDRAM page 3 |
| $8000-$9FFF | 4 | SDRAM page 4 |
| $A000-$BFFF | 5 | SDRAM page 5 |
| $C000-$DFFF | 6 | SDRAM page 6 |
| $E000-$FFFF | 7 | SDRAM page 7, **with the I/O page at $FE00-$FEFF always on top** |

At reset the first 64 KB of the program image (except $FE00-$FEFF) is therefore mapped flat. A program up to about 63.5 KB never has to touch the banking registers.

Page number encoding:

| Page | Selects |
|------|---------|
| $0000-$0FFF | SDRAM, 8 KB pages (32 MB) |
| $8000-$801F | VRAM (32 × 8 KB) |
| $8100-$8103 | Save RAM (4 × 8 KB) |
| $8200 | Sprites 0-127 (1 KB) + palette (1 KB), mirrored to fill the 8 KB |
| $8201 | The whole sprite attribute table (4 KB), mirrored to fill the 8 KB |
| $8300-$8301 | Data disk buffer (2 × 8 KB) |
| others | Open bus: reads return $FF, writes are ignored |

Mapping VRAM straight into the CPU space lets programs update tiles and maps with ordinary `sta` instructions, with no data port. DMA (section 7) handles bulk transfers.

### 4.3 Boot and Program Entry

1. When the user selects a file in the OSD, the core holds the CPU in reset and streams the file into SDRAM, starting at physical address 0, through `ioctl_download`.
2. When the download finishes, the core resets the page registers, the I/O registers, the VDP, the APU and DMA to the documented defaults. VRAM is cleared to $00, the palette is reloaded, and Save RAM is loaded from the program's save file (section 9). **SDRAM beyond the image is not cleared:** clearing 32 MB would take seconds, so a program must initialize any RAM it uses.
3. The core releases reset. During the CPU's reset-vector fetch, the bus returns **$0000** in place of the bytes at $FFFE-$FFFF. **Execution always begins at CPU address $0000, which is the first byte of the file.**
4. The program sets up its own stack (`lds`) and writes its IRQ/NMI vectors to $FFFA-$FFFD. That is ordinary RAM in slot 7, so a small program has to write them, and a 64 KB image can simply contain them.

The OSD **Reset** option restarts the CPU at $0000 without reloading the file, so data the program changed stays changed. Loading the file again from the OSD gives a clean start.

### 4.4 Program File Format

The format is a raw binary with the extension `.R88`. Byte 0 of the file is loaded at physical SDRAM address 0, which is CPU address $0000 at reset. There is no header, so `r88asm` output with `.org $0000` loads directly. Larger games put their assets after the first 64 KB and reach them by banking, using the physical address of each asset (file offset = physical address).

The maximum image size is the full 32 MB of SDRAM; nothing is reserved. MiSTer downloads run at several MB/s, so even a large image loads in a few seconds.

---

## 5. Video (VDP)

The VDP is original hardware, with ideas taken from tile/sprite consoles and the Commander X16 VERA. It reads only BRAM, so the CPU and DMA never compete with the display for SDRAM.

### 5.1 Output Modes

| Mode | Active | Total | H freq | Notes |
|------|--------|-------|--------|-------|
| Low-res (default) | 320×240 | 400×262 | 15.6 kHz | Native 240p for CRTs; on HDMI, scaled to the height of the screen |
| High-res | 640×480 | 800×525 | 31.25 kHz | VGA 60 Hz; on HDMI, integer scaling by default (2× at 1080p); on analog output it needs a 31 kHz-capable display |

Programs select the mode with a register. The OSD offers the standard MiSTer options: aspect ratio and scandoubler/scanline filters (`VGA_SL`). **640x480 Scale** chooses how high-res is shown on HDMI with the Original aspect ratio: **Integer** (the default) is the largest whole multiple that fits the screen, with a border around it, and **Fit** fills the height of the screen. At 720p only 1× fits, so the picture is small there unless **Fit** is chosen.

### 5.2 Layers

Layers are drawn back to front: **backdrop color → Layer 0 → Layer 1 → Layer 2**, with sprites placed between layers by a per-sprite priority.

- **Layers 0-2: tile or bitmap layers**, each configured independently:
  - Tile mode: 8×8 or 16×16 tiles in 1/2/4/8 bpp, with map sizes from 32×32 to 128×128. Each map entry is 16 bits: a 10-bit tile index, H/V flip and a 4-bit palette offset. (A per-tile priority bit would make 17 bits; the per-sprite priority covers its main use.)
  - Bitmap mode: as wide as the screen (320 or 640 pixels), 1/2/4/8 bpp, at any VRAM address that is a multiple of 4.
  - Independent X/Y scroll for each tile layer.
- **Per-line effects:** an optional line-scroll table in VRAM gives each layer an X scroll for every scanline (parallax, wobble). A raster IRQ at any line handles everything else.
- **Budget check:** a 320×240 8 bpp bitmap is 75 KB, so 256 KB of VRAM holds three of them, or two (for double buffering) with room for tiles. A 640×480 bitmap takes 150 KB at 4 bpp (16 colors). At 8 bpp it would take 300 KB, which does not fit.

### 5.3 Sprites

- 512 sprites, each 8/16/32/64 pixels wide and high, in 4 or 8 bpp, with H/V flip, a palette offset and a priority (behind L0 / between L0-L1 / between L1-L2 / in front).
- **Sprite multiplexer:** for each line the VDP scans SPR_COUNT table entries from entry SPR_BASE (128 from 0 at reset). With all 512 scanned, a program places sprites anywhere with no interrupts; with fewer, a raster interrupt can switch SPR_BASE to another set of sprites for the lines below. The scan takes one clock per entry and runs while the layers are drawn.
- Up to 64 sprites per scanline. Sprites are drawn in the line time the layers leave: in high-res with three layers, about 50 8×8 sprites or 500 pixels of larger sprites; low-res has more than twice that. Overflow and collision status bits are provided.
- The VDP draws each line into a line buffer during the line before it (layers, then sprites, at one pixel per clock), and merges the layer and sprite buffers by priority as the line is shown. [docs/IO.md](IO.md) has the register-level details.

### 5.4 Palette

256 entries of 24-bit RGB, which can be written at any time. 4 bpp graphics use the palette offset to choose one of 16 sub-palettes.

### 5.5 Video Interrupts and Status

- Frame IRQ at the start of vertical blank.
- Raster IRQ at a programmable line.
- Readable current line and a VBlank flag.

---

## 6. Audio (APU)

All sources are mixed into **16-bit stereo** at 48828 Hz (`clk_sys` / 2048) and fed to `AUDIO_L/R`. The `sys` framework handles filtering and HDMI/analog output.

| Source | Voices | Description |
|--------|--------|-------------|
| **PSG** | 16 | Pulse (with a width), saw, triangle and noise. 16-bit frequency, 6-bit volume, L/R enable. A superset of the Rocket88 Computer's 4-voice generator, with the same waveforms and frequency scale. |
| **FM** | 8 | YM2151-compatible 4-operator FM, using jotego's [jt51](https://github.com/jotego/jt51) (GPL-3.0, so its license is compatible). Programs access it through the usual address/data register pair, so existing YM2151 knowledge and tools carry over. |
| **PCM** | 8 | Streams samples straight from SDRAM: 8- or 16-bit signed. Each channel has a 24-bit start, length and loop point, a 4.12 pitch step (up to 16 times the output rate), and an 8-bit L and R volume. It raises an IRQ each time a sample reaches its end, so a looping channel can stream through a double buffer. Samples are not interpolated. |

A master mixer has a volume for each source group, and saturates the sum. Each PCM channel fetches one sample per output sample: at most 8 SDRAM reads in each 2048-clock period, taking the controller whenever the CPU is not starting an access. The CPU never holds the controller for long, so the fetches always finish well within their period and cannot drop out; a CPU access now and then waits up to 7 clocks for one.

---

## 7. DMA Engine

Two identical DMA channels move data between physical address spaces (SDRAM ↔ VRAM, sprite table, palette, Save RAM, the data disk buffer), so one can stream data while the other serves the game. Each supports:
- copy, with a source and destination increment (for column writes into tile maps);
- fill, with a constant byte;
- a start-on-VBlank option.

It runs in the background, so the CPU keeps running. A completion IRQ and a busy flag are provided, and a transfer can be stopped. Addresses are written as page and offset, matching the MMU's page numbering; together they form a 29-bit address, so a transfer runs on across page boundaries. Steps are signed 16-bit.

DMA reaches VRAM, the VDP tables, Save RAM and the disk buffer through the same port as the CPU, on any clock the CPU isn't using it, so those transfers never slow the CPU. It takes the SDRAM controller like the PCM fetches do, after them, whenever the CPU isn't starting an access; while it moves SDRAM data, the CPU's SDRAM accesses often wait for one of its accesses to end. When both channels want the same memory they take turns, one access each.

---

## 8. Input

| Device | Source | Registers |
|--------|--------|-----------|
| Controllers 1-6 | `joystick_0`-`joystick_5` | A 16-bit button state for each player (D-pad + 12 buttons, named in the OSD `J1,...` string) and a signed 8-bit X/Y for each analog stick |
| Keyboard | `ps2_key` | A 16-entry FIFO of raw set 2 scan codes, as on the Rocket88 Computer, plus an IRQ |
| Mouse | `ps2_mouse` | Accumulated signed 16-bit X/Y movements (taken when read; Y counts down the screen), wheel and buttons |

---

## 9. Save Data

Saving works like a cartridge's battery-backed RAM, written through to the SD card:

- Each program has its own save file, `saves/MiSTeRocket/<program name>.sav` on the SD card. MiSTer mounts it as SD image 0 when the program is loaded (the `FS1` entry in the OSD string), and creates it when it is first written.
- After a download, the core loads the save file into Save RAM before releasing the CPU, so a program sees its saved data from its first instruction. With no save file, Save RAM starts cleared to $00.
- Programs see Save RAM as ordinary banked memory (pages $8100-$8103), and DMA can reach it too.
- Every save reaches the SD card without the user doing anything: once Save RAM has been written and then left alone for half a second, the core writes all 32 KB back to the file (64 blocks of 512 bytes). The half second lets a program's whole save routine finish first, so one save is one write-back. Writes during a write-back start another one. The disk LED shows the write.
- A restart keeps Save RAM. Loading another program drops a write-back that hasn't happened yet, since MiSTer then mounts the new program's file.

**Data disk:** for data larger than SDRAM, or a save format of its own, a program reads and writes a data file in 512-byte blocks. The user chooses the file with the OSD's **Mount Data** (the `SC1` entry: SD image 1), and MiSTer remembers it and mounts it again whenever the core starts. Blocks move through a 16 KB buffer (pages $8300-$8301) that the CPU and DMA reach like other memory, and a command can stream through it, the buffer block wrapping around. MiSTer gives a core block access to a mounted file only, not files by name or folders, so a game's data is one file, which must already exist at its full size.

---

## 10. I/O Page Map ($FE00-$FEFF)

These are the register blocks. [IO.md](IO.md) documents every register, bit by bit.

| Range | Block |
|-------|-------|
| $FE00-$FE0F | MMU: 8 × 16-bit slot page registers |
| $FE10-$FE1F | System: core ID/version, IRQ status/enable, NMI timer, frame counter, random-number source |
| $FE20-$FE3F | DMA channel 0 |
| $FE40-$FE7F | VDP: mode, layer configs, scrolls, raster line, status |
| $FE80-$FE9F | APU: PSG and PCM use indexed register access (voice select + data); FM uses the jt51 address/data pair |
| $FEA0-$FEBF | DMA channel 1 |
| $FEC0-$FEDF | Input: controllers, analog, keyboard FIFO, mouse |
| $FEE0-$FEEF | Data disk |
| $FEF0-$FEFF | Not used by the core, which reads 0 here. mremu's `--semihost` uses $FEF0-$FEF7 for test programs (emu/README.md). |

**Interrupts:** IRQ is the OR of the enabled sources (frame, raster, each DMA channel done, data disk command done, PCM end, FM timer, keyboard). NMI comes only from an optional programmable timer: a program sets an interval and starts it, and the timer then raises NMI each time the interval elapses. The timer is stopped after reset, so a program that never starts it never sees an NMI.

---

## 11. Repository Layout

```
misterocket/
├── MiSTeRocket.sv          emu top level (CONF_STR, hps_io, PLL, glue)
├── MiSTeRocket.qpf/.qsf    Quartus project (Quartus Prime Lite 17.0.x, the MiSTer standard)
├── files.qip
├── sys/                    MiSTer framework, copied unmodified from Template_MiSTer
├── rtl/
│   ├── rocket88/           CPU (git submodule of SlithyMatt/rocket88)
│   ├── mr_core.sv          CPU bus, MMU, loader, boot, system registers
│   ├── mr_sdram.sv         SDRAM controller
│   ├── mr_vdp.sv           Video
│   ├── mr_input.sv         Controllers, keyboard and mouse
│   ├── mr_apu.sv           Audio: PSG, PCM, mixer, and the jt51 interface
│   ├── jt51/               YM2151 (git submodule of jotego/jt51)
│   ├── mr_dma.sv           DMA (one channel; the core has two)
│   ├── mr_save.sv          Save RAM and its save file
│   ├── mr_disk.sv          The data disk and its buffer
│   └── mr_tdpram.sv        Dual-port RAM
├── sim/                    Icarus testbenches, shared harness and an SDRAM model
├── sdk/                    The SDK: definitions (misterocket.inc), startup, the library, the 8x8 font
├── emu/                    mremu, an emulator of the whole core (C and SDL2)
├── demo/                   Demos and the bring-up test (sources; the .R88 files are in each release)
├── tools/                  Generators (the font, the demo pictures, the PDF docs) and the release packaging
├── docs/                   This document and IO.md
└── output_files/           Quartus output: the .rbf files (not kept in git)
```

---

## 12. Development History

The core was built in phases, and all of it runs on hardware:

1. **Bring-up:** the CPU with the MMU over SDRAM, the program loader, the I/O page, a 320×240 bitmap layer, the frame IRQ, and the controllers and keyboard.
2. **VDP:** tile layers, scrolling, sprites, the palette, the raster IRQ and the high-res mode.
3. **APU:** PSG, PCM streaming, jt51 FM and the mixer.
4. **DMA and Save RAM,** plus the NMI timer and the mouse.
5. **More hardware:** the second DMA channel, the sprite multiplexer (512 sprites), and the data disk for streaming large files.
6. **SDK and emulator:** the [SDK](../sdk) gives assembly programs startup code, a calling convention and a library (interrupts, arithmetic, memory, text, input, video, sound, the data disk and Save RAM), with `r88asm` extended for it (`.include`, conditional assembly, `.ifused`). [mremu](../emu) emulates the whole core on a PC.
7. **C:** GCC and Clang compile C for MiSTeRocket, following the SDK's calling convention, and the SDK can be called from C (see the [C API reference](../sdk/C_API.md)). The compilers are in the [r88-backends](https://github.com/SlithyMatt/r88-backends) repository.

---

## 13. Decisions

| Topic | Decision |
|-------|----------|
| CPU speed | Fixed, with no OSD speed option. At most 12.5 MHz, with SDRAM wait states (see section 3). |
| Resolutions | 320×240 (15 kHz) and 640×480 (31 kHz), selected by the program |
| FM | YM2151-compatible, using jt51 (a git submodule), at 3.579545 MHz |
| PCM | 8- and 16-bit samples, no interpolation, 4.12 pitch. ADPCM was dropped: samples in 32 MB of SDRAM need no compression. |
| Program files | `.R88`, raw binary, loaded at physical address 0 and entered at $0000 |
| CPU interface | `clkEn` + split data bus, changed in the rocket88 repo itself |
| SDRAM | 32 MB, the standard module, and capped there: larger modules work, but only their first 32 MB is used |
| NMI | Driven only by an optional programmable interval timer, which is stopped after reset |
| Saving | A `.sav` per program, loaded with it, and written back automatically half a second after each burst of writes to Save RAM; no OSD options |
| VRAM | 256 KB. 512 KB would need more block RAM than the FPGA has. |
| Save RAM | 32 KB, to leave block RAM for other uses |
| Bulk data | Streamed from a data file on the SD card (the data disk), not kept in DDR3 |
| Data disk | One file per session, chosen in the OSD and remembered by MiSTer; block access only, since MiSTer gives cores no file names or folders |
| Sprites | 512 in the table; SPR_BASE and SPR_COUNT choose which are scanned for each line, 0 and 128 at reset which scans sprites 0-127, the ones page $8200 shows |
| Calling convention | Arguments in A (8-bit), BC, DD, EE, then pseudo-registers R0-R7 at $FF00; results in A or BC (and DD); R8-R15 kept by the callee. Chosen so that compiled code can call the SDK (see [sdk/README.md](../sdk/README.md)). |
| SDK packaging | Source included with `.include`; each library routine is in an `.ifused` block, so a program gets only what it uses, and its own label replaces a library routine of the same name |
| Emulator | C99 and SDL2, built with gcc like `r88asm`; the YM2151 is Nuked-OPM, which is cycle-accurate like jt51 |
