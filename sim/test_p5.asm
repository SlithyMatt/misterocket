; MiSTeRocket phase 5 test program, run by sim/tb_p5.sv
;
; The testbench loads this followed by padding to $10000 and 256 bytes of
; test data (byte n = n ^ $37) at SDRAM $10000, mounts a data disk of 128
; blocks first, and checks the results written at RESULT (SDRAM $1F00), the
; SDRAM the DMA tests write, the disk file, and the picture.
;
; RESULT+0   IRQ_STATUS & $60 after both channels ran       expect $60
; RESULT+1   DISK_STATUS                                     expect $01
; RESULT+2-5 DISK_SIZE                                       expect 128
; RESULT+6   DISK_CMD just after a read starts               expect $80
; RESULT+7   DISK_CMD after it                               expect $00
; RESULT+8-11 DISK_LBA after reading blocks 10-13            expect 14
; RESULT+12  DISK_BUF after (from 30, wrapping)              expect 2
; RESULT+13  DISK_COUNT after                                expect 0
; RESULT+14  the buffer's first byte, read by the CPU       = block 10, byte 0
; RESULT+15  disk interrupts counted                         expect 5
; RESULT+16  DISK_CMD after reading past the end             expect $40
; RESULT+17  DISK_LBA (low) after it                         expect 128
; RESULT+18  DISK_COUNT after it                             expect 1
; RESULT+19  DISK_CMD after a read from block 200            expect $40
; RESULT+20  DISK_STATUS with a read-only file               expect $03
; RESULT+21  DISK_CMD after writing it                       expect $40
; RESULT+30  progress: 1-4 the sprite phases (press A for the next), 5 the
;            read-only test (press A once the file is remounted), 6 finished
;
; SDRAM written by DMA, all copies of the test data, by both channels at once:
;   $12000  through VRAM $0400               $12100  through Save RAM $0000
;   $12200  through the disk buffer $0000    $12300  through sprite table
;                                                    entries 256-287
;   $12400-$125FF  the disk buffer's block 0 (= block 12 of the file)
; The file's block 100: $3C, then 511 bytes of $A5.
;
; Sprites (8x8, 8 bpp, solid red, at VRAM $2000):
;   5 at (50,10), 6 at (90,150), 300 at (10,10), 261 at (50,150)
; Phase 1: SPR_COUNT 128: 5 and 6. Phase 2: 512: all four. Phase 3: SPR_BASE
; 256: 300 and 261. Phase 4: SPR_BASE 0 above line 100 and 256 below (set by
; the raster and frame interrupts): 5 and 261.
;
; Assemble with the definitions first:
;   r88asm -f mem -o test_p5.mem ../sdk/misterocket.inc test_p5.asm

RESULT = $1F00
SPR_A  = $6000                  ; slot 3: sprites 0-127 (page $8200)
SPR_B  = $8000                  ; slot 4: all 512 (page $8201)
BUF_LO = $C000                  ; slot 6: disk buffer blocks 0-15
BUF_HI = $A000                  ; slot 5: disk buffer blocks 16-31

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

; Start a copy on a channel (0 or DMA1): source page and offset, destination
; page and offset, length
.macro COPY ch, spage, soff, dpage, doff, length
	SET16 DMA_SRC+ch, soff
	SET16 DMA_SRC_PAGE+ch, spage
	SET16 DMA_DST+ch, doff
	SET16 DMA_DST_PAGE+ch, dpage
	SET16 DMA_SRC_STEP+ch, 1
	SET16 DMA_DST_STEP+ch, 1
	SET16 DMA_LEN+ch, length
	SET8 DMA_LEN+2+ch, 0
	SET8 DMA_CTRL+ch, 0
	SET8 DMA_START+ch, 1
.endmacro

.macro SPRITE at, x, y
	SET16 at, x
	SET16 at+2, y
	SET16 at+4, $0100
	SET8 at+6, SPR_8BPP
	SET8 at+7, $B0
.endmacro

.macro DISK lba, bufblk, count, cmd
	SET16 DISK_LBA, lba
	SET16 DISK_LBA+2, 0
	SET8 DISK_BUF, bufblk
	SET8 DISK_COUNT, count
	SET8 DISK_CMD, cmd
.endmacro

