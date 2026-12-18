; High-res picture demo for MiSTeRocket: a 640x480 picture in 16 colors
;
; Shows demo/hires.png at 640x480 in 4 bpp, with 16 colors chosen from the
; 16.7 million the palette can hold. The bitmap is 150 KB, so it needs the
; 256 KB of VRAM of core version 3 (SYS_VER); an older core, with 128 KB,
; gets a message instead.
;
; The pixels are assembled at $10000, past the program: the core loads each
; byte of a file at the SDRAM address equal to its offset, and DMA copies the
; picture from SDRAM into VRAM in three parts.
;
; Build from the repository root:
;   r88asm -I sdk -o demo/hires.R88 demo/hires.asm
; The picture's data (hires.pal and hires.pix) is made from hires.png by
; tools/make_picture.py --hires.

.include "sdk.inc"

PIX_AT      = $10000            ; SDRAM: the picture's pixels
PIX_LEN     = 640 * 480 / 2
PART        = PIX_LEN / 3       ; phys_copy moves up to 64 KB at a time

; Copy one part of the picture from SDRAM to the same place in VRAM
.macro COPY_PART n
	SET16 R0, (PIX_AT + PART * n) & $1FFF
	SET16 R1, PART
	LDBC PAGE_VRAM + ((PART * n) >> 13)
	LDDD (PART * n) & $1FFF
	LDEE (PIX_AT + PART * n) >> 13
	jsr phys_copy
.endmacro

main:
	SET8 VID_CTRL, 0            ; nothing showing while it loads
	lda SYS_VER
	cpa #3
	jpnc old_core               ; below 3
	lda #0                      ; the palette
	LDBC palette
	LDDD 16
	jsr pal_load
	COPY_PART 0
	COPY_PART 1
	COPY_PART 2
	; layer 0: a 4 bpp bitmap at VRAM 0 (where it is when a program starts)
	SET8 L0_CTRL, LAYER_BITMAP | LAYER_4BPP
	SET8 VID_CTRL, VID_L0 | VID_HIRES
	rts                         ; (the SDK then waits, with the picture showing)

old_core:
	jsr text_init
	LDBC message
	jmp text_print

message:
	.byte "This demo needs 256 KB of VRAM.", 10
	.byte "Please update the MiSTeRocket core.", 0

palette:
	.incbin "hires.pal"

.include "sdk.asm"

.org PIX_AT
	.incbin "hires.pix"
