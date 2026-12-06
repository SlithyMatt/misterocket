; MiSTeRocket SDK: definitions, workspace and macros
;
; A program includes this first and sdk.asm last:
;
;   .include "sdk.inc"
;   main:                   ; the SDK's startup code calls main
;       ...
;       rts
;   .include "sdk.asm"
;
; and is assembled with the SDK directory on the include path:
;
;   r88asm -I sdk -o game.R88 game.asm
;
; sdk.inc puts a jump to the SDK's startup code at $0000, where the core
; starts the program, so the program's own code follows it. Only the library
; routines the program uses are assembled (see .ifused in the r88asm README).
;
; Settings: define any of these before including sdk.inc to change them.
;   SDK_STACK       top of the stack; the first push goes to SDK_STACK-1 ($FE00)
;   SDK_RAM         start of the program's RAM, cleared at startup ($E000);
;                   from there up to SDK_STACK-1 is cleared
;   SDK_WINDOW_SLOT the MMU slot the SDK maps pages into for a moment (6); its
;                   page is put back afterward
;   SDK_IRQ_SAVE    1: the interrupt dispatcher saves R0-R7, so handlers can
;                   call SDK routines (1); 0 saves time
;   TEXT_...        the text layer: see text.asm
;
; See README.md in this directory for the memory map, the calling convention
; and every routine.

.include "misterocket.inc"

; ---------------------------------------------------------------------------
; Settings
; ---------------------------------------------------------------------------
.ifndef SDK_STACK
SDK_STACK       = $FE00
.endif
.ifndef SDK_RAM
SDK_RAM         = $E000
.endif
.ifndef SDK_WINDOW_SLOT
SDK_WINDOW_SLOT = 6
.endif
.ifndef SDK_IRQ_SAVE
SDK_IRQ_SAVE    = 1
.endif

.if SDK_STACK > $FE00
.error "SDK_STACK must be at most $FE00 (the I/O page is above it)"
.endif
.if SDK_WINDOW_SLOT > 6
.error "SDK_WINDOW_SLOT must be 0-6 (slot 7 holds the workspace and vectors)"
.endif

SDK_WINDOW      = SDK_WINDOW_SLOT << 13         ; CPU address of the window
SDK_WINDOW_MMU  = MMU_SLOT0 + 2 * SDK_WINDOW_SLOT

; ---------------------------------------------------------------------------
; Workspace: $FF00-$FFF9, between the I/O page and the CPU's vectors
; ---------------------------------------------------------------------------
.org $FF00
; Pseudo-registers: 16 bits each, low byte first. R0-R7 are arguments and
; scratch (any routine may change them); R8-R15 are kept by every routine.
R0:             .res 2
R1:             .res 2
R2:             .res 2
R3:             .res 2
R4:             .res 2
R5:             .res 2
R6:             .res 2
R7:             .res 2
R8:             .res 2
R9:             .res 2
R10:            .res 2
R11:            .res 2
R12:            .res 2
R13:            .res 2
R14:            .res 2
R15:            .res 2

; Interrupts (start.asm)
irq_handlers:   .res 16     ; a handler for each IRQ_STATUS bit, 0 for none
nmi_handler:    .res 2      ; 0 for none
frames:         .res 2      ; frame interrupts since the program started
_irq_bits:      .res 1      ; the sources being handled
seed:           .res 2      ; sdk_rand's state

; Input (input.asm)
joy_held:       .res 12     ; for players 0-5: JOYn_L, JOYn_H as of the last input_update
joy_pressed:    .res 12     ; buttons that went down at the last input_update
joy_released:   .res 12     ; buttons that went up
mouse_x:        .res 2      ; the pointer, kept on the screen
mouse_y:        .res 2
mouse_btn:      .res 1      ; MOUSE_BTN as of the last input_update
mouse_pressed:  .res 1      ; buttons that went down
mouse_wheel:    .res 1      ; wheel movement since the last input_update, signed
mouse_dx:       .res 2      ; mouse movement right since the last input_update, signed
mouse_dy:       .res 2      ; and down
kbd_mods:       .res 1      ; KMOD_ bits: modifiers held, Caps Lock on
key_presses:    .res 1      ; counts every key press (any key), wrapping
_kbd_prefix:    .res 1      ; bit 0: $F0 (release) seen, bit 1: $E0 (extended) seen
_kbd_q:         .res 8      ; characters waiting for key_get
_kbd_qr:        .res 1
_kbd_qn:        .res 1
_kbd_held:      .res 48     ; a bit per scan code: 256 plain, then 128 extended

; Text (text.asm)
text_col:       .res 1
text_row:       .res 1
text_color:     .res 1      ; palette offset of the text, 0-15

_sdk_ws_end:
.if _sdk_ws_end > $FFFA
.error "the SDK workspace overlaps the vectors"
.endif

