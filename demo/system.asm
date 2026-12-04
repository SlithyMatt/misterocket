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
; Build from the repository root (the definitions first, the font last):
;   r88asm -o demo/system.R88 sdk/misterocket.inc demo/system.asm sdk/font8x8.asm
;
; Memory while running:
;   slot 0     $0000-$1FFF  this program
;   slot 1     $2000-$3FFF  variables and the stack (SDRAM)
;   slots 2-3  $4000-$7FFF  VRAM $0000-$3FFF: the text map, the font, the cursor
;   slot 4     $8000-$9FFF  Save RAM page 0
;   slot 6     $C000-$DFFF  the VDP tables (sprites at $C000, palette at $C400)

SPRITES     = $C000
PALETTE     = $C400
VRAM_CPU    = $4000
TEXT_MAP    = $0000         ; layer 0: 64x32 map
FONT_AT     = $1000         ; layer 0 tiles: the font, 1 bpp
CURSOR_AT   = $2000         ; the cursor: 8x8, 8 bpp
SAVE        = $8000         ; Save RAM, through slot 4

; Save RAM layout
SAVE_MAGIC  = SAVE          ; "MR" once the counts are set up
SAVE_STARTS = SAVE+2        ; 2 bytes
SAVE_CLICKS = SAVE+4        ; 2 bytes

BG          = 2             ; palette indexes
YELLOW      = 4

MAX_X       = 320 - 8       ; the cursor's limits
MAX_Y       = 240 - 8

; Variables
VARS        = $2000
frame_flag  = VARS          ; set by the frame interrupt
hund        = VARS+1        ; hundredths of a second, counted by the NMI
secs        = VARS+2        ; 2 bytes: seconds
pos_x       = VARS+4        ; 2 bytes: the cursor
pos_y       = VARS+6        ; 2 bytes
prev_btn    = VARS+8        ; buttons last frame (bit 0: click)
num         = VARS+9        ; 2 bytes: print_num's value
digit       = VARS+11       ; print_num: a digit has been printed
count_d     = VARS+12       ; print_num: this digit
low         = VARS+13       ; print_num: the low byte of a difference
STACK_TOP   = $4000

.macro LDBC value
	ldb #(value).high
	ldc #(value).low
.endmacro

.macro LDDD value
	LDBC value
	exd
.endmacro

.macro SET8 reg, value
	lda #value
	sta reg
.endmacro

.macro SET16 reg, value
	lda #(value).low
	sta reg
	lda #(value).high
	sta reg+1
.endmacro

.macro SET24 reg, value
	SET16 reg, value
	lda #(value) >> 16
	sta reg+2
.endmacro

; Draw a zero-terminated string at a tile row and column
.macro TEXT string, trow, tcol
	LDDD VRAM_CPU + TEXT_MAP + (trow) * 128 + (tcol) * 2
	LDBC string
	jsr draw_text
.endmacro

; Print a 16-bit variable in decimal at a tile row and column
.macro NUMBER var, trow, tcol
	lda var
	sta num
	lda var+1
	sta num+1
	LDDD VRAM_CPU + TEXT_MAP + (trow) * 128 + (tcol) * 2
	jsr print_num
.endmacro

