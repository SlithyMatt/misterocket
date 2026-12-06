; Klondike solitaire for MiSTeRocket: an example program for the SDK
;
; Build from the repository root:
;   r88asm -I sdk -o klondike.R88 examples/klondike/klondike.asm
; and run it on a MiSTer, or with emu/mremu. See README.md here for how to
; play.
;
; It uses most of the SDK: its startup and frame waits, the text layer (with
; its font doubled for 640x480), input from the controllers, the mouse and the
; keyboard, DMA copies and fills, the palette and a sprite, the YM2151 and PSG
; for music, PCM samples for sound effects, and Save RAM for the high scores
; and options.
;
; Files:
;   gfx.asm      tiles, fonts, palette, the pointer, the two video modes
;   board.asm    drawing the board and the text
;   rules.asm    the cards, the rules, scoring, undo
;   control.asm  controls while playing, and the commands
;   menu.asm     menus, dialogs, high scores and Save RAM
;   audio.asm    music and sound effects
;
; Memory: the program from $0000; slots 4-5 are scratch SDRAM while the
; graphics are made; the variables, and a copy of layer 0's map, from
; SDK_RAM ($E000).

TEXT_LAYER  = 1                 ; the SDK's text layer is layer 1, over the cards
.include "sdk.inc"

main:
	jsr gfx_init
	LDBC face_t                 ; the card face's template
	LDDD face_init
	LDEE 20
	jsr mem_copy
	jsr settings_load
	jsr audio_init
	SET8 state, ST_PLAY
	SET8 show_cursor, 1
	lda #0
	sta ptr_on
	jsr apply_mode
	jsr new_game

loop:
	jsr wait_frame
	lda mode_change             ; a new video mode: at the start of the blank
	jmpz lp_upload
	SET8 mode_change, 0
	jsr apply_mode
lp_upload:
	lda upload                  ; the board drawn last frame: to VRAM
	jmpz lp_input
	SET8 upload, 0
	jsr board_upload
	jsr render_text
lp_input:
	jsr input_update
	lda ptr_on                  ; the pointer follows the mouse
	jmpz lp_state
	jsr pointer_on
lp_state:
	lda state
	cpa #ST_PLAY
	jpnz lp_menu
	jsr play_input
	jmpr lp_tick
lp_menu:
	cpa #ST_MENU
	jpnz lp_dialog
	jsr menu_input
	jmpr lp_tick
lp_dialog:
	cpa #ST_DIALOG
	jpnz lp_name
	jsr dialog_input
	jmpr lp_tick
lp_name:
	jsr name_input
lp_tick:
	jsr music_tick
	jsr clock_tick
	lda dirty
	jmpz loop
	SET8 dirty, 0
	jsr render_board
	SET8 upload, 1
	jmp loop

; clock_tick: the game's time, in seconds, while it's being played
clock_tick:
	lda won
	jpnz ck_done
	lda sec_frames
	inc a
	sta sec_frames
	cpa #60
	jpnz ck_done
	lda #0
	sta sec_frames
	INC16 secs
	SET8 dirty, 1
ck_done:
	rts

.include "gfx.asm"
.include "board.asm"
.include "rules.asm"
.include "control.asm"
.include "menu.asm"
.include "audio.asm"
.include "sdk.asm"

; ---------------------------------------------------------------------------
; Variables
; ---------------------------------------------------------------------------
.org SDK_RAM
; The cards (piles, plen and score together: undo copies them)
piles:      .res NPILES * PSIZE
plen:       .res NPILES
score:      .res 2
undo_buf:   .res UNDO_BYTES
undo_ok:    .res 1
deck:       .res 52

; Saved in Save RAM (together, in this order)
opt_flags:  .res 1
last_name:  .res NAME_LEN
hs_table:   .res NSCORES * (NAME_LEN + 2)

board:      .res BOARD_BYTES    ; layer 0's map
face_t:     .res 20             ; a card face's tiles

