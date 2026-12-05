; MiSTeRocket SDK: video
;
;   vid_hires       A = 0: 320x240, otherwise 640x480 (from the next frame)
;   layer_on        A = layer 0-2: show it
;   layer_off       A = layer 0-2: hide it
;   sprites_on      show the sprites
;   sprites_off     hide them
;   layer_set       A = layer 0-2, BC -> 15 bytes for its registers, in order:
;                   CTRL, OPT, MAP (3), TILES (3), HSCROLL (2), VSCROLL (2),
;                   LSCROLL (3)
;   layer_scroll    A = layer 0-2, BC = horizontal scroll, DD = vertical
;   pal_set         A = palette index, BC -> red, green, blue
;   pal_load        A = first index, BC -> red, green, blue for each entry,
;                   DD = number of entries (1-256)
;   spr_set         BC = sprite 0-511, DD = X, EE = Y, R0 = graphics address
;                   in VRAM / 32, R1 = SPR_ATTR (size, depth, flips), R2 =
;                   SPR_PAL (palette offset, priority, SPR_ON)
;   spr_move        BC = sprite, DD = X, EE = Y
;   spr_hide        BC = sprite: turn it off
;   spr_hide_all    turn every sprite off
;
; See docs/IO.md for what the registers and sprite entries mean. pal_set,
; pal_load and the spr_ routines use the SDK window.

.ifused vid_hires
vid_hires:
	cpaz
	jmpz _vh_low
	lda VID_CTRL
	ora #VID_HIRES
	jmpr _vh_set
_vh_low:
	lda VID_CTRL
	and #~VID_HIRES & $FF
_vh_set:
	sta VID_CTRL
	rts
.endif

.ifused layer_on, layer_off, sprites_on, sprites_off
sprites_on:
	lda #3
layer_on:
	jsr _bitmask
	ora VID_CTRL
	sta VID_CTRL
	rts
sprites_off:
	lda #3
layer_off:
	jsr _bitmask
	xnr #0
	and VID_CTRL
	sta VID_CTRL
	rts
.endif

; _layer_regs: A = layer -> DD = the address of its registers
.ifused _layer_regs
_layer_regs:
	asl a
	asl a
	asl a
	asl a
	add #L0_CTRL & $FF
	exd
	ldc a
	ldb #L0_CTRL >> 8
	exd
	rts
.endif

.ifused layer_set
layer_set:
	jsr _layer_regs
	lda #15
	sta R6
_ls_loop:
	lda (bc)
	sta (dd)
	inc bc
	inc dd
	lda R6
	dec a
	sta R6
	jpnz _ls_loop
	rts
.endif

.ifused layer_scroll
layer_scroll:
	PUSHDD
	jsr _layer_regs             ; DD -> CTRL; HSCROLL is at +8
	exd
	lda c
	add #8
	ldc a
	exd
	lda c
	sta (dd)
	inc dd
	lda b
	sta (dd)
	inc dd
	PULLBC                      ; the vertical scroll
	lda c
	sta (dd)
	inc dd
	lda b
	sta (dd)
	rts
.endif

; _pal_ptr: A = index -> BC = the entry in the window (with $8200 mapped)
.ifused _pal_ptr
_pal_ptr:
	ldc a
	ldb #0
	asl c
	rol b
	asl c
	rol b
	lda b
	ora #(SDK_WINDOW + $400) >> 8
	ldb a
	rts
.endif

.ifused pal_set
pal_set:
	exd                         ; DD -> the color
	jsr _pal_ptr
	WINDOW_OPEN PAGE_VDP_TABLES
	lda (dd)
	sta (bc)
	inc bc
	inc dd
	lda (dd)
	sta (bc)
	inc bc
	inc dd
	lda (dd)
	sta (bc)
	WINDOW_CLOSE
	rts
.endif

.ifused pal_load
pal_load:
	sta R7                      ; the index
	exd
	STBC_M R6                   ; the count
	exd
	exd                         ; DD -> the colors
	WINDOW_OPEN PAGE_VDP_TABLES
_pl_loop:
	lda R7
	jsr _pal_ptr
	lda (dd)
	sta (bc)
	inc bc
	inc dd
	lda (dd)
	sta (bc)
	inc bc
	inc dd
	lda (dd)
	sta (bc)
	inc dd
	lda R7
	inc a
	sta R7
	lda R6                      ; count - 1
	sub #1
	sta R6
	lda R6+1
	sbc #0
	sta R6+1
	ora R6
	jpnz _pl_loop
	WINDOW_CLOSE
	rts
.endif

; _spr_ptr: BC = sprite -> BC = its entry in the window (with $8201 mapped)
.ifused _spr_ptr
_spr_ptr:
	asl c
	rol b
	asl c
	rol b
	asl c
	rol b
	lda b
	and #$0F
	ora #SDK_WINDOW >> 8
	ldb a
	rts
.endif

.ifused spr_set
spr_set:
	jsr _spr_ptr
	WINDOW_OPEN PAGE_SPRITES
	jsr _spr_xy
	lda R0
	sta (bc)
	inc bc
	lda R0+1
	sta (bc)
	inc bc
	lda R1
	sta (bc)
	inc bc
	lda R2
	sta (bc)
	WINDOW_CLOSE
	rts
.endif

; _spr_xy: BC -> an entry; store DD, EE as X, Y and move BC past them
.ifused _spr_xy
_spr_xy:
	exd
	stc R6
	stb R6+1
	exd
	lda R6
	sta (bc)
	inc bc
	lda R6+1
	sta (bc)
	inc bc
	exe
	stc R6
	stb R6+1
	exe
	lda R6
	sta (bc)
	inc bc
	lda R6+1
	sta (bc)
	inc bc
	rts
.endif

.ifused spr_move
spr_move:
	jsr _spr_ptr
	WINDOW_OPEN PAGE_SPRITES
	jsr _spr_xy
	WINDOW_CLOSE
	rts
.endif

.ifused spr_hide
spr_hide:
	jsr _spr_ptr
	lda c
	ora #SPR_PAL
	ldc a
	WINDOW_OPEN PAGE_SPRITES
	lda (bc)
	and #~SPR_ON & $FF
	sta (bc)
	WINDOW_CLOSE
	rts
.endif

.ifused spr_hide_all
spr_hide_all:
	LDBC PAGE_SPRITES
	LDDD 0
	lda #0
	LDEE 512 * 8
	jmp phys_fill
.endif
