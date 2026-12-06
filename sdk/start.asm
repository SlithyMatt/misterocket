; MiSTeRocket SDK: startup, interrupts and frames
;
; _sdk_start runs first (sdk.inc jumps to it from $0000). It:
;   - sets the stack pointer to SDK_STACK
;   - clears RAM from SDK_RAM to $FFF9 (the program's variables, the stack and
;     the SDK workspace), by DMA
;   - points the IRQ and NMI vectors at the SDK's dispatchers
;   - seeds sdk_rand from RANDOM
;   - enables the frame interrupt and interrupts (CLI)
;   - calls main; if main returns, the CPU waits (HLT) forever
;
; The IRQ dispatcher saves DD, EE and (with SDK_IRQ_SAVE) R0-R7, then for
; each enabled source that is set, in bit order: acknowledges it if it is a
; source that's cleared by writing IRQ_STATUS (frame, raster, DMA, disk) and
; calls its handler from irq_handlers. The frame interrupt also counts frames.
; The keyboard, PCM and FM sources stay set until their handler clears them
; at the source (by reading KBD_DATA, writing PCM_END, or the YM2151's
; register $14). Handlers end with RTS, and may change any register.

; ---------------------------------------------------------------------------
; Save and restore R0-R7 on the stack
; ---------------------------------------------------------------------------
.macro _PUSH_R0_R7
	lda R0
	pha
	lda R0+1
	pha
	lda R1
	pha
	lda R1+1
	pha
	lda R2
	pha
	lda R2+1
	pha
	lda R3
	pha
	lda R3+1
	pha
	lda R4
	pha
	lda R4+1
	pha
	lda R5
	pha
	lda R5+1
	pha
	lda R6
	pha
	lda R6+1
	pha
	lda R7
	pha
	lda R7+1
	pha
.endmacro

.macro _PULL_R7_R0
	pla
	sta R7+1
	pla
	sta R7
	pla
	sta R6+1
	pla
	sta R6
	pla
	sta R5+1
	pla
	sta R5
	pla
	sta R4+1
	pla
	sta R4
	pla
	sta R3+1
	pla
	sta R3
	pla
	sta R2+1
	pla
	sta R2
	pla
	sta R1+1
	pla
	sta R1
	pla
	sta R0+1
	pla
	sta R0
.endmacro

; Call the handler for IRQ_STATUS bit `bit`, if the source is being handled
; and has a handler; `ack` 1 writes the bit to IRQ_STATUS first. _irq_bits
; holds the sources still to look at, shifted so that this one is in bit 0.
.macro _IRQ_DISPATCH bit, ack
	lsr _irq_bits
	jpnc @skip
.if ack
	lda #1 << bit
	sta IRQ_STATUS
.endif
	ldb #(irq_handlers + 2 * bit).high
	ldc #(irq_handlers + 2 * bit).low
	lda (bc)
	inc bc
	ora (bc)
	jmpz @skip
	dec bc
	jsr (bc)
@skip:
.endmacro

; ---------------------------------------------------------------------------
; Startup
; ---------------------------------------------------------------------------
_sdk_start:
	sei
	lds SDK_STACK
	; Clear SDK_RAM-$FFF9 with DMA channel 0 (at reset every slot shows its
	; own page, so a CPU address is also the physical address)
	SET16 DMA_DST, SDK_RAM & $1FFF
	SET16 DMA_DST_PAGE, SDK_RAM >> 13
	SET24 DMA_LEN, $FFFA - SDK_RAM
	SET8 DMA_FILL, 0
	SET8 DMA_CTRL, DMA_FILL_MODE
	SET8 DMA_START, 1
_ss_wait:
	lda DMA_START
	jmpn _ss_wait
	SET8 DMA_CTRL, 0

	SET16 VEC_IRQ, _sdk_irq
	SET16 VEC_NMI, _sdk_nmi
	lda RANDOM
	sta seed
	lda RANDOM
	ora #1                      ; never 0
	sta seed+1
	SET8 IRQ_ENABLE, IRQ_FRAME
	cli
	jsr main
_sdk_halt:
	hlt
	jmpr _sdk_halt

; ---------------------------------------------------------------------------
; Dispatchers
; ---------------------------------------------------------------------------
_sdk_irq:
	PUSHDD
	PUSHEE
.if SDK_IRQ_SAVE
	_PUSH_R0_R7
