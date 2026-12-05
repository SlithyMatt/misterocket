; A MiSTeRocket program using the SDK. Copy this file to start one.
;
; Build from the repository root:
;   rtl/rocket88/tools/r88asm/r88asm -I sdk -o game.R88 game.asm
; Run it on a PC with the emulator:
;   emu/mremu game.R88

.include "sdk.inc"

main:
	jsr text_init
	lda #1
	ldc #1
	jsr text_at
	LDBC title
	jsr text_print
	SET16 x_pos, 160

loop:
	jsr wait_frame
	jsr input_update
	lda joy_held                ; player 0's D-pad
	and #JOY_LEFT
	jmpz not_left
	ADD16 x_pos, -1 & $FFFF
not_left:
	lda joy_held
	and #JOY_RIGHT
	jmpz not_right
	INC16 x_pos
not_right:
	lda #1
	ldc #3
	jsr text_at
	LDBC_M x_pos
	jsr text_dec16
	lda #' '
	jsr text_putc
	jmp loop

title:  .byte "Hello from the SDK", 0

.include "sdk.asm"

; Variables: labels in RAM from SDK_RAM, reserved with .res. They take no
; space in the program file, and the startup code clears them to 0.
.org SDK_RAM
x_pos:      .res 2
