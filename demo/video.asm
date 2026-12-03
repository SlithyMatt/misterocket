; Video demo for MiSTeRocket: the phase 2 VDP
;
; A sunset scene that uses each part of the video hardware:
;   - the sky is the backdrop color, changed every 8 lines (16 in 640x480) by
;     a chain of raster interrupts, for a 30-step gradient;
;   - layer 0 is far mountains and water, 8x8 tiles at 4 bpp, scrolling
;     slowly, with a line scroll table that ripples the water;
;   - layer 1 is brick pillars, 16x16 tiles at 4 bpp, scrolling faster;
;   - layer 2 is text, 8x8 tiles at 1 bpp (the font itself is the tiles);
;   - sprite 0 is a rocket that the D-pad flies, in front of everything;
;   - sprites 1-32 are balls bouncing around the screen, with every priority,
;     so some pass behind the mountains, some behind the pillars, some behind
;     the text, and some in front of it all.
; A (or W on the keyboard) turns the ripples on and off, and Start (or H)
; switches between 320x240 and 640x480. 640x480 shows more of the same maps.
;
; Build from the repository root (the definitions first, the font last):
;   r88asm -o demo/video.R88 sdk/misterocket.inc demo/video.asm sdk/font8x8.asm
;
; Memory while running:
;   slot 0     $0000-$1FFF  this program
;   slot 1     $2000-$3FFF  variables and the stack (SDRAM)
;   slots 2-5  $4000-$BFFF  VRAM $00000-$07FFF, at CPU address VRAM + $4000
;   slot 6     $C000-$DFFF  VDP tables: sprites at $C000, palette at $C400

SPRITES     = $C000         ; sprite n at SPRITES + 8n
PALETTE     = $C400         ; entry n at PALETTE + 4n: red, green, blue
VRAM_CPU    = $4000         ; CPU address of VRAM address 0

; VRAM layout
TEXT_MAP    = $0000         ; layer 2: 64x64 map
L0_MAP_AT   = $2000         ; layer 0: 64x64 map
L1_MAP_AT   = $4000         ; layer 1: 64x32 map
FONT_AT     = $5000         ; layer 2 tiles: the font, 1 bpp
L0_TILES_AT = $5400         ; layer 0 tiles, 4 bpp 8x8 (32 bytes each)
L1_TILES_AT = $5800         ; layer 1 tiles, 4 bpp 16x16 (128 bytes each)
LSCROLL_AT  = $6000         ; layer 0 line scroll table: 2 bytes per line
SPR_GFX_AT  = $7000         ; sprite graphics: the ball, then the rocket
BALL_GFX    = SPR_GFX_AT / 32
ROCKET_GFX  = (SPR_GFX_AT + 128) / 32

; Registers of layers 1 and 2
L1_OPT      = L0_OPT + LAYER_STRIDE
L1_MAP      = L0_MAP + LAYER_STRIDE
L1_TILES    = L0_TILES + LAYER_STRIDE
L1_HSCROLL  = L0_HSCROLL + LAYER_STRIDE
L2_MAP      = L0_MAP + 2 * LAYER_STRIDE
L2_TILES    = L0_TILES + 2 * LAYER_STRIDE
L2_HSCROLL  = L0_HSCROLL + 2 * LAYER_STRIDE
L2_VSCROLL  = L0_VSCROLL + 2 * LAYER_STRIDE

ALL_LAYERS  = VID_L0|VID_L1|VID_L2|VID_SPRITES

; Palette: sub-palette n is entries 16n to 16n+15
TEXT_PAL    = 0             ; entry 1: text
SCENE_PAL   = 1             ; layer 0: mountains and water
BRICK_PAL   = 2             ; layer 1
BALL_PAL    = 3             ; 3-10: eight ball colors
ROCKET_PAL  = 11
GRAD        = 224           ; 224-253: the sky, top to bottom
NBANDS      = 30

WATER_ROW   = 24            ; layer 0 map rows from here down are water
WATER_Y     = WATER_ROW * 8 ; and the line scroll table ripples from here
WAVE_LINES  = 480 - WATER_Y
NBALLS      = 32

