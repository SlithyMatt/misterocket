; Picture demo for MiSTeRocket: a full-screen picture in 256 colors
;
; Shows demo/picture.png at 320x240 in 8 bpp, with a palette of 256 colors
; chosen from the 16.7 million the palette can hold. That is the most color
; the VDP can put on the screen: a 640x480 bitmap at 8 bpp would be 300 KB,
; and VRAM is 256 KB (see hires.asm for 640x480 at 4 bpp).
;
; The picture is 75 KB, more than the CPU's 64 KB, so it is assembled at
; $10000, past the program: the core loads each byte of a file at the SDRAM
; address equal to its offset, and DMA copies the picture from SDRAM into
; VRAM. Layer 0 is an 8 bpp bitmap at VRAM 0 when a program starts, so that
; is all it takes.
;
; Build from the repository root:
;   r88asm -I sdk -o demo/picture.R88 demo/picture.asm
; The picture's data (picture.pal and picture.pix) is made from picture.png
; by tools/make_picture.py.

.include "sdk.inc"

PIX_AT      = $10000            ; SDRAM: the picture's pixels
PIX_LEN     = 320 * 240
HALF        = PIX_LEN / 2       ; phys_copy moves up to 64 KB at a time

main:
	SET8 VID_CTRL, 0            ; nothing showing while it loads
	lda #0                      ; the palette
	LDBC palette
	LDDD 256
	jsr pal_load
	; the pixels, from SDRAM into VRAM, in two halves
	SET16 R0, PIX_AT & $1FFF
	SET16 R1, HALF
	LDBC PAGE_VRAM
	LDDD 0
	LDEE PIX_AT >> 13
	jsr phys_copy
	SET16 R0, (PIX_AT + HALF) & $1FFF
	SET16 R1, HALF
	LDBC PAGE_VRAM + (HALF >> 13)
	LDDD HALF & $1FFF
	LDEE (PIX_AT + HALF) >> 13
	jsr phys_copy
	SET8 VID_CTRL, VID_L0       ; layer 0: the 8 bpp bitmap at VRAM 0
	rts                         ; (the SDK then waits, with the picture showing)

palette:
	.incbin "picture.pal"

.include "sdk.asm"

.org PIX_AT
	.incbin "picture.pix"
