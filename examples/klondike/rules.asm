; Klondike: the cards and the rules
;
; 13 piles: the stock, the waste, 4 foundations and 7 tableau columns. Each
; is up to 24 cards, bottom first. A card is a byte: bits 3-0 the rank (1-13),
; bits 5-4 the suit (spades, hearts, diamonds, clubs), bit 7 face up.
;
;   new_game        shuffle and deal
;   try_move        mv_src's cards from mv_idx onto mv_dst, if the rules allow
;   draw_stock      turn cards from the stock (1 or 3), or turn the waste over
;   to_foundation   A = pile: its top card onto a foundation, if it can go
;   auto_finish     every card that can go onto a foundation
;   undo            back to before the last move

P_STOCK     = 0
P_WASTE     = 1
P_FOUND     = 2                 ; 2-5
P_TAB       = 6                 ; 6-12
NPILES      = 13
PSIZE       = 24
NO_PILE     = $FF

FACEUP      = $80
RANK_MASK   = $0F
SUIT_MASK   = $30
FACEDOWN_CARD = 1               ; for drawing a pile as a face-down card

; Options (opt_flags, kept in Save RAM)
OPT_DRAW3   = %00000001
OPT_HIRES   = %00000010
OPT_NOMUSIC = %00000100
OPT_NOSOUND = %00001000

pbase:
	.word piles + 0 * PSIZE, piles + 1 * PSIZE, piles + 2 * PSIZE, piles + 3 * PSIZE
	.word piles + 4 * PSIZE, piles + 5 * PSIZE, piles + 6 * PSIZE, piles + 7 * PSIZE
	.word piles + 8 * PSIZE, piles + 9 * PSIZE, piles + 10 * PSIZE, piles + 11 * PSIZE
	.word piles + 12 * PSIZE

; pile_ptr: A = pile -> BC -> its first card
pile_ptr:
	asl a
	add #pbase & $FF
	ldc a
	lda #pbase >> 8
	adcz
	ldb a
	lda (bc)
	sta pp_tmp
	inc bc
	lda (bc)
	ldb a
	ldc pp_tmp
	rts

; plen_ptr: A = pile -> BC -> its length
plen_ptr:
	add #plen & $FF
	ldc a
	lda #plen >> 8
	adcz
	ldb a
	rts

; pile_len: A = pile -> A = its length (and Z if empty)
pile_len:
	jsr plen_ptr
	lda (bc)
	rts

; card_at: A = pile, C = index -> A = the card
card_at:
	stc pp_idx
	jsr pile_ptr
	lda c
	add pp_idx
	ldc a
	lda b
	adcz
	ldb a
	lda (bc)
	rts

; top_card: A = pile -> A = its top card, or 0 (and Z) if it's empty
top_card:
	sta pp_pile
	jsr pile_len
	jmpz tc_none
	dec a
	ldc a
	lda pp_pile
	jmp card_at
tc_none:
	rts

; push_card: A = pile, C = card: on top of it
push_card:
	stc pp_card
	sta pp_pile
	jsr plen_ptr
	lda (bc)
	sta pp_idx
	inc a
	sta (bc)
	lda pp_pile
	jsr pile_ptr
	lda c
	add pp_idx
	ldc a
	lda b
	adcz
	ldb a
	lda pp_card
	sta (bc)
	rts

; pop_card: A = pile -> A = its top card, taken off
pop_card:
	sta pp_pile
	jsr plen_ptr
	lda (bc)
	dec a
	sta (bc)
	ldc a
	lda pp_pile
	jmp card_at

; is_red: A = card -> A = 1 for hearts and diamonds, else 0 (and Z)
is_red:
	lsr a
	lsr a
	lsr a
	lsr a
	and #3
	inc a
	lsr a
	and #1
	rts

; ---------------------------------------------------------------------------
; A new game
; ---------------------------------------------------------------------------
new_game:
	; the deck, in order, then shuffled (Fisher-Yates)
	LDBC deck
	lda #0
	sta ng_i
