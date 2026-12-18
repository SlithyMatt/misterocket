; SDK test program: calls the SDK's routines and stores what they return
; in RES, then copies RES into Save RAM at $100, where run.py checks it. Run
; by run.py on the emulator (emu/mremu), with keys and buttons sent as events
; and a data disk mounted.

.include "sdk.inc"

RES         = SDK_RAM                   ; 512 bytes of results
COUNTS      = SDK_RAM + $200            ; counters for the interrupt handlers
raster_n    = COUNTS
nmi_n       = COUNTS + 1                ; 2 bytes
frames0     = COUNTS + 3
loops       = COUNTS + 4

.macro STORE16 offset
	stc RES + offset
	stb RES + offset + 1
.endmacro
.macro STORE_DD offset
	exd
	STORE16 offset
	exd
.endmacro
.macro STORE_CARRY offset
	lda #0
	adcz
	sta RES + offset
.endmacro

main:
	; ----- math -----
	lda #200
	ldc #3
	jsr mul8
	STORE16 $00
	lda #255
	ldc #255
	jsr mul8
	STORE16 $02
	LDBC 1234
	LDDD 5678
	jsr mul16
	STORE16 $04
	STORE_DD $06
	LDBC $FFFF
	LDDD $FFFF
	jsr mul16
	STORE16 $08
	STORE_DD $0A
	LDBC 50000
	LDDD 7
	jsr div16
	STORE16 $0C
	STORE_DD $0E
	LDBC 65535
	LDDD 40000
	jsr div16
	STORE16 $10
	STORE_DD $12
	LDBC 65000
	LDDD 33000
	jsr div16
	STORE16 $14
	STORE_DD $16
	LDBC 5
	LDDD 0
	jsr div16
	STORE_CARRY $18
	lda #200
	ldc #7
	jsr div8
	sta RES + $19
	stc RES + $1A
	lda #9
	ldc #0
	jsr div8
	STORE_CARRY $1B
	; rand_below(10) 100 times: the largest and smallest
	lda #0
	sta RES + $1C
	lda #255
	sta RES + $1D
	lda #100
	sta loops
rb_loop:
	lda #10
	jsr rand_below
	ldb a                       ; B = the number
	lda RES + $1C
	cpa b
	jmpc rb_min                 ; largest >= it
	stb RES + $1C
rb_min:
	lda b
	ldc RES + $1D
	cpa c
	jmpc rb_next                ; it >= smallest
	stb RES + $1D
