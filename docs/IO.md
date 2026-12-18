# MiSTeRocket Programmer's Reference

This covers all of the hardware: the system, video, audio, two DMA channels, Save RAM, the NMI timer, the input devices, the sprite multiplexer and the data disk. [ARCHITECTURE.md](ARCHITECTURE.md) describes the design. Register names match [sdk/misterocket.inc](../sdk/misterocket.inc).

## Program Files and Boot
A program is a raw binary with the extension `.R88`, loaded from the OSD with **Load Program**. Byte 0 of the file goes to SDRAM address 0, and every later byte goes to the SDRAM address equal to its file offset, up to 32 MB.

When the download finishes, the core:
1. sets every register below to its reset value;
2. clears VRAM and all 512 sprite table entries to $00 and loads the default palette (about 0.7 ms);
3. loads Save RAM from the program's save file, or clears it if there is none (see [Save RAM](#save-ram));
4. starts the CPU at **$0000**, the first byte of the file.

The CPU's reset-vector fetch is answered by the hardware, so the file needs no vectors. The program must set its own stack pointer (`lds`). It must also write its IRQ vector to $FFFA-$FFFB before enabling interrupts, and its NMI vector to $FFFC-$FFFD before starting the NMI timer. Those addresses are ordinary RAM in slot 7.

SDRAM that the file didn't cover is **not cleared**, so initialize any RAM you use.

The OSD **Reset** restarts the program at $0000 with registers, VRAM and palette reset, but SDRAM is not reloaded, and Save RAM is kept as it is. To restart from the original file, load it again.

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
| $8000-$801F | VRAM (256 KB): page $8000 + *n* is VRAM bytes *n* × $2000 to *n* × $2000 + $1FFF |
| $8100-$8103 | Save RAM: page $8100 + *n* is Save RAM bytes *n* × $2000 to *n* × $2000 + $1FFF (32 KB) |
| $8200 | VDP tables: $000-$3FF sprites 0-127, $400-$7FF palette. Mirrored every 2 KB across the slot. |
| $8201 | The whole sprite table: sprite *n* at offset 8 × *n* ($000-$FFF), mirrored at $1000 |
| $8300-$8301 | The data disk buffer: page $8300 + *n* is buffer bytes *n* × $2000 to *n* × $2000 + $1FFF (16 KB, 32 blocks of 512 bytes) |
| anything else | Open bus: reads $FF, writes are ignored |

### Palette
256 entries, 4 bytes each, at offset $400 + 4 × *index* in page $8200: red, green, blue, then an unused byte that reads 0. Each component is 8 bits.

The default palette is RGB 3-3-2. Index bits 7-5 are red, bits 4-2 green and bits 1-0 blue, each scaled to the full 0-255 range. So $00 is black, $FF is white, $E0 is red, $1C is green and $03 is blue.

## Timing
The CPU runs at up to 12.5 MHz (8 clocks of 100 MHz per microcode step). Steps that read SDRAM take 11 clocks, and steps that read VRAM, the sprite table and palette, Save RAM or the disk buffer take 9. All other steps take 8, including writes, which complete in the background. About once every 7.5 µs an SDRAM access waits for a refresh, adding up to 7 clocks. A typical program averages about 12 MHz.

## Video
There are two modes, both at about 60 Hz. **Low-res** is 320×240 with a 15.7 kHz line rate (240p), the default. **High-res** is 640×480 with a 31.5 kHz line rate (480p). VID_CTRL bit 7 selects the mode, and a change takes effect at the start of the next frame. In low-res there are 262 lines (240 visible); in high-res, 525 (480 visible).

The picture is built from back to front:
1. the backdrop color (VID_BACKDROP), wherever nothing else draws;
2. layer 0, then layer 1, then layer 2, each drawn over the ones before it where its pixels are not transparent;
3. up to 512 sprites, each placed behind layer 0, between two layers, or in front of all of them by its priority.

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
The sprite table is 512 entries of 8 bytes, at offset $000-$FFF of page $8201. Sprite *n*'s entry is at offset 8 × *n*. Sprites 0-127 also appear at offset $000-$3FF of page $8200, next to the palette, as in earlier versions.

