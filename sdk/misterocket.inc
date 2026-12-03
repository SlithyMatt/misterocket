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
PAGE_VDP_TABLES = $8200         ; palette at offset $400 (4 bytes per entry: R, G, B, -)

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

IRQ_FRAME       = %00000001     ; write 1 to IRQ_STATUS to clear
IRQ_KEYBOARD    = %00000010     ; set while the keyboard FIFO has data
IRQ_RASTER      = %00000100     ; write 1 to IRQ_STATUS to clear

; ---------------------------------------------------------------------------
; Video
; ---------------------------------------------------------------------------
VID_CTRL        = $FE40         ; bit 0: bitmap on
VID_BACKDROP    = $FE41
VID_BASE        = $FE42         ; 3 bytes, 17-bit VRAM address of the bitmap
VID_LINE        = $FE45         ; 2 bytes, current line
VID_STATUS      = $FE47         ; bit 0: vertical blank
VID_IRQ_LINE    = $FE48         ; 2 bytes, line of the raster interrupt

SCREEN_WIDTH    = 320
SCREEN_HEIGHT   = 240

; ---------------------------------------------------------------------------
; Input
; ---------------------------------------------------------------------------
JOY0_L          = $FEC0         ; player n at JOY0_L + 4n
JOY0_H          = $FEC1
JOY0_AX         = $FEC2
JOY0_AY         = $FEC3
KBD_DATA        = $FED8
KBD_STATUS      = $FED9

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
; CPU vectors (RAM in slot 7; a program writes its own)
; ---------------------------------------------------------------------------
VEC_IRQ         = $FFFA
VEC_NMI         = $FFFC
VEC_RESET       = $FFFE         ; used by the RST instruction; power-on/reset starts at $0000