; Variables
VARS        = $2000
frame       = VARS          ; 2 bytes: frames since the start
frame_flag  = VARS+2        ; set by the frame interrupt
band        = VARS+3        ; sky band being shown
step        = VARS+4        ; lines per band
next_line   = VARS+5        ; 2 bytes: line of the next raster interrupt
hires_req   = VARS+7        ; VID_HIRES or 0: the mode wanted
wave_on     = VARS+8        ; LAYER_LSCROLL or 0
max_x       = VARS+9        ; 2 bytes: largest sprite X in this mode
max_y       = VARS+11       ; 2 bytes
prev_joy    = VARS+13       ; 2 bytes: JOY0_L and JOY0_H last frame
key_release = VARS+15       ; non-zero after $F0: the next key is a release
count       = VARS+16       ; 2 bytes
tmp         = VARS+18
tmp2        = VARS+19
row         = VARS+20
col         = VARS+21
ptr         = VARS+22       ; 2 bytes
bx          = VARS+24       ; a ball being moved: x (2), y (2), dx, dy
by          = VARS+26
bdx         = VARS+28
bdy         = VARS+29
phase       = VARS+30       ; ripple phase
ship_x      = VARS+32       ; 2 bytes
ship_y      = VARS+34       ; 2 bytes
red         = VARS+36
green       = VARS+37
blue        = VARS+38
BALLS       = $2100         ; per ball: x (2), y (2), dx, dy
STACK_TOP   = $4000

; BC = value
.macro LDBC value
	ldb #(value).high
	ldc #(value).low
.endmacro

; DD = value (BC is lost)
.macro LDDD value
	LDBC value
	exd
.endmacro

; Copy len bytes from src to dst
.macro COPY src, dst, len
	LDDD dst
	LDBC src
	lda #(len).low
	sta count
	lda #(len).high
	sta count+1
	jsr copy
.endmacro

; Write a 1-, 2- or 3-byte register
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

; Draw a zero-terminated string on the text layer at a tile row and column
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
	lda #PAGE_VDP_TABLES.low    ; slot 6: sprites and palette
	sta MMU_SLOT6
	lda #PAGE_VDP_TABLES.high
	sta MMU_SLOT6+1

	SET8 VID_CTRL, 0            ; just the backdrop while drawing

	lda #0                      ; SDRAM is not cleared, so set every variable
	sta frame
	sta frame+1
	sta frame_flag
	sta hires_req
	sta prev_joy
	sta prev_joy+1
	sta key_release
	sta phase
	lda #LAYER_LSCROLL
	sta wave_on

	; Colors
	LDBC colors
	jsr set_colors
	jsr make_sky

	; Graphics (VRAM starts cleared, so tile 0 of each layer is blank)
	COPY font8x8, VRAM_CPU + FONT_AT, 95 * 8
	COPY scene_tiles, VRAM_CPU + L0_TILES_AT + 32, 3 * 32
	COPY brick_tile, VRAM_CPU + L1_TILES_AT + 128, 2 * 128
	COPY ball_gfx, VRAM_CPU + SPR_GFX_AT, 2 * 128

	; Maps
	jsr make_scene_map
	jsr make_pillar_map
	TEXT title_text, 1, 9
	TEXT fly_text, 3, 10
	TEXT wave_text, 4, 10
	TEXT mode_text, 5, 10
	jsr make_ripples

	; Layers
	SET8 L0_CTRL, LAYER_4BPP|LAYER_MAPW64|LAYER_MAPH64
	SET8 L0_OPT, LAYER_LSCROLL
	SET24 L0_MAP, L0_MAP_AT
	SET24 L0_TILES, L0_TILES_AT
	SET24 L0_LSCROLL, LSCROLL_AT
	SET8 L1_CTRL, LAYER_4BPP|LAYER_TILE16|LAYER_MAPW64|LAYER_MAPH32
	SET24 L1_MAP, L1_MAP_AT
	SET24 L1_TILES, L1_TILES_AT
	SET8 L2_CTRL, LAYER_1BPP|LAYER_MAPW64|LAYER_MAPH64
	SET24 L2_MAP, TEXT_MAP
	SET24 L2_TILES, FONT_AT

	jsr init_sprites
	jsr set_mode

	lda #ALL_LAYERS
	sta VID_CTRL
	lda #IRQ_FRAME|IRQ_RASTER
	sta IRQ_ENABLE
	cli

; Each frame, in the vertical blank: move the sprites, scroll, read the
; controls, then make the next ripples
main:
	hlt
	lda frame_flag
	jmpz main
	lda #0
	sta frame_flag
	jsr move_balls              ; the sprite table first, before the picture starts
	jsr move_rocket
	jsr scroll
	jsr read_controls
	jsr make_ripples
	jmp main

