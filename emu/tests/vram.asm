; VRAM above 128 KB, for tests/run.sh: the top bits of the layer registers and
; of a sprite's graphics address. Everything is a solid color:
;   layer 0   8 bpp bitmap at VRAM $20000: green ($1C)
;   layer 1   1 bpp 8x8 tiles, map at $34000, tiles at $35000: tile 1, white
;             (palette offset 15), at the top left only
;   sprite 0  16x16, 8 bpp, at (100, 100), graphics at $3F000: red ($E0)
; VRAM at the same places below 128 KB has blue ($03), so a lost bit shows.

.include "sdk.inc"

main:
	SET8 VID_CTRL, 0
	; blue below, then the colors above
	lda #0
	LDBC 0
	LDDD $FFFF
	LDEE $03
	jsr vram_fill
	lda #1
	LDBC 0
	LDDD $FFFF
	LDEE $03
	jsr vram_fill
	lda #2
	LDBC 0
	LDDD 320 * 120
	LDEE $1C
	jsr vram_fill
	lda #2
	LDBC 320 * 120
	LDDD 320 * 120
	LDEE $1C
	jsr vram_fill
	lda #3
	LDBC $5008
	LDDD 8
	LDEE $FF
	jsr vram_fill
	lda #3
	LDBC $4000
	LDDD map
	LDEE 2
	jsr vram_write
	lda #3
	LDBC $F000
	LDDD 256
	LDEE $E0
	jsr vram_fill
	lda #0
	LDBC layer0
	jsr layer_set
	lda #1
	LDBC layer1
	jsr layer_set
	lda #241
	LDBC white
	jsr pal_set
	LDBC 0
	LDDD 100
	LDEE 100
	SET16 R0, $3F000 >> 5
	SET8 R1, %00010101          ; 16x16, 8 bpp
	SET8 R2, %10110000          ; on, in front
	jsr spr_set
	SET8 VID_CTRL, VID_L0 | VID_L1 | VID_SPRITES
	rts

layer0:
	.byte LAYER_BITMAP | LAYER_8BPP, 0
	.byte $00, $00, $02, 0, 0, 0
	.byte 0, 0, 0, 0, 0, 0, 0
layer1:
	.byte LAYER_1BPP | LAYER_MAPW64, 0
	.byte $00, $40, $03, $00, $50, $03
	.byte 0, 0, 0, 0, 0, 0, 0
map:
	.byte 1, $F0
white:
	.byte 255, 255, 255

.include "sdk.asm"