ng_fill:
	lda ng_i                    ; suit = i / 13, rank = i % 13 + 1
	ldc #13
	jsr div8
	asl a
	asl a
	asl a
	asl a
	sta ng_tmp
	lda c
	inc a
	ora ng_tmp
	sta ng_tmp2                 ; the card
	lda ng_i
	jsr deck_ptr
	lda ng_tmp2
	sta (bc)
	lda ng_i
	inc a
	sta ng_i
	cpa #52
	jpnz ng_fill
	lda #51
	sta ng_i
ng_shuffle:
	lda ng_i                    ; j = random 0..i
	inc a
	jsr rand_below
	sta ng_j
	lda ng_i
	jsr deck_ptr
	lda (bc)
	sta ng_tmp
	lda ng_j
	jsr deck_ptr
	lda (bc)
	sta ng_tmp2
	lda ng_tmp
	sta (bc)
	lda ng_i
	jsr deck_ptr
	lda ng_tmp2
	sta (bc)
	lda ng_i
	dec a
	sta ng_i
	jpnz ng_shuffle

	; deal: column t gets t + 1 cards, the last face up; the rest is the stock
	LDBC plen
	lda #0
	LDDD NPILES
	jsr mem_fill
	lda #0
	sta ng_i                    ; the next card in the deck
	sta ng_t
ng_col:
	lda #0
	sta ng_j
ng_card:
	lda ng_i
	jsr deck_ptr
	lda (bc)
	sta ng_tmp
	lda ng_j
	ldb ng_t
	cpa b
	jpnz ng_down
	lda ng_tmp
	ora #FACEUP
	sta ng_tmp
ng_down:
	ldc ng_tmp
	lda ng_t
	add #P_TAB
	jsr push_card
	lda ng_i
	inc a
	sta ng_i
	lda ng_j
	inc a
	sta ng_j
	ldb ng_t
	dec a
	cpa b
	jpnz ng_card
	lda ng_t
	inc a
	sta ng_t
	cpa #7
	jpnz ng_col
.ifdef KLONDIKE_TEST
	jsr test_deal               ; (tests: a game one move from won)
	jmp ng_dealt
.endif
ng_stock:
	lda ng_i
	jsr deck_ptr
	lda (bc)
	ldc a
	lda #P_STOCK
	jsr push_card
	lda ng_i
	inc a
	sta ng_i
	cpa #52
	jpnz ng_stock
ng_dealt:
	lda #0
	sta score
	sta score+1
	sta secs
	sta secs+1
	sta sec_frames
	sta won
	sta undo_ok
	sta cur_idx
	SET8 sel_pile, NO_PILE
	SET8 cur_pile, P_STOCK
	jsr cursor_fix
	jsr sfx_shuffle
	SET8 dirty, 1
	rts

; deck_ptr: A = index -> BC -> deck[index]
deck_ptr:
	add #deck & $FF
	ldc a
	lda #deck >> 8
	adcz
	ldb a
	rts

; ---------------------------------------------------------------------------
; Rules
; ---------------------------------------------------------------------------
; can_found: A = card, B = pile -> carry clear if it can go on that foundation
can_found:
	sta cf_card
	lda b
	jsr top_card
	jpnz cf_has
	lda cf_card                 ; empty: an ace
	and #RANK_MASK
	cpa #1
	jpnz cf_no
	clc
	rts
cf_has:
	sta cf_top
	xor cf_card                 ; the same suit
	and #SUIT_MASK
	jpnz cf_no
	lda cf_top                  ; and one higher
	and #RANK_MASK
	inc a
	ldb a
	lda cf_card
	and #RANK_MASK
	cpa b
	jpnz cf_no
	clc
	rts
cf_no:
	sec
	rts

; can_tab: A = card, B = pile -> carry clear if it can go on that column
can_tab:
	sta cf_card
	lda b
	jsr top_card
	jpnz ct_has
	lda cf_card                 ; empty: a king
	and #RANK_MASK
	cpa #13
	jpnz cf_no
	clc
	rts
ct_has:
	sta cf_top
	and #FACEUP
	jmpz cf_no
	lda cf_top                  ; one lower
	and #RANK_MASK
	dec a
	ldb a
	lda cf_card
	and #RANK_MASK
	cpa b
	jpnz cf_no
	lda cf_top                  ; the other color
	jsr is_red
	sta cf_tmp
	lda cf_card
	jsr is_red
	xor cf_tmp
	jmpz cf_no
	clc
	rts