.org $0000
start:
	sei
	lds STACK_TOP

	SET16 VEC_IRQ, irq
	SET16 VEC_NMI, nmi

	SET16 MMU_SLOT2, PAGE_VRAM  ; slots 2-3: VRAM pages 0-1
	SET16 MMU_SLOT3, PAGE_VRAM+1
	SET16 MMU_SLOT4, PAGE_SAVE  ; slot 4: Save RAM
	SET16 MMU_SLOT6, PAGE_VDP_TABLES

	lda #0                      ; SDRAM is not cleared, so set every variable
	sta frame_flag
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
	lda SAVE_STARTS
	add #1
	sta SAVE_STARTS
	lda SAVE_STARTS+1
	adcz
	sta SAVE_STARTS+1

	; The screen: white text on a dark blue backdrop, a yellow cursor
	SET8 VID_CTRL, 0
	lda #$FF
	sta PALETTE + 1 * 4
	sta PALETTE + 1 * 4 + 1
	sta PALETTE + 1 * 4 + 2
	sta PALETTE + YELLOW * 4
	sta PALETTE + YELLOW * 4 + 1
	SET8 PALETTE + YELLOW * 4 + 2, $20
	SET8 PALETTE + BG * 4, $10
	SET8 PALETTE + BG * 4 + 1, $18
	SET8 PALETTE + BG * 4 + 2, $48
	SET8 VID_BACKDROP, BG

	; DMA: the font from this program into VRAM
	SET16 DMA_SRC, font8x8 & $1FFF
	SET16 DMA_SRC_PAGE, font8x8 >> 13
	SET16 DMA_DST, FONT_AT
	SET16 DMA_DST_PAGE, PAGE_VRAM
	SET16 DMA_SRC_STEP, 1
	SET16 DMA_DST_STEP, 1
	SET16 DMA_LEN, 95 * 8
	SET8 DMA_LEN+2, 0
	SET8 DMA_CTRL, 0
	SET8 DMA_START, 1
	jsr dma_wait

	; DMA: clear the text map (64 x 32 tiles, 2 bytes each), filling with 0
	SET16 DMA_DST, TEXT_MAP
	SET16 DMA_DST_PAGE, PAGE_VRAM
	SET16 DMA_LEN, 64 * 32 * 2
	SET8 DMA_FILL, 0
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	jsr dma_wait

	; DMA: the cursor, a yellow square with a white diagonal (a fill with a
	; step of 9 bytes: one row down and one pixel right)
	SET16 DMA_DST, CURSOR_AT & $1FFF   ; the offset is 13 bits: VRAM $2000
	SET16 DMA_DST_PAGE, PAGE_VRAM + (CURSOR_AT >> 13) ; is page 1, offset 0
	SET16 DMA_LEN, 64
	SET8 DMA_FILL, YELLOW
	SET8 DMA_START, 1
	jsr dma_wait
	SET16 DMA_DST, CURSOR_AT & $1FFF
	SET16 DMA_DST_STEP, 9
	SET16 DMA_LEN, 8
	SET8 DMA_FILL, 1
	SET8 DMA_START, 1
	jsr dma_wait

	TEXT title_text, 3, 8
	TEXT starts_text, 7, 4
	TEXT clicks_text, 8, 4
	TEXT secs_text, 10, 4
	TEXT mouse_text, 11, 4
	TEXT help1_text, 15, 4
	TEXT help2_text, 16, 4
	TEXT help3_text, 17, 4
	SET8 L0_CTRL, LAYER_1BPP|LAYER_MAPW64|LAYER_MAPH32
	SET24 L0_MAP, TEXT_MAP
	SET24 L0_TILES, FONT_AT

	; Sprite 0: the cursor, above everything
	SET16 SPRITES + SPR_GFX, CURSOR_AT / 32
	SET8 SPRITES + SPR_ATTR, SPR_8BPP|SPR_W8|SPR_H8
	SET8 SPRITES + SPR_PAL, $B0
	SET8 VID_CTRL, VID_L0|VID_SPRITES

	; The NMI timer: every 10 ms
	SET16 NMI_PERIOD, 10000
	SET8 NMI_PERIOD+2, 0
	SET8 NMI_CTRL, 1

	lda MOUSE_X                 ; drop any movement from before
	lda MOUSE_Y

	SET8 IRQ_ENABLE, IRQ_FRAME
	cli

main:
	hlt
	lda frame_flag
	jmpz main
	lda #0
	sta frame_flag
	jsr move_cursor
	jsr check_click
	NUMBER SAVE_STARTS, 7, 20
	NUMBER SAVE_CLICKS, 8, 20
	NUMBER secs, 10, 20
	NUMBER pos_x, 11, 20
	NUMBER pos_y, 11, 27
	jmp main

irq:
	SET8 IRQ_STATUS, IRQ_FRAME  ; the only interrupt enabled
	SET8 frame_flag, 1
	rti

; Every 10 ms: count hundredths and seconds
nmi:
	lda hund
	inc a
	cpa #100
	jpnz nmi_done
	lda secs
	add #1
	sta secs
	lda secs+1
	adcz
	sta secs+1
	lda #0
nmi_done:
	sta hund
	rti

; ---------------------------------------------------------------------------
; move_cursor: add the mouse's movement and the D-pad, keep it on screen,
; and put sprite 0 there
; ---------------------------------------------------------------------------
move_cursor:
	lda MOUSE_X                 ; the low byte first: it latches the high
	add pos_x
	sta pos_x
	lda MOUSE_X+1
	adc pos_x+1
	sta pos_x+1
	lda MOUSE_Y
	add pos_y
	sta pos_y
	lda MOUSE_Y+1
	adc pos_y+1
	sta pos_y+1

	lda JOY0_L                  ; the D-pad: 2 pixels a frame
	and #JOY_RIGHT
	jmpz mc_left
	lda pos_x
	add #2
	sta pos_x
	lda pos_x+1
	adcz
	sta pos_x+1
