; MiSTeRocket reload test, program B (run by sim/tb_reload.sv): loaded after
; program A, it uses no NMI and sets no NMI vector. It writes $5A to $1F00,
; then loops.
;   r88asm -o build/reload_b.R88 ../sdk/misterocket.inc reload_b.asm

.org $0000
	sei
	lds $4000
	lda #$5A
	sta $1F00
loop:
	jmpr loop
