; MiSTeRocket SDK: memory copies and fills, by DMA
;
;   mem_copy    BC = destination, DD = source, EE = length: copy bytes between
;               CPU addresses. Overlapping blocks are copied correctly.
;   mem_fill    BC = destination, A = value, DD = length
;   vram_write  A = VRAM address bits 17-16, BC = VRAM address bits 15-0,
;               DD = source (CPU address), EE = length
;   vram_fill   A = VRAM address bits 17-16, BC = VRAM address bits 15-0,
;               DD = length, EE = value (low byte)
;   phys_copy   BC = destination page, DD = destination offset,
;               EE = source page, R0 = source offset, R1 = length
;   phys_fill   BC = destination page, DD = destination offset, A = value,
;               EE = length
;   dma_wait    wait for DMA channel 0 to finish
;
; All of them use DMA channel 0 and wait for it to finish, before starting and
; after. A length of 0 does nothing. CPU addresses are turned into pages
; through the MMU, so a block may cross from one slot into the next only if
; the two slots show consecutive pages (as they do at reset). DMA channel 1 is
; left for the program.
;
; They use R4-R7 as scratch.

.ifused dma_wait
dma_wait:
	lda DMA_START
	jmpn dma_wait
	rts
.endif

; _phys: BC = CPU address -> DD = its page, BC = the offset in the page
.ifused _phys
_phys:
	stc R7
	lda b
	and #$1F
	sta R7+1                    ; R7 = offset
	lda b
	lsr a
	lsr a
	lsr a
	lsr a
	and #$0E
	ldc a
	ldb #MMU_SLOT0 >> 8         ; BC -> the slot's MMU register
	lda (bc)
	sta R6
	inc bc
	lda (bc)
	ldb a
	ldc R6
	exd                         ; DD = page
	LDBC_M R7
	rts
.endif

; _dma_tail: the source and destination are set; A = DMA_CTRL, R5 = length,
; R4 = the step for both. Run the transfer and wait for it.
.ifused _dma_tail
_dma_tail:
	sta DMA_CTRL
	lda R5
	sta DMA_LEN
	lda R5+1
	sta DMA_LEN+1
	lda #0
	sta DMA_LEN+2
	lda R4
	sta DMA_SRC_STEP
	sta DMA_DST_STEP
	lda R4+1
	sta DMA_SRC_STEP+1
	sta DMA_DST_STEP+1
	lda #1
	sta DMA_START
_dt_wait:
	lda DMA_START
	jmpn _dt_wait
	rts
.endif

; _dma_src_bc / _dma_dst_bc: set the source or destination from the CPU
; address in BC
.ifused _dma_src_bc
_dma_src_bc:
	jsr _phys
	stc DMA_SRC
	stb DMA_SRC+1
	exd
	stc DMA_SRC_PAGE
	stb DMA_SRC_PAGE+1
	exd
	rts
.endif

.ifused _dma_dst_bc
_dma_dst_bc:
	jsr _phys
	stc DMA_DST
	stb DMA_DST+1
	exd
	stc DMA_DST_PAGE
	stb DMA_DST_PAGE+1
	exd
	rts
.endif

; _dma_dst_vram: A = VRAM address bits 17-16, BC = bits 15-0 -> the destination
.ifused _dma_dst_vram
_dma_dst_vram:
	stc DMA_DST
	stb DMA_DST+1               ; (DMA keeps offset bits 12-0)
	asl a
	asl a
	asl a
	and #$18
	stc R6
	ldc a
	lda b
	lsr a
	lsr a
	lsr a
	lsr a
	lsr a
	ora c                       ; page $8000 + address bits 17-13
	sta DMA_DST_PAGE
	lda #$80
	sta DMA_DST_PAGE+1
	ldc R6
	rts
.endif

.ifused mem_copy
mem_copy:
	STBC_M R6                   ; destination
	exe
	STBC_M R5                   ; length
	exe
	lda R5
	ora R5+1
	jpnz _mc_go
	rts
_mc_go:
	jsr dma_wait
	SET16 R4, 1                 ; forward
	; Backward if the destination is after the source and they overlap:
	; 0 <= destination - source < length
	exd                         ; BC = source, DD = destination
	lda R6
	sub c
	sta R7
	lda R6+1
	sbc b
	jmpc _mc_set                ; destination < source
	sta R7+1
	lda R7
	sub R5
	lda R7+1
	sbc R5+1
	jpnc _mc_set                ; no overlap
	SET16 R4, $FFFF             ; backward: from the last byte of each
	lda R5
	sub #1
	sta R7
	lda R5+1
	sbc #0
	sta R7+1                    ; R7 = length - 1
	lda c
	add R7
	ldc a
	lda b
	adc R7+1
	ldb a                       ; source end
	lda R6
	add R7
	sta R6
	lda R6+1
	adc R7+1
	sta R6+1                    ; destination end
_mc_set:
	PUSHBC
	LDBC_M R6
	jsr _dma_dst_bc
	PULLBC
	jsr _dma_src_bc
	lda #0
	jmp _dma_tail
.endif

.ifused mem_fill
mem_fill:
	sta R4                      ; value, for now
	exd
	STBC_M R5                   ; length
	exd
	lda R5
	ora R5+1
	jpnz _mf_go
	rts
_mf_go:
	jsr dma_wait
	lda R4
	sta DMA_FILL
	jsr _dma_dst_bc
	SET16 R4, 1
	lda #DMA_FILL_MODE
	jmp _dma_tail
.endif

.ifused vram_write
vram_write:
	exe
	STBC_M R5                   ; length
	exe
	pha
	lda R5
	ora R5+1
	jpnz _vw_go
	pla
	rts
_vw_go:
	jsr dma_wait
	pla
	jsr _dma_dst_vram
	exd
	jsr _dma_src_bc
	SET16 R4, 1
	lda #0
	jmp _dma_tail
.endif

.ifused vram_fill
vram_fill:
	pha
	exd
	STBC_M R5                   ; length
	exd
	lda R5
	ora R5+1
	jpnz _vf_go
	pla
	rts
_vf_go:
	jsr dma_wait
	pla
	jsr _dma_dst_vram
	exe
	stc DMA_FILL
	exe
	SET16 R4, 1
	lda #DMA_FILL_MODE
	jmp _dma_tail
.endif

.ifused phys_copy
phys_copy:
	jsr dma_wait
	stc DMA_DST_PAGE
	stb DMA_DST_PAGE+1
	exd
	stc DMA_DST
	stb DMA_DST+1
	exd
	exe
	stc DMA_SRC_PAGE
	stb DMA_SRC_PAGE+1
	exe
	MOV16 DMA_SRC, R0
	MOV16 R5, R1
	lda R5
	ora R5+1
	jpnz _pc_go
	rts
_pc_go:
	SET16 R4, 1
	lda #0
	jmp _dma_tail
.endif

.ifused phys_fill
phys_fill:
	pha
	jsr dma_wait
	pla
	sta DMA_FILL
	stc DMA_DST_PAGE
	stb DMA_DST_PAGE+1
	exd
	stc DMA_DST
	stb DMA_DST+1
	exd
	exe
	STBC_M R5
	exe
	lda R5
	ora R5+1
	jpnz _pf_go
	rts
_pf_go:
	SET16 R4, 1
	lda #DMA_FILL_MODE
	jmp _dma_tail
.endif
