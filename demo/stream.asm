; Streaming demo for MiSTeRocket: phase 5's data disk, sprite multiplexer and
; second DMA channel
;
; Streams pictures from the data disk (the file mounted with "Mount Data" in
; the OSD) into a bitmap, 2 KB at a time, while 448 snowflake sprites fall
; over it:
;   - The data disk: block 0 of the file holds "MRSTREAM" and a count of the
;     times the demo has started, and blocks 1-160 hold 256 lines of a picture
;     320 pixels wide. If the file isn't set up yet, START writes them (the
;     file must already be at least 161 blocks, 81 KB: a core can't make or
;     grow files). The demo reads blocks 1-160 over and over, 4 at a time,
;     into the lower 160 lines of the screen, so the picture moves as it's
;     redrawn.
;   - DMA channel 0 copies each 4 blocks from the disk buffer to the bitmap,
;     from the disk interrupt.
;   - DMA channel 1 copies all 512 sprite table entries from SDRAM, where the
;     CPU moves the snow, at the start of each vertical blank.
;   - The sprite multiplexer: the snow is entries 0-447 of the 512-entry
;     table. A switches the entries scanned between 512 and 128, so only the
;     slowest, dimmest flakes (entries 0-149) show.
;   - B switches the stream between paced (4 blocks a frame, 120 KB/s) and
;     full speed (each read starts as the last one ends), and the demo shows
;     the speed.
;
; Build from the repository root (the definitions first, the font last):
;   r88asm -o demo/stream.R88 sdk/misterocket.inc demo/stream.asm sdk/font8x8.asm
;
; Memory while running:
;   slot 0     $0000-$1FFF  this program
;   slot 1     $2000-$3FFF  variables, the sprite table copy ($2400-$33FF) and
;                           the stack (SDRAM)
;   slot 2     $4000-$5FFF  VRAM $0000-$1FFF: the text map, the font, the
;                           snowflakes
;   slot 3     $6000-$7FFF  the VDP tables (palette at $6400)
;   slots 4-5  $8000-$BFFF  the disk buffer (16 KB, blocks 0-31)
; VRAM: $0000 the text map (layer 1), $1000 the font, $2000 the snowflakes,
; $4000 the bitmap (layer 0, 320x240, 8 bpp; the stream fills lines 80-239)
; Disk buffer: blocks 0-3 and 4-7 take turns for the stream, block 16 holds
; block 0 of the file, and all 32 are used to set the file up.

VRAM_CPU    = $4000
PALETTE     = $6400
BUF_CPU     = $8000
HEADER      = $A000         ; buffer block 16
TEXT_MAP    = $0000
FONT_AT     = $1000
FLAKES_AT   = $2000
BITMAP_AT   = $4000
WINDOW_AT   = BITMAP_AT + 80 * 320  ; $A400: page $8005, offset $0400
SHADOW      = $2400         ; the sprite table copy in SDRAM (page 1)

FILM_BLOCKS = 160           ; blocks 1-160 of the file
CHUNK       = 4             ; blocks a read
WINDOW_CHUNKS = 25          ; 160 lines of 320 bytes, 2 KB each

WHITE       = 1             ; palette indexes
BG          = 2
DIM         = 3             ; the snowflakes
MID         = 4
BRIGHT      = 5

; Variables
VARS        = $2000
frame_flag  = VARS          ; set by the frame interrupt
state       = VARS+1        ; 0 no file, 1 not set up, 2 streaming, 3 can't use it
shown       = VARS+2        ; the state the status text shows
ready       = VARS+3        ; streaming: the next read can start
fast        = VARS+4        ; streaming at full speed
half        = VARS+5        ; buffer half (0 or 1) of the next read
cur_half    = VARS+6        ; buffer half of the read in flight
s_lba       = VARS+7        ; block of the next read (1-157)
pos         = VARS+8        ; window chunk of the next copy (0-24)
doff        = VARS+9        ; its VRAM offset, high byte
dpage       = VARS+10       ; 2 bytes: its VRAM page
kb_total    = VARS+12       ; 2 bytes: KB streamed
sec_blocks  = VARS+14       ; 2 bytes: blocks read this second
sec_frames  = VARS+16       ; frames this second
speed       = VARS+17       ; 2 bytes: KB/s
starts      = VARS+19       ; 2 bytes: times started (from the file)
size16      = VARS+21       ; 2 bytes: the file's size in blocks (65535 at most)
dstat       = VARS+23       ; DISK_STATUS when the file was opened
prev_btn    = VARS+24       ; JOY0_L last frame
prev_btnh   = VARS+25       ; JOY0_H last frame
go          = VARS+26       ; START pressed
scan512     = VARS+27       ; scanning all 512 sprite entries
n           = VARS+28       ; a loop count
spd         = VARS+29       ; snow_group: the speed
gfx         = VARS+30       ; init_group: the graphics
rnd         = VARS+31       ; 2 bytes: the random number generator
tmp         = VARS+33       ; 2 bytes
glba        = VARS+35       ; setting up: the next block written
gerr        = VARS+36       ; setting up: a write failed
errmsg      = VARS+37       ; 2 bytes: state 3's message
rtmp        = VARS+44       ; 2 bytes: rand's copy of rnd
num         = VARS+39       ; 2 bytes: print_num's value
digit       = VARS+41       ; print_num: a digit has been printed
count_d     = VARS+42       ; print_num: this digit
low         = VARS+43       ; print_num: the low byte of a difference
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

