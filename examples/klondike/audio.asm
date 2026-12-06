; Klondike: music and sound effects
;
; The music is a 4-bar loop: FM chords on channels 0-2 and an FM bass on
; channel 3, a PSG melody on voice 0 and a PSG noise hi-hat on voice 1. A win
; plays a fanfare on FM channel 7 (a bell) and the PSG.
;
; The sound effects are PCM samples the program makes when it starts, in
; SDRAM at $10000: a card snapping down, a card flipping, and a buzz for a
; move that isn't allowed. They play on PCM channels 0-3 in turn.

STEP_FRAMES = 9                 ; frames per eighth note
LOOP_STEPS  = 32
BASS_CH     = 3
BELL_CH     = 7

SAMPLES     = $10000            ; SDRAM
S_SNAP      = SAMPLES
SNAP_LEN    = 1536
S_FLIP      = SAMPLES + $0600
FLIP_LEN    = 768
S_BUZZ      = SAMPLES + $0900
BUZZ_LEN    = 2048
SAMPLE_CPU  = $A000             ; where slot 5 shows them while they're made

audio_init:
	; the samples, through slot 5
	MAP 5, PAGE_SDRAM + (SAMPLES >> 13)
	LDDD SAMPLE_CPU + (S_SNAP - SAMPLES)    ; snap: noise, halving every 192
	SET16 ai_n, SNAP_LEN
	SET8 ai_every, 192
	jsr make_noise
	LDDD SAMPLE_CPU + (S_FLIP - SAMPLES)    ; flip: noise, halving every 96
	SET16 ai_n, FLIP_LEN
	SET8 ai_every, 96
	jsr make_noise
	LDDD SAMPLE_CPU + (S_BUZZ - SAMPLES)    ; buzz: a square wave, fading
	lda #0
	sta ai_i
	sta ai_i + 1
ai_buzz:
	lda ai_i + 1                ; the level: 100, down a step every 256
	asl a
	asl a
	sta ai_tmp
	lda #100
	sub ai_tmp
	sta ai_tmp
	lda ai_i                    ; the sign: 16 samples each way
	and #16
	jmpz ai_pos
	lda ai_tmp
	neg
	jmpr ai_put
ai_pos:
	lda ai_tmp
ai_put:
	sta (dd)
	inc dd
	INC16 ai_i
	lda ai_i + 1
	cpa #BUZZ_LEN >> 8
	jpnz ai_buzz
	MAP 5, PAGE_SDRAM + 5       ; slot 5 back to scratch

	; the FM voices
	lda #0
	LDBC pad_patch
	jsr fm_patch
	lda #1
	LDBC pad_patch
	jsr fm_patch
	lda #2
	LDBC pad_patch
	jsr fm_patch
	lda #BASS_CH
	LDBC bass_patch
	jsr fm_patch
	lda #BELL_CH
	LDBC bell_patch
	jsr fm_patch
	SET8 MIX_FM, $A0
	SET8 MIX_PSG, $C0
	jmp music_restart

; make_noise: ai_n samples at DD: random, halving every ai_every samples
make_noise:
	lda #$FF
	sta ai_mask
	lda ai_every
	sta ai_k
mn_sample:
	jsr sdk_rand
	and ai_mask
	sta ai_tmp
	lda ai_mask                 ; centered: - (mask + 1) / 2
	lsr a
	inc a
	ldb a
	lda ai_tmp
	sub b
	sta (dd)
	inc dd
	lda ai_k
	dec a
	sta ai_k
	jpnz mn_count
	lda ai_every
	sta ai_k
	lsr ai_mask
mn_count:
	lda ai_n
	sub #1
	sta ai_n
	lda ai_n + 1
	sbcz
	sta ai_n + 1
	ora ai_n
	jpnz mn_sample
	rts

; ---------------------------------------------------------------------------
; Sound effects
; ---------------------------------------------------------------------------
; play_sample: BC -> a PCM_START..PCM_CTRL description, on the next channel
play_sample:
	lda opt_flags
	and #OPT_NOSOUND
	jpnz ps_off
	lda sfx_ch
	inc a
	and #3
	sta sfx_ch
	jmp pcm_play
ps_off:
	rts

sfx_snap:
	LDBC snap_desc
	jmp play_sample
sfx_flip:
	LDBC flip_desc
	jmp play_sample
sfx_tick:
	LDBC tick_desc
	jmp play_sample
