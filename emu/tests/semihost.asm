; mremu's semihosting registers (run by tests/run.sh with --semihost):
; prints "Hi", echoes standard input to the end, then exits with the cycles
; from one read of the counter to the next: LDA abs 4 + STA abs 4 + 10 NOPs
; = 18.
.org $0000
	lds $4000
	lda #'H'
	sta $FEF0
	lda #'i'
	sta $FEF0
	lda #10
	sta $FEF0
echo:
	lda $FEF1
	pha
	lda $FEF2
	jpnz done
	pla
	sta $FEF0
	jmpr echo
done:
	pla
	lda $FEF4
	sta $2000
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	lda $FEF4
	sub $2000
	sta $FEF3
halt:
	jmpr halt