; DMA channel 0: copy len bytes, and wait
.macro COPY spage, soff, dpage, doff, len
	SET16 DMA_SRC, soff
	SET16 DMA_SRC_PAGE, spage
	SET16 DMA_DST, doff
	SET16 DMA_DST_PAGE, dpage
	SET24 DMA_LEN, len
	SET8 DMA_CTRL, 0
	SET8 DMA_START, 1
	jsr dma_wait
.endmacro

; DMA channel 0: fill len bytes with value, and wait
.macro FILL dpage, doff, len, value
	SET16 DMA_DST, doff
	SET16 DMA_DST_PAGE, dpage
	SET24 DMA_LEN, len
	SET8 DMA_FILL, value
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	jsr dma_wait
.endmacro

; A data disk command (blocks below 65536)
.macro DISK lba, bufblk, count, cmd
	SET16 DISK_LBA, lba
	SET16 DISK_LBA+2, 0
	SET8 DISK_BUF, bufblk
	SET8 DISK_COUNT, count
	SET8 DISK_CMD, cmd
.endmacro

; Draw a zero-terminated string at a tile row and column
.macro TEXT string, trow, tcol
	LDDD VRAM_CPU + TEXT_MAP + (trow) * 128 + (tcol) * 2
	LDBC string
	jsr draw_text
.endmacro

; Print a 16-bit variable in decimal at a tile row and column
.macro NUMBER var, trow, tcol
	lda var
	sta num
	lda var+1
	sta num+1
	LDDD VRAM_CPU + TEXT_MAP + (trow) * 128 + (tcol) * 2
	jsr print_num
.endmacro

