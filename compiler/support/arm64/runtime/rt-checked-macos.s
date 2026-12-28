// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// rt-checked-macos.s — GENERATED from src/xtc/support-src/rt-checked.c by
// tools/regen-runtimes.py (checked; the recipe: clang -S -O0 -fno-omit-frame-pointer
// -fno-stack-protector -arch arm64, then LBB -> Lchk_BB and l_.str -> l_chk.str).
//
// Linked ONLY into a checked build (-fbounds-check), concatenated with
// rt-macos.s into ONE assembly unit — so its clang-generated local labels MUST
// be namespaced or they collide with the 300 LBB labels rt-macos.s already has.
// The assembler makes a duplicate label a hard error, which is how this was
// caught rather than silently mislinked.
//
// The flags are load-bearing: -fno-omit-frame-pointer because the reporter
// walks from its own frame; -O0 because at -O1 its helpers inline and the
// frame-skip goes wrong.
// regenerated with: Apple clang version 17.0.0 (clang-1700.3.19.1)
	.section	__TEXT,__text,regular,pure_instructions
	.build_version macos, 15, 0	sdk_version 26, 0
	.globl	__xt_trap_bounds_n              ; -- Begin function _xt_trap_bounds_n
	.p2align	2
__xt_trap_bounds_n:                     ; @_xt_trap_bounds_n
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #80
	stp	x29, x30, [sp, #64]             ; 16-byte Folded Spill
	add	x29, sp, #64
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	stur	x2, [x29, #-24]
	str	x3, [sp, #32]
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str@PAGE
	add	x1, x1, l_chk.str@PAGEOFF
	bl	_fprintf
	ldur	x8, [x29, #-8]
	cbz	x8, Lchk_BB0_2
	b	Lchk_BB0_1
Lchk_BB0_1:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-8]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.1@PAGE
	add	x1, x1, l_chk.str.1@PAGEOFF
	bl	_fprintf
	b	Lchk_BB0_2
Lchk_BB0_2:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	str	x8, [sp, #24]                   ; 8-byte Folded Spill
	ldr	x0, [x8]
	ldur	x11, [x29, #-24]
	ldr	x10, [sp, #32]
	ldr	x12, [sp, #32]
	adrp	x9, l_chk.str.4@PAGE
	add	x9, x9, l_chk.str.4@PAGEOFF
	adrp	x8, l_chk.str.3@PAGE
	add	x8, x8, l_chk.str.3@PAGEOFF
	subs	x12, x12, #1
	csel	x8, x8, x9, eq
	mov	x9, sp
	str	x11, [x9]
	str	x10, [x9, #8]
	str	x8, [x9, #16]
	adrp	x1, l_chk.str.2@PAGE
	add	x1, x1, l_chk.str.2@PAGEOFF
	bl	_fprintf
	bl	___xt_ms_backtrace
	ldr	x8, [sp, #24]                   ; 8-byte Folded Reload
	ldr	x0, [x8]
	bl	_fflush
	bl	_abort
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function __xt_ms_backtrace
___xt_ms_backtrace:                     ; @__xt_ms_backtrace
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #112
	stp	x29, x30, [sp, #96]             ; 16-byte Folded Spill
	add	x29, sp, #96
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	x8, x29
	stur	x8, [x29, #-8]
	ldur	x8, [x29, #-8]
	ldr	x8, [x8]
	stur	x8, [x29, #-8]
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.14@PAGE
	add	x1, x1, l_chk.str.14@PAGEOFF
	bl	_fprintf
	stur	wzr, [x29, #-12]
	b	Lchk_BB1_1
Lchk_BB1_1:                                 ; =>This Inner Loop Header: Depth=1
	ldur	w9, [x29, #-12]
	mov	w8, #0                          ; =0x0
	subs	w9, w9, #24
	str	w8, [sp, #36]                   ; 4-byte Folded Spill
	b.ge	Lchk_BB1_3
	b	Lchk_BB1_2
Lchk_BB1_2:                                 ;   in Loop: Header=BB1_1 Depth=1
	ldur	x8, [x29, #-8]
	subs	x8, x8, #0
	cset	w8, ne
	str	w8, [sp, #36]                   ; 4-byte Folded Spill
	b	Lchk_BB1_3
Lchk_BB1_3:                                 ;   in Loop: Header=BB1_1 Depth=1
	ldr	w8, [sp, #36]                   ; 4-byte Folded Reload
	tbz	w8, #0, Lchk_BB1_20
	b	Lchk_BB1_4
Lchk_BB1_4:                                 ;   in Loop: Header=BB1_1 Depth=1
	ldur	x8, [x29, #-8]
	ldr	x8, [x8, #8]
	stur	x8, [x29, #-24]
	ldur	x8, [x29, #-8]
	ldr	x8, [x8]
	stur	x8, [x29, #-32]
	ldur	x8, [x29, #-24]
	cbnz	x8, Lchk_BB1_6
	b	Lchk_BB1_5
Lchk_BB1_5:
	b	Lchk_BB1_20
Lchk_BB1_6:                                 ;   in Loop: Header=BB1_1 Depth=1
	sub	x1, x29, #40
	stur	xzr, [x29, #-40]
	add	x2, sp, #48
	str	xzr, [sp, #48]
	ldur	x0, [x29, #-24]
	bl	___xt_ms_symbolise
	str	x0, [sp, #40]
	ldr	x8, [sp, #40]
	cbz	x8, Lchk_BB1_9
	b	Lchk_BB1_7
Lchk_BB1_7:                                 ;   in Loop: Header=BB1_1 Depth=1
	ldur	x8, [x29, #-40]
	subs	x8, x8, #256, lsl #12           ; =1048576
	b.ls	Lchk_BB1_9
	b	Lchk_BB1_8
Lchk_BB1_8:                                 ;   in Loop: Header=BB1_1 Depth=1
                                        ; kill: def $x8 killed $xzr
	str	xzr, [sp, #40]
	b	Lchk_BB1_9
Lchk_BB1_9:                                 ;   in Loop: Header=BB1_1 Depth=1
	ldr	x8, [sp, #40]
	cbz	x8, Lchk_BB1_15
	b	Lchk_BB1_10
Lchk_BB1_10:                                ;   in Loop: Header=BB1_1 Depth=1
	ldr	x8, [sp, #40]
	ldrsb	w8, [x8]
	subs	w8, w8, #95
	b.ne	Lchk_BB1_12
	b	Lchk_BB1_11
Lchk_BB1_11:                                ;   in Loop: Header=BB1_1 Depth=1
	ldr	x8, [sp, #40]
	add	x8, x8, #1
	str	x8, [sp, #40]
	b	Lchk_BB1_12
Lchk_BB1_12:                                ;   in Loop: Header=BB1_1 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	w8, [x29, #-12]
	mov	x11, x8
	ldr	x10, [sp, #40]
	ldur	x8, [x29, #-40]
	mov	x9, sp
	str	x11, [x9]
	str	x10, [x9, #8]
	str	x8, [x9, #16]
	adrp	x1, l_chk.str.15@PAGE
	add	x1, x1, l_chk.str.15@PAGEOFF
	bl	_fprintf
	ldur	x8, [x29, #-32]
	ldur	x9, [x29, #-8]
	subs	x8, x8, x9
	b.ls	Lchk_BB1_14
	b	Lchk_BB1_13
Lchk_BB1_13:                                ;   in Loop: Header=BB1_1 Depth=1
	ldr	x0, [sp, #48]
	ldur	x1, [x29, #-32]
	bl	___xt_ms_args
	ldr	x0, [sp, #48]
	ldur	x1, [x29, #-32]
	bl	___xt_ms_applySaves
	b	Lchk_BB1_14
Lchk_BB1_14:                                ;   in Loop: Header=BB1_1 Depth=1
	b	Lchk_BB1_16
Lchk_BB1_15:                                ;   in Loop: Header=BB1_1 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	w8, [x29, #-12]
	mov	x10, x8
	ldur	x8, [x29, #-24]
	mov	x9, sp
	str	x10, [x9]
	str	x8, [x9, #8]
	adrp	x1, l_chk.str.16@PAGE
	add	x1, x1, l_chk.str.16@PAGEOFF
	bl	_fprintf
	b	Lchk_BB1_16
Lchk_BB1_16:                                ;   in Loop: Header=BB1_1 Depth=1
	ldur	x8, [x29, #-32]
	ldur	x9, [x29, #-8]
	subs	x8, x8, x9
	b.hi	Lchk_BB1_18
	b	Lchk_BB1_17
Lchk_BB1_17:
	b	Lchk_BB1_20
Lchk_BB1_18:                                ;   in Loop: Header=BB1_1 Depth=1
	ldur	x8, [x29, #-32]
	stur	x8, [x29, #-8]
	b	Lchk_BB1_19
Lchk_BB1_19:                                ;   in Loop: Header=BB1_1 Depth=1
	ldur	w8, [x29, #-12]
	add	w8, w8, #1
	stur	w8, [x29, #-12]
	b	Lchk_BB1_1
Lchk_BB1_20:
	ldp	x29, x30, [sp, #96]             ; 16-byte Folded Reload
	add	sp, sp, #112
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_trap_bounds                ; -- Begin function _xt_trap_bounds
	.p2align	2
__xt_trap_bounds:                       ; @_xt_trap_bounds
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #176
	stp	x29, x30, [sp, #160]            ; 16-byte Folded Spill
	add	x29, sp, #160
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	stur	x2, [x29, #-24]
	stur	x3, [x29, #-32]
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str@PAGE
	add	x1, x1, l_chk.str@PAGEOFF
	bl	_fprintf
	ldur	x8, [x29, #-8]
	cbz	x8, Lchk_BB2_2
	b	Lchk_BB2_1
Lchk_BB2_1:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-8]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.1@PAGE
	add	x1, x1, l_chk.str.1@PAGEOFF
	bl	_fprintf
	b	Lchk_BB2_2
Lchk_BB2_2:
	ldur	x8, [x29, #-16]
	cbz	x8, Lchk_BB2_12
	b	Lchk_BB2_3
Lchk_BB2_3:
	ldur	x8, [x29, #-16]
	subs	x8, x8, #40
	stur	x8, [x29, #-40]
	ldur	x8, [x29, #-40]
	ldr	w8, [x8, #32]
	stur	w8, [x29, #-44]
	ldur	w8, [x29, #-44]
	mov	w9, #20290                      ; =0x4f42
	movk	w9, #22612, lsl #16
	subs	w8, w8, w9
	b.eq	Lchk_BB2_5
	b	Lchk_BB2_4
Lchk_BB2_4:
	ldur	w8, [x29, #-44]
	mov	w9, #20291                      ; =0x4f43
	movk	w9, #22612, lsl #16
	subs	w8, w8, w9
	b.ne	Lchk_BB2_10
	b	Lchk_BB2_5
Lchk_BB2_5:
	ldur	x8, [x29, #-40]
	ldr	x8, [x8]
	stur	x8, [x29, #-56]
	ldur	x8, [x29, #-40]
	ldr	x8, [x8, #8]
	stur	x8, [x29, #-64]
	ldur	x8, [x29, #-32]
	cbz	x8, Lchk_BB2_8
	b	Lchk_BB2_6
Lchk_BB2_6:
	ldur	x8, [x29, #-32]
	ldur	x9, [x29, #-56]
	subs	x8, x8, x9
	b.eq	Lchk_BB2_8
	b	Lchk_BB2_7
Lchk_BB2_7:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x16, [x29, #-24]
	ldur	x15, [x29, #-32]
	ldur	x8, [x29, #-24]
	add	x8, x8, #1
	ldur	x9, [x29, #-32]
	mul	x14, x8, x9
	ldur	x8, [x29, #-64]
	ldur	x9, [x29, #-56]
	mul	x13, x8, x9
	ldur	x12, [x29, #-64]
	ldur	x10, [x29, #-64]
	adrp	x9, l_chk.str.4@PAGE
	add	x9, x9, l_chk.str.4@PAGEOFF
	adrp	x8, l_chk.str.3@PAGE
	add	x8, x8, l_chk.str.3@PAGEOFF
	subs	x10, x10, #1
	csel	x11, x8, x9, eq
	ldur	x10, [x29, #-56]
	ldur	x17, [x29, #-56]
	subs	x17, x17, #1
	csel	x8, x8, x9, eq
	mov	x9, sp
	str	x9, [sp, #80]                   ; 8-byte Folded Spill
	adrp	x17, l_chk.str.6@PAGE
	add	x17, x17, l_chk.str.6@PAGEOFF
	str	x17, [x9]
	str	x16, [x9, #8]
	str	x15, [x9, #16]
	str	x14, [x9, #24]
	str	x13, [x9, #32]
	str	x12, [x9, #40]
	str	x11, [x9, #48]
	str	x10, [x9, #56]
	str	x8, [x9, #64]
	adrp	x1, l_chk.str.5@PAGE
	add	x1, x1, l_chk.str.5@PAGEOFF
	bl	_fprintf
	b	Lchk_BB2_9
Lchk_BB2_8:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x13, [x29, #-24]
	ldur	x12, [x29, #-64]
	ldur	x10, [x29, #-64]
	adrp	x9, l_chk.str.4@PAGE
	add	x9, x9, l_chk.str.4@PAGEOFF
	adrp	x8, l_chk.str.3@PAGE
	add	x8, x8, l_chk.str.3@PAGEOFF
	subs	x10, x10, #1
	csel	x11, x8, x9, eq
	ldur	x10, [x29, #-56]
	ldur	x14, [x29, #-56]
	subs	x14, x14, #1
	csel	x8, x8, x9, eq
	mov	x9, sp
	adrp	x14, l_chk.str.6@PAGE
	add	x14, x14, l_chk.str.6@PAGEOFF
	str	x14, [x9]
	str	x13, [x9, #8]
	str	x12, [x9, #16]
	str	x11, [x9, #24]
	str	x10, [x9, #32]
	str	x8, [x9, #40]
	adrp	x1, l_chk.str.7@PAGE
	add	x1, x1, l_chk.str.7@PAGEOFF
	bl	_fprintf
	b	Lchk_BB2_9
Lchk_BB2_9:
	b	Lchk_BB2_11
Lchk_BB2_10:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-16]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.8@PAGE
	add	x1, x1, l_chk.str.8@PAGEOFF
	bl	_fprintf
	b	Lchk_BB2_11
Lchk_BB2_11:
	b	Lchk_BB2_12
Lchk_BB2_12:
	bl	___xt_ms_backtrace
	mov	w0, #0                          ; =0x0
	bl	_isatty
	cbz	w0, Lchk_BB2_17
	b	Lchk_BB2_13
Lchk_BB2_13:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	str	x8, [sp, #72]                   ; 8-byte Folded Spill
	ldr	x0, [x8]
	adrp	x1, l_chk.str.9@PAGE
	add	x1, x1, l_chk.str.9@PAGEOFF
	bl	_fprintf
	ldr	x8, [sp, #72]                   ; 8-byte Folded Reload
	ldr	x0, [x8]
	bl	_fflush
	bl	_getchar
	stur	w0, [x29, #-68]
	ldur	w8, [x29, #-68]
	subs	w8, w8, #99
	b.eq	Lchk_BB2_15
	b	Lchk_BB2_14
Lchk_BB2_14:
	ldur	w8, [x29, #-68]
	subs	w8, w8, #67
	b.ne	Lchk_BB2_16
	b	Lchk_BB2_15
Lchk_BB2_15:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.10@PAGE
	add	x1, x1, l_chk.str.10@PAGEOFF
	bl	_fprintf
	ldp	x29, x30, [sp, #160]            ; 16-byte Folded Reload
	add	sp, sp, #176
	ret
Lchk_BB2_16:
	b	Lchk_BB2_17
Lchk_BB2_17:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.11@PAGE
	add	x1, x1, l_chk.str.11@PAGEOFF
	bl	_fprintf
	bl	_abort
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_check_bounds_n             ; -- Begin function _xt_check_bounds_n
	.p2align	2
__xt_check_bounds_n:                    ; @_xt_check_bounds_n
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #64
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	add	x29, sp, #48
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	str	x2, [sp, #24]
	str	x3, [sp, #16]
	ldur	x8, [x29, #-16]
	ldr	x9, [sp, #24]
	subs	x8, x8, x9
	b.lo	Lchk_BB3_8
	b	Lchk_BB3_1
Lchk_BB3_1:
	b	Lchk_BB3_2
Lchk_BB3_2:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #12]
	b	Lchk_BB3_3
Lchk_BB3_3:                                 ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #12]
	subs	w8, w8, #28
	b.gt	Lchk_BB3_6
	b	Lchk_BB3_4
Lchk_BB3_4:                                 ;   in Loop: Header=BB3_3 Depth=1
	ldrsw	x9, [sp, #12]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB3_5
Lchk_BB3_5:                                 ;   in Loop: Header=BB3_3 Depth=1
	ldr	w8, [sp, #12]
	add	w8, w8, #1
	str	w8, [sp, #12]
	b	Lchk_BB3_3
Lchk_BB3_6:
	b	Lchk_BB3_7
Lchk_BB3_7:
	ldr	x0, [sp, #16]
	ldur	x1, [x29, #-8]
	ldur	x2, [x29, #-16]
	ldr	x3, [sp, #24]
	bl	__xt_trap_bounds_n
	b	Lchk_BB3_8
Lchk_BB3_8:
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	add	sp, sp, #64
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_check_object               ; -- Begin function _xt_check_object
	.p2align	2
__xt_check_object:                      ; @_xt_check_object
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #64
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	add	x29, sp, #48
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	ldur	x8, [x29, #-8]
	cbnz	x8, Lchk_BB4_2
	b	Lchk_BB4_1
Lchk_BB4_1:
	b	Lchk_BB4_10
Lchk_BB4_2:
	ldur	x0, [x29, #-8]
	bl	__xtc_classarray_block
	cbz	x0, Lchk_BB4_4
	b	Lchk_BB4_3
Lchk_BB4_3:
	b	Lchk_BB4_10
Lchk_BB4_4:
	ldur	x8, [x29, #-8]
	subs	x8, x8, #40
	str	x8, [sp, #24]
	ldr	x8, [sp, #24]
	ldr	w8, [x8, #32]
	str	w8, [sp, #20]
	ldr	w8, [sp, #20]
	orr	w8, w8, #0x1
	mov	w9, #20303                      ; =0x4f4f
	movk	w9, #22612, lsl #16
	subs	w8, w8, w9
	b.eq	Lchk_BB4_6
	b	Lchk_BB4_5
Lchk_BB4_5:
	ldr	w8, [sp, #20]
	mov	w9, #20290                      ; =0x4f42
	movk	w9, #22612, lsl #16
	subs	w8, w8, w9
	b.ne	Lchk_BB4_7
	b	Lchk_BB4_6
Lchk_BB4_6:
	b	Lchk_BB4_10
Lchk_BB4_7:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.12@PAGE
	add	x1, x1, l_chk.str.12@PAGEOFF
	bl	_fprintf
	ldur	x8, [x29, #-16]
	cbz	x8, Lchk_BB4_9
	b	Lchk_BB4_8
Lchk_BB4_8:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-16]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.1@PAGE
	add	x1, x1, l_chk.str.1@PAGEOFF
	bl	_fprintf
	b	Lchk_BB4_9
Lchk_BB4_9:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	str	x8, [sp, #8]                    ; 8-byte Folded Spill
	ldr	x0, [x8]
	ldur	x8, [x29, #-8]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.13@PAGE
	add	x1, x1, l_chk.str.13@PAGEOFF
	bl	_fprintf
	bl	___xt_ms_backtrace
	ldr	x8, [sp, #8]                    ; 8-byte Folded Reload
	ldr	x0, [x8]
	adrp	x1, l_chk.str.11@PAGE
	add	x1, x1, l_chk.str.11@PAGEOFF
	bl	_fprintf
	bl	_abort
Lchk_BB4_10:
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	add	sp, sp, #64
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_check_bounds               ; -- Begin function _xt_check_bounds
	.p2align	2
__xt_check_bounds:                      ; @_xt_check_bounds
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #160
	stp	x29, x30, [sp, #144]            ; 16-byte Folded Spill
	add	x29, sp, #144
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	stur	x2, [x29, #-24]
	stur	x3, [x29, #-32]
	ldur	x8, [x29, #-8]
	cbnz	x8, Lchk_BB5_8
	b	Lchk_BB5_1
Lchk_BB5_1:
	b	Lchk_BB5_2
Lchk_BB5_2:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	stur	w8, [x29, #-36]
	b	Lchk_BB5_3
Lchk_BB5_3:                                 ; =>This Inner Loop Header: Depth=1
	ldur	w8, [x29, #-36]
	subs	w8, w8, #28
	b.gt	Lchk_BB5_6
	b	Lchk_BB5_4
Lchk_BB5_4:                                 ;   in Loop: Header=BB5_3 Depth=1
	ldursw	x9, [x29, #-36]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB5_5
Lchk_BB5_5:                                 ;   in Loop: Header=BB5_3 Depth=1
	ldur	w8, [x29, #-36]
	add	w8, w8, #1
	stur	w8, [x29, #-36]
	b	Lchk_BB5_3
Lchk_BB5_6:
	b	Lchk_BB5_7
Lchk_BB5_7:
	ldur	x0, [x29, #-24]
	ldur	x1, [x29, #-8]
	ldur	x2, [x29, #-16]
	ldur	x3, [x29, #-32]
	bl	__xt_trap_bounds
	b	Lchk_BB5_53
Lchk_BB5_8:
	ldur	x0, [x29, #-8]
	bl	__xtc_classarray_block
	stur	x0, [x29, #-48]
	ldur	x8, [x29, #-48]
	cbz	x8, Lchk_BB5_10
	b	Lchk_BB5_9
Lchk_BB5_9:
	ldur	x8, [x29, #-8]
	and	x8, x8, #0x7fffffffffffffff
	stur	x8, [x29, #-8]
	b	Lchk_BB5_10
Lchk_BB5_10:
	ldur	x8, [x29, #-8]
	subs	x8, x8, #40
	stur	x8, [x29, #-56]
	ldur	x0, [x29, #-8]
	ldur	x1, [x29, #-56]
	bl	_xt_is_block
	cbz	w0, Lchk_BB5_25
	b	Lchk_BB5_11
Lchk_BB5_11:
	ldur	x0, [x29, #-8]
	bl	__xtc_block_note
	ldur	x8, [x29, #-56]
	ldr	x8, [x8, #8]
	stur	x8, [x29, #-64]
	ldur	x8, [x29, #-56]
	ldr	x8, [x8]
	str	x8, [sp, #72]
	ldur	x8, [x29, #-16]
	ldur	x9, [x29, #-64]
	subs	x8, x8, x9
	b.hs	Lchk_BB5_13
	b	Lchk_BB5_12
Lchk_BB5_12:
	ldur	x8, [x29, #-32]
	ldr	x9, [sp, #72]
	subs	x8, x8, x9
	b.ls	Lchk_BB5_24
	b	Lchk_BB5_13
Lchk_BB5_13:
	ldur	x8, [x29, #-32]
	cbz	x8, Lchk_BB5_15
	b	Lchk_BB5_14
Lchk_BB5_14:
	ldur	x8, [x29, #-16]
	ldur	x9, [x29, #-64]
	ldr	x10, [sp, #72]
	mul	x9, x9, x10
	ldur	x10, [x29, #-32]
	udiv	x9, x9, x10
	subs	x8, x8, x9
	b.hs	Lchk_BB5_16
	b	Lchk_BB5_23
Lchk_BB5_15:
	ldur	x8, [x29, #-16]
	ldur	x9, [x29, #-64]
	subs	x8, x8, x9
	b.lo	Lchk_BB5_23
	b	Lchk_BB5_16
Lchk_BB5_16:
	b	Lchk_BB5_17
Lchk_BB5_17:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #68]
	b	Lchk_BB5_18
Lchk_BB5_18:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #68]
	subs	w8, w8, #28
	b.gt	Lchk_BB5_21
	b	Lchk_BB5_19
Lchk_BB5_19:                                ;   in Loop: Header=BB5_18 Depth=1
	ldrsw	x9, [sp, #68]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB5_20
Lchk_BB5_20:                                ;   in Loop: Header=BB5_18 Depth=1
	ldr	w8, [sp, #68]
	add	w8, w8, #1
	str	w8, [sp, #68]
	b	Lchk_BB5_18
Lchk_BB5_21:
	b	Lchk_BB5_22
Lchk_BB5_22:
	ldur	x0, [x29, #-24]
	ldur	x1, [x29, #-8]
	ldur	x2, [x29, #-16]
	ldur	x3, [x29, #-32]
	bl	__xt_trap_bounds
	b	Lchk_BB5_23
Lchk_BB5_23:
	b	Lchk_BB5_24
Lchk_BB5_24:
	b	Lchk_BB5_53
Lchk_BB5_25:
	ldur	x8, [x29, #-48]
	cbz	x8, Lchk_BB5_27
	b	Lchk_BB5_26
Lchk_BB5_26:
	ldur	x0, [x29, #-48]
	str	x0, [sp]                        ; 8-byte Folded Spill
	b	Lchk_BB5_28
Lchk_BB5_27:
	ldur	x0, [x29, #-8]
	bl	__xtc_block_find
	str	x0, [sp]                        ; 8-byte Folded Spill
	b	Lchk_BB5_28
Lchk_BB5_28:
	ldr	x8, [sp]                        ; 8-byte Folded Reload
	str	x8, [sp, #56]
	ldr	x8, [sp, #56]
	cbnz	x8, Lchk_BB5_30
	b	Lchk_BB5_29
Lchk_BB5_29:
	b	Lchk_BB5_53
Lchk_BB5_30:
	ldr	x8, [sp, #56]
	subs	x8, x8, #40
	stur	x8, [x29, #-56]
	ldr	x0, [sp, #56]
	ldur	x1, [x29, #-56]
	bl	_xt_is_block
	cbnz	w0, Lchk_BB5_32
	b	Lchk_BB5_31
Lchk_BB5_31:
	b	Lchk_BB5_53
Lchk_BB5_32:
	ldur	x8, [x29, #-56]
	ldr	x8, [x8]
	str	x8, [sp, #48]
	ldur	x8, [x29, #-8]
	ldr	x9, [sp, #56]
	subs	x8, x8, x9
	str	x8, [sp, #40]
	ldur	x8, [x29, #-56]
	ldr	x8, [x8, #8]
	ldr	x9, [sp, #48]
	mul	x8, x8, x9
	str	x8, [sp, #32]
	ldur	x8, [x29, #-32]
	cbz	x8, Lchk_BB5_43
	b	Lchk_BB5_33
Lchk_BB5_33:
	ldr	x8, [sp, #40]
	ldr	x9, [sp, #32]
	subs	x8, x8, x9
	b.hs	Lchk_BB5_35
	b	Lchk_BB5_34
Lchk_BB5_34:
	ldur	x8, [x29, #-16]
	ldr	x9, [sp, #32]
	ldr	x10, [sp, #40]
	subs	x9, x9, x10
	ldur	x10, [x29, #-32]
	udiv	x9, x9, x10
	subs	x8, x8, x9
	b.lo	Lchk_BB5_42
	b	Lchk_BB5_35
Lchk_BB5_35:
	b	Lchk_BB5_36
Lchk_BB5_36:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #28]
	b	Lchk_BB5_37
Lchk_BB5_37:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #28]
	subs	w8, w8, #28
	b.gt	Lchk_BB5_40
	b	Lchk_BB5_38
Lchk_BB5_38:                                ;   in Loop: Header=BB5_37 Depth=1
	ldrsw	x9, [sp, #28]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB5_39
Lchk_BB5_39:                                ;   in Loop: Header=BB5_37 Depth=1
	ldr	w8, [sp, #28]
	add	w8, w8, #1
	str	w8, [sp, #28]
	b	Lchk_BB5_37
Lchk_BB5_40:
	b	Lchk_BB5_41
Lchk_BB5_41:
	ldur	x0, [x29, #-24]
	ldr	x1, [sp, #56]
	ldr	x8, [sp, #40]
	ldur	x9, [x29, #-16]
	ldur	x10, [x29, #-32]
	mul	x9, x9, x10
	add	x8, x8, x9
	ldr	x9, [sp, #48]
	udiv	x2, x8, x9
	ldr	x3, [sp, #48]
	bl	__xt_trap_bounds
	b	Lchk_BB5_42
Lchk_BB5_42:
	b	Lchk_BB5_53
Lchk_BB5_43:
	ldr	x8, [sp, #40]
	ldr	x10, [sp, #48]
	udiv	x9, x8, x10
	mul	x9, x9, x10
	subs	x8, x8, x9
	cbz	x8, Lchk_BB5_45
	b	Lchk_BB5_44
Lchk_BB5_44:
	b	Lchk_BB5_53
Lchk_BB5_45:
	ldr	x8, [sp, #40]
	ldr	x9, [sp, #48]
	udiv	x8, x8, x9
	ldur	x9, [x29, #-16]
	add	x8, x8, x9
	str	x8, [sp, #16]
	ldr	x8, [sp, #16]
	ldur	x9, [x29, #-56]
	ldr	x9, [x9, #8]
	subs	x8, x8, x9
	b.lo	Lchk_BB5_53
	b	Lchk_BB5_46
Lchk_BB5_46:
	b	Lchk_BB5_47
Lchk_BB5_47:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #12]
	b	Lchk_BB5_48
Lchk_BB5_48:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #12]
	subs	w8, w8, #28
	b.gt	Lchk_BB5_51
	b	Lchk_BB5_49
Lchk_BB5_49:                                ;   in Loop: Header=BB5_48 Depth=1
	ldrsw	x9, [sp, #12]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB5_50
Lchk_BB5_50:                                ;   in Loop: Header=BB5_48 Depth=1
	ldr	w8, [sp, #12]
	add	w8, w8, #1
	str	w8, [sp, #12]
	b	Lchk_BB5_48
Lchk_BB5_51:
	b	Lchk_BB5_52
Lchk_BB5_52:
	ldur	x0, [x29, #-24]
	ldr	x1, [sp, #56]
	ldr	x2, [sp, #16]
	mov	x3, #0                          ; =0x0
	bl	__xt_trap_bounds
	b	Lchk_BB5_53
Lchk_BB5_53:
	ldp	x29, x30, [sp, #144]            ; 16-byte Folded Reload
	add	sp, sp, #160
	ret
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function xt_is_block
_xt_is_block:                           ; @xt_is_block
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #64
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	add	x29, sp, #48
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-16]
	str	x1, [sp, #24]
	ldr	x8, [sp, #24]
	ldr	w8, [x8, #32]
	str	w8, [sp, #20]
	ldr	w8, [sp, #20]
	mov	w9, #20290                      ; =0x4f42
	movk	w9, #22612, lsl #16
	subs	w8, w8, w9
	b.eq	Lchk_BB6_3
	b	Lchk_BB6_1
Lchk_BB6_1:
	ldr	w8, [sp, #20]
	mov	w9, #20291                      ; =0x4f43
	movk	w9, #22612, lsl #16
	subs	w8, w8, w9
	b.eq	Lchk_BB6_3
	b	Lchk_BB6_2
Lchk_BB6_2:
	stur	wzr, [x29, #-4]
	b	Lchk_BB6_10
Lchk_BB6_3:
	ldr	x8, [sp, #24]
	ldr	w8, [x8, #36]
	cbz	w8, Lchk_BB6_5
	b	Lchk_BB6_4
Lchk_BB6_4:
	ldr	x8, [sp, #24]
	ldr	x8, [x8]
	cbnz	x8, Lchk_BB6_6
	b	Lchk_BB6_5
Lchk_BB6_5:
	stur	wzr, [x29, #-4]
	b	Lchk_BB6_10
Lchk_BB6_6:
	add	x9, sp, #19
	strb	wzr, [sp, #19]
	ldur	x8, [x29, #-16]
	subs	x8, x8, x9
	b.ls	Lchk_BB6_9
	b	Lchk_BB6_7
Lchk_BB6_7:
	ldur	x8, [x29, #-16]
	str	x8, [sp, #8]                    ; 8-byte Folded Spill
	bl	_pthread_self
	bl	_pthread_get_stackaddr_np
	ldr	x8, [sp, #8]                    ; 8-byte Folded Reload
	subs	x8, x8, x0
	b.hs	Lchk_BB6_9
	b	Lchk_BB6_8
Lchk_BB6_8:
	stur	wzr, [x29, #-4]
	b	Lchk_BB6_10
Lchk_BB6_9:
	mov	w8, #1                          ; =0x1
	stur	w8, [x29, #-4]
	b	Lchk_BB6_10
Lchk_BB6_10:
	ldur	w0, [x29, #-4]
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	add	sp, sp, #64
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_check_bounds_end           ; -- Begin function _xt_check_bounds_end
	.p2align	2
__xt_check_bounds_end:                  ; @_xt_check_bounds_end
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #160
	stp	x29, x30, [sp, #144]            ; 16-byte Folded Spill
	add	x29, sp, #144
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	stur	x2, [x29, #-24]
	stur	x3, [x29, #-32]
	ldur	x8, [x29, #-8]
	cbnz	x8, Lchk_BB7_10
	b	Lchk_BB7_1
Lchk_BB7_1:
	ldur	x8, [x29, #-16]
	cbz	x8, Lchk_BB7_9
	b	Lchk_BB7_2
Lchk_BB7_2:
	b	Lchk_BB7_3
Lchk_BB7_3:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	stur	w8, [x29, #-36]
	b	Lchk_BB7_4
Lchk_BB7_4:                                 ; =>This Inner Loop Header: Depth=1
	ldur	w8, [x29, #-36]
	subs	w8, w8, #28
	b.gt	Lchk_BB7_7
	b	Lchk_BB7_5
Lchk_BB7_5:                                 ;   in Loop: Header=BB7_4 Depth=1
	ldursw	x9, [x29, #-36]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB7_6
Lchk_BB7_6:                                 ;   in Loop: Header=BB7_4 Depth=1
	ldur	w8, [x29, #-36]
	add	w8, w8, #1
	stur	w8, [x29, #-36]
	b	Lchk_BB7_4
Lchk_BB7_7:
	b	Lchk_BB7_8
Lchk_BB7_8:
	ldur	x0, [x29, #-24]
	ldur	x1, [x29, #-8]
	ldur	x2, [x29, #-16]
	ldur	x3, [x29, #-32]
	bl	__xt_trap_bounds
	b	Lchk_BB7_9
Lchk_BB7_9:
	b	Lchk_BB7_55
Lchk_BB7_10:
	ldur	x0, [x29, #-8]
	bl	__xtc_classarray_block
	stur	x0, [x29, #-48]
	ldur	x8, [x29, #-48]
	cbz	x8, Lchk_BB7_12
	b	Lchk_BB7_11
Lchk_BB7_11:
	ldur	x8, [x29, #-8]
	and	x8, x8, #0x7fffffffffffffff
	stur	x8, [x29, #-8]
	b	Lchk_BB7_12
Lchk_BB7_12:
	ldur	x8, [x29, #-8]
	subs	x8, x8, #40
	stur	x8, [x29, #-56]
	ldur	x0, [x29, #-8]
	ldur	x1, [x29, #-56]
	bl	_xt_is_block
	cbz	w0, Lchk_BB7_27
	b	Lchk_BB7_13
Lchk_BB7_13:
	ldur	x0, [x29, #-8]
	bl	__xtc_block_note
	ldur	x8, [x29, #-56]
	ldr	x8, [x8, #8]
	stur	x8, [x29, #-64]
	ldur	x8, [x29, #-56]
	ldr	x8, [x8]
	str	x8, [sp, #72]
	ldur	x8, [x29, #-16]
	ldur	x9, [x29, #-64]
	subs	x8, x8, x9
	b.hi	Lchk_BB7_15
	b	Lchk_BB7_14
Lchk_BB7_14:
	ldur	x8, [x29, #-32]
	ldr	x9, [sp, #72]
	subs	x8, x8, x9
	b.ls	Lchk_BB7_26
	b	Lchk_BB7_15
Lchk_BB7_15:
	ldur	x8, [x29, #-32]
	cbz	x8, Lchk_BB7_17
	b	Lchk_BB7_16
Lchk_BB7_16:
	ldur	x8, [x29, #-16]
	ldur	x9, [x29, #-64]
	ldr	x10, [sp, #72]
	mul	x9, x9, x10
	ldur	x10, [x29, #-32]
	udiv	x9, x9, x10
	subs	x8, x8, x9
	b.hi	Lchk_BB7_18
	b	Lchk_BB7_25
Lchk_BB7_17:
	ldur	x8, [x29, #-16]
	ldur	x9, [x29, #-64]
	subs	x8, x8, x9
	b.ls	Lchk_BB7_25
	b	Lchk_BB7_18
Lchk_BB7_18:
	b	Lchk_BB7_19
Lchk_BB7_19:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #68]
	b	Lchk_BB7_20
Lchk_BB7_20:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #68]
	subs	w8, w8, #28
	b.gt	Lchk_BB7_23
	b	Lchk_BB7_21
Lchk_BB7_21:                                ;   in Loop: Header=BB7_20 Depth=1
	ldrsw	x9, [sp, #68]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB7_22
Lchk_BB7_22:                                ;   in Loop: Header=BB7_20 Depth=1
	ldr	w8, [sp, #68]
	add	w8, w8, #1
	str	w8, [sp, #68]
	b	Lchk_BB7_20
Lchk_BB7_23:
	b	Lchk_BB7_24
Lchk_BB7_24:
	ldur	x0, [x29, #-24]
	ldur	x1, [x29, #-8]
	ldur	x2, [x29, #-16]
	ldur	x3, [x29, #-32]
	bl	__xt_trap_bounds
	b	Lchk_BB7_25
Lchk_BB7_25:
	b	Lchk_BB7_26
Lchk_BB7_26:
	b	Lchk_BB7_55
Lchk_BB7_27:
	ldur	x8, [x29, #-48]
	cbz	x8, Lchk_BB7_29
	b	Lchk_BB7_28
Lchk_BB7_28:
	ldur	x0, [x29, #-48]
	str	x0, [sp]                        ; 8-byte Folded Spill
	b	Lchk_BB7_30
Lchk_BB7_29:
	ldur	x0, [x29, #-8]
	bl	__xtc_block_find
	str	x0, [sp]                        ; 8-byte Folded Spill
	b	Lchk_BB7_30
Lchk_BB7_30:
	ldr	x8, [sp]                        ; 8-byte Folded Reload
	str	x8, [sp, #56]
	ldr	x8, [sp, #56]
	cbnz	x8, Lchk_BB7_32
	b	Lchk_BB7_31
Lchk_BB7_31:
	b	Lchk_BB7_55
Lchk_BB7_32:
	ldr	x8, [sp, #56]
	subs	x8, x8, #40
	stur	x8, [x29, #-56]
	ldr	x0, [sp, #56]
	ldur	x1, [x29, #-56]
	bl	_xt_is_block
	cbnz	w0, Lchk_BB7_34
	b	Lchk_BB7_33
Lchk_BB7_33:
	b	Lchk_BB7_55
Lchk_BB7_34:
	ldur	x8, [x29, #-56]
	ldr	x8, [x8]
	str	x8, [sp, #48]
	ldur	x8, [x29, #-8]
	ldr	x9, [sp, #56]
	subs	x8, x8, x9
	str	x8, [sp, #40]
	ldur	x8, [x29, #-56]
	ldr	x8, [x8, #8]
	ldr	x9, [sp, #48]
	mul	x8, x8, x9
	str	x8, [sp, #32]
	ldur	x8, [x29, #-32]
	cbz	x8, Lchk_BB7_45
	b	Lchk_BB7_35
Lchk_BB7_35:
	ldr	x8, [sp, #40]
	ldr	x9, [sp, #32]
	subs	x8, x8, x9
	b.hi	Lchk_BB7_37
	b	Lchk_BB7_36
Lchk_BB7_36:
	ldur	x8, [x29, #-16]
	ldr	x9, [sp, #32]
	ldr	x10, [sp, #40]
	subs	x9, x9, x10
	ldur	x10, [x29, #-32]
	udiv	x9, x9, x10
	subs	x8, x8, x9
	b.ls	Lchk_BB7_44
	b	Lchk_BB7_37
Lchk_BB7_37:
	b	Lchk_BB7_38
Lchk_BB7_38:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #28]
	b	Lchk_BB7_39
Lchk_BB7_39:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #28]
	subs	w8, w8, #28
	b.gt	Lchk_BB7_42
	b	Lchk_BB7_40
Lchk_BB7_40:                                ;   in Loop: Header=BB7_39 Depth=1
	ldrsw	x9, [sp, #28]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB7_41
Lchk_BB7_41:                                ;   in Loop: Header=BB7_39 Depth=1
	ldr	w8, [sp, #28]
	add	w8, w8, #1
	str	w8, [sp, #28]
	b	Lchk_BB7_39
Lchk_BB7_42:
	b	Lchk_BB7_43
Lchk_BB7_43:
	ldur	x0, [x29, #-24]
	ldr	x1, [sp, #56]
	ldr	x8, [sp, #40]
	ldur	x9, [x29, #-16]
	ldur	x10, [x29, #-32]
	mul	x9, x9, x10
	add	x8, x8, x9
	ldr	x9, [sp, #48]
	udiv	x2, x8, x9
	ldr	x3, [sp, #48]
	bl	__xt_trap_bounds
	b	Lchk_BB7_44
Lchk_BB7_44:
	b	Lchk_BB7_55
Lchk_BB7_45:
	ldr	x8, [sp, #40]
	ldr	x10, [sp, #48]
	udiv	x9, x8, x10
	mul	x9, x9, x10
	subs	x8, x8, x9
	cbz	x8, Lchk_BB7_47
	b	Lchk_BB7_46
Lchk_BB7_46:
	b	Lchk_BB7_55
Lchk_BB7_47:
	ldr	x8, [sp, #40]
	ldr	x9, [sp, #48]
	udiv	x8, x8, x9
	ldur	x9, [x29, #-16]
	add	x8, x8, x9
	str	x8, [sp, #16]
	ldr	x8, [sp, #16]
	ldur	x9, [x29, #-56]
	ldr	x9, [x9, #8]
	subs	x8, x8, x9
	b.ls	Lchk_BB7_55
	b	Lchk_BB7_48
Lchk_BB7_48:
	b	Lchk_BB7_49
Lchk_BB7_49:
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	; InlineAsm Start
	stp	x19, x20, [x8, #152]
	stp	x21, x22, [x8, #168]
	stp	x23, x24, [x8, #184]
	stp	x25, x26, [x8, #200]
	stp	x27, x28, [x8, #216]

	; InlineAsm End
	mov	w8, #19                         ; =0x13
	str	w8, [sp, #12]
	b	Lchk_BB7_50
Lchk_BB7_50:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #12]
	subs	w8, w8, #28
	b.gt	Lchk_BB7_53
	b	Lchk_BB7_51
Lchk_BB7_51:                                ;   in Loop: Header=BB7_50 Depth=1
	ldrsw	x9, [sp, #12]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB7_52
Lchk_BB7_52:                                ;   in Loop: Header=BB7_50 Depth=1
	ldr	w8, [sp, #12]
	add	w8, w8, #1
	str	w8, [sp, #12]
	b	Lchk_BB7_50
Lchk_BB7_53:
	b	Lchk_BB7_54
Lchk_BB7_54:
	ldur	x0, [x29, #-24]
	ldr	x1, [sp, #56]
	ldr	x2, [sp, #16]
	mov	x3, #0                          ; =0x0
	bl	__xt_trap_bounds
	b	Lchk_BB7_55
Lchk_BB7_55:
	ldp	x29, x30, [sp, #144]            ; 16-byte Folded Reload
	add	sp, sp, #160
	ret
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function __xt_ms_symbolise
___xt_ms_symbolise:                     ; @__xt_ms_symbolise
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #272
	stp	x28, x27, [sp, #240]            ; 16-byte Folded Spill
	stp	x29, x30, [sp, #256]            ; 16-byte Folded Spill
	add	x29, sp, #256
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w27, -24
	.cfi_offset w28, -32
	stur	x0, [x29, #-32]
	stur	x1, [x29, #-40]
	stur	x2, [x29, #-48]
	mov	w0, #0                          ; =0x0
	bl	__dyld_get_image_header
	stur	x0, [x29, #-56]
	ldur	x8, [x29, #-56]
	cbnz	x8, Lchk_BB8_2
	b	Lchk_BB8_1
Lchk_BB8_1:
                                        ; kill: def $x8 killed $xzr
	stur	xzr, [x29, #-24]
	b	Lchk_BB8_56
Lchk_BB8_2:
	mov	w0, #0                          ; =0x0
	bl	__dyld_get_image_vmaddr_slide
	stur	x0, [x29, #-64]
	ldur	x8, [x29, #-56]
	add	x8, x8, #32
	stur	x8, [x29, #-72]
	stur	wzr, [x29, #-76]
	b	Lchk_BB8_3
Lchk_BB8_3:                                 ; =>This Inner Loop Header: Depth=1
	ldur	w8, [x29, #-76]
	ldur	x9, [x29, #-56]
	ldr	w9, [x9, #16]
	subs	w8, w8, w9
	b.hs	Lchk_BB8_55
	b	Lchk_BB8_4
Lchk_BB8_4:                                 ;   in Loop: Header=BB8_3 Depth=1
	ldur	x8, [x29, #-72]
	ldr	w8, [x8]
	subs	w8, w8, #2
	b.ne	Lchk_BB8_53
	b	Lchk_BB8_5
Lchk_BB8_5:
	ldur	x8, [x29, #-72]
	stur	x8, [x29, #-88]
	ldur	x8, [x29, #-56]
	add	x8, x8, #32
	stur	x8, [x29, #-96]
                                        ; kill: def $x8 killed $xzr
	stur	xzr, [x29, #-104]
	stur	wzr, [x29, #-108]
	b	Lchk_BB8_6
Lchk_BB8_6:                                 ; =>This Inner Loop Header: Depth=1
	ldur	w8, [x29, #-108]
	ldur	x9, [x29, #-56]
	ldr	w9, [x9, #16]
	subs	w8, w8, w9
	b.hs	Lchk_BB8_13
	b	Lchk_BB8_7
Lchk_BB8_7:                                 ;   in Loop: Header=BB8_6 Depth=1
	ldur	x8, [x29, #-96]
	ldr	w8, [x8]
	subs	w8, w8, #25
	b.ne	Lchk_BB8_11
	b	Lchk_BB8_8
Lchk_BB8_8:                                 ;   in Loop: Header=BB8_6 Depth=1
	ldur	x8, [x29, #-96]
	stur	x8, [x29, #-120]
	ldur	x8, [x29, #-120]
	add	x0, x8, #8
	adrp	x1, l_chk.str.17@PAGE
	add	x1, x1, l_chk.str.17@PAGEOFF
	bl	_strcmp
	cbnz	w0, Lchk_BB8_10
	b	Lchk_BB8_9
Lchk_BB8_9:
	ldur	x8, [x29, #-120]
	stur	x8, [x29, #-104]
	b	Lchk_BB8_13
Lchk_BB8_10:                                ;   in Loop: Header=BB8_6 Depth=1
	b	Lchk_BB8_11
Lchk_BB8_11:                                ;   in Loop: Header=BB8_6 Depth=1
	ldur	x8, [x29, #-96]
	ldur	x9, [x29, #-96]
	ldr	w9, [x9, #4]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9
	stur	x8, [x29, #-96]
	b	Lchk_BB8_12
Lchk_BB8_12:                                ;   in Loop: Header=BB8_6 Depth=1
	ldur	w8, [x29, #-108]
	add	w8, w8, #1
	stur	w8, [x29, #-108]
	b	Lchk_BB8_6
Lchk_BB8_13:
	ldur	x8, [x29, #-104]
	cbnz	x8, Lchk_BB8_15
	b	Lchk_BB8_14
Lchk_BB8_14:
                                        ; kill: def $x8 killed $xzr
	stur	xzr, [x29, #-24]
	b	Lchk_BB8_56
Lchk_BB8_15:
	sturb	wzr, [x29, #-121]
	sturb	wzr, [x29, #-122]
	ldur	x8, [x29, #-56]
	add	x8, x8, #32
	str	x8, [sp, #120]
	str	wzr, [sp, #116]
	b	Lchk_BB8_16
Lchk_BB8_16:                                ; =>This Loop Header: Depth=1
                                        ;     Child Loop BB8_21 Depth 2
	ldr	w9, [sp, #116]
	ldur	x8, [x29, #-56]
	ldr	w10, [x8, #16]
	mov	w8, #0                          ; =0x0
	subs	w9, w9, w10
	str	w8, [sp, #12]                   ; 4-byte Folded Spill
	b.hs	Lchk_BB8_18
	b	Lchk_BB8_17
Lchk_BB8_17:                                ;   in Loop: Header=BB8_16 Depth=1
	ldurb	w8, [x29, #-121]
	subs	w8, w8, #0
	cset	w8, eq
	str	w8, [sp, #12]                   ; 4-byte Folded Spill
	b	Lchk_BB8_18
Lchk_BB8_18:                                ;   in Loop: Header=BB8_16 Depth=1
	ldr	w8, [sp, #12]                   ; 4-byte Folded Reload
	tbz	w8, #0, Lchk_BB8_30
	b	Lchk_BB8_19
Lchk_BB8_19:                                ;   in Loop: Header=BB8_16 Depth=1
	ldr	x8, [sp, #120]
	ldr	w8, [x8]
	subs	w8, w8, #25
	b.ne	Lchk_BB8_28
	b	Lchk_BB8_20
Lchk_BB8_20:                                ;   in Loop: Header=BB8_16 Depth=1
	ldr	x8, [sp, #120]
	str	x8, [sp, #104]
	ldr	x8, [sp, #104]
	add	x8, x8, #72
	str	x8, [sp, #96]
	str	wzr, [sp, #92]
	b	Lchk_BB8_21
Lchk_BB8_21:                                ;   Parent Loop BB8_16 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	ldr	w8, [sp, #92]
	ldr	x9, [sp, #104]
	ldr	w9, [x9, #64]
	subs	w8, w8, w9
	b.hs	Lchk_BB8_27
	b	Lchk_BB8_22
Lchk_BB8_22:                                ;   in Loop: Header=BB8_21 Depth=2
	ldurb	w8, [x29, #-122]
	add	w8, w8, #1
	sturb	w8, [x29, #-122]
	ldr	x0, [sp, #96]
	adrp	x1, l_chk.str.18@PAGE
	add	x1, x1, l_chk.str.18@PAGEOFF
	bl	_strcmp
	cbnz	w0, Lchk_BB8_25
	b	Lchk_BB8_23
Lchk_BB8_23:                                ;   in Loop: Header=BB8_21 Depth=2
	ldr	x8, [sp, #96]
	add	x0, x8, #16
	adrp	x1, l_chk.str.19@PAGE
	add	x1, x1, l_chk.str.19@PAGEOFF
	bl	_strcmp
	cbnz	w0, Lchk_BB8_25
	b	Lchk_BB8_24
Lchk_BB8_24:                                ;   in Loop: Header=BB8_16 Depth=1
	ldurb	w8, [x29, #-122]
	sturb	w8, [x29, #-121]
	b	Lchk_BB8_27
Lchk_BB8_25:                                ;   in Loop: Header=BB8_21 Depth=2
	b	Lchk_BB8_26
Lchk_BB8_26:                                ;   in Loop: Header=BB8_21 Depth=2
	ldr	w8, [sp, #92]
	add	w8, w8, #1
	str	w8, [sp, #92]
	ldr	x8, [sp, #96]
	add	x8, x8, #80
	str	x8, [sp, #96]
	b	Lchk_BB8_21
Lchk_BB8_27:                                ;   in Loop: Header=BB8_16 Depth=1
	b	Lchk_BB8_28
Lchk_BB8_28:                                ;   in Loop: Header=BB8_16 Depth=1
	ldr	x8, [sp, #120]
	ldr	x9, [sp, #120]
	ldr	w9, [x9, #4]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9
	str	x8, [sp, #120]
	b	Lchk_BB8_29
Lchk_BB8_29:                                ;   in Loop: Header=BB8_16 Depth=1
	ldr	w8, [sp, #116]
	add	w8, w8, #1
	str	w8, [sp, #116]
	b	Lchk_BB8_16
Lchk_BB8_30:
	ldurb	w8, [x29, #-121]
	cbnz	w8, Lchk_BB8_32
	b	Lchk_BB8_31
Lchk_BB8_31:
                                        ; kill: def $x8 killed $xzr
	stur	xzr, [x29, #-24]
	b	Lchk_BB8_56
Lchk_BB8_32:
	ldur	x8, [x29, #-104]
	ldr	x8, [x8, #24]
	ldur	x9, [x29, #-64]
	add	x8, x8, x9
	ldur	x9, [x29, #-104]
	ldr	x9, [x9, #40]
	subs	x8, x8, x9
	str	x8, [sp, #80]
	ldr	x8, [sp, #80]
	ldur	x9, [x29, #-88]
	ldr	w9, [x9, #8]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9
	str	x8, [sp, #72]
	ldr	x8, [sp, #80]
	ldur	x9, [x29, #-88]
	ldr	w9, [x9, #16]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9
	str	x8, [sp, #64]
	ldur	x8, [x29, #-32]
	str	x8, [sp, #56]
	str	xzr, [sp, #48]
                                        ; kill: def $x8 killed $xzr
	str	xzr, [sp, #40]
	str	wzr, [sp, #36]
	b	Lchk_BB8_33
Lchk_BB8_33:                                ; =>This Inner Loop Header: Depth=1
	ldr	w8, [sp, #36]
	ldur	x9, [x29, #-88]
	ldr	w9, [x9, #12]
	subs	w8, w8, w9
	b.hs	Lchk_BB8_46
	b	Lchk_BB8_34
Lchk_BB8_34:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #72]
	ldr	w9, [sp, #36]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9, lsl #4
	ldrb	w8, [x8, #4]
	and	w8, w8, #0xe0
	cbnz	w8, Lchk_BB8_36
	b	Lchk_BB8_35
Lchk_BB8_35:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #72]
	ldr	w9, [sp, #36]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9, lsl #4
	ldrb	w8, [x8, #4]
	and	w8, w8, #0xe
	cbnz	w8, Lchk_BB8_37
	b	Lchk_BB8_36
Lchk_BB8_36:                                ;   in Loop: Header=BB8_33 Depth=1
	b	Lchk_BB8_45
Lchk_BB8_37:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #72]
	ldr	w9, [sp, #36]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9, lsl #4
	ldrb	w8, [x8, #5]
	ldurb	w9, [x29, #-121]
	subs	w8, w8, w9
	b.eq	Lchk_BB8_39
	b	Lchk_BB8_38
Lchk_BB8_38:                                ;   in Loop: Header=BB8_33 Depth=1
	b	Lchk_BB8_45
Lchk_BB8_39:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #64]
	ldr	x9, [sp, #72]
	ldr	w10, [sp, #36]
                                        ; kill: def $x10 killed $w10
	lsl	x10, x10, #4
	ldr	w9, [x9, x10]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9
	str	x8, [sp, #24]
	ldr	x8, [sp, #24]
	ldrsb	w8, [x8]
	subs	w8, w8, #76
	b.ne	Lchk_BB8_41
	b	Lchk_BB8_40
Lchk_BB8_40:                                ;   in Loop: Header=BB8_33 Depth=1
	b	Lchk_BB8_45
Lchk_BB8_41:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #72]
	ldr	w9, [sp, #36]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9, lsl #4
	ldr	x8, [x8, #8]
	ldur	x9, [x29, #-64]
	add	x8, x8, x9
	str	x8, [sp, #16]
	ldr	x8, [sp, #16]
	ldr	x9, [sp, #56]
	subs	x8, x8, x9
	b.hi	Lchk_BB8_44
	b	Lchk_BB8_42
Lchk_BB8_42:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #16]
	ldr	x9, [sp, #48]
	subs	x8, x8, x9
	b.ls	Lchk_BB8_44
	b	Lchk_BB8_43
Lchk_BB8_43:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	x8, [sp, #16]
	str	x8, [sp, #48]
	ldr	x8, [sp, #24]
	str	x8, [sp, #40]
	b	Lchk_BB8_44
Lchk_BB8_44:                                ;   in Loop: Header=BB8_33 Depth=1
	b	Lchk_BB8_45
Lchk_BB8_45:                                ;   in Loop: Header=BB8_33 Depth=1
	ldr	w8, [sp, #36]
	add	w8, w8, #1
	str	w8, [sp, #36]
	b	Lchk_BB8_33
Lchk_BB8_46:
	ldr	x8, [sp, #40]
	cbz	x8, Lchk_BB8_49
	b	Lchk_BB8_47
Lchk_BB8_47:
	ldur	x8, [x29, #-40]
	cbz	x8, Lchk_BB8_49
	b	Lchk_BB8_48
Lchk_BB8_48:
	ldr	x8, [sp, #56]
	ldr	x9, [sp, #48]
	subs	x8, x8, x9
	ldur	x9, [x29, #-40]
	str	x8, [x9]
	b	Lchk_BB8_49
Lchk_BB8_49:
	ldr	x8, [sp, #40]
	cbz	x8, Lchk_BB8_52
	b	Lchk_BB8_50
Lchk_BB8_50:
	ldur	x8, [x29, #-48]
	cbz	x8, Lchk_BB8_52
	b	Lchk_BB8_51
Lchk_BB8_51:
	ldr	x8, [sp, #48]
	ldur	x9, [x29, #-48]
	str	x8, [x9]
	b	Lchk_BB8_52
Lchk_BB8_52:
	ldr	x8, [sp, #40]
	stur	x8, [x29, #-24]
	b	Lchk_BB8_56
Lchk_BB8_53:                                ;   in Loop: Header=BB8_3 Depth=1
	ldur	x8, [x29, #-72]
	ldur	x9, [x29, #-72]
	ldr	w9, [x9, #4]
                                        ; kill: def $x9 killed $w9
	add	x8, x8, x9
	stur	x8, [x29, #-72]
	b	Lchk_BB8_54
Lchk_BB8_54:                                ;   in Loop: Header=BB8_3 Depth=1
	ldur	w8, [x29, #-76]
	add	w8, w8, #1
	stur	w8, [x29, #-76]
	b	Lchk_BB8_3
Lchk_BB8_55:
                                        ; kill: def $x8 killed $xzr
	stur	xzr, [x29, #-24]
	b	Lchk_BB8_56
Lchk_BB8_56:
	ldur	x0, [x29, #-24]
	ldp	x29, x30, [sp, #256]            ; 16-byte Folded Reload
	ldp	x28, x27, [sp, #240]            ; 16-byte Folded Reload
	add	sp, sp, #272
	ret
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function __xt_ms_args
___xt_ms_args:                          ; @__xt_ms_args
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #160
	stp	x29, x30, [sp, #144]            ; 16-byte Folded Spill
	add	x29, sp, #144
	.cfi_def_cfa w29, 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	stur	x0, [x29, #-8]
	stur	x1, [x29, #-16]
	ldur	x8, [x29, #-16]
	cbnz	x8, Lchk_BB9_2
	b	Lchk_BB9_1
Lchk_BB9_1:
	b	Lchk_BB9_52
Lchk_BB9_2:
	adrp	x8, ___xt_ms_fns@PAGE
	ldr	x8, [x8, ___xt_ms_fns@PAGEOFF]
	stur	x8, [x29, #-24]
	ldur	x8, [x29, #-24]
	cbz	x8, Lchk_BB9_4
	b	Lchk_BB9_3
Lchk_BB9_3:
	ldur	x8, [x29, #-24]
	mov	x9, #16960                      ; =0x4240
	movk	x9, #15, lsl #16
	subs	x8, x8, x9
	b.ls	Lchk_BB9_5
	b	Lchk_BB9_4
Lchk_BB9_4:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.20@PAGE
	add	x1, x1, l_chk.str.20@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_52
Lchk_BB9_5:
	adrp	x8, ___xt_ms_fns@PAGE
	add	x8, x8, ___xt_ms_fns@PAGEOFF
	add	x8, x8, #8
	stur	x8, [x29, #-32]
	stur	xzr, [x29, #-40]
	b	Lchk_BB9_6
Lchk_BB9_6:                                 ; =>This Inner Loop Header: Depth=1
	ldur	x8, [x29, #-40]
	ldur	x9, [x29, #-24]
	subs	x8, x8, x9
	b.hs	Lchk_BB9_52
	b	Lchk_BB9_7
Lchk_BB9_7:                                 ;   in Loop: Header=BB9_6 Depth=1
	ldur	x8, [x29, #-32]
	ldr	x8, [x8]
	ldur	x9, [x29, #-8]
	subs	x8, x8, x9
	b.eq	Lchk_BB9_9
	b	Lchk_BB9_8
Lchk_BB9_8:                                 ;   in Loop: Header=BB9_6 Depth=1
	b	Lchk_BB9_51
Lchk_BB9_9:
	ldur	x8, [x29, #-32]
	ldr	x8, [x8, #8]
	stur	x8, [x29, #-48]
	ldur	x8, [x29, #-32]
	ldr	x8, [x8, #16]
	stur	x8, [x29, #-56]
	ldur	x8, [x29, #-48]
	cbz	x8, Lchk_BB9_11
	b	Lchk_BB9_10
Lchk_BB9_10:
	ldur	x8, [x29, #-56]
	cbnz	x8, Lchk_BB9_12
	b	Lchk_BB9_11
Lchk_BB9_11:
	b	Lchk_BB9_52
Lchk_BB9_12:
	ldur	x8, [x29, #-16]
	and	x8, x8, #0x7
	cbnz	x8, Lchk_BB9_14
	b	Lchk_BB9_13
Lchk_BB9_13:
	ldur	x8, [x29, #-48]
	subs	x8, x8, #32
	b.ls	Lchk_BB9_15
	b	Lchk_BB9_14
Lchk_BB9_14:
	b	Lchk_BB9_52
Lchk_BB9_15:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.21@PAGE
	add	x1, x1, l_chk.str.21@PAGEOFF
	bl	_fprintf
	stur	xzr, [x29, #-64]
	b	Lchk_BB9_16
Lchk_BB9_16:                                ; =>This Loop Header: Depth=1
                                        ;     Child Loop BB9_37 Depth 2
	ldur	x8, [x29, #-64]
	ldur	x9, [x29, #-48]
	subs	x8, x8, x9
	b.hs	Lchk_BB9_50
	b	Lchk_BB9_17
Lchk_BB9_17:                                ;   in Loop: Header=BB9_16 Depth=1
	ldur	x8, [x29, #-56]
	ldur	x9, [x29, #-64]
	mov	x10, #3                         ; =0x3
	mul	x9, x9, x10
	ldr	x8, [x8, x9, lsl #3]
	str	x8, [sp, #72]
	ldur	x8, [x29, #-56]
	ldur	x9, [x29, #-64]
	mul	x9, x9, x10
	add	x9, x9, #1
	ldr	x8, [x8, x9, lsl #3]
	str	x8, [sp, #64]
	ldur	x8, [x29, #-56]
	ldur	x9, [x29, #-64]
	mul	x9, x9, x10
	add	x9, x9, #2
	ldr	x8, [x8, x9, lsl #3]
	str	x8, [sp, #56]
	ldr	x8, [sp, #64]
	lsr	x8, x8, #8
                                        ; kill: def $w8 killed $w8 killed $x8
	str	w8, [sp, #52]
	ldrb	w8, [sp, #64]
                                        ; kill: def $x8 killed $w8
                                        ; kill: def $w8 killed $w8 killed $x8
	str	w8, [sp, #48]
	ldr	x8, [sp, #72]
	adds	x8, x8, #1
	b.ne	Lchk_BB9_32
	b	Lchk_BB9_18
Lchk_BB9_18:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	x8, [sp, #56]
	subs	x8, x8, #32
	b.hs	Lchk_BB9_30
	b	Lchk_BB9_19
Lchk_BB9_19:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	x9, [sp, #56]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	ldrb	w8, [x8, x9]
	cbz	w8, Lchk_BB9_30
	b	Lchk_BB9_20
Lchk_BB9_20:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	x9, [sp, #56]
	adrp	x8, ___xt_ms_reg@PAGE
	add	x8, x8, ___xt_ms_reg@PAGEOFF
	ldr	x8, [x8, x9, lsl #3]
	str	x8, [sp, #40]
	ldr	w8, [sp, #48]
	cbz	w8, Lchk_BB9_23
	b	Lchk_BB9_21
Lchk_BB9_21:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #48]
	subs	w8, w8, #8
	b.hs	Lchk_BB9_23
	b	Lchk_BB9_22
Lchk_BB9_22:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w9, [sp, #48]
	mov	w8, #64                         ; =0x40
	subs	w9, w8, w9, lsl #3
	mov	x8, #-1                         ; =0xffffffffffffffff
                                        ; kill: def $x9 killed $w9
	lsr	x9, x8, x9
	ldr	x8, [sp, #40]
	and	x8, x8, x9
	str	x8, [sp, #40]
	b	Lchk_BB9_23
Lchk_BB9_23:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #52]
	subs	w8, w8, #2
	b.ne	Lchk_BB9_25
	b	Lchk_BB9_24
Lchk_BB9_24:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x10, [x29, #-64]
	ldr	x8, [sp, #40]
	mov	x9, sp
	str	x10, [x9]
	str	x8, [x9, #8]
	adrp	x1, l_chk.str.22@PAGE
	add	x1, x1, l_chk.str.22@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_29
Lchk_BB9_25:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #52]
	subs	w8, w8, #3
	b.ne	Lchk_BB9_27
	b	Lchk_BB9_26
Lchk_BB9_26:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-64]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.23@PAGE
	add	x1, x1, l_chk.str.23@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_28
Lchk_BB9_27:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x10, [x29, #-64]
	ldr	x8, [sp, #40]
	mov	x9, sp
	str	x10, [x9]
	str	x8, [x9, #8]
	adrp	x1, l_chk.str.24@PAGE
	add	x1, x1, l_chk.str.24@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_28
Lchk_BB9_28:                                ;   in Loop: Header=BB9_16 Depth=1
	b	Lchk_BB9_29
Lchk_BB9_29:                                ;   in Loop: Header=BB9_16 Depth=1
	b	Lchk_BB9_31
Lchk_BB9_30:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-64]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.25@PAGE
	add	x1, x1, l_chk.str.25@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_31
Lchk_BB9_31:                                ;   in Loop: Header=BB9_16 Depth=1
	b	Lchk_BB9_49
Lchk_BB9_32:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	x8, [sp, #72]
	subs	x8, x8, #16, lsl #12            ; =65536
	b.hs	Lchk_BB9_35
	b	Lchk_BB9_33
Lchk_BB9_33:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #48]
	cbz	w8, Lchk_BB9_35
	b	Lchk_BB9_34
Lchk_BB9_34:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #48]
	subs	w8, w8, #8
	b.ls	Lchk_BB9_36
	b	Lchk_BB9_35
Lchk_BB9_35:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-64]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.26@PAGE
	add	x1, x1, l_chk.str.26@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_49
Lchk_BB9_36:                                ;   in Loop: Header=BB9_16 Depth=1
	ldur	x8, [x29, #-16]
	ldr	x9, [sp, #72]
	add	x8, x8, x9
	str	x8, [sp, #32]
	str	xzr, [sp, #24]
	str	wzr, [sp, #20]
	b	Lchk_BB9_37
Lchk_BB9_37:                                ;   Parent Loop BB9_16 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	ldr	w9, [sp, #20]
	ldr	w10, [sp, #48]
	mov	w8, #0                          ; =0x0
	subs	w9, w9, w10
	str	w8, [sp, #16]                   ; 4-byte Folded Spill
	b.hs	Lchk_BB9_39
	b	Lchk_BB9_38
Lchk_BB9_38:                                ;   in Loop: Header=BB9_37 Depth=2
	ldr	w8, [sp, #20]
	subs	w8, w8, #8
	cset	w8, lo
	str	w8, [sp, #16]                   ; 4-byte Folded Spill
	b	Lchk_BB9_39
Lchk_BB9_39:                                ;   in Loop: Header=BB9_37 Depth=2
	ldr	w8, [sp, #16]                   ; 4-byte Folded Reload
	tbz	w8, #0, Lchk_BB9_42
	b	Lchk_BB9_40
Lchk_BB9_40:                                ;   in Loop: Header=BB9_37 Depth=2
	ldr	x8, [sp, #32]
	ldr	w9, [sp, #20]
                                        ; kill: def $x9 killed $w9
	ldrb	w8, [x8, x9]
                                        ; kill: def $x8 killed $w8
	ldr	w10, [sp, #20]
	mov	w9, #8                          ; =0x8
	mul	w9, w9, w10
                                        ; kill: def $x9 killed $w9
	lsl	x9, x8, x9
	ldr	x8, [sp, #24]
	orr	x8, x8, x9
	str	x8, [sp, #24]
	b	Lchk_BB9_41
Lchk_BB9_41:                                ;   in Loop: Header=BB9_37 Depth=2
	ldr	w8, [sp, #20]
	add	w8, w8, #1
	str	w8, [sp, #20]
	b	Lchk_BB9_37
Lchk_BB9_42:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #52]
	subs	w8, w8, #2
	b.ne	Lchk_BB9_44
	b	Lchk_BB9_43
Lchk_BB9_43:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x10, [x29, #-64]
	ldr	x8, [sp, #24]
	mov	x9, sp
	str	x10, [x9]
	str	x8, [x9, #8]
	adrp	x1, l_chk.str.22@PAGE
	add	x1, x1, l_chk.str.22@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_48
Lchk_BB9_44:                                ;   in Loop: Header=BB9_16 Depth=1
	ldr	w8, [sp, #52]
	subs	w8, w8, #3
	b.ne	Lchk_BB9_46
	b	Lchk_BB9_45
Lchk_BB9_45:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x8, [x29, #-64]
	mov	x9, sp
	str	x8, [x9]
	adrp	x1, l_chk.str.23@PAGE
	add	x1, x1, l_chk.str.23@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_47
Lchk_BB9_46:                                ;   in Loop: Header=BB9_16 Depth=1
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	ldur	x10, [x29, #-64]
	ldr	x8, [sp, #24]
	mov	x9, sp
	str	x10, [x9]
	str	x8, [x9, #8]
	adrp	x1, l_chk.str.24@PAGE
	add	x1, x1, l_chk.str.24@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_47
Lchk_BB9_47:                                ;   in Loop: Header=BB9_16 Depth=1
	b	Lchk_BB9_48
Lchk_BB9_48:                                ;   in Loop: Header=BB9_16 Depth=1
	b	Lchk_BB9_49
Lchk_BB9_49:                                ;   in Loop: Header=BB9_16 Depth=1
	ldur	x8, [x29, #-64]
	add	x8, x8, #1
	stur	x8, [x29, #-64]
	b	Lchk_BB9_16
Lchk_BB9_50:
	adrp	x8, ___stderrp@GOTPAGE
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
	ldr	x0, [x8]
	adrp	x1, l_chk.str.27@PAGE
	add	x1, x1, l_chk.str.27@PAGEOFF
	bl	_fprintf
	b	Lchk_BB9_52
Lchk_BB9_51:                                ;   in Loop: Header=BB9_6 Depth=1
	ldur	x8, [x29, #-40]
	add	x8, x8, #1
	stur	x8, [x29, #-40]
	ldur	x8, [x29, #-32]
	add	x8, x8, #40
	stur	x8, [x29, #-32]
	b	Lchk_BB9_6
Lchk_BB9_52:
	ldp	x29, x30, [sp, #144]            ; 16-byte Folded Reload
	add	sp, sp, #160
	ret
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function __xt_ms_applySaves
___xt_ms_applySaves:                    ; @__xt_ms_applySaves
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #96
	.cfi_def_cfa_offset 96
	str	x0, [sp, #88]
	str	x1, [sp, #80]
	ldr	x8, [sp, #80]
	cbnz	x8, Lchk_BB10_2
	b	Lchk_BB10_1
Lchk_BB10_1:
	b	Lchk_BB10_27
Lchk_BB10_2:
	adrp	x8, ___xt_ms_fns@PAGE
	ldr	x8, [x8, ___xt_ms_fns@PAGEOFF]
	str	x8, [sp, #72]
	ldr	x8, [sp, #72]
	cbz	x8, Lchk_BB10_4
	b	Lchk_BB10_3
Lchk_BB10_3:
	ldr	x8, [sp, #72]
	mov	x9, #16960                      ; =0x4240
	movk	x9, #15, lsl #16
	subs	x8, x8, x9
	b.ls	Lchk_BB10_5
	b	Lchk_BB10_4
Lchk_BB10_4:
	b	Lchk_BB10_27
Lchk_BB10_5:
	adrp	x8, ___xt_ms_fns@PAGE
	add	x8, x8, ___xt_ms_fns@PAGEOFF
	add	x8, x8, #8
	str	x8, [sp, #64]
	str	xzr, [sp, #56]
	b	Lchk_BB10_6
Lchk_BB10_6:                                ; =>This Inner Loop Header: Depth=1
	ldr	x8, [sp, #56]
	ldr	x9, [sp, #72]
	subs	x8, x8, x9
	b.hs	Lchk_BB10_27
	b	Lchk_BB10_7
Lchk_BB10_7:                                ;   in Loop: Header=BB10_6 Depth=1
	ldr	x8, [sp, #64]
	ldr	x8, [x8]
	ldr	x9, [sp, #88]
	subs	x8, x8, x9
	b.eq	Lchk_BB10_9
	b	Lchk_BB10_8
Lchk_BB10_8:                                ;   in Loop: Header=BB10_6 Depth=1
	b	Lchk_BB10_26
Lchk_BB10_9:
	ldr	x8, [sp, #64]
	ldr	x8, [x8, #24]
	str	x8, [sp, #48]
	ldr	x8, [sp, #64]
	ldr	x8, [x8, #32]
	str	x8, [sp, #40]
	ldr	x8, [sp, #40]
	cbz	x8, Lchk_BB10_11
	b	Lchk_BB10_10
Lchk_BB10_10:
	ldr	x8, [sp, #48]
	subs	x8, x8, #16, lsl #12            ; =65536
	b.lo	Lchk_BB10_12
	b	Lchk_BB10_11
Lchk_BB10_11:
	b	Lchk_BB10_27
Lchk_BB10_12:
	str	xzr, [sp, #32]
	b	Lchk_BB10_13
Lchk_BB10_13:                               ; =>This Loop Header: Depth=1
                                        ;     Child Loop BB10_20 Depth 2
	ldr	x8, [sp, #40]
	ldr	x9, [sp, #32]
	ldr	x8, [x8, x9, lsl #3]
	mov	w9, #0                          ; =0x0
	str	w9, [sp]                        ; 4-byte Folded Spill
	tbnz	x8, #63, Lchk_BB10_15
	b	Lchk_BB10_14
Lchk_BB10_14:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	x8, [sp, #32]
	subs	x8, x8, #32
	cset	w8, lo
	str	w8, [sp]                        ; 4-byte Folded Spill
	b	Lchk_BB10_15
Lchk_BB10_15:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	w8, [sp]                        ; 4-byte Folded Reload
	tbz	w8, #0, Lchk_BB10_25
	b	Lchk_BB10_16
Lchk_BB10_16:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	x8, [sp, #40]
	ldr	x9, [sp, #32]
	ldr	x8, [x8, x9, lsl #3]
	str	x8, [sp, #24]
	ldr	x8, [sp, #24]
	tbnz	x8, #63, Lchk_BB10_18
	b	Lchk_BB10_17
Lchk_BB10_17:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	x8, [sp, #24]
	subs	x8, x8, #32
	b.lt	Lchk_BB10_19
	b	Lchk_BB10_18
Lchk_BB10_18:                               ;   in Loop: Header=BB10_13 Depth=1
	b	Lchk_BB10_24
Lchk_BB10_19:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	x8, [sp, #80]
	ldr	x9, [sp, #48]
	add	x8, x8, x9
	ldr	x9, [sp, #32]
	add	x8, x8, x9, lsl #3
	str	x8, [sp, #16]
	str	xzr, [sp, #8]
	str	wzr, [sp, #4]
	b	Lchk_BB10_20
Lchk_BB10_20:                               ;   Parent Loop BB10_13 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	ldr	w8, [sp, #4]
	subs	w8, w8, #8
	b.hs	Lchk_BB10_23
	b	Lchk_BB10_21
Lchk_BB10_21:                               ;   in Loop: Header=BB10_20 Depth=2
	ldr	x8, [sp, #16]
	ldr	w9, [sp, #4]
                                        ; kill: def $x9 killed $w9
	ldrb	w8, [x8, x9]
                                        ; kill: def $x8 killed $w8
	ldr	w10, [sp, #4]
	mov	w9, #8                          ; =0x8
	mul	w9, w9, w10
                                        ; kill: def $x9 killed $w9
	lsl	x9, x8, x9
	ldr	x8, [sp, #8]
	orr	x8, x8, x9
	str	x8, [sp, #8]
	b	Lchk_BB10_22
Lchk_BB10_22:                               ;   in Loop: Header=BB10_20 Depth=2
	ldr	w8, [sp, #4]
	add	w8, w8, #1
	str	w8, [sp, #4]
	b	Lchk_BB10_20
Lchk_BB10_23:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	x8, [sp, #8]
	ldr	x10, [sp, #24]
	adrp	x9, ___xt_ms_reg@PAGE
	add	x9, x9, ___xt_ms_reg@PAGEOFF
	str	x8, [x9, x10, lsl #3]
	ldr	x9, [sp, #24]
	adrp	x8, ___xt_ms_regKnown@PAGE
	add	x8, x8, ___xt_ms_regKnown@PAGEOFF
	add	x9, x8, x9
	mov	w8, #1                          ; =0x1
	strb	w8, [x9]
	b	Lchk_BB10_24
Lchk_BB10_24:                               ;   in Loop: Header=BB10_13 Depth=1
	ldr	x8, [sp, #32]
	add	x8, x8, #1
	str	x8, [sp, #32]
	b	Lchk_BB10_13
Lchk_BB10_25:
	b	Lchk_BB10_27
Lchk_BB10_26:                               ;   in Loop: Header=BB10_6 Depth=1
	ldr	x8, [sp, #56]
	add	x8, x8, #1
	str	x8, [sp, #56]
	ldr	x8, [sp, #64]
	add	x8, x8, #40
	str	x8, [sp, #64]
	b	Lchk_BB10_6
Lchk_BB10_27:
	add	sp, sp, #96
	ret
	.cfi_endproc
                                        ; -- End function
	.section	__TEXT,__cstring,cstring_literals
l_chk.str:                                 ; @.str
	.asciz	"\n=== xcc: out-of-bounds access ===\n"

l_chk.str.1:                               ; @.str.1
	.asciz	"  at %s\n"

l_chk.str.2:                               ; @.str.2
	.asciz	"  array: index %lu, but it holds %lu element%s\n"

l_chk.str.3:                               ; @.str.3
	.space	1

l_chk.str.4:                               ; @.str.4
	.asciz	"s"

l_chk.str.5:                               ; @.str.5
	.asciz	"  %s: index %lu of %lu-byte elements ends at byte %lu, but the allocation holds %lu bytes (%lu element%s of %lu byte%s)\n"

l_chk.str.6:                               ; @.str.6
	.asciz	"array"

l_chk.str.7:                               ; @.str.7
	.asciz	"  %s: index %lu, but the allocation holds %lu element%s of %lu byte%s\n"

l_chk.str.8:                               ; @.str.8
	.asciz	"  %p is not a heap allocation (no header) \342\200\224 its extent is unknown, so only the access was checked\n"

l_chk.str.9:                               ; @.str.9
	.asciz	"  [c] continue (the offending access is SUPPRESSED, not performed), any other key aborts: "

l_chk.str.10:                              ; @.str.10
	.asciz	"  continuing\n"

l_chk.str.11:                              ; @.str.11
	.asciz	"  aborting\n"

.zerofill __DATA,__bss,___xt_ms_reg,256,3 ; @__xt_ms_reg
.zerofill __DATA,__bss,___xt_ms_regKnown,32,0 ; @__xt_ms_regKnown
l_chk.str.12:                              ; @.str.12
	.asciz	"\n=== xcc: a pointer cast to a class is not an object ===\n"

l_chk.str.13:                              ; @.str.13
	.asciz	"  %p has no object header\n"

l_chk.str.14:                              ; @.str.14
	.asciz	"  stack:\n"

l_chk.str.15:                              ; @.str.15
	.asciz	"    #%-2d %s +%lu\n"

l_chk.str.16:                              ; @.str.16
	.asciz	"    #%-2d %p\n"

l_chk.str.17:                              ; @.str.17
	.asciz	"__LINKEDIT"

l_chk.str.18:                              ; @.str.18
	.asciz	"__text"

l_chk.str.19:                              ; @.str.19
	.asciz	"__TEXT"

l_chk.str.20:                              ; @.str.20
	.asciz	"         args: <map unreadable>\n"

l_chk.str.21:                              ; @.str.21
	.asciz	"         args:"

l_chk.str.22:                              ; @.str.22
	.asciz	" arg%lu=%p"

l_chk.str.23:                              ; @.str.23
	.asciz	" arg%lu=<float>"

l_chk.str.24:                              ; @.str.24
	.asciz	" arg%lu=%llu"

l_chk.str.25:                              ; @.str.25
	.asciz	" arg%lu=<in a register, not recovered>"

l_chk.str.26:                              ; @.str.26
	.asciz	" arg%lu=<unavailable>"

l_chk.str.27:                              ; @.str.27
	.asciz	"\n"

.subsections_via_symbols
