; Klondike: menus, dialogs, high scores and saving
;
; The menu bar has three drop-down menus. The mouse opens one by clicking its
; title and runs an item by clicking it; the controller opens the first with
; Start and moves with the D-pad; the keyboard opens it with F10 and moves with
; the arrows. Each item also has a hotkey, shown in the menu.
;
; Dialogs: the controls, about, the high scores, and the name for a new high
; score, typed on the keyboard, or picked a letter at a time with the D-pad.
;
; Save RAM holds the options, the last name entered and the high scores.

ST_PLAY     = 0
ST_MENU     = 1
ST_DIALOG   = 2
ST_NAME     = 3

DLG_HELP    = 1
DLG_ABOUT   = 2
DLG_SCORES  = 3
DLG_NAME    = 4

MENU_W      = 19                ; menu boxes: 19 tiles wide
NSCORES     = 5
NAME_LEN    = 8
SAVE_BYTES  = 1 + NAME_LEN + NSCORES * (NAME_LEN + 2)

; Menus: the title's column and length, the box's column, the number of
; items, then per item: the command, its check mark, the text
CHK_NONE    = 0
CHK_DRAW3   = 1
CHK_HIRES   = 2
CHK_MUSIC   = 3
CHK_SOUND   = 4

menus:      .word menu_game, menu_options, menu_help
menu_game:
	.byte 1, 4, 0, 4
	.byte CMD_NEW, CHK_NONE
	.word mi_new
	.byte CMD_UNDO, CHK_NONE
	.word mi_undo
	.byte CMD_AUTO, CHK_NONE
	.word mi_auto
	.byte CMD_SCORES, CHK_NONE
	.word mi_scores
menu_options:
	.byte 7, 7, 6, 4
	.byte CMD_DRAW3, CHK_DRAW3
	.word mi_draw3
	.byte CMD_HIRES, CHK_HIRES
	.word mi_hires
	.byte CMD_MUSIC, CHK_MUSIC
	.word mi_music
	.byte CMD_SOUND, CHK_SOUND
	.word mi_sound
menu_help:
	.byte 16, 4, 15, 2
	.byte CMD_HELP, CHK_NONE
	.word mi_help
	.byte CMD_ABOUT, CHK_NONE
	.word mi_about

mi_new:     .byte "New game     F2", 0
mi_undo:    .byte "Undo          U", 0
mi_auto:    .byte "Auto finish   A", 0
mi_scores:  .byte "High scores  F4", 0
mi_draw3:   .byte "Draw three   F3", 0
mi_hires:   .byte "640x480       H", 0
mi_music:   .byte "Music         M", 0
mi_sound:   .byte "Sounds        S", 0
mi_help:    .byte "Controls     F1", 0
mi_about:   .byte "About", 0

; menu_open: A = menu 1-3
menu_open:
	sta menu_id
	lda #0
	sta menu_item
	SET8 state, ST_MENU
	SET8 sel_pile, NO_PILE
	SET8 dirty, 1
	jmp sfx_tick

menu_close:
	SET8 state, ST_PLAY
	SET8 dirty, 1
	rts

; menu_ptr: DD -> the open menu's data (BC kept)
menu_ptr:
	PUSHBC
	lda menu_id
	sub #1
	asl a
	add #menus & $FF
	ldc a
	lda #menus >> 8
	adcz
	ldb a
	lda (bc)
	sta mp_tmp
	inc bc
	lda (bc)
	ldb a
	ldc mp_tmp
	exd
	PULLBC
	rts

; menu_load: the open menu's title column and length, box column and count
menu_load:
	jsr menu_ptr
	lda (dd)
	sta m_tcol
	inc dd
	lda (dd)
	sta m_tlen
	inc dd
	lda (dd)
	sta m_x
	inc dd
	lda (dd)
	sta m_count
	inc dd
	rts                         ; (DD -> the first item)

