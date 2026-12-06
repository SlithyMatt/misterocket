; Klondike: controls while playing
;
; The controller, the keyboard and the mouse all work the same game: a
; cursor (on a pile, and in a column on a card) picks cards up and puts them
; down. The mouse clicks where the cursor would go. Menu commands are on the
; controller's L, R, Select and Start, and on keyboard hotkeys.
;
;   play_input      one frame of input while playing
;   do_command      A = a CMD_ command (from a menu, button or hotkey)
;   cursor_fix      keep the cursor on a card it can pick up

CMD_NEW     = 1
CMD_UNDO    = 2
CMD_AUTO    = 3
CMD_SCORES  = 4
CMD_DRAW3   = 5
CMD_HIRES   = 6
CMD_MUSIC   = 7
CMD_SOUND   = 8
CMD_HELP    = 9
CMD_ABOUT   = 10

REPEAT_WAIT = 18                ; frames a direction is held before it repeats
REPEAT_RATE = 5

play_input:
	jsr mouse_input
	jsr joy_dirs                ; A = directions pressed, with repeat
	sta pi_dirs
	and #JOY_RIGHT
	jmpz pi_l
	jsr cursor_on
	jsr cur_right
pi_l:
	lda pi_dirs
	and #JOY_LEFT
	jmpz pi_d
	jsr cursor_on
	jsr cur_left
pi_d:
	lda pi_dirs
	and #JOY_DOWN
	jmpz pi_u
	jsr cursor_on
	jsr cur_down
pi_u:
	lda pi_dirs
	and #JOY_UP
	jmpz pi_buttons
	jsr cursor_on
	jsr cur_up
pi_buttons:
	lda joy_pressed
	and #JOY_A
	jmpz pi_b
	jsr cursor_on
	jsr act_pick
pi_b:
	lda joy_pressed
	and #JOY_B
	jmpz pi_x
	jsr act_cancel
pi_x:
	lda joy_pressed
	and #JOY_X
	jmpz pi_y
	jsr act_draw
pi_y:
	lda joy_pressed
	and #JOY_Y
	jmpz pi_lb
	jsr cursor_on
	jsr act_found
pi_lb:
	lda joy_pressed + 1         ; L, R, Select, Start: menu commands
	and #JOY_L
	jmpz pi_rb
	lda #CMD_UNDO
	jsr do_command
pi_rb:
	lda joy_pressed + 1
	and #JOY_R
	jmpz pi_sel
	lda #CMD_AUTO
	jsr do_command
pi_sel:
	lda joy_pressed + 1
	and #JOY_SELECT
	jmpz pi_start
	lda #CMD_HIRES
	jsr do_command
pi_start:
	lda joy_pressed + 1
	and #JOY_START
	jmpz pi_keys
	lda #1
	jmp menu_open
pi_keys:
	jsr alt_pressed             ; Alt opens the menus
	jmpz pi_key
	lda #1
	jmp menu_open
pi_key:
	jsr key_get
	jmpz pi_done
	jsr play_key
	lda state                   ; (a key may have opened a menu or dialog)
	cpa #ST_PLAY
	jmpz pi_key
pi_done:
	rts

; play_key: A = a key from key_get: its action from key_table
play_key:
	cpa #'A'                    ; letters: lower case
	jpnc pk_find_start
	cpa #'Z' + 1
	jpnc pk_lower
	jmpr pk_find_start
pk_lower:
	ora #$20
pk_find_start:
	sta pk_key
	LDDD key_table
pk_find:
	lda (dd)
	jmpz pk_none
	ldb pk_key
	cpa b
	jmpz pk_found
	inc dd
	inc dd
	jmpr pk_find
pk_found:
	inc dd
	lda (dd)
	jmp do_action
pk_none:
	rts

; Actions: CMD_ commands, or these
A_LEFT      = $81
A_RIGHT     = $82
A_UP        = $83
A_DOWN      = $84
A_PICK      = $85
A_CANCEL    = $86
A_DRAW      = $87
A_FOUND     = $88
A_MENU      = $89

key_table:
	.byte KEY_LEFT, A_LEFT, KEY_RIGHT, A_RIGHT, KEY_UP, A_UP, KEY_DOWN, A_DOWN
	.byte ' ', A_PICK, KEY_ENTER, A_PICK, KEY_ESC, A_CANCEL
	.byte 'd', A_DRAW, 'f', A_FOUND, KEY_F10, A_MENU, KEY_TAB, A_MENU
	.byte KEY_F2, CMD_NEW, 'u', CMD_UNDO, 26, CMD_UNDO, 'a', CMD_AUTO
	.byte KEY_F4, CMD_SCORES, KEY_F3, CMD_DRAW3, 'h', CMD_HIRES
	.byte 'm', CMD_MUSIC, 's', CMD_SOUND, KEY_F1, CMD_HELP
	.byte 0