; ---------------------------------------------------------------------------
; Values
; ---------------------------------------------------------------------------
; IRQ_STATUS bit numbers, for irq_set
IRQB_FRAME      = 0
IRQB_KEYBOARD   = 1
IRQB_RASTER     = 2
IRQB_PCM        = 3
IRQB_FM         = 4
IRQB_DMA0       = 5
IRQB_DMA1       = 6
IRQB_DISK       = 7

; kbd_mods
KMOD_SHIFT      = %00000001
KMOD_CTRL       = %00000010
KMOD_ALT        = %00000100
KMOD_CAPS       = %00001000     ; Caps Lock is on

; Keys from key_get that aren't characters
KEY_BACKSPACE   = 8
KEY_TAB         = 9
KEY_ENTER       = 13
KEY_ESC         = 27
KEY_UP          = $80
KEY_DOWN        = $81
KEY_LEFT        = $82
KEY_RIGHT       = $83
KEY_HOME        = $84
KEY_END         = $85
KEY_PGUP        = $86
KEY_PGDN        = $87
KEY_INSERT      = $88
KEY_DELETE      = $89
KEY_F1          = $91
KEY_F2          = $92
KEY_F3          = $93
KEY_F4          = $94
KEY_F5          = $95
KEY_F6          = $96
KEY_F7          = $97
KEY_F8          = $98
KEY_F9          = $99
KEY_F10         = $9A
KEY_F11         = $9B
KEY_F12         = $9C

; ---------------------------------------------------------------------------
; Macros
; ---------------------------------------------------------------------------
; Load a 16-bit value into BC, DD or EE (LDDD and LDEE keep BC)
.macro LDBC value
	ldb #(value).high
	ldc #(value).low
.endmacro
.macro LDDD value
	exd
	ldb #(value).high
	ldc #(value).low
	exd
.endmacro
.macro LDEE value
	exe
	ldb #(value).high
	ldc #(value).low
	exe
.endmacro

; Load BC from a 16-bit variable, or store BC in one
.macro LDBC_M addr
	ldb addr+1
	ldc addr
.endmacro
.macro STBC_M addr
	stb addr+1
	stc addr
.endmacro

; Store constants (uses A)
.macro SET8 addr, value
	lda #value
	sta addr
.endmacro
.macro SET16 addr, value
	lda #(value).low
	sta addr
	lda #(value).high
	sta addr+1
.endmacro
.macro SET24 addr, value
	SET16 addr, value
	lda #((value) >> 16) & $FF
	sta addr+2
.endmacro

; Copy a 16-bit variable (uses A)
.macro MOV16 dst, src
	lda src
	sta dst
	lda src+1
	sta dst+1
.endmacro

; Add a constant to a 16-bit variable (uses A)
.macro ADD16 addr, value
	lda addr
	add #(value).low
	sta addr
	lda addr+1
	adc #(value).high
	sta addr+1
.endmacro

; Increment a 16-bit variable (uses A)
.macro INC16 addr
	lda addr
	inc a
	sta addr
	lda addr+1
	adcz
	sta addr+1
.endmacro

; Push and pull BC, DD and EE
.macro PUSHBC
	phb
	phc
.endmacro
.macro PULLBC
	plc
	plb
.endmacro
.macro PUSHDD
	exd
	phb
	phc
	exd
.endmacro
.macro PULLDD
	exd
	plc
	plb
	exd
.endmacro
.macro PUSHEE
	exe
	phb
	phc
	exe
.endmacro
.macro PULLEE
	exe
	plc
	plb
	exe
.endmacro

; Map a page into an MMU slot (uses A)
.macro MAP slot, page
	lda #(page).low
	sta MMU_SLOT0 + 2 * (slot)
	lda #(page).high
	sta MMU_SLOT0 + 2 * (slot) + 1
.endmacro

; The SDK's window: WINDOW_OPEN pushes the window slot's page and maps
; another; WINDOW_CLOSE puts the old page back. Between them, the page is at
; SDK_WINDOW. They must pair up in the same routine (uses A).
.macro WINDOW_OPEN page
	lda SDK_WINDOW_MMU
	pha
	lda SDK_WINDOW_MMU+1
	pha
	lda #(page).low
	sta SDK_WINDOW_MMU
	lda #(page).high
	sta SDK_WINDOW_MMU+1
.endmacro
.macro WINDOW_OPEN_DD             ; the same, with the page in DD
	lda SDK_WINDOW_MMU
	pha
	lda SDK_WINDOW_MMU+1
	pha
	exd
	stc SDK_WINDOW_MMU
	stb SDK_WINDOW_MMU+1
	exd
.endmacro
.macro WINDOW_CLOSE
	pla
	sta SDK_WINDOW_MMU+1
	pla
	sta SDK_WINDOW_MMU
.endmacro

; Install a handler for an interrupt source and enable it
.macro IRQ_SET bit, handler
	lda #bit
	LDBC handler
	jsr irq_set
.endmacro

; ---------------------------------------------------------------------------
; The program starts here, at $0000
; ---------------------------------------------------------------------------
.org $0000
	jmp _sdk_start