; menu_bar_click: the mouse clicked the menu bar at hit_col
menu_bar_click:
	lda hit_col
	ldb #1
	cpa #1
	jpnc mb_none
	cpa #5
	jpnc mb_open
	ldb #2
	cpa #7
	jpnc mb_none
	cpa #14
	jpnc mb_open
	ldb #3
	cpa #16
	jpnc mb_none
	cpa #20
	jpnc mb_open
mb_none:
	jmp menu_close
mb_open:
	lda state                   ; the open menu again: close it
	cpa #ST_MENU
	jpnz mb_go
	lda menu_id
	cpa b
	jmpz menu_close
mb_go:
	lda b
	jmp menu_open

menu_input:
	jsr menu_load
	; the mouse: hover over an item, click one, or click elsewhere to close
	lda mouse_dx
	ora mouse_dx + 1
	ora mouse_dy
	ora mouse_dy + 1
	ora mouse_pressed
	jmpz mn_joy
	jsr pointer_on
	jsr hit_test
	jsr menu_hit                ; carry clear: over item A
	jmpc mn_off
	ldb menu_item
	cpa b
	jmpz mn_click
	sta menu_item
	SET8 dirty, 1
mn_click:
	lda mouse_pressed
	and #1
	jmpz mn_joy
	jmp menu_run
mn_off:
	lda mouse_pressed
	and #1
	jmpz mn_joy
	lda hit_kind
	cpa #HIT_BAR
	jmpz menu_bar_click
	jmp menu_close
mn_joy:
	jsr joy_dirs
	sta pi_dirs
	and #JOY_UP
	jmpz mn_down
	jsr mn_up
mn_down:
	lda pi_dirs
	and #JOY_DOWN
	jmpz mn_left
	jsr mn_dn
mn_left:
	lda pi_dirs
	and #JOY_LEFT
	jmpz mn_right
	jsr mn_prev
mn_right:
	lda pi_dirs
	and #JOY_RIGHT
	jmpz mn_buttons
	jsr mn_next
mn_buttons:
	lda joy_pressed
	and #JOY_A
	jmpz mn_b
	jmp menu_run
mn_b:
	lda joy_pressed
	and #JOY_B
	jmpz _far219_7
	jmp menu_close
_far219_7:
	lda joy_pressed + 1
	and #JOY_START
	jmpz _far222_6
	jmp menu_close
_far222_6:
mn_keys:
	jsr alt_pressed             ; Alt closes them again
	jmpz mn_key
	jmp menu_close
mn_key:
	jsr key_get
	jmpz mn_done
	cpa #KEY_UP
	jpnz mn_k2
	jsr mn_up
	jmpr mn_keys
mn_k2:
	cpa #KEY_DOWN
	jpnz mn_k3
	jsr mn_dn
	jmpr mn_keys
mn_k3:
	cpa #KEY_LEFT
	jpnz mn_k4
	jsr mn_prev
	jmpr mn_keys
mn_k4:
	cpa #KEY_RIGHT
	jpnz mn_k5
	jsr mn_next
	jmpr mn_keys
mn_k5:
	cpa #KEY_ENTER
	jmpz menu_run
	cpa #' '
	jmpz menu_run
	cpa #KEY_ESC
	jmpz menu_close
	cpa #KEY_F10
	jmpz menu_close
	cpa #KEY_TAB
	jmpz menu_close
	jmpr mn_key
mn_done:
	rts

mn_up:
	lda menu_item
	jpnz mu_dec
	lda m_count
mu_dec:
	dec a
	sta menu_item
	SET8 dirty, 1
	rts
mn_dn:
	lda menu_item
	inc a
	ldb m_count
	cpa b
	jpnz md_set
	lda #0
md_set:
	sta menu_item
	SET8 dirty, 1
	rts
mn_prev:
	lda menu_id
	dec a
	jpnz mp_set
	lda #3
mp_set:
	jmp menu_open
mn_next:
	lda menu_id
	inc a
	cpa #4
	jpnz mp_set
	lda #1
	jmp menu_open

