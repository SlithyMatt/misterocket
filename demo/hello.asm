; Hello, World! for MiSTeRocket
;
; A smoke test for the core. It shows three lines of text in the middle of
; the screen:
;   - "Hello, World!" changes color every 8 frames, which shows that the frame
;     interrupt and palette writes are working;
;   - every new button press on any controller, and every key press on the
;     keyboard, changes the background color, which shows that input is
;     working.
;
; Build from the repository root (the definitions first, the font last):
;   r88asm -o demo/hello.R88 sdk/misterocket.inc demo/hello.asm sdk/font8x8.asm
;
; Memory while running:
;   slot 0     $0000-$1FFF  this program, its variables and the stack (SDRAM)
;   slots 2-5  $4000-$BFFF  VRAM pages 2-5, so the CPU address is the VRAM address
;   slot 6     $C000-$DFFF  VDP tables: the palette is at $C400

; Palette indexes
BG_COLOR    = 0             ; VRAM is cleared to 0, so this fills the screen
TITLE_COLOR = 1
TEXT_COLOR  = 2

PALETTE     = $C400         ; entry n at PALETTE + 4n: red, green, blue
ROW         = 320           ; bytes per screen line

; Screen addresses (y * 320 + x) of the three lines, centered
NAME_AT     = 88 * ROW + (SCREEN_WIDTH - 11 * 8) / 2
HELLO_AT    = 112 * ROW + (SCREEN_WIDTH - 13 * 8) / 2
INFO_AT     = 136 * ROW + (SCREEN_WIDTH - 21 * 8) / 2

; Variables
VARS        = $1D00
str_ptr     = VARS          ; 2 bytes: next character of the string being drawn
scr_ptr     = VARS+2        ; 2 bytes: screen address of the next character
color       = VARS+4        ; palette index of the string being drawn
bits        = VARS+5        ; font row being drawn
count       = VARS+6        ; pixels left in the row
rows        = VARS+7        ; rows left in the character
frame       = VARS+8        ; frames since the start (wraps)
bg_index    = VARS+9        ; background color, 0-7
prev_input  = VARS+10       ; controller buttons at the last frame
key_release = VARS+11       ; non-zero after $F0: the next key code is a release
STACK_TOP   = $1E00

; Draw a zero-terminated string at a screen address in a palette color
.macro PRINT string, addr, colr
	lda #string.low
	sta str_ptr
	lda #string.high
	sta str_ptr+1
	lda #addr.low
	sta scr_ptr
	lda #addr.high
	sta scr_ptr+1
	lda #colr
	sta color
	jsr draw_string
.endmacro

.org $0000
start:
	sei
	lds STACK_TOP

	lda #irq.low                ; this program's IRQ handler
	sta VEC_IRQ
	lda #irq.high
	sta VEC_IRQ+1

	lda #2                      ; slots 2-5: VRAM pages 2-5
	sta MMU_SLOT2
	lda #3
	sta MMU_SLOT3
	lda #4
	sta MMU_SLOT4
	lda #5
	sta MMU_SLOT5
	lda #PAGE_VRAM.high
	sta MMU_SLOT2+1
	sta MMU_SLOT3+1
	sta MMU_SLOT4+1
	sta MMU_SLOT5+1
	lda #PAGE_VDP_TABLES.low    ; slot 6: palette
	sta MMU_SLOT6
	lda #PAGE_VDP_TABLES.high
	sta MMU_SLOT6+1

	lda #0                      ; SDRAM is not cleared, so set every variable
	sta frame
	sta bg_index
	sta prev_input
	sta key_release

	jsr set_background
	jsr set_title_color
	lda #$FF                    ; the other text is white
	sta PALETTE + TEXT_COLOR * 4
	sta PALETTE + TEXT_COLOR * 4 + 1
	sta PALETTE + TEXT_COLOR * 4 + 2

	PRINT name_text, NAME_AT, TEXT_COLOR
	PRINT hello_text, HELLO_AT, TITLE_COLOR
	PRINT info_text, INFO_AT, TEXT_COLOR

	lda #IRQ_FRAME|IRQ_KEYBOARD
	sta IRQ_ENABLE
	cli
idle:
	hlt                         ; everything else happens in the IRQ handler
	jmpr idle

; ---------------------------------------------------------------------------
; draw_string: draw the zero-terminated string at str_ptr, starting at the
; screen address scr_ptr, in palette index `color` on BG_COLOR
; ---------------------------------------------------------------------------
draw_string:
	ldc str_ptr                 ; next character
	ldb str_ptr+1
	lda (bc)
	jmpz ds_done
	inc bc
	stc str_ptr
	stb str_ptr+1

	sub #$20                    ; DD = font8x8 + (character - $20) * 8
	ldc a
	ldb #0
	asl c
	rol b
	asl c
	rol b
	asl c
	rol b
	lda c
	add #font8x8.low
	ldc a
	lda b
	adc #font8x8.high
	ldb a
	exd

	ldc scr_ptr                 ; BC = screen address
	ldb scr_ptr+1
	lda #8
	sta rows