sfx_buzz:
	LDBC buzz_desc
	jmp play_sample
sfx_shuffle:                    ; a riffle: three snaps, quickly
	SET8 riffle, 3
	jmp sfx_snap

.macro SAMPLE start, len, pitch, vol_l, vol_r
	.byte (start) & $FF, ((start) >> 8) & $FF, (start) >> 16
	.byte (len) & $FF, (len) >> 8, 0
	.byte (len) & $FF, (len) >> 8, 0        ; (the loop point at the end: none)
	.word pitch
	.byte vol_l, vol_r, 0
.endmacro
snap_desc:  SAMPLE S_SNAP, SNAP_LEN, $0B00, $90, $90
flip_desc:  SAMPLE S_FLIP, FLIP_LEN, $1400, $90, $90
tick_desc:  SAMPLE S_FLIP, FLIP_LEN, $2000, $50, $50
buzz_desc:  SAMPLE S_BUZZ, BUZZ_LEN, $0800, $90, $90

; ---------------------------------------------------------------------------
; Music
; ---------------------------------------------------------------------------
; music_restart: start the loop from the top, or silence it if it's off
music_restart:
	jsr music_silence
	lda #0
	sta mu_step
	sta jingle
	lda #1
	sta mu_timer
	rts

music_silence:
	lda #0
	sta mu_env
	sta mu_hat
	lda #0
	jsr psg_off
	lda #1
	jsr psg_off
	lda #0
	jsr fm_off
	lda #1
	jsr fm_off
	lda #2
	jsr fm_off
	lda #BASS_CH
	jmp fm_off

; music_tick: every frame
music_tick:
	lda riffle                  ; the shuffle's snaps, 4 frames apart
	jmpz mt_jingle
	lda frames
	and #3
	jpnz mt_jingle
	lda riffle
	dec a
	sta riffle
	jmpz mt_jingle
	jsr sfx_snap
mt_jingle:
	lda jingle
	jmpz mt_music
	jmp jingle_tick
mt_music:
	lda opt_flags
	and #OPT_NOMUSIC
	jmpz mt_on
	rts
mt_on:
	; the melody's envelope: down 1 every other frame, to 10
	lda frames
	and #1
	jpnz mt_hat
	lda mu_env
	cpa #11
	jpnc mt_hat
	dec a
	sta mu_env
	ora #PSG_LEFT | PSG_RIGHT
	ldc a
	lda #0
	sta PSG_SEL
	stc PSG_VOL
mt_hat:
	lda mu_hat                  ; the hi-hat: down 4 a frame
	jmpz mt_step
	sub #4
	jpnc mt_hatset
	lda #0
mt_hatset:
	sta mu_hat
	ora #PSG_LEFT | PSG_RIGHT
	ldc a
	lda #1
	sta PSG_SEL
	stc PSG_VOL
mt_step:
	lda mu_timer
	dec a
	sta mu_timer
	jmpz mu_next
	rts
mu_next:
	lda #STEP_FRAMES
	sta mu_timer
	; melody: 0 holds, $FF stops, else a note
	lda mu_step
	add #melody & $FF
	ldc a
	lda #melody >> 8
	adcz
	ldb a
	lda (bc)
	jmpz mu_hat_step
	cpa #$FF
	jpnz mu_note
	lda #0
	sta mu_env
	lda #0
	jsr psg_off
	jmpr mu_hat_step
mu_note:
	jsr psg_note
	SET8 R0, $40                ; a quarter-width pulse
	lda #0
	LDDD 40 | PSG_LEFT | PSG_RIGHT
	LDEE WAVE_PULSE
	jsr psg_set
	SET8 mu_env, 40
mu_hat_step:
	lda mu_step                 ; a hi-hat on the off-beats
	and #1
	jmpz mu_chord
	SET8 R0, $80
	lda #1
	LDBC 9000
	LDDD 20 | PSG_LEFT | PSG_RIGHT
	LDEE WAVE_NOISE
	jsr psg_set
	SET8 mu_hat, 20
mu_chord:
	lda mu_step                 ; a chord at the start of each bar
	and #7
	jpnz mu_bass
	lda mu_step                 ; bar * 3: the chord's notes
	lsr a
	lsr a
	lsr a
	sta mu_tmp
	asl a
	add mu_tmp
	add #chords & $FF
	sta mu_ptr
	lda #chords >> 8
	adcz
	sta mu_ptr + 1
	lda #0
	sta mu_ch
