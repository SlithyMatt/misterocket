; GDB stub test (run by tests/gdbstub.py): loops, counting frame interrupts at
; $5000, which the main loop doesn't change.
;   r88asm -o out/gdb_irq.R88 ../sdk/misterocket.inc tests/gdb_irq.asm

.org $0000
	sei
	lds $4000
	lda #irq.low
	sta VEC_IRQ
	lda #irq.high
	sta VEC_IRQ+1
	lda #0
	sta $5000
	lda #IRQ_FRAME
	sta IRQ_ENABLE
	cli
loop:
	jmpr loop
irq:
	lda #IRQ_FRAME
	sta IRQ_STATUS
	lda $5000
	inc a
	sta $5000
	rti