.org $0000
start:
	sei
	lds STACK_TOP

	SET16 VEC_IRQ, irq

	SET16 MMU_SLOT1, PAGE_SDRAM+1
	SET16 MMU_SLOT2, PAGE_VRAM
	SET16 MMU_SLOT3, PAGE_VDP_TABLES
	SET16 MMU_SLOT4, PAGE_DISK
	SET16 MMU_SLOT5, PAGE_DISK+1

	lda #0                      ; SDRAM is not cleared, so set every variable
	sta frame_flag
	sta state
	sta ready
	sta fast
	sta prev_btn
	sta prev_btnh
	sta go
	SET8 shown, $FF             ; draw the status text
	SET8 scan512, 1
	SET16 rnd, $ACE1

	; The palette: text, backdrop and snowflakes, then a rainbow at 128-255
	SET8 VID_CTRL, 0
	lda #$FF
	sta PALETTE + WHITE * 4
	sta PALETTE + WHITE * 4 + 1
	sta PALETTE + WHITE * 4 + 2
	SET8 PALETTE + BG * 4, $08
	SET8 PALETTE + BG * 4 + 1, $10
	SET8 PALETTE + BG * 4 + 2, $30
	SET8 PALETTE + DIM * 4, 110
	SET8 PALETTE + DIM * 4 + 1, 120
	SET8 PALETTE + DIM * 4 + 2, 150
	SET8 PALETTE + MID * 4, 180
	SET8 PALETTE + MID * 4 + 1, 190
	SET8 PALETTE + MID * 4 + 2, 220
	SET8 PALETTE + BRIGHT * 4, 240
	SET8 PALETTE + BRIGHT * 4 + 1, 248
	SET8 PALETTE + BRIGHT * 4 + 2, 255
	SET8 VID_BACKDROP, BG
	COPY rainbow >> 13, rainbow & $1FFF, PAGE_VDP_TABLES, $0400 + 128 * 4, 128 * 4

	; VRAM: the font, the snowflakes, an empty text map and bitmap
	COPY font8x8 >> 13, font8x8 & $1FFF, PAGE_VRAM, FONT_AT, 95 * 8
	COPY flakes >> 13, flakes & $1FFF, PAGE_VRAM + (FLAKES_AT >> 13), FLAKES_AT & $1FFF, 3 * 64
	FILL PAGE_VRAM, TEXT_MAP, 64 * 32 * 2, 0
	FILL PAGE_VRAM + (BITMAP_AT >> 13), BITMAP_AT & $1FFF, 320 * 240, 0

	; Layer 0: the bitmap. Layer 1: the text, over it.
	SET8 L0_CTRL, LAYER_8BPP + LAYER_BITMAP
	SET8 L0_OPT, 0
	SET24 L0_MAP, BITMAP_AT
	SET8 L1_CTRL, LAYER_1BPP + LAYER_MAPW64 + LAYER_MAPH32
	SET8 L1_CTRL + 1, 0
	SET24 L1_CTRL + 2, TEXT_MAP
	SET24 L1_CTRL + 5, FONT_AT
	SET16 L1_CTRL + 8, 0
	SET16 L1_CTRL + 10, 0

	; The snow, in the sprite table's copy in SDRAM: 150 slow dim flakes,
	; 150 faster ones and 148 fast bright ones, then 64 entries off
	FILL PAGE_SDRAM + (SHADOW >> 13), SHADOW & $1FFF, 512 * 8, 0
	LDBC SHADOW
	SET8 n, 150
	SET8 gfx, (FLAKES_AT / 32).low
	jsr init_group
	SET8 n, 150
	SET8 gfx, (FLAKES_AT / 32 + 2).low
	jsr init_group
	SET8 n, 148
	SET8 gfx, (FLAKES_AT / 32 + 4).low
	jsr init_group
	jsr set_scan

	TEXT title_text, 1, 7
	TEXT scan_text, 8, 1
	SET8 VID_CTRL, VID_L0 + VID_L1 + VID_SPRITES

	SET8 IRQ_STATUS, $FF
	SET8 IRQ_ENABLE, IRQ_FRAME + IRQ_DISK
	cli

main:
	hlt
	lda frame_flag
	jmpz main
	SET8 frame_flag, 0
	jsr snow
	jsr buttons

	lda state
	jpnz m_open
	lda DISK_STATUS             ; no file: wait for one
	and #DISK_MOUNTED
	jmpz m_text
	jsr open_file
	jmp m_text
m_open:
	lda DISK_STATUS             ; look again if the file goes or changes
	and #DISK_MOUNTED
	jmpz m_lost
	jsr get_size
	lda tmp
	xor size16
	jpnz m_lost
	lda tmp+1
	xor size16+1
	jpnz m_lost
	lda state
	cpa #2
	jpnz m_not2
	lda ready                   ; streaming: start a read if one is due
	jmpz m_speed
	jsr start_read
m_speed:
	jsr count_speed
	jmp m_text
m_not2:
	cpa #1
	jpnz m_text
	lda go                      ; not set up: START sets it up
	jmpz m_text
	SET8 go, 0
	jsr setup_file
	jmp m_text
m_lost:
	SET8 state, 0
m_text:
	jsr draw_status
	jmp main

irq:
	lda IRQ_STATUS
	and #IRQ_FRAME
	jmpz irq_disk
	SET8 IRQ_STATUS, IRQ_FRAME
	SET8 frame_flag, 1
irq_disk:
	lda IRQ_STATUS
	and #IRQ_DISK
	jmpz irq_done
	SET8 IRQ_STATUS, IRQ_DISK
	lda state                   ; only the stream's reads are handled here
	cpa #2
	jpnz irq_done
	lda DISK_CMD
	and #DISK_ERROR
	jmpz irq_chunk
	SET8 state, 0               ; the file has gone or changed: look again
irq_done:
	rti

