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
; Build from the repository root:
;   r88asm -I sdk -o demo/hello.R88 demo/hello.asm
;
; It uses the SDK (sdk/README.md): its startup code, the frame interrupt, the
; text layer and input. The text layer is scrolled 4 pixels so that each line
; is centered.

.include "sdk.inc"

; Palette indexes. The background is the backdrop (VRAM is clear, so layer 0
; draws nothing); text in palette offset n uses index n * 16 + 1.
BG_COLOR    = 0
TITLE_PAL   = 0                 ; index 1
TEXT_PAL    = 1                 ; index 17
TITLE_COLOR = TITLE_PAL * 16 + 1
TEXT_COLOR  = TEXT_PAL * 16 + 1

; Print a string at a column and row of the text layer, in a palette offset
.macro PRINT string, col, row, pal
	lda #pal
	jsr text_set_color
	lda #col
	ldc #row
	jsr text_at
	LDBC string
	jsr text_print
.endmacro

main:
	jsr text_init
	lda #TEXT_LAYER             ; text columns are 8 pixels: move them 4 right
	LDBC TEXT_MAP_W * 8 - 4
	LDDD 0
	jsr layer_scroll
	jsr set_background
	jsr set_title_color
	lda #TEXT_COLOR
	LDBC white
	jsr pal_set

	PRINT name_text, 14, 11, TEXT_PAL       ; x = 116, y = 88
	PRINT hello_text, 13, 14, TITLE_PAL     ; x = 108, y = 112
	PRINT info_text, 9, 17, TEXT_PAL        ; x = 76, y = 136
	lda key_presses
	sta keys_seen

loop:
	jsr wait_frame
	jsr set_title_color
	jsr input_update
	lda joy_pressed             ; a new press of any button on any controller
	ora joy_pressed+1
	ora joy_pressed+2
	ora joy_pressed+3
	ora joy_pressed+4
	ora joy_pressed+5
	ora joy_pressed+6
	ora joy_pressed+7
	ora joy_pressed+8
	ora joy_pressed+9
	ora joy_pressed+10
	ora joy_pressed+11
	jmpz keys
	jsr next_background
keys:                           ; and one step for each key pressed
	lda keys_seen
	ldb key_presses
	cpa b
	jmpz loop
	inc a
	sta keys_seen
	jsr next_background
	jmpr keys

; ---------------------------------------------------------------------------
; set_background: palette entry BG_COLOR = bg_colors[bg_index]
; set_title_color: palette entry TITLE_COLOR = rainbow[(frames / 8) % 16]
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
	lda #BG_COLOR
	jmp pal_set

set_title_color:
	lda frames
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
	lda #TITLE_COLOR
	jmp pal_set

next_background:
	lda bg_index
	inc a
	and #7
	sta bg_index
	jmp set_background

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
name_text:  .byte "MiSTeRocket", 0
hello_text: .byte "Hello, World!", 0
info_text:  .byte "Press a button or key", 0
white:      .byte $FF, $FF, $FF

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

.include "sdk.asm"

; Variables
.org SDK_RAM
bg_index:   .res 1              ; background color, 0-7
keys_seen:  .res 1              ; key_presses as of the last background step