; ---------------------------------------------------------------------------
; Interrupts (the CPU saves and restores A, B, C and the flags)
; ---------------------------------------------------------------------------
irq:
	lda IRQ_STATUS
	and #IRQ_RASTER
	jmpz irq_frame
	lda #IRQ_RASTER             ; raster: the next sky band
	sta IRQ_STATUS
	lda band
	inc a
	sta band
	ldb a
	add #GRAD
	sta VID_BACKDROP            ; shown from 2 lines after this one
	lda b
	cpa #NBANDS-1
	jmpc irq_frame              ; that was the last band
	lda next_line
	add step
	sta next_line
	sta VID_IRQ_LINE
	lda next_line+1
	adcz
	sta next_line+1
	sta VID_IRQ_LINE+1

irq_frame:
	lda IRQ_STATUS
	and #IRQ_FRAME
	jmpz irq_done
	lda #IRQ_FRAME              ; frame: the start of the vertical blank
	sta IRQ_STATUS
	lda frame
	inc a
	sta frame
	jpnz irq_f1
	lda frame+1
	inc a
	sta frame+1
irq_f1:
	lda #1
	sta frame_flag
	lda hires_req               ; the mode changes when the next frame starts
	ora #ALL_LAYERS
	sta VID_CTRL
	jsr set_mode
irq_done:
	rti

; ---------------------------------------------------------------------------
; set_mode: the settings that depend on the mode in hires_req, and the first
; sky band of the next frame
; ---------------------------------------------------------------------------
set_mode:
	lda hires_req
	jmpn sm_hires
	lda #8
	sta step
	SET16 max_x, 320 - 16
	SET16 max_y, 240 - 16
	SET16 L2_HSCROLL, 0
	SET16 L2_VSCROLL, 0
	jmpr sm_sky
sm_hires:
	lda #16
	sta step
	SET16 max_x, 640 - 16
	SET16 max_y, 480 - 16
	SET16 L2_HSCROLL, 512 - 160 ; center the 320x240 of text
	SET16 L2_VSCROLL, 512 - 120
sm_sky:
	lda #0
	sta band
	lda #GRAD
	sta VID_BACKDROP
	lda step                    ; band 1 starts at line `step`
	sub #2
	sta next_line
	sta VID_IRQ_LINE
	lda #0
	sta next_line+1
	sta VID_IRQ_LINE+1
	rts

; ---------------------------------------------------------------------------
; move_balls: move each ball, bouncing off the edges, and update its sprite
; ---------------------------------------------------------------------------
move_balls:
	LDDD SPRITES + 8
	LDBC BALLS
	lda #NBALLS
	sta tmp
mb_loop:
	stc ptr
	stb ptr+1
	lda (bc)
	sta bx
	inc bc
	lda (bc)
	sta bx+1
	inc bc
	lda (bc)
	sta by
	inc bc
	lda (bc)
	sta by+1
	inc bc
	lda (bc)
	sta bdx
	inc bc
	lda (bc)
	sta bdy

	ldb #0                      ; x += dx
	lda bdx
	jmpp mb_x1
	ldb #$FF
mb_x1:
	lda bx
	add bdx
	sta bx
	lda bx+1
	adc b
	sta bx+1
	jmpn mb_xlow
	lda max_x                   ; past the right edge?
	sub bx
	lda max_x+1
	sbc bx+1
	jpnc mb_y
	lda max_x
	sta bx
	lda max_x+1
	sta bx+1
	jmpr mb_xflip
mb_xlow:
	lda #0
	sta bx
	sta bx+1
mb_xflip:
	lda bdx
	neg
	sta bdx

mb_y:
	ldb #0                      ; y += dy
	lda bdy
	jmpp mb_y1
	ldb #$FF
mb_y1:
	lda by
	add bdy
	sta by
	lda by+1
	adc b
	sta by+1
	jmpn mb_ylow
	lda max_y
	sub by
	lda max_y+1
	sbc by+1
	jpnc mb_save
	lda max_y
	sta by
	lda max_y+1
	sta by+1
	jmpr mb_yflip
mb_ylow:
	lda #0
	sta by
	sta by+1
mb_yflip:
	lda bdy
	neg
	sta bdy

mb_save:
	ldc ptr
	ldb ptr+1
	lda bx
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda bx+1
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda by
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda by+1
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda bdx
	sta (bc)
	inc bc
	lda bdy
	sta (bc)
	inc bc
	inc dd                      ; skip the graphics address and attributes
	inc dd
	inc dd
	inc dd
	lda tmp
	dec a
	sta tmp
	jmpz mb_done
	jmp mb_loop
