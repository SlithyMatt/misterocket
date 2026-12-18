; MiSTeRocket SDK: a text layer, with the 8x8 font
;
;   text_init       set up the text layer: the font in VRAM, a clear map, the
;                   layer's registers, and the layer turned on. Palette entry
;                   241 (palette offset 15, pixel 1) is set to white, and the
;                   text color is 15.
;   text_clear      clear the text and move to the top left
;   text_at         A = column, C = row: where the next character goes
;   text_set_color  A = palette offset 0-15: characters use palette entry
;                   offset * 16 + 1
;   text_putc       A = character. 10 (\n) starts the next line.
;   text_print      BC = a string ending in 0
;   text_dec16      BC = a number, printed in decimal
;   text_dec16w     BC = a number, A = width: in decimal, with spaces in front
;                   to fill the width
;   text_dec8       A = a number, printed in decimal
;   text_hex16      BC = a number, printed as 4 hex digits
;   text_hex8       A = a number, printed as 2 hex digits
;
; Characters are printed left to right, going on to the next line after
; TEXT_COLS columns, and back to the top after TEXT_ROWS rows. Characters
; outside $20-$7E print as '?'. The cursor is in text_col and text_row, and
; the color in text_color.
;
; Settings: define any of these before including sdk.inc to change them.
;   TEXT_LAYER      the layer (2, the top one)
;   TEXT_MAP        VRAM address of the tile map ($1F000)
;   TEXT_FONT       VRAM address of the font: 96 tiles of 8 bytes ($1EC00)
;   TEXT_MAP_W      map width in tiles: 32, 64 or 128 (64)
;   TEXT_MAP_H      map height in tiles: 32, 64 or 128 (32)
;   TEXT_COLS       columns to use (40; 80 suits 640x480 with TEXT_MAP_W 128)
;   TEXT_ROWS       rows to use (30; 60 suits 640x480 with TEXT_MAP_H 64)
; The map takes TEXT_MAP_W * TEXT_MAP_H * 2 bytes of VRAM (4 KB by default).

.ifndef TEXT_LAYER
TEXT_LAYER  = 2
.endif
.ifndef TEXT_MAP
TEXT_MAP    = $1F000
.endif
.ifndef TEXT_FONT
TEXT_FONT   = $1EC00
.endif
.ifndef TEXT_MAP_W
TEXT_MAP_W  = 64
.endif
.ifndef TEXT_MAP_H
TEXT_MAP_H  = 32
.endif
.ifndef TEXT_COLS
TEXT_COLS   = 40
.endif
.ifndef TEXT_ROWS
TEXT_ROWS   = 30
.endif

.if TEXT_MAP_W == 32
_TEXT_MW    = LAYER_MAPW32
_TEXT_SHIFT = 6                 ; log2 of the bytes in a map row
.endif
.if TEXT_MAP_W == 64
_TEXT_MW    = LAYER_MAPW64
_TEXT_SHIFT = 7
.endif
.if TEXT_MAP_W == 128
_TEXT_MW    = LAYER_MAPW128
_TEXT_SHIFT = 8
.endif
.if TEXT_MAP_H == 32
_TEXT_MH    = LAYER_MAPH32
.endif
.if TEXT_MAP_H == 64
_TEXT_MH    = LAYER_MAPH64
.endif
.if TEXT_MAP_H == 128
_TEXT_MH    = LAYER_MAPH128
.endif
.ifndef _TEXT_MW
.error "TEXT_MAP_W must be 32, 64 or 128"
.endif
.ifndef _TEXT_MH
.error "TEXT_MAP_H must be 32, 64 or 128"
.endif
.if TEXT_COLS > TEXT_MAP_W || TEXT_ROWS > TEXT_MAP_H
.error "TEXT_COLS and TEXT_ROWS must fit in the map"
.endif
.if TEXT_LAYER > 2
.error "TEXT_LAYER must be 0, 1 or 2"
.endif
.if (TEXT_MAP & 1) || (TEXT_FONT & 3)
.error "TEXT_MAP must be even, and TEXT_FONT a multiple of 4"
.endif

_TEXT_REGS  = L0_CTRL + LAYER_STRIDE * TEXT_LAYER
_TEXT_SIZE  = TEXT_MAP_W * TEXT_MAP_H * 2

