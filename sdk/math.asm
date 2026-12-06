; MiSTeRocket SDK: arithmetic and random numbers
;
;   mul8        A * C -> BC                         (unsigned)
;   mul16       BC * DD -> BC (bits 15-0), DD (bits 31-16)
;   div8        A / C -> A quotient, C remainder; carry set if C = 0
;   div16       BC / DD -> BC quotient, DD remainder; carry set if DD = 0
;   sdk_rand    -> A, and BC: a pseudo-random 16-bit number (xorshift)
;   rand_below  A = n -> A: a pseudo-random number from 0 to n-1 (n = 0: 0)
;
; All use R0-R4 as scratch.

.ifused mul8
mul8:
	sta R0                      ; multiplier, shifted right
	stc R1                      ; multiplicand, shifted left
	lda #0
	sta R1+1
	ldb #0
	ldc #0
_m8_loop:
	lsr R0
	jpnc _m8_shift
	lda c                       ; BC += multiplicand
	add R1
	ldc a
	lda b
	adc R1+1
	ldb a
_m8_shift:
	asl R1
	rol R1+1
	lda R0
	jpnz _m8_loop
	rts
.endif

; mul16: the 32-bit product builds up in R2:R0, the multiplier shifting out
; of R0 as the product shifts in
.ifused mul16
mul16:
	stc R0
	stb R0+1
	exd
	stc R1                      ; multiplicand
	stb R1+1
	exd
	lda #0
	sta R2
	sta R2+1
	lda #16
	sta R3
_m16_loop:
	clc
	lda R0
	and #1
	jmpz _m16_shift
	lda R2                      ; high half += multiplicand, carry out in C
	add R1
	sta R2
	lda R2+1
	adc R1+1
	sta R2+1
_m16_shift:
	ror R2+1
	ror R2
	ror R0+1
	ror R0
	lda R3
	dec a
	sta R3
	jpnz _m16_loop
	exd
	LDBC_M R2
	exd
	LDBC_M R0
	rts
.endif

; div16: restoring division. The dividend shifts out of R0 into the
; remainder in R1, and quotient bits shift into R0.
.ifused div16
div16:
	stc R0
	stb R0+1
	exd
	stc R2                      ; divisor
	stb R2+1
	exd
	lda R2
	ora R2+1
	jpnz _d16_go
	sec
	rts
_d16_go:
	lda #0
	sta R1
	sta R1+1
	lda #16
	sta R3
_d16_loop:
	asl R0
	rol R0+1
	rol R1
	rol R1+1
	lda #0                      ; R4: the remainder overflowed 16 bits, so it
	adcz                        ; is certainly at least the divisor
	sta R4
	lda R1                      ; BC = remainder - divisor, carry = borrow
	sub R2
	ldc a
	lda R1+1
	sbc R2+1
	ldb a
	lda R4
	jpnz _d16_take
	jpnc _d16_take
	jmpr _d16_next
_d16_take:
	stc R1
	stb R1+1
	lda R0
	ora #1
	sta R0
_d16_next:
	lda R3
	dec a
	sta R3
	jpnz _d16_loop
	exd
	LDBC_M R1
	exd
	LDBC_M R0
	clc
	rts
.endif

.ifused div8
div8:
	ldb #0
	exd                         ; DD = divisor
	ldb #0
	ldc a                       ; BC = dividend
	jsr div16
	lda c                       ; A = quotient
	exd                         ; C = remainder
	rts
.endif

; sdk_rand: xorshift with shifts 7, 9 and 8 on the 16-bit seed. (Named so as
; not to clash with the C library's rand, which C programs may also use.)
.ifused sdk_rand, rand_below
sdk_rand:
	; x ^= x << 7
	lda seed
	lsr a
	ldc a                       ; C = low >> 1, carry = low bit 0
	lda #0
	ror a
	xor seed
	sta seed
	lda seed+1
	lsr a
	lda #0
	ror a
	ora c
	xor seed+1
	sta seed+1
	; x ^= x >> 9
	lsr a
	xor seed
	sta seed
	; x ^= x << 8
	xor seed+1
	sta seed+1
	ldb a
	ldc seed
	lda c
	rts

rand_below:
	pha
	jsr sdk_rand
	pla
	ldc a
	lda seed
	jsr mul8                    ; B = random * n / 256
	lda b
	rts
.endif