; try_move: move mv_src's cards from mv_idx up onto mv_dst. Carry set if the
; rules don't allow it.
try_move:
	lda mv_dst
	cpa #P_FOUND
	jmpc _far349_1	; not onto the stock or waste
	jmp tm_no
_far349_1:
	lda mv_src
	jsr pile_len
	sta mv_len
	ldb mv_idx
	sub b
	jmpc tm_no
	jmpz tm_no
	sta mv_cnt
	lda mv_src
	ldc mv_idx
	jsr card_at
	sta mv_card
	and #FACEUP
	jmpz tm_no
	lda mv_dst
	cpa #P_TAB
	jmpc tm_tab
	lda mv_cnt                  ; a foundation: one card
	cpa #1
	jpnz tm_no
	lda mv_card
	ldb mv_dst
	jsr can_found
	jmpc tm_no
	jmpr tm_do
tm_tab:
	lda mv_card
	ldb mv_dst
	jsr can_tab
	jmpc tm_no
tm_do:
	jsr save_undo
	jsr move_score
	lda mv_idx                  ; the cards, in order
	sta mv_k
tm_card:
	lda mv_src
	ldc mv_k
	jsr card_at
	ldc a
	lda mv_dst
	jsr push_card
	lda mv_k
	inc a
	sta mv_k
	ldb mv_len
	cpa b
	jpnz tm_card
	lda mv_src                  ; the source is shorter
	jsr plen_ptr
	lda mv_idx
	sta (bc)
	jsr flip_top
	lda mv_dst
	cpa #P_TAB
	jpnc tm_snap
	jsr sfx_flip                ; onto a foundation
	jmpr tm_end
tm_snap:
	jsr sfx_snap
tm_end:
	jsr check_win
	SET8 dirty, 1
	clc
	rts
tm_no:
	sec
	rts

; flip_top: if mv_src is a column with a face-down card on top, turn it up
flip_top:
	lda mv_src
	cpa #P_TAB
	jpnc ft_done
	jsr top_card
	jmpz ft_done
	and #FACEUP
	jpnz ft_done
	lda mv_src
	jsr pile_len
	dec a
	ldc a
	lda mv_src
	jsr card_at                 ; (BC -> it)
	ora #FACEUP
	sta (bc)
	LDBC 5
	jsr add_score
ft_done:
	rts

; move_score: waste to column +5; waste or column to foundation +10;
; foundation to column -15
move_score:
	lda mv_dst
	cpa #P_TAB
	jmpc ms_tab
	lda mv_src                  ; onto a foundation
	cpa #P_FOUND
	jpnc ms_10                  ; from the waste
	cpa #P_TAB
	jmpc ms_10                  ; from a column
	rts
ms_10:
	LDBC 10
	jmp add_score
ms_tab:
	lda mv_src
	cpa #P_WASTE
	jpnz ms_fromf
	LDBC 5
	jmp add_score
ms_fromf:
	cpa #P_TAB
	jmpc ms_none
	LDBC -15 & $FFFF
	jmp add_score
ms_none:
	rts

; add_score: BC = points (signed); the score doesn't go below 0
add_score:
	lda score
	add c
	sta score
	lda score+1
	adc b
	sta score+1
	jpnc as_check               ; (an unsigned overflow: a positive result)
	lda b
	jmpn as_done                ; a negative add that carried: still >= 0
	rts
as_check:
	lda b                       ; a negative add that didn't carry: below 0
	jmpn as_zero
	rts
as_zero:
	lda #0
	sta score
	sta score+1
as_done:
	rts

; draw_stock: turn 1 or 3 cards from the stock onto the waste; with the stock
; empty, turn the waste back over (-100 drawing one, -20 drawing three)
draw_stock:
	lda plen + P_STOCK
	jpnz ds_draw
	lda plen + P_WASTE
	jpnz ds_recycle
	jmp sfx_buzz
ds_recycle:
	jsr save_undo
ds_rloop:
	lda #P_WASTE
	jsr pop_card
	and #~FACEUP & $FF
	ldc a
	lda #P_STOCK
	jsr push_card
	lda plen + P_WASTE
	jpnz ds_rloop
	LDBC -100 & $FFFF
	lda opt_flags
	and #OPT_DRAW3
	jmpz ds_pen
	LDBC -20 & $FFFF
