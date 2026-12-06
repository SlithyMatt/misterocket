; Klondike: drawing the board
;
; The board is drawn into a copy of layer 0's map in RAM (board), which
; board_upload copies to VRAM by DMA in the vertical blank. Cards are 4x5
; tiles. A card is drawn whole, and the cards over it cover all but its top
; row, which shows its rank and suit.
;
;   render_board    the piles, the menu bar, an open menu or dialog
;   board_upload    the map to VRAM
;   render_text     the text layer: the menu bar, score, time, menus, dialogs

COL0        = 3                 ; x of the first column (tiles)
SLOTW       = 5                 ; columns are 5 tiles apart
TOPY        = 1                 ; y of the stock, waste and foundations
TABY        = 7                 ; y of the tableau
MAPW        = 64                ; layer 0's map is 64 tiles wide
BOARD_BYTES = MAPW * 2 * 30

; x of each pile's place (the waste's first card)
pile_x:
	.byte COL0, COL0 + SLOTW, COL0 + 3 * SLOTW, COL0 + 4 * SLOTW, COL0 + 5 * SLOTW, COL0 + 6 * SLOTW
	.byte COL0, COL0 + SLOTW, COL0 + 2 * SLOTW, COL0 + 3 * SLOTW, COL0 + 4 * SLOTW, COL0 + 5 * SLOTW, COL0 + 6 * SLOTW

board_upload:
	lda #BOARD_MAP >> 16
	LDBC BOARD_MAP & $FFFF
	LDDD board
	LDEE BOARD_BYTES
	jmp vram_write

render_board:
	LDBC board
	lda #0
	LDDD BOARD_BYTES
	jsr mem_fill
	; the menu bar
	lda #0
	sta dc_y
	lda #0
	sta dc_x
	lda #40
	sta dc_w
	lda #T_M_FILL
	jsr hline

	; stock: drawn as its top card (index len - 1, where the cursor goes)
	lda #0
	sta rb_idx
	lda #P_STOCK
	jsr pile_len
	jmpz rb_stock_empty
	dec a
	sta rb_idx
	lda #FACEDOWN_CARD
	jmpr rb_stock
rb_stock_empty:
	lda #0
rb_stock:
	sta dc_card
	lda #P_STOCK
	sta rb_pile
	jsr card_pal
	SET8 dc_x, COL0
	SET8 dc_y, TOPY
	jsr draw_card

	; waste: the top card, or with draw three, up to 3 fanned
	lda #P_WASTE
	jsr pile_len
	sta rb_len
	jpnz rb_waste
	SET8 dc_card, 0
	SET8 rb_pile, P_WASTE
	SET8 rb_idx, 0
	jsr card_pal
	SET8 dc_x, COL0 + SLOTW
	SET8 dc_y, TOPY
	jsr draw_card
	jmpr rb_found
rb_waste:
	lda #1                      ; cards shown
	sta rb_n
	lda opt_flags
	and #OPT_DRAW3
	jmpz rb_w1
	lda rb_len
	cpa #3
	jpnc rb_wn                  ; fewer than 3: all
	lda #3
rb_wn:
	sta rb_n
rb_w1:
	lda rb_len
	sub rb_n
	sta rb_idx                  ; the first shown
	SET8 dc_x, COL0 + SLOTW
	SET8 dc_y, TOPY
	SET8 rb_pile, P_WASTE
rb_wloop:
	lda #P_WASTE
	ldc rb_idx
	jsr card_at
	sta dc_card
	jsr card_pal
	jsr draw_card
	lda dc_x
	inc a
	sta dc_x
	lda rb_idx
	inc a
	sta rb_idx
	ldb rb_len
	cpa b
	jpnz rb_wloop

rb_found:
	; foundations
	lda #P_FOUND
	sta rb_pile
rb_floop:
	lda rb_pile
	jsr top_card                ; (0 if empty: an empty place)
	sta dc_card
	lda rb_pile
	jsr pile_len
	jmpz rb_f0
	dec a
rb_f0:
	sta rb_idx
	jsr card_pal
	jsr pile_xy
	jsr draw_card
	lda rb_pile
	inc a
	sta rb_pile
	cpa #P_TAB
	jpnz rb_floop

	; tableau: each card one row below the last
rb_tloop:
	jsr pile_xy
	lda rb_pile
	jsr pile_len
	sta rb_len
	jpnz rb_tcards
	SET8 dc_card, 0
	SET8 rb_idx, 0
	jsr card_pal
	jsr draw_card
	jmpr rb_tnext
rb_tcards:
	lda #0
	sta rb_idx
rb_tcard:
	lda rb_pile
	ldc rb_idx
	jsr card_at
	sta dc_card
	jsr card_pal
	jsr draw_card
	lda dc_y
	inc a
	sta dc_y
	lda rb_idx
	inc a
	sta rb_idx
	ldb rb_len
	cpa b
	jpnz rb_tcard
rb_tnext:
	lda rb_pile
	inc a
	sta rb_pile
	cpa #NPILES
	jpnz rb_tloop

	; an open menu or dialog, over the cards
	lda state
	cpa #ST_MENU
	jpnz rb_dlg
	jmp menu_draw_box