mb_done:
	rts

; ---------------------------------------------------------------------------
; move_rocket: fly sprite 0 with the D-pad, facing the way it last moved
; ---------------------------------------------------------------------------
move_rocket:
	lda JOY0_L
	sta tmp
	and #JOY_RIGHT
	jmpz mr_left
	lda ship_x
	add #2
	sta ship_x
	lda ship_x+1
	adcz
	sta ship_x+1
	lda #SPR_W16|SPR_H16
	sta SPRITES+6
mr_left:
	lda tmp
	and #JOY_LEFT
	jmpz mr_down
	lda ship_x
	sub #2
	sta ship_x
	lda ship_x+1
	sbcz
	sta ship_x+1
	jmpp mr_left1
	lda #0
	sta ship_x
	sta ship_x+1
mr_left1:
	lda #SPR_W16|SPR_H16|SPR_HFLIP
	sta SPRITES+6
mr_down:
	lda tmp
	and #JOY_DOWN
	jmpz mr_up
	lda ship_y
	add #2
	sta ship_y
	lda ship_y+1
	adcz
	sta ship_y+1
mr_up:
	lda tmp
	and #JOY_UP
	jmpz mr_clamp
	lda ship_y
	sub #2
	sta ship_y
	lda ship_y+1
	sbcz
	sta ship_y+1
	jmpp mr_clamp
	lda #0
	sta ship_y
	sta ship_y+1
mr_clamp:
	lda max_x                   ; keep it on the screen (which can shrink)
	sub ship_x
	lda max_x+1
	sbc ship_x+1
	jpnc mr_clamp_y
	lda max_x
	sta ship_x
	lda max_x+1
	sta ship_x+1
mr_clamp_y:
	lda max_y
	sub ship_y
	lda max_y+1
	sbc ship_y+1
	jpnc mr_set
	lda max_y
	sta ship_y
	lda max_y+1
	sta ship_y+1
mr_set:
	lda ship_x
	sta SPRITES+0
	lda ship_x+1
	sta SPRITES+1
	lda ship_y
	sta SPRITES+2
	lda ship_y+1
	sta SPRITES+3
	rts

; ---------------------------------------------------------------------------
; scroll: layer 0 moves 1 pixel every 2 frames, layer 1 2 pixels a frame
; ---------------------------------------------------------------------------
scroll:
	lda frame+1
	lsr a
	sta L0_HSCROLL+1
	lda frame
	ror a
	sta L0_HSCROLL
	lda frame
	asl a
	sta L1_HSCROLL
	lda frame+1
	rol a
	sta L1_HSCROLL+1
	rts

; ---------------------------------------------------------------------------
; read_controls: A or W toggles the ripples, Start or H the mode
; ---------------------------------------------------------------------------
read_controls:
	lda prev_joy                ; buttons pressed since the last frame
	xor #$FF
	and JOY0_L
	sta tmp
	lda prev_joy+1
	xor #$FF
	and JOY0_H
	sta tmp2
	lda JOY0_L
	sta prev_joy
	lda JOY0_H
	sta prev_joy+1
	lda tmp
	and #JOY_A
	jmpz rc_start
	jsr toggle_ripples
rc_start:
	lda tmp2
	and #JOY_START
	jmpz rc_keys
	jsr toggle_mode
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
	cpa #$1D                    ; W
	jpnz rc_not_w
	jsr toggle_ripples
	jmpr rc_keys
rc_not_w:
	cpa #$33                    ; H
	jpnz rc_keys
	jsr toggle_mode
	jmpr rc_keys
rc_released:
	lda #0
	sta key_release
	jmpr rc_keys
rc_done:
	rts

toggle_ripples:
	lda wave_on
	xor #LAYER_LSCROLL
	sta wave_on
	sta L0_OPT
	rts

toggle_mode:
	lda hires_req
	xor #VID_HIRES
	sta hires_req
	rts

; ---------------------------------------------------------------------------
; make_ripples: the line scroll table for the water, a sine wave 32 lines
; long that moves down a line each frame
; ---------------------------------------------------------------------------
make_ripples:
	LDDD VRAM_CPU + LSCROLL_AT + WATER_Y * 2
	lda phase
	dec a
	and #31
	sta phase
	sta tmp
	lda #WAVE_LINES / 2
	sta count
	lda #2
	sta count+1