state:      .res 1
text_shown: .res 1              ; what the text below the menu bar shows
rt_tmp:     .res 1
dirty:      .res 1              ; the board needs drawing
upload:     .res 1              ; the board is drawn and waiting for VRAM
mode_change: .res 1
px_shift:   .res 1              ; pixels to tiles: >> 3, or 4 in 640x480
ptr_on:     .res 1              ; the mouse pointer is showing
ptr_gfx:    .res 2
ptr_attr:   .res 1
show_cursor: .res 1             ; the controller's and keyboard's cursor
won:        .res 1
secs:       .res 2
sec_frames: .res 1
sel_pile:   .res 1              ; picked-up cards: pile, index (NO_PILE: none)
sel_idx:    .res 1
cur_pile:   .res 1              ; the cursor: pile, index
cur_idx:    .res 1
rep_cnt:    .res 1
alt_prev:   .res 1              ; Alt was down at the last look

; Working variables
g_count:    .res 2
g_bptr:     .res 2
g_gptr:     .res 2
g_fill:     .res 1
g_edge:     .res 1
g_glyph:    .res 1
g_gcol:     .res 1
g_row:      .res 1
g_bbits:    .res 1
g_gbits:    .res 1
g_mask:     .res 1
g_n:        .res 1
g_byte:     .res 1
g_tmp:      .res 1
dc_x:       .res 1
dc_y:       .res 1
dc_w:       .res 1
dc_w2:      .res 1
dc_h:       .res 1
dc_card:    .res 1
dc_pal:     .res 1
dc_tmp:     .res 1
dc_row:     .res 1
dc_rows:    .res 1
dc_cols:    .res 1
dc_hi:      .res 1
box_l:      .res 1
box_m:      .res 1
box_r:      .res 1
bl_t:       .res 1
rb_pile:    .res 1
rb_idx:     .res 1
rb_len:     .res 1
rb_n:       .res 1
pp_tmp:     .res 1
pp_idx:     .res 1
pp_pile:    .res 1
pp_card:    .res 1
ng_i:       .res 1
ng_j:       .res 1
ng_t:       .res 1
ng_tmp:     .res 1
ng_tmp2:    .res 1
cf_card:    .res 1
cf_top:     .res 1
cf_tmp:     .res 1
cf_last:    .res 1
mv_src:     .res 1
mv_idx:     .res 1
mv_dst:     .res 1
mv_len:     .res 1
mv_cnt:     .res 1
mv_card:    .res 1
mv_k:       .res 1
ds_n:       .res 1
tf_pile:    .res 1
af_pile:    .res 1
af_moved:   .res 1
pi_dirs:    .res 1
pk_key:     .res 1
da_a:       .res 1
mi_btn:     .res 1
hit_kind:   .res 1
hit_col:    .res 1
hit_row:    .res 1
hit_slot:   .res 1
hit_pile:   .res 1
hit_idx:    .res 1
ht_last:    .res 1
to_n:       .res 1
menu_id:    .res 1
menu_item:  .res 1
mp_tmp:     .res 1
m_tcol:     .res 1
m_tlen:     .res 1
m_x:        .res 1
m_count:    .res 1
mt_n:       .res 1
mt_i:       .res 1
bt_open:    .res 1
dlg_kind:   .res 1
dt_row:     .res 1
ds_i:       .res 1
pn_n:       .res 1
name:       .res NAME_LEN
name_pos:   .res 1
name_fresh: .res 1
ns_step:    .res 1
ns_char:    .res 1
ns_i:       .res 1
si_i:       .res 1
si_lo:      .res 1
si_hi:      .res 1
si_at:      .res 2
ai_n:       .res 2
ai_i:       .res 2
ai_every:   .res 1
ai_k:       .res 1
ai_mask:    .res 1
ai_tmp:     .res 1
sfx_ch:     .res 1
riffle:     .res 1
jingle:     .res 1
mu_step:    .res 1
mu_timer:   .res 1
mu_env:     .res 1
mu_hat:     .res 1
mu_tmp:     .res 1
mu_ptr:     .res 2
mu_ch:      .res 1
vars_end:
.if vars_end > SDK_STACK - $200
.error "the variables run into the stack"
.endif