.org $0000
start:
	sei
	lds $1E00

	SET8 RESULT+15, 0
	SET8 RESULT+30, 0

	SET16 VEC_IRQ, irq

	SET16 MMU_SLOT2, PAGE_VRAM
	SET16 MMU_SLOT3, PAGE_VDP_TABLES
	SET16 MMU_SLOT4, PAGE_SPRITES
	SET16 MMU_SLOT5, PAGE_DISK+1
	SET16 MMU_SLOT6, PAGE_DISK

	; --- Both DMA channels at once
	; SDRAM to VRAM and to Save RAM
	COPY 0, 8, $0000, PAGE_VRAM, $0400, 256
	COPY DMA1, 8, $0000, PAGE_SAVE, $0000, 256
	jsr dma_wait
	lda IRQ_STATUS
	and #$60
	sta RESULT
	SET8 IRQ_STATUS, $60
	; VRAM and Save RAM to SDRAM
	COPY 0, PAGE_VRAM, $0400, 9, $0000, 256
	COPY DMA1, PAGE_SAVE, $0000, 9, $0100, 256
	jsr dma_wait
	; Local to local: VRAM to the disk buffer, Save RAM to sprites 256-287
	COPY 0, PAGE_VRAM, $0400, PAGE_DISK, $0000, 256
	COPY DMA1, PAGE_SAVE, $0000, PAGE_SPRITES, $0800, 256
	jsr dma_wait
	; and back to SDRAM
	COPY 0, PAGE_DISK, $0000, 9, $0200, 256
	COPY DMA1, PAGE_SPRITES, $0800, 9, $0300, 256
	jsr dma_wait
	; Clear those sprite entries again (the test data turns some on)
	SET16 DMA_DST, $0800
	SET16 DMA_DST_PAGE, PAGE_SPRITES
	SET16 DMA_LEN, 256
	SET8 DMA_FILL, 0
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	jsr dma_wait

	; --- The data disk
	SET8 IRQ_STATUS, $FF
	SET8 IRQ_ENABLE, IRQ_DISK
	cli
	lda DISK_STATUS
	sta RESULT+1
	lda DISK_SIZE
	sta RESULT+2
	lda DISK_SIZE+1
	sta RESULT+3
	lda DISK_SIZE+2
	sta RESULT+4
	lda DISK_SIZE+3
	sta RESULT+5

	; Blocks 10-13 into buffer blocks 30, 31, 0, 1
	DISK 10, 30, 4, DISK_READ
	lda DISK_CMD
	sta RESULT+6
	jsr disk_wait
	lda DISK_CMD
	sta RESULT+7
	lda DISK_LBA
	sta RESULT+8
	lda DISK_LBA+1
	sta RESULT+9
	lda DISK_LBA+2
	sta RESULT+10
	lda DISK_LBA+3
	sta RESULT+11
	lda DISK_BUF
	sta RESULT+12
	lda DISK_COUNT
	sta RESULT+13
	lda BUF_HI + 14 * 512        ; buffer block 30
	sta RESULT+14

	; Buffer block 0 to SDRAM $12400 (channel 1)
	COPY DMA1, PAGE_DISK, $0000, 9, $0400, 512
	jsr dma_wait

	; Write block 100: buffer block 5 filled with $A5 by DMA, then its first
	; byte set by the CPU
	SET16 DMA_DST, 5 * 512
	SET16 DMA_DST_PAGE, PAGE_DISK
	SET16 DMA_DST_STEP, 1
	SET16 DMA_LEN, 512
	SET8 DMA_LEN+2, 0
	SET8 DMA_FILL, $A5
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
	jsr dma_wait
	SET8 BUF_LO + 5 * 512, $3C
	DISK 100, 5, 1, DISK_WRITE
	jsr disk_wait

	; Past the end: block 127 is read, then it stops
	DISK 127, 8, 2, DISK_READ
	jsr disk_wait
	lda DISK_CMD
	sta RESULT+16
	lda DISK_LBA
	sta RESULT+17
	lda DISK_COUNT
	sta RESULT+18
	; Wholly past the end
	DISK 200, 8, 1, DISK_READ
	jsr disk_wait
	lda DISK_CMD
	sta RESULT+19

	; --- Sprites: the graphics, and four sprites
	SET16 DMA_DST, $0000
	SET16 DMA_DST_PAGE, PAGE_VRAM+1
	SET16 DMA_LEN, 64
	SET8 DMA_FILL, $E0
	SET8 DMA_START, 1
	jsr dma_wait
	SET8 VID_BACKDROP, 0
	SPRITE SPR_A + 5 * 8, 50, 10
	SPRITE SPR_A + 6 * 8, 90, 150
	SPRITE SPR_B + 300 * 8, 10, 10
	SPRITE SPR_B + 261 * 8, 50, 150
	SET8 VID_CTRL, VID_SPRITES

	SET8 RESULT+30, 1           ; phase 1: the defaults
	jsr wait_a
	SET16 SPR_COUNT, 512
	SET8 RESULT+30, 2           ; phase 2: all 512
	jsr wait_a
	SET16 SPR_BASE, 256
	SET16 SPR_COUNT, 128
	SET8 RESULT+30, 3           ; phase 3: entries 256-383
	jsr wait_a
	SET16 VID_IRQ_LINE, 98      ; phase 4: switched at line 100
	SET8 IRQ_STATUS, $FF
	SET8 IRQ_ENABLE, IRQ_DISK + IRQ_RASTER + IRQ_FRAME
	SET8 RESULT+30, 4
	jsr wait_a
	SET8 IRQ_ENABLE, IRQ_DISK

	; --- A read-only file (the testbench mounts one)
	SET8 RESULT+30, 5
	jsr wait_a
	lda DISK_STATUS
	sta RESULT+20
	DISK 100, 5, 1, DISK_WRITE
	jsr disk_wait
	lda DISK_CMD
	sta RESULT+21

	SET8 RESULT+30, 6
done:
	jmpr done

dma_wait:
	lda DMA_START
	and #DMA_BUSY
	jpnz dma_wait
	lda DMA1_START
	and #DMA_BUSY
	jpnz dma_wait
	rts

disk_wait:
	lda DISK_CMD
	and #DISK_BUSY
	jpnz disk_wait
	rts

; Wait for A to be pressed and released
wait_a:
	lda JOY0_L
	and #JOY_A
	jmpz wait_a
wait_a_up:
	lda JOY0_L
	and #JOY_A
	jpnz wait_a_up
	rts

irq:
	pha
	lda IRQ_STATUS
	and #IRQ_DISK
	jmpz irq_raster
	SET8 IRQ_STATUS, IRQ_DISK
	lda RESULT+15
	inc a
	sta RESULT+15
irq_raster:
	lda IRQ_STATUS
	and #IRQ_RASTER
	jmpz irq_frame
	SET8 IRQ_STATUS, IRQ_RASTER
	SET16 SPR_BASE, 256         ; the lower part of the screen
irq_frame:
	lda IRQ_STATUS
	and #IRQ_FRAME
	jmpz irq_done
	SET8 IRQ_STATUS, IRQ_FRAME
	SET16 SPR_BASE, 0           ; the upper part
irq_done:
	pla
	rti