rb_dlg:
	cpa #ST_PLAY
	jmpz rb_done
	jmp dialog_draw_box
rb_done:
	rts

; pile_xy: dc_x, dc_y for rb_pile's place
pile_xy:
	lda rb_pile
	add #pile_x & $FF
	ldc a
	lda #pile_x >> 8
	adcz
	ldb a
	lda (bc)
	sta dc_x
	lda rb_pile
	cpa #P_TAB
	jmpc px_tab
	SET8 dc_y, TOPY
	rts
px_tab:
	SET8 dc_y, TABY
	rts

; card_pal: dc_pal for card rb_idx of pile rb_pile: selected, under the
; cursor, or normal
card_pal:
	lda rb_pile
	ldb sel_pile
	cpa b
	jpnz cp_cur
	lda rb_idx
	ldb sel_idx
	cpa b
	jpnc cp_cur                 ; before the selection
	SET8 dc_pal, PAL_SEL
	rts
cp_cur:
	lda show_cursor
	jmpz cp_normal
	lda rb_pile
	ldb cur_pile
	cpa b
	jpnz cp_normal
	lda rb_idx                  ; from the cursor's card to the top
	ldb cur_idx
	cpa b
	jpnc cp_normal
	SET8 dc_pal, PAL_CUR
	rts
cp_normal:
	SET8 dc_pal, PAL_CARD
	rts

; draw_card: dc_card (0: an empty place; face down: the back) at dc_x, dc_y
; in palette dc_pal. The bottom rows past row 29 aren't drawn.
draw_card:
	lda dc_card
	jmpz dc_empty
	and #FACEUP
	jmpz dc_back
	; a face: fill in the template's rank and suit
	lda dc_card
	and #RANK_MASK
	sub #1
	sta dc_tmp
	lda dc_card
	jsr is_red
	jmpz dc_black
	lda dc_tmp
	add #T_F_RANKR
	jmpr dc_rank
dc_black:
	lda dc_tmp
	add #T_F_RANKB
dc_rank:
	sta face_t
	lda dc_card
	lsr a
	lsr a
	lsr a
	lsr a
	and #3
	sta dc_tmp
	add #T_F_TSUIT
	sta face_t + 1
	lda dc_tmp
	add #T_F_CSUIT
	sta face_t + 9
	sta face_t + 10
	LDDD face_t
	jmpr dc_blit
dc_empty:
	LDDD empty_t
	jmpr dc_blit
dc_back:
	LDDD back_t
dc_blit:
	; BC -> the map entry at (dc_x, dc_y): board + y * 128 + x * 2
	lda dc_y
	sta dc_row
	ldc a
	ldb #0
	lda #7
	sta dc_tmp
dc_mul:
	asl c
	rol b
	lda dc_tmp
	dec a
	sta dc_tmp
	jpnz dc_mul
	lda dc_x
	asl a
	add c
	ldc a
	lda b
	adcz
	ldb a
	lda c
	add #board & $FF
	ldc a
	lda b
	adc #board >> 8
	ldb a
	lda dc_pal
	asl a
	asl a
	asl a
	asl a
	sta dc_hi
	lda #5
	sta dc_rows
dc_rowlp:
	lda dc_row                  ; past the bottom: stop
	cpa #30
	jpnc dc_rowok
	rts
dc_rowok:
	lda #4
	sta dc_cols
dc_col:
	lda (dd)
	sta (bc)
	inc bc
	lda dc_hi
	sta (bc)
	inc bc
	inc dd
	lda dc_cols
	dec a
	sta dc_cols
	jpnz dc_col
	lda c                       ; the next row: + 128 - 8
	add #MAPW * 2 - 8
	ldc a
	lda b
	adcz
	ldb a
	lda dc_row
	inc a
	sta dc_row
	lda dc_rows
	dec a
	sta dc_rows
	jpnz dc_rowlp
	rts

; hline: A = tile, dc_w tiles from dc_x, dc_y in palette PAL_CARD
hline:
	sta dc_tmp
	jsr map_ptr
	lda dc_w
	sta dc_cols
hl_loop:
	lda dc_tmp
	sta (bc)
	inc bc
	lda #PAL_CARD << 4
	sta (bc)
	inc bc
	lda dc_cols
	dec a
	sta dc_cols
	jpnz hl_loop
	rts

; map_ptr: BC -> board's entry at dc_x, dc_y
map_ptr:
	lda dc_y
	ldc a
	ldb #0
	lda #7
	sta dc_cols
mp_mul:
	asl c
	rol b
	lda dc_cols
	dec a
	sta dc_cols
	jpnz mp_mul
	lda dc_x
	asl a
	add c
	ldc a
	lda b
	adcz
	ldb a
	lda c
	add #board & $FF
	ldc a
	lda b
	adc #board >> 8
	ldb a
	rts