; 4 blocks have arrived: copy them to the bitmap, and start the next read
irq_chunk:
irq_dma:
	lda DMA_START               ; (the last copy is long done, but be sure)
	and #DMA_BUSY
	jpnz irq_dma
	lda #0
	sta DMA_SRC
	sta DMA_DST
	lda cur_half                ; buffer half 0 or 1: offset $0000 or $0800
	asl a
	asl a
	asl a
	sta DMA_SRC+1
	SET16 DMA_SRC_PAGE, PAGE_DISK
	lda doff
	sta DMA_DST+1
	lda dpage
	sta DMA_DST_PAGE
	lda dpage+1
	sta DMA_DST_PAGE+1
	SET24 DMA_LEN, CHUNK * 512
	SET8 DMA_CTRL, 0
	SET8 DMA_START, 1

	lda pos                     ; the next window chunk: 2 KB on
	inc a
	cpa #WINDOW_CHUNKS
	jpnz ic_next
	jsr window_start
	jmpr ic_lba
ic_next:
	sta pos
	lda doff
	add #8
	cpa #$20
	jpnc ic_off
	sub #$20                    ; into the next 8 KB page
	sta doff
	lda dpage
	add #1
	sta dpage
	lda dpage+1
	adcz
	sta dpage+1
	jmpr ic_lba
ic_off:
	sta doff
ic_lba:
	lda s_lba                   ; the next blocks, back to 1 after 160
	add #CHUNK
	cpa #FILM_BLOCKS + 1
	jpnz ic_lba_ok
	lda #1
ic_lba_ok:
	sta s_lba

	lda kb_total                ; count them
	add #CHUNK / 2
	sta kb_total
	lda kb_total+1
	adcz
	sta kb_total+1
	lda sec_blocks
	add #CHUNK
	sta sec_blocks
	lda sec_blocks+1
	adcz
	sta sec_blocks+1

	lda fast
	jmpz ic_paced
	jsr start_read              ; full speed: straight away
	rti
ic_paced:
	SET8 ready, 1               ; paced: at the next frame
	rti

; The window's first chunk: the top of its 160 lines
window_start:
	lda #0
	sta pos
	SET8 doff, (WINDOW_AT & $1FFF) >> 8
	SET16 dpage, PAGE_VRAM + (WINDOW_AT >> 13)
	rts

; ---------------------------------------------------------------------------
; start_read: read the next 4 blocks into the next buffer half
; ---------------------------------------------------------------------------
start_read:
	lda #0
	sta ready
	sta DISK_LBA+1
	sta DISK_LBA+2
	sta DISK_LBA+3
	lda s_lba
	sta DISK_LBA
	lda half
	sta cur_half
	asl a                       ; half 0: blocks 0-3; 1: blocks 4-7
	asl a
	sta DISK_BUF
	lda half
	xor #1
	sta half
	SET8 DISK_COUNT, CHUNK
	SET8 DISK_CMD, DISK_READ
	rts

; ---------------------------------------------------------------------------
; start_stream: from the film's first block, at the window's top
; ---------------------------------------------------------------------------
start_stream:
	lda #0
	sta half
	sta kb_total
	sta kb_total+1
	sta sec_blocks
	sta sec_blocks+1
	sta sec_frames
	sta speed
	sta speed+1
	SET8 s_lba, 1
	jsr window_start
	SET8 state, 2
	jsr start_read
	rts

; ---------------------------------------------------------------------------
; count_speed: once a second, KB/s from the blocks read
; ---------------------------------------------------------------------------
count_speed:
	lda sec_frames
	inc a
	sta sec_frames
	cpa #60
	jpnz cs_done
	lda #0
	sta sec_frames
	sei
	lda sec_blocks+1
	lsr a
	sta speed+1
	lda sec_blocks
	ror a
	sta speed
	lda #0
	sta sec_blocks
	sta sec_blocks+1
	cli
cs_done:
	rts

; ---------------------------------------------------------------------------
; open_file: check the mounted file's size and block 0, then stream it or say
; why not
; ---------------------------------------------------------------------------
open_file:
	jsr disk_wait               ; (a read of the last file may be finishing)
	lda DISK_STATUS
	sta dstat
	jsr get_size
	lda tmp
	sta size16
	lda tmp+1
	sta size16+1
	lda size16                  ; at least 161 blocks?
	sub #FILM_BLOCKS + 1
	lda size16+1
	sbcz
	jpnc of_read
	SET16 errmsg, small_text
	SET8 state, 3
	rts
of_read:
	DISK 0, 16, 1, DISK_READ    ; block 0
	jsr disk_wait
	lda DISK_CMD
	and #DISK_ERROR
	jmpz of_sig
	SET16 errmsg, read_err_text
	SET8 state, 3
	rts
of_sig:
	LDDD HEADER                 ; does it start with the signature?
	LDBC signature              ; (after LDDD, which uses BC)