mw_loop:
	lda tmp                     ; BC = sine + tmp
	add #sine.low
	ldc a
	lda #sine.high
	adcz
	ldb a
	lda (bc)
	sta (dd)
	inc dd
	jmpp mw_pos                 ; the high byte extends the sign
	lda #$FF
	jmpr mw_high
mw_pos:
	lda #0
mw_high:
	sta (dd)
	inc dd
	lda tmp
	inc a
	and #31
	sta tmp
	lda count
	dec a
	sta count
	jpnz mw_loop
	lda #WAVE_LINES / 2
	sta count
	lda count+1
	dec a
	sta count+1
	jpnz mw_loop
	rts

; ---------------------------------------------------------------------------
; init_sprites: the rocket, and the balls at random places and speeds
; ---------------------------------------------------------------------------
init_sprites:
	lda #40
	sta ship_x
	lda #112
	sta ship_y
	lda #0
	sta ship_x+1
	sta ship_y+1
	SET16 SPRITES+4, ROCKET_GFX
	SET8 SPRITES+6, SPR_W16|SPR_H16
	SET8 SPRITES+7, SPR_ON|SPR_FRONT|ROCKET_PAL

	LDDD SPRITES + 8
	LDBC BALLS
	lda #0
	sta tmp                     ; ball number
is_loop:
	lda RANDOM                  ; x = 16-271
	add #16
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda #0
	adcz
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda RANDOM                  ; y = 40-167
	and #$7F
	add #40
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	lda #0
	sta (bc)
	sta (dd)
	inc bc
	inc dd
	jsr random_speed
	sta (bc)
	inc bc
	jsr random_speed
	sta (bc)
	inc bc
	lda #BALL_GFX.low
	sta (dd)
	inc dd
	lda #BALL_GFX.high
	sta (dd)
	inc dd
	lda #SPR_W16|SPR_H16
	sta (dd)
	inc dd
	lda tmp                     ; priority: ball number & 3
	and #3
	asl a
	asl a
	asl a
	asl a
	sta tmp2
	lda tmp                     ; color: ball number & 7
	and #7
	add #BALL_PAL
	ora tmp2
	ora #SPR_ON
	sta (dd)
	inc dd
	lda tmp
	inc a
	sta tmp
	cpa #NBALLS
	jmpz is_done
	jmp is_loop
is_done:
	rts

; A = -2, -1, 1 or 2
random_speed:
	lda RANDOM
	jmpn rs_neg
	lda RANDOM
	and #1
	inc a
	rts
rs_neg:
	lda RANDOM
	and #1
	inc a
	neg
	rts

; ---------------------------------------------------------------------------
; make_scene_map: layer 0, row by row. Above a column's top: empty. At the
; top: a slope (flipped for a falling one). Below it: solid. From WATER_ROW
; down: water.
; ---------------------------------------------------------------------------
make_scene_map:
	LDDD VRAM_CPU + L0_MAP_AT
	lda #0
	sta row
sc_row:
	LDBC mountains
	lda #64
	sta col
sc_col:
	lda (bc)
	inc bc
	sta tmp2                    ; bit 7: falling
	and #$7F
	sta tmp                     ; top row
	lda row
	cpa #WATER_ROW
	jmpc sc_water
	sub tmp
	jmpc sc_empty
	jmpz sc_slope
	lda #1                      ; solid
	sta (dd)
	inc dd
	lda #SCENE_PAL << 4
	jmpr sc_high
sc_slope:
	lda #2
	sta (dd)
	inc dd
	lda tmp2
	and #$80
	lsr a                       ; bit 7 to bit 2: horizontal flip
	lsr a
	lsr a
	lsr a
	lsr a
	ora #SCENE_PAL << 4
	jmpr sc_high
sc_water:
	lda #3
	sta (dd)
	inc dd
	lda #SCENE_PAL << 4
sc_high:
	sta (dd)
	inc dd
	jmpr sc_next
sc_empty:
	inc dd
	inc dd
sc_next:
	lda col
	dec a
	sta col
	jpnz sc_col
	lda row
	inc a
	sta row
	cpa #64
	jpnz sc_row
	rts

; ---------------------------------------------------------------------------
; make_pillar_map: layer 1, row by row: grass on the top of each pillar,
; bricks below
; ---------------------------------------------------------------------------
make_pillar_map:
	LDDD VRAM_CPU + L1_MAP_AT
	lda #0
	sta row