mc_left:
	lda JOY0_L
	and #JOY_LEFT
	jmpz mc_down
	lda pos_x
	sub #2
	sta pos_x
	lda pos_x+1
	sbcz
	sta pos_x+1
mc_down:
	lda JOY0_L
	and #JOY_DOWN
	jmpz mc_up
	lda pos_y
	add #2
	sta pos_y
	lda pos_y+1
	adcz
	sta pos_y+1
mc_up:
	lda JOY0_L
	and #JOY_UP
	jmpz mc_clamp
	lda pos_y
	sub #2
	sta pos_y
	lda pos_y+1
	sbcz
	sta pos_y+1

mc_clamp:
	lda pos_x+1                 ; X: below 0 -> 0, past MAX_X -> MAX_X
	and #$80
	jmpz mc_x_max
	lda #0
	sta pos_x
	sta pos_x+1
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
	lda #0
	sta pos_y
	sta pos_y+1
mc_y_max:
	lda pos_y
	sub #(MAX_Y + 1).low
	lda pos_y+1
	sbc #(MAX_Y + 1).high
	jmpc mc_put
	SET16 pos_y, MAX_Y
mc_put:
	lda pos_x
	sta SPRITES + SPR_X
	lda pos_x+1
	sta SPRITES + SPR_X + 1
	lda pos_y
	sta SPRITES + SPR_Y
	lda pos_y+1
	sta SPRITES + SPR_Y + 1
	rts

; ---------------------------------------------------------------------------
; check_click: count each new press of the left mouse button or A, in Save RAM
; ---------------------------------------------------------------------------
check_click:
	lda JOY0_L
	and #JOY_A
	jmpz cc_mouse
	lda #1
cc_mouse:
	ora MOUSE_BTN               ; bit 0: the left button
	and #1
	ldb a
	xor prev_btn                ; a new press: now 1, before 0
	and b
	stb prev_btn
	jmpz cc_done
	lda SAVE_CLICKS
	add #1
	sta SAVE_CLICKS
	lda SAVE_CLICKS+1
	adcz
	sta SAVE_CLICKS+1
cc_done:
	rts

; ---------------------------------------------------------------------------
; print_num: num in decimal, 5 digits with leading spaces, at DD in the map
; ---------------------------------------------------------------------------
print_num:
	LDBC powers
	lda #0
	sta digit
pn_power:
	lda #0
	sta count_d
pn_sub:
	lda num                     ; num - power: no borrow, so count it
	sub (bc)
	sta low
	inc bc                      ; (INC BC leaves the carry)
	lda num+1
	sbc (bc)
	jmpc pn_less
	sta num+1
	lda low
	sta num
	dec bc
	lda count_d
	inc a
	sta count_d
	jmpr pn_sub
pn_less:
	inc bc                      ; BC: the next power
	lda count_d
	jpnz pn_digit
	lda digit                   ; a 0 before any other digit is a space,
	jpnz pn_zero
	lda (bc)                    ; unless it is the last (the table ends with 0)
	jmpz pn_zero
	lda #0
	jmpr pn_store
pn_zero:
	lda #'0' - $20
	jmpr pn_store
pn_digit:
	add #'0' - $20
	pha                         ; (not through B: BC is the table pointer)
	lda #1
	sta digit
	pla
pn_store:
	sta (dd)
	inc dd
	lda #0
	sta (dd)
	inc dd
	lda (bc)
	jpnz pn_power
	rts

; ---------------------------------------------------------------------------
; draw_text: the zero-terminated string at BC, at DD in the map
; ---------------------------------------------------------------------------
draw_text:
	lda (bc)
	jmpz dt_done
	sub #$20                    ; the font starts at the space
	sta (dd)
	inc dd
	lda #0
	sta (dd)
	inc dd
	inc bc
	jmpr draw_text
dt_done:
	rts

; ---------------------------------------------------------------------------
; dma_wait: until the DMA transfer is done
; ---------------------------------------------------------------------------
dma_wait:
	lda DMA_START
	and #DMA_BUSY
	jpnz dma_wait
	rts

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
; (at a fixed address: the assembler shortens an immediate that is 0, so a table
; whose address moved with the code could make the addresses never settle)
.org $1000
powers:      .word 10000, 1000, 100, 10, 1
             .byte 0
title_text:  .byte "MiSTeRocket System Demo", 0
starts_text: .byte "Times started:", 0
clicks_text: .byte "Clicks saved:", 0
secs_text:   .byte "Seconds (NMI):", 0
mouse_text:  .byte "Cursor X, Y:", 0
help1_text:  .byte "Click (mouse or A) to count.", 0
help2_text:  .byte "The counts are saved to the", 0
help3_text:  .byte "SD card, and kept next time.", 0