rb_next:
	lda loops
	dec a
	sta loops
	jpnz rb_loop
	jsr sdk_rand
	STORE16 $1E

	; ----- notes -----
	lda #69
	jsr fm_kc
	sta RES + $20
	lda #61
	jsr fm_kc
	sta RES + $21
	lda #72
	jsr fm_kc
	sta RES + $22
	lda #13
	jsr fm_kc
	sta RES + $23
	lda #108
	jsr fm_kc
	sta RES + $24
	lda #69
	jsr psg_note
	STORE16 $26
	lda #127
	jsr psg_note
	STORE16 $28
	lda #57
	jsr psg_note
	STORE16 $2A

	; ----- memory -----
	LDBC RES + $30
	LDDD letters
	LDEE 10
	jsr mem_copy
	LDBC RES + $3A
	lda #'z'
	LDDD 4
	jsr mem_fill
	LDBC RES + $40                      ; overlapping, destination after source
	LDDD digits
	LDEE 10
	jsr mem_copy
	LDBC RES + $42
	LDDD RES + $40
	LDEE 6
	jsr mem_copy
	LDBC RES + $50                      ; overlapping, destination before source
	LDDD digits
	LDEE 10
	jsr mem_copy
	LDBC RES + $50
	LDDD RES + $52
	LDEE 6
	jsr mem_copy
	; VRAM $10000: write, fill part, read back by phys_copy
	lda #1
	LDBC 0
	LDDD letters
	LDEE 10
	jsr vram_write
	lda #1
	LDBC 4
	LDDD 3
	LDEE 'q'
	jsr vram_fill
	SET16 R0, 0                         ; source offset
	SET16 R1, 10                        ; length
	LDBC 7                              ; destination page: slot 7's
	LDDD (RES + $60) & $1FFF
	LDEE PAGE_VRAM + 8
	jsr phys_copy
	; VRAM $30000: the same, and VRAM $10000 unchanged by it
	lda #3
	LDBC 0
	LDDD digits
	LDEE 10
	jsr vram_write
	lda #3
	LDBC 4
	LDDD 3
	LDEE 'w'
	jsr vram_fill
	SET16 R0, 0
	SET16 R1, 10
	LDBC 7
	LDDD (RES + $180) & $1FFF
	LDEE PAGE_VRAM + 24
	jsr phys_copy
	SET16 R0, 0
	SET16 R1, 10
	LDBC 7
	LDDD (RES + $190) & $1FFF
	LDEE PAGE_VRAM + 8
	jsr phys_copy

	; ----- video -----
	lda #5
	LDBC color
	jsr pal_set
	LDBC 300
	LDDD $123
	LDEE $45
	SET16 R0, $ABC
	SET8 R1, $15
	SET8 R2, $8A
	jsr spr_set
	SET16 R0, 300 * 8
	SET16 R1, 8
	LDBC 7
	LDDD (RES + $78) & $1FFF
	LDEE PAGE_SPRITES
	jsr phys_copy
	LDBC 300
	LDDD 7
	LDEE 8
	jsr spr_move
	LDBC 300
	jsr spr_hide
	SET16 R0, 300 * 8
	SET16 R1, 8
	LDBC 7
	LDDD (RES + $80) & $1FFF
	LDEE PAGE_SPRITES
	jsr phys_copy
	SET16 R0, $400 + 4 * 5              ; palette entry 5
	SET16 R1, 4
	LDBC 7
	LDDD (RES + $70) & $1FFF
	LDEE PAGE_VDP_TABLES
	jsr phys_copy

	; ----- text -----
	jsr text_init
	lda #3
	ldc #2
	jsr text_at
	LDBC hi_text
	jsr text_print
	LDBC 12345
	jsr text_dec16
	lda #$AF
	jsr text_hex8
	lda #3                              ; row 3: "   42", then "123456" doesn't fit 5
	ldc #3
	jsr text_at
	LDBC 42
	lda #5
	jsr text_dec16w
	LDBC 0
	lda #3
	jsr text_dec16w
	lda #0                              ; the bottom line, for the picture
	ldc #29
	jsr text_at
	LDBC bottom_text
	jsr text_print
	SET16 R0, (TEXT_MAP + 3 * TEXT_MAP_W * 2 + 3 * 2) & $1FFF
	SET16 R1, 16
	LDBC 7
	LDDD (RES + $170) & $1FFF
	LDEE PAGE_VRAM + (TEXT_MAP >> 13)
	jsr phys_copy
	; the map entries at row 2, columns 3-11
	SET16 R0, (TEXT_MAP + 2 * TEXT_MAP_W * 2 + 3 * 2) & $1FFF
	SET16 R1, 18
	LDBC 7
	LDDD (RES + $90) & $1FFF
	LDEE PAGE_VRAM + (TEXT_MAP >> 13)
	jsr phys_copy

	; ----- Save RAM -----
	LDBC signature
	jsr save_check
	STORE_CARRY $A8
	LDBC signature
	jsr save_format
	LDBC signature
	jsr save_check
	STORE_CARRY $A9

	; ----- data disk: read block 1 into buffer block 3, write it to block 2 -----
	lda DISK_STATUS
	sta RES + $D8
	lda #1
	LDBC 1
	LDDD 0
	LDEE 3
	jsr disk_read
	STORE_CARRY $D9
	SET16 R0, 3 * 512
	SET16 R1, 4
	LDBC 7
	LDDD (RES + $D0) & $1FFF
	LDEE PAGE_DISK
	jsr phys_copy
	lda #1
	LDBC 2
	LDDD 0
	LDEE 3
	jsr disk_write
	STORE_CARRY $DA
	lda #1                              ; past the end of the file
	LDBC $FFFF
	LDDD 0
	LDEE 0
	jsr disk_read
	STORE_CARRY $DB

	; ----- PSG and PCM: registers read back -----
	SET8 R0, $40                ; (SET8 uses A: set R0 before A)
	lda #3
	LDBC $1234
	LDDD $C5
	LDEE WAVE_TRIANGLE
	jsr psg_set
	jsr read_psg
	lda #3
	LDBC $0102
	jsr psg_freq
	lda PSG_FREQ
	sta RES + $109
	lda PSG_FREQ+1
	sta RES + $10A
	lda #3
	jsr psg_off
	lda PSG_VOL
	sta RES + $10B
	lda #2
	LDBC pcm_desc
	jsr pcm_play
	LDBC RES + $110
	LDDD PCM_START
	lda #14
	jsr io_copy
	lda #2
	jsr pcm_stop
	lda PCM_CTRL
	sta RES + $11E

	; ----- layers and video control -----
	lda #1
	LDBC layer_regs
	jsr layer_set
	lda #1
	LDBC $123
	LDDD $456
	jsr layer_scroll
	LDBC RES + $120
	LDDD L1_CTRL
	lda #15
	jsr io_copy
	lda #1
	jsr layer_on
	lda #0
	jsr layer_off
	jsr sprites_on
	lda #1
	jsr vid_hires
	lda VID_CTRL
	sta RES + $134
	lda #0
	jsr vid_hires
	lda VID_CTRL
	sta RES + $135
	jsr sprites_off
	lda #1
	jsr layer_off
	lda VID_CTRL
	sta RES + $136
	lda #10
	LDBC colors3
	LDDD 3
	jsr pal_load
	SET16 R0, $400 + 4 * 10
	SET16 R1, 12
	LDBC 7
	LDDD (RES + $140) & $1FFF
	LDEE PAGE_VDP_TABLES
	jsr phys_copy

	; ----- FM: timer A sets its flag; then a note -----
	lda #$10
	ldc #$FF
	jsr fm_write
	lda #$11
	ldc #$03                    ; timer A = 1023: the shortest
	jsr fm_write
	lda #$14
	ldc #$15                    ; load timer A, its interrupt on, flag reset
	jsr fm_write
	jsr wait_frame
	lda FM_STATUS
	and #3
	sta RES + $150
	lda IRQ_STATUS
	and #IRQ_FM
	sta RES + $151
	lda #$14
	ldc #$30                    ; flags reset, timers stopped
	jsr fm_write
	jsr wait_frame
	lda FM_STATUS
	and #3
	sta RES + $152
	lda #0
	LDBC bell_patch
	jsr fm_patch
	lda #69
	jsr fm_kc
	ldc a
	lda #0
	jsr fm_note                 ; heard through the input loop, until fm_off

	; ----- interrupts: a raster handler and the NMI timer, for 10 frames -----
	SET8 VID_IRQ_LINE, 100
	IRQ_SET IRQB_RASTER, on_raster
	LDBC on_nmi
	LDDD 1000                           ; every millisecond
	lda #0
	jsr nmi_start
	lda frames
	sta frames0
	lda #10
	jsr wait_frames
	jsr nmi_stop
	lda #IRQB_RASTER
	LDBC 0
	jsr irq_set
	lda frames
	sub frames0
	sta RES + $B0
	lda raster_n
	sta RES + $B1
	lda nmi_n
	sta RES + $B2
	lda nmi_n + 1
	sta RES + $B3
	lda IRQ_ENABLE
	sta RES + $B4

	; ----- input: 90 frames of keys and buttons -----
	lda #90
	sta loops
