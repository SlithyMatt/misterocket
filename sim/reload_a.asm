; MiSTeRocket reload test, program A (run by sim/tb_reload.sv): starts the NMI
; timer with a 5 us period, then loops. A program loaded after it must not
; take an NMI.
;   r88asm -o build/reload_a.R88 ../sdk/misterocket.inc reload_a.asm

.org $0000
	sei
	lds $4000
	lda #nmi.low
	sta VEC_NMI
	lda #nmi.high
	sta VEC_NMI+1
	lda #5
	sta NMI_PERIOD
	lda #0
	sta NMI_PERIOD+1
	sta NMI_PERIOD+2
	lda #1
	sta NMI_CTRL
loop:
	jmpr loop
nmi:
	rti
