; MiSTeRocket SDK: controllers, keyboard and mouse
;
;   input_update    read the controllers, the mouse and the keyboard. Call it
;                   once a frame, as the main loop's first step. Afterward:
;     joy_held      12 bytes: JOYn_L, JOYn_H for players 0-5 (bits JOY_...)
;     joy_pressed   the same, for buttons that went down since the last call
;     joy_released  and for buttons that went up
;     mouse_x/y     the pointer, moved by the mouse and kept on the screen
;     mouse_btn     MOUSE_BTN; mouse_pressed: buttons that went down
;     mouse_wheel   wheel movement since the last call, signed
;     mouse_dx/dy   the mouse's movement since the last call, signed 16-bit
;     kbd_mods      KMOD_SHIFT, KMOD_CTRL, KMOD_ALT held, and KMOD_CAPS on
;     key_presses   counts every key press, of any key (wrapping at 256)
;   key_get         -> A: the next key pressed, as a character (US layout,
;                   with Shift, Caps Lock and Ctrl+letter) or a KEY_ code;
;                   0 if none. 8 keys are kept between calls.
;   key_held        A = PS/2 scan code, C = 1 for an extended ($E0) key, 0
;                   for others -> A = 1 if it is held, else 0
;
; input_update reads the keyboard FIFO itself, so a program that uses it
; shouldn't read KBD_DATA or enable the keyboard interrupt.

.macro _JOY_BYTE reg, i
	lda joy_held + i            ; R5 = before, B = now
	sta R5
	lda reg
	sta joy_held + i
	ldb a
	lda R5
	xnr #0
	and b
	sta joy_pressed + i
	lda b
	xnr #0
	and R5
	sta joy_released + i
.endmacro

.ifused input_update
input_update:
	_JOY_BYTE JOY0_L, 0
	_JOY_BYTE JOY0_H, 1
	_JOY_BYTE JOY0_L + 4, 2
	_JOY_BYTE JOY0_H + 4, 3
	_JOY_BYTE JOY0_L + 8, 4
	_JOY_BYTE JOY0_H + 8, 5
	_JOY_BYTE JOY0_L + 12, 6
	_JOY_BYTE JOY0_H + 12, 7
	_JOY_BYTE JOY0_L + 16, 8
	_JOY_BYTE JOY0_H + 16, 9
	_JOY_BYTE JOY0_L + 20, 10
	_JOY_BYTE JOY0_H + 20, 11

	; Mouse: add the movement, and keep the pointer on the screen
	lda MOUSE_X                 ; (the low byte first: it latches the high)
	sta mouse_dx
	add mouse_x
	sta mouse_x
	lda MOUSE_X+1
	sta mouse_dx+1
	adc mouse_x+1
	sta mouse_x+1
	lda MOUSE_Y
	sta mouse_dy
	add mouse_y
	sta mouse_y
	lda MOUSE_Y+1
	sta mouse_dy+1
	adc mouse_y+1
	sta mouse_y+1
	SET16 R6, 320
	lda VID_STATUS
	and #%00001000              ; 640x480
	jmpz _iu_x
	SET16 R6, 640
_iu_x:
	LDBC mouse_x
	jsr _iu_clamp
	SET16 R6, 240
	lda VID_STATUS
	and #%00001000
	jmpz _iu_y
	SET16 R6, 480
_iu_y:
	LDBC mouse_y
	jsr _iu_clamp
	lda MOUSE_BTN
	sta R5
	lda mouse_btn
	xnr #0
	and R5
	sta mouse_pressed
	lda R5
	sta mouse_btn
	lda MOUSE_WHEEL
	sta mouse_wheel

	; Keyboard: every byte waiting
_iu_kbd:
	lda KBD_STATUS
	and #1
	jmpz _iu_done
	lda KBD_DATA
	cpa #$E0
	jpnz _iu_not_e0
	lda _kbd_prefix
	ora #2
	sta _kbd_prefix
	jmpr _iu_kbd
_iu_not_e0:
	cpa #$F0
	jpnz _iu_code
	lda _kbd_prefix
	ora #1
	sta _kbd_prefix
	jmpr _iu_kbd
_iu_code:
	sta R7
	jsr _kbd_code
	lda #0
	sta _kbd_prefix
	jmpr _iu_kbd
_iu_done:
	rts