| Offset | Contents |
|--------|----------|
| +0, +1 | X position, 10 bits (low byte first). Positions wrap at 1024, so X = 1020 puts a sprite 4 pixels past the left edge. |
| +2, +3 | Y position, 10 bits, wrapping the same way |
| +4, +5 | VRAM address of the graphics ÷ 32, 13 bits |
| +6 | Bits 1-0 width and 3-2 height: 0 = 8, 1 = 16, 2 = 32, 3 = 64 pixels. Bit 4: 8 bpp (else 4 bpp). Bit 5: horizontal flip. Bit 6: vertical flip. |
| +7 | Bits 3-0: palette offset (4 bpp). Bits 5-4: priority, 0 = behind layer 0, 1 = between layers 0 and 1, 2 = between layers 1 and 2, 3 = in front. Bit 7: on. |

A sprite's graphics are packed pixels, row by row, with the leftmost pixel in the high bits. Where sprites overlap, the one scanned first (see below) is shown: with SPR_BASE 0, the lower-numbered one. The whole table is cleared (all sprites off) when a program starts.

**Multiplexing:** the table has 512 entries, but for each line the hardware scans only SPR_COUNT of them, starting at entry SPR_BASE and wrapping from 511 to 0. At reset these are 128 and 0, which scans sprites 0-127, the ones page $8200 shows. Set SPR_COUNT to 512 to use every entry anywhere on the screen. Like the other registers, both are taken as each line starts, so a raster interrupt can change SPR_BASE part way down the screen and show a different set of sprites below (set it back in the frame interrupt). A smaller SPR_COUNT leaves more of the line's time for drawing sprites, since the scan takes one clock per entry while the layers are drawn.

Each line shows at most **64 sprites**, the first 64 scanned that cross it. In high-res with all three layers on, there is time for about 50 8×8 sprites, or about 500 pixels of larger sprites, per line; low-res has more than twice that. If a line has more sprites than fit, the rest are not drawn on that line and VID_STATUS bit 1 is set for the frame. VID_STATUS bit 2 is set if non-transparent pixels of two sprites overlapped anywhere in the frame. Both bits describe the most recent complete frame and are updated at the start of each vertical blank.

### Timing of Changes
The hardware draws each line during the line before it, taking the registers (VID_BACKDROP included) when it starts, so a register change shows from the second line after the one where it was made. To change something from line *L* on, for a split screen for example, set VID_IRQ_LINE to *L* − 2 and make the change in the raster interrupt handler.

## Audio
Three sources are mixed into 16-bit stereo at 48828 Hz (100 MHz ÷ 2048):
* the **PSG**, 16 simple voices;
* **FM**, a Yamaha YM2151 (OPM), 8 voices of 4-operator FM;
* **PCM**, 8 channels that play samples straight from SDRAM.