in_loop:
	jsr wait_frame
	jsr input_update
	lda joy_pressed
	ora RES + $BE
	sta RES + $BE
	lda joy_released + 1
	ora RES + $BD
	sta RES + $BD
	lda mouse_pressed
	ora RES + $165
	sta RES + $165
	lda mouse_dx                ; the largest move right seen
	ldb a
	lda RES + $169
	cpa b
	jmpc in_dx
	stb RES + $169
in_dx:
	ldb mouse_x
	lda RES + $160
	cpa b
	jmpc in_keys                ; largest >= mouse_x
	stb RES + $160
in_keys:
	jsr key_get
	jmpz in_next
	ldb a                               ; B = the key
	lda RES + $BF                       ; count, up to 16
	cpa #16
	jmpc in_keys
	add #(RES + $C0) & $FF
	ldc a
	lda b
	ldb #(RES + $C0) >> 8
	sta (bc)
	lda RES + $BF
	inc a
	sta RES + $BF
	jmpr in_keys
in_next:
	lda loops
	dec a
	sta loops
	jpnz in_loop

	lda #0
	jsr fm_off
	; key_held: X still held, A released, the right arrow released
	lda #$22
	ldc #0
	jsr key_held
	sta RES + $100
	lda #$1C
	ldc #0
	jsr key_held
	sta RES + $101
	lda #$74
	ldc #1
	jsr key_held
	sta RES + $102
	MOV16 RES + $161, mouse_x
	MOV16 RES + $163, mouse_y
	lda mouse_btn
	sta RES + $166
	lda kbd_mods
	sta RES + $167
	lda key_presses
	sta RES + $168

	; ----- done: the results into Save RAM at $100 -----
	LDBC $100
	LDDD RES
	LDEE 512
	jsr save_write
	rts

