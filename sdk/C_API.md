# MiSTeRocket SDK for C: API Reference

The MiSTeRocket SDK is a library of routines for MiSTeRocket programs: interrupts, arithmetic, memory and DMA, text, input, video, sound, the data disk and Save RAM. It was written for assembly programs. This document covers calling it from C, compiled with either Rocket88 compiler, `r88-elf-gcc` or `clang --target=r88`.

This reference is based on the C SDK in [r88-backends v1.0-beta.2](https://github.com/SlithyMatt/r88-backends/releases/tag/v1.0-beta.2), which is included in MiSTeRocket release bundles. The compiler toolchains are separate downloads. The bundled copy includes headers, `libmisterocket.a`, source to rebuild it, and the Starfall example.

For what the hardware does, see [IO.md](../docs/IO.md) for the registers, [ARCHITECTURE.md](../docs/ARCHITECTURE.md) for the system, and the [SDK's README](README.md) for the library as assembly programs see it.

## Contents
- [A first program](#a-first-program)
- [Building and running](#building-and-running)
- [The headers](#the-headers)
- [What a C program starts with](#what-a-c-program-starts-with)
- [Memory map](#memory-map)
- [The C library](#the-c-library)
- [Interrupts](#interrupts)
- Reference: [Startup and interrupts](#startup-and-interrupts), [Arithmetic](#arithmetic), [Memory](#memory), [Text](#text), [Input](#input), [Video](#video), [Sound](#sound), [Data disk](#data-disk), [Save RAM](#save-ram)
- [Workspace variables](#workspace-variables)
- [Constants](#constants)
- [Settings](#settings)
- [Calling convention](#calling-convention)

## A first program
```c
#include <misterocket/sdk.h>

int main(void)
{
    text_init();
    text_print("Hello from C");
    for (;;) {
        wait_frame();
        input_update();
        if (joy_pressed[0] & JOY_A)     /* player 0 pressed A */
            text_putc('!');
    }
}
```
`examples/hello.c` in the toolchain's source repository, [r88-backends](https://github.com/SlithyMatt/r88-backends), is a larger example: a C port of the MiSTeRocket hello demo, with color cycling on the frame interrupt, the palette, and input from the controllers and keyboard.

## Building and running
Either compiler builds a MiSTeRocket program by default (`-mboard=misterocket`), and links the C library, the SDK and the runtime without being asked:
```
r88-elf-gcc -O2 -o game.elf game.c
clang --target=r88 -O2 -o game.elf game.c
r88-elf-objcopy -O binary game.elf game.R88
```
Run `game.R88` in the emulator, `mremu game.R88`, or copy it to `games/MiSTeRocket` on the MiSTer's SD card and load it from the OSD.

The toolchains include the SDK. To use the copy in the MiSTeRocket bundle instead, add `-Isdk/c/include -Lsdk/c/lib` when building from the bundle root. Starfall is in `demos/starfall/`.

`-Os` gives the smallest code, and `-O2` the fastest. Both compilers define `__MISTEROCKET__` for this board.

**Larger programs.** A program that doesn't fit in the flat layout's 56 KB is spread over code banks by the linker, with nothing more to do. `__attribute__((fixed))` keeps a function in the main bank, which is faster to call from anywhere, and `__attribute__((bank(N)))` puts one in code bank N. Calls between banks cost about 190 cycles more than an ordinary call.

**Far data.** Data declared `__far` is placed beyond the first 64 KB of SDRAM and reached through 32-bit pointers, for tables, graphics and sound that don't need to be in the CPU's address space all the time:
```c
const __far uint8_t level_map[40000] = { ... };
uint8_t tile = level_map[i];        /* maps the page in and out for each access */
```
Each access maps a page into slot 6 and puts it back. To move far data in bulk (into VRAM, say), `phys_copy` is much faster: a far address `a` is in page `a >> 13`, at offset `a & 0x1FFF`.

For a sequential byte loop, `<misterocket/far_iter.h>` provides an opt-in iterator that maps the starting page once and remaps only at 8 KB boundaries:
```c
r88_far_iter_t it;
uint32_t sum = 0;
r88_far_iter_begin(&it, (uint32_t)level_map);
for (uint16_t i = 0; i < 40000; ++i)
    sum += r88_far_iter_read8(&it);
r88_far_iter_end(&it);
```
`r88_far_iter_write8` stores and advances in the same way. Always pair begin and end; do not let other code remap slot 6 while an iterator is active. Nested iterators and ordinary far-access helpers are safe when properly nested, because they restore the page they found.

## The headers
| Header | |
|---|---|
| `<misterocket/sdk.h>` | The SDK's routines. Includes the other two. |
| `<misterocket/sdk_defs.h>` | The SDK's constants (`IRQB_`, `KEY_`, `KMOD_`), its settings, and its workspace variables (`frames`, `joy_pressed`...). |
| `<misterocket/io.h>` | The hardware's registers and bits, with `MR_IO8(addr)` and `MR_IO16(addr)` to read and write them. |
| `<misterocket/far_iter.h>` | The opt-in sequential byte iterator for `__far` data. |

`io.h` and `sdk_defs.h` are generated from the SDK's own `misterocket.inc` and `sdk.inc`, so the names and values are the same as in assembly. Reaching a register directly:
```c
#include <misterocket/io.h>

MR_IO8(VID_CTRL) |= 1;                  /* layer 0 on */
uint8_t r = MR_IO8(RANDOM);
```

## What a C program starts with
Before `main`, the C startup code:
1. sets the stack pointer to `$FE00` and clears `.bss` (variables without an initial value);
2. copies initialized variables from a pristine copy of the program image beyond the first 64 KB, so the OSD's Reset starts the program cleanly without reloading the file;
3. clears the SDK's workspace, points the IRQ and NMI vectors at the SDK's dispatchers, seeds `sdk_rand` from the hardware, turns on the frame interrupt, and enables interrupts;
4. runs constructors (`__attribute__((constructor))`), then calls `main`.

If `main` returns, `exit` runs `atexit` handlers and destructors, then halts the CPU with interrupts still running, as an assembly program does.

Everything else is as the core leaves it at the start of a program: the MMU shows the first 64 KB of SDRAM, layer 0 is an 8 bpp bitmap at VRAM 0, VRAM is clear, and the palette is the default.

## Memory map
| CPU address | |
|---|---|
| `$0000-$DFFF` | The program image: code, constants and initialized variables, then the heap (`malloc`), up to `$C000` |
| `$E000-$FDFF` | Variables without an initial value (`.bss`), and the stack, from `$FE00` down |
| `$FE00-$FEFF` | I/O registers |
| `$FF00-$FF1F` | The pseudo-registers R0-R15, which compiled code uses as registers |
| `$FF20-$FFF9` | The SDK's workspace (see [Workspace variables](#workspace-variables)) |
| `$FFFA-$FFFF` | The CPU's vectors |

In a banked program, code banks are mapped into slot 5 (`$A000-$BFFF`) as they are called, and the heap ends at `$A000`.

**Slots.** The SDK borrows slot 6 (`$C000-$DFFF`), its window, to reach the palette, sprite table and Save RAM, and `__far` accesses use it too. Each puts the slot's page back afterwards, so a program can map slot 6 itself, as long as it doesn't expect an SDK routine to see memory there. Slot 7 must keep showing page 7, which holds the stack, the workspace and the vectors.

## The C library
The C library is picolibc. Output to `stdout` and `stderr` (`printf`, `puts`, `putchar`...) goes to the text layer through `text_putc`, which sets the layer up with `text_init` the first time, unless the program has turned the text layer on itself. In the emulator with `--semihost`, it goes to the terminal too. Input from `stdin` comes from the emulator's `--semihost` input only; read the keyboard with `key_get`.

`printf` and `scanf` handle integers only. For floating point, compile and link with `-DPICOLIBC_FLOAT_PRINTF_SCANF` (`float`; pass values through `printf_float(x)`) or `-DPICOLIBC_DOUBLE_PRINTF_SCANF`; those versions are 25-50 KB.

`float` and `double` work, in software, so they are much slower than integers. `int` is 16 bits, `long` 32 and `long long` 64. Arithmetic on 8- and 16-bit values is fastest: use `uint8_t` where a value fits.

The library's random numbers, `rand`, and the SDK's, `sdk_rand`, are separate.

## Interrupts
Interrupt handlers are ordinary C functions, `void handler(void)`:
```c
static volatile uint8_t split;

static void on_raster(void)             /* at line 100: scroll the rest */
{
    MR_IO16(L0_HSCROLL) = split;
}
...
    MR_IO16(VID_IRQ_LINE) = 100;
    irq_set(IRQB_RASTER, on_raster);    /* installs it and enables the interrupt */
```
The SDK's IRQ dispatcher saves what the handler might change, then handles each source that is set and enabled, in bit order:
- the frame interrupt is acknowledged and counted in `frames`, then its handler, if any, is called;
- raster, DMA and disk interrupts are acknowledged, then their handler is called;
- keyboard, PCM and FM interrupts stay set until their handler clears them at the source: by reading `KBD_DATA`, writing `PCM_END`, or writing the YM2151's register `$14`.

A variable that a handler changes and the main program reads should be `volatile`, as `frames` is.

Handlers can call SDK routines, as long as the main program isn't in the middle of the same kind of routine: the text, input, memory, video, sound, disk and Save RAM routines keep state or use shared hardware. The arithmetic routines are always safe, and so is reaching registers directly. Keep `SDK_IRQ_SAVE` at 1 (the default) for C handlers: compiled code uses R0-R7.

## Reference
Each routine is listed with its prototype from `<misterocket/sdk.h>`. All the numbers are unsigned unless stated.

### Startup and interrupts
| | |
|---|---|
| `void irq_set(uint8_t bit, sdk_handler_t handler)` | Installs `handler` for the interrupt with IRQ_STATUS bit number `bit` (`IRQB_FRAME`...`IRQB_DISK`) and enables it. A null `handler` removes it and disables the interrupt, except the frame interrupt, which the SDK keeps for counting frames. |
| `void nmi_start(sdk_handler_t handler, uint16_t interval_low, uint8_t interval_high)` | Calls `handler` from the NMI timer every `interval_high << 16 \| interval_low` microseconds. |
| `void nmi_start_us(sdk_handler_t handler, uint32_t us)` | The same, with the interval as one number, up to 16,777,215 µs. |
| `void nmi_stop(void)` | Stops the NMI timer. |
| `void wait_frame(void)` | Waits for the next frame interrupt: the start of vertical blank, the time to change video registers, the palette and sprites without tearing. |
| `void wait_frames(uint8_t frames)` | Waits for that many frame interrupts. |

`sdk_handler_t` is `void (*)(void)`.

### Arithmetic
The compilers do multiplication and division themselves; these are the SDK's routines, for code that wants their exact behavior.

| | |
|---|---|
| `uint16_t mul8(uint8_t a, uint8_t b)` | `a × b`. |
| `uint32_t mul16(uint16_t a, uint16_t b)` | `a × b`. |
| `div8_t div8_qr(uint8_t n, uint8_t d)` | `n / d` in `.quot` and `n % d` in `.rem`. |
| `div16_t div16(uint16_t n, uint16_t d)` | `n / d` in `.quot` and `n % d` in `.rem`. |
| `uint16_t sdk_rand(void)` | A pseudo-random number, from a generator the startup code seeds from the hardware. |
| `uint8_t rand_below(uint8_t n)` | A pseudo-random number from 0 to `n - 1`. |

With a divisor of 0, `div8_qr` and `div16` give `quot = n` and `rem = 0`.

### Memory
These use DMA channel 0 and return when it is done, so they are fast: about 8 MB/s from SDRAM to VRAM. DMA channel 1 is the program's own. A block given by CPU address can cross into the next slot only if the two slots show consecutive pages.

| | |
|---|---|
| `void mem_copy(void *dst, const void *src, uint16_t len)` | Copies `len` bytes between CPU addresses. Overlapping blocks are fine. |
| `void mem_fill(void *dst, uint8_t value, uint16_t len)` | Fills `len` bytes with `value`. |
| `void vram_write(uint8_t addr_bit16, uint16_t addr, const void *src, uint16_t len)` | Copies `len` bytes into VRAM at the 17-bit address `addr_bit16 << 16 \| addr`. |
| `void vram_write_at(uint32_t vram, const void *src, uint16_t len)` | The same, with the VRAM address as one number. |
| `void vram_fill(uint8_t addr_bit16, uint16_t addr, uint16_t len, uint8_t value)` | Fills `len` bytes of VRAM with `value`. |
| `void vram_fill_at(uint32_t vram, uint16_t len, uint8_t value)` | The same, with the VRAM address as one number. |
| `void phys_copy(uint16_t dst_page, uint16_t dst_offset, uint16_t src_page, uint16_t src_offset, uint16_t len)` | Copies `len` bytes between any two pages (SDRAM, VRAM, Save RAM, the VDP's tables, the disk buffer: see `PAGE_` in `io.h`), at offsets within them. |
| `void phys_fill(uint16_t page, uint16_t offset, uint8_t value, uint16_t len)` | Fills `len` bytes of any page with `value`. |
| `void dma_wait(void)` | Waits for DMA channel 0. |

### Text
The text layer is a tile layer with an 8×8 font: 40 columns and 30 rows at 320×240.

| | |
|---|---|
| `void text_init(void)` | Sets up the text layer: loads the font, clears the map, turns the layer on, sets palette entry 241 to white and the text color to 15. |
| `void text_clear(void)` | Clears the text and goes to the top left. |
| `void text_at(uint8_t col, uint8_t row)` | Where the next character goes. |
| `void text_set_color(uint8_t palette_offset)` | The color of the next characters: 0-15. Characters use palette entry `palette_offset × 16 + 1`. |
| `void text_putc(char c)` | Writes a character; `'\n'` starts a new line. |
| `void text_print(const char *s)` | Writes a string. |
| `void text_dec16(uint16_t n)`, `void text_dec8(uint8_t n)` | Writes a number in decimal. |
| `void text_dec16w(uint16_t n, uint8_t width)` | In decimal, with spaces in front to fill `width` characters. |
| `void text_hex16(uint16_t n)`, `void text_hex8(uint8_t n)` | Writes a number in hexadecimal: 4 or 2 digits. |

Variables: `text_col`, `text_row` (where the next character goes) and `text_color`.

### Input
| | |
|---|---|
| `void input_update(void)` | Reads the controllers, mouse and keyboard into the input variables. Call it once a frame. |
| `uint8_t key_get(void)` | The next key pressed: a character, a `KEY_` code (arrows, F1-F12...), or 0 for none. Keys are turned into characters for a US keyboard. |
| `bool key_held(uint8_t scan_code, bool extended)` | Whether a key is down, by its PS/2 scan code; `extended` for the keys whose codes start with `$E0`. |

As of the last `input_update`:
- `joy_held[12]`, `joy_pressed[12]`, `joy_released[12]`: the buttons held, newly pressed and newly released since the call before, for players 0-5: `joy_held[2 * n]` is player n's JOYn_L and `joy_held[2 * n + 1]` its JOYn_H. Test them with the `JOY_` bits in `io.h`.
- `mouse_x`, `mouse_y`: the pointer, moved by the mouse and kept on the screen. `mouse_dx`, `mouse_dy`: the movement since the call before, signed, for a program that moves something of its own. `mouse_btn`, `mouse_pressed`: the buttons held and newly pressed. `mouse_wheel`: the wheel's movement since the call before, signed.
- `kbd_mods`: `KMOD_SHIFT`, `KMOD_CTRL` and `KMOD_ALT` while held, and `KMOD_CAPS` while Caps Lock is on.
- `key_presses`: counts every key press, of any key, Shift and keys without a character included, wrapping at 256.

`input_update` reads the keyboard itself, so a program that uses it shouldn't read `KBD_DATA` or enable the keyboard interrupt.

### Video
| | |
|---|---|
| `void vid_hires(bool hires)` | 640×480 for `true`, 320×240 for `false`, from the next frame. |
| `void layer_on(uint8_t layer)`, `void layer_off(uint8_t layer)` | Shows or hides layer 0, 1 or 2. |
| `void sprites_on(void)`, `void sprites_off(void)` | Shows or hides the sprites. |
| `void layer_set(uint8_t layer, const uint8_t regs[15])` | Sets all of a layer's registers from 15 bytes: CTRL, OPT, MAP (3), TILES (3), HSCROLL (2), VSCROLL (2), LSCROLL (3). |
| `void layer_scroll(uint8_t layer, uint16_t h, uint16_t v)` | Sets a layer's horizontal and vertical scroll. |
| `void pal_set(uint8_t index, const uint8_t rgb[3])` | Sets one palette entry: red, green, blue, 0-255 each. |
| `void pal_load(uint8_t first, const uint8_t *rgb, uint16_t count)` | Sets `count` entries (1-256) from `first`, from 3 bytes each. |
| `void spr_set(uint16_t sprite, uint16_t x, uint16_t y, uint16_t gfx, uint16_t attr, uint16_t pal)` | Sets all of a sprite's fields: sprite 0-511, its position, its graphics' VRAM address / 32, and its SPR_ATTR and SPR_PAL bytes. |
| `void spr_move(uint16_t sprite, uint16_t x, uint16_t y)` | Moves a sprite. |
| `void spr_hide(uint16_t sprite)` | Hides a sprite. |
| `void spr_hide_all(void)` | Hides all 512. |

**Beta 2:** the `spr_set` prototype in beta 2's `sdk.h` has `uint8_t` for
`attr` and `pal`, which does not place them where the assembly routine expects
them. It is fixed, as shown above, in r88-backends after beta 2. With beta 2,
use the declaration and call pattern in the bundled `demos/starfall/starfall.c`:
it declares an alias with a leading unused byte argument and passes zero for it.

### Sound
| | |
|---|---|
| `void fm_write(uint8_t reg, uint8_t value)` | Writes a YM2151 register, after waiting while the chip is busy. |
| `void fm_patch(uint8_t channel, const uint8_t *patch)` | Loads a voice into an FM channel (0-7), from pairs of bytes, a register (as for channel 0) and its value, ending in a 0 register. |
| `void fm_note(uint8_t channel, uint8_t key_code)` | Plays a note: key off, the key code, key on. |
| `void fm_off(uint8_t channel)` | Key off. |
| `uint8_t fm_kc(uint8_t midi_note)` | The YM2151 key code for a MIDI note (13-108). |
| `void psg_set(uint8_t voice, uint16_t freq, uint8_t vol, uint8_t wave, uint8_t width)` | Sets a PSG voice (0-15): its frequency, PSG_VOL, waveform and pulse width. |
| `void psg_freq(uint8_t voice, uint16_t freq)` | Changes a voice's frequency. |
| `void psg_off(uint8_t voice)` | Silences a voice. |
| `uint16_t psg_note(uint8_t midi_note)` | The PSG frequency for a MIDI note. |
| `void pcm_play(uint8_t channel, const uint8_t params[14])` | Plays a sample on a PCM channel (0-7), from 14 bytes: start (3), length (3), loop point (3), pitch (2), left and right volume, and the PCM_REPEAT and PCM_16BIT flags. |
| `void pcm_stop(uint8_t channel)` | Stops a PCM channel. |

### Data disk
The data disk is a file chosen in the OSD with **Mount Data**, read and written in 512-byte blocks through a 16 KB buffer (`PAGE_DISK`, 32 blocks).

| | |
|---|---|
| `bool disk_read_ok(uint8_t blocks, uint32_t first_block, uint8_t buffer_block)` | Reads `blocks` blocks from the file, starting at `first_block`, into the buffer from block `buffer_block`, and waits. `true` if it worked. |
| `bool disk_write_ok(uint8_t blocks, uint32_t first_block, uint8_t buffer_block)` | Writes the buffer's blocks to the file, the same way. |
| `bool disk_wait_ok(void)` | Waits for the last command; `true` if it worked. |

### Save RAM
32 KB that the core keeps in a save file for each program, written back to the SD card by itself half a second after the last change.

| | |
|---|---|
| `bool save_check_ok(const uint8_t signature[4])` | Whether Save RAM starts with the program's 4-byte signature, that is, whether it holds this program's saved data. |
| `void save_format(const uint8_t signature[4])` | Clears Save RAM and writes the signature. |
| `void save_read(void *dst, uint16_t offset, uint16_t len)` | Copies `len` bytes from Save RAM at `offset`. |
| `void save_write(uint16_t offset, const void *src, uint16_t len)` | Copies `len` bytes into Save RAM at `offset`. |

```c
static const uint8_t sig[4] = {'G', 'A', 'M', '1'};
struct scores best;

if (save_check_ok(sig))
    save_read(&best, 4, sizeof best);
else
    save_format(sig);
...
save_write(4, &best, sizeof best);
```

## Workspace variables
The SDK keeps its state at fixed addresses, declared in `sdk_defs.h`:

| Variable | |
|---|---|
| `volatile uint16_t frames` | Counted by the frame interrupt, 60 a second |
| `void (*irq_handlers[8])(void)` | The interrupt handlers, by IRQ_STATUS bit: set them with `irq_set` |
| `void (*nmi_handler)(void)` | The NMI handler: set it with `nmi_start` |
| `uint16_t seed` | `sdk_rand`'s state; never 0 |
| `uint8_t joy_held[12]`, `joy_pressed[12]`, `joy_released[12]` | The controllers ([Input](#input)) |
| `uint16_t mouse_x`, `mouse_y`; `int16_t mouse_dx`, `mouse_dy` | The mouse's position and movement |
| `uint8_t mouse_btn`, `mouse_pressed`; `int8_t mouse_wheel` | Its buttons and wheel |
| `uint8_t kbd_mods`, `key_presses` | The keyboard |
| `uint8_t text_col`, `text_row`, `text_color` | The text cursor and color |

## Constants
In `sdk_defs.h`:
- `IRQB_FRAME`, `IRQB_KEYBOARD`, `IRQB_RASTER`, `IRQB_PCM`, `IRQB_FM`, `IRQB_DMA0`, `IRQB_DMA1`, `IRQB_DISK`: interrupt bit numbers, 0-7, for `irq_set`.
- `KEY_BACKSPACE`, `KEY_TAB`, `KEY_ENTER`, `KEY_ESC`, `KEY_UP`, `KEY_DOWN`, `KEY_LEFT`, `KEY_RIGHT`, `KEY_HOME`, `KEY_END`, `KEY_PGUP`, `KEY_PGDN`, `KEY_INSERT`, `KEY_DELETE`, `KEY_F1`...`KEY_F12`: what `key_get` returns for keys that aren't characters.
- `KMOD_SHIFT`, `KMOD_CTRL`, `KMOD_ALT`, `KMOD_CAPS`: bits of `kbd_mods`.
- `SDK_WINDOW`: the CPU address of the SDK's window slot.

In `io.h`: every register and bit in [IO.md](../docs/IO.md), by the same names: `MMU_SLOT0`-`MMU_SLOT7` and the `PAGE_` numbers, `IRQ_` bits, the video, sprite, sound, DMA, input, disk and Save RAM registers, and the `JOY_` button bits.

## Settings
The SDK has settings, given in `sdk_defs.h` with their defaults:

| Setting | Default | |
|---|---|---|
| `SDK_STACK` | `0xFE00` | The top of the stack |
| `SDK_RAM` | `0xE000` | The start of RAM |
| `SDK_WINDOW_SLOT` | 6 | The slot the SDK borrows (0-6) |
| `SDK_IRQ_SAVE` | 1 | 1: the IRQ and NMI dispatchers save R0-R7 (keep it for C handlers) |
| `TEXT_LAYER` | 2 | The text layer (0-2) |
| `TEXT_MAP` | `0x1F000` | The VRAM address of the text layer's tile map |
| `TEXT_FONT` | `0x1EC00` | The VRAM address of the font (96 tiles, 768 bytes) |
| `TEXT_MAP_W`, `TEXT_MAP_H` | 64, 32 | The map's size in tiles: 32, 64 or 128 |
| `TEXT_COLS`, `TEXT_ROWS` | 40, 30 | The part of the map that text uses; for 640×480, 80 and 60 with a 128×64 map |

They are fixed when the library is assembled, so the library that comes with the compilers has the defaults. A program that needs others builds its own copy of the library from the SDK package's `src` directory (`sdk/c` in the MiSTeRocket bundle), with each setting given to the assembler as `--defsym NAME=value`, and gives C the same values as `-DNAME=value`, so that the headers agree. From that directory:
```
mkdir -p lib-custom
for f in src/libmisterocket/*.s src/wrappers/*.s src/glue/*.s; do
    case $f in */entry.s) continue ;; esac
    r88-elf-as --noexecstack --defsym TEXT_LAYER=1 -I src/libmisterocket \
        -o lib-custom/$(basename $(dirname $f))_$(basename $f .s).o $f
done
r88-elf-ar rcs lib-custom/libmisterocket.a lib-custom/*.o
r88-elf-gcc -O2 -DTEXT_LAYER=1 -Iinclude -Llib-custom -o game.elf game.c
```
A library given with `-L` is found before the one that comes with the compiler.

## Calling convention
The SDK's calling convention is the Rocket88 C ABI, so C calls its routines directly, and C functions can be called from assembly and used as interrupt handlers. In short:
- **Arguments** take, in order, the first free place that fits: A (8-bit arguments only), then BC, DD, EE, then the pseudo-registers R0-R7, 16 bits each. An 8-bit argument in a 16-bit place uses its low byte. The comment after each prototype in `sdk.h` gives the places.
- **Results:** 8 bits in A, 16 in BC, 32 in BC (bits 15-0) and DD (bits 31-16).
- **Registers:** a routine may change A, BC, DD, EE, the flags and R0-R7, and keeps SP and R8-R15.

The SDK reports failure in the carry flag, which C can't see, so the routines that do (`disk_read`, `disk_write`, `disk_wait`, `save_check`) are called through wrappers that return a `bool`, `true` for success: `disk_read_ok` and the rest. `div8` returns two results, and `div8_qr` returns them as a `div8_t`.

The full ABI, with structures, 64-bit values and variable arguments, is [ABI.md](https://github.com/SlithyMatt/r88-backends/blob/main/docs/ABI.md).
