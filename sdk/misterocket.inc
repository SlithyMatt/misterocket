; MiSTeRocket hardware definitions for r88asm
; See docs/IO.md for the full description of each register.

; ---------------------------------------------------------------------------
; MMU: slot n ($n000 * 2) page number, low byte at MMU_SLOTn, high at +1
; ---------------------------------------------------------------------------
MMU_SLOT0       = $FE00         ; $0000-$1FFF
MMU_SLOT1       = $FE02         ; $2000-$3FFF
MMU_SLOT2       = $FE04         ; $4000-$5FFF
MMU_SLOT3       = $FE06         ; $6000-$7FFF
MMU_SLOT4       = $FE08         ; $8000-$9FFF
MMU_SLOT5       = $FE0A         ; $A000-$BFFF
MMU_SLOT6       = $FE0C         ; $C000-$DFFF
MMU_SLOT7       = $FE0E         ; $E000-$FFFF (I/O page $FE00-$FEFF always on top)

; Page numbers
PAGE_SDRAM      = $0000         ; + n: SDRAM bytes n*$2000 to n*$2000+$1FFF ($0000-$0FFF)
PAGE_VRAM       = $8000         ; + n: VRAM bytes n*$2000 to n*$2000+$1FFF (n = 0-15)
PAGE_SAVE       = $8100         ; + n: Save RAM bytes n*$2000 to n*$2000+$1FFF (n = 0-3)
PAGE_VDP_TABLES = $8200         ; sprites 0-127 at offset $000, palette at $400 (4 bytes per entry: R, G, B, -)
PAGE_SPRITES    = $8201         ; all 512 sprites, at offset 8 * n
PAGE_DISK       = $8300         ; + n: data disk buffer bytes n*$2000 to n*$2000+$1FFF (n = 0-1)

; ---------------------------------------------------------------------------
; System
; ---------------------------------------------------------------------------
SYS_ID          = $FE10         ; reads $52 ('R')
SYS_VER         = $FE11
FRAME_L         = $FE12         ; reading latches FRAME_H
FRAME_H         = $FE13
RANDOM          = $FE14
LOAD_SIZE       = $FE15         ; 3 bytes, low first
IRQ_STATUS      = $FE18
IRQ_ENABLE      = $FE19
NMI_CTRL        = $FE1A         ; bit 0: run the NMI timer
NMI_PERIOD      = $FE1B         ; 3 bytes, low first: microseconds between NMIs

IRQ_FRAME       = %00000001     ; write 1 to IRQ_STATUS to clear
IRQ_KEYBOARD    = %00000010     ; set while the keyboard FIFO has data
IRQ_RASTER      = %00000100     ; write 1 to IRQ_STATUS to clear
IRQ_PCM         = %00001000     ; set while PCM_END is non-zero
IRQ_FM          = %00010000     ; set while a YM2151 timer flag is set (enabled in its register $14)
IRQ_DMA         = %00100000     ; DMA channel 0 done; write 1 to IRQ_STATUS to clear
IRQ_DMA0        = IRQ_DMA
IRQ_DMA1        = %01000000     ; DMA channel 1 done; write 1 to IRQ_STATUS to clear
IRQ_DISK        = %10000000     ; a data disk command ended; write 1 to IRQ_STATUS to clear

; ---------------------------------------------------------------------------
; DMA: addresses are a 13-bit offset and a page, as in the MMU. Channel 0's
; registers; channel 1 has the same ones at DMA1_ (the same + $80).
; ---------------------------------------------------------------------------
DMA_SRC         = $FE20         ; 2 bytes, source offset ($0000-$1FFF)
DMA_SRC_PAGE    = $FE22         ; 2 bytes, source page
DMA_DST         = $FE24         ; 2 bytes, destination offset
DMA_DST_PAGE    = $FE26         ; 2 bytes, destination page
DMA_SRC_STEP    = $FE28         ; 2 bytes, signed, added to the source per byte (1 at reset)
DMA_DST_STEP    = $FE2A         ; 2 bytes, signed, added to the destination per byte (1 at reset)
DMA_LEN         = $FE2C         ; 3 bytes, low first: bytes to move
DMA_FILL        = $FE2F         ; the byte written in fill mode
DMA_CTRL        = $FE30         ; bit 0: fill, bit 1: start at the next vertical blank
DMA_START       = $FE31         ; write 1: start, 0: stop; read: bit 7 busy, bit 6 waiting for vblank

