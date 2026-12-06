; Klondike: graphics
;
; Tiles are built when the program starts, from small 1 bpp patterns: each
; 8x8 tile is a border pattern, a fill color and a glyph (a font character or
; a pattern of our own) in a color of its own. The 640x480 tiles are the same
; tiles doubled to 16x16, so both modes show the same 40x30 grid. The text
; layer's font is doubled the same way.
;
;   gfx_init    tiles, fonts, palette, the pointer sprite, layer 0's map
;   apply_mode  the registers for 320x240 or 640x480 (OPT_HIRES)

; VRAM
BOARD_MAP   = $00000            ; layer 0: 64x32 map
LO_TILES    = $01000            ; 8x8 tiles, 4 bpp (32 bytes each)
HI_TILES    = $02000            ; 16x16 tiles, 4 bpp (128 bytes each)
HI_FONT     = $05000            ; the font doubled: 16x16, 1 bpp
PTR_LO      = $06000            ; the pointer, 8x8 4 bpp
PTR_HI      = $06040            ; and 16x16

; Scratch for building graphics (SDRAM through slots 4-5, past the program)
BUILD       = $8000
BUILD_HI    = $9000

; Pixel values in the card palettes
C_WHITE     = 1
C_EDGE      = 2
C_RED       = 3
C_BLACK     = 4
C_BACK      = 5
C_BACK2     = 6
C_SLOT      = 7
C_MENU      = 8
C_MENUHI    = 9
C_MENUEDGE  = 10

; Palette offsets for layer 0's tiles: normal, selected, under the cursor
PAL_CARD    = 1
PAL_SEL     = 2
PAL_CUR     = 3

; Text colors (palette offset n: entry n * 16 + 1)
TXT_DARK    = 4
TXT_LIGHT   = 5
TXT_TITLE   = 6

; Border patterns
BD_NONE     = 0
BD_TL       = 1
BD_T        = 2
BD_TR       = 3
BD_L        = 4
BD_R        = 5
BD_BL       = 6
BD_B        = 7
BD_BR       = 8

; Glyphs of our own (font characters are $20-$7E)
G_SPADE     = $80
G_HEART     = $81
G_DIAMOND   = $82
G_CLUB      = $83
G_TEN       = $84
G_CHECK     = $85
SHIFT       = $80               ; in a tile's glyph color: move the glyph down a row

; Tile numbers
T_BLANK     = 0
T_F_T       = 1                 ; card face
T_F_TR      = 2
T_F_L       = 3
T_F_R       = 4
T_F_BL      = 5
T_F_B       = 6
T_F_BR      = 7
T_F_FILL    = 8
T_F_TSUIT   = 9                 ; +suit: the top edge with a small suit
T_F_CSUIT   = 13                ; +suit: a suit in the middle
T_F_RANKB   = 17                ; +rank-1: the top left corner, black rank
T_F_RANKR   = 30                ; +rank-1: red rank
T_B_TL      = 43                ; card back
T_B_T       = 44
T_B_TR      = 45
T_B_L       = 46
T_B_R       = 47
T_B_BL      = 48
T_B_B       = 49
T_B_BR      = 50
T_B_FILL    = 51
T_E_TL      = 52                ; empty place
T_E_T       = 53
T_E_TR      = 54
T_E_L       = 55
T_E_R       = 56
T_E_BL      = 57
T_E_B       = 58
T_E_BR      = 59
T_M_FILL    = 60                ; menus and dialogs
T_M_HI      = 61
T_M_TL      = 62
T_M_T       = 63
T_M_TR      = 64
T_M_L       = 65
T_M_R       = 66
T_M_BL      = 67
T_M_B       = 68
T_M_BR      = 69
NTILES      = 70

gfx_init:
	MAP 4, PAGE_SDRAM + 4       ; slots 4-5: scratch SDRAM
	MAP 5, PAGE_SDRAM + 5
	jsr text_init               ; the 8x8 font, a clear text map, layer 1 on

	; 8x8 tiles from the table, into BUILD, then VRAM
	LDDD BUILD
	LDBC tile_defs
	lda #NTILES
	sta g_count
