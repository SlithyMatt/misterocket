# MiSTeRocket Programmer's Reference

This covers the hardware implemented so far (phase 1, and phase 2 as it is built). [ARCHITECTURE.md](ARCHITECTURE.md) describes the full planned design. Register names match [sdk/misterocket.inc](../sdk/misterocket.inc).

## Program Files and Boot
A program is a raw binary with the extension `.R88`, loaded from the OSD with **Load Program**. Byte 0 of the file goes to SDRAM address 0, and every later byte goes to the SDRAM address equal to its file offset, up to 32 MB.

When the download finishes, the core:
1. sets every register below to its reset value;
2. clears VRAM and the sprite table to $00 and loads the default palette (about 0.3 ms);
3. starts the CPU at **$0000**, the first byte of the file.

The CPU's reset-vector fetch is answered by the hardware, so the file needs no vectors. The program must set its own stack pointer (`lds`). It must also write its IRQ vector to $FFFA-$FFFB before enabling interrupts. That address is ordinary RAM in slot 7.

SDRAM that the file didn't cover is **not cleared**, so initialize any RAM you use.

The OSD **Reset** restarts the program at $0000 with registers, VRAM and palette reset, but SDRAM is not reloaded. To restart from the original file, load it again.

## Memory Map
The 64 KB CPU address space is eight 8 KB slots. Each slot shows the page selected by its MMU register. The I/O page $FE00-$FEFF is always on top of slot 7.

| CPU address | Slot | Page at reset |
|-------------|------|---------------|
| $0000-$1FFF | 0 | $0000 (SDRAM $000000) |
| $2000-$3FFF | 1 | $0001 |
| $4000-$5FFF | 2 | $0002 |
| $6000-$7FFF | 3 | $0003 |
| $8000-$9FFF | 4 | $0004 |
| $A000-$BFFF | 5 | $0005 |
| $C000-$DFFF | 6 | $0006 |
| $E000-$FFFF | 7 | $0007, except the I/O page |

At reset, the first 64 KB of SDRAM (and of the file) therefore appears flat.

### Pages
| Page | Contents |
|------|----------|
| $0000-$0FFF | SDRAM: page *n* is SDRAM bytes *n* × $2000 to *n* × $2000 + $1FFF |
| $8000-$800F | VRAM: page $8000 + *n* is VRAM bytes *n* × $2000 to *n* × $2000 + $1FFF |
| $8200 | VDP tables: $000-$3FF sprite table, $400-$7FF palette. Mirrored every 2 KB across the slot. |
| anything else | Open bus: reads $FF, writes are ignored |

### Palette
256 entries, 4 bytes each, at offset $400 + 4 × *index* in page $8200: red, green, blue, then an unused byte that reads 0. Each component is 8 bits.

The default palette is RGB 3-3-2. Index bits 7-5 are red, bits 4-2 green and bits 1-0 blue, each scaled to the full 0-255 range. So $00 is black, $FF is white, $E0 is red, $1C is green and $03 is blue.

## Timing
The CPU runs at up to 12.5 MHz (8 clocks of 100 MHz per microcode step). Steps that read SDRAM take 10 clocks. All other steps take 8, including SDRAM writes, which complete in the background. About once every 7.5 µs an SDRAM access waits for a refresh, adding up to 7 clocks. A typical program averages about 12 MHz.

## Video
There are two modes, both at about 60 Hz. **Low-res** is 320×240 with a 15.7 kHz line rate (240p), the default. **High-res** is 640×480 with a 31.5 kHz line rate (480p). VID_CTRL bit 7 selects the mode, and a change takes effect at the start of the next frame. In low-res there are 262 lines (240 visible); in high-res, 525 (480 visible).

The picture is built from back to front:
1. the backdrop color (VID_BACKDROP), wherever nothing else draws;
2. layer 0, then layer 1, then layer 2, each drawn over the ones before it where its pixels are not transparent;
3. up to 128 sprites, each placed behind layer 0, between two layers, or in front of all of them by its priority.

In every layer and sprite, **pixel value 0 is transparent**.

### Layers
Each layer is either a **tile map** or a **bitmap**, set by its Ln_CTRL register:

| Bits | Meaning |
|------|---------|
| 1-0 | Depth: 0 = 1 bpp, 1 = 2 bpp, 2 = 4 bpp, 3 = 8 bpp |
| 2 | 1 = bitmap, 0 = tile map |
| 3 | Tile map: 16×16 tiles (0 = 8×8) |
| 5-4 | Tile map width: 0 = 32, 1 = 64, 2 = 128 tiles |
| 7-6 | Tile map height: 0 = 32, 1 = 64, 2 = 128 tiles |

At reset, layer 0 is an 8 bpp bitmap at VRAM address 0 and is the only layer on, so a program that just writes 320×240 bytes to VRAM sees them on screen.

**Pixels** are packed with the leftmost pixel in the high bits of each byte. A pixel's palette index is its value at 8 bpp. At lower depths it is the palette offset × 16 + the value, so 1, 2 and 4 bpp graphics choose one of 16 sub-palettes.

**Bitmaps** are as wide as the screen (320 or 640 pixels), with lines stored one after another with no gaps: 40 × bpp bytes per line in low-res, 80 × bpp in high-res. Ln_MAP is the address of the top-left pixel and must be a multiple of 4. It is taken at the start of each frame, so changing it never tears the picture. Bitmaps ignore the scroll registers. Ln_OPT bits 3-0 are the palette offset. A full 8 bpp low-res bitmap is 75 KB; high-res bitmaps fit VRAM at 1 or 2 bpp.

**Tile maps** are arrays of 16-bit entries (low byte first), stored row by row, at Ln_MAP (an even address):

| Bits | Meaning |
|------|---------|
| 9-0 | Tile number |
| 10 | Horizontal flip |
| 11 | Vertical flip |
| 15-12 | Palette offset (ignored at 8 bpp) |

Tile *n*'s graphics start at Ln_TILES + *n* × the size of a tile (an 8×8 tile at 4 bpp is 32 bytes, for example), stored row by row. Ln_TILES must be a multiple of 4.

**Scrolling:** Ln_HSCROLL and Ln_VSCROLL give the map pixel shown at the top-left of the screen. The map wraps around at its edges. With Ln_OPT bit 4 set, the layer also reads a **line scroll table** at Ln_LSCROLL (an even address): one 16-bit value per screen line, added to Ln_HSCROLL for that line, for parallax and wave effects.

### Sprites
The sprite table is 128 entries of 8 bytes, at offset $000-$3FF of page $8200. Sprite *n*'s entry is at offset 8 × *n*:

| Offset | Contents |
|--------|----------|
| +0, +1 | X position, 10 bits (low byte first). Positions wrap at 1024, so X = 1020 puts a sprite 4 pixels past the left edge. |
| +2, +3 | Y position, 10 bits, wrapping the same way |
| +4, +5 | VRAM address of the graphics ÷ 32, 12 bits |
| +6 | Bits 1-0 width and 3-2 height: 0 = 8, 1 = 16, 2 = 32, 3 = 64 pixels. Bit 4: 8 bpp (else 4 bpp). Bit 5: horizontal flip. Bit 6: vertical flip. |
| +7 | Bits 3-0: palette offset (4 bpp). Bits 5-4: priority, 0 = behind layer 0, 1 = between layers 0 and 1, 2 = between layers 1 and 2, 3 = in front. Bit 7: on. |

A sprite's graphics are packed pixels, row by row, with the leftmost pixel in the high bits. Where sprites overlap, the lower-numbered one is shown. The whole table is cleared (all sprites off) when a program starts.

Each line shows at most **64 sprites**, the first 64 in number order that cross it. In high-res with all three layers on, there is time for about 50 8×8 sprites, or about 500 pixels of larger sprites, per line; low-res has more than twice that. If a line has more sprites than fit, the rest are not drawn on that line and VID_STATUS bit 1 is set for the frame. VID_STATUS bit 2 is set if non-transparent pixels of two sprites overlapped anywhere in the frame. Both bits describe the most recent complete frame and are updated at the start of each vertical blank.

### Timing of Changes
The hardware draws each line during the line before it, taking the registers (VID_BACKDROP included) when it starts, so a register change shows from the second line after the one where it was made. To change something from line *L* on, for a split screen for example, set VID_IRQ_LINE to *L* − 2 and make the change in the raster interrupt handler.

## I/O Registers
Unlisted addresses in the I/O page read as 0, and writes to them are ignored.

