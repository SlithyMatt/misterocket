; Sound demo for MiSTeRocket: the phase 3 APU
;
; Plays a short loop that uses all three sound sources:
;   - PSG voice 0: the melody (a narrow pulse wave, with a decay)
;   - PSG voice 1: a noise hi-hat on the off-beats
;   - FM channels 0-2: organ chords, one patch on the YM2151
;   - PCM channel 0: the bass, a 32-sample 16-bit sawtooth that loops,
;     with its pitch set for each note
;   - PCM channel 1: a snare, 4096 8-bit samples of decaying noise
; The buttons play sounds over it:
;   A (or 1)  the snare on PCM channel 2, higher
;   B (or 2)  a bell on FM channel 7, another patch
;   X (or 3)  a falling laser on PSG voice 2 (sawtooth)
;   Y (or 4)  music on or off
; The program makes its two samples itself when it starts, in SDRAM after
; the program, so the file holds no sound data.
;
; Build from the repository root:
;   r88asm -I sdk -o demo/audio.R88 demo/audio.asm
;
; It uses the SDK (sdk/README.md) for startup, the frame interrupt, the text
; layer, input and the YM2151 (patches, notes and key codes), and sets the
; PSG and PCM registers itself.
;
; Memory while running:
;   slot 0     $0000-$1FFF  this program
;   slot 1     $2000-$3FFF  variables (SDRAM)
;   slot 6     $C000-$DFFF  SDRAM $10000-$11FFF while making the samples,
;                           then the VDP tables (palette at $C400)
;   SDRAM $10000: the snare; $11000: the bass cycle

; The text layer: layer 0, a 64x32 map at VRAM $0000, the font at $1000
TEXT_LAYER  = 0
TEXT_MAP    = $0000
TEXT_FONT   = $1000
.include "sdk.inc"

PALETTE     = $C400

SNARE       = $010000       ; SDRAM addresses of the samples
SNARE_LEN   = 4096
BASS        = $011000
BASS_LEN    = 32
SAMPLE_PAGE = SNARE >> 13   ; SDRAM page holding both, mapped at $C000
SNARE_CPU   = $C000
BASS_CPU    = $C000 + (BASS - SNARE)

FIRST_NOTE  = 33            ; the note tables start at A1 (MIDI note numbers)
STEP_FRAMES = 7             ; frames per 16th note (about 128 beats a minute)
BELL_NOTE   = 84            ; C6
BELL_CH     = 7

BG          = 2             ; palette indexes
FLASH       = 3

; Variables
VARS        = $2000
step        = VARS+1        ; 16th note in the 4-bar loop, 0-63
step_timer  = VARS+2        ; frames to the next step
music_on    = VARS+3
env         = VARS+4        ; melody volume
hat         = VARS+5        ; hi-hat volume
laser_t     = VARS+6        ; frames of laser left
laser_f     = VARS+7        ; 2 bytes: laser frequency
flash       = VARS+12       ; frames of background flash left
fm_ch       = VARS+13       ; play_note: channel
note        = VARS+14       ; play_note: MIDI note
chord_i     = VARS+15
ptr         = VARS+16       ; 2 bytes
count       = VARS+18       ; 2 bytes
mask        = VARS+20
half        = VARS+21
tmp         = VARS+22

; Write a YM2151 register
.macro FM reg, value
	lda #reg
	ldc #value
	jsr fm_write
.endmacro

; Draw a zero-terminated string at a tile row and column
.macro TEXT string, trow, tcol
	lda #tcol
	ldc #trow
	jsr text_at
	LDBC string
	jsr text_print
.endmacro

