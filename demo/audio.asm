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
; Build from the repository root (the definitions first, the font last):
;   r88asm -o demo/audio.R88 sdk/misterocket.inc demo/audio.asm sdk/font8x8.asm
;
; Memory while running:
;   slot 0     $0000-$1FFF  this program
;   slot 1     $2000-$3FFF  variables and the stack (SDRAM)
;   slots 2-5  $4000-$BFFF  VRAM $00000-$07FFF: the text map, then the font
;   slot 6     $C000-$DFFF  SDRAM $10000-$11FFF while making the samples,
;                           then the VDP tables (palette at $C400)
;   SDRAM $10000: the snare; $11000: the bass cycle

PALETTE     = $C400
VRAM_CPU    = $4000
TEXT_MAP    = $0000         ; layer 0: 64x32 map
FONT_AT     = $1000         ; layer 0 tiles: the font, 1 bpp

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
frame_flag  = VARS          ; set by the frame interrupt
step        = VARS+1        ; 16th note in the 4-bar loop, 0-63
step_timer  = VARS+2        ; frames to the next step
music_on    = VARS+3
env         = VARS+4        ; melody volume
hat         = VARS+5        ; hi-hat volume
laser_t     = VARS+6        ; frames of laser left
laser_f     = VARS+7        ; 2 bytes: laser frequency
prev_joy    = VARS+9        ; 2 bytes
key_release = VARS+11
flash       = VARS+12       ; frames of background flash left
fm_ch       = VARS+13       ; fm_note: channel
note        = VARS+14       ; fm_note: MIDI note
chord_i     = VARS+15
ptr         = VARS+16       ; 2 bytes
count       = VARS+18       ; 2 bytes
mask        = VARS+20
half        = VARS+21
tmp         = VARS+22
STACK_TOP   = $4000

.macro LDBC value
	ldb #(value).high
	ldc #(value).low
.endmacro

.macro LDDD value
	LDBC value
	exd
.endmacro

.macro SET8 reg, value
	lda #value
	sta reg
.endmacro

.macro SET16 reg, value
	lda #(value).low
	sta reg
	lda #(value).high
	sta reg+1
.endmacro

.macro SET24 reg, value
	SET16 reg, value
	lda #(value) >> 16
	sta reg+2
.endmacro

; Write a YM2151 register
.macro FM reg, value
	ldb #reg
	ldc #value
	jsr fm_w
.endmacro

; Draw a zero-terminated string at a tile row and column
.macro TEXT string, trow, tcol
	LDDD VRAM_CPU + TEXT_MAP + (trow) * 128 + (tcol) * 2
	LDBC string
	jsr draw_text
.endmacro

.org $0000
start:
	sei
	lds STACK_TOP

	lda #irq.low
	sta VEC_IRQ
	lda #irq.high
	sta VEC_IRQ+1

	lda #0                      ; slots 2-5: VRAM pages 0-3
	sta MMU_SLOT2
	lda #1
	sta MMU_SLOT3
	lda #2
	sta MMU_SLOT4
	lda #3
	sta MMU_SLOT5
	lda #PAGE_VRAM.high
	sta MMU_SLOT2+1
	sta MMU_SLOT3+1
	sta MMU_SLOT4+1
	sta MMU_SLOT5+1

	lda #0                      ; SDRAM is not cleared, so set every variable
	sta frame_flag
	sta music_on
	sta env
	sta hat
	sta laser_t
	sta prev_joy
	sta prev_joy+1
	sta key_release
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
	LDDD VRAM_CPU + FONT_AT
	LDBC font8x8
	SET16 count, 95 * 8
	jsr copy
	TEXT title_text, 3, 9
	TEXT music1_text, 7, 6
	TEXT music2_text, 8, 6
	TEXT music3_text, 9, 6
	TEXT a_text, 13, 6
	TEXT b_text, 14, 6
	TEXT x_text, 15, 6
	TEXT y_text, 16, 6
	SET8 L0_CTRL, LAYER_1BPP|LAYER_MAPW64|LAYER_MAPH32
	SET24 L0_MAP, TEXT_MAP
	SET24 L0_TILES, FONT_AT
	SET8 VID_CTRL, VID_L0

	jsr init_sound
	jsr music_start

	lda #IRQ_FRAME
	sta IRQ_ENABLE
	cli

; Each frame: the controls, the envelopes and effects, then the music
main:
	hlt
	lda frame_flag
	jmpz main
	lda #0
	sta frame_flag
	jsr read_controls
	jsr update_sounds
	lda music_on
	jmpz main
	lda step_timer
	dec a
	sta step_timer
	jpnz main
	lda #STEP_FRAMES
	sta step_timer
	jsr music_step
	jmp main