gi_tile:
	PUSHBC
	jsr build_tile
	PULLBC
	inc bc
	inc bc
	inc bc
	inc bc
	inc bc
	lda g_count
	dec a
	sta g_count
	jpnz gi_tile
	lda #LO_TILES >> 16
	LDBC LO_TILES & $FFFF
	LDDD BUILD
	LDEE NTILES * 32
	jsr vram_write

	; 16x16 tiles: each pixel doubled
	LDBC BUILD
	LDDD BUILD_HI
	lda #NTILES * 8 & $FF       ; rows of 4 bytes (NTILES * 8 = 560)
	sta g_count
	lda #NTILES * 8 >> 8
	sta g_count+1
gi_hirow:
	jsr double_row4
	lda g_count
	sub #1
	sta g_count
	lda g_count+1
	sbcz
	sta g_count+1
	ora g_count
	jpnz gi_hirow
	lda #HI_TILES >> 16
	LDBC HI_TILES & $FFFF
	LDDD BUILD_HI
	LDEE NTILES * 128
	jsr vram_write

	; The font doubled: each byte becomes two, each row two rows
	LDBC font8x8
	LDDD BUILD
	lda #95 * 8 & $FF
	sta g_count
	lda #95 * 8 >> 8
	sta g_count+1
gi_font:
	lda (bc)
	inc bc
	PUSHBC
	jsr double_bits             ; BC = the byte doubled
	lda b
	sta (dd)
	inc dd
	lda c
	sta (dd)
	inc dd
	lda b
	sta (dd)
	inc dd
	lda c
	sta (dd)
	inc dd
	PULLBC
	lda g_count
	sub #1
	sta g_count
	lda g_count+1
	sbcz
	sta g_count+1
	ora g_count
	jpnz gi_font
	lda #HI_FONT >> 16
	LDBC HI_FONT & $FFFF
	LDDD BUILD
	LDEE 95 * 32
	jsr vram_write

	; The pointer, 8x8 and doubled
	lda #PTR_LO >> 16
	LDBC PTR_LO & $FFFF
	LDDD pointer_gfx
	LDEE 32
	jsr vram_write
	LDBC pointer_gfx
	LDDD BUILD
	lda #8
	sta g_count
gi_ptr:
	jsr double_row4
	lda g_count
	dec a
	sta g_count
	jpnz gi_ptr
	lda #PTR_HI >> 16
	LDBC PTR_HI & $FFFF
	LDDD BUILD
	LDEE 128
	jsr vram_write

	; Palette: the green table, the card colors in offsets 1-3, text colors
	lda #0
	LDBC green
	jsr pal_set
	lda #16
	LDBC card_colors
	LDDD 11
	jsr pal_load
	lda #32
	LDBC card_colors
	LDDD 11
	jsr pal_load
	lda #48
	LDBC card_colors
	LDDD 11
	jsr pal_load
	lda #32 + C_WHITE           ; selected: pale yellow
	LDBC pale_yellow
	jsr pal_set
	lda #48 + C_WHITE           ; under the cursor: pale blue, and a bright slot
	LDBC pale_blue
	jsr pal_set
	lda #48 + C_SLOT
	LDBC yellow
	jsr pal_set
	lda #48 + C_BACK            ; and a gold back
	LDBC back_cursor
	jsr pal_set
	lda #48 + C_BACK2
	LDBC back_cursor2
	jsr pal_set
	lda #TXT_DARK * 16 + 1
	LDBC black
	jsr pal_set
	lda #TXT_LIGHT * 16 + 1
	LDBC white
	jsr pal_set
	lda #TXT_TITLE * 16 + 1
	LDBC yellow
	jsr pal_set
	SET8 VID_BACKDROP, 0

	; Layer 0: the board's map
	SET8 L0_OPT, 0
	SET24 L0_MAP, BOARD_MAP
	SET16 L0_HSCROLL, 0
	SET16 L0_VSCROLL, 0
	SET8 VID_CTRL, VID_L0 | VID_L1 | VID_SPRITES
	rts