main:
	lda #0                      ; SDRAM is not cleared, so set every variable
	sta music_on
	sta env
	sta hat
	sta laser_t
	sta flash

	jsr make_samples

	lda #PAGE_VDP_TABLES.low    ; slot 6: palette
	sta MMU_SLOT6
	lda #PAGE_VDP_TABLES.high
	sta MMU_SLOT6+1

	; The screen: white text on a dark blue backdrop
	SET8 VID_CTRL, 0
	lda #$FF
	sta PALETTE + 1 * 4
	sta PALETTE + 1 * 4 + 1
	sta PALETTE + 1 * 4 + 2
	SET8 PALETTE + BG * 4, $10
	SET8 PALETTE + BG * 4 + 1, $18
	SET8 PALETTE + BG * 4 + 2, $48
	SET8 PALETTE + FLASH * 4, $50
	SET8 PALETTE + FLASH * 4 + 1, $28
	SET8 PALETTE + FLASH * 4 + 2, $88
	SET8 VID_BACKDROP, BG
	jsr text_init               ; the font and a clear map, by DMA
	lda #0                      ; text in palette offset 0: entry 1
	jsr text_set_color
	SET8 VID_CTRL, 0
	TEXT title_text, 3, 9
	TEXT music1_text, 7, 6
	TEXT music2_text, 8, 6
	TEXT music3_text, 9, 6
	TEXT a_text, 13, 6
	TEXT b_text, 14, 6
	TEXT x_text, 15, 6
	TEXT y_text, 16, 6
	SET8 VID_CTRL, VID_L0

	jsr init_sound
	jsr music_start

; Each frame: the controls, the envelopes and effects, then the music
loop:
	jsr wait_frame
	jsr read_controls
	jsr update_sounds
	lda music_on
	jmpz loop
	lda step_timer
	dec a
	sta step_timer
	jpnz loop
	lda #STEP_FRAMES
	sta step_timer
	jsr music_step
	jmp loop

; ---------------------------------------------------------------------------
; make_samples: the snare and the bass cycle, in SDRAM through slot 6
; ---------------------------------------------------------------------------
make_samples:
	lda #SAMPLE_PAGE.low
	sta MMU_SLOT6
	lda #SAMPLE_PAGE.high
	sta MMU_SLOT6+1

	; Snare: 8 blocks of 512 random samples, each block half as loud as the
	; one before: (RANDOM & mask) - (mask + 1) / 2, with mask $FF, $7F, ... $01
	LDBC SNARE_CPU
	lda #$FF
	sta mask
mk_block:
	lsr a
	inc a
	sta half
	SET16 count, 512
mk_sample:
	lda RANDOM
	and mask
	sub half
	sta (bc)
	inc bc
	lda count
	sub #1
	sta count
	lda count+1
	sbcz
	sta count+1
	ora count
	jpnz mk_sample
	lda mask
	lsr a
	sta mask
	jpnz mk_block

	; Bass: one cycle of a sawtooth, 32 16-bit samples from -32768 up
	LDBC BASS_CPU
	lda #0
	sta tmp                     ; high byte + $80
mk_bass:
	lda #0
	sta (bc)
	inc bc
	lda tmp
	xor #$80
	sta (bc)
	inc bc
	lda tmp
	add #256 / BASS_LEN
	sta tmp
	jpnz mk_bass
	rts

; ---------------------------------------------------------------------------
; init_sound: the voices, channels and patches
; ---------------------------------------------------------------------------
init_sound:
	SET8 PSG_SEL, 0             ; melody: a narrow pulse
	SET8 PSG_WAVE, WAVE_PULSE
	SET8 PSG_WIDTH, $40
	SET8 PSG_SEL, 1             ; hi-hat: high noise
	SET8 PSG_WAVE, WAVE_NOISE
	SET16 PSG_FREQ, $5000
	SET8 PSG_SEL, 2             ; laser: sawtooth
	SET8 PSG_WAVE, WAVE_SAW

	SET8 PCM_SEL, 0             ; bass
	SET24 PCM_START, BASS
	SET24 PCM_LEN, BASS_LEN
	SET24 PCM_LOOP, 0
	SET8 PCM_VOL_L, $70
	SET8 PCM_VOL_R, $70
	SET8 PCM_SEL, 1             ; snare, left of center
	SET24 PCM_START, SNARE
	SET24 PCM_LEN, SNARE_LEN
	SET16 PCM_PITCH, $0800
	SET8 PCM_VOL_L, $A0
	SET8 PCM_VOL_R, $60
	SET8 PCM_SEL, 2             ; the snare again, higher, right of center
	SET24 PCM_START, SNARE
	SET24 PCM_LEN, SNARE_LEN
	SET16 PCM_PITCH, $0C00
	SET8 PCM_VOL_L, $60
	SET8 PCM_VOL_R, $C0

	SET8 MIX_FM, $C0
	lda #0                      ; organ on FM channels 0-2
	LDBC organ_patch
	jsr fm_patch
	lda #1
	LDBC organ_patch
	jsr fm_patch
	lda #2
	LDBC organ_patch
	jsr fm_patch
	lda #BELL_CH                ; bell on channel 7
	LDBC bell_patch
	jsr fm_patch
	rts