.ifused text_init
text_init:
	; The font
	lda #TEXT_FONT >> 16
	LDBC TEXT_FONT & $FFFF
	LDDD font8x8
	LDEE 96 * 8
	jsr vram_write
	jsr text_clear
	; The layer: 1 bpp tiles, 8x8
	SET8 _TEXT_REGS, LAYER_1BPP | _TEXT_MW | _TEXT_MH
	SET8 _TEXT_REGS+1, 0
	SET24 _TEXT_REGS+2, TEXT_MAP
	SET24 _TEXT_REGS+5, TEXT_FONT
	SET16 _TEXT_REGS+8, 0
	SET16 _TEXT_REGS+10, 0
	lda VID_CTRL
	ora #1 << TEXT_LAYER
	sta VID_CTRL
	; White for palette offset 15
	WINDOW_OPEN PAGE_VDP_TABLES
	lda #$FF
	sta SDK_WINDOW + $400 + 4 * 241
	sta SDK_WINDOW + $400 + 4 * 241 + 1
	sta SDK_WINDOW + $400 + 4 * 241 + 2
	WINDOW_CLOSE
	SET8 text_color, 15
	rts
.endif

.ifused text_clear
text_clear:
	lda #TEXT_MAP >> 16
	LDBC TEXT_MAP & $FFFF
	LDDD _TEXT_SIZE
	LDEE 0
	jsr vram_fill
	lda #0
	sta text_col
	sta text_row
	rts
.endif

.ifused text_at
text_at:
	sta text_col
	stc text_row
	rts
.endif

.ifused text_set_color
text_set_color:
	and #15
	sta text_color
	rts
.endif

.ifused text_putc
text_putc:
	cpa #10
	jpnz _tp_char
_tp_newline:
	lda #0
	sta text_col
	lda text_row
	inc a
	cpa #TEXT_ROWS
	jpnc _tp_row
	lda #0
_tp_row:
	sta text_row
	rts
_tp_char:
	sub #$20
	jmpc _tp_bad                ; below $20
	cpa #$7F - $20
	jpnc _tp_good               ; $20-$7E
_tp_bad:
	lda #'?' - $20
_tp_good:
	sta R7                      ; the tile
	; BC = row * bytes per map row + column * 2
	lda text_row
	ldc a
	ldb #0
	lda #_TEXT_SHIFT
	sta R6
_tp_shift:
	asl c
	rol b
	lda R6
	dec a
	sta R6
	jpnz _tp_shift
	lda text_col
	asl a
	add c
	ldc a
	lda b
	adcz
	ldb a
	; + TEXT_MAP: A = address bits 17-16, BC = bits 15-0
	lda c
	add #TEXT_MAP & $FF
	ldc a
	lda b
	adc #(TEXT_MAP >> 8) & $FF
	ldb a
	lda #0
	adc #TEXT_MAP >> 16
	; DD = the VRAM page, BC = the entry in the window
	asl a
	asl a
	asl a
	sta R6
	lda b
	lsr a
	lsr a
	lsr a
	lsr a
	lsr a
	ora R6
	exd
	ldc a
	ldb #$80
	exd
	lda b
	and #$1F
	ora #SDK_WINDOW >> 8
	ldb a
	WINDOW_OPEN_DD
	lda R7
	sta (bc)
	inc bc
	lda text_color
	asl a
	asl a
	asl a
	asl a
	sta (bc)
	WINDOW_CLOSE
	; Next column
	lda text_col
	inc a
	sta text_col
	cpa #TEXT_COLS
	jmpc _tp_newline
	rts
.endif

.ifused text_print
text_print:
	lda (bc)
	jmpz _tpr_done
	PUSHBC
	jsr text_putc
	PULLBC
	inc bc
	jmpr text_print
_tpr_done:
	rts
.endif

; Decimal: divide by 10 until 0, pushing the digits, then print them
.ifused text_dec8, text_dec16, text_dec16w
text_dec8:
	ldb #0
	ldc a
text_dec16:
	lda #0
text_dec16w:
	sta R5+1                    ; the width
	lda #0
	sta R5
_td_div:
	LDDD 10
	jsr div16
	exd
	lda c                       ; the remainder
	exd
	add #'0'
	pha
	lda R5
	inc a
	sta R5
	lda b
	ora c
	jpnz _td_div
_td_pad:
	lda R5                      ; digits >= width: no more spaces
	ldb R5+1
	cpa b
	jmpc _td_out
	lda #' '
	jsr text_putc
	lda R5+1
	dec a
	sta R5+1
	jmpr _td_pad
_td_out:
	pla
	jsr text_putc
	lda R5
	dec a
	sta R5
	jpnz _td_out
	rts
.endif

.ifused text_hex8, text_hex16
text_hex16:
	lda b
	PUSHBC
	jsr text_hex8
	PULLBC
	lda c
text_hex8:
	pha
	lsr a
	lsr a
	lsr a
	lsr a
	jsr _text_hexdigit
	pla
	and #15
_text_hexdigit:
	cpa #10
	jpnc _thd_09
	add #'A' - 10 - '0'
_thd_09:
	add #'0'
	jmp text_putc
.endif
