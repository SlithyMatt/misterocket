; MiSTeRocket SDK: the data disk
;
;   disk_read   A = blocks (1-255), BC = first block in the file, bits 15-0,
;               DD = bits 31-16, EE = first buffer block (0-31): read blocks
;               into the disk buffer and wait. Carry set if it failed.
;   disk_write  the same, writing the buffer's blocks to the file
;   disk_wait   wait for a command to finish. Carry set if it failed.
;
; The buffer is 16 KB at pages $8300-$8301 (PAGE_DISK): block n is at offset
; n * 512. Read DISK_STATUS for whether a file is mounted (DISK_MOUNTED) and
; read-only (DISK_READONLY), and DISK_SIZE for its size in blocks.

.ifused disk_wait
disk_wait:
	lda DISK_CMD
	jmpn disk_wait
	and #DISK_ERROR
	jmpz _dw_ok
	sec
	rts
_dw_ok:
	clc
	rts
.endif

.ifused disk_read, disk_write
disk_write:
	pha
	lda #DISK_WRITE
	jmpr _disk_go
disk_read:
	pha
	lda #DISK_READ
_disk_go:
	sta R6
	jsr disk_wait
	stc DISK_LBA
	stb DISK_LBA+1
	exd
	stc DISK_LBA+2
	stb DISK_LBA+3
	exd
	exe
	stc DISK_BUF
	exe
	pla
	sta DISK_COUNT
	lda R6
	sta DISK_CMD
	jmp disk_wait
.endif