irq:
	lda #IRQ_FRAME              ; the only interrupt enabled
	sta IRQ_STATUS
	lda #1
	sta frame_flag
	rti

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
	LDDD organ_patch
	jsr load_patch
	lda #1
	LDDD organ_patch
	jsr load_patch
	lda #2
	LDDD organ_patch
	jsr load_patch
	lda #BELL_CH                ; bell on channel 7
	LDDD bell_patch
	jsr load_patch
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
	jsr fm_note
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
; read_controls: buttons and keys
; ---------------------------------------------------------------------------
read_controls:
	lda prev_joy                ; buttons pressed since the last frame
	xor #$FF
	and JOY0_L
	sta tmp
	lda JOY0_L
	sta prev_joy
	lda tmp
	and #JOY_A
	jmpz rc_b
	jsr sfx_snare
rc_b:
	lda tmp
	and #JOY_B
	jmpz rc_x
	jsr sfx_bell
rc_x:
	lda tmp
	and #JOY_X
	jmpz rc_y
	jsr sfx_laser
rc_y:
	lda tmp
	and #JOY_Y
	jmpz rc_keys
	jsr toggle_music
rc_keys:
	lda KBD_STATUS              ; every byte from the keyboard
	and #1
	jmpz rc_done
	lda KBD_DATA
	cpa #$F0                    ; release prefix
	jpnz rc_not_release
	sta key_release
	jmpr rc_keys
rc_not_release:
	cpa #$E0                    ; extended-key prefix: ignore
	jmpz rc_keys
	ldb a
	lda key_release
	jpnz rc_released
	lda b
	cpa #$16                    ; 1
	jpnz rc_not_1
	jsr sfx_snare
	jmpr rc_keys
rc_not_1:
	cpa #$1E                    ; 2
	jpnz rc_not_2
	jsr sfx_bell
	jmpr rc_keys
rc_not_2:
	cpa #$26                    ; 3
	jpnz rc_not_3
	jsr sfx_laser
	jmpr rc_keys
rc_not_3:
	cpa #$25                    ; 4
	jpnz rc_keys
	jsr toggle_music
	jmpr rc_keys
rc_released:
	lda #0
	sta key_release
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
	jmp fm_note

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
; FM
; ---------------------------------------------------------------------------
; fm_w: YM2151 register B = C, once it is not busy
fm_w:
	lda FM_STATUS
	jmpn fm_w
	stb FM_ADDR
	stc FM_DATA
	rts

; fm_note: play `note` on channel `fm_ch`: key off, set the key code, key on
; all four operators
fm_note:
	ldb #$08
	ldc fm_ch
	jsr fm_w
	lda note                    ; C = fm_kc[note - FIRST_NOTE]
	sub #FIRST_NOTE
	add #fm_kc.low
	ldc a
	lda #fm_kc.high
	adcz
	ldb a
	lda (bc)
	ldc a
	lda fm_ch
	add #$28
	ldb a
	jsr fm_w
	lda fm_ch
	ora #$78
	ldc a
	ldb #$08
	jsr fm_w
	rts

; load_patch: the patch at DD on channel A. A patch is pairs of register
; (for channel 0) and value, ending with 0.
load_patch:
	sta fm_ch
lp_loop:
	lda (dd)
	jmpz lp_done
	add fm_ch
	ldb a
	inc dd
	lda (dd)
	ldc a
	inc dd
	jsr fm_w
	jmpr lp_loop
lp_done:
	rts

; ---------------------------------------------------------------------------
; copy: count bytes from BC to DD
; draw_text: the zero-terminated string at BC onto the text map at DD
; ---------------------------------------------------------------------------
copy:
	lda count
	ora count+1
	jmpz cp_done
	lda (bc)
	sta (dd)
	inc bc
	inc dd
	lda count
	sub #1
	sta count
	lda count+1
	sbc #0
	sta count+1
	jmpr copy
cp_done:
	rts

draw_text:
	lda (bc)
	jmpz dt_done
	sub #$20                    ; the font starts at the space
	sta (dd)
	inc dd
	lda #0
	sta (dd)
	inc dd
	inc bc
	jmpr draw_text
dt_done:
	rts

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
; (at a fixed address: the assembler shortens an immediate that is 0, so a table
; whose address moved with the code could make the addresses never settle)
.org $1000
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
fm_kc:                          ; YM2151 key code: octave in bits 6-4, note in 3-0
	.byte $1A, $1C, $1D, $1E, $20, $21, $22, $24, $25, $26, $28, $29	; A1-G#2
	.byte $2A, $2C, $2D, $2E, $30, $31, $32, $34, $35, $36, $38, $39	; A2-G#3
	.byte $3A, $3C, $3D, $3E, $40, $41, $42, $44, $45, $46, $48, $49	; A3-G#4
	.byte $4A, $4C, $4D, $4E, $50, $51, $52, $54, $55, $56, $58, $59	; A4-G#5
	.byte $5A, $5C, $5D, $5E, $60, $61, $62, $64, $65, $66, $68, $69	; A5-G#6
	.byte $6A, $6C, $6D, $6E	; A6-C7