; BC -> a 16-bit variable, R6 = limit: keep it from 0 to limit - 1
_iu_clamp:
	inc bc
	lda (bc)
	jmpn _ic_zero
	dec bc
	lda (bc)
	sub R6
	inc bc
	lda (bc)
	sbc R6+1
	jmpc _ic_ok                 ; below the limit
	dec bc
	lda R6
	sub #1
	sta (bc)
	inc bc
	lda R6+1
	sbc #0
	sta (bc)
	rts
_ic_zero:
	lda #0
	sta (bc)
	dec bc
	sta (bc)
_ic_ok:
	rts

; A key's code, in R7, with _kbd_prefix
_kbd_code:
	; Its held bit
	lda R7
	and #7
	jsr _bitmask
	sta R6
	lda R7
	lsr a
	lsr a
	lsr a
	ldb a
	lda _kbd_prefix
	and #2
	jmpz _kc_index
	lda b
	add #32
	ldb a
_kc_index:
	lda b
	add #_kbd_held & $FF
	ldc a
	lda #_kbd_held >> 8
	adcz
	ldb a
	lda _kbd_prefix
	and #1
	jpnz _kc_up
	lda (bc)
	ora R6
	sta (bc)
	jmpr _kc_mods
_kc_up:
	lda R6
	xnr #0
	and (bc)
	sta (bc)
_kc_mods:
	; Modifiers, from the held bits: Shift $12 and $59, Ctrl $14 and E0 $14,
	; Alt $11 and E0 $11
	lda kbd_mods
	and #KMOD_CAPS
	sta R5
	lda _kbd_held + 2
	and #%00000100
	ldb a
	lda _kbd_held + 11
	and #%00000010
	ora b
	jmpz _kc_m1
	lda R5
	ora #KMOD_SHIFT
	sta R5
_kc_m1:
	lda _kbd_held + 2
	ora _kbd_held + 34
	and #%00010000
	jmpz _kc_m2
	lda R5
	ora #KMOD_CTRL
	sta R5
_kc_m2:
	lda _kbd_held + 2
	ora _kbd_held + 34
	and #%00000010
	jmpz _kc_m3
	lda R5
	ora #KMOD_ALT
	sta R5
_kc_m3:
	lda R5
	sta kbd_mods
	; A release ends here
	lda _kbd_prefix
	and #1
	jmpz _kc_press
	rts
_kc_press:
	lda key_presses
	inc a
	sta key_presses
	lda _kbd_prefix
	and #2
	jpnz _kc_ext
	lda R7
	cpa #$58                    ; Caps Lock
	jpnz _kc_plain
	lda kbd_mods
	xor #KMOD_CAPS
	sta kbd_mods
	rts
_kc_plain:
	cpa #$84
	jmpc _kc_done
	add #_kbd_plain & $FF
	ldc a
	lda #_kbd_plain >> 8
	adcz
	ldb a
	lda (bc)
	jmpz _kc_done
	sta R6
	cpa #'a'
	jpnc _kc_other
	cpa #'z' + 1
	jpnc _kc_letter
_kc_other:
	lda kbd_mods
	and #KMOD_SHIFT
	jmpz _kc_unshifted
	lda R7
	add #_kbd_shift & $FF
	ldc a
	lda #_kbd_shift >> 8
	adcz
	ldb a
	lda (bc)
	jmpr _kc_push
_kc_unshifted:
	lda R6
	jmpr _kc_push
_kc_letter:
	lda kbd_mods
	and #KMOD_CTRL
	jmpz _kc_case
	lda R6
	and #$1F                    ; Ctrl+letter: 1-26
	jmpr _kc_push
_kc_case:
	lda kbd_mods                ; capital with Shift or Caps Lock, not both
	and #KMOD_SHIFT | KMOD_CAPS
	cpa #KMOD_SHIFT
	jmpz _kc_upper
	cpa #KMOD_CAPS
	jmpz _kc_upper
	lda R6
	jmpr _kc_push
_kc_upper:
	lda R6
	sub #'a' - 'A'
	jmpr _kc_push
_kc_ext:
	LDDD _kbd_ext
	ldb R7
_kc_ext_loop:
	lda (dd)
	jmpz _kc_done
	cpa b
	jmpz _kc_ext_found
	inc dd
	inc dd
	jmpr _kc_ext_loop
_kc_ext_found:
	inc dd
	lda (dd)
_kc_push:
	sta R6
	lda _kbd_qn
	cpa #8
	jmpc _kc_done               ; full
	add _kbd_qr
	and #7
	add #_kbd_q & $FF
	ldc a
	lda #_kbd_q >> 8
	adcz
	ldb a
	lda R6
	sta (bc)
	lda _kbd_qn
	inc a
	sta _kbd_qn