pm_row:
	LDBC pillars
	lda #64
	sta col
pm_col:
	lda (bc)
	inc bc
	sta tmp
	lda row
	sub tmp
	jmpc pm_empty
	jmpz pm_top
	lda #1
	jmpr pm_store
pm_top:
	lda #2
pm_store:
	sta (dd)
	inc dd
	lda #BRICK_PAL << 4
	sta (dd)
	inc dd
	jmpr pm_next
pm_empty:
	inc dd
	inc dd
pm_next:
	lda col
	dec a
	sta col
	jpnz pm_col
	lda row
	inc a
	sta row
	cpa #32
	jpnz pm_row
	rts

; ---------------------------------------------------------------------------
; make_sky: the gradient, from deep blue at the top to peach at the bottom
; ---------------------------------------------------------------------------
make_sky:
	LDDD PALETTE + GRAD * 4
	lda #16
	sta red
	lda #24
	sta green
	lda #96
	sta blue
	lda #NBANDS
	sta count
ms_loop:
	lda red
	sta (dd)
	inc dd
	add #8
	sta red
	lda green
	sta (dd)
	inc dd
	add #5
	sta green
	lda blue
	sta (dd)
	inc dd
	inc dd
	inc a
	sta blue
	lda count
	dec a
	sta count
	jpnz ms_loop
	rts

; ---------------------------------------------------------------------------
; set_colors: from the table at BC: index, red, green, blue, ..., ending
; with index 0
; ---------------------------------------------------------------------------
set_colors:
	lda (bc)
	jmpz sco_done
	inc bc
	stc ptr
	stb ptr+1
	sta tmp
	asl a                       ; BC = PALETTE + index * 4
	asl a
	ldc a
	lda tmp
	lsr a
	lsr a
	lsr a
	lsr a
	lsr a
	lsr a
	add #PALETTE.high
	ldb a
	exd
	ldc ptr
	ldb ptr+1
	lda (bc)
	sta (dd)
	inc bc
	inc dd
	lda (bc)
	sta (dd)
	inc bc
	inc dd
	lda (bc)
	sta (dd)
	inc bc
	jmpr set_colors
sco_done:
	rts

; ---------------------------------------------------------------------------
; copy: count bytes from BC to DD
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

; ---------------------------------------------------------------------------
; draw_text: the zero-terminated string at BC onto the text map at DD
; ---------------------------------------------------------------------------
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
title_text: .byte "MiSTeRocket Video Demo", 0
fly_text:   .byte "D-pad:      fly", 0
wave_text:  .byte "A or W:     ripples", 0
mode_text:  .byte "Start or H: 640x480", 0

colors:                         ; index, red, green, blue
	.byte TEXT_PAL*16+1,    $FF, $FF, $FF   ; text
	.byte SCENE_PAL*16+1,   $38, $28, $50   ; mountains
	.byte SCENE_PAL*16+3,   $18, $48, $98   ; water
	.byte SCENE_PAL*16+4,   $70, $B0, $E8   ; water highlight
	.byte BRICK_PAL*16+1,   $50, $40, $40   ; mortar
	.byte BRICK_PAL*16+2,   $A8, $48, $30   ; brick
	.byte BRICK_PAL*16+3,   $D8, $80, $58   ; brick highlight
	.byte BRICK_PAL*16+4,   $28, $88, $28   ; grass
	.byte BRICK_PAL*16+5,   $70, $D8, $48   ; grass highlight
	.byte BALL_PAL*16+1,    $80, $10, $10   ; red ball: edge, body, highlight
	.byte BALL_PAL*16+2,    $E0, $30, $30
	.byte BALL_PAL*16+3,    $FF, $B0, $B0
	.byte BALL_PAL*16+17,   $90, $40, $00   ; orange
	.byte BALL_PAL*16+18,   $F0, $90, $10
	.byte BALL_PAL*16+19,   $FF, $E0, $90
	.byte BALL_PAL*16+33,   $90, $80, $00   ; yellow
	.byte BALL_PAL*16+34,   $F0, $E0, $20
	.byte BALL_PAL*16+35,   $FF, $FF, $B0
	.byte BALL_PAL*16+49,   $10, $70, $10   ; green
	.byte BALL_PAL*16+50,   $30, $D0, $30
	.byte BALL_PAL*16+51,   $B0, $FF, $B0
	.byte BALL_PAL*16+65,   $00, $70, $80   ; cyan
	.byte BALL_PAL*16+66,   $20, $D0, $E0
	.byte BALL_PAL*16+67,   $B0, $FF, $FF
	.byte BALL_PAL*16+81,   $10, $20, $90   ; blue
	.byte BALL_PAL*16+82,   $30, $60, $F0
	.byte BALL_PAL*16+83,   $B0, $C8, $FF
	.byte BALL_PAL*16+97,   $60, $10, $90   ; purple
	.byte BALL_PAL*16+98,   $B0, $40, $F0
	.byte BALL_PAL*16+99,   $E8, $B8, $FF
	.byte BALL_PAL*16+113,  $70, $70, $70   ; grey
	.byte BALL_PAL*16+114,  $C8, $C8, $C8
	.byte BALL_PAL*16+115,  $FF, $FF, $FF
	.byte ROCKET_PAL*16+1,  $D8, $D8, $E8   ; rocket body
	.byte ROCKET_PAL*16+2,  $E0, $30, $30   ; nose and fins
	.byte ROCKET_PAL*16+3,  $40, $B0, $FF   ; window
	.byte ROCKET_PAL*16+4,  $FF, $90, $20   ; flame
	.byte ROCKET_PAL*16+5,  $FF, $F0, $60
	.byte ROCKET_PAL*16+6,  $80, $80, $98   ; body shadow
	.byte 0

