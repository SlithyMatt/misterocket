; MiSTeRocket phase 4 test program, run by sim/tb_p4.sv
;
; The testbench loads this followed by padding to $10000 and 256 bytes of
; test data (byte n = n ^ $37) at SDRAM $10000, mounts a save file, and checks
; the results written at RESULT (SDRAM $1F00), the SDRAM the DMA tests write
; ($12000-$123FF), Save RAM, and the save file.
;
; RESULT+0   DMA_START just after a start                 expect $80
; RESULT+1   VRAM $0100 after a fill of 300 bytes of $5A   expect $5A
; RESULT+2   VRAM $022B (the last byte filled)             expect $5A
; RESULT+3   VRAM $00FF (before the fill)                  expect $00
; RESULT+4   VRAM $022C (after it)                         expect $00
; RESULT+5   Save RAM $0000, as loaded from the save file
; RESULT+6   Save RAM $0010, written by the CPU and read back   expect $C5
; RESULT+7-9 palette entry 0 (R, G, B) after a DMA copy    expect $37 $36 $35
; RESULT+10  DMA interrupts counted                        expect 1
; RESULT+11  DMA_START just after a start on vblank        expect $C0
; RESULT+12  DMA_LEN (3 bytes) after a stopped fill: bytes left, not 0
; RESULT+15  NMIs counted while the timer ran              expect 10
; RESULT+16  MOUSE_X (2 bytes), RESULT+18 MOUSE_Y (2 bytes)
; RESULT+20  MOUSE_WHEEL, RESULT+21 MOUSE_BTN
; RESULT+22  VRAM page $8010 offset 0, after a DMA from page $800F   expect $B7
; RESULT+23  VRAM page $801F offset $1FFF, written and read back    expect $A6
; RESULT+24  VRAM page $800F offset $1FFF (no alias of it)          expect $48
; RESULT+25  page $8020, past the end of VRAM                       expect $FF
; RESULT+30  progress: 1 DMA done, 2 waiting for the mouse, 3 finished
;
; SDRAM written by DMA:
;   $12000-$120FF  the test data, through VRAM $0400 and back
;   $12100-$1210F  its first 16 bytes, through a column of VRAM (step 128)
;   $12200-$122FF  the test data reversed (source step -1)
;   $12300-$12303  read from an unmapped page: $FF
;   $12600-$126FF  the test data, copied from VRAM $0400 to $0C00 and back
;   $12700-$127FF  the test data, through VRAM $1FF80 (across pages $800F-$8010)
; Save RAM $1FF0-$200F: the first 32 bytes of the test data, across the
; boundary of pages $8100 and $8101
;
; Assemble with the definitions first:
;   r88asm -f mem -o test_p4.mem ../sdk/misterocket.inc test_p4.asm

RESULT = $1F00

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

; Set up a copy: source page and offset, destination page and offset,
; length, steps
.macro SETUP spage, soff, dpage, doff, length, sstep, dstep
	SET16 DMA_SRC, soff
	SET16 DMA_SRC_PAGE, spage
	SET16 DMA_DST, doff
	SET16 DMA_DST_PAGE, dpage
	SET16 DMA_SRC_STEP, sstep
	SET16 DMA_DST_STEP, dstep
	SET16 DMA_LEN, length
	SET8 DMA_LEN+2, 0
	SET8 DMA_CTRL, 0
.endmacro

; Set up a copy and start it
.macro COPY spage, soff, dpage, doff, length, sstep, dstep
	SETUP spage, soff, dpage, doff, length, sstep, dstep
	SET8 DMA_START, 1
.endmacro