; apply_mode: the mode in opt_flags, from the next frame
apply_mode:
	lda opt_flags
	and #OPT_HIRES
	jsr vid_hires
	lda opt_flags
	and #OPT_HIRES
	jpnz am_hi
	SET8 L0_CTRL, LAYER_4BPP | LAYER_MAPW64 | LAYER_MAPH32
	SET24 L0_TILES, LO_TILES
	SET8 L1_CTRL, LAYER_1BPP | LAYER_MAPW64 | LAYER_MAPH32
	SET24 L1_CTRL + 5, TEXT_FONT
	SET8 px_shift, 3
	SET16 ptr_gfx, PTR_LO / 32
	SET8 ptr_attr, SPR_W8 | SPR_H8
	jmpr am_spr
am_hi:
	SET8 L0_CTRL, LAYER_4BPP | LAYER_TILE16 | LAYER_MAPW64 | LAYER_MAPH32
	SET24 L0_TILES, HI_TILES
	SET8 L1_CTRL, LAYER_1BPP | LAYER_TILE16 | LAYER_MAPW64 | LAYER_MAPH32
	SET24 L1_CTRL + 5, HI_FONT
	SET8 px_shift, 4
	SET16 ptr_gfx, PTR_HI / 32
	SET8 ptr_attr, SPR_W16 | SPR_H16
am_spr:
	jsr apply_pointer
	SET8 dirty, 1
	rts

; apply_pointer: sprite 0, the pointer, at the mouse; on if ptr_on
apply_pointer:
	MOV16 R0, ptr_gfx
	lda ptr_attr
	sta R1
	lda ptr_on                  ; on or off
	jmpz am_off
	SET8 R2, SPR_ON | SPR_FRONT | PAL_CARD
	jmpr am_set
am_off:
	SET8 R2, SPR_FRONT | PAL_CARD
am_set:
	LDBC 0
	exd
	LDBC_M mouse_x
	exd
	exe
	LDBC_M mouse_y
	exe
	jmp spr_set

; build_tile: BC -> a tile definition (border, fill, edge color, glyph,
; glyph color | SHIFT); 32 bytes of 4 bpp pixels at DD, which moves on
build_tile:
	lda (bc)                    ; the border pattern
	asl a
	asl a
	asl a
	add #borders & $FF
	sta g_bptr
	lda #borders >> 8
	adcz
	sta g_bptr+1
	inc bc
	lda (bc)
	sta g_fill
	inc bc
	lda (bc)
	sta g_edge
	inc bc
	lda (bc)
	sta g_glyph
	inc bc
	lda (bc)
	sta g_gcol
	; the glyph's pattern
	lda g_glyph
	jmpz bt_noglyph
	jmpn bt_own
	sub #$20                    ; a font character
	ldc a
	ldb #0
	asl c
	rol b
	asl c
	rol b
	asl c
	rol b
	lda c
	add #font8x8 & $FF
	sta g_gptr
	lda b
	adc #font8x8 >> 8
	sta g_gptr+1
	jmpr bt_rows
bt_own:
	and #$7F
	asl a
	asl a
	asl a
	add #glyphs & $FF
	sta g_gptr
	lda #glyphs >> 8
	adcz
	sta g_gptr+1
	jmpr bt_rows
bt_noglyph:
	SET16 g_gptr, zeros
bt_rows:
	lda #0
	sta g_row
bt_row:
	; this row's border and glyph bits
	ldc g_bptr
	ldb g_bptr+1
	lda c
	add g_row
	ldc a
	lda b
	adcz
	ldb a
	lda (bc)
	sta g_bbits
	lda g_gcol                  ; shifted: the glyph's row above, or none
	and #SHIFT
	jmpz bt_noshift
	lda g_row
	jmpz bt_zero
	dec a
	jmpr bt_grow
bt_zero:
	lda #0
	sta g_gbits
	jmpr bt_pixels
bt_noshift:
	lda g_row
bt_grow:
	ldc g_gptr
	ldb g_gptr+1
	add c
	ldc a
	lda b
	adcz
	ldb a
	lda (bc)
	sta g_gbits
bt_pixels:
	SET8 g_mask, $80
	lda #4
	sta g_n
