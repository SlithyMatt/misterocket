; MiSTeRocket SDK: sound
;
;   fm_write    A = YM2151 register, C = value: waits while the chip is busy,
;               then writes
;   fm_patch    A = channel 0-7, BC -> a patch: pairs of (register for
;               channel 0, value), ending with a 0. The channel is added to
;               each register. Operator registers ($40-$FF) are 8 apart, in
;               the order M1, M2, C1, C2.
;   fm_note     A = channel, C = key code (octave in bits 6-4, note in 3-0):
;               key off, set the key code, key on with all four operators
;   fm_off      A = channel: key off
;   fm_kc       A = MIDI note number (13-108) -> A = YM2151 key code
;   psg_set     A = voice 0-15, BC = frequency, DD = PSG_VOL (volume 0-63,
;               PSG_LEFT, PSG_RIGHT), EE = waveform (WAVE_...), R0 = pulse width
;   psg_freq    A = voice, BC = frequency
;   psg_off     A = voice: volume 0
;   psg_note    A = MIDI note number (0-127) -> BC = PSG frequency
;   pcm_play    A = channel 0-7, BC -> 14 bytes: start (3), length (3), loop
;               point (3), pitch (2), left volume, right volume, and PCM_CTRL's
;               PCM_REPEAT and PCM_16BIT bits; the channel starts playing
;   pcm_stop    A = channel
;
; PSG frequency: Hz * 65536 / 48828 (A440 is 590). PCM pitch: $1000 plays
; samples at 48828 Hz; a sample recorded at r Hz is r * 4096 / 48828.

.ifused fm_write
fm_write:
	ldb a
_fw_wait:
	lda FM_STATUS
	jmpn _fw_wait
	stb FM_ADDR
	stc FM_DATA
	rts
.endif

.ifused fm_patch
fm_patch:
	sta R6                      ; the channel
	exd                         ; DD -> the patch
_fp_loop:
	lda (dd)
	jmpz _fp_done
	add R6
	sta R7
	inc dd
	lda (dd)
	ldc a
	inc dd
	lda R7
	jsr fm_write
	jmpr _fp_loop
_fp_done:
	rts
.endif

.ifused fm_note
fm_note:
	sta R6
	stc R7
	ldc a
	lda #$08                    ; key off
	jsr fm_write
	lda R6
	add #$28                    ; key code
	ldc R7
	jsr fm_write
	lda R6
	ora #$78                    ; key on: all operators
	ldc a
	lda #$08
	jmp fm_write
.endif

.ifused fm_off
fm_off:
	ldc a
	lda #$08
	jmp fm_write
.endif

; Octaves run from C# to C: notes 0-11 are codes 0, 1, 2, 4, 5, 6, 8, 9, 10,
; 12, 13, 14
.ifused fm_kc
fm_kc:
	sub #13
	jpnc _fk_ok
	lda #0                      ; below the lowest
	rts
_fk_ok:
	ldc #12
	jsr div8                    ; A = octave, C = note
	cpa #8
	jpnc _fk_in
	lda #$7E                    ; above the highest
	rts
_fk_in:
	asl a
	asl a
	asl a
	asl a
	sta R6
	lda c
	add #_fm_notes & $FF
	ldc a
	lda #_fm_notes >> 8
	adcz
	ldb a
	lda (bc)
	ora R6
	rts
_fm_notes:
	.byte 0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14
.endif

.ifused psg_set
psg_set:
	sta PSG_SEL
	stc PSG_FREQ
	stb PSG_FREQ+1
	exe
	stc PSG_WAVE
	exe
	lda R0
	sta PSG_WIDTH
	exd
	stc PSG_VOL
	exd
	rts
.endif

.ifused psg_freq
psg_freq:
	sta PSG_SEL
	stc PSG_FREQ
	stb PSG_FREQ+1
	rts
.endif

.ifused psg_off
psg_off:
	sta PSG_SEL
	lda #0
	sta PSG_VOL
	rts
.endif

; From a table of the top octave (MIDI 116-127), halved for each octave down
.ifused psg_note
psg_note:
	and #$7F
	neg
	add #127                    ; semitones below 127
	ldc #12
	jsr div8                    ; A = octaves down, C = semitones
	sta R5
	lda #11
	sub c
	asl a
	add #_psg_notes & $FF
	ldc a
	lda #_psg_notes >> 8
	adcz
	ldb a
	lda (bc)
	sta R6
	inc bc
	lda (bc)
	ldb a
	ldc R6
	lda R5
	jmpz _pn_done
_pn_shift:
	lsr b
	ror c
	lda R5
	dec a
	sta R5
	jpnz _pn_shift
_pn_done:
	rts
_psg_notes:                     ; MIDI 116-127: Hz * 65536 / 48828
	.word 8919, 9449, 10011, 10606, 11237, 11905, 12613, 13363, 14157, 14999, 15891, 16836
.endif

.ifused pcm_play
pcm_play:
	sta PCM_SEL
	LDDD PCM_START
	lda #13
	sta R6
_pp_loop:
	lda (bc)
	sta (dd)
	inc bc
	inc dd
	lda R6
	dec a
	sta R6
	jpnz _pp_loop
	lda (bc)
	ora #PCM_PLAY
	sta PCM_CTRL
	rts
.endif

.ifused pcm_stop
pcm_stop:
	sta PCM_SEL
	lda #0
	sta PCM_CTRL
	rts
.endif