; do_action: A = an action or command
do_action:
	cpa #A_LEFT
	jmpc da_act
	jmp do_command
da_act:
	sta da_a
	cpa #A_DRAW                 ; these don't use the cursor
	jmpz act_draw
	cpa #A_CANCEL
	jmpz act_cancel
	cpa #A_MENU
	jpnz da_cur
	lda #1
	jmp menu_open
da_cur:
	jsr cursor_on
	lda da_a
	cpa #A_LEFT
	jmpz cur_left
	cpa #A_RIGHT
	jmpz cur_right
	cpa #A_UP
	jmpz cur_up
	cpa #A_DOWN
	jmpz cur_down
	cpa #A_PICK
	jmpz act_pick
	jmp act_found

; alt_pressed: A non-zero (and not Z) if Alt went down since the last call
alt_pressed:
	lda kbd_mods
	and #KMOD_ALT
	ldb a
	xor alt_prev
	and b
	stb alt_prev
	rts

; joy_dirs: A = the D-pad directions pressed this frame, or repeating
; while one is held
joy_dirs:
	lda joy_held
	and #$0F
	jpnz jd_held
	lda #0
	sta rep_cnt
	rts
jd_held:
	lda rep_cnt
	inc a
	sta rep_cnt
	cpa #REPEAT_WAIT
	jpnc jd_pressed
	lda #REPEAT_WAIT - REPEAT_RATE
	sta rep_cnt
	lda joy_held
	and #$0F
	rts
jd_pressed:
	lda joy_pressed
	and #$0F
	rts

; ---------------------------------------------------------------------------
; Commands
; ---------------------------------------------------------------------------
do_command:
	cpa #CMD_NEW
	jpnz dc_c2
	jmp new_game
dc_c2:
	cpa #CMD_UNDO
	jpnz dc_c3
	jmp undo
dc_c3:
	cpa #CMD_AUTO
	jpnz dc_c4
	SET8 sel_pile, NO_PILE
	jsr auto_finish
	jsr cursor_fix
	SET8 dirty, 1
	rts
dc_c4:
	cpa #CMD_SCORES
	jpnz dc_c5
	lda #DLG_SCORES
	jmp dialog_open
dc_c5:
	cpa #CMD_DRAW3
	jpnz dc_c6
	lda #OPT_DRAW3
	jmpr dc_toggle
dc_c6:
	cpa #CMD_HIRES
	jpnz dc_c7
	SET8 mode_change, 1
	lda #OPT_HIRES
	jmpr dc_toggle
dc_c7:
	cpa #CMD_MUSIC
	jpnz dc_c8
	lda opt_flags
	xor #OPT_NOMUSIC
	sta opt_flags
	jsr music_restart
	jmpr dc_saved
dc_c8:
	cpa #CMD_SOUND
	jpnz dc_c9
	lda #OPT_NOSOUND
	jmpr dc_toggle
dc_c9:
	cpa #CMD_HELP
	jpnz dc_c10
	lda #DLG_HELP
	jmp dialog_open
dc_c10:
	cpa #CMD_ABOUT
	jpnz dc_none
	lda #DLG_ABOUT
	jmp dialog_open
dc_none:
	rts
dc_toggle:
	xor opt_flags
	sta opt_flags
dc_saved:
	jsr settings_save
	SET8 dirty, 1
	rts

; ---------------------------------------------------------------------------
; Actions
; ---------------------------------------------------------------------------
; act_pick: at the cursor: draw from the stock, pick cards up, or put the
; picked-up cards down
act_pick:
	lda cur_pile
	jpnz ap_notstock
	SET8 sel_pile, NO_PILE
	jsr draw_stock
	jmp cursor_fix
ap_notstock:
	lda sel_pile
	cpa #NO_PILE
	jpnz ap_place
	lda cur_pile                ; pick up
	jsr pile_len
	jmpz ap_bad
	lda cur_pile
	cpa #P_TAB
	jmpc ap_tab
	lda cur_pile                ; the waste or a foundation: the top card
	jsr pile_len
	dec a
	sta sel_idx
	jmpr ap_sel
ap_tab:
	lda cur_pile                ; a column: from the cursor's card up
	ldc cur_idx
	jsr card_at
	and #FACEUP
	jmpz ap_bad
	lda cur_idx
	sta sel_idx
ap_sel:
	lda cur_pile
	sta sel_pile
	jsr sfx_tick
	SET8 dirty, 1
	rts
ap_place:
	ldb cur_pile
	cpa b
	jpnz ap_try
	SET8 sel_pile, NO_PILE      ; the same pile again: put them back
	SET8 dirty, 1
	rts