ds_pen:
	jsr add_score
	jsr sfx_shuffle
	SET8 dirty, 1
	rts
ds_draw:
	jsr save_undo
	lda #1
	sta ds_n
	lda opt_flags
	and #OPT_DRAW3
	jmpz ds_loop
	lda #3
	sta ds_n
ds_loop:
	lda #P_STOCK
	jsr pop_card
	ora #FACEUP
	ldc a
	lda #P_WASTE
	jsr push_card
	lda plen + P_STOCK
	jmpz ds_drawn
	lda ds_n
	dec a
	sta ds_n
	jpnz ds_loop
ds_drawn:
	jsr sfx_flip
	SET8 dirty, 1
	rts

; to_foundation: A = pile: its top card onto a foundation, if one takes it.
; Carry set if not.
to_foundation:
	sta tf_pile
	cpa #P_FOUND                ; from the waste or a column
	jpnc tf_ok
	cpa #P_TAB
	jpnc tf_no
tf_ok:
	jsr pile_len
	jmpz tf_no
	dec a
	sta mv_idx
	lda tf_pile
	sta mv_src
	lda #P_FOUND
	sta mv_dst
tf_loop:
	jsr try_move
	jpnc tf_done
	lda mv_dst
	inc a
	sta mv_dst
	cpa #P_TAB
	jpnz tf_loop
tf_no:
	sec
	rts
tf_done:
	clc
	rts

; auto_finish: move cards onto the foundations until none can go
auto_finish:
	lda #0
	sta af_moved
	lda #P_WASTE
	sta af_pile
af_pile_loop:
	lda af_pile
	jsr to_foundation
	jmpc af_next
	SET8 af_moved, 1
	jmpr af_pile_loop           ; (this pile again)
af_next:
	lda af_pile
	cpa #P_WASTE
	jpnz af_inc
	lda #P_TAB - 1
af_inc:
	inc a
	sta af_pile
	cpa #NPILES
	jpnz af_pile_loop
	lda af_moved
	jpnz auto_finish
	rts

; check_win: all 52 cards on the foundations
check_win:
	lda won
	jpnz cw_done
	lda plen + P_FOUND
	add plen + P_FOUND + 1
	add plen + P_FOUND + 2
	add plen + P_FOUND + 3
	cpa #52
	jpnz cw_done
	SET8 won, 1
	SET8 sel_pile, NO_PILE
	jsr game_won
cw_done:
	rts

; ---------------------------------------------------------------------------
; Undo: one move back. The piles, lengths and score are copied by DMA.
; ---------------------------------------------------------------------------
UNDO_BYTES = NPILES * PSIZE + NPILES + 2       ; piles, plen, score

save_undo:
	LDBC undo_buf
	LDDD piles
	LDEE UNDO_BYTES
	jsr mem_copy
	SET8 undo_ok, 1
	rts

undo:
	lda undo_ok
	jpnz ud_go
	jmp sfx_buzz
ud_go:
	LDBC piles
	LDDD undo_buf
	LDEE UNDO_BYTES
	jsr mem_copy
	lda #0
	sta undo_ok
	SET8 sel_pile, NO_PILE
	jsr cursor_fix
	jsr sfx_flip
	SET8 dirty, 1
	rts

.ifdef KLONDIKE_TEST
; test_deal: the foundations up to the queens, the kings on columns 1-4
test_deal:
	LDBC plen
	lda #0
	LDDD NPILES
	jsr mem_fill
	lda #0
	sta ng_t                    ; the suit
td_suit:
	lda #1
	sta ng_j                    ; the rank
td_card:
	lda ng_t
	asl a
	asl a
	asl a
	asl a
	ora ng_j
	ora #FACEUP
	ldc a
	lda ng_j
	cpa #13
	jmpz td_king
	lda ng_t
	add #P_FOUND
	jsr push_card
	lda ng_j
	inc a
	sta ng_j
	jmpr td_card
td_king:
	lda ng_t
	add #P_TAB
	jsr push_card
	lda ng_t
	inc a
	sta ng_t
	cpa #4
	jpnz td_suit
	rts
.endif
