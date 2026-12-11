; ca.asm — the class-array banks (#636), linked into a program that takes
; `&arr[i]` of a heap array of instances (it references
; _xtc_alloc_classarray).
;
; An element of an array of instances has no count of its own: retain and
; release of a pointer to one count its array. Such arrays live only in
; banks flagged in _ca_bank (heap.asm's allocator keeps them apart: a bank of
; the other kind is passed over unless it is empty, when it changes kind).
; A block never crosses a bank and a flagged bank holds nothing but arrays,
; so the array a pointer falls in is found by walking that bank's blocks.
; The last two found are kept (bank, payload start, block end), the one
; filled first replaced by the next walk; a hit does not change that order,
; so as a pointer moves from array to array the retain of the new element
; and the release of the one held before land in different entries. A loop
; over one array costs a compare, and so does that release. Every allocation clears them, so a freed and
; reused block cannot be mistaken for the old one.
;
; Template substitutions:
;   {{zp.tmp}}  ZP pair used as the walker (free here: retain and release
;               set it up again after _ca_owner returns).
;
; Its hooks elsewhere, lines that the driver (Runtime6502.caHooks) fills in a
; program with class-array banks and removes, lines and all, from any other,
; so that program's runtime is unchanged (their own files say nothing of them
; for the same reason):
;   heap.asm   {{heap.caKind}} at each bank of the allocator's walk: a bank of
;              the other kind than _heap_want_ca asks for is passed over
;              unless it is empty, when it changes kind. {{heap.caClear}} on
;              the way out: the request and the cache are cleared.
;   retain.asm {{heap.caOwnerR}} / {{heap.caOwnerD}}: a pointer into a
;              class-array bank becomes its array's before it is counted.
;   weak.asm   {{weak.caOwner}}: an element registers on its array's chain
;              (an element has no weak head).

; ─────────────────────────────────────────────────────────────────────
; _ca_owner — _obj_ptr (lo, hi) in bank _obj_bank, a flagged bank, becomes
; the payload of the array block it falls in; unchanged if it falls in
; none. Clobbers A, X, Y, {{zp.tmp}} and (on a walk) the selected bank.
; ─────────────────────────────────────────────────────────────────────
_ca_owner:
    LDX #$00                       ; the kept arrays, entry 0 then entry 5
_cao_try:
    LDA _obj_bank
    CMP _ca_e,X
    BNE _cao_next
    LDA _obj_ptr                   ; p >= its payload's start?
    CMP _ca_e+1,X
    LDA _obj_ptr+1
    SBC _ca_e+2,X
    BCC _cao_next
    LDA _obj_ptr                   ; p < its block's end?
    CMP _ca_e+3,X
    LDA _obj_ptr+1
    SBC _ca_e+4,X
    BCS _cao_next
    JMP _cao_hit                   ; a hit leaves the order of filling alone
_cao_next:
    CPX #$05
    BEQ _cao_walk
    LDX #$05
    JMP _cao_try
_cao_walk:
    LDA _obj_bank
    JSR _heap_select_bank
    JSR _heap_setup_window
    LDA _hp_win_lo_lo
    STA {{zp.tmp}}
    LDA _hp_win_lo_hi
    STA {{zp.tmp}}+1
_cao_loop:
    LDA {{zp.tmp}}+1               ; walker >= window end → in no block
    CMP _hp_win_end_hi
    BCC _cao_read
    BNE _cao_none
    LDA {{zp.tmp}}
    CMP _hp_win_end_lo
    BCS _cao_none
_cao_read:
    LDY #$01                       ; _ca_t = walker + size (masked)
    LDA ({{zp.tmp}}),Y
    AND #$7F
    STA _ca_t+1
    DEY
    LDA ({{zp.tmp}}),Y
    CLC
    ADC {{zp.tmp}}
    STA _ca_t
    LDA _ca_t+1
    ADC {{zp.tmp}}+1
    STA _ca_t+1
    LDA _obj_ptr                   ; p < block end → this block
    CMP _ca_t
    LDA _obj_ptr+1
    SBC _ca_t+1
    BCC _cao_found
    LDA _ca_t
    STA {{zp.tmp}}
    LDA _ca_t+1
    STA {{zp.tmp}}+1
    JMP _cao_loop
_cao_found:
    LDY #$01                       ; a free block holds no array
    LDA ({{zp.tmp}}),Y
    BMI _cao_none
    LDX _ca_old                    ; it replaces the older entry:
    LDA _obj_bank                  ;   [walker + 7, end) in this bank
    STA _ca_e,X
    CLC
    LDA {{zp.tmp}}
    ADC #$07
    STA _ca_e+1,X
    LDA {{zp.tmp}}+1
    ADC #$00
    STA _ca_e+2,X
    LDA _ca_t
    STA _ca_e+3,X
    LDA _ca_t+1
    STA _ca_e+4,X
    TXA                            ; and the other is filled next
    EOR #$05
    STA _ca_old
_cao_hit:
    LDA _ca_e+1,X
    STA _obj_ptr
    LDA _ca_e+2,X
    STA _obj_ptr+1
_cao_none:
    RTS

; ─────────────────────────────────────────────────────────────────────
; __xtc_ca_elem_check(arr) — before `&arr[i]` of an array of instances: the
; array must be in a class-array bank (one the arena could not place is an
; ordinary array), or the element's pointer would count the wrong bytes.
; Otherwise the program ends with status 134, as __xt_div_zero ends it
; (there is no OS output to print a message to). arr: lo @+3, hi @+4,
; bank @+5.
; ─────────────────────────────────────────────────────────────────────
__xtc_ca_elem_check:
    LDA +3,SP
    BNE _cae_bank
    LDA +4,SP
    BEQ _cae_ok                    ; null: the subscript faults as it would
_cae_bank:
    LDA +5,SP
    TAY
    LDA _ca_bank,Y
    BNE _cae_ok
    LDA #0
    STA $02FE
    LDA #134
    STA $02FD
_cae_halt:
    JMP _cae_halt
_cae_ok:
    RTS

_heap_want_ca:
    .byte $00                      ; the allocation under way is a class array
_ca_e:                             ; the two arrays found last, 5 bytes each:
    .byte $00, $00, $00, $00, $00  ;   bank (0: none), payload's first byte,
    .byte $00, $00, $00, $00, $00  ;   one past the block
_ca_old:
    .byte $00                      ; the entry to replace next (0 or 5)
_ca_t:
    .byte $00, $00
_ca_bank:
    .space 256                     ; 1: the bank holds class arrays