; menu_hit: hit_col, hit_row over an item of the open menu -> carry clear and
; A = the item
menu_hit:
	lda hit_col
	ldb m_x
	cpa b
	jpnc mh_no
	sub b
	cpa #MENU_W
	jpnc mh_x
	jmpr mh_no
mh_x:
	lda hit_row
	sub #2
	jmpc mh_no
	ldb m_count
	cpa b
	jpnc mh_yes
mh_no:
	sec
	rts
mh_yes:
	clc
	rts

; menu_run: close the menu and run its item's command
menu_run:
	jsr menu_item_ptr
	lda (dd)
	pha
	jsr menu_close
	pla
	jmp do_command

; menu_item_ptr: DD -> item menu_item of the open menu (after menu_load)
menu_item_ptr:
	jsr menu_load
	lda menu_item
	asl a
	asl a
	exd
	add c
	ldc a
	lda b
	adcz
	ldb a
	exd
	rts

; menu_draw_box: the box, and the highlighted item and title, on the board
menu_draw_box:
	jsr menu_load
	lda m_tcol                  ; the title
	sub #1
	sta dc_x
	lda #0
	sta dc_y
	lda m_tlen
	add #2
	sta dc_w
	lda #T_M_HI
	jsr hline
	lda m_x
	sta dc_x
	lda #1
	sta dc_y
	lda #MENU_W
	sta dc_w
	lda m_count
	add #2
	sta dc_h
	jsr box
	lda m_x                     ; the item
	inc a
	sta dc_x
	lda menu_item
	add #2
	sta dc_y
	lda #MENU_W - 2
	sta dc_w
	lda #T_M_HI
	jmp hline

; menu_draw_text: the items, with check marks
menu_draw_text:
	jsr menu_load
	lda #0
	sta mt_i
mt_item:
	lda mt_i                    ; this item's color
	ldb menu_item
	cpa b
	jpnz mt_dark
	lda #TXT_LIGHT
	jmpr mt_color
mt_dark:
	lda #TXT_DARK
mt_color:
	jsr text_set_color
	lda m_x
	inc a
	ldc mt_i
	inc c
	inc c
	jsr text_at
	lda menu_item               ; DD -> the item
	pha
	lda mt_i
	sta menu_item
	jsr menu_item_ptr
	pla
	sta menu_item
	inc dd
	lda (dd)                    ; the check mark
	jsr check_on
	jmpz mt_nocheck
	lda #'*'
	jmpr mt_check
mt_nocheck:
	lda #' '
mt_check:
	PUSHDD
	jsr text_putc
	PULLDD
	inc dd
	lda (dd)
	ldc a
	inc dd
	lda (dd)
	ldb a
	jsr text_print
	lda mt_i
	inc a
	sta mt_i
	ldb m_count
	cpa b
	jpnz mt_item
	rts

; draw_bar_titles: the menu titles in the menu bar, each in its final color
; (light for the open menu, on its highlight), so none is ever printed one
; color and then another, which would flicker
draw_bar_titles:
	lda menu_id
	sta bt_open
	lda #1
	sta menu_id
bt_title:
	jsr menu_load
	lda state                   ; this title's color: light if it's open
	cpa #ST_MENU
	jpnz bt_dark
	lda menu_id
	ldb bt_open
	cpa b
	jpnz bt_dark
	lda #TXT_LIGHT
	jmpr bt_color
bt_dark:
	lda #TXT_DARK
bt_color:
	jsr text_set_color
	lda m_tcol
	ldc #0
	jsr text_at
	lda m_tcol                  ; its text, from the bar's text
	sub #1
	add #bar_text & $FF
	ldc a
	lda #bar_text >> 8
	adcz
	ldb a
	lda m_tlen
	sta mt_n
bt_char:
	lda (bc)
	PUSHBC
	jsr text_putc
	PULLBC
	inc bc
	lda mt_n
	dec a
	sta mt_n
	jpnz bt_char
	lda menu_id
	inc a
	sta menu_id
	cpa #4
	jpnz bt_title
	lda bt_open
	sta menu_id
	rts