of_sig_loop:
	lda (dd)
	sta tmp
	lda (bc)
	jmpz of_ok
	xor tmp
	jpnz of_new
	inc bc
	inc dd
	jmpr of_sig_loop
of_ok:
	lda dstat                   ; count this start, if the file can be written
	and #DISK_READONLY
	jpnz of_go
	lda HEADER + 8
	add #1
	sta HEADER + 8
	lda HEADER + 9
	adcz
	sta HEADER + 9
	DISK 0, 16, 1, DISK_WRITE
	jsr disk_wait
of_go:
	lda HEADER + 8
	sta starts
	lda HEADER + 9
	sta starts+1
	jsr start_stream
	rts
of_new:
	lda dstat                   ; not set up: offer to, if it can be written
	and #DISK_READONLY
	jmpz of_offer
	SET16 errmsg, ro_text
	SET8 state, 3
	rts
of_offer:
	SET8 go, 0
	SET8 state, 1
	rts

; The file's size in blocks, 65535 at most, in tmp
get_size:
	lda DISK_SIZE+2
	ora DISK_SIZE+3
	jmpz gs_small
	SET16 tmp, $FFFF
	rts
gs_small:
	lda DISK_SIZE
	sta tmp
	lda DISK_SIZE+1
	sta tmp+1
	rts

; ---------------------------------------------------------------------------
; setup_file: write the film to blocks 1-160, 32 blocks at a time, then the
; signature and a start count of 1 to block 0, and start streaming
;
; The film is 256 lines of 320 bytes: byte x of line y is (x ^ y) | $80, a
; rainbow pattern that repeats every 128 pixels. Each line is made in runs of
; 64 bytes, with x counted mod 128.
; ---------------------------------------------------------------------------
setup_file:
	jsr clear_status
	TEXT writing_text, 4, 1
	SET8 glba, 1
	SET8 gerr, 0
	SET8 n, 0                   ; 256 lines
	LDDD BUF_CPU
	ldb #$80                    ; B: y | $80
sf_line:
	ldc #0                      ; C: x mod 128
	jsr film_run
	ldc #64
	jsr film_run
	ldc #0
	jsr film_run
	ldc #64
	jsr film_run
	ldc #0
	jsr film_run
	inc b                       ; the next line
	lda b
	ora #$80
	ldb a
	lda n
	sub #1
	sta n
	jmpz sf_header
	jmp sf_line
sf_header:
	LDDD HEADER                 ; block 0: the signature, then the count
	LDBC signature              ; (after LDDD, which uses BC)
sf_sig:
	lda (bc)
	jmpz sf_count
	sta (dd)
	inc bc
	inc dd
	jmpr sf_sig
sf_count:
	SET16 HEADER + 8, 1
	DISK 0, 16, 1, DISK_WRITE
	jsr disk_wait
	lda DISK_CMD
	and #DISK_ERROR
	ora gerr
	jmpz sf_go
	SET16 errmsg, write_err_text
	SET8 state, 3
	rts
sf_go:
	SET16 starts, 1
	jsr start_stream
	rts

; 64 bytes of a film line at DD, from x = C (mod 128); B = y | $80. When the
; buffer is full, write it to the file.
film_run:
	lda c
	xor b
	sta (dd)
	inc dd
	inc c
	lda c
	xor b
	sta (dd)
	inc dd
	inc c
	lda c
	xor b
	sta (dd)
	inc dd
	inc c
	lda c
	xor b
	sta (dd)
	inc dd
	inc c
	lda c
	and #$3F
	jpnz film_run
	exd                         ; is DD at the buffer's end ($C000)?
	lda b
	exd
	cpa #$C0
	jpnz fr_done
	jsr flush
fr_done:
	rts

; Write the whole buffer (32 blocks) to the file at glba, and show progress
flush:
	phb
	phc
	lda glba
	sta DISK_LBA
	lda #0
	sta DISK_LBA+1
	sta DISK_LBA+2
	sta DISK_LBA+3
	sta DISK_BUF
	SET8 DISK_COUNT, 32
	SET8 DISK_CMD, DISK_WRITE
	jsr disk_wait
	lda DISK_CMD
	and #DISK_ERROR
	ora gerr
	sta gerr
	lda glba
	add #32
	sta glba
	sub #1                      ; blocks written so far
	sta tmp
	lda #0
	sta tmp+1
	NUMBER tmp, 4, 16
	LDDD BUF_CPU
	plc
	plb
	rts