ap_try:
	lda sel_pile
	sta mv_src
	lda sel_idx
	sta mv_idx
	lda cur_pile
	sta mv_dst
	jsr try_move
	jmpc ap_bad
	SET8 sel_pile, NO_PILE
	jsr cursor_top
	SET8 dirty, 1
	rts
ap_bad:
	jmp sfx_buzz

act_cancel:
	lda sel_pile
	cpa #NO_PILE
	jmpz ac_done
	SET8 sel_pile, NO_PILE
	SET8 dirty, 1
ac_done:
	rts

act_draw:
	SET8 sel_pile, NO_PILE
	jsr draw_stock
	jmp cursor_fix

; act_found: the picked-up card, or the one at the cursor, onto a foundation
act_found:
	lda sel_pile
	cpa #NO_PILE
	jpnz af_sel
	lda cur_pile
af_sel:
	jsr to_foundation
	jpnc af_ok
	jsr sfx_buzz
af_ok:
	SET8 sel_pile, NO_PILE
	jsr cursor_fix
	SET8 dirty, 1
	rts

; ---------------------------------------------------------------------------
; The cursor
; ---------------------------------------------------------------------------
; cursor_on: the controller or keyboard is in use: show the cursor, hide the
; pointer
cursor_on:
	lda show_cursor
	jpnz con_done
	SET8 show_cursor, 1
	SET8 dirty, 1
con_done:
	lda ptr_on
	jmpz con_ptr
	SET8 ptr_on, 0
	LDBC 0
	jsr spr_hide
con_ptr:
	rts

; Places in the top row, left to right, and which column each is over
top_piles:  .byte P_STOCK, P_WASTE, P_FOUND, P_FOUND + 1, P_FOUND + 2, P_FOUND + 3
top_col:    .byte 0, 1, 3, 4, 5, 6
col_top:    .byte 0, 1, 1, 2, 3, 4, 5      ; column -> place in the top row (index)

cur_left:
	lda cur_pile
	cpa #P_TAB
	jmpc cl_tab
	cpaz
	jpnz cl_dec                 ; the top row: the place to the left
	lda #P_TAB                  ; (round to the last)
cl_dec:
	dec a
	sta cur_pile
	jmp cursor_top
cl_tab:
	cpa #P_TAB
	jpnz cl_dec
	lda #NPILES
	jmpr cl_dec

cur_right:
	lda cur_pile
	inc a
	cpa #P_TAB
	jpnz cr_tab
	lda #P_STOCK                ; past the last place in the top row
	jmpr cr_set
cr_tab:
	cpa #NPILES
	jpnz cr_set
	lda #P_TAB
cr_set:
	sta cur_pile
	jmp cursor_top

cur_down:
	lda cur_pile
	cpa #P_TAB
	jmpc cd_tab
	add #top_col & $FF          ; down to the column below
	ldc a
	lda #top_col >> 8
	adcz
	ldb a
	lda (bc)
	add #P_TAB
	sta cur_pile
	jmp cursor_top
cd_tab:
	jsr pile_len                ; down the column, if there's more
	jmpz cd_done
	dec a
	ldb cur_idx
	cpa b
	jmpz cd_done
	lda cur_idx
	inc a
	sta cur_idx
	SET8 dirty, 1
cd_done:
	rts

cur_up:
	lda cur_pile
	cpa #P_TAB
	jmpc cu_tab
	rts
cu_tab:
	lda cur_idx                 ; up the column, while the cards are face up
	jmpz cu_top
	dec a
	ldc a
	lda cur_pile
	jsr card_at
	and #FACEUP
	jmpz cu_top
	lda cur_idx
	dec a
	sta cur_idx
	SET8 dirty, 1
	rts
cu_top:
	lda cur_pile                ; up to the top row
	sub #P_TAB
	add #col_top & $FF
	ldc a
	lda #col_top >> 8
	adcz
	ldb a
	lda (bc)
	add #top_piles & $FF
	ldc a
	lda #top_piles >> 8
	adcz
	ldb a
	lda (bc)
	sta cur_pile
	jmp cursor_top

; cursor_top: the cursor on its pile's top card
cursor_top:
	lda cur_pile
	jsr pile_len
	jmpz ct_zero
	dec a
ct_zero:
	sta cur_idx
	SET8 dirty, 1
	rts

; cursor_fix: keep cur_idx on the pile: in a column, on a face-up card (or
; the top); elsewhere, on the top card
cursor_fix:
	lda cur_pile
	cpa #P_TAB
	jpnc cursor_top
	lda cur_pile
	jsr pile_len
	jmpz ct_zero
	dec a
	sta cf_last
	ldb cur_idx                 ; past the top: the top
	cpa b
	jmpc cf_face
	sta cur_idx
cf_face:
	lda cur_idx                 ; on a face-down card: up to the first face up
	ldb cf_last
	cpa b
	jmpz cf_done
	lda cur_pile
	ldc cur_idx
	jsr card_at
	and #FACEUP
	jpnz cf_done
	lda cur_idx
	inc a
	sta cur_idx
	jmpr cf_face