.endif
	lda IRQ_STATUS
	and IRQ_ENABLE
	sta _irq_bits
	; The frame: count it, then its handler
	and #IRQ_FRAME
	jmpz _si_frame_done
	sta IRQ_STATUS
	INC16 frames
	LDBC irq_handlers
	lda (bc)
	inc bc
	ora (bc)
	jmpz _si_frame_done
	dec bc
	jsr (bc)
_si_frame_done:
	lsr _irq_bits               ; the frame is done: the others, keyboard first
	jmpz _si_end                ; (often there are none)
	_IRQ_DISPATCH IRQB_KEYBOARD, 0
	_IRQ_DISPATCH IRQB_RASTER, 1
	_IRQ_DISPATCH IRQB_PCM, 0
	_IRQ_DISPATCH IRQB_FM, 0
	_IRQ_DISPATCH IRQB_DMA0, 1
	_IRQ_DISPATCH IRQB_DMA1, 1
	_IRQ_DISPATCH IRQB_DISK, 1
_si_end:
.if SDK_IRQ_SAVE
	_PULL_R7_R0
.endif
	PULLEE
	PULLDD
	rti

_sdk_nmi:
	PUSHDD
	PUSHEE
.if SDK_IRQ_SAVE
	_PUSH_R0_R7
.endif
	LDBC nmi_handler
	lda (bc)
	inc bc
	ora (bc)
	jmpz _sn_done
	dec bc
	jsr (bc)
_sn_done:
.if SDK_IRQ_SAVE
	_PULL_R7_R0
.endif
	PULLEE
	PULLDD
	rti

; ---------------------------------------------------------------------------
; irq_set: install an interrupt handler
;   A  = IRQ_STATUS bit number (IRQB_FRAME ... IRQB_DISK)
;   BC = handler, or 0 for none
; Enables the source in IRQ_ENABLE, or disables it for no handler (except the
; frame interrupt, which the SDK always keeps for counting frames).
; ---------------------------------------------------------------------------
.ifused irq_set
irq_set:
	php
	sei
	stb R0+1
	stc R0
	pha
	asl a
	add #irq_handlers.low
	ldc a
	lda #irq_handlers.high
	adcz
	ldb a
	lda R0
	sta (bc)
	inc bc
	lda R0+1
	sta (bc)
	pla
	jsr _bitmask
	ldb a
	lda R0
	ora R0+1
	jmpz _is_off
	lda IRQ_ENABLE
	ora b
	jmpr _is_set
_is_off:
	inv b
	lda IRQ_ENABLE
	and b
	ora #IRQ_FRAME
_is_set:
	sta IRQ_ENABLE
	plp
	rts
.endif

; _bitmask: A = 1 << A (A = 0-7). Uses C.
.ifused _bitmask
_bitmask:
	ldc a
	lda #1
	jmpr _bm_test
_bm_shift:
	asl a
_bm_test:
	dec c
	jmpp _bm_shift
	rts
.endif

; ---------------------------------------------------------------------------
; nmi_start: call a handler at a fixed interval, from the NMI timer
;   BC = handler
;   DD = the interval in microseconds, bits 15-0
;   A  = the interval, bits 23-16
; nmi_stop: stop it
; ---------------------------------------------------------------------------
.ifused nmi_start
nmi_start:
	stb nmi_handler+1
	stc nmi_handler
	sta NMI_PERIOD+2
	exd
	stc NMI_PERIOD
	stb NMI_PERIOD+1
	exd
	lda #0
	sta NMI_CTRL
	lda #1
	sta NMI_CTRL
	rts
.endif

.ifused nmi_stop
nmi_stop:
	lda #0
	sta NMI_CTRL
	rts
.endif

; ---------------------------------------------------------------------------
; wait_frame: wait for the next frame interrupt (the start of vertical blank)
; wait_frames: wait for A frames (A = 0 returns at once)
; Interrupts must be enabled.
; ---------------------------------------------------------------------------
.ifused wait_frame, wait_frames
wait_frames:
	ldb a
_wfs_loop:
	cpbz
	jmpz _wf_done
	PUSHBC
	jsr wait_frame
	PULLBC
	dec b
	jmpr _wfs_loop
wait_frame:
	lda frames
_wf_loop:
	hlt
	ldb frames
	cpa b
	jmpz _wf_loop
_wf_done:
	rts
.endif