_kc_done:
	rts

_kbd_plain:				; scan codes $00-$83, no Shift
	.byte $00, $99, $00, $95, $93, $91, $92, $9C, $00, $9A, $98, $96	; $00
	.byte $94, $09, $60, $00, $00, $00, $00, $00, $00, $71, $31, $00	; $0C
	.byte $00, $00, $7A, $73, $61, $77, $32, $00, $00, $63, $78, $64	; $18
	.byte $65, $34, $33, $00, $00, $20, $76, $66, $74, $72, $35, $00	; $24
	.byte $00, $6E, $62, $68, $67, $79, $36, $00, $00, $00, $6D, $6A	; $30
	.byte $75, $37, $38, $00, $00, $2C, $6B, $69, $6F, $30, $39, $00	; $3C
	.byte $00, $2E, $2F, $6C, $3B, $70, $2D, $00, $00, $00, $27, $00	; $48
	.byte $5B, $3D, $00, $00, $00, $00, $0D, $5D, $00, $5C, $00, $00	; $54
	.byte $00, $5C, $00, $00, $00, $00, $08, $00, $00, $31, $00, $34	; $60
	.byte $37, $00, $00, $00, $30, $2E, $32, $35, $36, $38, $1B, $00	; $6C
	.byte $9B, $2B, $33, $2D, $2A, $39, $00, $00, $00, $00, $00, $97	; $78
_kbd_shift:				; with Shift
	.byte $00, $99, $00, $95, $93, $91, $92, $9C, $00, $9A, $98, $96	; $00
	.byte $94, $09, $7E, $00, $00, $00, $00, $00, $00, $51, $21, $00	; $0C
	.byte $00, $00, $5A, $53, $41, $57, $40, $00, $00, $43, $58, $44	; $18
	.byte $45, $24, $23, $00, $00, $20, $56, $46, $54, $52, $25, $00	; $24
	.byte $00, $4E, $42, $48, $47, $59, $5E, $00, $00, $00, $4D, $4A	; $30
	.byte $55, $26, $2A, $00, $00, $3C, $4B, $49, $4F, $29, $28, $00	; $3C
	.byte $00, $3E, $3F, $4C, $3A, $50, $5F, $00, $00, $00, $22, $00	; $48
	.byte $7B, $2B, $00, $00, $00, $00, $0D, $7D, $00, $7C, $00, $00	; $54
	.byte $00, $7C, $00, $00, $00, $00, $08, $00, $00, $31, $00, $34	; $60
	.byte $37, $00, $00, $00, $30, $2E, $32, $35, $36, $38, $1B, $00	; $6C
	.byte $9B, $2B, $33, $2D, $2A, $39, $00, $00, $00, $00, $00, $97	; $78
_kbd_ext:				; extended (E0) scan codes: code, key; 0 ends
	.byte $75, KEY_UP
	.byte $72, KEY_DOWN
	.byte $6B, KEY_LEFT
	.byte $74, KEY_RIGHT
	.byte $6C, KEY_HOME
	.byte $69, KEY_END
	.byte $7D, KEY_PGUP
	.byte $7A, KEY_PGDN
	.byte $70, KEY_INSERT
	.byte $71, KEY_DELETE
	.byte $5A, KEY_ENTER
	.byte $4A, '/'
	.byte 0
.endif

.ifused key_get
key_get:
	lda _kbd_qn
	jpnz _kg_take
	rts
_kg_take:
	dec a
	sta _kbd_qn
	lda _kbd_qr
	add #_kbd_q & $FF
	ldc a
	lda #_kbd_q >> 8
	adcz
	ldb a
	lda _kbd_qr
	inc a
	and #7
	sta _kbd_qr
	lda (bc)
	rts
.endif

.ifused key_held
key_held:
	stc R7                      ; extended
	pha
	and #7
	jsr _bitmask
	sta R6
	pla
	lsr a
	lsr a
	lsr a
	ldb a
	lda R7
	jmpz _kh_index
	lda b
	add #32
	ldb a
_kh_index:
	lda b
	add #_kbd_held & $FF
	ldc a
	lda #_kbd_held >> 8
	adcz
	ldb a
	lda (bc)
	and R6
	jmpz _kh_no
	lda #1
	rts
_kh_no:
	lda #0
	rts
.endif