mu_chord_note:
	ldc mu_ptr
	ldb mu_ptr + 1
	lda (bc)
	inc bc
	stc mu_ptr
	stb mu_ptr + 1
	jsr fm_kc
	ldc a
	lda mu_ch
	jsr fm_note
	lda mu_ch
	inc a
	sta mu_ch
	cpa #3
	jpnz mu_chord_note
mu_bass:
	lda mu_step                 ; the bass on the beats
	and #3
	jpnz mu_adv
	lda mu_step
	lsr a
	lsr a
	add #bass & $FF
	ldc a
	lda #bass >> 8
	adcz
	ldb a
	lda (bc)
	jsr fm_kc
	ldc a
	lda #BASS_CH
	jsr fm_note
mu_adv:
	lda mu_step
	inc a
	and #LOOP_STEPS - 1
	sta mu_step
	rts

; sfx_win: the fanfare, then the music again
sfx_win:
	jsr music_silence
	SET8 jingle, 1
	SET8 mu_timer, 1
	SET8 mu_step, 0
	rts

jingle_tick:
	lda mu_timer
	dec a
	sta mu_timer
	jmpz jt_next
	rts
jt_next:
	lda #6
	sta mu_timer
	lda mu_step
	add #fanfare & $FF
	ldc a
	lda #fanfare >> 8
	adcz
	ldb a
	lda (bc)
	jpnz jt_note
	; the end: back to the music
	lda #BELL_CH
	jsr fm_off
	lda #0
	jsr psg_off
	jmp music_restart
jt_note:
	sta mu_tmp
	jsr fm_kc
	ldc a
	lda #BELL_CH
	jsr fm_note
	lda mu_tmp
	add #12
	jsr psg_note
	SET8 R0, $80
	lda #0
	LDDD 30 | PSG_LEFT | PSG_RIGHT
	LDEE WAVE_TRIANGLE
	jsr psg_set
	lda mu_step
	inc a
	sta mu_step
	rts

; C, A minor, F, G
melody:
	.byte 72, 0, 76, 0, 79, 0, 76, 74
	.byte 72, 0, 69, 0, 72, 0, 76, 0
	.byte 77, 0, 76, 0, 72, 0, 69, 0
	.byte 71, 0, 74, 0, 79, 0, 77, $FF
chords:
	.byte 60, 64, 67
	.byte 57, 60, 64
	.byte 53, 57, 60
	.byte 55, 59, 62
bass:
	.byte 36, 43, 33, 40, 41, 36, 43, 38
fanfare:
	.byte 72, 76, 79, 84, 79, 84, 88, 0

; YM2151 voices: register for channel 0, value; operators M1, M2, C1, C2
pad_patch:                      ; algorithm 7: three soft operators added
	.byte $20, $C7
	.byte $40, $01, $48, $02, $50, $02, $58, $04
	.byte $60, 36, $68, 127, $70, 46, $78, 58
	.byte $80, $10, $88, $10, $90, $10, $98, $10
	.byte $A0, 3, $A8, 3, $B0, 3, $B8, 3
	.byte $C0, 0, $C8, 0, $D0, 0, $D8, 0
	.byte $E0, $27, $E8, $27, $F0, $27, $F8, $27
	.byte 0
bass_patch:                     ; algorithm 4, one pair: M1 into C1
	.byte $20, $C4
	.byte $40, $01, $48, $01, $50, $01, $58, $01
	.byte $60, 30, $68, 127, $70, 12, $78, 127
	.byte $80, $1F, $88, $1F, $90, $1F, $98, $1F
	.byte $A0, 8, $A8, 8, $B0, 6, $B8, 6
	.byte $C0, 3, $C8, 3, $D0, 3, $D8, 3
	.byte $E0, $28, $E8, $28, $F0, $28, $F8, $28
	.byte 0
bell_patch:                     ; algorithm 4: two pairs, a bell
	.byte $20, $C4
	.byte $40, $03, $48, $37, $50, $01, $58, $02
	.byte $60, 30, $68, 40, $70, 8, $78, 20
	.byte $80, $1F, $88, $1F, $90, $1F, $98, $1F
	.byte $A0, 6, $A8, 9, $B0, 5, $B8, 7
	.byte $C0, 0, $C8, 0, $D0, 0, $D8, 0
	.byte $E0, $F6, $E8, $F6, $F0, $F6, $F8, $F6
	.byte 0