; check_on: A = a CHK_ kind -> A non-zero if that option is on
check_on:
	cpa #CHK_NONE
	jmpz co_off
	cpa #CHK_DRAW3
	jpnz co_2
	lda opt_flags
	and #OPT_DRAW3
	rts
co_2:
	cpa #CHK_HIRES
	jpnz co_3
	lda opt_flags
	and #OPT_HIRES
	rts
co_3:
	cpa #CHK_MUSIC
	jpnz co_4
	lda opt_flags
	and #OPT_NOMUSIC
	xor #OPT_NOMUSIC
	rts
co_4:
	lda opt_flags
	and #OPT_NOSOUND
	xor #OPT_NOSOUND
	rts
co_off:
	lda #0
	rts

; ---------------------------------------------------------------------------
; Dialogs
; ---------------------------------------------------------------------------
DLG_X       = 4
DLG_Y       = 5
DLG_W       = 32

; dialog_open: A = DLG_ kind
dialog_open:
	sta dlg_kind
	cpa #DLG_NAME
	jpnz do_info
	SET8 state, ST_NAME
	jmpr do_set
do_info:
	SET8 state, ST_DIALOG
do_set:
	SET8 sel_pile, NO_PILE
	SET8 dirty, 1
	jmp sfx_tick

dialog_close:
	SET8 state, ST_PLAY
	SET8 dirty, 1
	rts

; dialog_lines: A = the number of text lines in the open dialog
dialog_lines:
	lda dlg_kind
	cpa #DLG_HELP
	jpnz dl_2
	lda #help_n
	rts
dl_2:
	cpa #DLG_ABOUT
	jpnz dl_3
	lda #about_n
	rts
dl_3:
	cpa #DLG_SCORES
	jpnz dl_4
	lda #NSCORES + 3
	rts
dl_4:
	lda #6
	rts

dialog_draw_box:
	SET8 dc_x, DLG_X
	SET8 dc_y, DLG_Y
	SET8 dc_w, DLG_W
	jsr dialog_lines
	add #4
	sta dc_h
	jmp box

dialog_draw_text:
	lda #TXT_DARK
	jsr text_set_color
	lda dlg_kind
	cpa #DLG_HELP
	jpnz dt_2
	LDDD help_lines
	jmpr dt_list
dt_2:
	cpa #DLG_ABOUT
	jpnz dt_3
	LDDD about_lines
	jmpr dt_list
dt_3:
	cpa #DLG_SCORES
	jpnz dt_name
	jmp draw_scores
dt_name:
	jmp draw_name

; dt_list: DD -> a list of string addresses, ending with 0
dt_list:
	SET8 dt_row, DLG_Y + 2
dt_line:
	lda (dd)
	ldc a
	inc dd
	lda (dd)
	ldb a
	inc dd
	ora c
	jmpz dt_done
	PUSHDD
	PUSHBC
	lda #DLG_X + 2
	ldc dt_row
	jsr text_at
	PULLBC
	jsr text_print
	PULLDD
	lda dt_row
	inc a
	sta dt_row
	jmpr dt_line
dt_done:
	rts

help_lines:
	.word h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, 0
help_n = 12
h1:  .byte "          Pad    Keys", 0
h2:  .byte "Move      D-pad  Arrows", 0
h3:  .byte "Pick, put A      Space Enter", 0
h4:  .byte "Cancel    B      Esc", 0
h5:  .byte "Draw      X      D", 0
h6:  .byte "Send up   Y      F", 0
h7:  .byte "Undo      L      U", 0
h8:  .byte "Auto      R      A", 0
h9:  .byte "640x480   Select H", 0
h10: .byte "Menu      Start  Alt Tab F10", 0
h11: .byte "Mouse: click a card, then", 0
h12: .byte "its place. Right: foundation", 0

about_lines:
	.word a1, a2, a3, a4, a5, a6, a7, a8, 0
about_n = 8
a1:  .byte "Klondike", 0
a2:  .byte "An example for the", 0
a3:  .byte "MiSTeRocket SDK.", 0
a4:  .byte "", 0
a5:  .byte "Build the four foundations", 0
a6:  .byte "up by suit, Ace to King.", 0
a7:  .byte "Stack the columns down,", 0
a8:  .byte "red on black, black on red.", 0

