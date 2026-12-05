; System demo for MiSTeRocket: phase 4's DMA, Save RAM, NMI timer and mouse
;
; Shows how many times the program has started and how many clicks it has
; counted, both kept in Save RAM, so they carry on from where they were the
; next time it is loaded (the core writes Save RAM to the SD card by itself,
; half a second after each change). Also shows:
;   - the seconds since it started, counted by an NMI every 10 ms
;   - a cursor sprite that follows the mouse (or the D-pad)
; Click (the left mouse button, or A) to count a click.
; DMA copies the font into VRAM, clears the screen and draws the cursor.
;
; Build from the repository root:
;   r88asm -I sdk -o demo/system.R88 demo/system.asm
;
; It uses the SDK (sdk/README.md) for startup, interrupts, the text layer,
; input and sprites. The variables stay at $2000, where sim/tb_system.sv
; looks for them.

; The text layer: layer 0, its map at VRAM $0000 and the font at $1000
TEXT_LAYER  = 0
TEXT_MAP    = $0000
TEXT_FONT   = $1000

.include "sdk.inc"

CURSOR_AT   = $2000         ; the cursor: 8x8, 8 bpp, in VRAM
SAVE        = $8000         ; Save RAM, through slot 4

; Save RAM layout
SAVE_MAGIC  = SAVE          ; "MR" once the counts are set up
SAVE_STARTS = SAVE+2        ; 2 bytes
SAVE_CLICKS = SAVE+4        ; 2 bytes

BG          = 2             ; palette indexes
WHITE       = 1             ; text in palette offset 0
YELLOW      = 4

MAX_X       = 320 - 8       ; the cursor's limits
MAX_Y       = 240 - 8

; Variables (at fixed addresses: the testbench reads them)
VARS        = $2000
hund        = VARS+1        ; hundredths of a second, counted by the NMI
secs        = VARS+2        ; 2 bytes: seconds
pos_x       = VARS+4        ; 2 bytes: the cursor
pos_y       = VARS+6        ; 2 bytes
prev_btn    = VARS+8        ; buttons last frame (bit 0: click)

; Draw a zero-terminated string at a tile row and column
.macro TEXT string, trow, tcol
	lda #tcol
	ldc #trow
	jsr text_at
	LDBC string
	jsr text_print
.endmacro

; Print a 16-bit variable in decimal, 5 characters wide, at a row and column
.macro NUMBER var, trow, tcol
	lda #tcol
	ldc #trow
	jsr text_at
	LDBC_M var
	lda #5
	jsr text_dec16w
.endmacro

; DD = pos_x, EE = pos_y, for spr_set and spr_move (keeps BC)
.macro LD_POS
	exd
	ldc pos_x
	ldb pos_x+1
	exd
	exe
	ldc pos_y
	ldb pos_y+1
	exe
.endmacro

main:
	MAP 4, PAGE_SAVE            ; slot 4: Save RAM

	lda #0                      ; SDRAM is not cleared, so set every variable
	sta hund
	sta secs
	sta secs+1
	sta prev_btn
	SET16 pos_x, 156
	SET16 pos_y, 116

	; Save RAM: set up the counts the first time, then count this start
	lda SAVE_MAGIC
	cpa #'M'
	jpnz new_save
	lda SAVE_MAGIC+1
	cpa #'R'
	jmpz have_save
new_save:
	lda #0
	sta SAVE_STARTS
	sta SAVE_STARTS+1
	sta SAVE_CLICKS
	sta SAVE_CLICKS+1
	SET8 SAVE_MAGIC, 'M'
	SET8 SAVE_MAGIC+1, 'R'
have_save:
	INC16 SAVE_STARTS

	; The screen: white text on a dark blue backdrop, a yellow cursor
	SET8 VID_CTRL, 0
	lda #WHITE
	LDBC white
	jsr pal_set
	lda #YELLOW
	LDBC yellow
	jsr pal_set
	lda #BG
	LDBC dark_blue
	jsr pal_set
	SET8 VID_BACKDROP, BG

	; The text layer: the SDK copies the font in and clears the map by DMA
	jsr text_init
	lda #0                      ; palette offset 0: index 1, white
	jsr text_set_color

	; DMA: the cursor, a yellow square with a white diagonal (a fill with a
	; step of 9 bytes: one row down and one pixel right)
	lda #0
	LDBC CURSOR_AT
	LDDD 64
	LDEE YELLOW
	jsr vram_fill
	SET16 DMA_DST, CURSOR_AT & $1FFF   ; the offset is 13 bits: VRAM $2000
	SET16 DMA_DST_PAGE, PAGE_VRAM + (CURSOR_AT >> 13) ; is page 1, offset 0
	SET16 DMA_DST_STEP, 9
	SET24 DMA_LEN, 8
	SET8 DMA_FILL, 1
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	jsr dma_wait
	SET16 DMA_DST_STEP, 1

	TEXT title_text, 3, 8
	TEXT starts_text, 7, 4
	TEXT clicks_text, 8, 4
	TEXT secs_text, 10, 4
	TEXT mouse_text, 11, 4
	TEXT help1_text, 15, 4
	TEXT help2_text, 16, 4
	TEXT help3_text, 17, 4

	; Sprite 0: the cursor, above everything
	SET16 R0, CURSOR_AT / 32
	SET8 R1, SPR_8BPP|SPR_W8|SPR_H8
	SET8 R2, SPR_ON|SPR_FRONT
	LDBC 0
	LD_POS
	jsr spr_set
	SET8 VID_CTRL, VID_L0|VID_SPRITES

	; The NMI timer: every 10 ms
	LDBC nmi
	LDDD 10000
	lda #0
	jsr nmi_start

	jsr input_update            ; drop any mouse movement from before

