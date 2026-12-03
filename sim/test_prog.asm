; MiSTeRocket phase 1 test program, run by sim/tb_core.sv
;
; The testbench loads this followed by padding to $10000 and four bytes of
; test data ($A5 $5A $C3 $3C), then checks the results the program writes at
; RESULT (SDRAM $1F00) and the picture.
;
; RESULT+0  SDRAM $10000 through slot 4 (page 8)        expect $A5
; RESULT+1  SDRAM $10003                                 expect $3C
; RESULT+2  palette entry 1 green, read back             expect $34
; RESULT+3  VRAM $0123, read back                        expect $23
; RESULT+4  SYS_ID                                       expect $52
; RESULT+5  frames counted by the IRQ handler
; RESULT+6  JOY0_L, read each frame
; RESULT+7  number of keyboard bytes received
; RESULT+8  keyboard bytes
; RESULT+16 raster interrupts counted (line 100)
; RESULT+17 VID_LINE low byte, read in the raster handler   expect 100

; Assemble with the definitions first:
;   r88asm -f mem -o test_prog.mem ../sdk/misterocket.inc test_prog.asm

RESULT = $1F00

.org $0000
start:
	sei
	lds $1E00

	lda #0                      ; clear the counters (SDRAM is not cleared)
	sta RESULT+5
	sta RESULT+6
	sta RESULT+7
	sta RESULT+16
	sta RESULT+17

	lda #irq.low                ; IRQ vector
	sta VEC_IRQ
	lda #irq.high
	sta VEC_IRQ+1

	lda #PAGE_VRAM.low          ; slot 2: VRAM page 0
	sta MMU_SLOT2
	lda #PAGE_VRAM.high
	sta MMU_SLOT2+1
	lda #PAGE_VDP_TABLES.low    ; slot 3: palette
	sta MMU_SLOT3
	lda #PAGE_VDP_TABLES.high
	sta MMU_SLOT3+1
	lda #8                      ; slot 4: SDRAM page 8 ($10000)
	sta MMU_SLOT4
	lda #0
	sta MMU_SLOT4+1

	ldb #$40                    ; fill VRAM $0000-$1FFF with the address low byte
	ldc #0
fill:
	lda c
	sta (bc)
	inc bc
	lda b
	cpa #$60
	jpnz fill

	lda #$12                    ; palette entry 1 = $12 $34 $56
	sta $6404
	lda #$34
	sta $6405
	lda #$56
	sta $6406

	lda $8000
	sta RESULT
	lda $8003
	sta RESULT+1
	lda $6405
	sta RESULT+2
	lda $4123
	sta RESULT+3
	lda SYS_ID
	sta RESULT+4

	lda #100                    ; raster interrupt at line 100
	sta VID_IRQ_LINE
	lda #0
	sta VID_IRQ_LINE+1
	lda #IRQ_FRAME|IRQ_KEYBOARD|IRQ_RASTER
	sta IRQ_ENABLE
	cli
main:
	hlt
	jmpr main

irq:
	lda IRQ_STATUS
	and #IRQ_RASTER
	jmpz frame
	lda #IRQ_RASTER
	sta IRQ_STATUS
	lda VID_LINE
	sta RESULT+17
	lda RESULT+16
	inc a
	sta RESULT+16
frame:
	lda IRQ_STATUS
	and #IRQ_FRAME
	jmpz keyboard
	lda #IRQ_FRAME
	sta IRQ_STATUS
	lda RESULT+5
	inc a
	sta RESULT+5
	lda JOY0_L
	sta RESULT+6
keyboard:
	lda KBD_STATUS
	and #1
	jmpz irq_done
	lda RESULT+7                ; BC = RESULT+8 + count
	add #(RESULT+8).low
	ldc a
	ldb #(RESULT+8).high
	lda KBD_DATA
	sta (bc)
	lda RESULT+7
	inc a
	sta RESULT+7
	jmpr keyboard
irq_done:
	rti