; ---------------------------------------------------------------------------
; snow: move each flake down 1, 2 or 3 lines, wrapping at the bottom, and copy
; the table to the VDP at the next vertical blank (DMA channel 1)
; ---------------------------------------------------------------------------
snow:
	lda DMA1_START              ; the last copy, made as this vertical blank
	and #DMA_BUSY + DMA_WAITING ; began, must be done
	jpnz snow
	LDBC SHADOW + SPR_Y
	SET8 n, 150
	SET8 spd, 1
	jsr snow_group
	SET8 n, 150
	SET8 spd, 2
	jsr snow_group
	SET8 n, 148
	SET8 spd, 3
	jsr snow_group
	SET16 DMA1_SRC, SHADOW & $1FFF
	SET16 DMA1_SRC_PAGE, PAGE_SDRAM + (SHADOW >> 13)
	SET16 DMA1_DST, 0
	SET16 DMA1_DST_PAGE, PAGE_SPRITES
	SET16 DMA1_SRC_STEP, 1
	SET16 DMA1_DST_STEP, 1
	SET24 DMA1_LEN, 512 * 8
	SET8 DMA1_CTRL, DMA_ON_VBLANK
	SET8 DMA1_START, 1
	rts

; n flakes from BC (at their Y), spd lines each
snow_group:
	lda (bc)
	add spd
	cpa #240
	jpnc sg_keep
	sub #240
sg_keep:
	sta (bc)
	lda c
	add #8
	ldc a
	lda b
	adcz
	ldb a
	lda n
	sub #1
	sta n
	jpnz snow_group
	rts

; n flakes at BC with graphics gfx, at random places
init_group:
	jsr rand                    ; X: 0-318
	sta tmp
	jsr rand
	and #63
	add tmp
	sta (bc)
	inc bc
	lda #0
	adcz
	sta (bc)
	inc bc
	jsr rand                    ; Y: 0-255 (the first move wraps 240-255)
	sta (bc)
	inc bc
	lda #0
	sta (bc)
	inc bc
	lda gfx
	sta (bc)
	inc bc
	lda #(FLAKES_AT / 32).high
	sta (bc)
	inc bc
	lda #SPR_8BPP + SPR_W8 + SPR_H8
	sta (bc)
	inc bc
	lda #SPR_ON + SPR_ABOVE_L0  ; over the bitmap, under the text
	sta (bc)
	inc bc
	lda n
	sub #1
	sta n
	jpnz init_group
	rts

; A random byte: rnd = rnd * 5 + $3619, and its high byte
rand:
	lda rnd
	sta rtmp
	lda rnd+1
	sta rtmp+1
	lda rnd
	asl a
	sta rnd
	lda rnd+1
	rol a
	sta rnd+1
	lda rnd
	asl a
	sta rnd
	lda rnd+1
	rol a
	sta rnd+1
	lda rnd
	add rtmp
	sta rnd
	lda rnd+1
	adc rtmp+1
	sta rnd+1
	lda rnd
	add #$19
	sta rnd
	lda rnd+1
	adc #$36
	sta rnd+1
	rts

; ---------------------------------------------------------------------------
; buttons: A switches the sprite entries scanned, B the stream's speed, and
; START sets the file up
; ---------------------------------------------------------------------------
buttons:
	lda JOY0_L                  ; new presses: now 1, before 0
	ldb a
	xor prev_btn
	and b
	stb prev_btn
	sta tmp
	and #JOY_A
	jmpz bt_b
	lda scan512
	xor #1
	sta scan512
	jsr set_scan
bt_b:
	lda tmp
	and #JOY_B
	jmpz bt_start
	lda fast
	xor #1
	sta fast
bt_start:
	lda JOY0_H
	ldb a
	xor prev_btnh
	and b
	stb prev_btnh
	and #JOY_START
	jmpz bt_done
	SET8 go, 1
bt_done:
	rts

set_scan:
	lda scan512
	jmpz ss_128
	SET16 SPR_COUNT, 512
	rts
ss_128:
	SET16 SPR_COUNT, 128
	rts

; ---------------------------------------------------------------------------
; draw_status: the status text for the state (when it changes), and the
; numbers that change
; ---------------------------------------------------------------------------
draw_status:
	lda state
	xor shown
	jmpz ds_numbers
	lda state
	sta shown
	jsr clear_status
	lda state
	jpnz ds_not0
	TEXT nofile1_text, 3, 1
	TEXT nofile2_text, 4, 1
	jmp ds_numbers