; dialog_input: any button, key or click closes an information dialog
dialog_input:
	lda mouse_dx
	ora mouse_dx + 1
	ora mouse_dy
	ora mouse_dy + 1
	jmpz di_btn
	jsr pointer_on
di_btn:
	lda joy_pressed
	ora joy_pressed + 1
	ora mouse_pressed
	jmpz _far629_5
	jmp dialog_close
_far629_5:
	jsr key_get
	jmpz _far631_4
	jmp dialog_close
_far631_4:
	rts

; draw_scores: the table, with "You won" first after a win
draw_scores:
	lda #DLG_X + 2
	ldc #DLG_Y + 2
	jsr text_at
	lda won
	jmpz ds_title
	LDBC won_text
	jsr text_print
	LDBC_M score
	jsr text_dec16
	jmpr ds_table
ds_title:
	LDBC scores_text
	jsr text_print
ds_table:
	lda #0
	sta ds_i
	LDDD hs_table
ds_row:
	PUSHDD
	lda ds_i
	add #DLG_Y + 4
	ldc a
	lda #DLG_X + 4
	jsr text_at
	lda ds_i
	add #'1'
	jsr text_putc
	lda #'.'
	jsr text_putc
	lda #' '
	jsr text_putc
	PULLDD
	jsr print_name              ; DD moves past the name
	lda (dd)
	ldc a
	inc dd
	lda (dd)
	ldb a
	inc dd
	PUSHDD
	lda #6
	jsr text_dec16w
	PULLDD
	lda ds_i
	inc a
	sta ds_i
	cpa #NSCORES
	jpnz ds_row
	rts

won_text:    .byte "You won! Score ", 0
scores_text: .byte "High scores", 0

; print_name: the 8 characters at DD (DD moves past them)
print_name:
	lda #NAME_LEN
	sta pn_n
pn_loop:
	lda (dd)
	PUSHDD
	jsr text_putc
	PULLDD
	inc dd
	lda pn_n
	dec a
	sta pn_n
	jpnz pn_loop
	rts

; ---------------------------------------------------------------------------
; A win, and a name for the high scores
; ---------------------------------------------------------------------------
; game_won: the time bonus, the fanfare, then the name or the scores
game_won:
	lda secs + 1                ; 600 - seconds, if it's under 10 minutes
	jpnz gw_nobonus
	lda #600 & $FF
	sub secs
	ldc a
	lda #600 >> 8
	sbc secs + 1
	ldb a
	jmpc gw_nobonus
	jsr add_score
gw_nobonus:
	jsr sfx_win
	lda hs_table + (NSCORES - 1) * 10 + NAME_LEN    ; higher than the last?
	sub score
	lda hs_table + (NSCORES - 1) * 10 + NAME_LEN + 1
	sbc score + 1
	jpnc gw_scores              ; (no borrow: the last is as high)
	lda score
	ora score + 1
	jmpz gw_scores
	LDBC name                   ; the name: the last one entered
	LDDD last_name
	LDEE NAME_LEN
	jsr mem_copy
	SET8 name_pos, 0
	SET8 name_fresh, 1          ; the first key typed replaces the whole name
	lda #DLG_NAME
	jmp dialog_open
gw_scores:
	lda #DLG_SCORES
	jmp dialog_open

; draw_name: the name entry dialog
draw_name:
	lda #DLG_X + 2
	ldc #DLG_Y + 2
	jsr text_at
	LDBC won_text
	jsr text_print
	LDBC_M score
	jsr text_dec16
	lda #DLG_X + 2
	ldc #DLG_Y + 3
	jsr text_at
	LDBC new_high_text
	jsr text_print
	lda #DLG_X + 2
	ldc #DLG_Y + 5
	jsr text_at
	LDBC your_name_text
	jsr text_print
	LDDD name
	jsr print_name
	lda #DLG_X + 2 + 6          ; a mark under the letter being changed
	ldc #DLG_Y + 6              ; (the row cleared first: the mark moves)
	jsr text_at
	LDBC blank_name
	jsr text_print
	lda #DLG_X + 2 + 6
	add name_pos
	ldc #DLG_Y + 6
	jsr text_at
	lda #'^'
	jsr text_putc
	lda #DLG_X + 2
	ldc #DLG_Y + 7
	jsr text_at
	LDBC name_help_text
	jmp text_print