bt_pair:
	jsr pixel
	asl a
	asl a
	asl a
	asl a
	sta g_byte
	lsr g_mask
	jsr pixel
	ora g_byte
	sta (dd)
	inc dd
	lsr g_mask
	lda g_n
	dec a
	sta g_n
	jpnz bt_pair
	lda g_row
	inc a
	sta g_row
	cpa #8
	jpnz bt_row
	rts

; pixel: the color of the pixel at g_mask: glyph, else border, else fill
pixel:
	lda g_gbits
	and g_mask
	jmpz px_nog
	lda g_gcol
	and #$0F
	rts
px_nog:
	lda g_bbits
	and g_mask
	jmpz px_fill
	lda g_edge
	rts
px_fill:
	lda g_fill
	rts

; double_row4: 4 bytes of 4 bpp pixels at BC -> 8 bytes, twice, at DD
double_row4:
	PUSHBC
	jsr dr_bytes
	PULLBC
dr_bytes:
	lda #4
	sta g_n
dr_byte:
	lda (bc)
	inc bc
	sta g_byte
	lsr a                       ; the left pixel, twice
	lsr a
	lsr a
	lsr a
	sta g_tmp
	asl a
	asl a
	asl a
	asl a
	ora g_tmp
	sta (dd)
	inc dd
	lda g_byte                  ; the right pixel, twice
	and #$0F
	sta g_tmp
	asl a
	asl a
	asl a
	asl a
	ora g_tmp
	sta (dd)
	inc dd
	lda g_n
	dec a
	sta g_n
	jpnz dr_byte
	rts

; double_bits: A = 8 pixels (1 bpp) -> BC = them doubled (B the left half)
double_bits:
	sta g_byte
	lsr a
	lsr a
	lsr a
	lsr a
	jsr db_nibble
	ldb a
	PUSHBC
	lda g_byte
	and #$0F
	jsr db_nibble
	PULLBC
	ldc a
	rts
db_nibble:
	add #nibble2 & $FF
	ldc a
	lda #nibble2 >> 8
	adcz
	ldb a
	lda (bc)
	rts

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
nibble2:                        ; 4 bits -> 8, each doubled
	.byte $00, $03, $0C, $0F, $30, $33, $3C, $3F
	.byte $C0, $C3, $CC, $CF, $F0, $F3, $FC, $FF

zeros:  .byte 0, 0, 0, 0, 0, 0, 0, 0

borders:
	.byte 0, 0, 0, 0, 0, 0, 0, 0                            ; none
	.byte $FF, $80, $80, $80, $80, $80, $80, $80            ; TL
	.byte $FF, 0, 0, 0, 0, 0, 0, 0                          ; T
	.byte $FF, $01, $01, $01, $01, $01, $01, $01            ; TR
	.byte $80, $80, $80, $80, $80, $80, $80, $80            ; L
	.byte $01, $01, $01, $01, $01, $01, $01, $01            ; R
	.byte $80, $80, $80, $80, $80, $80, $80, $FF            ; BL
	.byte 0, 0, 0, 0, 0, 0, 0, $FF                          ; B
	.byte $01, $01, $01, $01, $01, $01, $01, $FF            ; BR

glyphs:
	.byte $10, $38, $7C, $FE, $FE, $10, $38, $00            ; spade
	.byte $6C, $FE, $FE, $FE, $7C, $38, $10, $00            ; heart
	.byte $10, $38, $7C, $FE, $7C, $38, $10, $00            ; diamond
	.byte $38, $38, $FE, $FE, $D6, $10, $38, $00            ; club
	.byte $4E, $CA, $4A, $4A, $4A, $4A, $EE, $00            ; 10
	.byte $AA, $55, $AA, $55, $AA, $55, $AA, $55            ; the back's pattern

; Tile definitions: border, fill, edge color, glyph, glyph color (| SHIFT)
.macro FACE border
	.byte border, C_WHITE, C_EDGE, 0, 0
.endmacro
.macro BACK border
	.byte border, C_BACK, C_EDGE, G_CHECK, C_BACK2
.endmacro
.macro SLOT border
	.byte border, 0, C_SLOT, 0, 0
