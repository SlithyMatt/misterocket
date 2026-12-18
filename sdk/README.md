# MiSTeRocket SDK

The SDK is for writing MiSTeRocket programs in ROCKET88 assembly. It has:
* [misterocket.inc](misterocket.inc): the hardware's registers and bits (see [docs/IO.md](../docs/IO.md));
* [sdk.inc](sdk.inc): startup, a memory map, pseudo-registers, the SDK's variables and macros;
* [sdk.asm](sdk.asm): a library of routines for interrupts, arithmetic, memory, text, input, video, sound, the data disk and Save RAM. A program gets only the routines it uses.

For C programs, see the separate [C API reference](C_API.md). Release bundles
also include the C headers and linkable library from r88-backends v1.0-beta.3,
and the Starfall example. The C compiler toolchains are distributed separately
in the [r88-backends release](https://github.com/SlithyMatt/r88-backends/releases/tag/v1.0-beta.3).

Programs are assembled with [r88asm](../rtl/rocket88/tools/r88asm) 1.1 or later, and run on a MiSTer or on the [emulator](../emu). The demos, which use the SDK, run on both.

## A First Program
[template.asm](template.asm) is a program to start from:
```
.include "sdk.inc"

main:                           ; the SDK's startup code calls main
	jsr text_init
	LDBC title
	jsr text_print
loop:
	jsr wait_frame
	jsr input_update
	...
	jmp loop

title:  .byte "Hello from the SDK", 0

.include "sdk.asm"              ; the library, at the end

.org SDK_RAM                    ; variables
x_pos:  .res 2
```
Build it with the SDK directory on the include path, then run it on the emulator:
```
rtl/rocket88/tools/r88asm/r88asm -I sdk -o game.R88 game.asm
emu/mremu game.R88
```
To run it on a MiSTer, copy `game.R88` to `games/MiSTeRocket` and load it from the OSD.

`sdk.inc` must come first, since it puts a jump to the startup code at $0000, where the core starts a program. `sdk.asm` goes after the program's code; each routine in it is in an `.ifused` block, so only the routines the program uses (and the ones they use) are assembled. `.org SDK_RAM` and `.res` place variables in RAM without taking space in the file.

## Names
Every label is global, in the program and the SDK alike. The SDK's routines and variables have the names in the reference below; its internal names start with `_`, so a program should avoid starting its own names that way.

A program's own label always wins: if a program defines a name that is also an SDK routine, the SDK's routine isn't assembled. So there is no clash with a routine the program doesn't use, and a program can replace one it wants to work differently (another `text_putc`, say), as long as the replacement takes the same arguments.

[examples/klondike](../examples/klondike), a solitaire game, uses most of the SDK. The demos in [demo](../demo) are larger examples too: [hello.asm](../demo/hello.asm) (text and input), [video.asm](../demo/video.asm) (layers, sprites and raster interrupts), [audio.asm](../demo/audio.asm) (FM, PSG and PCM), [system.asm](../demo/system.asm) (Save RAM, the NMI timer and the mouse) and [stream.asm](../demo/stream.asm) (the data disk and both DMA channels).

## Startup
The startup code:
1. sets the stack pointer to `SDK_STACK` ($FE00);
2. clears RAM from `SDK_RAM` ($E000) to $FFF9 by DMA: the program's variables, the stack and the SDK's workspace;
3. points the IRQ and NMI vectors at the SDK's dispatchers;
4. seeds `sdk_rand` from the hardware's RANDOM register;
5. enables the frame interrupt, and interrupts (`cli`);
6. calls `main`. If `main` returns, the CPU waits (`hlt`) with interrupts still running.

Everything else is as the core leaves it at the start of a program (see [docs/IO.md](../docs/IO.md)): the MMU shows the first 64 KB of SDRAM, layer 0 is an 8 bpp bitmap at VRAM 0, VRAM is clear, and the palette is the default.

## Memory Map
| CPU address | |
|---|---|
| $0000-$DFFF | The program (from the file), in slots 0-6 |
| $E000-$FDFF | RAM: the program's variables from `SDK_RAM` up, the stack from `SDK_STACK` down |
| $FE00-$FEFF | I/O registers |
| $FF00-$FF1F | Pseudo-registers R0-R15 |
| $FF20-$FFF9 | The SDK's variables (see [sdk.inc](sdk.inc)); they use up to $FFA0 so far |
| $FFFA-$FFFF | The CPU's vectors |

The SDK needs slot 7 to show its own page ($0007), as it does at reset; slots 0-6 are the program's to remap. The SDK also borrows one slot, its window (`SDK_WINDOW_SLOT`, 6 by default, at $C000), to reach the palette, the sprite table and Save RAM: a routine maps the page it needs there and puts the slot's page back before it returns. Interrupt handlers can do this too, since each saves the old page on the stack. A program can still use slot 6 itself; it just must not expect a routine to see memory through slot 6.

## Calling Convention
SDK routines are called with `jsr`. These rules are the ABI for code written by hand and, in time, by compilers.

**Arguments** go, in order, into the first of these that is free: A (for an 8-bit argument only), BC, DD, EE, then the pseudo-registers R0, R1, ... R7, one for each. An 8-bit argument in a 16-bit place uses its low byte (C, for BC). So `f(byte n, word p)` takes n in A and p in BC; `f(word p, word q, byte n)` takes p in BC, q in DD and n in A; `f(byte a, byte b)` takes a in A and b in C.

**Results:** an 8-bit result in A, 16 bits in BC, 32 bits in BC (bits 15-0) and DD (bits 31-16). A routine that can fail sets the carry flag for failure.

**Registers:** a routine may change A, B, C, DD, EE, the flags and R0-R7. It keeps SP and R8-R15 (and so the program can keep values there across calls). The pseudo-registers are 16-bit variables at fixed addresses, $FF00 + 2 × n, low byte first.

Arguments are put in place last to first when the macros that set them go through A: `SET8 R0, 5` changes A, so set R0 before loading A.

## Interrupts
The SDK's IRQ dispatcher saves DD, EE and R0-R7 (the CPU saves A, B, C and the flags), then handles each IRQ_STATUS source that is set and enabled, in bit order:
* the frame interrupt is acknowledged and counted in `frames`, and then its handler, if any, is called;
* raster, DMA and disk interrupts are acknowledged, then their handler is called;
* keyboard, PCM and FM interrupts stay set until their handler clears them at the source (by reading KBD_DATA, writing PCM_END, or the YM2151's register $14).

Install a handler with `irq_set` (or the `IRQ_SET` macro), which also enables the source:
```
	IRQ_SET IRQB_RASTER, on_raster     ; A = IRQB_..., BC = handler
	...
on_raster:                             ; a normal subroutine: ends with RTS
	...
	rts
```
`nmi_start` calls a handler every so many microseconds, from the NMI timer. Handlers can call SDK routines, as long as the main program isn't in the middle of the same kind of routine: the text, input, memory (DMA channel 0), video, sound, disk and Save RAM routines keep state or use shared hardware. The arithmetic routines are always safe. Set `SDK_IRQ_SAVE = 0` to save the time of copying R0-R7, if no handler uses them (or SDK routines).

## Settings
Define any of these before `.include "sdk.inc"` to change it.

| Setting | Default | |
|---|---|---|
| `SDK_STACK` | $FE00 | The top of the stack (the first push goes to `SDK_STACK - 1`) |
| `SDK_RAM` | $E000 | Where RAM starts. The startup code clears from here to $FFF9, so it must be above the program |
| `SDK_WINDOW_SLOT` | 6 | The slot the SDK borrows (0-6) |
| `SDK_IRQ_SAVE` | 1 | 1: the IRQ and NMI dispatchers save R0-R7 |
| `TEXT_LAYER` | 2 | The text layer (0-2) |
| `TEXT_MAP` | $1F000 | VRAM address of the text layer's tile map |
| `TEXT_FONT` | $1EC00 | VRAM address of the font (96 tiles, 768 bytes) |
| `TEXT_MAP_W`, `TEXT_MAP_H` | 64, 32 | The map's size in tiles: 32, 64 or 128 |
| `TEXT_COLS`, `TEXT_ROWS` | 40, 30 | The part of the map text uses. For 640×480, use 80 and 60 with a 128×64 map |

## Reference
Each file's header describes its routines in more detail.

### Startup and interrupts ([start.asm](start.asm))
| Routine | Arguments | |
|---|---|---|
| `irq_set` | A = IRQ_STATUS bit (`IRQB_FRAME`...`IRQB_DISK`), BC = handler or 0 | Installs a handler and enables the source; 0 disables it (the frame interrupt stays enabled) |
| `nmi_start` | BC = handler, DD = interval in µs (bits 15-0), A = bits 23-16 | Calls the handler from the NMI timer |
| `nmi_stop` | | Stops the NMI timer |
| `wait_frame` | | Waits for the next frame interrupt (the start of vertical blank) |
| `wait_frames` | A = frames | Waits for that many |

Variables: `frames` (16 bits, counted by the frame interrupt), `irq_handlers` (8 handlers, by bit), `nmi_handler`.

### Arithmetic ([math.asm](math.asm))
| Routine | Arguments | Result |
|---|---|---|
| `mul8` | A, C | BC = A × C |
| `mul16` | BC, DD | BC (bits 15-0), DD (bits 31-16) = BC × DD |
| `div8` | A, C | A = quotient, C = remainder; carry if C = 0 |
| `div16` | BC, DD | BC = quotient, DD = remainder; carry if DD = 0 |
| `sdk_rand` | | BC (and A = its low byte): a pseudo-random number (not `rand`, so as not to clash with the C library's) |
| `rand_below` | A = n | A: from 0 to n - 1 |

All unsigned.

### Memory ([mem.asm](mem.asm))
| Routine | Arguments | |
|---|---|---|
| `mem_copy` | BC = destination, DD = source, EE = length | Copies between CPU addresses; overlapping blocks are fine |
| `mem_fill` | BC = destination, A = value, DD = length | |
| `vram_write` | A = VRAM address bits 17-16, BC = bits 15-0, DD = source, EE = length | Copies into VRAM |
| `vram_fill` | A = VRAM address bits 17-16, BC = bits 15-0, DD = length, EE = value | |
| `phys_copy` | BC = destination page, DD = destination offset, EE = source page, R0 = source offset, R1 = length | Copies between any pages (see the page table in docs/IO.md) |
| `phys_fill` | BC = destination page, DD = destination offset, A = value, EE = length | |
| `dma_wait` | | Waits for DMA channel 0 |

They use DMA channel 0 and return when it is done, so they are fast: about 8 MB/s from SDRAM to VRAM. DMA channel 1 is the program's. A block given by CPU address can cross into the next slot only if the two slots show consecutive pages.

### Text ([text.asm](text.asm))
| Routine | Arguments | |
|---|---|---|
| `text_init` | | Sets up the text layer (font, a clear map, the layer on), palette entry 241 to white, and text color 15 |
| `text_clear` | | Clears the text and goes to the top left |
| `text_at` | A = column, C = row | Where the next character goes |
| `text_set_color` | A = palette offset 0-15 | Characters use palette entry offset × 16 + 1 |
| `text_putc` | A = character | 10 starts a new line |
| `text_print` | BC = string ending in 0 | |
| `text_dec16`, `text_dec8` | BC, or A | A number in decimal |
| `text_dec16w` | BC = number, A = width | In decimal, with spaces in front to fill the width |
| `text_hex16`, `text_hex8` | BC, or A | A number in hex |

Variables: `text_col`, `text_row`, `text_color`.

### Input ([input.asm](input.asm))
| Routine | Arguments | |
|---|---|---|
| `input_update` | | Reads the controllers, mouse and keyboard. Call it once a frame. |
| `key_get` | | A = the next key pressed: a character, a `KEY_` code (arrows, F1-F12, ...), or 0 for none |
| `key_held` | A = PS/2 scan code, C = 1 for an extended ($E0) key | A = 1 if the key is down |

Variables, as of the last `input_update`:
* `joy_held`, `joy_pressed`, `joy_released`: 12 bytes each, JOYn_L and JOYn_H for players 0-5. Pressed and released are the buttons that went down or up since the call before. Test them with the `JOY_` bits.
* `mouse_x`, `mouse_y`: the pointer, moved by the mouse and kept on the screen; `mouse_dx`, `mouse_dy`: the movement since the call before (signed, 16 bits), for a program that moves something of its own; `mouse_btn`, `mouse_pressed`; `mouse_wheel` (movement since the call before).
* `kbd_mods`: `KMOD_SHIFT`, `KMOD_CTRL`, `KMOD_ALT` held, and `KMOD_CAPS` (Caps Lock on).
* `key_presses`: counts every key press, of any key, including Shift and keys with no character (wrapping at 256).

`key_get` turns keys into characters for a US keyboard. `input_update` reads the keyboard itself, so a program that uses it shouldn't read KBD_DATA or enable the keyboard interrupt.

### Video ([video.asm](video.asm))
| Routine | Arguments | |
|---|---|---|
| `vid_hires` | A = 0 for 320×240, else 640×480 | From the next frame |
| `layer_on`, `layer_off` | A = layer | |
| `sprites_on`, `sprites_off` | | |
| `layer_set` | A = layer, BC → 15 bytes: CTRL, OPT, MAP (3), TILES (3), HSCROLL (2), VSCROLL (2), LSCROLL (3) | Sets all of a layer's registers |
| `layer_scroll` | A = layer, BC = horizontal, DD = vertical | |
| `pal_set` | A = index, BC → red, green, blue | |
| `pal_load` | A = first index, BC → red, green, blue for each, DD = count (1-256) | |
| `spr_set` | BC = sprite (0-511), DD = X, EE = Y, R0 = graphics address / 32, R1 = SPR_ATTR, R2 = SPR_PAL | |
| `spr_move` | BC = sprite, DD = X, EE = Y | |
| `spr_hide` | BC = sprite | |
| `spr_hide_all` | | |

### Sound ([sound.asm](sound.asm))
| Routine | Arguments | |
|---|---|---|
| `fm_write` | A = YM2151 register, C = value | Waits while the chip is busy, then writes |
| `fm_patch` | A = channel, BC → (register for channel 0, value) pairs, ending in 0 | Loads a voice |
| `fm_note` | A = channel, C = key code | Key off, key code, key on |
| `fm_off` | A = channel | Key off |
| `fm_kc` | A = MIDI note (13-108) | A = YM2151 key code |
| `psg_set` | A = voice, BC = frequency, DD = PSG_VOL, EE = waveform, R0 = pulse width | |
| `psg_freq` | A = voice, BC = frequency | |
| `psg_off` | A = voice | |
| `psg_note` | A = MIDI note | BC = PSG frequency |
| `pcm_play` | A = channel, BC → 14 bytes: start (3), length (3), loop point (3), pitch (2), left and right volume, PCM_REPEAT and PCM_16BIT | |
| `pcm_stop` | A = channel | |

### Data disk ([disk.asm](disk.asm))
| Routine | Arguments | |
|---|---|---|
| `disk_read` | A = blocks, BC = first block (bits 15-0), DD = bits 31-16, EE = first buffer block | Reads into the disk buffer and waits; carry if it failed |
| `disk_write` | The same | Writes the buffer's blocks to the file |
| `disk_wait` | | Waits for a command; carry if it failed |

### Save RAM ([save.asm](save.asm))
| Routine | Arguments | |
|---|---|---|
| `save_check` | BC → 4-byte signature | Carry clear if Save RAM starts with it |
| `save_format` | BC → 4-byte signature | Clears Save RAM and writes the signature |
| `save_read` | BC = destination, DD = Save RAM offset, EE = length | |
| `save_write` | BC = Save RAM offset, DD = source, EE = length | |

The core writes Save RAM to the program's save file by itself, half a second after the last change.

### Macros ([sdk.inc](sdk.inc))
| Macro | |
|---|---|
| `LDBC value`, `LDDD value`, `LDEE value` | Load a 16-bit constant (LDDD and LDEE keep BC) |
| `LDBC_M addr`, `STBC_M addr` | Load or store BC from a 16-bit variable |
| `SET8 addr, value`, `SET16`, `SET24` | Store a constant (uses A) |
| `MOV16 dst, src` | Copy a 16-bit variable (uses A) |
| `ADD16 addr, value`, `INC16 addr` | 16-bit arithmetic on a variable (uses A) |
| `PUSHBC`, `PULLBC`, `PUSHDD`, `PULLDD`, `PUSHEE`, `PULLEE` | |
| `MAP slot, page` | Map a page into a slot (uses A) |
| `WINDOW_OPEN page`, `WINDOW_OPEN_DD`, `WINDOW_CLOSE` | Borrow the SDK window, and give it back |
| `IRQ_SET bit, handler` | Install an interrupt handler |

## Tests
[tests/run.py](tests/run.py) assembles [tests/sdk_test.asm](tests/sdk_test.asm), which calls every routine, and runs it on the emulator with key presses, button presses, mouse movement and a data disk, checking the results it leaves in Save RAM, the disk file, the picture and the sound:
```
python3 sdk/tests/run.py
```