ds_row:
	lda (dd)                    ; next row of the character
	sta bits
	inc dd
	lda #8
	sta count
ds_pixel:
	asl bits                    ; leftmost pixel into carry
	lda #BG_COLOR               ; (a load leaves carry alone)
	jpnc ds_store
	lda color
ds_store:
	sta (bc)
	inc bc
	lda count
	dec a
	sta count
	jpnz ds_pixel

	lda c                       ; down a line, back to the character's left edge
	add #(ROW - 8).low
	ldc a
	lda b
	adc #(ROW - 8).high
	ldb a
	lda rows
	dec a
	sta rows
	jpnz ds_row

	lda scr_ptr                 ; the next character is 8 pixels to the right
	add #8
	sta scr_ptr
	lda scr_ptr+1
	adcz
	sta scr_ptr+1
	jmp draw_string
ds_done:
	rts

; ---------------------------------------------------------------------------
; set_background: palette entry BG_COLOR = bg_colors[bg_index]
; set_title_color: palette entry TITLE_COLOR = rainbow[(frame / 8) % 16]
; next_background: step to the next background color
; ---------------------------------------------------------------------------
set_background:
	lda bg_index
	asl a
	asl a
	add #bg_colors.low
	ldc a
	lda #bg_colors.high
	adcz
	ldb a
	lda (bc)
	sta PALETTE + BG_COLOR * 4
	inc bc
	lda (bc)
	sta PALETTE + BG_COLOR * 4 + 1
	inc bc
	lda (bc)
	sta PALETTE + BG_COLOR * 4 + 2
	rts

set_title_color:
	lda frame
	lsr a
	lsr a
	lsr a
	and #15
	asl a
	asl a
	add #rainbow.low
	ldc a
	lda #rainbow.high
	adcz
	ldb a
	lda (bc)
	sta PALETTE + TITLE_COLOR * 4
	inc bc
	lda (bc)
	sta PALETTE + TITLE_COLOR * 4 + 1
	inc bc
	lda (bc)
	sta PALETTE + TITLE_COLOR * 4 + 2
	rts

next_background:
	lda bg_index
	inc a
	and #7
	sta bg_index
	jmp set_background

; ---------------------------------------------------------------------------
; IRQ handler (the CPU saves and restores A, B, C and the flags)
; ---------------------------------------------------------------------------
irq:
	lda IRQ_STATUS
	and #IRQ_FRAME
	jmpz irq_keys
	lda #IRQ_FRAME              ; acknowledge the frame interrupt
	sta IRQ_STATUS
	lda frame
	inc a
	sta frame
	jsr set_title_color

	lda JOY0_L                  ; every button of every controller
	ora JOY0_H
	ora JOY0_L+4
	ora JOY0_H+4
	ora JOY0_L+8
	ora JOY0_H+8
	ora JOY0_L+12
	ora JOY0_H+12
	ora JOY0_L+16
	ora JOY0_H+16
	ora JOY0_L+20
	ora JOY0_H+20
	ldb a                       ; B = buttons now
	lda prev_input
	xor #$FF
	and b                       ; buttons pressed since the last frame
	stb prev_input
	jmpz irq_keys
	jsr next_background

irq_keys:
	lda KBD_STATUS              ; every byte from the keyboard
	and #1
	jmpz irq_done
	lda KBD_DATA
	cpa #$F0                    ; release prefix
	jpnz ik_not_release
	sta key_release
	jmpr irq_keys
ik_not_release:
	cpa #$E0                    ; extended-key prefix: ignore
	jmpz irq_keys
	lda key_release
	jpnz ik_released
	jsr next_background         ; a key was pressed
	jmpr irq_keys
ik_released:
	lda #0
	sta key_release
	jmpr irq_keys
irq_done:
	rti

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
name_text:  .byte "MiSTeRocket", 0
hello_text: .byte "Hello, World!", 0
info_text:  .byte "Press a button or key", 0

bg_colors:                      ; red, green, blue, unused
	.byte $00, $00, $60, 0      ; dark blue
	.byte $00, $40, $00, 0      ; dark green
	.byte $50, $00, $00, 0      ; dark red
	.byte $40, $00, $50, 0      ; purple
	.byte $00, $40, $50, 0      ; teal
	.byte $50, $30, $00, 0      ; brown
	.byte $30, $30, $30, 0      ; grey
	.byte $00, $00, $00, 0      ; black

rainbow:
	.byte $FF, $00, $00, 0
	.byte $FF, $60, $00, 0
	.byte $FF, $C0, $00, 0
	.byte $C0, $FF, $00, 0
	.byte $60, $FF, $00, 0
	.byte $00, $FF, $00, 0
	.byte $00, $FF, $60, 0
	.byte $00, $FF, $C0, 0
	.byte $00, $C0, $FF, 0
	.byte $00, $60, $FF, 0
	.byte $00, $00, $FF, 0
	.byte $60, $00, $FF, 0
	.byte $C0, $00, $FF, 0
	.byte $FF, $00, $C0, 0
	.byte $FF, $00, $60, 0
	.byte $FF, $40, $40, 0
