; MiSTeRocket SDK: Save RAM
;
;   save_check  BC -> 4 bytes: carry clear if Save RAM starts with them (the
;               program's signature), set if not (no save data yet)
;   save_format BC -> 4 bytes: clear Save RAM, and put them at its start
;   save_read   BC = destination (CPU address), DD = Save RAM offset
;               (0-$7FFF), EE = length: copy from Save RAM
;   save_write  BC = Save RAM offset, DD = source (CPU address), EE = length:
;               copy into Save RAM
;
; Save RAM is 32 KB at pages $8100-$8103 (PAGE_SAVE). The core writes it to the
; program's save file half a second after the last change, so writing it is
; all a program needs to do. save_check and save_format use the SDK window;
; save_read and save_write use DMA channel 0.

.ifused save_check
save_check:
	WINDOW_OPEN PAGE_SAVE
	LDDD SDK_WINDOW
	lda #4
	sta R6
_sc_loop:
	lda (dd)
	sta R7
	lda (bc)
	xor R7
	jpnz _sc_bad
	inc bc
	inc dd
	lda R6
	dec a
	sta R6
	jpnz _sc_loop
	WINDOW_CLOSE
	clc
	rts
_sc_bad:
	WINDOW_CLOSE
	sec
	rts
.endif

.ifused save_format
save_format:
	PUSHBC
	LDBC PAGE_SAVE
	LDDD 0
	lda #0
	LDEE $8000
	jsr phys_fill
	PULLBC
	exd                         ; DD -> the signature
	LDBC 0                      ; at Save RAM offset 0
	LDEE 4
	jmp save_write
.endif

.ifused save_read
save_read:
	exe
	STBC_M R1                   ; length
	exe
	exd
	STBC_M R0                   ; Save RAM offset (DMA keeps bits 12-0)
	exd
	lda R0+1                    ; source page: $8100 + offset / $2000
	lsr a
	lsr a
	lsr a
	lsr a
	lsr a
	exe
	ldc a
	ldb #PAGE_SAVE >> 8
	exe
	jsr _phys                   ; DD = destination page, BC = offset
	exd
	jmp phys_copy
.endif

.ifused save_write
save_write:
	exe
	STBC_M R1                   ; length
	exe
	STBC_M R5                   ; Save RAM offset
	exd                         ; BC = source
	jsr _phys                   ; DD = source page, BC = source offset
	STBC_M R0
	exd
	exe                         ; EE = source page
	exd
	LDBC_M R5                   ; DD = destination offset
	exd
	lda R5+1                    ; BC = destination page
	lsr a
	lsr a
	lsr a
	lsr a
	lsr a
	ldc a
	ldb #PAGE_SAVE >> 8
	jmp phys_copy
.endif