on_raster:
	lda raster_n
	inc a
	sta raster_n
	rts

on_nmi:
	INC16 nmi_n
	rts

; io_copy: copy A bytes from DD to BC by CPU (DMA can't read I/O registers)
io_copy:
	sta loops
ioc_loop:
	lda (dd)
	sta (bc)
	inc bc
	inc dd
	lda loops
	dec a
	sta loops
	jpnz ioc_loop
	rts

; psg_set's registers, read back into RES+$104
read_psg:
	lda PSG_FREQ
	sta RES + $104
	lda PSG_FREQ+1
	sta RES + $105
	lda PSG_VOL
	sta RES + $106
	lda PSG_WAVE
	sta RES + $107
	lda PSG_WIDTH
	sta RES + $108
	rts

pcm_desc:    .byte letters & $FF, letters >> 8, 0  ; start
	.byte 100, 0, 0                     ; length
	.byte 5, 0, 0                       ; loop point
	.word $0800                         ; pitch
	.byte 10, 20                        ; volumes
	.byte PCM_REPEAT
layer_regs:  .byte $12, $03, $00, $40, $01, $00, $20, $00, $00, $00, $00, $00, $10, $20, $01
colors3:     .byte 10, 20, 30, 40, 50, 60, 70, 80, 90
bell_patch:                     ; algorithm 4: two modulator-carrier pairs
	.byte $20, $C4
	.byte $40, $03, $48, $37, $50, $01, $58, $02
	.byte $60, 30, $68, 40, $70, 8, $78, 20
	.byte $80, $1F, $88, $1F, $90, $1F, $98, $1F
	.byte $A0, 6, $A8, 9, $B0, 5, $B8, 7
	.byte $C0, 0, $C8, 0, $D0, 0, $D8, 0
	.byte $E0, $FF, $E8, $FF, $F0, $FF, $F8, $FF        ; fast release
	.byte 0
letters:     .byte "ABCDEFGHIJ"
digits:      .byte "0123456789"
color:       .byte 1, 2, 3
hi_text:     .byte "Hi", 0
bottom_text: .byte "SDK test", 0
signature:   .byte "SDKT"

.include "sdk.asm"