new_high_text:  .byte "A new high score!", 0
blank_name:     .byte "        ", 0
your_name_text: .byte "Name: ", 0
name_help_text: .byte "Type it, or D-pad. Enter/A", 0

; name_input: keys type the name; the D-pad picks letters; Enter, A, Start
; or a click puts it in the table
name_input:
	lda mouse_pressed
	and #1
	jmpz _far784_3
	jmp ni_done
_far784_3:
	lda joy_pressed + 1
	and #JOY_START
	jmpz _far787_2
	jmp ni_done
_far787_2:
	lda joy_pressed
	and #JOY_A
	jmpz _far790_1
	jmp ni_done
_far790_1:
	jsr joy_dirs
	sta pi_dirs
	and #JOY_UP
	jmpz ni_dn
	lda #1
	jsr name_step
ni_dn:
	lda pi_dirs
	and #JOY_DOWN
	jmpz ni_lt
	lda #$FF
	jsr name_step
ni_lt:
	lda pi_dirs
	and #JOY_LEFT
	jmpz ni_rt
	lda name_pos
	jmpz ni_rt
	dec a
	sta name_pos
	SET8 dirty, 1
ni_rt:
	lda pi_dirs
	and #JOY_RIGHT
	jmpz ni_keys
	lda name_pos
	cpa #NAME_LEN - 1
	jmpz ni_keys
	inc a
	sta name_pos
	SET8 dirty, 1
ni_keys:
	jsr key_get
	jmpz ni_end
	cpa #KEY_ENTER
	jmpz ni_done
	cpa #KEY_BACKSPACE
	jpnz ni_char
	SET8 name_fresh, 0
	lda name_pos                ; back a letter, clearing it
	jmpz ni_clear
	dec a
	sta name_pos
ni_clear:
	jsr name_char_ptr
	lda #' '
	sta (bc)
	SET8 dirty, 1
	jmpr ni_keys
ni_char:
	cpa #' '                    ; a character: upper case, then on
	jpnc ni_keys
	cpa #$7F
	jmpc ni_keys
	cpa #'a'
	jpnc ni_put
	cpa #'z' + 1
	jmpc ni_put
	sub #'a' - 'A'
ni_put:
	pha
	lda name_fresh              ; the first key: a new name
	jmpz ni_put_char
	SET8 name_fresh, 0
	SET8 name_pos, 0
	LDBC name
	lda #' '
	LDDD NAME_LEN
	jsr mem_fill
ni_put_char:
	jsr name_char_ptr
	pla
	sta (bc)
	lda name_pos
	cpa #NAME_LEN - 1
	jmpz ni_put_done
	inc a
	sta name_pos
ni_put_done:
	SET8 dirty, 1
	jmpr ni_keys
ni_end:
	rts
ni_done:
	jsr score_insert
	LDBC last_name
	LDDD name
	LDEE NAME_LEN
	jsr mem_copy
	jsr settings_save
	lda #DLG_SCORES
	jmp dialog_open

; name_step: A = +1 or -1: the letter at name_pos, through " A-Z0-9"
name_step:
	sta ns_step
	SET8 name_fresh, 0
	jsr name_char_ptr
	lda (bc)
	ldc a                       ; find it in the list (not there: the space)
	stc ns_char
	LDDD name_chars
	lda #0
	sta ns_i
ns_find:
	lda (dd)
	jmpz ns_found0
	ldb ns_char
	cpa b
	jmpz ns_found
	inc dd
	lda ns_i
	inc a
	sta ns_i
	jmpr ns_find