DMA1            = $80           ; add to a channel 0 register for channel 1's
DMA1_SRC        = DMA_SRC + DMA1
DMA1_SRC_PAGE   = DMA_SRC_PAGE + DMA1
DMA1_DST        = DMA_DST + DMA1
DMA1_DST_PAGE   = DMA_DST_PAGE + DMA1
DMA1_SRC_STEP   = DMA_SRC_STEP + DMA1
DMA1_DST_STEP   = DMA_DST_STEP + DMA1
DMA1_LEN        = DMA_LEN + DMA1
DMA1_FILL       = DMA_FILL + DMA1
DMA1_CTRL       = DMA_CTRL + DMA1
DMA1_START      = DMA_START + DMA1

DMA_FILL_MODE   = %00000001     ; DMA_CTRL
DMA_ON_VBLANK   = %00000010
DMA_BUSY        = %10000000     ; DMA_START
DMA_WAITING     = %01000000

; ---------------------------------------------------------------------------
; Video
; ---------------------------------------------------------------------------
VID_CTRL        = $FE40         ; bits 0-2: layers 0-2 on, 3: sprites on, 7: 640x480
VID_BACKDROP    = $FE41
VID_LINE        = $FE45         ; 2 bytes, current line
VID_STATUS      = $FE47         ; bits: 0 vblank, 1 sprite overflow, 2 sprite collision, 3 640x480
VID_IRQ_LINE    = $FE48         ; 2 bytes, line of the raster interrupt
SPR_BASE        = $FE4A         ; 2 bytes: the first sprite table entry scanned (0-511)
SPR_COUNT       = $FE4C         ; 2 bytes: entries scanned (128 at reset, up to 512)

VID_L0          = %00000001     ; VID_CTRL
VID_L1          = %00000010
VID_L2          = %00000100
VID_SPRITES     = %00001000
VID_HIRES       = %10000000

; Layer n registers at L0_xxx + LAYER_STRIDE * n
LAYER_STRIDE    = $10
L0_CTRL         = $FE50         ; bits 1-0 depth, 2 bitmap, 3 16x16 tiles, 5-4 map width, 7-6 map height
L0_OPT          = $FE51         ; bits 3-0 bitmap palette offset, 4 line scroll table on
L0_MAP          = $FE52         ; 3 bytes, VRAM address of the tile map or bitmap
L0_TILES        = $FE55         ; 3 bytes, VRAM address of the tile graphics
L0_HSCROLL      = $FE58         ; 2 bytes
L0_VSCROLL      = $FE5A         ; 2 bytes
L0_LSCROLL      = $FE5C         ; 3 bytes, VRAM address of the line scroll table
L1_CTRL         = $FE60
L2_CTRL         = $FE70

LAYER_1BPP      = %00000000     ; Ln_CTRL
LAYER_2BPP      = %00000001
LAYER_4BPP      = %00000010
LAYER_8BPP      = %00000011
LAYER_BITMAP    = %00000100
LAYER_TILE16    = %00001000
LAYER_MAPW32    = %00000000
LAYER_MAPW64    = %00010000
LAYER_MAPW128   = %00100000
LAYER_MAPH32    = %00000000
LAYER_MAPH64    = %01000000
LAYER_MAPH128   = %10000000
LAYER_LSCROLL   = %00010000     ; Ln_OPT

; Sprite table: page PAGE_SPRITES, offset 8 * n for sprite n (0-511); sprites
; 0-127 also at page PAGE_VDP_TABLES, offset 8 * n
SPR_X           = 0             ; 2 bytes, 10 bits
SPR_Y           = 2             ; 2 bytes, 10 bits
SPR_GFX         = 4             ; 2 bytes, VRAM address / 32 (12 bits)
SPR_ATTR        = 6             ; bits 1-0 width, 3-2 height, 4 8 bpp, 5 H flip, 6 V flip
SPR_PAL         = 7             ; bits 3-0 palette offset, 5-4 priority, 7 on

SPR_W8          = %00000000     ; SPR_ATTR
SPR_W16         = %00000001
SPR_W32         = %00000010
SPR_W64         = %00000011
SPR_H8          = %00000000
SPR_H16         = %00000100
SPR_H32         = %00001000
SPR_H64         = %00001100
SPR_8BPP        = %00010000
SPR_HFLIP       = %00100000
SPR_VFLIP       = %01000000
SPR_BEHIND      = %00000000     ; SPR_PAL priority: behind layer 0
SPR_ABOVE_L0    = %00010000     ; between layers 0 and 1
SPR_ABOVE_L1    = %00100000     ; between layers 1 and 2
SPR_FRONT       = %00110000     ; in front of all layers
SPR_ON          = %10000000

; Tile map entry (16 bits): bits 9-0 tile, 10 H flip, 11 V flip, 15-12 palette offset

SCREEN_WIDTH    = 320
SCREEN_HEIGHT   = 240