; ---------------------------------------------------------------------------
; Music
; ---------------------------------------------------------------------------
music_start:
	lda #1
	sta music_on
	sta step_timer              ; the first step on the next frame
	lda #0
	sta step
	SET8 PCM_SEL, 0             ; the bass plays all the time; notes change its pitch
	SET8 PCM_CTRL, PCM_PLAY|PCM_REPEAT|PCM_16BIT
	rts

music_stop:
	lda #0
	sta music_on
	sta env
	sta hat
	SET8 PCM_SEL, 0
	SET8 PCM_CTRL, 0
	FM $08, 0                   ; key off the chord
	FM $08, 1
	FM $08, 2
	rts

; One 16th note: start whatever the tables have for this step
music_step:
	lda step                    ; melody: 0 nothing new, $FF off, or a note
	add #melody.low
	ldc a
	lda #melody.high
	adcz
	ldb a
	lda (bc)
	jmpz mu_bass
	cpa #$FF
	jpnz mu_mel_on
	lda #0
	sta env
	jmpr mu_bass
mu_mel_on:
	sub #FIRST_NOTE             ; BC = psg_freq + 2 * (note - FIRST_NOTE)
	asl a
	add #psg_freq.low
	ldc a
	lda #psg_freq.high
	adcz
	ldb a
	SET8 PSG_SEL, 0
	lda (bc)
	sta PSG_FREQ
	inc bc
	lda (bc)
	sta PSG_FREQ+1
	lda #48
	sta env

mu_bass:
	lda step                    ; bass: 0 nothing new, or a note
	add #bass.low
	ldc a
	lda #bass.high
	adcz
	ldb a
	lda (bc)
	jmpz mu_chord
	sub #FIRST_NOTE
	asl a
	add #bass_pitch.low
	ldc a
	lda #bass_pitch.high
	adcz
	ldb a
	SET8 PCM_SEL, 0
	lda (bc)
	sta PCM_PITCH
	inc bc
	lda (bc)
	sta PCM_PITCH+1

mu_chord:
	lda step                    ; a new chord at the start of each bar
	and #15
	jpnz mu_chord_off
	lda step                    ; ptr = chords + 3 * bar
	lsr a
	lsr a
	lsr a
	lsr a
	sta tmp
	asl a
	add tmp
	add #chords.low
	sta ptr
	lda #chords.high
	adcz
	sta ptr+1
	lda #0
	sta chord_i
mu_chord_note:
	ldc ptr
	ldb ptr+1
	lda (bc)
	sta note
	inc bc
	stc ptr
	stb ptr+1
	lda chord_i
	sta fm_ch
	jsr play_note
	lda chord_i
	inc a
	sta chord_i
	cpa #3
	jpnz mu_chord_note
	jmpr mu_drums
mu_chord_off:
	cpa #15                     ; and a short gap before the next
	jpnz mu_drums
	FM $08, 0
	FM $08, 1
	FM $08, 2

mu_drums:
	lda step                    ; hi-hat on the off-beats
	and #3
	cpa #2
	jpnz mu_snare
	lda #22
	sta hat
mu_snare:
	lda step                    ; snare on beats 2 and 4
	and #7
	cpa #4
	jpnz mu_next
	SET8 PCM_SEL, 1
	SET8 PCM_CTRL, PCM_PLAY
	lda #3
	sta flash
mu_next:
	lda step
	inc a
	and #63
	sta step
	rts

; ---------------------------------------------------------------------------
; update_sounds: each frame, the melody and hi-hat envelopes, the laser and
; the background flash
; ---------------------------------------------------------------------------
update_sounds:
	SET8 PSG_SEL, 0             ; melody: decays to 24 and holds there
	lda env
	jmpz us_mel_vol
	cpa #25
	jpnc us_mel_set
	dec a
	sta env
us_mel_set:
	ora #PSG_LEFT|PSG_RIGHT
us_mel_vol:
	sta PSG_VOL

	SET8 PSG_SEL, 1             ; hi-hat: down by 4 a frame
	lda hat
	jmpz us_hat_vol
	sub #4
	jpnc us_hat_next
	lda #0
us_hat_next:
	sta hat
	lda hat
	jmpz us_hat_vol
	ora #PSG_LEFT|PSG_RIGHT