Each group has a volume in the mixer (MIX_PSG, MIX_FM, MIX_PCM: the group's level × volume ÷ 256, $FF at reset), and the sum is saturated to 16 bits. When no program is running the output is silent. At reset every PSG voice and PCM channel is silent, and the YM2151 is reset.

### PSG
Each voice has a 16-bit frequency, a waveform, a 6-bit volume and a left and right enable. Choose a voice with PSG_SEL, then set its registers. A voice plays at frequency × 48828 ÷ 65536 Hz, about 0.745 Hz per step, so A440 is 590. These are the same waveforms and frequency scale as the Rocket88 Computer's four voices.

| Waveform (PSG_WAVE) | Shape |
|---|---|
| 0 | Pulse: high for PSG_WIDTH/256 of each cycle ($80, a square wave, at reset) |
| 1 | Sawtooth |
| 2 | Triangle |
| 3 | Noise: a new random level each half cycle, so the frequency sets its pitch |

A voice's level is its waveform (−128 to 127) × its volume (0-63), so one voice at full volume reaches about a quarter of full scale. A voice with neither enable bit set is silent.

### FM
The YM2151 is [jt51](https://github.com/jotego/jt51), clocked at 3.579545 MHz like most arcade boards and the X68000, so existing patches, music drivers and register knowledge carry over. Write a register number to FM_ADDR, then its value to FM_DATA. After writing FM_DATA, wait until FM_STATUS bit 7 (busy) is clear, about 18 µs (some 220 CPU cycles), before writing data again. Its two timers can raise IRQ_STATUS bit 4; set and clear them through the YM2151's register $14 as usual, and read their flags in FM_STATUS bits 0-1.

### PCM
Each channel plays signed samples from SDRAM, 8 bits (one byte each) or 16 bits (two bytes, low byte first, starting at an even address). Choose a channel with PCM_SEL, then set its registers:
* PCM_START: the physical SDRAM byte address of the first sample (a file loaded at address 0 has its byte *n* at address *n*);
* PCM_LEN: the number of samples;
* PCM_LOOP: the sample to go back to when a looping channel reaches its end;
* PCM_PITCH: samples to advance for each output sample, in 4.12 fixed point. $1000 plays at 48828 Hz; a sample recorded at rate *r* plays at its own pitch with *r* × 4096 ÷ 48828, so $073A for 22050 Hz and $029F for 8000 Hz. The highest is $FFFF, almost 16 times;
* PCM_VOL_L, PCM_VOL_R: 0-255, where 255 plays the sample at almost full scale;
* PCM_CTRL: write with bit 0 set to start playing from the first sample, with bit 1 set to loop and bit 2 set for 16-bit samples. Write 0 to stop. Bit 0 reads 1 while the channel plays.

Each time a channel reaches its end, its bit in PCM_END is set, which raises IRQ_STATUS bit 3. A channel that doesn't loop then stops; one that loops carries on from PCM_LOOP. A loop point at or past the end means no loop. Since the registers are read as the channel plays, a program can stream a long sound through a looping buffer, refilling the half that has just played each time the end flag comes up, or change the pitch and volume as it plays.

Samples are not interpolated: each output sample is the nearest earlier input sample, as on the Amiga. A channel fetches one sample per output sample, at most 8 SDRAM reads every 20 µs in all. These take turns with the CPU, so a CPU access to SDRAM now and then waits up to 7 clocks; the CPU's average speed is not measurably changed.

## DMA
Two DMA channels copy or fill bytes anywhere in the page space: SDRAM, VRAM, the sprite table and palette (pages $8200-$8201), Save RAM and the data disk buffer. They run in the background while the CPU carries on. Channel 1 is the same as channel 0, with its registers $80 higher ($FEA0-$FEB1), and it sets IRQ_STATUS bit 6 where channel 0 sets bit 5. The two can run at once: they take turns at each memory, a byte at a time, so each runs at about half its speed while the other uses the same memory.

Addresses are a page and an offset, as in the MMU. Together they form one 29-bit address, so stepping past the end of a page carries into the next page number. Each step is signed and 16 bits wide, so a negative step runs backward, and a step of 128 writes down a column of a tile map 128 bytes wide. A source in an unmapped page reads $FF, and writes to an unmapped page are ignored.

To start a transfer, set the addresses, steps, length and DMA_CTRL, then write 1 to DMA_START. DMA_START bit 7 reads 1 until it finishes. At the end, IRQ_STATUS bit 5 (channel 1: bit 6) is set. In fill mode, DMA_FILL is written to every destination byte and the source is not used. With DMA_CTRL bit 1 set, the transfer waits for the start of the next vertical blank. Writing 0 to DMA_START stops a transfer after its current byte, without the interrupt.

The address and length registers count as the transfer runs. Afterward they point just past the last byte, ready for a transfer that continues on. Don't write them while DMA is busy.

Speed of one channel, in 100 MHz clocks per byte, measured in simulation with the CPU running: a fill of VRAM, the VDP tables, Save RAM or the disk buffer takes 3 (33 MB/s); a copy among them 6 (16 MB/s); SDRAM to any of them 12.6 (8 MB/s); and anything to SDRAM 22.6 (4.4 MB/s), since each SDRAM write waits for the controller. DMA takes the SDRAM controller whenever the CPU isn't starting an access, so while it moves SDRAM data the CPU's own SDRAM accesses often wait for one of DMA's to end. Transfers that only touch VRAM, the tables, Save RAM and the disk buffer don't slow the CPU at all.

## Save RAM
32 KB of Save RAM, at pages $8100-$8103, is kept in a save file for each program: `saves/MiSTeRocket/<program name>.sav` on the SD card.
- When a program is loaded, its save file is read into Save RAM before the CPU starts. With no save file, Save RAM starts cleared to $00.
- Whenever Save RAM is written (by the CPU or by DMA) and then not written again for half a second, the core writes it all back to the save file. A program just writes its save data; it reaches the SD card without any action from the user. The disk LED is lit while it is written.
- The file is created the first time it is written, so a program that never writes Save RAM leaves no save file.
- OSD **Reset** keeps Save RAM as it is.

Loading another program within half a second of a write to Save RAM loses that write.

## Data Disk
A program can read and write a data file of any size on the SD card, 512 bytes at a time, for game data too big for SDRAM (streamed levels, music or video) or for its own save format. The user picks the file in the OSD with **Mount Data**; MiSTer remembers it and mounts it again each time the core starts, until another is chosen. Files with the extension `.DAT` are listed. A core can't create files or folders on the SD card, so the file must already exist, at its full size: make it on a computer (an empty file of the right size will do) and put it with the program, in `games/MiSTeRocket`.

Transfers go through the 16 KB disk buffer, 32 blocks of 512 bytes at pages $8300-$8301, which the CPU and DMA read and write like any other memory. To read, set DISK_LBA (the first block of the file), DISK_BUF (the first buffer block) and DISK_COUNT (the number of blocks), then write 1 to DISK_CMD; to write the buffer's blocks to the file, write 2. DISK_CMD bit 7 reads 1 until the command ends, and IRQ_STATUS bit 7 is set when it does. The buffer block wraps from 31 to 0, so a long read can stream through the buffer while DMA copies out the blocks already read. The registers count as blocks complete, so another command carries on where the last one ended.

A command fails, setting DISK_CMD bit 6, if no file is mounted, if it writes to a read-only file, or when it reaches the end of the file (blocks before the end are still moved). The file is never made longer. The speed depends on the SD card and on MiSTer's ARM side, which serves the blocks. On hardware, the streaming demo reads a little over 2 MB/s at full speed (it varies some), including its DMA copies to VRAM, and its paced rate, 4 blocks a frame (120 KB/s), never falls behind. The disk LED is lit while a command runs. OSD **Reset** and loading a program stop a command after its current block.

## NMI Timer
The NMI timer raises a non-maskable interrupt every NMI_PERIOD microseconds (1 µs to 16.7 s). Write the period, then 1 to NMI_CTRL. The first NMI comes one period later, and each period is counted from the end of the last, so they don't drift. Writing 0 stops the timer. It is stopped at reset, so a program that never starts it never sees an NMI. A new NMI_PERIOD takes effect at the end of the current period.

An NMI can't be masked with `sei`, and there is no flag to clear. Each one starts the handler at the vector in $FFFC-$FFFD. If a period ends before the handler for the last one has begun, the two give one NMI.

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
| $FE11 | SYS_VER | R | Core version: $03 (256 KB of VRAM), $02 (two DMA channels, 512 sprites, the data disk; 128 KB of VRAM, in pages $8000-$800F, with VRAM addresses one bit shorter), $01 before |
| $FE12 | FRAME_L | R | Frame counter, low byte. Reading it latches the high byte into FRAME_H. |
| $FE13 | FRAME_H | R | Frame counter, high byte, as latched by the last FRAME_L read |
| $FE14 | RANDOM | R | Pseudo-random byte from a free-running 16-bit LFSR |
| $FE15-$FE17 | LOAD_SIZE | R | Size of the loaded file in bytes, low byte first |
| $FE18 | IRQ_STATUS | R/W | Bit 0: frame (set at the start of vertical blank; write 1 to clear). Bit 1: keyboard (set while the keyboard FIFO has data; cleared by reading it). Bit 2: raster (set at the start of line VID_IRQ_LINE; write 1 to clear). Bit 3: PCM (set while any PCM_END bit is set; cleared there). Bit 4: FM (set while a YM2151 timer flag is set with its interrupt enabled; cleared in the YM2151's register $14). Bit 5: DMA channel 0 and bit 6: DMA channel 1 (set when a transfer ends; write 1 to clear). Bit 7: data disk (set when a command ends; write 1 to clear). |
| $FE19 | IRQ_ENABLE | R/W | The same bits. IRQ is requested while IRQ_STATUS & IRQ_ENABLE is non-zero. 0 at reset. |
| $FE1A | NMI_CTRL | R/W | Bit 0: run the NMI timer. Writing 1 while it is stopped starts a new period. 0 at reset. |
| $FE1B-$FE1D | NMI_PERIOD | R/W | Microseconds between NMIs, low byte first (0 acts as 1). 0 at reset. |

### DMA
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FE20-$FE21 | DMA_SRC | R/W | Source offset in its page ($0000-$1FFF), low byte first |
| $FE22-$FE23 | DMA_SRC_PAGE | R/W | Source page, low byte first |
| $FE24-$FE25 | DMA_DST | R/W | Destination offset in its page ($0000-$1FFF; higher bits are dropped, so VRAM $2000 is page $8001, offset 0) |
| $FE26-$FE27 | DMA_DST_PAGE | R/W | Destination page |
| $FE28-$FE29 | DMA_SRC_STEP | R/W | Signed step added to the source after each byte ($0001 at reset) |
| $FE2A-$FE2B | DMA_DST_STEP | R/W | Signed step added to the destination ($0001 at reset) |
| $FE2C-$FE2E | DMA_LEN | R/W | Bytes to move, low byte first (up to 16 MB) |
| $FE2F | DMA_FILL | R/W | The byte written in fill mode |
| $FE30 | DMA_CTRL | R/W | Bit 0: fill. Bit 1: start at the next vertical blank. |
| $FE31 | DMA_START | R/W | Write 1 to start, 0 to stop. Reads bit 7: busy; bit 6: waiting for vertical blank. |
| $FEA0-$FEB1 | DMA1_SRC ... DMA1_START | R/W | Channel 1: the same registers, $80 higher |

The frame counter counts vertical blanks since the program started.

### Video
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FE40 | VID_CTRL | R/W | Bits 0-2: layers 0-2 on. Bit 3: sprites on. Bit 7: 640×480 (from the next frame). $01 at reset. |
| $FE41 | VID_BACKDROP | R/W | Palette index shown where nothing draws (0 at reset) |
| $FE45-$FE46 | VID_LINE | R | Current line: 0-261 in low-res, 0-524 in high-res (visible lines first) |
| $FE47 | VID_STATUS | R | Bit 0: in vertical blank. Bit 1: sprite overflow in the last frame. Bit 2: sprite collision in the last frame. Bit 3: the current frame is 640×480. |
| $FE48-$FE49 | VID_IRQ_LINE | R/W | Line at whose start the raster interrupt (IRQ_STATUS bit 2) is raised, low byte first. 0 at reset. |
| $FE4A-$FE4B | SPR_BASE | R/W | The first sprite table entry scanned for each line (0-511), low byte first. 0 at reset. |
| $FE4C-$FE4D | SPR_COUNT | R/W | Sprite table entries scanned for each line (0-512; above 512 acts as 512), low byte first. 128 at reset. |
| $FE50 + $10×*n* | L*n*_CTRL | R/W | Layer *n* mode (see Layers). $07 for layer 0 and $00 for the others at reset. |
| $FE51 + $10×*n* | L*n*_OPT | R/W | Bits 3-0: bitmap palette offset. Bit 4: line scroll table on. |
| $FE52 + $10×*n* | L*n*_MAP | R/W | 3 bytes: VRAM address of the tile map or bitmap |
| $FE55 + $10×*n* | L*n*_TILES | R/W | 3 bytes: VRAM address of the tiles |
| $FE58 + $10×*n* | L*n*_HSCROLL | R/W | 2 bytes, 12 bits |
| $FE5A + $10×*n* | L*n*_VSCROLL | R/W | 2 bytes, 12 bits |
| $FE5C + $10×*n* | L*n*_LSCROLL | R/W | 3 bytes: VRAM address of the line scroll table |

Every register is 0 at reset unless stated. Multi-byte registers are low byte first.

### Audio
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FE80 | PSG_SEL | R/W | Voice for $FE81-$FE85 (0-15) |
| $FE81-$FE82 | PSG_FREQ | R/W | Frequency, low byte first |
| $FE83 | PSG_VOL | R/W | Bits 5-0: volume. Bit 6: left on. Bit 7: right on. |
| $FE84 | PSG_WAVE | R/W | Bits 1-0: 0 pulse, 1 sawtooth, 2 triangle, 3 noise |
| $FE85 | PSG_WIDTH | R/W | Pulse width: high while the top byte of the voice's phase is below this. $80 at reset. |
| $FE88 | MIX_PSG | R/W | PSG volume ($FF at reset) |
| $FE89 | MIX_FM | R/W | FM volume ($FF at reset) |
| $FE8A | MIX_PCM | R/W | PCM volume ($FF at reset) |
| $FE8C | FM_ADDR | W | YM2151 register number |
| $FE8C | FM_STATUS | R | Bit 7: busy. Bit 1: timer B flag. Bit 0: timer A flag. (Also at $FE8D.) |
| $FE8D | FM_DATA | W | YM2151 register data |
| $FE90 | PCM_SEL | R/W | Channel for $FE91-$FE9E (0-7) |
| $FE91-$FE93 | PCM_START | R/W | SDRAM byte address of the first sample, low byte first |
| $FE94-$FE96 | PCM_LEN | R/W | Length in samples |
| $FE97-$FE99 | PCM_LOOP | R/W | Sample to loop back to |
| $FE9A-$FE9B | PCM_PITCH | R/W | Step per output sample, 4.12 fixed point ($1000 at reset) |
| $FE9C | PCM_VOL_L | R/W | Left volume |
| $FE9D | PCM_VOL_R | R/W | Right volume |
| $FE9E | PCM_CTRL | R/W | Bit 0: play (write 1 to start from the first sample, 0 to stop; reads 1 while playing). Bit 1: loop. Bit 2: 16-bit samples. |
| $FE9F | PCM_END | R/W | Bit *n*: channel *n* reached its end. Write 1 to clear. |

### Input
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FEC0 + 4*n* | JOY*n*_L | R | Player *n* (0-5): bit 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 X, 7 Y (1 = pressed) |
| $FEC1 + 4*n* | JOY*n*_H | R | Bit 0 L, 1 R, 2 Select, 3 Start |
| $FEC2 + 4*n* | JOY*n*_AX | R | Left analog stick X, signed -127..127 |
| $FEC3 + 4*n* | JOY*n*_AY | R | Left analog stick Y, signed -127..127 |
| $FED8 | KBD_DATA | R | Oldest byte in the 16-byte keyboard FIFO (0 if empty); reading removes it |
| $FED9 | KBD_STATUS | R/W | Bit 0: data ready. Bit 2: overflow, meaning bytes were lost because the FIFO was full. Any write clears overflow. |
| $FEDA-$FEDB | MOUSE_X | R | Mouse movement to the right since MOUSE_X was last read, signed 16-bit. Reading $FEDA takes the movement and latches the high byte for $FEDB, so read the low byte first. |
| $FEDC-$FEDD | MOUSE_Y | R | Movement down (toward the bottom of the screen), the same way |
| $FEDE | MOUSE_BTN | R | Bit 0 left, bit 1 right, bit 2 middle (1 = pressed) |
| $FEDF | MOUSE_WHEEL | R | Wheel movement since it was last read, signed. Reading it takes the movement. |

The keyboard delivers raw PS/2 set 2 scan codes. A key press is its code, a release is $F0 followed by the code, and extended keys are preceded by $E0. For example, pressing and releasing A gives $1C, $F0, $1C, and pressing the right arrow gives $E0, $74.

The button names follow the OSD's controller mapping (**J1,A,B,X,Y,L,R,Select,Start**). Users map their own controllers to these names in the MiSTer menu.

### Data Disk
| Address | Name | R/W | Contents |
|---------|------|-----|----------|
| $FEE0-$FEE3 | DISK_LBA | R/W | Block number in the file of the next transfer, low byte first |
| $FEE4 | DISK_BUF | R/W | Buffer block of the next transfer (0-31) |
| $FEE5 | DISK_COUNT | R/W | Blocks to transfer (0-255; 0 does nothing) |
| $FEE6 | DISK_CMD | R/W | Write 1: read blocks into the buffer; 2: write blocks from the buffer. Reads bit 7: busy; bit 6: the last command failed. |
| $FEE7 | DISK_STATUS | R | Bit 0: a file is mounted. Bit 1: it is read-only. |
| $FEE8-$FEEB | DISK_SIZE | R | The file's size in blocks, low byte first (a partial last block counts) |

Don't write DISK_LBA, DISK_BUF or DISK_COUNT while a command is busy; such writes are ignored.