; Layer 0 skyline: the top row of each of the 64 columns. Bit 7 set: the
; ground falls to the right there (the slope tile is flipped).
mountains:
	.byte $16, $15, $14, $13, $93, $94, $95, $96, $16, $15, $14, $94, $95, $96, $16, $15
	.byte $14, $13, $12, $92, $93, $94, $95, $96, $16, $15, $95, $96, $16, $15, $14, $13
	.byte $93, $94, $95, $96, $16, $15, $14, $94, $95, $96, $16, $15, $14, $94, $95, $96
	.byte $16, $15, $14, $13, $93, $94, $95, $96, $16, $15, $95, $96, $16, $15, $95, $96

; Layer 1: the top row of the pillar in each of the 64 columns ($FF: none)
pillars:
	.byte $FF, $FF, $0B, $0B, $FF, $FF, $FF, $0D, $FF, $FF, $09, $09, $09, $FF, $FF, $FF
	.byte $FF, $0C, $0C, $FF, $FF, $FF, $FF, $0A, $0A, $FF, $FF, $0D, $0D, $0D, $FF, $FF
	.byte $FF, $FF, $0B, $FF, $FF, $FF, $0C, $0C, $0C, $0C, $FF, $FF, $FF, $0A, $FF, $FF
	.byte $FF, $0D, $0D, $FF, $FF, $FF, $FF, $0B, $0B, $FF, $FF, $FF, $FF, $0C, $FF, $FF

; Ripple offsets: 3 * sin(2 pi n / 32)
sine:
	.byte 0, 1, 1, 2, 2, 2, 3, 3, 3, 3, 3, 2, 2, 2, 1, 1
	.byte 0, -1, -1, -2, -2, -2, -3, -3, -3, -3, -3, -2, -2, -2, -1, -1

; Layer 0 tiles 1-3 (4 bpp 8x8, leftmost pixel in the high nibble)
scene_tiles:
	.fill 32, $11               ; 1: solid mountain
slope_tile:                     ; 2: a slope rising to the right
	.byte $00, $00, $00, $01	; .......1
	.byte $00, $00, $00, $11	; ......11
	.byte $00, $00, $01, $11	; .....111
	.byte $00, $00, $11, $11	; ....1111
	.byte $00, $01, $11, $11	; ...11111
	.byte $00, $11, $11, $11	; ..111111
	.byte $01, $11, $11, $11	; .1111111
	.byte $11, $11, $11, $11	; 11111111
water_tile:                     ; 3: water
	.byte $33, $44, $33, $33	; 33443333
	.byte $33, $33, $33, $33	; 33333333
	.byte $33, $33, $33, $33	; 33333333
	.byte $33, $33, $33, $33	; 33333333
	.byte $33, $33, $33, $44	; 33333344
	.byte $43, $33, $33, $33	; 43333333
	.byte $33, $33, $33, $33	; 33333333
	.byte $33, $33, $33, $33	; 33333333