; box: a box of menu tiles at dc_x, dc_y, dc_w wide and dc_h high
box:
	lda dc_h
	sta dc_rows
	lda dc_y
	sta dc_row
	; the top
	lda #T_M_TL
	sta box_l
	lda #T_M_T
	sta box_m
	lda #T_M_TR
	sta box_r
	jsr box_line
	lda #T_M_L
	sta box_l
	lda #T_M_FILL
	sta box_m
	lda #T_M_R
	sta box_r
bx_mid:
	lda dc_rows
	cpa #1
	jmpz bx_bottom
	jsr box_line
	jmpr bx_mid
bx_bottom:
	lda #T_M_BL
	sta box_l
	lda #T_M_B
	sta box_m
	lda #T_M_BR
	sta box_r
box_line:
	lda dc_y
	pha
	lda dc_row
	sta dc_y
	lda dc_x
	pha
	lda box_l
	ldb #1
	jsr bl_run
	lda dc_w
	sub #2
	ldb a
	lda box_m
	jsr bl_run
	lda box_r
	ldb #1
	jsr bl_run
	pla
	sta dc_x
	pla
	sta dc_y
	lda dc_row
	inc a
	sta dc_row
	lda dc_rows
	dec a
	sta dc_rows
	rts
bl_run:                         ; A = tile, B = count, at dc_x, moving on
	sta bl_t
	stb dc_w2
	jsr map_ptr
bl_loop:
	lda bl_t
	sta (bc)
	inc bc
	lda #PAL_CARD << 4
	sta (bc)
	inc bc
	lda dc_x
	inc a
	sta dc_x
	lda dc_w2
	dec a
	sta dc_w2
	jpnz bl_loop
	rts

; ---------------------------------------------------------------------------
; Text
; ---------------------------------------------------------------------------
; Nothing is cleared that doesn't need to be, since clearing and printing
; take longer than the vertical blank and would flash: the menu bar's row is
; printed over itself (its fields are fixed widths), and the rows below are
; cleared only when a menu or dialog opens, closes or changes to another.
render_text:
	lda state                   ; what's over the board: the state, then the
	cpa #ST_MENU                ; menu or the dialog shown in it
	jpnz rt_notmenu
	lda menu_id
	jmpr rt_what
rt_notmenu:
	cpa #ST_PLAY
	jmpz rt_what
	lda dlg_kind
rt_what:
	ora #0
	sta rt_tmp
	lda state
	asl a
	asl a
	asl a
	asl a
	ora rt_tmp
	ldb text_shown
	cpa b
	jmpz rt_bar
	sta text_shown
	lda #TEXT_MAP >> 16         ; clear rows 1-29
	LDBC (TEXT_MAP + TEXT_MAP_W * 2) & $FFFF
	LDDD TEXT_MAP_W * 2 * 29
	LDEE 0
	jsr vram_fill
rt_bar:
	jsr draw_bar_titles
	lda #TXT_DARK
	jsr text_set_color
	; score and time
	lda #22
	ldc #0
	jsr text_at
	LDBC score_text
	jsr text_print
	LDBC_M score
	lda #5
	jsr text_dec16w
	lda #33
	ldc #0
	jsr text_at
	LDBC_M secs                 ; m:ss
	LDDD 60
	jsr div16
	PUSHDD
	lda #2
	jsr text_dec16w
	lda #':'
	jsr text_putc
	PULLBC
	lda c
	cpa #10
	jmpc rt_ss
	PUSHBC
	lda #'0'
	jsr text_putc
	PULLBC
rt_ss:
	jsr text_dec16
	lda state
	cpa #ST_MENU
	jpnz rt_dlg
	jmp menu_draw_text
rt_dlg:
	cpa #ST_PLAY
	jmpz rt_done
	jmp dialog_draw_text
rt_done:
	rts

bar_text:   .byte "Game  Options  Help", 0
score_text: .byte "Score", 0

; Card templates: 4x5 tiles. face_t (in RAM) is face_init with the rank and
; suit filled in.
face_init:
	.byte T_F_RANKB, T_F_TSUIT, T_F_T, T_F_TR
	.byte T_F_L, T_F_FILL, T_F_FILL, T_F_R
	.byte T_F_L, T_F_CSUIT, T_F_CSUIT, T_F_R
	.byte T_F_L, T_F_FILL, T_F_FILL, T_F_R
	.byte T_F_BL, T_F_B, T_F_B, T_F_BR
back_t:
	.byte T_B_TL, T_B_T, T_B_T, T_B_TR
	.byte T_B_L, T_B_FILL, T_B_FILL, T_B_R
	.byte T_B_L, T_B_FILL, T_B_FILL, T_B_R
	.byte T_B_L, T_B_FILL, T_B_FILL, T_B_R
	.byte T_B_BL, T_B_B, T_B_B, T_B_BR
empty_t:
	.byte T_E_TL, T_E_T, T_E_T, T_E_TR
	.byte T_E_L, T_BLANK, T_BLANK, T_E_R
	.byte T_E_L, T_BLANK, T_BLANK, T_E_R
	.byte T_E_L, T_BLANK, T_BLANK, T_E_R
	.byte T_E_BL, T_E_B, T_E_B, T_E_BR
