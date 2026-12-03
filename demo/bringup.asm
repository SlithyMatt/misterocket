; Bring-up test for MiSTeRocket
;
; Checks the core one step at a time and shows how far it got as the color of
; the whole screen. It only turns the bitmap off and sets the backdrop color
; register, so the colors don't depend on the palette or VRAM being written.
; The default palette is RGB 3-3-2, so the backdrop index is the color.
;
;   red      the CPU is running and I/O writes work; stuck here: reading data
;            from SDRAM with an absolute address hangs
;   yellow   FAIL: reading data with an absolute address returned a wrong byte
;   orange   FAIL: reading data through BC returned a wrong byte
;   magenta  FAIL: a byte written to SDRAM read back wrong
;   blue     stuck: a subroutine call (stack in SDRAM) didn't return
;   cyan     stuck: waiting for 30 frame interrupts, and they don't arrive
;   green    PASS: everything above works
;   white    (after green) a controller button or keyboard byte arrived;
;            green again on the next frame
;
; Build from the repository root:
;   r88asm -o demo/bringup.R88 sdk/misterocket.inc demo/bringup.asm

RED     = $E0
YELLOW  = $FC
ORANGE  = $F0
MAGENTA = $E3
BLUE    = $03
CYAN    = $1F
GREEN   = $1C
WHITE   = $FF

VARS      = $1D00
count     = VARS            ; frame interrupts seen
scratch   = VARS+1          ; SDRAM write/read test
returned  = VARS+2          ; set by the subroutine
STACK_TOP = $1E00

.org $0000
start:
	sei
	lds STACK_TOP
	lda #0                      ; bitmap off: the screen is the backdrop color
	sta VID_CTRL
	lda #RED
	sta VID_BACKDROP

	; Data read with an absolute address
	lda pattern
	cpa #$5A
	jpnz fail_abs
	lda pattern+1
	cpa #$A5
	jpnz fail_abs

	; Data read through BC
	ldc #(pattern+2).low
	ldb #(pattern+2).high
	lda (bc)
	cpa #$C3
	jpnz fail_bc
	inc bc
	lda (bc)
	cpa #$3C
	jpnz fail_bc

	; SDRAM write, then read back
	lda #$96
	sta scratch
	lda #0
	lda scratch
	cpa #$96
	jpnz fail_wr
	lda #$69
	sta scratch
	lda #0
	lda scratch
	cpa #$69
	jpnz fail_wr

	; Subroutine call and return (the stack is in SDRAM)
	lda #BLUE
	sta VID_BACKDROP
	lda #0
	sta returned
	jsr subroutine
	lda returned
	cpa #1
	jpnz stuck

	; Frame interrupts
	lda #CYAN
	sta VID_BACKDROP
	lda #0
	sta count
	lda #irq.low
	sta VEC_IRQ
	lda #irq.high
	sta VEC_IRQ+1
	lda #IRQ_FRAME|IRQ_KEYBOARD
	sta IRQ_ENABLE
	cli
wait_frames:
	lda count
	cpa #30
	jpnz wait_frames

	lda #GREEN
	sta VID_BACKDROP
idle:
	hlt
	jmpr idle

subroutine:
	lda #1
	sta returned
	rts

fail_abs:
	lda #YELLOW
	jmp show
fail_bc:
	lda #ORANGE
	jmp show
fail_wr:
	lda #MAGENTA
show:
	sta VID_BACKDROP
stuck:
	jmpr stuck

; Frame interrupt: count frames, and after the test has passed, show white
; for one frame when any controller button is down or a keyboard byte arrives
irq:
	lda IRQ_STATUS
	and #IRQ_FRAME
	jmpz irq_keys
	lda #IRQ_FRAME
	sta IRQ_STATUS
	lda count
	cpa #30
	jmpz irq_input
	inc a
	sta count
	jmpr irq_keys
irq_input:
	lda #GREEN
	sta VID_BACKDROP
	lda JOY0_L
	ora JOY0_H
	jmpz irq_keys
	lda #WHITE
	sta VID_BACKDROP
irq_keys:
	lda KBD_STATUS
	and #1
	jmpz irq_done
	lda KBD_DATA                ; take the byte
	lda count
	cpa #30
	jpnz irq_keys
	lda #WHITE
	sta VID_BACKDROP
	jmpr irq_keys
irq_done:
	rti

pattern:
	.byte $5A, $A5, $C3, $3C