cf_done:
	SET8 dirty, 1
	rts

; ---------------------------------------------------------------------------
; The mouse
; ---------------------------------------------------------------------------
; mouse_input: the pointer follows the mouse; the left button works like A
; at the place clicked, the right button sends a card to a foundation
mouse_input:
	lda mouse_dx
	ora mouse_dx + 1
	ora mouse_dy
	ora mouse_dy + 1
	ora mouse_pressed
	jmpz mi_done
	jsr pointer_on
	lda mouse_pressed
	and #3
	jmpz mi_done
	sta mi_btn
	jsr hit_test
	lda hit_kind
	cpa #HIT_BAR
	jpnz mi_pile
	lda mi_btn                  ; the menu bar: open the menu there
	and #1
	jmpz mi_done
	jmp menu_bar_click
mi_pile:
	cpa #HIT_PILE
	jpnz mi_done
	lda hit_pile
	sta cur_pile
	lda hit_idx
	sta cur_idx
	lda mi_btn
	and #1
	jmpz mi_right
	jsr act_pick
	jmp cursor_fix
mi_right:
	SET8 sel_pile, NO_PILE
	jmp act_found
mi_done:
	rts

; pointer_on: the mouse is in use: show the pointer where it is, hide the
; cursor
pointer_on:
	lda show_cursor
	jmpz pon_ptr
	SET8 show_cursor, 0
	SET8 dirty, 1
pon_ptr:
	lda ptr_on
	jpnz pon_move
	SET8 ptr_on, 1
	jmp apply_pointer
pon_move:
	LDBC 0
	exd
	LDBC_M mouse_x
	exd
	exe
	LDBC_M mouse_y
	exe
	jmp spr_move

; hit_test: what's under the pointer: hit_kind HIT_NONE, HIT_BAR (the menu
; bar; hit_col the column) or HIT_PILE (hit_pile, and hit_idx in a column)
HIT_NONE    = 0
HIT_BAR     = 1
HIT_PILE    = 2

hit_test:
	SET8 hit_kind, HIT_NONE
	LDBC_M mouse_x              ; the tile: the position >> 3 (or 4)
	jsr tile_of
	sta hit_col
	LDBC_M mouse_y
	jsr tile_of
	sta hit_row
	jpnz ht_notbar
	SET8 hit_kind, HIT_BAR
	rts
ht_notbar:
	lda hit_col                 ; which column: (x - COL0) / 5, not in the gaps
	sub #COL0
	jmpc ht_none
	ldc #SLOTW
	jsr div8
	sta hit_slot
	cpa #7
	jpnc ht_slot
	rts
ht_slot:
	lda c
	cpa #4
	jmpz ht_gap
	lda hit_row
	cpa #TOPY + 5
	jpnc ht_top
	cpa #TABY
	jpnc ht_none
	; a column: the card at that row (or the top one)
	lda hit_slot
	add #P_TAB
	sta hit_pile
	jsr pile_len
	jmpz ht_idx0
	dec a
	sta ht_last
	lda hit_row
	sub #TABY
	ldb ht_last
	cpa b
	jpnc ht_idx
	lda ht_last
ht_idx:
	sta hit_idx
	SET8 hit_kind, HIT_PILE
	rts
ht_idx0:
	sta hit_idx
	SET8 hit_kind, HIT_PILE
	rts
ht_gap:
	lda hit_row                 ; the gap after the waste: its fanned cards
	cpa #TOPY + 5
	jpnc ht_gap_top
	rts
ht_gap_top:
	lda hit_slot
	cpa #1
	jpnz ht_none
	jmpr ht_waste
ht_top:
	lda hit_slot
	jpnz ht_t1
	SET8 hit_pile, P_STOCK
	jmpr ht_topset
ht_t1:
	cpa #1
	jmpz ht_waste
	cpa #2
	jpnz ht_found
	lda hit_col                 ; column 2: the end of a fan of three
	cpa #COL0 + 2 * SLOTW
	jpnc ht_none
	cpa #COL0 + SLOTW + 2 + 4
	jpnc ht_waste
ht_none:
	rts
ht_waste:
	SET8 hit_pile, P_WASTE
	jmpr ht_topset
ht_found:
	sub #3 - P_FOUND            ; places 3-6: foundations 2-5
	sta hit_pile
ht_topset:
	lda hit_pile
	jsr pile_len
	jmpz ht_idx0
	dec a
	jmpr ht_idx

; tile_of: BC = a position in pixels -> A = the tile (>> 3, or >> 4)
tile_of:
	lda px_shift
	sta to_n
to_loop:
	lsr b
	ror c
	lda to_n
	dec a
	sta to_n
	jpnz to_loop
	lda c
	rts