us_hat_vol:
	sta PSG_VOL

	lda laser_t                 ; laser: falling and fading
	jmpz us_flash
	dec a
	sta laser_t
	SET8 PSG_SEL, 2
	lda laser_f
	sta PSG_FREQ
	lda laser_f+1
	sta PSG_FREQ+1
	lda laser_t
	asl a
	jmpz us_laser_vol
	ora #PSG_LEFT|PSG_RIGHT
us_laser_vol:
	sta PSG_VOL
	lda laser_f
	sub #192
	sta laser_f
	lda laser_f+1
	sbcz
	sta laser_f+1

us_flash:
	lda flash                   ; the background flashes with the snare
	jmpz us_bg
	dec a
	sta flash
	SET8 VID_BACKDROP, FLASH
	rts
us_bg:
	SET8 VID_BACKDROP, BG
	rts

; ---------------------------------------------------------------------------
; read_controls: buttons A, B, X, Y (or keys 1-4) pressed since the last frame
; ---------------------------------------------------------------------------
read_controls:
	jsr input_update
	lda joy_pressed             ; buttons pressed since the last frame
	and #JOY_A
	jmpz rc_b
	jsr sfx_snare
rc_b:
	lda joy_pressed
	and #JOY_B
	jmpz rc_x
	jsr sfx_bell
rc_x:
	lda joy_pressed
	and #JOY_X
	jmpz rc_y
	jsr sfx_laser
rc_y:
	lda joy_pressed
	and #JOY_Y
	jmpz rc_keys
	jsr toggle_music
rc_keys:
	jsr key_get                 ; every key pressed
	jmpz rc_done
	cpa #'1'
	jpnz rc_not_1
	jsr sfx_snare
	jmpr rc_keys
rc_not_1:
	cpa #'2'
	jpnz rc_not_2
	jsr sfx_bell
	jmpr rc_keys
rc_not_2:
	cpa #'3'
	jpnz rc_not_3
	jsr sfx_laser
	jmpr rc_keys
rc_not_3:
	cpa #'4'
	jpnz rc_keys
	jsr toggle_music
	jmpr rc_keys
rc_done:
	rts

sfx_snare:
	SET8 PCM_SEL, 2
	SET8 PCM_CTRL, PCM_PLAY
	lda #3
	sta flash
	rts

sfx_bell:
	lda #BELL_CH
	sta fm_ch
	lda #BELL_NOTE
	sta note
	jmp play_note

sfx_laser:
	lda #24
	sta laser_t
	SET16 laser_f, $1400        ; about 3.8 kHz, falling to 380 Hz
	rts

toggle_music:
	lda music_on
	jmpz music_start
	jmp music_stop

; ---------------------------------------------------------------------------
; play_note: FM, `note` (MIDI) on channel `fm_ch`: key off, the key code, key on
; ---------------------------------------------------------------------------
play_note:
	lda note
	jsr fm_kc
	ldc a
	lda fm_ch
	jmp fm_note

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
title_text:  .byte "MiSTeRocket Sound Demo", 0
music1_text: .byte "PSG: melody and hi-hat", 0
music2_text: .byte "FM:  organ chords", 0
music3_text: .byte "PCM: bass and snare", 0
a_text:      .byte "A or 1: snare (PCM)", 0
b_text:      .byte "B or 2: bell (FM)", 0
x_text:      .byte "X or 3: laser (PSG)", 0
y_text:      .byte "Y or 4: music on/off", 0

; YM2151 patches: register for channel 0, value. Operators are in register
; order: M1 (+$00), M2 (+$08), C1 (+$10), C2 (+$18).
organ_patch:                    ; algorithm 7: three operators added together
	.byte $20, $C7              ; both sides, no feedback, algorithm 7
	.byte $40, $01, $48, $02, $50, $02, $58, $04    ; multiples 1, -, 2, 4
	.byte $60, 28, $68, 127, $70, 38, $78, 50       ; levels (M2 off)
	.byte $80, $12, $88, $12, $90, $12, $98, $12    ; attack 18
	.byte $A0, 2, $A8, 2, $B0, 2, $B8, 2            ; slow first decay
	.byte $C0, 0, $C8, 0, $D0, 0, $D8, 0            ; no second decay
	.byte $E0, $16, $E8, $16, $F0, $16, $F8, $16    ; sustain level 1, release 6
	.byte 0