; Layer 1 tiles 1-2 (4 bpp 16x16)
brick_tile:                     ; 1: bricks
	.byte $11, $11, $11, $11, $11, $11, $11, $11	; 1111111111111111
	.byte $13, $33, $33, $33, $33, $33, $33, $33	; 1333333333333333
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $11, $11, $11, $11, $11, $11, $11, $11	; 1111111111111111
	.byte $33, $33, $33, $33, $13, $33, $33, $33	; 3333333313333333
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
grass_tile:                     ; 2: grass on bricks
	.byte $05, $00, $50, $00, $50, $05, $05, $00	; .5..5...5..5.5..
	.byte $54, $54, $55, $45, $45, $54, $54, $55	; 5454554545545455
	.byte $44, $44, $54, $44, $45, $44, $44, $54	; 4444544445444454
	.byte $44, $44, $44, $44, $44, $44, $44, $44	; 4444444444444444
	.byte $11, $11, $11, $11, $11, $11, $11, $11	; 1111111111111111
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $12, $22, $22, $22, $22, $22, $22, $22	; 1222222222222222
	.byte $11, $11, $11, $11, $11, $11, $11, $11	; 1111111111111111
	.byte $33, $33, $33, $33, $13, $33, $33, $33	; 3333333313333333
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222
	.byte $22, $22, $22, $22, $12, $22, $22, $22	; 2222222212222222

; Sprite graphics (4 bpp 16x16)
ball_gfx:                       ; 1 edge, 2 body, 3 highlight
	.byte $00, $00, $00, $01, $10, $00, $00, $00	; .......11.......
	.byte $00, $00, $11, $11, $11, $11, $00, $00	; ....11111111....
	.byte $00, $01, $12, $22, $22, $21, $10, $00	; ...1122222211...
	.byte $00, $11, $33, $32, $22, $22, $11, $00	; ..113332222211..
	.byte $01, $13, $33, $33, $22, $22, $21, $10	; .11333332222211.
	.byte $01, $23, $33, $33, $22, $22, $22, $10	; .12333332222221.
	.byte $01, $23, $33, $33, $22, $22, $22, $10	; .12333332222221.
	.byte $11, $22, $33, $32, $22, $22, $22, $11	; 1122333222222211
	.byte $11, $22, $22, $22, $22, $22, $22, $11	; 1122222222222211
	.byte $01, $22, $22, $22, $22, $22, $22, $10	; .12222222222221.
	.byte $01, $22, $22, $22, $22, $22, $22, $10	; .12222222222221.
	.byte $01, $12, $22, $22, $22, $22, $21, $10	; .11222222222211.
	.byte $00, $11, $22, $22, $22, $22, $11, $00	; ..112222222211..
	.byte $00, $01, $12, $22, $22, $21, $10, $00	; ...1122222211...
	.byte $00, $00, $11, $11, $11, $11, $00, $00	; ....11111111....
	.byte $00, $00, $00, $01, $10, $00, $00, $00	; .......11.......
rocket_gfx:                     ; 1 body, 2 red, 3 window, 4-5 flame, 6 shadow
	.byte $00, $00, $00, $00, $00, $00, $00, $00	; ................
	.byte $00, $00, $22, $20, $00, $00, $00, $00	; ....222.........
	.byte $00, $00, $62, $22, $00, $00, $00, $00	; ....6222........
	.byte $00, $00, $06, $61, $11, $10, $00, $00	; .....661111.....
	.byte $00, $00, $06, $11, $11, $11, $10, $00	; .....61111111...
	.byte $54, $40, $61, $11, $11, $11, $11, $00	; 544.6111111111..
	.byte $45, $46, $11, $11, $33, $11, $11, $20	; 454611113311112.
	.byte $55, $46, $11, $11, $33, $11, $11, $22	; 5546111133111122
	.byte $55, $46, $11, $11, $33, $11, $11, $22	; 5546111133111122
	.byte $45, $46, $11, $11, $33, $11, $11, $20	; 454611113311112.
	.byte $54, $40, $61, $11, $11, $11, $11, $00	; 544.6111111111..
	.byte $00, $00, $06, $11, $11, $11, $10, $00	; .....61111111...
	.byte $00, $00, $06, $61, $11, $10, $00, $00	; .....661111.....
	.byte $00, $00, $62, $22, $00, $00, $00, $00	; ....6222........
	.byte $00, $00, $22, $20, $00, $00, $00, $00	; ....222.........
	.byte $00, $00, $00, $00, $00, $00, $00, $00	; ................