.org $0000
start:
	sei
	lds $1E00

	SET8 RESULT+10, 0
	SET8 RESULT+15, 0
	SET8 RESULT+30, 0

	SET16 VEC_IRQ, irq
	SET16 VEC_NMI, nmi

	SET16 MMU_SLOT2, PAGE_VRAM  ; slot 2: VRAM page 0
	SET16 MMU_SLOT3, PAGE_VDP_TABLES
	SET16 MMU_SLOT5, PAGE_SAVE  ; slot 5: Save RAM page 0

	; Fill VRAM $0100-$022B with $5A
	SET16 DMA_DST, $0100
	SET16 DMA_DST_PAGE, PAGE_VRAM
	SET16 DMA_DST_STEP, 1
	SET16 DMA_LEN, 300
	SET8 DMA_LEN+2, 0
	SET8 DMA_FILL, $5A
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	lda DMA_START
	sta RESULT
	jsr dma_wait
	lda $4100
	sta RESULT+1
	lda $422B
	sta RESULT+2
	lda $40FF
	sta RESULT+3
	lda $422C
	sta RESULT+4

	; The test data to VRAM $0400 and back to SDRAM $12000
	COPY 8, $0000, PAGE_VRAM, $0400, 256, 1, 1
	jsr dma_wait
	COPY PAGE_VRAM, $0400, 9, $0000, 256, 1, 1
	jsr dma_wait

	; A column: 16 bytes to VRAM $0800, $0880, ... and back to $12100
	COPY 8, $0000, PAGE_VRAM, $0800, 16, 1, 128
	jsr dma_wait
	COPY PAGE_VRAM, $0800, 9, $0100, 16, 128, 1
	jsr dma_wait

	; VRAM to VRAM: $0400 to $0C00, and back to $12600
	COPY PAGE_VRAM, $0400, PAGE_VRAM, $0C00, 256, 1, 1
	jsr dma_wait
	COPY PAGE_VRAM, $0C00, 9, $0600, 256, 1, 1
	jsr dma_wait

	; VRAM above 128 KB: across pages $800F and $8010, and back to $12700
	COPY 8, $0000, PAGE_VRAM+15, $1F80, 256, 1, 1
	jsr dma_wait
	COPY PAGE_VRAM+15, $1F80, 9, $0700, 256, 1, 1
	jsr dma_wait
	SET16 MMU_SLOT2, PAGE_VRAM+16
	lda $4000
	sta RESULT+22
	SET16 MMU_SLOT2, PAGE_VRAM+31
	SET8 $5FFF, $A6
	lda $5FFF
	sta RESULT+23
	SET16 MMU_SLOT2, PAGE_VRAM+15
	lda $5FFF
	sta RESULT+24
	SET16 MMU_SLOT2, PAGE_VRAM+32
	lda $5FFF
	sta RESULT+25
	SET16 MMU_SLOT2, PAGE_VRAM

	; Reversed: from $100FF down, to $12200 up
	COPY 8, $00FF, 9, $0200, 256, $FFFF, 1
	jsr dma_wait

	; An unmapped page reads $FF
	COPY $9000, $0000, 9, $0300, 4, 1, 1
	jsr dma_wait

	; Save RAM: 32 bytes across a page boundary, then a CPU write
	lda $A000                   ; as loaded
	sta RESULT+5
	COPY 8, $0000, PAGE_SAVE, $1FF0, 32, 1, 1
	jsr dma_wait
	SET8 $A010, $C5
	lda $A010
	sta RESULT+6

	; The palette: entry 0 = the test data's bytes 0-2 ($37 $36 $35)
	COPY 8, $0000, PAGE_VDP_TABLES, $0400, 3, 1, 1
	jsr dma_wait
	lda $6400
	sta RESULT+7
	lda $6401
	sta RESULT+8
	lda $6402
	sta RESULT+9

	; The DMA interrupt (the transfers so far have set its flag: clear it)
	SET8 IRQ_STATUS, IRQ_DMA
	SET8 IRQ_ENABLE, IRQ_DMA
	cli
	COPY 8, $0000, 9, $0400, 16, 1, 1
	jsr dma_wait
	nop
	nop
	sei

	; Start on vblank
	SETUP 8, $0000, 9, $0500, 16, 1, 1
	SET8 DMA_CTRL, DMA_ON_VBLANK
	SET8 DMA_START, 1
	lda DMA_START
	sta RESULT+11
	jsr dma_wait

	; Stop a long fill part way
	SET16 DMA_DST, $0000
	SET16 DMA_DST_PAGE, $0010
	SET16 DMA_LEN, 60000
	SET8 DMA_LEN+2, 0
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	nop
	nop
	nop
	nop
	SET8 DMA_START, 0
	jsr dma_wait
	lda DMA_LEN
	sta RESULT+12
	lda DMA_LEN+1
	sta RESULT+13
	lda DMA_LEN+2
	sta RESULT+14

	SET8 RESULT+30, 1

	; The NMI timer: every 50 us, until 10 NMIs
	SET16 NMI_PERIOD, 50
	SET8 NMI_PERIOD+2, 0
	SET8 NMI_CTRL, 1
nmi_loop:
	lda RESULT+15
	cpa #10
	jpnz nmi_loop
	SET8 NMI_CTRL, 0

	; The mouse: wait for a button, then read the movement
	lda MOUSE_X                 ; discard anything so far
	lda MOUSE_Y
	lda MOUSE_WHEEL
	SET8 RESULT+30, 2
mouse_loop:
	lda MOUSE_BTN
	jmpz mouse_loop
	sta RESULT+21
	lda MOUSE_X
	sta RESULT+16
	lda MOUSE_X+1
	sta RESULT+17
	lda MOUSE_Y
	sta RESULT+18
	lda MOUSE_Y+1
	sta RESULT+19
	lda MOUSE_WHEEL
	sta RESULT+20

	SET8 RESULT+30, 3
done:
	jmpr done

dma_wait:
	lda DMA_START
	and #DMA_BUSY
	jpnz dma_wait
	rts

irq:
	lda IRQ_STATUS
	and #IRQ_DMA
	jmpz irq_done
	SET8 IRQ_STATUS, IRQ_DMA
	lda RESULT+10
	inc a
	sta RESULT+10
irq_done:
	rti

nmi:
	lda RESULT+15
	inc a
	sta RESULT+15
	rti