ds_not0:
	TEXT size_text, 3, 1
	NUMBER size16, 3, 12
	lda state
	cpa #1
	jpnz ds_not1
	TEXT setup1_text, 4, 1
	TEXT setup2_text, 5, 1
	jmp ds_numbers
ds_not1:
	cpa #2
	jmpz ds_stream
	lda errmsg                  ; can't use it: why
	ldc a
	lda errmsg+1
	ldb a
	exd
	LDBC VRAM_CPU + TEXT_MAP + 4 * 128 + 1 * 2
	exd
	jsr draw_text
	jmp ds_numbers
ds_stream:
	lda dstat
	and #DISK_READONLY
	jmpz ds_rw
	TEXT ro_note_text, 3, 25
ds_rw:
	TEXT starts_text, 4, 1
	NUMBER starts, 4, 16
	TEXT streamed_text, 5, 1
	TEXT kb_text, 5, 17
	TEXT kbs_text, 5, 27

ds_numbers:
	lda scan512
	jmpz ds_128
	SET16 tmp, 512
	jmpr ds_scan
ds_128:
	SET16 tmp, 128
ds_scan:
	NUMBER tmp, 8, 29
	lda state
	cpa #2
	jmpz ds_live
	rts
ds_live:
	sei
	lda kb_total
	sta tmp
	lda kb_total+1
	sta tmp+1
	cli
	NUMBER tmp, 5, 11
	NUMBER speed, 5, 21
	lda fast
	jmpz ds_paced
	TEXT fast_text, 6, 1
	rts
ds_paced:
	TEXT paced_text, 6, 1
	rts

; Clear text rows 3-6 (4 rows of 64 tiles, 2 bytes each)
clear_status:
	LDDD VRAM_CPU + TEXT_MAP + 3 * 128
	ldb #0
	lda #0
cl_loop:
	sta (dd)
	inc dd
	sta (dd)
	inc dd
	dec b
	jpnz cl_loop
	rts

; ---------------------------------------------------------------------------
; print_num: num in decimal, 5 digits with leading spaces, at DD in the map
; ---------------------------------------------------------------------------
print_num:
	LDBC powers
	lda #0
	sta digit
pn_power:
	lda #0
	sta count_d
pn_sub:
	lda num                     ; num - power: no borrow, so count it
	sub (bc)
	sta low
	inc bc                      ; (INC BC leaves the carry)
	lda num+1
	sbc (bc)
	jmpc pn_less
	sta num+1
	lda low
	sta num
	dec bc
	lda count_d
	inc a
	sta count_d
	jmpr pn_sub
pn_less:
	inc bc                      ; BC: the next power
	lda count_d
	jpnz pn_digit
	lda digit                   ; a 0 before any other digit is a space,
	jpnz pn_zero
	lda (bc)                    ; unless it is the last (the table ends with 0)
	jmpz pn_zero
	lda #0
	jmpr pn_store
pn_zero:
	lda #'0' - $20
	jmpr pn_store
pn_digit:
	add #'0' - $20
	pha                         ; (not through B: BC is the table pointer)
	lda #1
	sta digit
	pla
pn_store:
	sta (dd)
	inc dd
	lda #0
	sta (dd)
	inc dd
	lda (bc)
	jpnz pn_power
	rts

; ---------------------------------------------------------------------------
; draw_text: the zero-terminated string at BC, at DD in the map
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

dma_wait:
	lda DMA_START
	and #DMA_BUSY
	jpnz dma_wait
	rts

disk_wait:
	lda DISK_CMD
	and #DISK_BUSY
	jpnz disk_wait
	rts

; ---------------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------------
; (at a fixed address: the assembler shortens an immediate that is 0, so a table
; whose address moved with the code could make the addresses never settle)
.org $1400
powers:        .word 10000, 1000, 100, 10, 1
               .byte 0
signature:     .byte "MRSTREAM", 0
title_text:    .byte "MiSTeRocket Streaming Demo", 0
scan_text:     .byte "Sprite entries scanned (A):", 0
nofile1_text:  .byte "No data file: mount one with", 0
nofile2_text:  .byte "Mount Data in the OSD (81 KB or more).", 0
size_text:     .byte "Data file:       blocks", 0
ro_note_text:  .byte "(read-only)", 0
setup1_text:   .byte "Not set up for this demo. Press START", 0
setup2_text:   .byte "to write 80 KB of pictures to it.", 0
writing_text:  .byte "Blocks written:", 0
starts_text:   .byte "Times started:", 0
streamed_text: .byte "Streamed:", 0
kb_text:       .byte "KB,", 0
kbs_text:      .byte "KB/s", 0
paced_text:    .byte "Stream (B): paced     ", 0
fast_text:     .byte "Stream (B): full speed", 0
small_text:    .byte "Too small: it needs 161 blocks.", 0
ro_text:       .byte "Read-only, and not set up for this.", 0
read_err_text: .byte "Can't read it.", 0
write_err_text: .byte "Can't write it.", 0