### MMU
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FE00 + 2*n* | MMU_SLOT*n* (low) | R/W | Slot *n* page number, low byte |
| $FE01 + 2*n* | MMU_SLOT*n* (high) | R/W | Slot *n* page number, high byte |

A page change takes effect on the next access. Code running in a slot can remap that slot, but execution then continues in the new page.

### System
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FE10 | SYS_ID | R | $52 ('R') |
| $FE11 | SYS_VER | R | Core version, $01 |
| $FE12 | FRAME_L | R | Frame counter, low byte. Reading it latches the high byte into FRAME_H. |
| $FE13 | FRAME_H | R | Frame counter, high byte, as latched by the last FRAME_L read |
| $FE14 | RANDOM | R | Pseudo-random byte from a free-running 16-bit LFSR |
| $FE15-$FE17 | LOAD_SIZE | R | Size of the loaded file in bytes, low byte first |
| $FE18 | IRQ_STATUS | R/W | Bit 0: frame (set at the start of vertical blank; write 1 to clear). Bit 1: keyboard (set while the keyboard FIFO has data; cleared by reading it). Bit 2: raster (set at the start of line VID_IRQ_LINE; write 1 to clear). |
| $FE19 | IRQ_ENABLE | R/W | The same bits. IRQ is requested while IRQ_STATUS & IRQ_ENABLE is non-zero. 0 at reset. |

The frame counter counts vertical blanks since the program started.

### Video
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FE40 | VID_CTRL | R/W | Bits 0-2: layers 0-2 on. Bit 3: sprites on. Bit 7: 640×480 (from the next frame). $01 at reset. |
| $FE41 | VID_BACKDROP | R/W | Palette index shown where nothing draws (0 at reset) |
| $FE45-$FE46 | VID_LINE | R | Current line: 0-261 in low-res, 0-524 in high-res (visible lines first) |
| $FE47 | VID_STATUS | R | Bit 0: in vertical blank. Bit 1: sprite overflow in the last frame. Bit 2: sprite collision in the last frame. Bit 3: the current frame is 640×480. |
| $FE48-$FE49 | VID_IRQ_LINE | R/W | Line at whose start the raster interrupt (IRQ_STATUS bit 2) is raised, low byte first. 0 at reset. |
| $FE50 + $10×*n* | L*n*_CTRL | R/W | Layer *n* mode (see Layers). $07 for layer 0 and $00 for the others at reset. |
| $FE51 + $10×*n* | L*n*_OPT | R/W | Bits 3-0: bitmap palette offset. Bit 4: line scroll table on. |
| $FE52 + $10×*n* | L*n*_MAP | R/W | 3 bytes: VRAM address of the tile map or bitmap |
| $FE55 + $10×*n* | L*n*_TILES | R/W | 3 bytes: VRAM address of the tiles |
| $FE58 + $10×*n* | L*n*_HSCROLL | R/W | 2 bytes, 12 bits |
| $FE5A + $10×*n* | L*n*_VSCROLL | R/W | 2 bytes, 12 bits |
| $FE5C + $10×*n* | L*n*_LSCROLL | R/W | 3 bytes: VRAM address of the line scroll table |

Every register is 0 at reset unless stated. Multi-byte registers are low byte first.

### Input
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FEC0 + 4*n* | JOY*n*_L | R | Player *n* (0-5): bit 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 X, 7 Y (1 = pressed) |
| $FEC1 + 4*n* | JOY*n*_H | R | Bit 0 L, 1 R, 2 Select, 3 Start |
| $FEC2 + 4*n* | JOY*n*_AX | R | Left analog stick X, signed -127..127 |
| $FEC3 + 4*n* | JOY*n*_AY | R | Left analog stick Y, signed -127..127 |
| $FED8 | KBD_DATA | R | Oldest byte in the 16-byte keyboard FIFO (0 if empty); reading removes it |
| $FED9 | KBD_STATUS | R/W | Bit 0: data ready. Bit 2: overflow, meaning bytes were lost because the FIFO was full. Any write clears overflow. |

The keyboard delivers raw PS/2 set 2 scan codes. A key press is its code, a release is $F0 followed by the code, and extended keys are preceded by $E0. For example, pressing and releasing A gives $1C, $F0, $1C, and pressing the right arrow gives $E0, $74.

The button names follow the OSD's controller mapping (**J1,A,B,X,Y,L,R,Select,Start**). Users map their own controllers to these names in the MiSTer menu.