loop:
	jsr wait_frame
	jsr input_update
	jsr move_cursor
	jsr check_click
	NUMBER SAVE_STARTS, 7, 20
	NUMBER SAVE_CLICKS, 8, 20
	NUMBER secs, 10, 20
	NUMBER pos_x, 11, 20
	NUMBER pos_y, 11, 27
	jmp loop

; Every 10 ms: count hundredths and seconds
nmi:
	lda hund
	inc a
	cpa #100
	jpnz nmi_done
	INC16 secs
	lda #0
nmi_done:
	sta hund
	rts

; ---------------------------------------------------------------------------
; move_cursor: add the mouse's movement and the D-pad, keep it on screen,
; and put sprite 0 there
; ---------------------------------------------------------------------------
move_cursor:
	lda mouse_dx
	add pos_x
	sta pos_x
	lda mouse_dx+1
	adc pos_x+1
	sta pos_x+1
	lda mouse_dy
	add pos_y
	sta pos_y
	lda mouse_dy+1
	adc pos_y+1
	sta pos_y+1

	lda joy_held                ; the D-pad: 2 pixels a frame
	and #JOY_RIGHT
	jmpz mc_left
	ADD16 pos_x, 2
mc_left:
	lda joy_held
	and #JOY_LEFT
	jmpz mc_down
	ADD16 pos_x, -2 & $FFFF
mc_down:
	lda joy_held
	and #JOY_DOWN
	jmpz mc_up
	ADD16 pos_y, 2
mc_up:
	lda joy_held
	and #JOY_UP
	jmpz mc_clamp
	ADD16 pos_y, -2 & $FFFF

mc_clamp:
	lda pos_x+1                 ; X: below 0 -> 0, past MAX_X -> MAX_X
	and #$80
	jmpz mc_x_max
	SET16 pos_x, 0
mc_x_max:
	lda pos_x                   ; (no borrow from pos_x - (MAX_X + 1): too far)
	sub #(MAX_X + 1).low
	lda pos_x+1
	sbc #(MAX_X + 1).high
	jmpc mc_y
	SET16 pos_x, MAX_X
mc_y:
	lda pos_y+1
	and #$80
	jmpz mc_y_max
	SET16 pos_y, 0
mc_y_max:
	lda pos_y
	sub #(MAX_Y + 1).low
	lda pos_y+1
	sbc #(MAX_Y + 1).high
	jmpc mc_put
	SET16 pos_y, MAX_Y
mc_put:
	LDBC 0
	LD_POS
	jmp spr_move

; ---------------------------------------------------------------------------
; check_click: count each new press of the left mouse button or A, in Save RAM
; ---------------------------------------------------------------------------
check_click:
	lda joy_held
	and #JOY_A
	jmpz cc_mouse
	lda #1
cc_mouse:
	ora mouse_btn               ; bit 0: the left button
	and #1
	ldb a
	xor prev_btn                ; a new press: now 1, before 0
	and b
	stb prev_btn
	jmpz cc_done
	INC16 SAVE_CLICKS
cc_done:
	rts

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
white:       .byte $FF, $FF, $FF
yellow:      .byte $FF, $FF, $20
dark_blue:   .byte $10, $18, $48
title_text:  .byte "MiSTeRocket System Demo", 0
starts_text: .byte "Times started:", 0
clicks_text: .byte "Clicks saved:", 0
secs_text:   .byte "Seconds (NMI):", 0
mouse_text:  .byte "Cursor X, Y:", 0
help1_text:  .byte "Click (mouse or A) to count.", 0
help2_text:  .byte "The counts are saved to the", 0
help3_text:  .byte "SD card, and kept next time.", 0

.include "sdk.asm"