; ---------------------------------------------------------------------------
; Audio
; ---------------------------------------------------------------------------
PSG_SEL         = $FE80         ; voice for the next five registers (0-15)
PSG_FREQ        = $FE81         ; 2 bytes; plays at frequency * 0.745 Hz (A440 = 590)
PSG_VOL         = $FE83         ; bits 5-0 volume, 6 left on, 7 right on
PSG_WAVE        = $FE84
PSG_WIDTH       = $FE85         ; pulse width ($80 = square)
MIX_PSG         = $FE88         ; group volumes ($FF = full)
MIX_FM          = $FE89
MIX_PCM         = $FE8A
FM_ADDR         = $FE8C         ; YM2151 register number
FM_STATUS       = $FE8C         ; read: bit 7 busy, bits 1-0 timer flags
FM_DATA         = $FE8D         ; YM2151 register data
PCM_SEL         = $FE90         ; channel for the next registers (0-7)
PCM_START       = $FE91         ; 3 bytes, SDRAM byte address
PCM_LEN         = $FE94         ; 3 bytes, length in samples
PCM_LOOP        = $FE97         ; 3 bytes, sample to loop back to
PCM_PITCH       = $FE9A         ; 2 bytes, 4.12 step per output sample ($1000 = 48828 Hz)
PCM_VOL_L       = $FE9C
PCM_VOL_R       = $FE9D
PCM_CTRL        = $FE9E
PCM_END         = $FE9F         ; bit n: channel n ended (write 1 to clear)

PSG_LEFT        = %01000000     ; PSG_VOL
PSG_RIGHT       = %10000000
WAVE_PULSE      = 0             ; PSG_WAVE
WAVE_SAW        = 1
WAVE_TRIANGLE   = 2
WAVE_NOISE      = 3
FM_BUSY         = %10000000     ; FM_STATUS
PCM_PLAY        = %00000001     ; PCM_CTRL
PCM_REPEAT      = %00000010     ; loop from PCM_LOOP at the end
PCM_16BIT       = %00000100

; ---------------------------------------------------------------------------
; Input
; ---------------------------------------------------------------------------
JOY0_L          = $FEC0         ; player n at JOY0_L + 4n
JOY0_H          = $FEC1
JOY0_AX         = $FEC2
JOY0_AY         = $FEC3
KBD_DATA        = $FED8
KBD_STATUS      = $FED9
MOUSE_X         = $FEDA         ; 2 bytes, signed: movement right since the last read of MOUSE_X
MOUSE_Y         = $FEDC         ; 2 bytes, signed: movement down since the last read of MOUSE_Y
MOUSE_BTN       = $FEDE         ; bit 0 left, 1 right, 2 middle
MOUSE_WHEEL     = $FEDF         ; signed: wheel movement since the last read

JOY_RIGHT       = %00000001     ; JOYn_L
JOY_LEFT        = %00000010
JOY_DOWN        = %00000100
JOY_UP          = %00001000
JOY_A           = %00010000
JOY_B           = %00100000
JOY_X           = %01000000
JOY_Y           = %10000000
JOY_L           = %00000001     ; JOYn_H
JOY_R           = %00000010
JOY_SELECT      = %00000100
JOY_START       = %00001000

; ---------------------------------------------------------------------------
; Data disk: the file mounted with Mount Data, in 512-byte blocks, through a
; 16 KB buffer at pages PAGE_DISK and PAGE_DISK+1 (32 blocks)
; ---------------------------------------------------------------------------
DISK_LBA        = $FEE0         ; 4 bytes, low first: block number in the file
DISK_BUF        = $FEE4         ; buffer block (0-31)
DISK_COUNT      = $FEE5         ; blocks to transfer (0-255; the buffer block wraps)
DISK_CMD        = $FEE6         ; write DISK_READ or DISK_WRITE; read: bit 7 busy, bit 6 error
DISK_STATUS     = $FEE7         ; bit 0 mounted, bit 1 read-only
DISK_SIZE       = $FEE8         ; 4 bytes, low first: the file's size in blocks

DISK_READ       = 1             ; DISK_CMD
DISK_WRITE      = 2
DISK_BUSY       = %10000000
DISK_ERROR      = %01000000
DISK_MOUNTED    = %00000001     ; DISK_STATUS
DISK_READONLY   = %00000010

; ---------------------------------------------------------------------------
; CPU vectors (RAM in slot 7; a program writes its own)
; ---------------------------------------------------------------------------
VEC_IRQ         = $FFFA
VEC_NMI         = $FFFC
VEC_RESET       = $FFFE         ; used by the RST instruction; power-on/reset starts at $0000