ns_found0:
	lda #0
	sta ns_i
ns_found:
	lda ns_i
	add ns_step
	jmpn ns_wrap_low
	cpa #NAME_CHARS
	jpnc ns_set
	lda #0
	jmpr ns_set
ns_wrap_low:
	lda #NAME_CHARS - 1
ns_set:
	add #name_chars & $FF
	ldc a
	lda #name_chars >> 8
	adcz
	ldb a
	lda (bc)
	pha
	jsr name_char_ptr
	pla
	sta (bc)
	SET8 dirty, 1
	rts

name_chars: .byte " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789", 0
NAME_CHARS = 37

; name_char_ptr: BC -> name[name_pos]
name_char_ptr:
	lda name_pos
	add #name & $FF
	ldc a
	lda #name >> 8
	adcz
	ldb a
	rts

; score_insert: name and score into the table, in order (the last drops off)
score_insert:
	LDDD hs_table + NAME_LEN    ; find the first lower score
	lda #0
	sta si_i
si_find:
	lda (dd)
	sta si_lo
	inc dd
	lda (dd)
	sta si_hi
	lda si_lo                   ; this one - the new score: a borrow if lower
	sub score
	lda si_hi
	sbc score + 1
	jmpc si_here
si_next:
	exd
	lda c
	add #NAME_LEN + 1
	ldc a
	lda b
	adcz
	ldb a
	exd
	lda si_i
	inc a
	sta si_i
	cpa #NSCORES
	jpnz si_find
	rts                         ; (not in the table)
si_here:
	; move entries si_i..3 down one, then put it at si_i
	lda si_i
	ldc #NAME_LEN + 2
	jsr mul8
	lda c
	add #hs_table & $FF
	ldc a
	lda b
	adc #hs_table >> 8
	ldb a
	STBC_M si_at
	lda #NSCORES - 1
	sub si_i
	jmpz si_put
	ldc #NAME_LEN + 2
	jsr mul8
	exe
	LDBC_M si_at                ; source: the entry
	ADD_TO_BC NAME_LEN + 2      ; destination: the next
	exd
	LDBC_M si_at
	exd                         ; BC = destination, DD = source, EE = length
	jsr mem_copy
si_put:
	LDBC_M si_at
	LDDD name
	LDEE NAME_LEN
	jsr mem_copy
	LDBC_M si_at
	ADD_TO_BC NAME_LEN
	lda score
	sta (bc)
	inc bc
	lda score + 1
	sta (bc)
	rts

; BC += a constant
.macro ADD_TO_BC n
	lda c
	add #(n) & $FF
	ldc a
	lda b
	adc #(n) >> 8
	ldb a
.endmacro

; ---------------------------------------------------------------------------
; Save RAM: "KLND", then the options, the last name and the high scores
; ---------------------------------------------------------------------------
signature:  .byte "KLND"
default_name: .byte "PLAYER  "

settings_load:
	LDBC signature
	jsr save_check
	jmpc sl_new
	LDBC opt_flags
	LDDD 4
	LDEE SAVE_BYTES
	jmp save_read
sl_new:
	lda #0                      ; no save yet: defaults
	sta opt_flags
	LDBC hs_table
	lda #0
	LDDD NSCORES * (NAME_LEN + 2)
	jsr mem_fill
	SET8 si_i, NSCORES          ; empty names: dashes
	LDBC hs_table
sl_names:
	lda #NAME_LEN
	sta pn_n
sl_dash:
	lda #'-'
	sta (bc)
	inc bc
	lda pn_n
	dec a
	sta pn_n
	jpnz sl_dash
	inc bc
	inc bc
	lda si_i
	dec a
	sta si_i
	jpnz sl_names
	LDBC last_name
	LDDD default_name
	LDEE NAME_LEN
	jsr mem_copy
	LDBC signature
	jsr save_format
	; (and write the defaults)

settings_save:
	LDBC 4
	LDDD opt_flags
	LDEE SAVE_BYTES
	jmp save_write
