# MiSTeRocket Programmer's Reference

This covers the hardware implemented so far (phase 1, and phase 2 as it is built). [ARCHITECTURE.md](ARCHITECTURE.md) describes the full planned design. Register names match [sdk/misterocket.inc](../sdk/misterocket.inc).

## Program Files and Boot
A program is a raw binary with the extension `.R88`, loaded from the OSD with **Load Program**. Byte 0 of the file goes to SDRAM address 0, and every later byte goes to the SDRAM address equal to its file offset, up to 32 MB.

When the download finishes, the core:
1. sets every register below to its reset value;
2. clears VRAM to $00 and loads the default palette (about 1.3 ms);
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
| $8200 | VDP tables: $000-$3FF reserved for sprites (reads 0), $400-$7FF palette. Mirrored every 2 KB across the slot. |
| anything else | Open bus: reads $FF, writes are ignored |

### Palette
256 entries, 4 bytes each, at offset $400 + 4 × *index* in page $8200: red, green, blue, then an unused byte that reads 0. Each component is 8 bits.

The default palette is RGB 3-3-2. Index bits 7-5 are red, bits 4-2 green and bits 1-0 blue, each scaled to the full 0-255 range. So $00 is black, $FF is white, $E0 is red, $1C is green and $03 is blue.

## Timing
The CPU runs at up to 12.5 MHz (8 clocks of 100 MHz per microcode step). Steps that read SDRAM take 10 clocks. All other steps take 8, including SDRAM writes, which complete in the background. About once every 7.5 µs an SDRAM access waits for a refresh, adding up to 7 clocks. A typical program averages about 12 MHz.

## Video
The display is 320×240 at 59.6 Hz, with a 15.6 kHz line rate (240p). The bitmap layer shows 320×240 pixels of 8 bits each from VRAM, 320 bytes per line with no gaps, through the palette. With the bitmap off, the whole picture is the backdrop color.

A full frame is 76,800 bytes, so one fits in the 128 KB of VRAM with 54 KB to spare. Two full 8 bpp frames don't fit. VID_BASE can point anywhere in VRAM, and the address wraps at 128 KB. A new value takes effect at the start of the next frame, so changing it during the picture never tears. The planned lower-depth bitmap modes will allow full-screen double buffering.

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
| $FE40 | VID_CTRL | R/W | Bit 0: bitmap on (1 at reset) |
| $FE41 | VID_BACKDROP | R/W | Palette index shown where no layer draws (0 at reset) |
| $FE42-$FE44 | VID_BASE | R/W | VRAM address of the bitmap's top-left pixel, 17 bits, low byte first. It is taken at the start of each frame. 0 at reset. |
| $FE45-$FE46 | VID_LINE | R | Current line, 0-261 (0-239 visible) |
| $FE47 | VID_STATUS | R | Bit 0: in vertical blank (lines 240-261) |
| $FE48-$FE49 | VID_IRQ_LINE | R/W | Line at whose start the raster interrupt (IRQ_STATUS bit 2) is raised, 0-261, low byte first. 0 at reset. |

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