bell_patch:                     ; algorithm 4: two modulator-carrier pairs
	.byte $20, $C4
	.byte $40, $03, $48, $37, $50, $01, $58, $02    ; M1 x3 into C1 x1, M2 x7 into C2 x2
	.byte $60, 30, $68, 40, $70, 8, $78, 20
	.byte $80, $1F, $88, $1F, $90, $1F, $98, $1F    ; instant attack
	.byte $A0, 6, $A8, 9, $B0, 5, $B8, 7            ; then decay away
	.byte $C0, 0, $C8, 0, $D0, 0, $D8, 0
	.byte $E0, $F8, $E8, $F8, $F0, $F6, $F8, $F6
	.byte 0

; The tune: 4 bars of 16 steps, C - Am - F - G. Melody: 0 nothing new,
; $FF off, otherwise a MIDI note. Bass: 0 or a note.
melody:
	.byte 76, 0, 79, 0, 84, 0, 79, 0, 76, 0, 74, 0, 72, 0, $FF, 0
	.byte 72, 0, 76, 0, 81, 0, 76, 0, 72, 0, 71, 0, 69, 0, $FF, 0
	.byte 69, 0, 72, 0, 77, 0, 76, 0, 74, 0, 72, 0, 74, 0, 76, 0
	.byte 79, 0, 0, 0, 77, 0, 76, 0, 74, 0, 0, 0, 71, 0, $FF, 0
bass:
	.byte 36, 0, 0, 36, 0, 0, 48, 0, 36, 0, 0, 36, 0, 0, 43, 0
	.byte 33, 0, 0, 33, 0, 0, 45, 0, 33, 0, 0, 33, 0, 0, 40, 0
	.byte 41, 0, 0, 41, 0, 0, 53, 0, 41, 0, 0, 41, 0, 0, 48, 0
	.byte 43, 0, 0, 43, 0, 0, 55, 0, 43, 0, 0, 43, 0, 0, 50, 0
chords:                         ; three notes for each bar
	.byte 60, 64, 67            ; C4 E4 G4
	.byte 57, 60, 64            ; A3 C4 E4
	.byte 53, 57, 60            ; F3 A3 C4
	.byte 55, 59, 62            ; G3 B3 D4

; Note tables from A1 (MIDI 33) to C7 (96)
psg_freq:                       ; PSG frequency: Hz * 65536 / 48828
	.word $004A, $004E, $0053, $0058, $005D, $0063, $0068, $006F	; A1-E2
	.word $0075, $007C, $0084, $008B, $0094, $009C, $00A6, $00B0	; F2-C3
	.word $00BA, $00C5, $00D1, $00DD, $00EA, $00F8, $0107, $0117	; C#3-G#3
	.word $0127, $0139, $014B, $015F, $0174, $018A, $01A2, $01BA	; A3-E4
	.word $01D5, $01F1, $020E, $022D, $024F, $0272, $0297, $02BE	; F4-C5
	.word $02E8, $0314, $0343, $0375, $03A9, $03E1, $041C, $045B	; C#5-G#5
	.word $049D, $04E3, $052E, $057D, $05D0, $0629, $0686, $06EA	; A5-E6
	.word $0753, $07C2, $0839, $08B6, $093A, $09C7, $0A5C, $0AF9	; F6-C7
bass_pitch:                     ; PCM pitch for the 32-sample cycle: Hz * 32 * 4096 / 48828
	.word $0094, $009C, $00A6, $00B0, $00BA, $00C5, $00D1, $00DD	; A1-E2
	.word $00EA, $00F8, $0107, $0117, $0127, $0139, $014B, $015F	; F2-C3
	.word $0174, $018A, $01A2, $01BA, $01D5, $01F1, $020E, $022D	; C#3-G#3
	.word $024F, $0272, $0297, $02BE, $02E8, $0314, $0343, $0375	; A3-E4
	.word $03A9, $03E1, $041C, $045B, $049D, $04E3, $052E, $057D	; F4-C5
	.word $05D0, $0629, $0686, $06EA, $0753, $07C2, $0839, $08B6	; C#5-G#5
	.word $093A, $09C7, $0A5C, $0AF9, $0BA0, $0C51, $0D0D, $0DD3	; A5-E6
	.word $0EA6, $0F85, $1071, $116B, $1274, $138D, $14B7, $15F2	; F6-C7

.include "sdk.asm"