; The snowflakes, 8x8 at 8 bpp: dim, mid and bright
flakes:
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,3,3,0,0,0
	.byte 0,0,0,3,3,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0

	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,4,0,0,0,0
	.byte 0,0,4,4,4,0,0,0
	.byte 0,0,0,4,0,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0
	.byte 0,0,0,0,0,0,0,0

	.byte 0,0,0,5,0,0,0,0
	.byte 0,5,0,5,0,5,0,0
	.byte 0,0,5,5,5,0,0,0
	.byte 5,5,5,5,5,5,5,0
	.byte 0,0,5,5,5,0,0,0
	.byte 0,5,0,5,0,5,0,0
	.byte 0,0,0,5,0,0,0,0
	.byte 0,0,0,0,0,0,0,0

; Palette entries 128-255: a rainbow (R, G, B, -)
rainbow:
	.byte 255,38,38,0, 255,48,38,0, 255,59,38,0, 255,69,38,0
	.byte 255,79,38,0, 255,89,38,0, 255,99,38,0, 255,109,38,0
	.byte 255,120,38,0, 255,130,38,0, 255,140,38,0, 255,150,38,0
	.byte 255,160,38,0, 255,170,38,0, 255,180,38,0, 255,191,38,0
	.byte 255,201,38,0, 255,211,38,0, 255,221,38,0, 255,231,38,0
	.byte 255,241,38,0, 255,252,38,0, 248,255,38,0, 238,255,38,0
	.byte 228,255,38,0, 218,255,38,0, 208,255,38,0, 197,255,38,0
	.byte 187,255,38,0, 177,255,38,0, 167,255,38,0, 157,255,38,0
	.byte 147,255,38,0, 136,255,38,0, 126,255,38,0, 116,255,38,0
	.byte 106,255,38,0, 96,255,38,0, 86,255,38,0, 76,255,38,0
	.byte 65,255,38,0, 55,255,38,0, 45,255,38,0, 38,255,42,0
	.byte 38,255,52,0, 38,255,62,0, 38,255,72,0, 38,255,82,0
	.byte 38,255,92,0, 38,255,103,0, 38,255,113,0, 38,255,123,0
	.byte 38,255,133,0, 38,255,143,0, 38,255,153,0, 38,255,164,0
	.byte 38,255,174,0, 38,255,184,0, 38,255,194,0, 38,255,204,0
	.byte 38,255,214,0, 38,255,225,0, 38,255,235,0, 38,255,245,0
	.byte 38,255,255,0, 38,245,255,0, 38,235,255,0, 38,225,255,0
	.byte 38,214,255,0, 38,204,255,0, 38,194,255,0, 38,184,255,0
	.byte 38,174,255,0, 38,164,255,0, 38,153,255,0, 38,143,255,0
	.byte 38,133,255,0, 38,123,255,0, 38,113,255,0, 38,103,255,0
	.byte 38,92,255,0, 38,82,255,0, 38,72,255,0, 38,62,255,0
	.byte 38,52,255,0, 38,42,255,0, 45,38,255,0, 55,38,255,0
	.byte 65,38,255,0, 76,38,255,0, 86,38,255,0, 96,38,255,0
	.byte 106,38,255,0, 116,38,255,0, 126,38,255,0, 136,38,255,0
	.byte 147,38,255,0, 157,38,255,0, 167,38,255,0, 177,38,255,0
	.byte 187,38,255,0, 197,38,255,0, 208,38,255,0, 218,38,255,0
	.byte 228,38,255,0, 238,38,255,0, 248,38,255,0, 255,38,252,0
	.byte 255,38,241,0, 255,38,231,0, 255,38,221,0, 255,38,211,0
	.byte 255,38,201,0, 255,38,191,0, 255,38,180,0, 255,38,170,0
	.byte 255,38,160,0, 255,38,150,0, 255,38,140,0, 255,38,130,0
	.byte 255,38,120,0, 255,38,109,0, 255,38,99,0, 255,38,89,0
	.byte 255,38,79,0, 255,38,69,0, 255,38,59,0, 255,38,48,0