.endmacro
.macro BOX border
	.byte border, C_MENU, C_MENUEDGE, 0, 0
.endmacro
.macro RANK glyph, color
	.byte BD_TL, C_WHITE, C_EDGE, glyph, color | SHIFT
.endmacro
.macro RANKS color
	RANK 'A', color
	RANK '2', color
	RANK '3', color
	RANK '4', color
	RANK '5', color
	RANK '6', color
	RANK '7', color
	RANK '8', color
	RANK '9', color
	RANK G_TEN, color
	RANK 'J', color
	RANK 'Q', color
	RANK 'K', color
.endmacro

tile_defs:
	.byte BD_NONE, 0, 0, 0, 0                               ; 0 blank
	FACE BD_T                                               ; 1
	FACE BD_TR
	FACE BD_L
	FACE BD_R
	FACE BD_BL
	FACE BD_B
	FACE BD_BR
	FACE BD_NONE                                            ; 8 fill
	.byte BD_T, C_WHITE, C_EDGE, G_SPADE, C_BLACK | SHIFT   ; 9 top edge + suit
	.byte BD_T, C_WHITE, C_EDGE, G_HEART, C_RED | SHIFT
	.byte BD_T, C_WHITE, C_EDGE, G_DIAMOND, C_RED | SHIFT
	.byte BD_T, C_WHITE, C_EDGE, G_CLUB, C_BLACK | SHIFT
	.byte BD_NONE, C_WHITE, C_EDGE, G_SPADE, C_BLACK        ; 13 middle suit
	.byte BD_NONE, C_WHITE, C_EDGE, G_HEART, C_RED
	.byte BD_NONE, C_WHITE, C_EDGE, G_DIAMOND, C_RED
	.byte BD_NONE, C_WHITE, C_EDGE, G_CLUB, C_BLACK
	RANKS C_BLACK                                           ; 17
	RANKS C_RED                                             ; 30
	BACK BD_TL                                              ; 43
	BACK BD_T
	BACK BD_TR
	BACK BD_L
	BACK BD_R
	BACK BD_BL
	BACK BD_B
	BACK BD_BR
	BACK BD_NONE                                            ; 51
	SLOT BD_TL                                              ; 52
	SLOT BD_T
	SLOT BD_TR
	SLOT BD_L
	SLOT BD_R
	SLOT BD_BL
	SLOT BD_B
	SLOT BD_BR
	BOX BD_NONE                                             ; 60 menu
	.byte BD_NONE, C_MENUHI, C_MENUEDGE, 0, 0               ; 61 highlight
	BOX BD_TL                                               ; 62
	BOX BD_T
	BOX BD_TR
	BOX BD_L
	BOX BD_R
	BOX BD_BL
	BOX BD_B
	BOX BD_BR

; The pointer: an arrow, 8x8 4 bpp (2: outline, 1: white)
pointer_gfx:
	.byte $22, $00, $00, $00
	.byte $21, $20, $00, $00
	.byte $21, $12, $00, $00
	.byte $21, $11, $20, $00
	.byte $21, $11, $12, $00
	.byte $21, $12, $22, $00
	.byte $22, $21, $20, $00
	.byte $00, $02, $20, $00

green:       .byte $10, $70, $30
card_colors:                    ; entries 0-10 of a card palette
	.byte 0, 0, 0               ; 0 (transparent)
	.byte $FF, $FF, $FF         ; white
	.byte $30, $30, $38         ; edge
	.byte $D0, $10, $20         ; red
	.byte $10, $10, $18         ; black
	.byte $20, $40, $B0         ; back
	.byte $60, $90, $E8         ; back pattern
	.byte $30, $A0, $50         ; empty place
	.byte $C8, $C8, $C0         ; menu
	.byte $28, $48, $C0         ; menu highlight
	.byte $50, $50, $58         ; menu edge
pale_yellow: .byte $FF, $F0, $90
pale_blue:   .byte $B8, $E0, $FF
back_cursor: .byte $D0, $98, $10
back_cursor2: .byte $FF, $D8, $60
yellow:      .byte $FF, $E8, $40
black:       .byte $10, $10, $10
white:       .byte $FF, $FF, $FF
