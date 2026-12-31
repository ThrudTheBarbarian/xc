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

// rt-macos.s — the self-hosted arm64/macOS runtime (ARC/heap/weak + print + math
// + threads). GENERATED from src/xtc/support-src/rt.c by tools/regen-runtimes.py
// (macos; the recipe: clang -S -O1 -fno-stack-protector -fomit-frame-pointer -arch arm64)
// then checked in. clang never touches a USER compile — this .s is assembled by
// XAArm64Assembler like any other, so the toolchain stays self-hosted. Regenerate
// from src/xtc/support-src/rt.c if the object layout / runtime contract changes.
// Provides: _xtc_alloc, _xtc_new_<prim>, _xtc_dealloc, _xtc_weak_*, _putc,
// _xtc_pf/pd/pfp/pdp, _xm_* (libm wrappers), _xt_getenv, _xt_mkdir, and the _xt_thread/mutex/cond/sem/
// atomic/tls primitives (from support/arm64/runtime/xt-threads.c, which the
// clang-path libxt.c includes too). Object header = 40 bytes, magic 0x58544F42
// at base, refcount u32 at obj-4, weak head at obj-12.
// regenerated with: Apple clang version 17.0.0 (clang-1700.3.19.1)
	.section	__TEXT,__text,regular,pure_instructions
	.build_version macos, 15, 0	sdk_version 26, 0
	.globl	__xtc_alloc                     ; -- Begin function _xtc_alloc
	.p2align	2
__xtc_alloc:                            ; @_xtc_alloc
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #64
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 64
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x21, x2
	mov	x20, x1
	mov	x19, x0
	cbz	x1, LBB0_2
; %bb.1:
	mov	x8, #-1048577                   ; =0xffffffffffefffff
	udiv	x8, x8, x20
	cmp	x8, x19
	b.lo	LBB0_5
LBB0_2:
	mul	x8, x20, x19
	mov	w9, #16                         ; =0x10
	cmp	x8, #16
	csel	x8, x8, x9, hi
	add	x1, x8, #40
	mov	w0, #1                          ; =0x1
	bl	_calloc
	cbz	x0, LBB0_4
; %bb.3:
	mov	x8, x0
	mov	x9, #20290                      ; =0x4f42
	movk	x9, #22612, lsl #16
	movk	x9, #1, lsl #32
	str	x9, [x0, #32]
	stp	x20, x19, [x0], #40
	stp	x21, xzr, [x8, #16]
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #64
	ret
LBB0_4:
Lloh0:
	adrp	x8, ___stderrp@GOTPAGE
Lloh1:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh2:
	ldr	x0, [x8]
	stp	x19, x20, [sp]
Lloh3:
	adrp	x1, l_.str@PAGE
Lloh4:
	add	x1, x1, l_.str@PAGEOFF
	bl	_fprintf
	bl	_abort
LBB0_5:
Lloh5:
	adrp	x8, ___stderrp@GOTPAGE
Lloh6:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh7:
	ldr	x0, [x8]
	stp	x19, x20, [sp]
Lloh8:
	adrp	x1, l_.str.21@PAGE
Lloh9:
	add	x1, x1, l_.str.21@PAGEOFF
	bl	_fprintf
	bl	_abort
	.loh AdrpAdd	Lloh3, Lloh4
	.loh AdrpLdrGotLdr	Lloh0, Lloh1, Lloh2
	.loh AdrpAdd	Lloh8, Lloh9
	.loh AdrpLdrGotLdr	Lloh5, Lloh6, Lloh7
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_dealloc_get               ; -- Begin function _xtc_dealloc_get
	.p2align	2
__xtc_dealloc_get:                      ; @_xtc_dealloc_get
	.cfi_startproc
; %bb.0:
	ldur	x0, [x0, #-24]
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_dealloc_set               ; -- Begin function _xtc_dealloc_set
	.p2align	2
__xtc_dealloc_set:                      ; @_xtc_dealloc_set
	.cfi_startproc
; %bb.0:
	stur	x1, [x0, #-24]
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_alloc_usable              ; -- Begin function _xtc_alloc_usable
	.p2align	2
__xtc_alloc_usable:                     ; @_xtc_alloc_usable
	.cfi_startproc
; %bb.0:
	ldp	x9, x8, [x0, #-40]
	mul	x0, x9, x8
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_alloc_object              ; -- Begin function _xtc_alloc_object
	.p2align	2
__xtc_alloc_object:                     ; @_xtc_alloc_object
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	cmn	x0, #256, lsl #12               ; =1048576
	b.hs	LBB4_3
; %bb.1:
	add	x1, x19, #8
	mov	w0, #1                          ; =0x1
	bl	_calloc
	cbz	x0, LBB4_4
; %bb.2:
	mov	x8, #20302                      ; =0x4f4e
	movk	x8, #22612, lsl #16
	movk	x8, #1, lsl #32
	str	x8, [x0], #8
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
LBB4_3:
	mov	x0, x19
	bl	__xtc_alloc_object.cold.2
LBB4_4:
	mov	x0, x19
	bl	__xtc_alloc_object.cold.1
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_u8                    ; -- Begin function _xtc_new_u8
	.p2align	2
__xtc_new_u8:                           ; @_xtc_new_u8
	.cfi_startproc
; %bb.0:
	mov	w1, #1                          ; =0x1
	cmp	x0, #16, lsl #12                ; =65536
	b.lo	LBB5_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB5_2:
	cmp	x0, #1024
	b.lo	LBB5_4
; %bb.3:
	b	__xtc_alloc_line
LBB5_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_alloc_aligned             ; -- Begin function _xtc_alloc_aligned
	.p2align	2
__xtc_alloc_aligned:                    ; @_xtc_alloc_aligned
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #112
	stp	x28, x27, [sp, #16]             ; 16-byte Folded Spill
	stp	x26, x25, [sp, #32]             ; 16-byte Folded Spill
	stp	x24, x23, [sp, #48]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #80]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #96]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 112
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	.cfi_offset w25, -72
	.cfi_offset w26, -80
	.cfi_offset w27, -88
	.cfi_offset w28, -96
	mov	x22, x2
	mov	x20, x1
	mov	x21, x0
	cbz	x1, LBB6_2
; %bb.1:
	mov	x8, #-1048577                   ; =0xffffffffffefffff
	udiv	x8, x8, x20
	cmp	x8, x21
	b.lo	LBB6_28
LBB6_2:
	mul	x23, x20, x21
	mov	w8, #16                         ; =0x10
	cmp	x23, #16
	csel	x8, x23, x8, hi
	mov	w9, #16383                      ; =0x3fff
	add	x8, x8, x9
	and	x8, x8, #0xffffffffffffc000
	mov	w9, #16432                      ; =0x4030
	add	x1, x8, x9
	mov	w0, #1                          ; =0x1
	bl	_calloc
	cbz	x0, LBB6_27
; %bb.3:
	mov	w8, #16431                      ; =0x402f
	add	x28, x0, x8
	and	x19, x28, #0xffffffffffffc000
	mov	x8, #20291                      ; =0x4f43
	movk	x8, #22612, lsl #16
	movk	x8, #1, lsl #32
	stp	x21, x22, [x19, #-32]
	stp	xzr, x8, [x19, #-16]
	stp	x0, x20, [x19, #-48]
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB6_5
; %bb.4:
Lloh10:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh11:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB6_5:
	adrp	x25, _xt_simd_n@PAGE
	ldr	x26, [x25, _xt_simd_n@PAGEOFF]
	adrp	x24, _xt_simd_cap@PAGE
	ldr	x8, [x24, _xt_simd_cap@PAGEOFF]
	adrp	x17, _xt_simd_tab@PAGE
	adrp	x21, _xt_simd_flag@PAGE
	cmp	x26, x8
	b.ne	LBB6_17
; %bb.6:
	lsl	x9, x8, #1
	mov	w10, #64                        ; =0x40
	cmp	x8, #0
	csel	x20, x10, x9, eq
	lsl	x0, x20, #1
	mov	w1, #8                          ; =0x8
	bl	_calloc
	mov	x21, x0
	mov	x0, x20
	mov	w1, #1                          ; =0x1
	bl	_calloc
	mov	x22, x0
	cmp	x21, #0
	ccmp	x0, #0, #4, ne
	cset	w27, ne
	b.eq	LBB6_14
; %bb.7:
	lsl	x8, x26, #1
	adrp	x12, _xt_simd_tab@PAGE
	cbz	x8, LBB6_10
; %bb.8:
	ldr	x9, [x12, _xt_simd_tab@PAGEOFF]
	mov	x10, x21
LBB6_9:                                 ; =>This Inner Loop Header: Depth=1
	ldr	x11, [x9], #8
	str	x11, [x10], #8
	subs	x8, x8, #1
	b.ne	LBB6_9
LBB6_10:
	cbz	x26, LBB6_13
; %bb.11:
Lloh12:
	adrp	x8, _xt_simd_flag@PAGE
Lloh13:
	ldr	x8, [x8, _xt_simd_flag@PAGEOFF]
	mov	x9, x22
LBB6_12:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w10, [x8], #1
	strb	w10, [x9], #1
	subs	x26, x26, #1
	b.ne	LBB6_12
LBB6_13:
	ldr	x0, [x12, _xt_simd_tab@PAGEOFF]
	bl	_free
	adrp	x26, _xt_simd_flag@PAGE
	ldr	x0, [x26, _xt_simd_flag@PAGEOFF]
	bl	_free
	adrp	x17, _xt_simd_tab@PAGE
	str	x21, [x17, _xt_simd_tab@PAGEOFF]
	mov	x21, x26
	str	x22, [x26, _xt_simd_flag@PAGEOFF]
	str	x20, [x24, _xt_simd_cap@PAGEOFF]
	adrp	x20, __xt_threads_active@PAGE
	b	LBB6_16
LBB6_14:
	mov	x0, x21
	bl	_free
	mov	x0, x22
	bl	_free
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	adrp	x21, _xt_simd_flag@PAGE
	adrp	x17, _xt_simd_tab@PAGE
	cbz	w8, LBB6_16
; %bb.15:
Lloh14:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh15:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
	adrp	x17, _xt_simd_tab@PAGE
LBB6_16:
	cbz	w27, LBB6_26
LBB6_17:
	ldr	x8, [x25, _xt_simd_n@PAGEOFF]
	cbz	x8, LBB6_21
; %bb.18:
	mov	x9, #0                          ; =0x0
	ldr	x10, [x17, _xt_simd_tab@PAGEOFF]
	and	x11, x28, #0xffffffffffc000
	mov	x12, x8
LBB6_19:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x10, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	LBB6_19
; %bb.20:
	cmp	x8, x9
	b.hi	LBB6_22
	b	LBB6_24
LBB6_21:
	mov	x9, #0                          ; =0x0
	cmp	x8, x9
	b.ls	LBB6_24
LBB6_22:
	ldr	x11, [x17, _xt_simd_tab@PAGEOFF]
	ldr	x12, [x21, _xt_simd_flag@PAGEOFF]
	sub	x10, x8, #1
	add	x13, x12, x8
	add	x14, x11, x8, lsl #4
	mov	x11, x14
	mov	x12, x13
LBB6_23:                                ; =>This Inner Loop Header: Depth=1
	ldr	x15, [x11, #-16]!
	ldur	x16, [x14, #-8]
	stp	x15, x16, [x14]
	ldrb	w14, [x12, #-1]!
	strb	w14, [x13]
	sub	x15, x10, #1
	mov	x14, x11
	mov	x13, x12
	cmp	x10, x9
	mov	x10, x15
	b.hi	LBB6_23
LBB6_24:
	ldr	x10, [x17, _xt_simd_tab@PAGEOFF]
	add	x10, x10, x9, lsl #4
	add	x11, x19, x23
	stp	x19, x11, [x10]
	ldr	x10, [x21, _xt_simd_flag@PAGEOFF]
	strb	wzr, [x10, x9]
	add	x8, x8, #1
	str	x8, [x25, _xt_simd_n@PAGEOFF]
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB6_26
; %bb.25:
Lloh16:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh17:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB6_26:
	mov	x0, x19
	ldp	x29, x30, [sp, #96]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #80]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #112
	ret
LBB6_27:
Lloh18:
	adrp	x8, ___stderrp@GOTPAGE
Lloh19:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh20:
	ldr	x0, [x8]
	stp	x21, x20, [sp]
Lloh21:
	adrp	x1, l_.str@PAGE
Lloh22:
	add	x1, x1, l_.str@PAGEOFF
	bl	_fprintf
	bl	_abort
LBB6_28:
Lloh23:
	adrp	x8, ___stderrp@GOTPAGE
Lloh24:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh25:
	ldr	x0, [x8]
	stp	x21, x20, [sp]
Lloh26:
	adrp	x1, l_.str.21@PAGE
Lloh27:
	add	x1, x1, l_.str.21@PAGEOFF
	bl	_fprintf
	bl	_abort
	.loh AdrpAdd	Lloh10, Lloh11
	.loh AdrpLdr	Lloh12, Lloh13
	.loh AdrpAdd	Lloh14, Lloh15
	.loh AdrpAdd	Lloh16, Lloh17
	.loh AdrpAdd	Lloh21, Lloh22
	.loh AdrpLdrGotLdr	Lloh18, Lloh19, Lloh20
	.loh AdrpAdd	Lloh26, Lloh27
	.loh AdrpLdrGotLdr	Lloh23, Lloh24, Lloh25
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_alloc_line                ; -- Begin function _xtc_alloc_line
	.p2align	2
__xtc_alloc_line:                       ; @_xtc_alloc_line
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #48
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x1
	mov	x20, x0
	cbz	x1, LBB7_2
; %bb.1:
	mov	x8, #-1048577                   ; =0xffffffffffefffff
	udiv	x8, x8, x19
	cmp	x8, x20
	b.lo	LBB7_5
LBB7_2:
	mov	x8, #112                        ; =0x70
	madd	x1, x19, x20, x8
	mov	w0, #1                          ; =0x1
	bl	_calloc
	cbz	x0, LBB7_4
; %bb.3:
	add	x8, x0, #111
	and	x8, x8, #0xffffffffffffffc0
	mov	x9, #20291                      ; =0x4f43
	movk	x9, #22612, lsl #16
	movk	x9, #1, lsl #32
	stp	xzr, x9, [x8, #-16]
	stp	x20, xzr, [x8, #-32]
	stp	x0, x19, [x8, #-48]
	mov	x0, x8
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #48
	ret
LBB7_4:
Lloh28:
	adrp	x8, ___stderrp@GOTPAGE
Lloh29:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh30:
	ldr	x0, [x8]
	stp	x20, x19, [sp]
Lloh31:
	adrp	x1, l_.str@PAGE
Lloh32:
	add	x1, x1, l_.str@PAGEOFF
	bl	_fprintf
	bl	_abort
LBB7_5:
Lloh33:
	adrp	x8, ___stderrp@GOTPAGE
Lloh34:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh35:
	ldr	x0, [x8]
	stp	x20, x19, [sp]
Lloh36:
	adrp	x1, l_.str.21@PAGE
Lloh37:
	add	x1, x1, l_.str.21@PAGEOFF
	bl	_fprintf
	bl	_abort
	.loh AdrpAdd	Lloh31, Lloh32
	.loh AdrpLdrGotLdr	Lloh28, Lloh29, Lloh30
	.loh AdrpAdd	Lloh36, Lloh37
	.loh AdrpLdrGotLdr	Lloh33, Lloh34, Lloh35
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_i8                    ; -- Begin function _xtc_new_i8
	.p2align	2
__xtc_new_i8:                           ; @_xtc_new_i8
	.cfi_startproc
; %bb.0:
	mov	w1, #1                          ; =0x1
	cmp	x0, #16, lsl #12                ; =65536
	b.lo	LBB8_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB8_2:
	cmp	x0, #1024
	b.lo	LBB8_4
; %bb.3:
	b	__xtc_alloc_line
LBB8_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_u16                   ; -- Begin function _xtc_new_u16
	.p2align	2
__xtc_new_u16:                          ; @_xtc_new_u16
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #1
	mov	w1, #2                          ; =0x2
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB9_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB9_2:
	cmp	x8, #1024
	b.lo	LBB9_4
; %bb.3:
	b	__xtc_alloc_line
LBB9_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_i16                   ; -- Begin function _xtc_new_i16
	.p2align	2
__xtc_new_i16:                          ; @_xtc_new_i16
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #1
	mov	w1, #2                          ; =0x2
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB10_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB10_2:
	cmp	x8, #1024
	b.lo	LBB10_4
; %bb.3:
	b	__xtc_alloc_line
LBB10_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_u32                   ; -- Begin function _xtc_new_u32
	.p2align	2
__xtc_new_u32:                          ; @_xtc_new_u32
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #2
	mov	w1, #4                          ; =0x4
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB11_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB11_2:
	cmp	x8, #1024
	b.lo	LBB11_4
; %bb.3:
	b	__xtc_alloc_line
LBB11_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_i32                   ; -- Begin function _xtc_new_i32
	.p2align	2
__xtc_new_i32:                          ; @_xtc_new_i32
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #2
	mov	w1, #4                          ; =0x4
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB12_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB12_2:
	cmp	x8, #1024
	b.lo	LBB12_4
; %bb.3:
	b	__xtc_alloc_line
LBB12_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_u64                   ; -- Begin function _xtc_new_u64
	.p2align	2
__xtc_new_u64:                          ; @_xtc_new_u64
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #3
	mov	w1, #8                          ; =0x8
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB13_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB13_2:
	cmp	x8, #1024
	b.lo	LBB13_4
; %bb.3:
	b	__xtc_alloc_line
LBB13_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_i64                   ; -- Begin function _xtc_new_i64
	.p2align	2
__xtc_new_i64:                          ; @_xtc_new_i64
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #3
	mov	w1, #8                          ; =0x8
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB14_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB14_2:
	cmp	x8, #1024
	b.lo	LBB14_4
; %bb.3:
	b	__xtc_alloc_line
LBB14_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_pointer               ; -- Begin function _xtc_new_pointer
	.p2align	2
__xtc_new_pointer:                      ; @_xtc_new_pointer
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_bool                  ; -- Begin function _xtc_new_bool
	.p2align	2
__xtc_new_bool:                         ; @_xtc_new_bool
	.cfi_startproc
; %bb.0:
	mov	w1, #1                          ; =0x1
	cmp	x0, #16, lsl #12                ; =65536
	b.lo	LBB16_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB16_2:
	cmp	x0, #1024
	b.lo	LBB16_4
; %bb.3:
	b	__xtc_alloc_line
LBB16_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_float                 ; -- Begin function _xtc_new_float
	.p2align	2
__xtc_new_float:                        ; @_xtc_new_float
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #2
	mov	w1, #4                          ; =0x4
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB17_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB17_2:
	cmp	x8, #1024
	b.lo	LBB17_4
; %bb.3:
	b	__xtc_alloc_line
LBB17_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_double                ; -- Begin function _xtc_new_double
	.p2align	2
__xtc_new_double:                       ; @_xtc_new_double
	.cfi_startproc
; %bb.0:
	lsl	x8, x0, #3
	mov	w1, #8                          ; =0x8
	cmp	x8, #16, lsl #12                ; =65536
	b.lo	LBB18_2
; %bb.1:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
LBB18_2:
	cmp	x8, #1024
	b.lo	LBB18_4
; %bb.3:
	b	__xtc_alloc_line
LBB18_4:
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_string                ; -- Begin function _xtc_new_string
	.p2align	2
__xtc_new_string:                       ; @_xtc_new_string
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_register             ; -- Begin function _xtc_simd_register
	.p2align	2
__xtc_simd_register:                    ; @_xtc_simd_register
	.cfi_startproc
; %bb.0:
	stp	x28, x27, [sp, #-96]!           ; 16-byte Folded Spill
	stp	x26, x25, [sp, #16]             ; 16-byte Folded Spill
	stp	x24, x23, [sp, #32]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #80]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 96
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	.cfi_offset w25, -72
	.cfi_offset w26, -80
	.cfi_offset w27, -88
	.cfi_offset w28, -96
	cbz	x0, LBB20_26
; %bb.1:
	mov	x20, x1
	cbz	x1, LBB20_26
; %bb.2:
	mov	x19, x0
	orr	w8, w19, w20
	and	x8, x8, #0xfff
	cbnz	x8, LBB20_26
; %bb.3:
	adrp	x21, __xt_threads_active@PAGE
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB20_5
; %bb.4:
Lloh38:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh39:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB20_5:
	adrp	x25, _xt_simd_n@PAGE
	ldr	x24, [x25, _xt_simd_n@PAGEOFF]
	adrp	x28, _xt_simd_cap@PAGE
	ldr	x8, [x28, _xt_simd_cap@PAGEOFF]
	adrp	x27, _xt_simd_tab@PAGE
	adrp	x22, _xt_simd_flag@PAGE
	cmp	x24, x8
	b.ne	LBB20_17
; %bb.6:
	lsl	x9, x8, #1
	mov	w10, #64                        ; =0x40
	cmp	x8, #0
	csel	x21, x10, x9, eq
	lsl	x0, x21, #1
	mov	w1, #8                          ; =0x8
	bl	_calloc
	mov	x22, x0
	mov	x0, x21
	mov	w1, #1                          ; =0x1
	bl	_calloc
	mov	x23, x0
	cmp	x22, #0
	ccmp	x0, #0, #4, ne
	cset	w26, ne
	b.eq	LBB20_14
; %bb.7:
	lsl	x8, x24, #1
	cbz	x8, LBB20_10
; %bb.8:
	ldr	x9, [x27, _xt_simd_tab@PAGEOFF]
	mov	x10, x22
LBB20_9:                                ; =>This Inner Loop Header: Depth=1
	ldr	x11, [x9], #8
	str	x11, [x10], #8
	subs	x8, x8, #1
	b.ne	LBB20_9
LBB20_10:
	cbz	x24, LBB20_13
; %bb.11:
Lloh40:
	adrp	x8, _xt_simd_flag@PAGE
Lloh41:
	ldr	x8, [x8, _xt_simd_flag@PAGEOFF]
	mov	x9, x23
LBB20_12:                               ; =>This Inner Loop Header: Depth=1
	ldrb	w10, [x8], #1
	strb	w10, [x9], #1
	subs	x24, x24, #1
	b.ne	LBB20_12
LBB20_13:
	ldr	x0, [x27, _xt_simd_tab@PAGEOFF]
	bl	_free
	adrp	x24, _xt_simd_flag@PAGE
	ldr	x0, [x24, _xt_simd_flag@PAGEOFF]
	bl	_free
	str	x22, [x27, _xt_simd_tab@PAGEOFF]
	mov	x22, x24
	str	x23, [x24, _xt_simd_flag@PAGEOFF]
	str	x21, [x28, _xt_simd_cap@PAGEOFF]
	adrp	x21, __xt_threads_active@PAGE
	b	LBB20_16
LBB20_14:
	mov	x0, x22
	bl	_free
	mov	x0, x23
	bl	_free
	adrp	x21, __xt_threads_active@PAGE
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	adrp	x22, _xt_simd_flag@PAGE
	cbz	w8, LBB20_16
; %bb.15:
Lloh42:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh43:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB20_16:
	cbz	w26, LBB20_26
LBB20_17:
	ldr	x8, [x25, _xt_simd_n@PAGEOFF]
	cbz	x8, LBB20_21
; %bb.18:
	mov	x9, #0                          ; =0x0
	ldr	x10, [x27, _xt_simd_tab@PAGEOFF]
	and	x11, x19, #0xffffffffffffff
	mov	x12, x8
LBB20_19:                               ; =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x10, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	LBB20_19
; %bb.20:
	cmp	x8, x9
	b.hi	LBB20_22
	b	LBB20_24
LBB20_21:
	mov	x9, #0                          ; =0x0
	cmp	x8, x9
	b.ls	LBB20_24
LBB20_22:
	ldr	x11, [x27, _xt_simd_tab@PAGEOFF]
	ldr	x12, [x22, _xt_simd_flag@PAGEOFF]
	sub	x10, x8, #1
	add	x13, x12, x8
	add	x14, x11, x8, lsl #4
	mov	x11, x14
	mov	x12, x13
LBB20_23:                               ; =>This Inner Loop Header: Depth=1
	ldr	x15, [x11, #-16]!
	ldur	x16, [x14, #-8]
	stp	x15, x16, [x14]
	ldrb	w14, [x12, #-1]!
	strb	w14, [x13]
	sub	x15, x10, #1
	mov	x14, x11
	mov	x13, x12
	cmp	x10, x9
	mov	x10, x15
	b.hi	LBB20_23
LBB20_24:
	ldr	x10, [x27, _xt_simd_tab@PAGEOFF]
	add	x10, x10, x9, lsl #4
	add	x11, x19, x20
	stp	x19, x11, [x10]
	ldr	x10, [x22, _xt_simd_flag@PAGEOFF]
	strb	wzr, [x10, x9]
	add	x8, x8, #1
	str	x8, [x25, _xt_simd_n@PAGEOFF]
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB20_26
; %bb.25:
Lloh44:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh45:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp], #96             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB20_26:
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp], #96             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh38, Lloh39
	.loh AdrpLdr	Lloh40, Lloh41
	.loh AdrpAdd	Lloh42, Lloh43
	.loh AdrpAdd	Lloh44, Lloh45
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_base                 ; -- Begin function _xtc_simd_base
	.p2align	2
__xtc_simd_base:                        ; @_xtc_simd_base
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB21_2
; %bb.1:
Lloh46:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh47:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB21_2:
Lloh48:
	adrp	x8, _xt_simd_n@PAGE
Lloh49:
	ldr	x10, [x8, _xt_simd_n@PAGEOFF]
Lloh50:
	adrp	x8, _xt_simd_tab@PAGE
	mov	x9, #0                          ; =0x0
	cbz	x10, LBB21_5
; %bb.3:
	ldr	x11, [x8, _xt_simd_tab@PAGEOFF]
	and	x12, x19, #0xffffffffffffff
LBB21_4:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x11, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	LBB21_4
LBB21_5:
	cbz	x9, LBB21_8
; %bb.6:
	ldr	x8, [x8, _xt_simd_tab@PAGEOFF]
	add	x8, x8, x9, lsl #4
	ldur	x9, [x8, #-8]
	cmp	x9, x19
	b.ls	LBB21_8
; %bb.7:
	ldur	x19, [x8, #-16]
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbnz	w8, LBB21_9
	b	LBB21_10
LBB21_8:
	mov	x19, #0                         ; =0x0
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB21_10
LBB21_9:
Lloh51:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh52:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB21_10:
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh46, Lloh47
	.loh AdrpAdrp	Lloh48, Lloh50
	.loh AdrpLdr	Lloh48, Lloh49
	.loh AdrpAdd	Lloh51, Lloh52
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_rt_lock                    ; -- Begin function _xt_rt_lock
	.p2align	2
__xt_rt_lock:                           ; @_xt_rt_lock
	.cfi_startproc
; %bb.0:
Lloh53:
	adrp	x8, __xt_threads_active@PAGE
Lloh54:
	ldr	w8, [x8, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB22_2
; %bb.1:
Lloh55:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh56:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	b	_pthread_mutex_lock
LBB22_2:
	ret
	.loh AdrpLdr	Lloh53, Lloh54
	.loh AdrpAdd	Lloh55, Lloh56
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_rt_unlock                  ; -- Begin function _xt_rt_unlock
	.p2align	2
__xt_rt_unlock:                         ; @_xt_rt_unlock
	.cfi_startproc
; %bb.0:
Lloh57:
	adrp	x8, __xt_threads_active@PAGE
Lloh58:
	ldr	w8, [x8, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB23_2
; %bb.1:
Lloh59:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh60:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	b	_pthread_mutex_unlock
LBB23_2:
	ret
	.loh AdrpLdr	Lloh57, Lloh58
	.loh AdrpAdd	Lloh59, Lloh60
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_span                 ; -- Begin function _xtc_simd_span
	.p2align	2
__xtc_simd_span:                        ; @_xtc_simd_span
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB24_2
; %bb.1:
Lloh61:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh62:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB24_2:
Lloh63:
	adrp	x8, _xt_simd_n@PAGE
Lloh64:
	ldr	x10, [x8, _xt_simd_n@PAGEOFF]
Lloh65:
	adrp	x8, _xt_simd_tab@PAGE
	mov	x9, #0                          ; =0x0
	cbz	x10, LBB24_5
; %bb.3:
	ldr	x11, [x8, _xt_simd_tab@PAGEOFF]
	and	x12, x19, #0xffffffffffffff
LBB24_4:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x11, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	LBB24_4
LBB24_5:
	cbz	x9, LBB24_7
; %bb.6:
	ldr	x8, [x8, _xt_simd_tab@PAGEOFF]
	add	x8, x8, x9, lsl #4
	ldur	x8, [x8, #-8]
	subs	x19, x8, x19
	b.hi	LBB24_8
LBB24_7:
	mov	x19, #-1                        ; =0xffffffffffffffff
LBB24_8:
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB24_10
; %bb.9:
Lloh66:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh67:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB24_10:
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh61, Lloh62
	.loh AdrpAdrp	Lloh63, Lloh65
	.loh AdrpLdr	Lloh63, Lloh64
	.loh AdrpAdd	Lloh66, Lloh67
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_on_fetch             ; -- Begin function _xtc_simd_on_fetch
	.p2align	2
__xtc_simd_on_fetch:                    ; @_xtc_simd_on_fetch
	.cfi_startproc
; %bb.0:
Lloh68:
	adrp	x8, _xt_simd_hook_recv@PAGE
	str	x1, [x8, _xt_simd_hook_recv@PAGEOFF]
Lloh69:
	adrp	x8, _xt_simd_hook_code@PAGE
	str	x0, [x8, _xt_simd_hook_code@PAGEOFF]
	ret
	.loh AdrpAdrp	Lloh68, Lloh69
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_watch                ; -- Begin function _xtc_simd_watch
	.p2align	2
__xtc_simd_watch:                       ; @_xtc_simd_watch
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #96
	stp	x26, x25, [sp, #16]             ; 16-byte Folded Spill
	stp	x24, x23, [sp, #32]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #80]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 96
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	.cfi_offset w25, -72
	.cfi_offset w26, -80
	adrp	x19, _xt_plain_plugin@PAGE
	ldr	w8, [x19, _xt_plain_plugin@PAGEOFF]
	cbz	w8, LBB26_2
; %bb.1:
	mov	w0, #0                          ; =0x0
	b	LBB26_16
LBB26_2:
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB26_4
; %bb.3:
Lloh70:
	adrp	x8, _xt_rt_mtx@PAGE
Lloh71:
	add	x8, x8, _xt_rt_mtx@PAGEOFF
	mov	x21, x0
	mov	x0, x8
	bl	_pthread_mutex_lock
	mov	x0, x21
LBB26_4:
Lloh72:
	adrp	x8, _xt_simd_n@PAGE
Lloh73:
	ldr	x9, [x8, _xt_simd_n@PAGEOFF]
	adrp	x21, _xt_simd_tab@PAGE
	mov	x8, #0                          ; =0x0
	cbz	x9, LBB26_7
; %bb.5:
	ldr	x10, [x21, _xt_simd_tab@PAGEOFF]
	and	x11, x0, #0xffffffffffffff
LBB26_6:                                ; =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	ldr	x13, [x10, x13, lsl #3]
	lsr	x12, x12, #1
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	LBB26_6
LBB26_7:
	cbz	x8, LBB26_14
; %bb.8:
	ldr	x9, [x21, _xt_simd_tab@PAGEOFF]
	sub	x22, x8, #1
	lsl	x8, x22, #4
	ldr	x8, [x9, x8]
	cmp	x8, x0
	b.ne	LBB26_14
; %bb.9:
	adrp	x23, _xt_simd_flag@PAGE
	ldr	x8, [x23, _xt_simd_flag@PAGEOFF]
	ldrb	w8, [x8, x22]
	tbnz	w8, #1, LBB26_14
; %bb.10:
	ldr	w8, [x19, _xt_plain_plugin@PAGEOFF]
	cbnz	w8, LBB26_13
; %bb.11:
	adrp	x24, _xt_simd_installed@PAGE
	ldrb	w8, [x24, _xt_simd_installed@PAGEOFF]
	tbnz	w8, #0, LBB26_13
; %bb.12:
Lloh74:
	adrp	x8, _xt_simd_fault@PAGE
Lloh75:
	add	x8, x8, _xt_simd_fault@PAGEOFF
	mov	x9, #343597383680               ; =0x5000000000
	stp	x8, x9, [sp]
Lloh76:
	adrp	x19, _xt_simd_old@PAGE
Lloh77:
	add	x19, x19, _xt_simd_old@PAGEOFF
	mov	x1, sp
	mov	x25, x0
	mov	w0, #11                         ; =0xb
	mov	x2, x19
	bl	_sigaction
	mov	x1, sp
	add	x2, x19, #16
	mov	w0, #10                         ; =0xa
	bl	_sigaction
	mov	x0, x25
	mov	w8, #1                          ; =0x1
	strb	w8, [x24, _xt_simd_installed@PAGEOFF]
LBB26_13:
	ldr	x8, [x21, _xt_simd_tab@PAGEOFF]
	add	x8, x8, x22, lsl #4
	ldp	x8, x9, [x8]
	mov	w10, #16383                     ; =0x3fff
	sub	x8, x9, x8
	add	x8, x8, x10
	and	x0, x0, #0xffffffffffffff
	and	x1, x8, #0xffffffffffffc000
	mov	w2, #1                          ; =0x1
	bl	_mprotect
	cbz	w0, LBB26_17
LBB26_14:
	mov	w0, #0                          ; =0x0
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB26_16
LBB26_15:
Lloh78:
	adrp	x8, _xt_rt_mtx@PAGE
Lloh79:
	add	x8, x8, _xt_rt_mtx@PAGEOFF
	mov	x19, x0
	mov	x0, x8
	bl	_pthread_mutex_unlock
	mov	x0, x19
LBB26_16:
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #96
	ret
LBB26_17:
	ldr	x8, [x23, _xt_simd_flag@PAGEOFF]
	ldrb	w9, [x8, x22]
	orr	w9, w9, #0x1
	strb	w9, [x8, x22]
	mov	w0, #1                          ; =0x1
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbnz	w8, LBB26_15
	b	LBB26_16
	.loh AdrpAdd	Lloh70, Lloh71
	.loh AdrpLdr	Lloh72, Lloh73
	.loh AdrpAdd	Lloh76, Lloh77
	.loh AdrpAdd	Lloh74, Lloh75
	.loh AdrpAdd	Lloh78, Lloh79
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_park                 ; -- Begin function _xtc_simd_park
	.p2align	2
__xtc_simd_park:                        ; @_xtc_simd_park
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #80
	stp	x24, x23, [sp, #16]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #32]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #48]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #64]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 80
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	adrp	x19, _xt_plain_plugin@PAGE
	ldr	w8, [x19, _xt_plain_plugin@PAGEOFF]
	cbz	w8, LBB27_2
; %bb.1:
	mov	w0, #0                          ; =0x0
	b	LBB27_15
LBB27_2:
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB27_4
; %bb.3:
Lloh80:
	adrp	x8, _xt_rt_mtx@PAGE
Lloh81:
	add	x8, x8, _xt_rt_mtx@PAGEOFF
	mov	x21, x0
	mov	x0, x8
	bl	_pthread_mutex_lock
	mov	x0, x21
LBB27_4:
Lloh82:
	adrp	x8, _xt_simd_n@PAGE
Lloh83:
	ldr	x9, [x8, _xt_simd_n@PAGEOFF]
	adrp	x21, _xt_simd_tab@PAGE
	mov	x8, #0                          ; =0x0
	cbz	x9, LBB27_7
; %bb.5:
	ldr	x10, [x21, _xt_simd_tab@PAGEOFF]
	and	x11, x0, #0xffffffffffffff
LBB27_6:                                ; =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	ldr	x13, [x10, x13, lsl #3]
	lsr	x12, x12, #1
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	LBB27_6
LBB27_7:
	cbz	x8, LBB27_13
; %bb.8:
	ldr	x9, [x21, _xt_simd_tab@PAGEOFF]
	sub	x22, x8, #1
	lsl	x8, x22, #4
	ldr	x8, [x9, x8]
	cmp	x8, x0
	b.ne	LBB27_13
; %bb.9:
	ldr	w8, [x19, _xt_plain_plugin@PAGEOFF]
	cbnz	w8, LBB27_12
; %bb.10:
	adrp	x23, _xt_simd_installed@PAGE
	ldrb	w8, [x23, _xt_simd_installed@PAGEOFF]
	tbnz	w8, #0, LBB27_12
; %bb.11:
Lloh84:
	adrp	x8, _xt_simd_fault@PAGE
Lloh85:
	add	x8, x8, _xt_simd_fault@PAGEOFF
	mov	x9, #343597383680               ; =0x5000000000
	stp	x8, x9, [sp]
Lloh86:
	adrp	x19, _xt_simd_old@PAGE
Lloh87:
	add	x19, x19, _xt_simd_old@PAGEOFF
	mov	x1, sp
	mov	x24, x0
	mov	w0, #11                         ; =0xb
	mov	x2, x19
	bl	_sigaction
	mov	x1, sp
	add	x2, x19, #16
	mov	w0, #10                         ; =0xa
	bl	_sigaction
	mov	x0, x24
	mov	w8, #1                          ; =0x1
	strb	w8, [x23, _xt_simd_installed@PAGEOFF]
LBB27_12:
	ldr	x8, [x21, _xt_simd_tab@PAGEOFF]
	add	x8, x8, x22, lsl #4
	ldp	x8, x9, [x8]
	mov	w10, #16383                     ; =0x3fff
	sub	x8, x9, x8
	add	x8, x8, x10
	and	x0, x0, #0xffffffffffffff
	and	x1, x8, #0xffffffffffffc000
	mov	w2, #0                          ; =0x0
	bl	_mprotect
	cbz	w0, LBB27_16
LBB27_13:
	mov	w0, #0                          ; =0x0
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB27_15
LBB27_14:
Lloh88:
	adrp	x8, _xt_rt_mtx@PAGE
Lloh89:
	add	x8, x8, _xt_rt_mtx@PAGEOFF
	mov	x19, x0
	mov	x0, x8
	bl	_pthread_mutex_unlock
	mov	x0, x19
LBB27_15:
	ldp	x29, x30, [sp, #64]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #48]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #80
	ret
LBB27_16:
Lloh90:
	adrp	x8, _xt_simd_flag@PAGE
Lloh91:
	ldr	x8, [x8, _xt_simd_flag@PAGEOFF]
	ldrb	w9, [x8, x22]
	and	w9, w9, #0xfc
	orr	w9, w9, #0x2
	strb	w9, [x8, x22]
	mov	w0, #1                          ; =0x1
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbnz	w8, LBB27_14
	b	LBB27_15
	.loh AdrpAdd	Lloh80, Lloh81
	.loh AdrpLdr	Lloh82, Lloh83
	.loh AdrpAdd	Lloh86, Lloh87
	.loh AdrpAdd	Lloh84, Lloh85
	.loh AdrpAdd	Lloh88, Lloh89
	.loh AdrpLdr	Lloh90, Lloh91
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_unpark               ; -- Begin function _xtc_simd_unpark
	.p2align	2
__xtc_simd_unpark:                      ; @_xtc_simd_unpark
	.cfi_startproc
; %bb.0:
	stp	x22, x21, [sp, #-48]!           ; 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x19, x0
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB28_2
; %bb.1:
Lloh92:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh93:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB28_2:
Lloh94:
	adrp	x8, _xt_simd_n@PAGE
Lloh95:
	ldr	x10, [x8, _xt_simd_n@PAGEOFF]
Lloh96:
	adrp	x8, _xt_simd_tab@PAGE
	mov	x9, #0                          ; =0x0
	cbz	x10, LBB28_5
; %bb.3:
	ldr	x11, [x8, _xt_simd_tab@PAGEOFF]
	and	x12, x19, #0xffffffffffffff
LBB28_4:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x11, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	LBB28_4
LBB28_5:
	cbz	x9, LBB28_9
; %bb.6:
	ldr	x8, [x8, _xt_simd_tab@PAGEOFF]
	sub	x21, x9, #1
	lsl	x9, x21, #4
	ldr	x9, [x8, x9]
	cmp	x9, x19
	b.ne	LBB28_9
; %bb.7:
	adrp	x22, _xt_simd_flag@PAGE
	ldr	x9, [x22, _xt_simd_flag@PAGEOFF]
	ldrb	w9, [x9, x21]
	tbz	w9, #1, LBB28_9
; %bb.8:
	add	x8, x8, x21, lsl #4
	ldp	x8, x9, [x8]
	mov	w10, #16383                     ; =0x3fff
	sub	x8, x9, x8
	add	x8, x8, x10
	and	x0, x19, #0xffffffffffffff
	and	x1, x8, #0xffffffffffffc000
	mov	w2, #3                          ; =0x3
	bl	_mprotect
	ldr	x8, [x22, _xt_simd_flag@PAGEOFF]
	ldrb	w9, [x8, x21]
	and	w9, w9, #0xfffffffd
	strb	w9, [x8, x21]
LBB28_9:
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB28_11
; %bb.10:
Lloh97:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh98:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB28_11:
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh92, Lloh93
	.loh AdrpAdrp	Lloh94, Lloh96
	.loh AdrpLdr	Lloh94, Lloh95
	.loh AdrpAdd	Lloh97, Lloh98
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_unwatch              ; -- Begin function _xtc_simd_unwatch
	.p2align	2
__xtc_simd_unwatch:                     ; @_xtc_simd_unwatch
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB29_2
; %bb.1:
Lloh99:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh100:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB29_2:
Lloh101:
	adrp	x8, _xt_simd_n@PAGE
Lloh102:
	ldr	x10, [x8, _xt_simd_n@PAGEOFF]
Lloh103:
	adrp	x8, _xt_simd_tab@PAGE
	mov	x9, #0                          ; =0x0
	cbz	x10, LBB29_5
; %bb.3:
	ldr	x11, [x8, _xt_simd_tab@PAGEOFF]
	and	x12, x19, #0xffffffffffffff
LBB29_4:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x11, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	LBB29_4
LBB29_5:
	cbz	x9, LBB29_9
; %bb.6:
	ldr	x8, [x8, _xt_simd_tab@PAGEOFF]
	sub	x9, x9, #1
	lsl	x10, x9, #4
	ldr	x10, [x8, x10]
	cmp	x10, x19
	b.ne	LBB29_9
; %bb.7:
Lloh104:
	adrp	x10, _xt_simd_flag@PAGE
Lloh105:
	ldr	x10, [x10, _xt_simd_flag@PAGEOFF]
	ldrb	w11, [x10, x9]
	tbz	w11, #0, LBB29_9
; %bb.8:
	and	w11, w11, #0xfe
	strb	w11, [x10, x9]
	add	x8, x8, x9, lsl #4
	ldp	x8, x9, [x8]
	mov	w10, #16383                     ; =0x3fff
	sub	x8, x9, x8
	add	x8, x8, x10
	and	x0, x19, #0xffffffffffffff
	and	x1, x8, #0xffffffffffffc000
	mov	w2, #3                          ; =0x3
	bl	_mprotect
LBB29_9:
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB29_11
; %bb.10:
Lloh106:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh107:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB29_11:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh99, Lloh100
	.loh AdrpAdrp	Lloh101, Lloh103
	.loh AdrpLdr	Lloh101, Lloh102
	.loh AdrpLdr	Lloh104, Lloh105
	.loh AdrpAdd	Lloh106, Lloh107
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_dirty                ; -- Begin function _xtc_simd_dirty
	.p2align	2
__xtc_simd_dirty:                       ; @_xtc_simd_dirty
	.cfi_startproc
; %bb.0:
	stp	x22, x21, [sp, #-48]!           ; 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x19, x0
	adrp	x21, __xt_threads_active@PAGE
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB30_2
; %bb.1:
Lloh108:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh109:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB30_2:
Lloh110:
	adrp	x8, _xt_simd_n@PAGE
Lloh111:
	ldr	x10, [x8, _xt_simd_n@PAGEOFF]
Lloh112:
	adrp	x8, _xt_simd_tab@PAGE
	mov	x9, #0                          ; =0x0
	cbz	x10, LBB30_5
; %bb.3:
	ldr	x11, [x8, _xt_simd_tab@PAGEOFF]
	and	x12, x19, #0xffffffffffffff
LBB30_4:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x11, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	LBB30_4
LBB30_5:
	cbz	x9, LBB30_8
; %bb.6:
	ldr	x10, [x8, _xt_simd_tab@PAGEOFF]
	sub	x8, x9, #1
	lsl	x9, x8, #4
	ldr	x9, [x10, x9]
	mov	w20, #1                         ; =0x1
	cmp	x9, x19
	b.ne	LBB30_9
; %bb.7:
Lloh113:
	adrp	x9, _xt_simd_flag@PAGE
Lloh114:
	ldr	x9, [x9, _xt_simd_flag@PAGEOFF]
	ldrb	w8, [x9, x8]
	bic	w20, w20, w8
	b	LBB30_9
LBB30_8:
	mov	w20, #1                         ; =0x1
LBB30_9:
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB30_11
; %bb.10:
Lloh115:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh116:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB30_11:
	mov	x0, x20
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh108, Lloh109
	.loh AdrpAdrp	Lloh110, Lloh112
	.loh AdrpLdr	Lloh110, Lloh111
	.loh AdrpLdr	Lloh113, Lloh114
	.loh AdrpAdd	Lloh115, Lloh116
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_u8               ; -- Begin function _xtc_new_simd_u8
	.p2align	2
__xtc_new_simd_u8:                      ; @_xtc_new_simd_u8
	.cfi_startproc
; %bb.0:
	mov	w1, #1                          ; =0x1
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_i8               ; -- Begin function _xtc_new_simd_i8
	.p2align	2
__xtc_new_simd_i8:                      ; @_xtc_new_simd_i8
	.cfi_startproc
; %bb.0:
	mov	w1, #1                          ; =0x1
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_bool             ; -- Begin function _xtc_new_simd_bool
	.p2align	2
__xtc_new_simd_bool:                    ; @_xtc_new_simd_bool
	.cfi_startproc
; %bb.0:
	mov	w1, #1                          ; =0x1
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_u16              ; -- Begin function _xtc_new_simd_u16
	.p2align	2
__xtc_new_simd_u16:                     ; @_xtc_new_simd_u16
	.cfi_startproc
; %bb.0:
	mov	w1, #2                          ; =0x2
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_i16              ; -- Begin function _xtc_new_simd_i16
	.p2align	2
__xtc_new_simd_i16:                     ; @_xtc_new_simd_i16
	.cfi_startproc
; %bb.0:
	mov	w1, #2                          ; =0x2
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_u32              ; -- Begin function _xtc_new_simd_u32
	.p2align	2
__xtc_new_simd_u32:                     ; @_xtc_new_simd_u32
	.cfi_startproc
; %bb.0:
	mov	w1, #4                          ; =0x4
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_i32              ; -- Begin function _xtc_new_simd_i32
	.p2align	2
__xtc_new_simd_i32:                     ; @_xtc_new_simd_i32
	.cfi_startproc
; %bb.0:
	mov	w1, #4                          ; =0x4
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_float            ; -- Begin function _xtc_new_simd_float
	.p2align	2
__xtc_new_simd_float:                   ; @_xtc_new_simd_float
	.cfi_startproc
; %bb.0:
	mov	w1, #4                          ; =0x4
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_u64              ; -- Begin function _xtc_new_simd_u64
	.p2align	2
__xtc_new_simd_u64:                     ; @_xtc_new_simd_u64
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_i64              ; -- Begin function _xtc_new_simd_i64
	.p2align	2
__xtc_new_simd_i64:                     ; @_xtc_new_simd_i64
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_double           ; -- Begin function _xtc_new_simd_double
	.p2align	2
__xtc_new_simd_double:                  ; @_xtc_new_simd_double
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_pointer          ; -- Begin function _xtc_new_simd_pointer
	.p2align	2
__xtc_new_simd_pointer:                 ; @_xtc_new_simd_pointer
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_new_simd_string           ; -- Begin function _xtc_new_simd_string
	.p2align	2
__xtc_new_simd_string:                  ; @_xtc_new_simd_string
	.cfi_startproc
; %bb.0:
	mov	w1, #8                          ; =0x8
	mov	x2, #0                          ; =0x0
	b	__xtc_alloc_aligned
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_block_note                ; -- Begin function _xtc_block_note
	.p2align	2
__xtc_block_note:                       ; @_xtc_block_note
	.cfi_startproc
; %bb.0:
	stp	x22, x21, [sp, #-48]!           ; 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x19, x0
Lloh117:
	adrp	x20, _xt_btab@PAGE
Lloh118:
	add	x20, x20, _xt_btab@PAGEOFF
	ldar	x8, [x20]
	cbnz	x8, LBB44_6
; %bb.1:
	mov	w0, #1                          ; =0x1
	mov	w1, #524288                     ; =0x80000
	bl	_calloc
	cbz	x0, LBB44_5
; %bb.2:
	mov	x21, #0                         ; =0x0
	casal	x21, x0, [x20]
	mov	x8, x0
	cmp	x21, #0
	b.eq	LBB44_4
; %bb.3:
	mov	x20, x0
	bl	_free
	mov	x0, x20
	mov	x8, x21
LBB44_4:
	cbnz	x0, LBB44_6
	b	LBB44_10
LBB44_5:
	mov	x8, #0                          ; =0x0
	cbz	x0, LBB44_10
LBB44_6:
	mov	x9, #31765                      ; =0x7c15
	movk	x9, #32586, lsl #16
	movk	x9, #31161, lsl #32
	movk	x9, #40503, lsl #48
	ldp	x11, x10, [x19, #-40]
	mul	x10, x11, x10
	lsr	x12, x19, #16
	subs	x10, x10, #1
	csel	x10, xzr, x10, lo
	add	x10, x10, x19
	lsr	x13, x10, #16
	sub	x11, x13, x12
	cmp	x11, #1, lsl #12                ; =4096
	mul	x10, x12, x9
	lsr	x14, x10, #45
	and	x14, x14, #0x7fff8
	ldr	x14, [x8, x14]
	ccmp	x13, x12, #2, lo
	cset	w12, lo
	cmp	x14, x19
	b.eq	LBB44_10
; %bb.7:
	tbnz	w12, #0, LBB44_10
; %bb.8:
	mov	w12, #4095                      ; =0xfff
	cmp	x11, #4095
	csel	x11, x11, x12, lo
	mvn	x11, x11
LBB44_9:                                ; =>This Inner Loop Header: Depth=1
	lsr	x12, x10, #45
	and	x12, x12, #0x7fff8
	str	x19, [x8, x12]
	add	x10, x10, x9
	adds	x11, x11, #1
	b.lo	LBB44_9
LBB44_10:
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh117, Lloh118
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_block_find                ; -- Begin function _xtc_block_find
	.p2align	2
__xtc_block_find:                       ; @_xtc_block_find
	.cfi_startproc
; %bb.0:
Lloh119:
	adrp	x8, _xt_btab@PAGE
Lloh120:
	add	x8, x8, _xt_btab@PAGEOFF
	ldar	x8, [x8]
	cbz	x8, LBB45_3
; %bb.1:
	lsr	x9, x0, #16
	mov	x10, #31765                     ; =0x7c15
	movk	x10, #32586, lsl #16
	movk	x10, #31161, lsl #32
	movk	x10, #40503, lsl #48
	mul	x9, x9, x10
	lsr	x9, x9, #45
	and	x9, x9, #0x7fff8
	ldr	x8, [x8, x9]
	sub	x9, x8, #1
	cmp	x9, x0
	b.hs	LBB45_3
; %bb.2:
	ldp	x10, x9, [x8, #-40]
	mul	x9, x10, x9
	sub	x10, x0, x8
	cmp	x10, x9
	csel	x0, xzr, x8, hi
	ret
LBB45_3:
	mov	x0, #0                          ; =0x0
	ret
	.loh AdrpAdd	Lloh119, Lloh120
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_count                     ; -- Begin function _xtc_count
	.p2align	2
__xtc_count:                            ; @_xtc_count
	.cfi_startproc
; %bb.0:
	ldur	x0, [x0, #-32]
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_dealloc                   ; -- Begin function _xtc_dealloc
	.p2align	2
__xtc_dealloc:                          ; @_xtc_dealloc
	.cfi_startproc
; %bb.0:
	stp	x24, x23, [sp, #-64]!           ; 16-byte Folded Spill
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 64
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	mov	x19, x0
	mov	w21, #20291                     ; =0x4f43
	movk	w21, #22612, lsl #16
	mov	x20, x0
	ldr	w8, [x20, #-8]!
	and	w9, w8, #0xfffffffe
	add	w10, w21, #11
	cmp	w9, w10
	b.ne	LBB47_7
; %bb.1:
	add	w9, w21, #12
	cmp	w8, w9
	b.ne	LBB47_3
; %bb.2:
	mov	x0, x19
	bl	__xtc_weak_zero_for
LBB47_3:
	ldr	x8, [x19]
	ldr	x8, [x8, #24]
	cbz	x8, LBB47_5
; %bb.4:
	mov	w9, #-2147483648                ; =0x80000000
	stur	w9, [x19, #-4]
	mov	x0, x19
	blr	x8
LBB47_5:
	mov	x0, x19
	bl	_xt_cf_keep
	cbz	w0, LBB47_35
LBB47_6:
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	ret
LBB47_7:
	mov	x0, x19
	bl	__xtc_weak_zero_for
Lloh121:
	adrp	x8, _xt_btab@PAGE
Lloh122:
	add	x8, x8, _xt_btab@PAGEOFF
	ldar	x8, [x8]
	cbz	x8, LBB47_12
; %bb.8:
	ldp	x10, x9, [x19, #-40]
	mul	x9, x10, x9
	lsr	x11, x19, #16
	subs	x9, x9, #1
	csel	x9, xzr, x9, lo
	add	x9, x9, x19
	lsr	x9, x9, #16
	subs	x10, x9, x11
	b.hs	LBB47_10
; %bb.9:
	cmp	x10, #1, lsl #12                ; =4096
	b.lo	LBB47_12
LBB47_10:
	mov	x9, #31765                      ; =0x7c15
	movk	x9, #32586, lsl #16
	movk	x9, #31161, lsl #32
	movk	x9, #40503, lsl #48
	mov	w12, #4095                      ; =0xfff
	cmp	x10, #4095
	csel	x10, x10, x12, lo
	mvn	x10, x10
	mul	x11, x11, x9
LBB47_11:                               ; =>This Inner Loop Header: Depth=1
	lsr	x12, x11, #48
	add	x12, x8, x12, lsl #3
	mov	x13, x19
	casal	x13, xzr, [x12]
	add	x11, x11, x9
	adds	x10, x10, #1
	b.lo	LBB47_11
LBB47_12:
	mov	x20, x19
	ldr	x23, [x20, #-40]!
	ldr	x22, [x20, #16]
	ldr	w8, [x20, #32]
	cmp	w8, w21
	b.ne	LBB47_23
; %bb.13:
	cbz	x22, LBB47_15
; %bb.14:
	mov	x0, x19
	blr	x22
LBB47_15:
	tst	x19, #0x3fff
	b.ne	LBB47_57
; %bb.16:
	mov	x0, x19
	bl	__xtc_simd_unwatch
	adrp	x23, __xtc_simd_free_hook@PAGE
	ldr	x8, [x23, __xtc_simd_free_hook@PAGEOFF]
	adrp	x21, _xt_simd_n@PAGE
	adrp	x22, _xt_simd_tab@PAGE
	cbz	x8, LBB47_43
; %bb.17:
	adrp	x24, __xt_threads_active@PAGE
	ldr	w8, [x24, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB47_19
; %bb.18:
Lloh123:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh124:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB47_19:
	ldr	x9, [x21, _xt_simd_n@PAGEOFF]
	cbz	x9, LBB47_36
; %bb.20:
	mov	x8, #0                          ; =0x0
	ldr	x10, [x22, _xt_simd_tab@PAGEOFF]
	and	x11, x19, #0xffffffffffc000
LBB47_21:                               ; =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	ldr	x13, [x10, x13, lsl #3]
	lsr	x12, x12, #1
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	LBB47_21
; %bb.22:
	cbnz	x8, LBB47_37
	b	LBB47_38
LBB47_23:
	cbz	x22, LBB47_27
; %bb.24:
	ldr	x24, [x20, #8]
	mov	w8, #-2147483648                ; =0x80000000
	stur	w8, [x19, #-4]
	cbz	x24, LBB47_27
; %bb.25:
	mov	x21, x19
LBB47_26:                               ; =>This Inner Loop Header: Depth=1
	mov	x0, x21
	blr	x22
	add	x21, x21, x23
	subs	x24, x24, #1
	b.ne	LBB47_26
LBB47_27:
	adrp	x22, _xt_arena@PAGE
	ldr	x8, [x22, _xt_arena@PAGEOFF]
	cbz	x8, LBB47_34
; %bb.28:
	and	x9, x20, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	LBB47_33
; %bb.29:
Lloh125:
	adrp	x11, _xt_aspan@PAGE
Lloh126:
	ldr	x11, [x11, _xt_aspan@PAGEOFF]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	LBB47_33
; %bb.30:
Lloh127:
	adrp	x11, _xt_amap@PAGE
Lloh128:
	ldr	x11, [x11, _xt_amap@PAGEOFF]
	lsr	x12, x10, #12
	and	x12, x12, #0xffffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, LBB47_33
; %bb.31:
	tbnz	w11, #31, LBB47_59
; %bb.32:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #14
	cmp	x8, x20
	b.ne	LBB47_35
	b	LBB47_60
LBB47_33:
	mov	x8, #0                          ; =0x0
LBB47_34:
	cmp	x8, x20
	b.eq	LBB47_60
LBB47_35:
	mov	x0, x20
	b	LBB47_58
LBB47_36:
	mov	x8, #0                          ; =0x0
	cbz	x8, LBB47_38
LBB47_37:
	ldr	x9, [x22, _xt_simd_tab@PAGEOFF]
	add	x8, x9, x8, lsl #4
	ldur	x8, [x8, #-8]
	subs	x20, x8, x19
	b.hi	LBB47_39
LBB47_38:
	mov	x20, #-1                        ; =0xffffffffffffffff
LBB47_39:
	ldr	w8, [x24, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB47_41
; %bb.40:
Lloh129:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh130:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB47_41:
	cmp	x20, #1
	b.lt	LBB47_43
; %bb.42:
	ldr	x8, [x23, __xtc_simd_free_hook@PAGEOFF]
	mov	x0, x19
	mov	x1, x20
	blr	x8
LBB47_43:
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB47_45
; %bb.44:
Lloh131:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh132:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB47_45:
	ldr	x8, [x21, _xt_simd_n@PAGEOFF]
	cbz	x8, LBB47_49
; %bb.46:
	mov	x9, #0                          ; =0x0
	ldr	x10, [x22, _xt_simd_tab@PAGEOFF]
	and	x11, x19, #0xffffffffffc000
	mov	x12, x8
LBB47_47:                               ; =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x10, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	LBB47_47
; %bb.48:
	cbnz	x9, LBB47_50
	b	LBB47_55
LBB47_49:
	mov	x9, #0                          ; =0x0
	cbz	x9, LBB47_55
LBB47_50:
	ldr	x10, [x22, _xt_simd_tab@PAGEOFF]
	add	x10, x10, x9, lsl #4
	ldur	x11, [x10, #-16]
	cmp	x11, x19
	b.ne	LBB47_55
; %bb.51:
	subs	x11, x8, x9
	b.ls	LBB47_54
; %bb.52:
Lloh133:
	adrp	x12, _xt_simd_flag@PAGE
Lloh134:
	ldr	x12, [x12, _xt_simd_flag@PAGEOFF]
	add	x9, x12, x9
LBB47_53:                               ; =>This Inner Loop Header: Depth=1
	ldp	x12, x13, [x10]
	stp	x12, x13, [x10, #-16]
	ldrb	w12, [x9]
	sturb	w12, [x9, #-1]
	add	x9, x9, #1
	add	x10, x10, #16
	subs	x11, x11, #1
	b.ne	LBB47_53
LBB47_54:
	sub	x8, x8, #1
	str	x8, [x21, _xt_simd_n@PAGEOFF]
LBB47_55:
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB47_57
; %bb.56:
Lloh135:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh136:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB47_57:
	ldur	x0, [x19, #-48]
LBB47_58:
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	b	_free
LBB47_59:
	and	x11, x11, #0x7fffffff
	and	x10, x10, #0xffffffffffffc000
	sub	x8, x9, x8
	sub	x8, x8, x10
	udiv	x10, x8, x11
	neg	x8, x8
	madd	x8, x10, x11, x8
	add	x8, x9, x8
	cmp	x8, x20
	b.ne	LBB47_35
LBB47_60:
	adrp	x21, __xt_threads_active@PAGE
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB47_62
; %bb.61:
Lloh137:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh138:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB47_62:
	ldr	x8, [x22, _xt_arena@PAGEOFF]
	sub	x8, x20, x8
	lsr	x9, x8, #14
Lloh139:
	adrp	x8, _xt_amap@PAGE
Lloh140:
	ldr	x8, [x8, _xt_amap@PAGEOFF]
	add	x0, x8, x9, lsl #2
	ldr	w8, [x0]
	tbnz	w8, #31, LBB47_68
; %bb.63:
Lloh141:
	adrp	x10, _xt_atop@PAGE
Lloh142:
	ldr	x10, [x10, _xt_atop@PAGEOFF]
	add	x11, x9, #1
	cmp	x11, x10
	b.hs	LBB47_71
; %bb.64:
	sub	x9, x10, x9
	mov	w22, #1                         ; =0x1
LBB47_65:                               ; =>This Inner Loop Header: Depth=1
	ldr	w10, [x0, x22, lsl #2]
	cmp	w10, w8
	b.ne	LBB47_72
; %bb.66:                               ;   in Loop: Header=BB47_65 Depth=1
	add	x22, x22, #1
	cmp	x9, x22
	b.ne	LBB47_65
; %bb.67:
	mov	x22, x9
	b	LBB47_72
LBB47_68:
	and	x8, x8, #0x7fffffff
	cmp	w8, #17
	b.lo	LBB47_75
; %bb.69:
	mov	x9, #0                          ; =0x0
	mov	w10, #16                        ; =0x10
LBB47_70:                               ; =>This Inner Loop Header: Depth=1
	lsl	x10, x10, #1
	add	x9, x9, #1
	cmp	x10, x8
	b.lo	LBB47_70
	b	LBB47_76
LBB47_71:
	mov	w22, #1                         ; =0x1
LBB47_72:
	cbz	x22, LBB47_74
; %bb.73:
	lsl	x1, x22, #2
	bl	_bzero
LBB47_74:
	stur	x22, [x19, #-32]
Lloh143:
	adrp	x8, _xt_aruns@PAGE
Lloh144:
	add	x8, x8, _xt_aruns@PAGEOFF
	b	LBB47_77
LBB47_75:
	mov	x9, #0                          ; =0x0
LBB47_76:
Lloh145:
	adrp	x8, _xt_afree@PAGE
Lloh146:
	add	x8, x8, _xt_afree@PAGEOFF
	add	x8, x8, x9, lsl #3
LBB47_77:
	ldr	x9, [x8]
	str	x9, [x20]
	str	x20, [x8]
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB47_6
; %bb.78:
Lloh147:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh148:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
	.loh AdrpAdd	Lloh121, Lloh122
	.loh AdrpAdd	Lloh123, Lloh124
	.loh AdrpLdr	Lloh125, Lloh126
	.loh AdrpLdr	Lloh127, Lloh128
	.loh AdrpAdd	Lloh129, Lloh130
	.loh AdrpAdd	Lloh131, Lloh132
	.loh AdrpLdr	Lloh133, Lloh134
	.loh AdrpAdd	Lloh135, Lloh136
	.loh AdrpAdd	Lloh137, Lloh138
	.loh AdrpLdr	Lloh139, Lloh140
	.loh AdrpLdr	Lloh141, Lloh142
	.loh AdrpAdd	Lloh143, Lloh144
	.loh AdrpAdd	Lloh145, Lloh146
	.loh AdrpAdd	Lloh147, Lloh148
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_weak_zero_for             ; -- Begin function _xtc_weak_zero_for
	.p2align	2
__xtc_weak_zero_for:                    ; @_xtc_weak_zero_for
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB48_18
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB48_3
; %bb.2:
Lloh149:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh150:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB48_3:
	mov	w8, #20290                      ; =0x4f42
	movk	w8, #22612, lsl #16
	ldur	w9, [x19, #-8]
	mov	w10, #13                        ; =0xd
	orr	w10, w8, w10
	cmp	w9, w10
	b.ne	LBB48_8
; %bb.4:
Lloh151:
	adrp	x8, _xt_wtab_cap@PAGE
Lloh152:
	ldr	x8, [x8, _xt_wtab_cap@PAGEOFF]
	cbz	x8, LBB48_12
; %bb.5:
	lsr	x9, x19, #3
	eor	x9, x9, x19, lsr #20
	mov	w10, #54459                     ; =0xd4bb
	movk	w10, #60762, lsl #16
	mul	x9, x9, x10
	eor	x9, x9, x9, lsr #11
	sub	x8, x8, #1
	and	x10, x8, x9
Lloh153:
	adrp	x9, _xt_wtab@PAGE
Lloh154:
	ldr	x11, [x9, _xt_wtab@PAGEOFF]
	mov	w12, #1                         ; =0x1
                                        ; implicit-def: $x9
LBB48_6:                                ; =>This Inner Loop Header: Depth=1
	add	x13, x11, x10, lsl #4
	ldr	x14, [x13]
	add	x15, x10, #1
	and	x15, x15, x8
	cmp	x14, #0
	csel	x15, x10, x15, eq
	csel	x9, xzr, x9, eq
	csel	w16, wzr, w12, eq
	cmp	x14, x19
	csel	x10, x10, x15, eq
	csel	x9, x13, x9, eq
	csel	w13, wzr, w16, eq
	tbnz	w13, #0, LBB48_6
; %bb.7:
	cbnz	x9, LBB48_13
	b	LBB48_16
LBB48_8:
	and	w9, w9, #0xfffffffe
	cmp	w9, w8
	b.ne	LBB48_16
; %bb.9:
	ldur	x8, [x19, #-16]
	cbz	x8, LBB48_11
LBB48_10:                               ; =>This Inner Loop Header: Depth=1
	ldur	x9, [x8, #-8]
	stp	xzr, xzr, [x8, #-8]
	stur	xzr, [x8, #-16]
	mov	x8, x9
	cbnz	x9, LBB48_10
LBB48_11:
	stur	xzr, [x19, #-16]
	b	LBB48_16
LBB48_12:
	mov	x9, #0                          ; =0x0
	cbz	x9, LBB48_16
LBB48_13:
	ldr	x8, [x9, #8]
	mov	w10, #1                         ; =0x1
	stp	x10, xzr, [x9]
	adrp	x9, _xt_wtab_n@PAGE
	ldr	x10, [x9, _xt_wtab_n@PAGEOFF]
	sub	x10, x10, #1
	str	x10, [x9, _xt_wtab_n@PAGEOFF]
	ldr	x9, [x8]
	cbz	x9, LBB48_15
LBB48_14:                               ; =>This Inner Loop Header: Depth=1
	ldur	x10, [x9, #-8]
	stp	xzr, xzr, [x9, #-8]
	stur	xzr, [x9, #-16]
	mov	x9, x10
	cbnz	x10, LBB48_14
LBB48_15:
	str	xzr, [x8]
	adrp	x9, _xt_wcell_free@PAGE
	ldr	x10, [x9, _xt_wcell_free@PAGEOFF]
	str	x10, [x8]
	str	x8, [x9, _xt_wcell_free@PAGEOFF]
LBB48_16:
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	cbz	w8, LBB48_18
; %bb.17:
Lloh155:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh156:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	b	_pthread_mutex_unlock
LBB48_18:
	ret
	.loh AdrpAdd	Lloh149, Lloh150
	.loh AdrpLdr	Lloh151, Lloh152
	.loh AdrpLdr	Lloh153, Lloh154
	.loh AdrpAdd	Lloh155, Lloh156
	.cfi_endproc
                                        ; -- End function
	.globl	_xt_cf_keep                     ; -- Begin function xt_cf_keep
	.p2align	2
_xt_cf_keep:                            ; @xt_cf_keep
	.cfi_startproc
; %bb.0:
	adrp	x8, _xt_cf_on@PAGE
	ldrb	w8, [x8, _xt_cf_on@PAGEOFF]
	cmp	w8, #1
	b.ne	LBB49_4
; %bb.1:
	sub	sp, sp, #128
	stp	x24, x23, [sp, #64]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #80]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #96]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #112]            ; 16-byte Folded Spill
	.cfi_def_cfa_offset 128
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	mov	x20, x0
	sub	x19, x0, #8
	mov	x0, x19
	bl	_malloc_size
	cmp	x0, #9
	b.lo	LBB49_3
; %bb.2:
	adrp	x21, _xt_cf_cap@PAGE
	ldr	x8, [x21, _xt_cf_cap@PAGEOFF]
	cmp	x0, x8, lsr #2
	b.ls	LBB49_5
LBB49_3:
	mov	w0, #0                          ; =0x0
	b	LBB49_20
LBB49_4:
	mov	w0, #0                          ; =0x0
	ret
LBB49_5:
	mov	x22, x0
	sub	x2, x0, #8
	mov	x0, x20
	mov	w1, #165                        ; =0xa5
	bl	_memset
	mov	w8, #20292                      ; =0x4f44
	movk	w8, #22612, lsl #16
	stur	w8, [x20, #-8]
Lloh157:
	adrp	x20, _xt_cf_lk@PAGE
Lloh158:
	add	x20, x20, _xt_cf_lk@PAGEOFF
	mov	w23, #1                         ; =0x1
	swpa	w23, w8, [x20]
	cbz	w8, LBB49_7
LBB49_6:                                ; =>This Inner Loop Header: Depth=1
	mov	w0, #1                          ; =0x1
	bl	_usleep
	swpa	w23, w8, [x20]
	cbnz	w8, LBB49_6
LBB49_7:
Lloh159:
	adrp	x9, _xt_cf_at@PAGE
	ldr	w8, [x9, _xt_cf_at@PAGEOFF]
	add	w10, w8, #1
	str	w10, [x9, _xt_cf_at@PAGEOFF]
Lloh160:
	adrp	x9, _xt_cf_blk@PAGE
Lloh161:
	add	x9, x9, _xt_cf_blk@PAGEOFF
	and	x13, x8, #0xffff
	ldr	x12, [x9, x13, lsl #3]
Lloh162:
	adrp	x10, _xt_cf_len@PAGE
Lloh163:
	add	x10, x10, _xt_cf_len@PAGEOFF
	adrp	x11, _xt_cf_held@PAGE
	cbz	x12, LBB49_9
; %bb.8:
	str	x12, [sp]
	ldr	x12, [x10, x13, lsl #3]
	ldr	x14, [x11, _xt_cf_held@PAGEOFF]
	sub	x12, x14, x12
	str	x12, [x11, _xt_cf_held@PAGEOFF]
	mov	w12, #1                         ; =0x1
LBB49_9:
	str	x19, [x9, x13, lsl #3]
	adrp	x15, _xt_cf_rel@PAGE
	ldr	x14, [x15, _xt_cf_rel@PAGEOFF]
Lloh164:
	adrp	x16, _xt_cf_where@PAGE
Lloh165:
	add	x16, x16, _xt_cf_where@PAGEOFF
	str	x14, [x16, x13, lsl #3]
	str	x22, [x10, x13, lsl #3]
	ldr	x14, [x11, _xt_cf_held@PAGEOFF]
	ldr	x13, [x21, _xt_cf_cap@PAGEOFF]
	add	x14, x14, x22
	cmp	x14, x13
	str	x14, [x11, _xt_cf_held@PAGEOFF]
	str	xzr, [x15, _xt_cf_rel@PAGEOFF]
	b.ls	LBB49_16
; %bb.10:
	mov	w15, #1                         ; =0x1
	mov	w16, #65535                     ; =0xffff
	mov	x17, sp
LBB49_11:                               ; =>This Inner Loop Header: Depth=1
	add	w0, w8, w15
	and	w0, w0, #0xffff
	ldr	x1, [x9, w0, uxtw #3]
	cbz	x1, LBB49_13
; %bb.12:                               ;   in Loop: Header=BB49_11 Depth=1
	str	x1, [x17, w12, sxtw #3]
	ldr	x1, [x10, w0, uxtw #3]
	add	w12, w12, #1
	sub	x14, x14, x1
	str	x14, [x11, _xt_cf_held@PAGEOFF]
	str	xzr, [x9, w0, uxtw #3]
LBB49_13:                               ;   in Loop: Header=BB49_11 Depth=1
	cmp	x14, x13
	b.ls	LBB49_16
; %bb.14:                               ;   in Loop: Header=BB49_11 Depth=1
	cmp	w12, #7
	b.gt	LBB49_16
; %bb.15:                               ;   in Loop: Header=BB49_11 Depth=1
	add	w0, w15, #1
	cmp	w15, w16
	mov	x15, x0
	b.lo	LBB49_11
LBB49_16:
	stlr	wzr, [x20]
	cmp	w12, #1
	b.lt	LBB49_19
; %bb.17:
	mov	w19, w12
	mov	x20, sp
LBB49_18:                               ; =>This Inner Loop Header: Depth=1
	ldr	x0, [x20], #8
	bl	_free
	subs	x19, x19, #1
	b.ne	LBB49_18
LBB49_19:
	mov	w0, #1                          ; =0x1
LBB49_20:
	ldp	x29, x30, [sp, #112]            ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #96]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #80]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #64]             ; 16-byte Folded Reload
	add	sp, sp, #128
	ret
	.loh AdrpAdd	Lloh157, Lloh158
	.loh AdrpAdd	Lloh162, Lloh163
	.loh AdrpAdd	Lloh160, Lloh161
	.loh AdrpAdrp	Lloh159, Lloh160
	.loh AdrpAdd	Lloh164, Lloh165
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_weak_unregister           ; -- Begin function _xtc_weak_unregister
	.p2align	2
__xtc_weak_unregister:                  ; @_xtc_weak_unregister
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	adrp	x20, __xt_threads_active@PAGE
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB50_2
; %bb.1:
Lloh166:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh167:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB50_2:
	mov	x8, x19
	ldr	x9, [x8, #-16]!
	cbz	x9, LBB50_7
; %bb.3:
	ldr	x10, [x9]
	cmp	x10, x19
	b.ne	LBB50_6
; %bb.4:
	ldur	x10, [x19, #-8]
	str	x10, [x9]
	cbz	x10, LBB50_6
; %bb.5:
	stur	x9, [x10, #-16]
LBB50_6:
	stp	xzr, xzr, [x8]
LBB50_7:
	ldr	w8, [x20, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB50_9
; %bb.8:
Lloh168:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh169:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB50_9:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh166, Lloh167
	.loh AdrpAdd	Lloh168, Lloh169
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_fwd_init                  ; -- Begin function _xtc_fwd_init
	.p2align	2
__xtc_fwd_init:                         ; @_xtc_fwd_init
	.cfi_startproc
; %bb.0:
	sub	w8, w0, w1
	mov	w9, #-1073692672                ; =0xc000c000
	stp	w8, w9, [x0, #-8]
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_fwd_init_n                ; -- Begin function _xtc_fwd_init_n
	.p2align	2
__xtc_fwd_init_n:                       ; @_xtc_fwd_init_n
	.cfi_startproc
; %bb.0:
	cbz	x1, LBB52_3
; %bb.1:
	sub	x8, x0, #4
	sub	w9, w0, w3
	mov	w10, #-1073692672               ; =0xc000c000
LBB52_2:                                ; =>This Inner Loop Header: Depth=1
	stp	w9, w10, [x8, #-4]
	add	x8, x8, x2
	add	w9, w9, w2
	subs	x1, x1, #1
	b.ne	LBB52_2
LBB52_3:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_retain_fwd                ; -- Begin function _xtc_retain_fwd
	.p2align	2
__xtc_retain_fwd:                       ; @_xtc_retain_fwd
	.cfi_startproc
; %bb.0:
	mov	w8, #256                        ; =0x100
                                        ; implicit-def: $x1
LBB53_1:                                ; =>This Inner Loop Header: Depth=1
	ldur	w9, [x0, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	LBB53_3
; %bb.2:                                ;   in Loop: Header=BB53_1 Depth=1
	ldur	w10, [x0, #-8]
	sub	x0, x0, x10
	cmp	w9, #2
	b.hi	LBB53_4
	b	LBB53_8
LBB53_3:                                ;   in Loop: Header=BB53_1 Depth=1
	mov	x1, x0
	cmp	w9, #2
	b.ls	LBB53_8
LBB53_4:                                ;   in Loop: Header=BB53_1 Depth=1
	subs	w8, w8, #1
	b.ne	LBB53_1
; %bb.5:
	ldur	w8, [x0, #-4]
	cbz	w8, LBB53_7
LBB53_6:
	sub	x8, x0, #4
	mov	w9, #1                          ; =0x1
	ldaddl	w9, w8, [x8]
LBB53_7:
	ret
LBB53_8:
	mov	x0, x1
	ldur	w8, [x0, #-4]
	cbnz	w8, LBB53_6
	b	LBB53_7
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_release_fwd               ; -- Begin function _xtc_release_fwd
	.p2align	2
__xtc_release_fwd:                      ; @_xtc_release_fwd
	.cfi_startproc
; %bb.0:
	mov	w8, #256                        ; =0x100
                                        ; implicit-def: $x1
LBB54_1:                                ; =>This Inner Loop Header: Depth=1
	ldur	w9, [x0, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	LBB54_3
; %bb.2:                                ;   in Loop: Header=BB54_1 Depth=1
	ldur	w10, [x0, #-8]
	sub	x0, x0, x10
	cmp	w9, #2
	b.hi	LBB54_4
	b	LBB54_6
LBB54_3:                                ;   in Loop: Header=BB54_1 Depth=1
	mov	x1, x0
	cmp	w9, #2
	b.ls	LBB54_6
LBB54_4:                                ;   in Loop: Header=BB54_1 Depth=1
	subs	w8, w8, #1
	b.ne	LBB54_1
; %bb.5:
	ldur	w8, [x0, #-4]
	cbnz	w8, LBB54_7
	b	LBB54_9
LBB54_6:
	mov	x0, x1
	ldur	w8, [x0, #-4]
	cbz	w8, LBB54_9
LBB54_7:
	sub	x8, x0, #4
	mov	w9, #-1                         ; =0xffffffff
	ldaddal	w9, w8, [x8]
	cmp	w8, #1
	b.ne	LBB54_9
; %bb.8:
	b	__xtc_dealloc
LBB54_9:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_alloc_classarray          ; -- Begin function _xtc_alloc_classarray
	.p2align	2
__xtc_alloc_classarray:                 ; @_xtc_alloc_classarray
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #128
	stp	x28, x27, [sp, #32]             ; 16-byte Folded Spill
	stp	x26, x25, [sp, #48]             ; 16-byte Folded Spill
	stp	x24, x23, [sp, #64]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #80]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #96]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #112]            ; 16-byte Folded Spill
	.cfi_def_cfa_offset 128
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	.cfi_offset w25, -72
	.cfi_offset w26, -80
	.cfi_offset w27, -88
	.cfi_offset w28, -96
	mov	x20, x2
	mov	x19, x1
	mov	x21, x0
	cbz	x1, LBB55_2
; %bb.1:
	mov	x8, #-1048577                   ; =0xffffffffffefffff
	udiv	x8, x8, x19
	cmp	x8, x21
	b.lo	LBB55_74
LBB55_2:
	mul	x8, x19, x21
	mov	w9, #16                         ; =0x10
	cmp	x8, #16
	csel	x24, x8, x9, hi
Lloh170:
	adrp	x8, __xt_threads_active@PAGE
Lloh171:
	ldr	w8, [x8, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB55_4
; %bb.3:
Lloh172:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh173:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB55_4:
Lloh174:
	adrp	x8, _xt_arena@PAGE
Lloh175:
	ldr	x8, [x8, _xt_arena@PAGEOFF]
	str	x19, [sp, #24]                  ; 8-byte Folded Spill
	cbnz	x8, LBB55_16
; %bb.5:
Lloh176:
	adrp	x0, l_.str.22@PAGE
Lloh177:
	add	x0, x0, l_.str.22@PAGEOFF
	bl	_getenv
	cbz	x0, LBB55_7
; %bb.6:
	mov	x1, #0                          ; =0x0
	mov	w2, #10                         ; =0xa
	bl	_strtoull
	mov	w8, #16383                      ; =0x3fff
	add	x8, x0, x8
	and	x8, x8, #0xffffffffffffc000
	b	LBB55_8
LBB55_7:
	mov	x8, #0                          ; =0x0
LBB55_8:
	mov	x9, #1099511627776              ; =0x10000000000
	cmp	x8, #0
	csel	x22, x9, x8, eq
	mov	w9, #1073741824                 ; =0x40000000
	csel	x25, x9, x8, eq
	cmp	x22, x25
	cset	w27, hs
	b.lo	LBB55_15
; %bb.9:
	adrp	x26, _xt_amap@PAGE
Lloh178:
	adrp	x19, _xt_arena@PAGE
Lloh179:
	add	x19, x19, _xt_arena@PAGEOFF
	b	LBB55_11
LBB55_10:                               ;   in Loop: Header=BB55_11 Depth=1
	adrp	x8, _xt_aspan@PAGE
	str	x22, [x8, _xt_aspan@PAGEOFF]
	str	x0, [x26, _xt_amap@PAGEOFF]
	stlr	x23, [x19]
	cmn	x0, #1
	b.eq	LBB55_14
	b	LBB55_15
LBB55_11:                               ; =>This Inner Loop Header: Depth=1
	mov	x0, #0                          ; =0x0
	mov	x1, x22
	mov	w2, #0                          ; =0x0
	mov	w3, #4098                       ; =0x1002
	mov	w4, #-1                         ; =0xffffffff
	mov	x5, #0                          ; =0x0
	bl	_mmap
	cmn	x0, #1
	b.eq	LBB55_14
; %bb.12:                               ;   in Loop: Header=BB55_11 Depth=1
	mov	x23, x0
	lsr	x8, x22, #12
	and	x1, x8, #0xffffffffffffc
	mov	x0, #0                          ; =0x0
	mov	w2, #3                          ; =0x3
	mov	w3, #4098                       ; =0x1002
	mov	w4, #-1                         ; =0xffffffff
	mov	x5, #0                          ; =0x0
	bl	_mmap
	cmn	x0, #1
	b.ne	LBB55_10
; %bb.13:                               ;   in Loop: Header=BB55_11 Depth=1
	mov	x28, x21
	mov	x21, x20
	mov	x20, x0
	mov	x0, x23
	mov	x1, x22
	bl	_munmap
	mov	x0, x20
	mov	x20, x21
	mov	x21, x28
	cmn	x0, #1
	b.ne	LBB55_15
LBB55_14:                               ;   in Loop: Header=BB55_11 Depth=1
	lsr	x22, x22, #1
	cmp	x22, x25
	cset	w27, hs
	b.hs	LBB55_11
LBB55_15:
	ldr	x19, [sp, #24]                  ; 8-byte Folded Reload
	tbz	w27, #0, LBB55_41
LBB55_16:
	add	x9, x24, #40
	cmp	x9, #2048
	b.hi	LBB55_20
; %bb.17:
	cmp	x9, #17
	b.lo	LBB55_30
; %bb.18:
	mov	w8, #0                          ; =0x0
	mov	w10, #16                        ; =0x10
LBB55_19:                               ; =>This Inner Loop Header: Depth=1
	lsl	x10, x10, #1
	add	w8, w8, #1
	cmp	x10, x9
	b.lo	LBB55_19
	b	LBB55_31
LBB55_20:
	mov	w8, #16423                      ; =0x4027
	add	x28, x24, x8
	lsr	x27, x28, #14
Lloh180:
	adrp	x8, _xt_aruns@PAGE
Lloh181:
	ldr	x24, [x8, _xt_aruns@PAGEOFF]
	cmp	x24, #0
	cset	w25, eq
	cbz	x24, LBB55_42
; %bb.21:
	mov	w25, #0                         ; =0x0
	and	x22, x28, #0xffffffffffffc000
Lloh182:
	adrp	x19, _xt_aruns@PAGE
Lloh183:
	add	x19, x19, _xt_aruns@PAGEOFF
                                        ; implicit-def: $x23
LBB55_22:                               ; =>This Inner Loop Header: Depth=1
	ldr	x26, [x24, #8]
	subs	x9, x26, x27
	b.lo	LBB55_27
; %bb.23:                               ;   in Loop: Header=BB55_22 Depth=1
	b.ls	LBB55_25
; %bb.24:                               ;   in Loop: Header=BB55_22 Depth=1
	add	x8, x24, x22
	ldr	x10, [x24]
	stp	x10, x9, [x8]
	b	LBB55_26
LBB55_25:                               ;   in Loop: Header=BB55_22 Depth=1
	ldr	x8, [x24]
LBB55_26:                               ;   in Loop: Header=BB55_22 Depth=1
	str	x8, [x19]
	mov	x0, x24
	mov	x1, x22
	bl	_bzero
	mov	x23, x24
LBB55_27:                               ;   in Loop: Header=BB55_22 Depth=1
	cmp	x26, x27
	b.hs	LBB55_29
; %bb.28:                               ;   in Loop: Header=BB55_22 Depth=1
	ldr	x19, [x19]
	ldr	x24, [x19]
	cmp	x24, #0
	cset	w25, eq
	cbnz	x24, LBB55_22
LBB55_29:
	tbnz	w25, #0, LBB55_43
	b	LBB55_47
LBB55_30:
	mov	w8, #0                          ; =0x0
LBB55_31:
	mov	w9, #16                         ; =0x10
	lsl	x22, x9, x8
	mov	x24, x8
Lloh184:
	adrp	x27, _xt_afree@PAGE
Lloh185:
	add	x27, x27, _xt_afree@PAGEOFF
	ldr	x8, [x27, w8, sxtw #3]
	cbnz	x8, LBB55_63
; %bb.32:
Lloh186:
	adrp	x8, _xt_aruns@PAGE
Lloh187:
	ldr	x23, [x8, _xt_aruns@PAGEOFF]
	cmp	x23, #0
	cset	w25, eq
	cbz	x23, LBB55_51
; %bb.33:
	mov	w25, #0                         ; =0x0
Lloh188:
	adrp	x19, _xt_aruns@PAGE
Lloh189:
	add	x19, x19, _xt_aruns@PAGEOFF
                                        ; implicit-def: $x28
LBB55_34:                               ; =>This Inner Loop Header: Depth=1
	ldr	x26, [x23, #8]
	cbz	x26, LBB55_39
; %bb.35:                               ;   in Loop: Header=BB55_34 Depth=1
	subs	x9, x26, #1
	b.ne	LBB55_37
; %bb.36:                               ;   in Loop: Header=BB55_34 Depth=1
	ldr	x8, [x23]
	b	LBB55_38
LBB55_37:                               ;   in Loop: Header=BB55_34 Depth=1
	add	x8, x23, #4, lsl #12            ; =16384
	str	x9, [x23, #16392]
	ldr	x9, [x23]
	str	x9, [x23, #16384]
LBB55_38:                               ;   in Loop: Header=BB55_34 Depth=1
	str	x8, [x19]
	mov	x0, x23
	mov	w1, #16384                      ; =0x4000
	bl	_bzero
	mov	x28, x23
LBB55_39:                               ;   in Loop: Header=BB55_34 Depth=1
	cbnz	x26, LBB55_52
; %bb.40:                               ;   in Loop: Header=BB55_34 Depth=1
	ldr	x19, [x19]
	ldr	x23, [x19]
	cmp	x23, #0
	cset	w25, eq
	cbnz	x23, LBB55_34
	b	LBB55_52
LBB55_41:
	mov	x23, #0                         ; =0x0
	b	LBB55_65
LBB55_42:
                                        ; implicit-def: $x23
	tbz	w25, #0, LBB55_47
LBB55_43:
	adrp	x19, _xt_atop@PAGE
	ldr	x8, [x19, _xt_atop@PAGEOFF]
	add	x9, x8, x27
Lloh190:
	adrp	x10, _xt_aspan@PAGE
Lloh191:
	ldr	x10, [x10, _xt_aspan@PAGEOFF]
	cmp	x9, x10, lsr #14
	b.ls	LBB55_45
; %bb.44:
	mov	x23, #0                         ; =0x0
	cbnz	x23, LBB55_48
	b	LBB55_56
LBB55_45:
Lloh192:
	adrp	x9, _xt_arena@PAGE
Lloh193:
	ldr	x9, [x9, _xt_arena@PAGEOFF]
	add	x23, x9, x8, lsl #14
	and	x0, x23, #0xffffffffffffff
	and	x1, x28, #0xffffffffffffc000
	mov	w2, #3                          ; =0x3
	bl	_mprotect
	cbz	w0, LBB55_55
; %bb.46:
	mov	x23, #0                         ; =0x0
LBB55_47:
	cbz	x23, LBB55_56
LBB55_48:
	cmp	x28, #4, lsl #12                ; =16384
	ldr	x19, [sp, #24]                  ; 8-byte Folded Reload
	b.lo	LBB55_65
; %bb.49:
Lloh194:
	adrp	x8, _xt_arena@PAGE
Lloh195:
	ldr	x8, [x8, _xt_arena@PAGEOFF]
	sub	x8, x23, x8
	lsr	x9, x8, #14
	add	w8, w9, #1
Lloh196:
	adrp	x10, _xt_amap@PAGE
Lloh197:
	ldr	x10, [x10, _xt_amap@PAGEOFF]
	add	x9, x10, x9, lsl #2
LBB55_50:                               ; =>This Inner Loop Header: Depth=1
	str	w8, [x9], #4
	subs	x27, x27, #1
	b.ne	LBB55_50
	b	LBB55_65
LBB55_51:
                                        ; implicit-def: $x28
LBB55_52:
	tbz	w25, #0, LBB55_59
; %bb.53:
	adrp	x19, _xt_atop@PAGE
	ldr	x8, [x19, _xt_atop@PAGEOFF]
	add	x9, x8, #1
Lloh198:
	adrp	x10, _xt_aspan@PAGE
Lloh199:
	ldr	x10, [x10, _xt_aspan@PAGEOFF]
	cmp	x9, x10, lsr #14
	b.ls	LBB55_57
; %bb.54:
	mov	x28, #0                         ; =0x0
	cbnz	x28, LBB55_60
	b	LBB55_72
LBB55_55:
	ldr	x8, [x19, _xt_atop@PAGEOFF]
	add	x8, x8, x27
	str	x8, [x19, _xt_atop@PAGEOFF]
	cbnz	x23, LBB55_48
LBB55_56:
	ldr	x19, [sp, #24]                  ; 8-byte Folded Reload
	b	LBB55_65
LBB55_57:
Lloh200:
	adrp	x9, _xt_arena@PAGE
Lloh201:
	ldr	x9, [x9, _xt_arena@PAGEOFF]
	add	x28, x9, x8, lsl #14
	and	x0, x28, #0xffffffffffffff
	mov	w1, #16384                      ; =0x4000
	mov	w2, #3                          ; =0x3
	bl	_mprotect
	cbz	w0, LBB55_71
; %bb.58:
	mov	x28, #0                         ; =0x0
LBB55_59:
	cbz	x28, LBB55_72
LBB55_60:
	orr	w8, w22, #0x80000000
Lloh202:
	adrp	x9, _xt_amap@PAGE
Lloh203:
	ldr	x9, [x9, _xt_amap@PAGEOFF]
Lloh204:
	adrp	x10, _xt_arena@PAGE
Lloh205:
	ldr	x10, [x10, _xt_arena@PAGEOFF]
	sub	x10, x28, x10
	lsr	x10, x10, #12
	and	x10, x10, #0xffffffffffffc
	str	w8, [x9, x10]
	sub	x8, x28, x22
	mov	w9, #16384                      ; =0x4000
	ldr	x19, [sp, #24]                  ; 8-byte Folded Reload
LBB55_61:                               ; =>This Inner Loop Header: Depth=1
	ldr	x10, [x27, w24, sxtw #3]
	add	x11, x8, x9
	str	x10, [x11]
	str	x11, [x27, w24, sxtw #3]
	subs	x9, x9, x22
	b.ne	LBB55_61
; %bb.62:
	mov	w8, #0                          ; =0x0
	cbz	x28, LBB55_73
LBB55_63:
	ldr	x23, [x27, w24, sxtw #3]
	ldr	x8, [x23]
	str	x8, [x27, w24, sxtw #3]
	mov	x0, x23
	mov	x1, x22
	bl	_bzero
	mov	w8, #0                          ; =0x0
LBB55_64:
	orr	w8, w8, #0x2
	cmp	w8, #2
	b.ne	LBB55_69
LBB55_65:
Lloh206:
	adrp	x8, __xt_threads_active@PAGE
Lloh207:
	ldr	w8, [x8, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB55_67
; %bb.66:
Lloh208:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh209:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB55_67:
	cbz	x23, LBB55_70
LBB55_68:
	mov	x8, #20290                      ; =0x4f42
	movk	x8, #22612, lsl #16
	movk	x8, #1, lsl #32
	stp	xzr, x8, [x23, #24]
	stp	x19, x21, [x23]
	add	x0, x23, #40
	str	x20, [x23, #16]
	ldp	x29, x30, [sp, #112]            ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #96]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #80]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #64]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #48]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp, #32]             ; 16-byte Folded Reload
	add	sp, sp, #128
	ret
LBB55_69:
                                        ; implicit-def: $x23
	cbnz	x23, LBB55_68
LBB55_70:
	mov	x0, x21
	mov	x1, x19
	mov	x2, x20
	ldp	x29, x30, [sp, #112]            ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #96]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #80]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #64]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #48]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp, #32]             ; 16-byte Folded Reload
	add	sp, sp, #128
	b	__xtc_alloc
LBB55_71:
	ldr	x8, [x19, _xt_atop@PAGEOFF]
	add	x8, x8, #1
	str	x8, [x19, _xt_atop@PAGEOFF]
	cbnz	x28, LBB55_60
LBB55_72:
	mov	w8, #2                          ; =0x2
	ldr	x19, [sp, #24]                  ; 8-byte Folded Reload
	cbnz	x28, LBB55_63
LBB55_73:
	mov	x23, #0                         ; =0x0
	b	LBB55_64
LBB55_74:
Lloh210:
	adrp	x8, ___stderrp@GOTPAGE
Lloh211:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh212:
	ldr	x0, [x8]
	stp	x21, x19, [sp]
Lloh213:
	adrp	x1, l_.str.21@PAGE
Lloh214:
	add	x1, x1, l_.str.21@PAGEOFF
	bl	_fprintf
	bl	_abort
	.loh AdrpLdr	Lloh170, Lloh171
	.loh AdrpAdd	Lloh172, Lloh173
	.loh AdrpLdr	Lloh174, Lloh175
	.loh AdrpAdd	Lloh176, Lloh177
	.loh AdrpAdd	Lloh178, Lloh179
	.loh AdrpLdr	Lloh180, Lloh181
	.loh AdrpAdd	Lloh182, Lloh183
	.loh AdrpAdd	Lloh184, Lloh185
	.loh AdrpLdr	Lloh186, Lloh187
	.loh AdrpAdd	Lloh188, Lloh189
	.loh AdrpLdr	Lloh190, Lloh191
	.loh AdrpLdr	Lloh192, Lloh193
	.loh AdrpLdr	Lloh196, Lloh197
	.loh AdrpLdr	Lloh194, Lloh195
	.loh AdrpLdr	Lloh198, Lloh199
	.loh AdrpLdr	Lloh200, Lloh201
	.loh AdrpLdr	Lloh204, Lloh205
	.loh AdrpLdr	Lloh202, Lloh203
	.loh AdrpLdr	Lloh206, Lloh207
	.loh AdrpAdd	Lloh208, Lloh209
	.loh AdrpAdd	Lloh213, Lloh214
	.loh AdrpLdrGotLdr	Lloh210, Lloh211, Lloh212
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_ca_elem_check             ; -- Begin function _xtc_ca_elem_check
	.p2align	2
__xtc_ca_elem_check:                    ; @_xtc_ca_elem_check
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB56_6
; %bb.1:
	and	x8, x0, #0x7fffffffffffffff
Lloh215:
	adrp	x9, _xt_arena@PAGE
Lloh216:
	ldr	x9, [x9, _xt_arena@PAGEOFF]
	cmp	x9, #0
	ccmp	x8, x9, #0, ne
	b.lo	LBB56_7
; %bb.2:
Lloh217:
	adrp	x10, _xt_aspan@PAGE
Lloh218:
	ldr	x10, [x10, _xt_aspan@PAGEOFF]
	add	x10, x10, x9
	cmp	x8, x10
	b.hs	LBB56_7
; %bb.3:
	sub	x10, x8, x9
Lloh219:
	adrp	x11, _xt_amap@PAGE
Lloh220:
	ldr	x11, [x11, _xt_amap@PAGEOFF]
	lsr	x12, x10, #12
	and	x12, x12, #0xffffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, LBB56_7
; %bb.4:
	tbz	w11, #31, LBB56_6
; %bb.5:
	and	x11, x11, #0x7fffffff
	and	x10, x10, #0xffffffffffffc000
	sub	x9, x8, x9
	sub	x9, x9, x10
	udiv	x10, x9, x11
	msub	x9, x10, x11, x9
	cmp	x8, x9
	b.eq	LBB56_7
LBB56_6:
	ret
LBB56_7:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	bl	__xtc_ca_elem_check.cold.1
	.loh AdrpLdr	Lloh215, Lloh216
	.loh AdrpLdr	Lloh217, Lloh218
	.loh AdrpLdr	Lloh219, Lloh220
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_classarray_block          ; -- Begin function _xtc_classarray_block
	.p2align	2
__xtc_classarray_block:                 ; @_xtc_classarray_block
	.cfi_startproc
; %bb.0:
Lloh221:
	adrp	x8, _xt_arena@PAGE
Lloh222:
	ldr	x8, [x8, _xt_arena@PAGEOFF]
	cbz	x8, LBB57_7
; %bb.1:
	and	x9, x0, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	LBB57_6
; %bb.2:
Lloh223:
	adrp	x11, _xt_aspan@PAGE
Lloh224:
	ldr	x11, [x11, _xt_aspan@PAGEOFF]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	LBB57_6
; %bb.3:
Lloh225:
	adrp	x11, _xt_amap@PAGE
Lloh226:
	ldr	x11, [x11, _xt_amap@PAGEOFF]
	lsr	x12, x10, #12
	and	x12, x12, #0xffffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, LBB57_6
; %bb.4:
	tbnz	w11, #31, LBB57_8
; %bb.5:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #14
	b	LBB57_7
LBB57_6:
	mov	x8, #0                          ; =0x0
LBB57_7:
	add	x9, x8, #40
	cmp	x8, #0
	csel	x0, xzr, x9, eq
	ret
LBB57_8:
	and	x11, x11, #0x7fffffff
	and	x10, x10, #0xffffffffffffc000
	sub	x8, x9, x8
	sub	x8, x8, x10
	udiv	x10, x8, x11
	neg	x8, x8
	madd	x8, x10, x11, x8
	add	x8, x9, x8
	b	LBB57_7
	.loh AdrpLdr	Lloh221, Lloh222
	.loh AdrpLdr	Lloh223, Lloh224
	.loh AdrpLdr	Lloh225, Lloh226
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_retain_tagged             ; -- Begin function _xtc_retain_tagged
	.p2align	2
__xtc_retain_tagged:                    ; @_xtc_retain_tagged
	.cfi_startproc
; %bb.0:
Lloh227:
	adrp	x8, _xt_arena@PAGE
Lloh228:
	ldr	x8, [x8, _xt_arena@PAGEOFF]
	cbz	x8, LBB58_9
; %bb.1:
	and	x9, x0, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	LBB58_7
; %bb.2:
Lloh229:
	adrp	x11, _xt_aspan@PAGE
Lloh230:
	ldr	x11, [x11, _xt_aspan@PAGEOFF]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	LBB58_7
; %bb.3:
Lloh231:
	adrp	x11, _xt_amap@PAGE
Lloh232:
	ldr	x11, [x11, _xt_amap@PAGEOFF]
	lsr	x12, x10, #12
	and	x12, x12, #0xffffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, LBB58_8
; %bb.4:
	tbnz	w11, #31, LBB58_12
; %bb.5:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #14
	cbnz	x8, LBB58_10
LBB58_6:
	ret
LBB58_7:
	mov	x8, #0                          ; =0x0
	cbnz	x8, LBB58_10
	b	LBB58_6
LBB58_8:
	mov	x8, #0                          ; =0x0
LBB58_9:
	cbz	x8, LBB58_6
LBB58_10:
	ldr	w9, [x8, #36]
	cbz	w9, LBB58_6
; %bb.11:
	add	x8, x8, #36
	mov	w9, #1                          ; =0x1
	ldaddl	w9, w8, [x8]
	ret
LBB58_12:
	and	x11, x11, #0x7fffffff
	and	x10, x10, #0xffffffffffffc000
	sub	x8, x9, x8
	sub	x8, x8, x10
	udiv	x10, x8, x11
	neg	x8, x8
	madd	x8, x10, x11, x8
	add	x8, x9, x8
	cbnz	x8, LBB58_10
	b	LBB58_6
	.loh AdrpLdr	Lloh227, Lloh228
	.loh AdrpLdr	Lloh229, Lloh230
	.loh AdrpLdr	Lloh231, Lloh232
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_release_tagged            ; -- Begin function _xtc_release_tagged
	.p2align	2
__xtc_release_tagged:                   ; @_xtc_release_tagged
	.cfi_startproc
; %bb.0:
Lloh233:
	adrp	x8, _xt_arena@PAGE
Lloh234:
	ldr	x8, [x8, _xt_arena@PAGEOFF]
	cbz	x8, LBB59_7
; %bb.1:
	and	x9, x0, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	LBB59_6
; %bb.2:
Lloh235:
	adrp	x11, _xt_aspan@PAGE
Lloh236:
	ldr	x11, [x11, _xt_aspan@PAGEOFF]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	LBB59_6
; %bb.3:
Lloh237:
	adrp	x11, _xt_amap@PAGE
Lloh238:
	ldr	x11, [x11, _xt_amap@PAGEOFF]
	lsr	x12, x10, #12
	and	x12, x12, #0xffffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, LBB59_6
; %bb.4:
	tbnz	w11, #31, LBB59_12
; %bb.5:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #14
	b	LBB59_7
LBB59_6:
	mov	x8, #0                          ; =0x0
LBB59_7:
	add	x9, x8, #40
	cmp	x8, #0
	csel	x0, xzr, x9, eq
	cbz	x8, LBB59_11
; %bb.8:
	ldur	w8, [x0, #-4]
	cbz	w8, LBB59_11
; %bb.9:
	sub	x8, x0, #4
	mov	w9, #-1                         ; =0xffffffff
	ldaddal	w9, w8, [x8]
	cmp	w8, #1
	b.ne	LBB59_11
; %bb.10:
	b	__xtc_dealloc
LBB59_11:
	ret
LBB59_12:
	and	x11, x11, #0x7fffffff
	and	x10, x10, #0xffffffffffffc000
	sub	x8, x9, x8
	sub	x8, x8, x10
	udiv	x10, x8, x11
	neg	x8, x8
	madd	x8, x10, x11, x8
	add	x8, x9, x8
	b	LBB59_7
	.loh AdrpLdr	Lloh233, Lloh234
	.loh AdrpLdr	Lloh235, Lloh236
	.loh AdrpLdr	Lloh237, Lloh238
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_retain_tagged_regs        ; -- Begin function _xtc_retain_tagged_regs
	.p2align	2
__xtc_retain_tagged_regs:               ; @_xtc_retain_tagged_regs
	.cfi_startproc
; %bb.0:
	; InlineAsm Start
	stp	x29, x30, [sp, #-96]!
	mov	x29, sp
	stp	x0, x1, [sp, #16]
	stp	x2, x3, [sp, #32]
	stp	x4, x5, [sp, #48]
	stp	x6, x7, [sp, #64]
	stp	x8, x9, [sp, #80]
	stp	x10, x11, [sp, #-96]!
	stp	x12, x13, [sp, #16]
	stp	x14, x15, [sp, #32]
	stp	x16, x17, [sp, #48]
	str	x18, [sp, #64]
	stp	q0, q1, [sp, #-128]!
	stp	q2, q3, [sp, #32]
	stp	q4, q5, [sp, #64]
	stp	q6, q7, [sp, #96]
	stp	q16, q17, [sp, #-256]!
	stp	q18, q19, [sp, #32]
	stp	q20, q21, [sp, #64]
	stp	q22, q23, [sp, #96]
	stp	q24, q25, [sp, #128]
	stp	q26, q27, [sp, #160]
	stp	q28, q29, [sp, #192]
	stp	q30, q31, [sp, #224]
	bl	__xtc_retain_tagged
	ldp	q24, q25, [sp, #128]
	ldp	q26, q27, [sp, #160]
	ldp	q28, q29, [sp, #192]
	ldp	q30, q31, [sp, #224]
	ldp	q18, q19, [sp, #32]
	ldp	q20, q21, [sp, #64]
	ldp	q22, q23, [sp, #96]
	ldp	q16, q17, [sp], #256
	ldp	q2, q3, [sp, #32]
	ldp	q4, q5, [sp, #64]
	ldp	q6, q7, [sp, #96]
	ldp	q0, q1, [sp], #128
	ldp	x12, x13, [sp, #16]
	ldp	x14, x15, [sp, #32]
	ldp	x16, x17, [sp, #48]
	ldr	x18, [sp, #64]
	ldp	x10, x11, [sp], #96
	ldp	x0, x1, [sp, #16]
	ldp	x2, x3, [sp, #32]
	ldp	x4, x5, [sp, #48]
	ldp	x6, x7, [sp, #64]
	ldp	x8, x9, [sp, #80]
	ldp	x29, x30, [sp], #96
	ret

	; InlineAsm End
	brk	#0x1
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_weak_register             ; -- Begin function _xtc_weak_register
	.p2align	2
__xtc_weak_register:                    ; @_xtc_weak_register
	.cfi_startproc
; %bb.0:
	stp	x24, x23, [sp, #-64]!           ; 16-byte Folded Spill
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 64
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	mov	x20, x1
	mov	x19, x0
	cbz	x1, LBB61_10
; %bb.1:
	tbz	x20, #63, LBB61_10
; %bb.2:
Lloh239:
	adrp	x8, _xt_arena@PAGE
Lloh240:
	ldr	x8, [x8, _xt_arena@PAGEOFF]
	cbz	x8, LBB61_9
; %bb.3:
	and	x9, x20, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	LBB61_8
; %bb.4:
Lloh241:
	adrp	x11, _xt_aspan@PAGE
Lloh242:
	ldr	x11, [x11, _xt_aspan@PAGEOFF]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	LBB61_8
; %bb.5:
Lloh243:
	adrp	x11, _xt_amap@PAGE
Lloh244:
	ldr	x11, [x11, _xt_amap@PAGEOFF]
	lsr	x12, x10, #12
	and	x12, x12, #0xffffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, LBB61_8
; %bb.6:
	tbnz	w11, #31, LBB61_50
; %bb.7:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #14
	b	LBB61_9
LBB61_8:
	mov	x8, #0                          ; =0x0
LBB61_9:
	add	x9, x8, #40
	cmp	x8, #0
	csel	x20, xzr, x9, eq
LBB61_10:
	cmp	x20, #16, lsl #12               ; =65536
	b.lo	LBB61_18
; %bb.11:
	ldur	w8, [x20, #-4]
	lsr	w8, w8, #30
	cmp	w8, #3
	b.lo	LBB61_18
; %bb.12:
	mov	w8, #256                        ; =0x100
                                        ; implicit-def: $x0
	b	LBB61_15
LBB61_13:                               ;   in Loop: Header=BB61_15 Depth=1
	mov	x0, x20
	cmp	w9, #2
	b.ls	LBB61_17
LBB61_14:                               ;   in Loop: Header=BB61_15 Depth=1
	subs	w8, w8, #1
	b.eq	LBB61_18
LBB61_15:                               ; =>This Inner Loop Header: Depth=1
	ldur	w9, [x20, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	LBB61_13
; %bb.16:                               ;   in Loop: Header=BB61_15 Depth=1
	ldur	w10, [x20, #-8]
	sub	x20, x20, x10
	cmp	w9, #2
	b.hi	LBB61_14
LBB61_17:
	mov	x20, x0
LBB61_18:
	adrp	x22, __xt_threads_active@PAGE
	ldr	w8, [x22, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB61_20
; %bb.19:
Lloh245:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh246:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB61_20:
	mov	x8, x19
	ldr	x9, [x8, #-16]!
	cbz	x9, LBB61_25
; %bb.21:
	ldr	x10, [x9]
	cmp	x10, x19
	b.ne	LBB61_24
; %bb.22:
	ldur	x10, [x19, #-8]
	str	x10, [x9]
	cbz	x10, LBB61_24
; %bb.23:
	stur	x9, [x10, #-16]
LBB61_24:
	stp	xzr, xzr, [x8]
LBB61_25:
	cbz	x20, LBB61_29
; %bb.26:
	ldur	w8, [x20, #-8]
	and	w9, w8, #0xfffffffe
	mov	w10, #20302                     ; =0x4f4e
	movk	w10, #22612, lsl #16
	cmp	w9, w10
	b.eq	LBB61_36
; %bb.27:
	mov	w8, #20290                      ; =0x4f42
	movk	w8, #22612, lsl #16
	cmp	w9, w8
	b.ne	LBB61_29
; %bb.28:
	sub	x21, x20, #16
	cbnz	x21, LBB61_30
	b	LBB61_33
LBB61_29:
	mov	x21, #0                         ; =0x0
	cbz	x21, LBB61_33
LBB61_30:
	ldr	x8, [x21]
	mov	x9, x19
	str	x8, [x9, #-8]!
	stur	x21, [x9, #-8]
	cbz	x8, LBB61_32
; %bb.31:
	stur	x9, [x8, #-16]
LBB61_32:
	str	x19, [x21]
LBB61_33:
	ldr	w8, [x22, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB61_35
; %bb.34:
Lloh247:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh248:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB61_35:
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	ret
LBB61_36:
	mov	w23, #20303                     ; =0x4f4f
	movk	w23, #22612, lsl #16
	cmp	w8, w23
	b.ne	LBB61_42
; %bb.37:
Lloh249:
	adrp	x8, _xt_wtab_cap@PAGE
Lloh250:
	ldr	x8, [x8, _xt_wtab_cap@PAGEOFF]
	cbz	x8, LBB61_49
; %bb.38:
	lsr	x9, x20, #3
	eor	x9, x9, x20, lsr #20
	mov	w10, #54459                     ; =0xd4bb
	movk	w10, #60762, lsl #16
	mul	x9, x9, x10
	eor	x9, x9, x9, lsr #11
	sub	x8, x8, #1
	and	x9, x8, x9
Lloh251:
	adrp	x10, _xt_wtab@PAGE
Lloh252:
	ldr	x10, [x10, _xt_wtab@PAGEOFF]
	mov	w12, #1                         ; =0x1
                                        ; implicit-def: $x11
LBB61_39:                               ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9, lsl #4
	ldr	x14, [x13]
	add	x15, x9, #1
	and	x15, x15, x8
	cmp	x14, #0
	csel	x15, x9, x15, eq
	csel	x11, xzr, x11, eq
	csel	w16, wzr, w12, eq
	cmp	x14, x20
	csel	x9, x9, x15, eq
	csel	x11, x13, x11, eq
	csel	w13, wzr, w16, eq
	tbnz	w13, #0, LBB61_39
; %bb.40:
	cbz	x11, LBB61_43
LBB61_41:
	ldr	x21, [x11, #8]
	cbnz	x21, LBB61_30
	b	LBB61_33
LBB61_42:
	mov	x11, #0                         ; =0x0
	cbnz	x11, LBB61_41
LBB61_43:
	adrp	x24, _xt_wcell_free@PAGE
	ldr	x8, [x24, _xt_wcell_free@PAGEOFF]
	cbnz	x8, LBB61_48
; %bb.44:
	mov	w0, #512                        ; =0x200
	mov	w1, #8                          ; =0x8
	bl	_calloc
	cbz	x0, LBB61_51
; %bb.45:
	mov	x8, #0                          ; =0x0
LBB61_46:                               ; =>This Inner Loop Header: Depth=1
	add	x9, x0, x8
	add	x10, x9, #8
	str	x10, [x9]
	add	x8, x8, #8
	cmp	x8, #4088
	b.ne	LBB61_46
; %bb.47:
	str	xzr, [x0, #4088]
	str	x0, [x24, _xt_wcell_free@PAGEOFF]
LBB61_48:
	ldr	x21, [x24, _xt_wcell_free@PAGEOFF]
	ldr	x8, [x21]
	str	x8, [x24, _xt_wcell_free@PAGEOFF]
	str	xzr, [x21]
	mov	x0, x20
	mov	x1, x21
	bl	_xt_wtab_put
	stur	w23, [x20, #-8]
	cbnz	x21, LBB61_30
	b	LBB61_33
LBB61_49:
	mov	x11, #0                         ; =0x0
	cbnz	x11, LBB61_41
	b	LBB61_43
LBB61_50:
	and	x11, x11, #0x7fffffff
	and	x10, x10, #0xffffffffffffc000
	sub	x8, x9, x8
	sub	x8, x8, x10
	udiv	x10, x8, x11
	neg	x8, x8
	madd	x8, x10, x11, x8
	add	x8, x9, x8
	b	LBB61_9
LBB61_51:
	bl	__xtc_weak_register.cold.1
	.loh AdrpLdr	Lloh239, Lloh240
	.loh AdrpLdr	Lloh241, Lloh242
	.loh AdrpLdr	Lloh243, Lloh244
	.loh AdrpAdd	Lloh245, Lloh246
	.loh AdrpAdd	Lloh247, Lloh248
	.loh AdrpLdr	Lloh249, Lloh250
	.loh AdrpLdr	Lloh251, Lloh252
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_weak_load                 ; -- Begin function _xtc_weak_load
	.p2align	2
__xtc_weak_load:                        ; @_xtc_weak_load
	.cfi_startproc
; %bb.0:
	ldr	x0, [x0]
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__putc                          ; -- Begin function _putc
	.p2align	2
__putc:                                 ; @_putc
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	strb	w0, [sp, #15]
	add	x1, sp, #15
	mov	w0, #1                          ; =0x1
	mov	w2, #1                          ; =0x1
	bl	_write
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_pf                        ; -- Begin function _xtc_pf
	.p2align	2
__xtc_pf:                               ; @_xtc_pf
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #112
	stp	x20, x19, [sp, #80]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #96]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 112
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	fcvt	d0, s0
	str	d0, [sp]
Lloh253:
	adrp	x2, l_.str.3@PAGE
Lloh254:
	add	x2, x2, l_.str.3@PAGEOFF
	add	x19, sp, #16
	add	x0, sp, #16
	mov	w1, #64                         ; =0x40
	bl	_snprintf
	mov	x8, #0                          ; =0x0
LBB64_1:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, LBB64_1
; %bb.2:
	sub	x2, x8, #1
	add	x1, sp, #16
	mov	w0, #1                          ; =0x1
	bl	_write
	ldp	x29, x30, [sp, #96]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #80]             ; 16-byte Folded Reload
	add	sp, sp, #112
	ret
	.loh AdrpAdd	Lloh253, Lloh254
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_pd                        ; -- Begin function _xtc_pd
	.p2align	2
__xtc_pd:                               ; @_xtc_pd
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #112
	stp	x20, x19, [sp, #80]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #96]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 112
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	str	d0, [sp]
Lloh255:
	adrp	x2, l_.str.4@PAGE
Lloh256:
	add	x2, x2, l_.str.4@PAGEOFF
	add	x19, sp, #16
	add	x0, sp, #16
	mov	w1, #64                         ; =0x40
	bl	_snprintf
	mov	x8, #0                          ; =0x0
LBB65_1:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, LBB65_1
; %bb.2:
	sub	x2, x8, #1
	add	x1, sp, #16
	mov	w0, #1                          ; =0x1
	bl	_write
	ldp	x29, x30, [sp, #96]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #80]             ; 16-byte Folded Reload
	add	sp, sp, #112
	ret
	.loh AdrpAdd	Lloh255, Lloh256
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_pfp                       ; -- Begin function _xtc_pfp
	.p2align	2
__xtc_pfp:                              ; @_xtc_pfp
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #112
	stp	x20, x19, [sp, #80]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #96]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 112
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	fcvt	d0, s0
	cbz	w0, LBB66_7
; %bb.1:
	add	w8, w0, #1
	str	d0, [sp, #8]
	str	x8, [sp]
Lloh257:
	adrp	x2, l_.str.24@PAGE
Lloh258:
	add	x2, x2, l_.str.24@PAGEOFF
	add	x19, sp, #16
	add	x0, sp, #16
	mov	w1, #64                         ; =0x40
	bl	_snprintf
	mov	x8, #0                          ; =0x0
LBB66_2:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, LBB66_2
; %bb.3:
	cmp	x8, #1
	b.eq	LBB66_5
; %bb.4:
	add	x9, sp, #16
	add	x8, x9, x8
	sturb	wzr, [x8, #-2]
LBB66_5:
	mov	x8, #0                          ; =0x0
	add	x9, sp, #16
LBB66_6:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w10, [x9, x8]
	add	x8, x8, #1
	cbnz	w10, LBB66_6
	b	LBB66_9
LBB66_7:
	str	d0, [sp]
Lloh259:
	adrp	x2, l_.str.3@PAGE
Lloh260:
	add	x2, x2, l_.str.3@PAGEOFF
	add	x19, sp, #16
	add	x0, sp, #16
	mov	w1, #64                         ; =0x40
	bl	_snprintf
	mov	x8, #0                          ; =0x0
LBB66_8:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, LBB66_8
LBB66_9:
	sub	x2, x8, #1
	add	x1, sp, #16
	mov	w0, #1                          ; =0x1
	bl	_write
	ldp	x29, x30, [sp, #96]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #80]             ; 16-byte Folded Reload
	add	sp, sp, #112
	ret
	.loh AdrpAdd	Lloh257, Lloh258
	.loh AdrpAdd	Lloh259, Lloh260
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_pdp                       ; -- Begin function _xtc_pdp
	.p2align	2
__xtc_pdp:                              ; @_xtc_pdp
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #112
	stp	x20, x19, [sp, #80]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #96]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 112
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	cbz	w0, LBB67_7
; %bb.1:
	add	w8, w0, #1
	str	d0, [sp, #8]
	str	x8, [sp]
Lloh261:
	adrp	x2, l_.str.24@PAGE
Lloh262:
	add	x2, x2, l_.str.24@PAGEOFF
	add	x19, sp, #16
	add	x0, sp, #16
	mov	w1, #64                         ; =0x40
	bl	_snprintf
	mov	x8, #0                          ; =0x0
LBB67_2:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, LBB67_2
; %bb.3:
	cmp	x8, #1
	b.eq	LBB67_5
; %bb.4:
	add	x9, sp, #16
	add	x8, x9, x8
	sturb	wzr, [x8, #-2]
LBB67_5:
	mov	x8, #0                          ; =0x0
	add	x9, sp, #16
LBB67_6:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w10, [x9, x8]
	add	x8, x8, #1
	cbnz	w10, LBB67_6
	b	LBB67_9
LBB67_7:
	str	d0, [sp]
Lloh263:
	adrp	x2, l_.str.4@PAGE
Lloh264:
	add	x2, x2, l_.str.4@PAGEOFF
	add	x19, sp, #16
	add	x0, sp, #16
	mov	w1, #64                         ; =0x40
	bl	_snprintf
	mov	x8, #0                          ; =0x0
LBB67_8:                                ; =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, LBB67_8
LBB67_9:
	sub	x2, x8, #1
	add	x1, sp, #16
	mov	w0, #1                          ; =0x1
	bl	_write
	ldp	x29, x30, [sp, #96]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #80]             ; 16-byte Folded Reload
	add	sp, sp, #112
	ret
	.loh AdrpAdd	Lloh261, Lloh262
	.loh AdrpAdd	Lloh263, Lloh264
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_sqrtf                      ; -- Begin function _xm_sqrtf
	.p2align	2
__xm_sqrtf:                             ; @_xm_sqrtf
	.cfi_startproc
; %bb.0:
	fsqrt	s0, s0
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_sqrt                       ; -- Begin function _xm_sqrt
	.p2align	2
__xm_sqrt:                              ; @_xm_sqrt
	.cfi_startproc
; %bb.0:
	fsqrt	d0, d0
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_sinf                       ; -- Begin function _xm_sinf
	.p2align	2
__xm_sinf:                              ; @_xm_sinf
	.cfi_startproc
; %bb.0:
	b	_sinf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_sin                        ; -- Begin function _xm_sin
	.p2align	2
__xm_sin:                               ; @_xm_sin
	.cfi_startproc
; %bb.0:
	b	_sin
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_cosf                       ; -- Begin function _xm_cosf
	.p2align	2
__xm_cosf:                              ; @_xm_cosf
	.cfi_startproc
; %bb.0:
	b	_cosf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_cos                        ; -- Begin function _xm_cos
	.p2align	2
__xm_cos:                               ; @_xm_cos
	.cfi_startproc
; %bb.0:
	b	_cos
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_tanf                       ; -- Begin function _xm_tanf
	.p2align	2
__xm_tanf:                              ; @_xm_tanf
	.cfi_startproc
; %bb.0:
	b	_tanf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_tan                        ; -- Begin function _xm_tan
	.p2align	2
__xm_tan:                               ; @_xm_tan
	.cfi_startproc
; %bb.0:
	b	_tan
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_atanf                      ; -- Begin function _xm_atanf
	.p2align	2
__xm_atanf:                             ; @_xm_atanf
	.cfi_startproc
; %bb.0:
	b	_atanf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_atan                       ; -- Begin function _xm_atan
	.p2align	2
__xm_atan:                              ; @_xm_atan
	.cfi_startproc
; %bb.0:
	b	_atan
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_lnf                        ; -- Begin function _xm_lnf
	.p2align	2
__xm_lnf:                               ; @_xm_lnf
	.cfi_startproc
; %bb.0:
	b	_logf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_ln                         ; -- Begin function _xm_ln
	.p2align	2
__xm_ln:                                ; @_xm_ln
	.cfi_startproc
; %bb.0:
	b	_log
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_expf                       ; -- Begin function _xm_expf
	.p2align	2
__xm_expf:                              ; @_xm_expf
	.cfi_startproc
; %bb.0:
	b	_expf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_exp                        ; -- Begin function _xm_exp
	.p2align	2
__xm_exp:                               ; @_xm_exp
	.cfi_startproc
; %bb.0:
	b	_exp
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_powf                       ; -- Begin function _xm_powf
	.p2align	2
__xm_powf:                              ; @_xm_powf
	.cfi_startproc
; %bb.0:
	b	_powf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_pow                        ; -- Begin function _xm_pow
	.p2align	2
__xm_pow:                               ; @_xm_pow
	.cfi_startproc
; %bb.0:
	b	_pow
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_asinf                      ; -- Begin function _xm_asinf
	.p2align	2
__xm_asinf:                             ; @_xm_asinf
	.cfi_startproc
; %bb.0:
	b	_asinf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_asin                       ; -- Begin function _xm_asin
	.p2align	2
__xm_asin:                              ; @_xm_asin
	.cfi_startproc
; %bb.0:
	b	_asin
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_acosf                      ; -- Begin function _xm_acosf
	.p2align	2
__xm_acosf:                             ; @_xm_acosf
	.cfi_startproc
; %bb.0:
	b	_acosf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_acos                       ; -- Begin function _xm_acos
	.p2align	2
__xm_acos:                              ; @_xm_acos
	.cfi_startproc
; %bb.0:
	b	_acos
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_atan2f                     ; -- Begin function _xm_atan2f
	.p2align	2
__xm_atan2f:                            ; @_xm_atan2f
	.cfi_startproc
; %bb.0:
	b	_atan2f
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_atan2                      ; -- Begin function _xm_atan2
	.p2align	2
__xm_atan2:                             ; @_xm_atan2
	.cfi_startproc
; %bb.0:
	b	_atan2
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_sinhf                      ; -- Begin function _xm_sinhf
	.p2align	2
__xm_sinhf:                             ; @_xm_sinhf
	.cfi_startproc
; %bb.0:
	b	_sinhf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_sinh                       ; -- Begin function _xm_sinh
	.p2align	2
__xm_sinh:                              ; @_xm_sinh
	.cfi_startproc
; %bb.0:
	b	_sinh
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_coshf                      ; -- Begin function _xm_coshf
	.p2align	2
__xm_coshf:                             ; @_xm_coshf
	.cfi_startproc
; %bb.0:
	b	_coshf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_cosh                       ; -- Begin function _xm_cosh
	.p2align	2
__xm_cosh:                              ; @_xm_cosh
	.cfi_startproc
; %bb.0:
	b	_cosh
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_tanhf                      ; -- Begin function _xm_tanhf
	.p2align	2
__xm_tanhf:                             ; @_xm_tanhf
	.cfi_startproc
; %bb.0:
	b	_tanhf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_tanh                       ; -- Begin function _xm_tanh
	.p2align	2
__xm_tanh:                              ; @_xm_tanh
	.cfi_startproc
; %bb.0:
	b	_tanh
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_log10f                     ; -- Begin function _xm_log10f
	.p2align	2
__xm_log10f:                            ; @_xm_log10f
	.cfi_startproc
; %bb.0:
	b	_log10f
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_log10                      ; -- Begin function _xm_log10
	.p2align	2
__xm_log10:                             ; @_xm_log10
	.cfi_startproc
; %bb.0:
	b	_log10
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_log2f                      ; -- Begin function _xm_log2f
	.p2align	2
__xm_log2f:                             ; @_xm_log2f
	.cfi_startproc
; %bb.0:
	b	_log2f
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_log2                       ; -- Begin function _xm_log2
	.p2align	2
__xm_log2:                              ; @_xm_log2
	.cfi_startproc
; %bb.0:
	b	_log2
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_hypotf                     ; -- Begin function _xm_hypotf
	.p2align	2
__xm_hypotf:                            ; @_xm_hypotf
	.cfi_startproc
; %bb.0:
	b	_hypotf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_hypot                      ; -- Begin function _xm_hypot
	.p2align	2
__xm_hypot:                             ; @_xm_hypot
	.cfi_startproc
; %bb.0:
	b	_hypot
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_cbrtf                      ; -- Begin function _xm_cbrtf
	.p2align	2
__xm_cbrtf:                             ; @_xm_cbrtf
	.cfi_startproc
; %bb.0:
	b	_cbrtf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_cbrt                       ; -- Begin function _xm_cbrt
	.p2align	2
__xm_cbrt:                              ; @_xm_cbrt
	.cfi_startproc
; %bb.0:
	b	_cbrt
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_fmodf                      ; -- Begin function _xm_fmodf
	.p2align	2
__xm_fmodf:                             ; @_xm_fmodf
	.cfi_startproc
; %bb.0:
	b	_fmodf
	.cfi_endproc
                                        ; -- End function
	.globl	__xm_fmod                       ; -- Begin function _xm_fmod
	.p2align	2
__xm_fmod:                              ; @_xm_fmod
	.cfi_startproc
; %bb.0:
	b	_fmod
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_srand                      ; -- Begin function _xt_srand
	.p2align	2
__xt_srand:                             ; @_xt_srand
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	bl	_srandom
	mov	w8, #1                          ; =0x1
	adrp	x9, _xt_rand_seeded@PAGE
	strb	w8, [x9, _xt_rand_seeded@PAGEOFF]
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_rand_u32                   ; -- Begin function _xt_rand_u32
	.p2align	2
__xt_rand_u32:                          ; @_xt_rand_u32
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	adrp	x19, _xt_rand_seeded@PAGE
	ldrb	w8, [x19, _xt_rand_seeded@PAGEOFF]
	tbnz	w8, #0, LBB107_2
; %bb.1:
	mov	w20, #1                         ; =0x1
	mov	w0, #1                          ; =0x1
	bl	_srandom
	strb	w20, [x19, _xt_rand_seeded@PAGEOFF]
LBB107_2:
	bl	_random
	mov	x19, x0
	bl	_random
	eor	w0, w0, w19, lsl #16
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_rand_f                     ; -- Begin function _xt_rand_f
	.p2align	2
__xt_rand_f:                            ; @_xt_rand_f
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	adrp	x19, _xt_rand_seeded@PAGE
	ldrb	w8, [x19, _xt_rand_seeded@PAGEOFF]
	tbnz	w8, #0, LBB108_2
; %bb.1:
	mov	w20, #1                         ; =0x1
	mov	w0, #1                          ; =0x1
	bl	_srandom
	strb	w20, [x19, _xt_rand_seeded@PAGEOFF]
LBB108_2:
	bl	_random
	scvtf	s0, x0, #31
	fmov	s1, #0.50000000
	fmadd	s0, s0, s1, s1
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_rand_d                     ; -- Begin function _xt_rand_d
	.p2align	2
__xt_rand_d:                            ; @_xt_rand_d
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	adrp	x19, _xt_rand_seeded@PAGE
	ldrb	w8, [x19, _xt_rand_seeded@PAGEOFF]
	tbnz	w8, #0, LBB109_2
; %bb.1:
	mov	w20, #1                         ; =0x1
	mov	w0, #1                          ; =0x1
	bl	_srandom
	strb	w20, [x19, _xt_rand_seeded@PAGEOFF]
LBB109_2:
	bl	_random
	scvtf	d0, x0, #31
	fmov	d1, #0.50000000
	fmadd	d0, d0, d1, d1
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_clk_reset                  ; -- Begin function _xt_clk_reset
	.p2align	2
__xt_clk_reset:                         ; @_xt_clk_reset
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	x1, sp
	mov	w0, #6                          ; =0x6
	bl	_clock_gettime
	ldp	d0, d1, [sp]
	scvtf	d0, d0
	scvtf	d1, d1
	mov	x8, #54933                      ; =0xd695
	movk	x8, #59430, lsl #16
	movk	x8, #11787, lsl #32
	movk	x8, #15889, lsl #48
	fmov	d2, x8
	fmadd	d0, d1, d2, d0
	adrp	x8, _xt_clk_origin@PAGE
	str	d0, [x8, _xt_clk_origin@PAGEOFF]
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_clk_ticks                  ; -- Begin function _xt_clk_ticks
	.p2align	2
__xt_clk_ticks:                         ; @_xt_clk_ticks
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	x1, sp
	mov	w0, #6                          ; =0x6
	bl	_clock_gettime
	ldp	d0, d1, [sp]
	scvtf	d0, d0
	scvtf	d1, d1
	mov	x8, #54933                      ; =0xd695
	movk	x8, #59430, lsl #16
	movk	x8, #11787, lsl #32
	movk	x8, #15889, lsl #48
	fmov	d2, x8
	fmadd	d0, d1, d2, d0
Lloh265:
	adrp	x8, _xt_clk_origin@PAGE
Lloh266:
	ldr	d1, [x8, _xt_clk_origin@PAGEOFF]
	fsub	d0, d0, d1
	mov	x8, #145685290680320            ; =0x848000000000
	movk	x8, #16686, lsl #48
	fmov	d1, x8
	fmul	d0, d0, d1
	fcvtzu	w0, d0
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.loh AdrpLdr	Lloh265, Lloh266
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_clk_delay                  ; -- Begin function _xt_clk_delay
	.p2align	2
__xt_clk_delay:                         ; @_xt_clk_delay
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	ucvtf	d0, w0
	mov	x8, #4633641066610819072        ; =0x404e000000000000
	fmov	d1, x8
	fdiv	d0, d0, d1
	fcvtzs	x8, d0
	fcvtzs	d1, d0
	scvtf	d1, d1
	fsub	d0, d0, d1
	mov	x9, #225833675390976            ; =0xcd6500000000
	movk	x9, #16845, lsl #48
	fmov	d1, x9
	fmul	d0, d0, d1
	fcvtzs	x9, d0
	stp	x8, x9, [sp]
	mov	x0, sp
	mov	x1, #0                          ; =0x0
	bl	_nanosleep
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_bank                      ; -- Begin function _xtc_bank
	.p2align	2
__xtc_bank:                             ; @_xtc_bank
	.cfi_startproc
; %bb.0:
	cmp	w0, #1
	b.ls	LBB113_2
; %bb.1:
	mov	x0, #0                          ; =0x0
	ret
LBB113_2:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	w8, w0
Lloh267:
	adrp	x9, __xtc_bank_regions@PAGE
Lloh268:
	add	x9, x9, __xtc_bank_regions@PAGEOFF
	add	x19, x9, x8, lsl #11
	ldr	x8, [x19, w1, uxtw #3]
	cbnz	x8, LBB113_4
; %bb.3:
	mov	w0, #1                          ; =0x1
	mov	x20, x1
	mov	w1, #12288                      ; =0x3000
	bl	_calloc
	mov	x1, x20
	str	x0, [x19, w20, uxtw #3]
LBB113_4:
	ldr	x0, [x19, w1, uxtw #3]
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh267, Lloh268
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_open                  ; -- Begin function _xt_file_open
	.p2align	2
__xt_file_open:                         ; @_xt_file_open
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	bl	_fopen
	cbz	x0, LBB114_8
; %bb.1:
	mov	x8, #0                          ; =0x0
Lloh269:
	adrp	x9, _xt_files@PAGE
Lloh270:
	add	x9, x9, _xt_files@PAGEOFF
	casal	x8, x0, [x9]
	cmp	x8, #0
	b.ne	LBB114_3
; %bb.2:
	mov	w9, #0                          ; =0x0
	cbnz	w9, LBB114_7
	b	LBB114_9
LBB114_3:
	mov	w8, #0                          ; =0x0
	mov	w11, #1                         ; =0x1
LBB114_4:                               ; =>This Inner Loop Header: Depth=1
	mov	x10, x11
	cmp	x11, #8
	b.eq	LBB114_6
; %bb.5:                                ;   in Loop: Header=BB114_4 Depth=1
	mov	x12, #0                         ; =0x0
	add	x11, x9, x10, lsl #3
	casal	x12, x0, [x11]
	add	x11, x10, #1
	cmp	x12, #0
	csel	w8, w10, w8, eq
	b.ne	LBB114_4
LBB114_6:
	sub	x9, x10, #1
	cmp	x9, #6
	cset	w9, hi
	cbz	w9, LBB114_9
LBB114_7:
	bl	_fclose
LBB114_8:
	mov	w8, #-1                         ; =0xffffffff
LBB114_9:
	mov	x0, x8
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh269, Lloh270
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_read                  ; -- Begin function _xt_file_read
	.p2align	2
__xt_file_read:                         ; @_xt_file_read
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	cmp	w0, #7
	b.ls	LBB115_2
; %bb.1:
	mov	x19, #0                         ; =0x0
	cbnz	x19, LBB115_3
	b	LBB115_5
LBB115_2:
Lloh271:
	adrp	x8, _xt_files@PAGE
Lloh272:
	add	x8, x8, _xt_files@PAGEOFF
	add	x8, x8, w0, uxtw #3
	ldar	x19, [x8]
	cbz	x19, LBB115_5
LBB115_3:
	mov	w2, w2
	mov	x0, x1
	mov	w1, #1                          ; =0x1
	mov	x3, x19
	bl	_fread
	mov	x20, x0
	cbnz	x0, LBB115_6
; %bb.4:
	mov	x0, x19
	bl	_ferror
	cbz	w0, LBB115_6
LBB115_5:
	mov	w20, #-1                        ; =0xffffffff
LBB115_6:
	mov	x0, x20
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh271, Lloh272
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_write                 ; -- Begin function _xt_file_write
	.p2align	2
__xt_file_write:                        ; @_xt_file_write
	.cfi_startproc
; %bb.0:
	cmp	w0, #7
	b.ls	LBB116_3
; %bb.1:
	mov	x3, #0                          ; =0x0
	cbz	x3, LBB116_4
LBB116_2:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	w2, w2
	mov	x0, x1
	mov	w1, #1                          ; =0x1
	bl	_fwrite
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
                                        ; kill: def $w0 killed $w0 killed $x0
	ret
LBB116_3:
Lloh273:
	adrp	x8, _xt_files@PAGE
Lloh274:
	add	x8, x8, _xt_files@PAGEOFF
	add	x8, x8, w0, uxtw #3
	ldar	x3, [x8]
	cbnz	x3, LBB116_2
LBB116_4:
	mov	w0, #-1                         ; =0xffffffff
                                        ; kill: def $w0 killed $w0 killed $x0
	ret
	.loh AdrpAdd	Lloh273, Lloh274
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_close                 ; -- Begin function _xt_file_close
	.p2align	2
__xt_file_close:                        ; @_xt_file_close
	.cfi_startproc
; %bb.0:
	cmp	w0, #7
	b.hi	LBB117_3
; %bb.1:
Lloh275:
	adrp	x8, _xt_files@PAGE
Lloh276:
	add	x8, x8, _xt_files@PAGEOFF
	add	x8, x8, w0, uxtw #3
	swpal	xzr, x0, [x8]
	cbz	x0, LBB117_3
; %bb.2:
	b	_fclose
LBB117_3:
	ret
	.loh AdrpAdd	Lloh275, Lloh276
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_size                  ; -- Begin function _xt_file_size
	.p2align	2
__xt_file_size:                         ; @_xt_file_size
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
Lloh277:
	adrp	x1, l_.str.5@PAGE
Lloh278:
	add	x1, x1, l_.str.5@PAGEOFF
	bl	_fopen
	cbz	x0, LBB118_3
; %bb.1:
	mov	x19, x0
	mov	x1, #0                          ; =0x0
	mov	w2, #2                          ; =0x2
	bl	_fseek
	cbz	w0, LBB118_4
; %bb.2:
	mov	x0, x19
	bl	_fclose
LBB118_3:
	mov	w0, #-1                         ; =0xffffffff
	b	LBB118_5
LBB118_4:
	mov	x0, x19
	bl	_ftell
	mov	x20, x0
	mov	x0, x19
	bl	_fclose
	cmp	x20, #0
	csinv	w0, w20, wzr, ge
LBB118_5:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh277, Lloh278
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_exists                ; -- Begin function _xt_file_exists
	.p2align	2
__xt_file_exists:                       ; @_xt_file_exists
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh279:
	adrp	x1, l_.str.5@PAGE
Lloh280:
	add	x1, x1, l_.str.5@PAGEOFF
	bl	_fopen
	cbz	x0, LBB119_2
; %bb.1:
	bl	_fclose
	mov	w0, #1                          ; =0x1
LBB119_2:
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh279, Lloh280
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_getenv                     ; -- Begin function _xt_getenv
	.p2align	2
__xt_getenv:                            ; @_xt_getenv
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	bl	_getenv
Lloh281:
	adrp	x8, l_.str.6@PAGE
Lloh282:
	add	x8, x8, l_.str.6@PAGEOFF
	cmp	x0, #0
	csel	x0, x8, x0, eq
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh281, Lloh282
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_mkdir                      ; -- Begin function _xt_mkdir
	.p2align	2
__xt_mkdir:                             ; @_xt_mkdir
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	w1, #448                        ; =0x1c0
	bl	_mkdir
	cbz	w0, LBB121_2
; %bb.1:
	bl	___error
	ldr	w8, [x0]
	cmp	w8, #17
	cset	w0, eq
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
LBB121_2:
	mov	w0, #1                          ; =0x1
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_chmod_exec            ; -- Begin function _xt_file_chmod_exec
	.p2align	2
__xt_file_chmod_exec:                   ; @_xt_file_chmod_exec
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	w1, #493                        ; =0x1ed
	bl	_chmod
	cmp	w0, #0
	cset	w0, eq
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_stack_guard_init           ; -- Begin function _xt_stack_guard_init
	.p2align	2
__xt_stack_guard_init:                  ; @_xt_stack_guard_init
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	str	xzr, [sp, #8]
	add	x0, sp, #8
	mov	w1, #8                          ; =0x8
	bl	_arc4random_buf
	ldr	x8, [sp, #8]
	ands	x8, x8, #0xffffffffffffff00
	mov	x9, #1392508928                 ; =0x53000000
	movk	x9, #17227, lsl #32
	movk	x9, #22612, lsl #48
	csel	x8, x9, x8, eq
	adrp	x9, ___xt_stack_guard@PAGE
	str	x8, [x9, ___xt_stack_guard@PAGEOFF]
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	___xt_stack_fail                ; -- Begin function __xt_stack_fail
	.p2align	2
___xt_stack_fail:                       ; @__xt_stack_fail
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh283:
	adrp	x8, ___stderrp@GOTPAGE
Lloh284:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh285:
	ldr	x3, [x8]
Lloh286:
	adrp	x0, l_.str.7@PAGE
Lloh287:
	add	x0, x0, l_.str.7@PAGEOFF
	mov	w1, #70                         ; =0x46
	mov	w2, #1                          ; =0x1
	bl	_fwrite
	bl	_abort
	.loh AdrpAdd	Lloh286, Lloh287
	.loh AdrpLdrGotLdr	Lloh283, Lloh284, Lloh285
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_set_args                   ; -- Begin function _xt_set_args
	.p2align	2
__xt_set_args:                          ; @_xt_set_args
	.cfi_startproc
; %bb.0:
Lloh288:
	adrp	x8, _xt_argc_v@PAGE
	str	w0, [x8, _xt_argc_v@PAGEOFF]
Lloh289:
	adrp	x8, _xt_argv_v@PAGE
	str	x1, [x8, _xt_argv_v@PAGEOFF]
	ret
	.loh AdrpAdrp	Lloh288, Lloh289
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_argc                       ; -- Begin function _xt_argc
	.p2align	2
__xt_argc:                              ; @_xt_argc
	.cfi_startproc
; %bb.0:
Lloh290:
	adrp	x8, _xt_argc_v@PAGE
Lloh291:
	ldr	w0, [x8, _xt_argc_v@PAGEOFF]
	ret
	.loh AdrpLdr	Lloh290, Lloh291
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_argv                       ; -- Begin function _xt_argv
	.p2align	2
__xt_argv:                              ; @_xt_argv
	.cfi_startproc
; %bb.0:
	tbnz	w0, #31, LBB127_2
; %bb.1:
Lloh292:
	adrp	x8, _xt_argc_v@PAGE
Lloh293:
	ldr	w9, [x8, _xt_argc_v@PAGEOFF]
Lloh294:
	adrp	x8, _xt_argv_v@PAGE
Lloh295:
	ldr	x8, [x8, _xt_argv_v@PAGEOFF]
	cmp	w9, w0
	ccmp	x8, #0, #4, gt
	b.ne	LBB127_3
LBB127_2:
Lloh296:
	adrp	x0, l_.str.6@PAGE
Lloh297:
	add	x0, x0, l_.str.6@PAGEOFF
	ret
LBB127_3:
	ldr	x0, [x8, w0, uxtw #3]
	ret
	.loh AdrpLdr	Lloh294, Lloh295
	.loh AdrpAdrp	Lloh292, Lloh294
	.loh AdrpLdr	Lloh292, Lloh293
	.loh AdrpAdd	Lloh296, Lloh297
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_on_exit_drain             ; -- Begin function _xtc_on_exit_drain
	.p2align	2
__xtc_on_exit_drain:                    ; @_xtc_on_exit_drain
	.cfi_startproc
; %bb.0:
Lloh298:
	adrp	x8, _xt_exit_drain_recv@PAGE
	str	x1, [x8, _xt_exit_drain_recv@PAGEOFF]
Lloh299:
	adrp	x8, _xt_exit_drain_code@PAGE
	str	x0, [x8, _xt_exit_drain_code@PAGEOFF]
	ret
	.loh AdrpAdrp	Lloh298, Lloh299
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_exit                       ; -- Begin function _xt_exit
	.p2align	2
__xt_exit:                              ; @_xt_exit
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	bl	_xt_exit_drain
	mov	x0, #0                          ; =0x0
	bl	_fflush
	mov	x0, x19
	bl	__exit
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function xt_exit_drain
_xt_exit_drain:                         ; @xt_exit_drain
	.cfi_startproc
; %bb.0:
	adrp	x8, _xt_exit_drain_code@PAGE
	ldr	x1, [x8, _xt_exit_drain_code@PAGEOFF]
	cbz	x1, LBB130_2
; %bb.1:
	str	xzr, [x8, _xt_exit_drain_code@PAGEOFF]
Lloh300:
	adrp	x8, _xt_exit_drain_recv@PAGE
Lloh301:
	ldr	x0, [x8, _xt_exit_drain_recv@PAGEOFF]
	br	x1
LBB130_2:
	ret
	.loh AdrpLdr	Lloh300, Lloh301
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_warm_busy                 ; -- Begin function _xtc_warm_busy
	.p2align	2
__xtc_warm_busy:                        ; @_xtc_warm_busy
	.cfi_startproc
; %bb.0:
Lloh302:
	adrp	x8, _xt_warm_busy@PAGE
Lloh303:
	add	x8, x8, _xt_warm_busy@PAGEOFF
	stlr	w0, [x8]
	ret
	.loh AdrpAdd	Lloh302, Lloh303
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_exit_wait                 ; -- Begin function _xtc_exit_wait
	.p2align	2
__xtc_exit_wait:                        ; @_xtc_exit_wait
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	adrp	x9, _xt_exit_drain_code@PAGE
	ldr	x8, [x9, _xt_exit_drain_code@PAGEOFF]
	cbz	x8, LBB132_2
; %bb.1:
	str	xzr, [x9, _xt_exit_drain_code@PAGEOFF]
Lloh304:
	adrp	x9, _xt_exit_drain_recv@PAGE
Lloh305:
	ldr	x0, [x9, _xt_exit_drain_recv@PAGEOFF]
	blr	x8
LBB132_2:
	mov	w19, #5000                      ; =0x1388
Lloh306:
	adrp	x20, _xt_warm_busy@PAGE
Lloh307:
	add	x20, x20, _xt_warm_busy@PAGEOFF
LBB132_3:                               ; =>This Inner Loop Header: Depth=1
	ldar	w8, [x20]
	cbz	w8, LBB132_5
; %bb.4:                                ;   in Loop: Header=BB132_3 Depth=1
	mov	w0, #1000                       ; =0x3e8
	bl	_usleep
	subs	w19, w19, #1
	b.ne	LBB132_3
LBB132_5:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.loh AdrpLdr	Lloh304, Lloh305
	.loh AdrpAdd	Lloh306, Lloh307
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_file_exists_exact          ; -- Begin function _xt_file_exists_exact
	.p2align	2
__xt_file_exists_exact:                 ; @_xt_file_exists_exact
	.cfi_startproc
; %bb.0:
	stp	x24, x23, [sp, #-64]!           ; 16-byte Folded Spill
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	sub	sp, sp, #1024
	.cfi_def_cfa_offset 1088
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	mov	x20, x0
	mov	w1, #47                         ; =0x2f
	bl	_strrchr
	cmp	x0, #0
	csinc	x19, x20, x0, eq
	cbz	x0, LBB133_4
; %bb.1:
	sub	x21, x0, x20
	cmp	x21, #1023
	b.hi	LBB133_11
; %bb.2:
	mov	x22, sp
	mov	x23, x0
	mov	x0, sp
	mov	x1, x20
	mov	x2, x21
	mov	w3, #1024                       ; =0x400
	bl	___memcpy_chk
	strb	wzr, [x22, x21]
	cmp	x23, x20
	b.ne	LBB133_6
; %bb.3:
	mov	w8, #47                         ; =0x2f
	b	LBB133_5
LBB133_4:
	mov	w8, #46                         ; =0x2e
LBB133_5:
	strb	w8, [sp]
	strb	wzr, [sp, #1]
LBB133_6:
	mov	x0, sp
	bl	_opendir
	cbz	x0, LBB133_11
; %bb.7:
	mov	x20, x0
LBB133_8:                               ; =>This Inner Loop Header: Depth=1
	mov	x0, x20
	bl	_readdir
	cbz	x0, LBB133_12
; %bb.9:                                ;   in Loop: Header=BB133_8 Depth=1
	add	x0, x0, #21
	mov	x1, x19
	bl	_strcmp
	cbnz	w0, LBB133_8
; %bb.10:
	mov	w19, #1                         ; =0x1
	b	LBB133_13
LBB133_11:
	mov	w19, #0                         ; =0x0
	b	LBB133_14
LBB133_12:
	mov	w19, #0                         ; =0x0
LBB133_13:
	mov	x0, x20
	bl	_closedir
LBB133_14:
	mov	x0, x19
	add	sp, sp, #1024
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_threads_multi              ; -- Begin function _xt_threads_multi
	.p2align	2
__xt_threads_multi:                     ; @_xt_threads_multi
	.cfi_startproc
; %bb.0:
Lloh308:
	adrp	x8, __xt_threads_active@PAGE
Lloh309:
	ldr	w0, [x8, __xt_threads_active@PAGEOFF]
	ret
	.loh AdrpLdr	Lloh308, Lloh309
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_create              ; -- Begin function _xt_thread_create
	.p2align	2
__xt_thread_create:                     ; @_xt_thread_create
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB135_11
; %bb.1:
	stp	x22, x21, [sp, #-48]!           ; 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x20, x1
	mov	x21, x0
	adrp	x19, __xt_threads_active@PAGE
	ldr	w8, [x19, __xt_threads_active@PAGEOFF]
	cbnz	w8, LBB135_3
; %bb.2:
Lloh310:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh311:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	mov	x1, #0                          ; =0x0
	bl	_pthread_mutex_init
	mov	w8, #1                          ; =0x1
	str	w8, [x19, __xt_threads_active@PAGEOFF]
LBB135_3:
	mov	w0, #16                         ; =0x10
	bl	_malloc
	cbz	x0, LBB135_10
; %bb.4:
	mov	x19, x0
	stp	x21, x20, [x0]
	mov	w0, #8                          ; =0x8
	bl	_malloc
	cbz	x0, LBB135_7
; %bb.5:
Lloh312:
	adrp	x2, _xt_thread_entry@PAGE
Lloh313:
	add	x2, x2, _xt_thread_entry@PAGEOFF
	mov	x20, x0
	mov	x1, #0                          ; =0x0
	mov	x3, x19
	bl	_pthread_create
	cbz	w0, LBB135_9
; %bb.6:
	mov	x0, x19
	bl	_free
	mov	x0, x20
	b	LBB135_8
LBB135_7:
	mov	x0, x19
LBB135_8:
	bl	_free
	mov	x0, #0                          ; =0x0
	b	LBB135_10
LBB135_9:
	mov	x0, x20
LBB135_10:
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
LBB135_11:
	ret
	.loh AdrpAdd	Lloh310, Lloh311
	.loh AdrpAdd	Lloh312, Lloh313
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function xt_thread_entry
_xt_thread_entry:                       ; @xt_thread_entry
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	ldp	x20, x19, [x0]
	bl	_free
	cbz	x20, LBB136_2
; %bb.1:
	mov	x0, x19
	blr	x20
LBB136_2:
	mov	x0, #0                          ; =0x0
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_join                ; -- Begin function _xt_thread_join
	.p2align	2
__xt_thread_join:                       ; @_xt_thread_join
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB137_2
; %bb.1:
	sub	sp, sp, #48
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	str	xzr, [sp, #8]
	ldr	x8, [x0]
	add	x1, sp, #8
	mov	x19, x0
	mov	x0, x8
	bl	_pthread_join
	mov	x20, x0
	mov	x0, x19
	bl	_free
	cmp	w20, #0
	csetm	w0, ne
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #48
	ret
LBB137_2:
	mov	w0, #-1                         ; =0xffffffff
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_detach              ; -- Begin function _xt_thread_detach
	.p2align	2
__xt_thread_detach:                     ; @_xt_thread_detach
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB138_2
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	ldr	x8, [x0]
	mov	x19, x0
	mov	x0, x8
	bl	_pthread_detach
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_free
LBB138_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_yield               ; -- Begin function _xt_thread_yield
	.p2align	2
__xt_thread_yield:                      ; @_xt_thread_yield
	.cfi_startproc
; %bb.0:
	b	_sched_yield
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_sleep_ms            ; -- Begin function _xt_thread_sleep_ms
	.p2align	2
__xt_thread_sleep_ms:                   ; @_xt_thread_sleep_ms
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	w8, #19923                      ; =0x4dd3
	movk	w8, #4194, lsl #16
	umull	x8, w0, w8
	lsr	x8, x8, #38
	mov	w9, #1000                       ; =0x3e8
	msub	w9, w8, w9, w0
	mov	w10, #16960                     ; =0x4240
	movk	w10, #15, lsl #16
	mul	w9, w9, w10
	stp	x8, x9, [sp]
	mov	x0, sp
	mov	x1, #0                          ; =0x0
	bl	_nanosleep
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_self_id             ; -- Begin function _xt_thread_self_id
	.p2align	2
__xt_thread_self_id:                    ; @_xt_thread_self_id
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	bl	_pthread_self
	lsr	x8, x0, #4
	lsr	x9, x0, #32
	eor	w0, w8, w9
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_cpu_count           ; -- Begin function _xt_thread_cpu_count
	.p2align	2
__xt_thread_cpu_count:                  ; @_xt_thread_cpu_count
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	mov	w0, #58                         ; =0x3a
	bl	_sysconf
	cmp	x0, #0
	csinc	w0, w0, wzr, gt
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_mutex_new                  ; -- Begin function _xt_mutex_new
	.p2align	2
__xt_mutex_new:                         ; @_xt_mutex_new
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	w0, #64                         ; =0x40
	bl	_malloc
	cbz	x0, LBB143_4
; %bb.1:
	mov	x19, x0
	mov	x1, #0                          ; =0x0
	bl	_pthread_mutex_init
	cbz	w0, LBB143_3
; %bb.2:
	mov	x0, x19
	bl	_free
	mov	x0, #0                          ; =0x0
	b	LBB143_4
LBB143_3:
	mov	x0, x19
LBB143_4:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_mutex_free                 ; -- Begin function _xt_mutex_free
	.p2align	2
__xt_mutex_free:                        ; @_xt_mutex_free
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB144_2
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	bl	_pthread_mutex_destroy
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_free
LBB144_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_mutex_lock                 ; -- Begin function _xt_mutex_lock
	.p2align	2
__xt_mutex_lock:                        ; @_xt_mutex_lock
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB145_2
; %bb.1:
	b	_pthread_mutex_lock
LBB145_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_mutex_unlock               ; -- Begin function _xt_mutex_unlock
	.p2align	2
__xt_mutex_unlock:                      ; @_xt_mutex_unlock
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB146_2
; %bb.1:
	b	_pthread_mutex_unlock
LBB146_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_mutex_trylock              ; -- Begin function _xt_mutex_trylock
	.p2align	2
__xt_mutex_trylock:                     ; @_xt_mutex_trylock
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB147_2
; %bb.1:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	bl	_pthread_mutex_trylock
	cmp	w0, #0
	cset	w0, eq
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
LBB147_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_cond_new                   ; -- Begin function _xt_cond_new
	.p2align	2
__xt_cond_new:                          ; @_xt_cond_new
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	w0, #48                         ; =0x30
	bl	_malloc
	cbz	x0, LBB148_4
; %bb.1:
	mov	x19, x0
	mov	x1, #0                          ; =0x0
	bl	_pthread_cond_init
	cbz	w0, LBB148_3
; %bb.2:
	mov	x0, x19
	bl	_free
	mov	x0, #0                          ; =0x0
	b	LBB148_4
LBB148_3:
	mov	x0, x19
LBB148_4:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_cond_free                  ; -- Begin function _xt_cond_free
	.p2align	2
__xt_cond_free:                         ; @_xt_cond_free
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB149_2
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	bl	_pthread_cond_destroy
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_free
LBB149_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_cond_wait                  ; -- Begin function _xt_cond_wait
	.p2align	2
__xt_cond_wait:                         ; @_xt_cond_wait
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB150_3
; %bb.1:
	cbz	x1, LBB150_3
; %bb.2:
	b	_pthread_cond_wait
LBB150_3:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_cond_signal                ; -- Begin function _xt_cond_signal
	.p2align	2
__xt_cond_signal:                       ; @_xt_cond_signal
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB151_2
; %bb.1:
	b	_pthread_cond_signal
LBB151_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_cond_broadcast             ; -- Begin function _xt_cond_broadcast
	.p2align	2
__xt_cond_broadcast:                    ; @_xt_cond_broadcast
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB152_2
; %bb.1:
	b	_pthread_cond_broadcast
LBB152_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_sem_new                    ; -- Begin function _xt_sem_new
	.p2align	2
__xt_sem_new:                           ; @_xt_sem_new
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	mov	w0, #120                        ; =0x78
	bl	_malloc
	cbz	x0, LBB153_5
; %bb.1:
	mov	x20, x0
	mov	x1, #0                          ; =0x0
	bl	_pthread_mutex_init
	cbnz	w0, LBB153_4
; %bb.2:
	add	x0, x20, #64
	mov	x1, #0                          ; =0x0
	bl	_pthread_cond_init
	cbz	w0, LBB153_6
; %bb.3:
	mov	x0, x20
	bl	_pthread_mutex_destroy
LBB153_4:
	mov	x0, x20
	bl	_free
	mov	x0, #0                          ; =0x0
LBB153_5:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
LBB153_6:
	bic	w8, w19, w19, asr #31
	mov	x0, x20
	str	w8, [x20, #112]
	b	LBB153_5
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_sem_free                   ; -- Begin function _xt_sem_free
	.p2align	2
__xt_sem_free:                          ; @_xt_sem_free
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB154_2
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	add	x0, x0, #64
	bl	_pthread_cond_destroy
	mov	x0, x19
	bl	_pthread_mutex_destroy
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_free
LBB154_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_sem_wait                   ; -- Begin function _xt_sem_wait
	.p2align	2
__xt_sem_wait:                          ; @_xt_sem_wait
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB155_4
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	bl	_pthread_mutex_lock
	ldr	w8, [x19, #112]
	cmp	w8, #0
	b.gt	LBB155_3
LBB155_2:                               ; =>This Inner Loop Header: Depth=1
	add	x0, x19, #64
	mov	x1, x19
	bl	_pthread_cond_wait
	ldr	w8, [x19, #112]
	cmp	w8, #1
	b.lt	LBB155_2
LBB155_3:
	sub	w8, w8, #1
	str	w8, [x19, #112]
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB155_4:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_sem_trywait                ; -- Begin function _xt_sem_trywait
	.p2align	2
__xt_sem_trywait:                       ; @_xt_sem_trywait
	.cfi_startproc
; %bb.0:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	cbz	x0, LBB156_3
; %bb.1:
	mov	x19, x0
	bl	_pthread_mutex_lock
	ldr	w8, [x19, #112]
	subs	w8, w8, #1
	b.lt	LBB156_4
; %bb.2:
	str	w8, [x19, #112]
	mov	w20, #1                         ; =0x1
	b	LBB156_5
LBB156_3:
	mov	w20, #0                         ; =0x0
	b	LBB156_6
LBB156_4:
	mov	w20, #0                         ; =0x0
LBB156_5:
	mov	x0, x19
	bl	_pthread_mutex_unlock
LBB156_6:
	mov	x0, x20
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_sem_post                   ; -- Begin function _xt_sem_post
	.p2align	2
__xt_sem_post:                          ; @_xt_sem_post
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB157_2
; %bb.1:
	stp	x20, x19, [sp, #-32]!           ; 16-byte Folded Spill
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
	bl	_pthread_mutex_lock
	ldr	w8, [x19, #112]
	add	w8, w8, #1
	str	w8, [x19, #112]
	add	x0, x19, #64
	bl	_pthread_cond_signal
	mov	x0, x19
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp], #32             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB157_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_tls_new                    ; -- Begin function _xt_tls_new
	.p2align	2
__xt_tls_new:                           ; @_xt_tls_new
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	add	x0, sp, #8
	mov	x1, #0                          ; =0x0
	bl	_pthread_key_create
	ldr	w8, [sp, #8]
	cmp	w0, #0
	csinv	w0, w8, wzr, eq
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_tls_set                    ; -- Begin function _xt_tls_set
	.p2align	2
__xt_tls_set:                           ; @_xt_tls_set
	.cfi_startproc
; %bb.0:
	cmn	w0, #1
	b.eq	LBB159_2
; %bb.1:
	mov	w0, w0
	b	_pthread_setspecific
LBB159_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_tls_get                    ; -- Begin function _xt_tls_get
	.p2align	2
__xt_tls_get:                           ; @_xt_tls_get
	.cfi_startproc
; %bb.0:
	cmn	w0, #1
	b.eq	LBB160_2
; %bb.1:
	mov	w0, w0
	b	_pthread_getspecific
LBB160_2:
	mov	x0, #0                          ; =0x0
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_load_i32            ; -- Begin function _xt_atomic_load_i32
	.p2align	2
__xt_atomic_load_i32:                   ; @_xt_atomic_load_i32
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB161_2
; %bb.1:
	ldar	w0, [x0]
LBB161_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_store_i32           ; -- Begin function _xt_atomic_store_i32
	.p2align	2
__xt_atomic_store_i32:                  ; @_xt_atomic_store_i32
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB162_2
; %bb.1:
	stlr	w1, [x0]
LBB162_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_add_i32             ; -- Begin function _xt_atomic_add_i32
	.p2align	2
__xt_atomic_add_i32:                    ; @_xt_atomic_add_i32
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB163_2
; %bb.1:
	ldaddal	w1, w8, [x0]
	add	w0, w8, w1
LBB163_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_xchg_i32            ; -- Begin function _xt_atomic_xchg_i32
	.p2align	2
__xt_atomic_xchg_i32:                   ; @_xt_atomic_xchg_i32
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB164_2
; %bb.1:
	swpal	w1, w0, [x0]
LBB164_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_cas_i32             ; -- Begin function _xt_atomic_cas_i32
	.p2align	2
__xt_atomic_cas_i32:                    ; @_xt_atomic_cas_i32
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB165_2
; %bb.1:
	mov	x8, x1
	casal	w8, w2, [x0]
	cmp	w8, w1
	cset	w0, eq
LBB165_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_load_ptr            ; -- Begin function _xt_atomic_load_ptr
	.p2align	2
__xt_atomic_load_ptr:                   ; @_xt_atomic_load_ptr
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB166_2
; %bb.1:
	ldar	x0, [x0]
LBB166_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_store_ptr           ; -- Begin function _xt_atomic_store_ptr
	.p2align	2
__xt_atomic_store_ptr:                  ; @_xt_atomic_store_ptr
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB167_2
; %bb.1:
	stlr	x1, [x0]
LBB167_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_atomic_cas_ptr             ; -- Begin function _xt_atomic_cas_ptr
	.p2align	2
__xt_atomic_cas_ptr:                    ; @_xt_atomic_cas_ptr
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB168_2
; %bb.1:
	mov	x8, x1
	casal	x8, x2, [x0]
	cmp	x8, x1
	cset	w0, eq
LBB168_2:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_sinit_run                 ; -- Begin function _xtc_sinit_run
	.p2align	2
__xtc_sinit_run:                        ; @_xtc_sinit_run
	.cfi_startproc
; %bb.0:
	stp	x28, x27, [sp, #-96]!           ; 16-byte Folded Spill
	stp	x26, x25, [sp, #16]             ; 16-byte Folded Spill
	stp	x24, x23, [sp, #32]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #80]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 96
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	.cfi_offset w25, -72
	.cfi_offset w26, -80
	.cfi_offset w27, -88
	.cfi_offset w28, -96
	cbz	x0, LBB169_35
; %bb.1:
	mov	x21, x2
	mov	x20, x1
	mov	x19, x0
	adrp	x23, __xt_threads_active@PAGE
	mov	w25, #1                         ; =0x1
	adrp	x24, _xt_sinit_n@PAGE
Lloh314:
	adrp	x26, _xt_sinit_flag@PAGE
Lloh315:
	add	x26, x26, _xt_sinit_flag@PAGEOFF
Lloh316:
	adrp	x27, _xt_sinit_owner@PAGE
Lloh317:
	add	x27, x27, _xt_sinit_owner@PAGEOFF
Lloh318:
	adrp	x22, _xt_rt_mtx@PAGE
Lloh319:
	add	x22, x22, _xt_rt_mtx@PAGEOFF
	b	LBB169_4
LBB169_2:                               ;   in Loop: Header=BB169_4 Depth=1
	mov	w8, #1                          ; =0x1
LBB169_3:                               ;   in Loop: Header=BB169_4 Depth=1
	cbnz	w8, LBB169_23
LBB169_4:                               ; =>This Loop Header: Depth=1
                                        ;     Child Loop BB169_17 Depth 2
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB169_6
; %bb.5:                                ;   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	_pthread_mutex_lock
LBB169_6:                               ;   in Loop: Header=BB169_4 Depth=1
	ldrb	w8, [x19]
	cbz	w8, LBB169_10
; %bb.7:                                ;   in Loop: Header=BB169_4 Depth=1
	cmp	w8, #2
	b.ne	LBB169_14
LBB169_8:                               ;   in Loop: Header=BB169_4 Depth=1
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB169_2
; %bb.9:                                ;   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	_pthread_mutex_unlock
	b	LBB169_2
LBB169_10:                              ;   in Loop: Header=BB169_4 Depth=1
	strb	w25, [x19]
	ldrsw	x8, [x24, _xt_sinit_n@PAGEOFF]
	cmp	w8, #31
	b.gt	LBB169_12
; %bb.11:                               ;   in Loop: Header=BB169_4 Depth=1
	str	x19, [x26, x8, lsl #3]
	bl	_pthread_self
	lsr	x8, x0, #4
	lsr	x9, x0, #32
	eor	w8, w8, w9
	ldrsw	x9, [x24, _xt_sinit_n@PAGEOFF]
	str	w8, [x27, x9, lsl #2]
	add	w8, w9, #1
	str	w8, [x24, _xt_sinit_n@PAGEOFF]
LBB169_12:                              ;   in Loop: Header=BB169_4 Depth=1
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB169_22
; %bb.13:                               ;   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	_pthread_mutex_unlock
	mov	w8, #2                          ; =0x2
	b	LBB169_3
LBB169_14:                              ;   in Loop: Header=BB169_4 Depth=1
	bl	_pthread_self
	ldr	w8, [x24, _xt_sinit_n@PAGEOFF]
	cmp	w8, #1
	b.lt	LBB169_19
; %bb.15:                               ;   in Loop: Header=BB169_4 Depth=1
	lsr	x9, x0, #4
	lsr	x10, x0, #32
	eor	w9, w9, w10
	mov	x10, x26
	mov	x11, x27
	b	LBB169_17
LBB169_16:                              ;   in Loop: Header=BB169_17 Depth=2
	add	x11, x11, #4
	add	x10, x10, #8
	subs	x8, x8, #1
	b.eq	LBB169_19
LBB169_17:                              ;   Parent Loop BB169_4 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	ldr	x12, [x10]
	cmp	x12, x19
	b.ne	LBB169_16
; %bb.18:                               ;   in Loop: Header=BB169_17 Depth=2
	ldr	w12, [x11]
	cmp	w12, w9
	b.ne	LBB169_16
	b	LBB169_8
LBB169_19:                              ;   in Loop: Header=BB169_4 Depth=1
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB169_21
; %bb.20:                               ;   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	_pthread_mutex_unlock
LBB169_21:                              ;   in Loop: Header=BB169_4 Depth=1
	bl	_sched_yield
	mov	w8, #0                          ; =0x0
	b	LBB169_3
LBB169_22:                              ;   in Loop: Header=BB169_4 Depth=1
	mov	w8, #2                          ; =0x2
	b	LBB169_3
LBB169_23:
	cmp	w8, #1
	b.eq	LBB169_35
; %bb.24:
	cbz	x20, LBB169_26
; %bb.25:
	mov	x0, x21
	blr	x20
LBB169_26:
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB169_28
; %bb.27:
Lloh320:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh321:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB169_28:
	mov	w8, #2                          ; =0x2
	strb	w8, [x19]
	ldr	w8, [x24, _xt_sinit_n@PAGEOFF]
	cmp	w8, #1
	b.lt	LBB169_32
; %bb.29:
Lloh322:
	adrp	x9, _xt_sinit_owner@PAGE
Lloh323:
	add	x9, x9, _xt_sinit_owner@PAGEOFF
Lloh324:
	adrp	x10, _xt_sinit_flag@PAGE
Lloh325:
	add	x10, x10, _xt_sinit_flag@PAGEOFF
	mov	x13, x8
	mov	x12, x10
	mov	x11, x9
LBB169_30:                              ; =>This Inner Loop Header: Depth=1
	ldr	x14, [x12]
	cmp	x14, x19
	b.eq	LBB169_34
; %bb.31:                               ;   in Loop: Header=BB169_30 Depth=1
	add	x11, x11, #4
	add	x12, x12, #8
	subs	x13, x13, #1
	b.ne	LBB169_30
LBB169_32:
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB169_35
LBB169_33:
Lloh326:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh327:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp], #96             ; 16-byte Folded Reload
	b	_pthread_mutex_unlock
LBB169_34:
	sxtw	x8, w8
	sub	x8, x8, #1
	str	w8, [x24, _xt_sinit_n@PAGEOFF]
	ldr	x10, [x10, x8, lsl #3]
	str	x10, [x12]
	ldr	w8, [x9, x8, lsl #2]
	str	w8, [x11]
	ldr	w8, [x23, __xt_threads_active@PAGEOFF]
	cbnz	w8, LBB169_33
LBB169_35:
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp], #96             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh318, Lloh319
	.loh AdrpAdd	Lloh316, Lloh317
	.loh AdrpAdd	Lloh314, Lloh315
	.loh AdrpAdd	Lloh320, Lloh321
	.loh AdrpAdd	Lloh324, Lloh325
	.loh AdrpAdd	Lloh322, Lloh323
	.loh AdrpAdd	Lloh326, Lloh327
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_thread_exiting             ; -- Begin function _xt_thread_exiting
	.p2align	2
__xt_thread_exiting:                    ; @_xt_thread_exiting
	.cfi_startproc
; %bb.0:
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_dit_init                   ; -- Begin function _xt_dit_init
	.p2align	2
__xt_dit_init:                          ; @_xt_dit_init
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	str	wzr, [sp, #12]
	mov	w8, #4                          ; =0x4
	str	x8, [sp]
Lloh328:
	adrp	x0, l_.str.8@PAGE
Lloh329:
	add	x0, x0, l_.str.8@PAGEOFF
	add	x1, sp, #12
	mov	x2, sp
	mov	x3, #0                          ; =0x0
	mov	x4, #0                          ; =0x0
	bl	_sysctlbyname
	ldr	w8, [sp, #12]
	cmp	w0, #0
	ccmp	w8, #0, #4, eq
	b.eq	LBB171_2
; %bb.1:
	mov	w8, #1                          ; =0x1
	adrp	x9, ___xt_has_dit@PAGE
	strb	w8, [x9, ___xt_has_dit@PAGEOFF]
LBB171_2:
	ldp	x29, x30, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #32
	ret
	.loh AdrpAdd	Lloh328, Lloh329
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_simd_select                ; -- Begin function _xt_simd_select
	.p2align	2
__xt_simd_select:                       ; @_xt_simd_select
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #64
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 64
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x20, x1
	mov	x19, x0
	str	wzr, [sp, #12]
	mov	w8, #4                          ; =0x4
	str	x8, [sp]
Lloh330:
	adrp	x0, l_.str.25@PAGE
Lloh331:
	add	x0, x0, l_.str.25@PAGEOFF
	add	x1, sp, #12
	mov	x2, sp
	mov	x3, #0                          ; =0x0
	mov	x4, #0                          ; =0x0
	bl	_sysctlbyname
	cmp	w0, #0
	ldr	w8, [sp, #12]
	ccmp	w8, #0, #4, eq
	cset	w22, ne
Lloh332:
	adrp	x0, l_.str.9@PAGE
Lloh333:
	add	x0, x0, l_.str.9@PAGEOFF
	bl	_getenv
	cbz	x0, LBB172_6
; %bb.1:
Lloh334:
	adrp	x1, l_.str.10@PAGE
Lloh335:
	add	x1, x1, l_.str.10@PAGEOFF
	mov	x21, x0
	bl	_strcmp
	cmp	w0, #0
	csel	w8, wzr, w22, eq
	cbz	w0, LBB172_5
; %bb.2:
Lloh336:
	adrp	x1, l_.str.11@PAGE
Lloh337:
	add	x1, x1, l_.str.11@PAGEOFF
	mov	x0, x21
	bl	_strcmp
	cbnz	w0, LBB172_6
; %bb.3:
	tbnz	w22, #0, LBB172_6
; %bb.4:
Lloh338:
	adrp	x8, ___stderrp@GOTPAGE
Lloh339:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh340:
	ldr	x1, [x8]
Lloh341:
	adrp	x0, l_.str.12@PAGE
Lloh342:
	add	x0, x0, l_.str.12@PAGEOFF
	bl	_fputs
	mov	w22, #0                         ; =0x0
	b	LBB172_6
LBB172_5:
	mov	x22, x8
LBB172_6:
	adrp	x8, __xt_simd_level@PAGE
	str	w22, [x8, __xt_simd_level@PAGEOFF]
	cbz	w20, LBB172_9
; %bb.7:
	mov	x8, #0                          ; =0x0
	mov	w10, w20
	add	w9, w22, #1
	add	x10, x10, w20, uxtw #1
LBB172_8:                               ; =>This Inner Loop Header: Depth=1
	ldr	x11, [x19, w9, uxtw #3]
	ldr	x12, [x19, w8, uxtw #3]
	str	x11, [x12]
	add	w9, w9, #3
	add	x8, x8, #3
	cmp	x10, x8
	b.ne	LBB172_8
LBB172_9:
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #64
	ret
	.loh AdrpAdd	Lloh332, Lloh333
	.loh AdrpAdd	Lloh330, Lloh331
	.loh AdrpAdd	Lloh334, Lloh335
	.loh AdrpAdd	Lloh336, Lloh337
	.loh AdrpAdd	Lloh341, Lloh342
	.loh AdrpLdrGotLdr	Lloh338, Lloh339, Lloh340
	.cfi_endproc
                                        ; -- End function
	.globl	__xt_div_zero                   ; -- Begin function _xt_div_zero
	.p2align	2
__xt_div_zero:                          ; @_xt_div_zero
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #48
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	mov	x19, x0
Lloh343:
	adrp	x8, _xt_dz_hook_code@PAGE
Lloh344:
	ldr	x8, [x8, _xt_dz_hook_code@PAGEOFF]
	cbz	x8, LBB173_2
; %bb.1:
Lloh345:
	adrp	x9, _xt_dz_hook_recv@PAGE
Lloh346:
	ldr	x0, [x9, _xt_dz_hook_recv@PAGEOFF]
	mov	x1, x19
	blr	x8
LBB173_2:
	bl	_pthread_self
	mov	w8, #0                          ; =0x0
	lsr	x9, x0, #4
	lsr	x10, x0, #32
	eor	w9, w9, w10
	add	w9, w9, #1
Lloh347:
	adrp	x10, _xt_dz_owner@PAGE
Lloh348:
	add	x10, x10, _xt_dz_owner@PAGEOFF
	casal	w8, w9, [x10]
	cmp	w8, #0
	cset	w10, eq
	b.eq	LBB173_5
; %bb.3:
	cmp	w8, w9
	b.eq	LBB173_5
LBB173_4:                               ; =>This Inner Loop Header: Depth=1
	mov	w0, #34464                      ; =0x86a0
	movk	w0, #1, lsl #16
	bl	_usleep
	b	LBB173_4
LBB173_5:
	cbz	w10, LBB173_8
; %bb.6:
	adrp	x9, _xt_exit_drain_code@PAGE
	ldr	x8, [x9, _xt_exit_drain_code@PAGEOFF]
	cbz	x8, LBB173_8
; %bb.7:
	str	xzr, [x9, _xt_exit_drain_code@PAGEOFF]
Lloh349:
	adrp	x9, _xt_exit_drain_recv@PAGE
Lloh350:
	ldr	x0, [x9, _xt_exit_drain_recv@PAGEOFF]
	blr	x8
LBB173_8:
	mov	x0, #0                          ; =0x0
	bl	_fflush
Lloh351:
	adrp	x8, ___stderrp@GOTPAGE
Lloh352:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh353:
	ldr	x0, [x8]
	str	x19, [sp]
Lloh354:
	adrp	x1, l_.str.13@PAGE
Lloh355:
	add	x1, x1, l_.str.13@PAGEOFF
	bl	_fprintf
	mov	w0, #70                         ; =0x46
	bl	__exit
	.loh AdrpLdr	Lloh343, Lloh344
	.loh AdrpLdr	Lloh345, Lloh346
	.loh AdrpAdd	Lloh347, Lloh348
	.loh AdrpLdr	Lloh349, Lloh350
	.loh AdrpAdd	Lloh354, Lloh355
	.loh AdrpLdrGotLdr	Lloh351, Lloh352, Lloh353
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_set_free_hook        ; -- Begin function _xtc_simd_set_free_hook
	.p2align	2
__xtc_simd_set_free_hook:               ; @_xtc_simd_set_free_hook
	.cfi_startproc
; %bb.0:
	adrp	x8, __xtc_simd_free_hook@PAGE
	str	x0, [x8, __xtc_simd_free_hook@PAGEOFF]
	ret
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_simd_unregister           ; -- Begin function _xtc_simd_unregister
	.p2align	2
__xtc_simd_unregister:                  ; @_xtc_simd_unregister
	.cfi_startproc
; %bb.0:
	cbz	x0, LBB175_29
; %bb.1:
	stp	x24, x23, [sp, #-64]!           ; 16-byte Folded Spill
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 64
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	mov	x19, x0
	bl	__xtc_simd_unwatch
	adrp	x24, __xtc_simd_free_hook@PAGE
	ldr	x8, [x24, __xtc_simd_free_hook@PAGEOFF]
	adrp	x21, __xt_threads_active@PAGE
	adrp	x22, _xt_simd_n@PAGE
	adrp	x23, _xt_simd_tab@PAGE
	cbz	x8, LBB175_15
; %bb.2:
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB175_4
; %bb.3:
Lloh356:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh357:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB175_4:
	ldr	x9, [x22, _xt_simd_n@PAGEOFF]
	cbz	x9, LBB175_8
; %bb.5:
	mov	x8, #0                          ; =0x0
	ldr	x10, [x23, _xt_simd_tab@PAGEOFF]
	and	x11, x19, #0xffffffffffffff
LBB175_6:                               ; =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	ldr	x13, [x10, x13, lsl #3]
	lsr	x12, x12, #1
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	LBB175_6
; %bb.7:
	cbnz	x8, LBB175_9
	b	LBB175_10
LBB175_8:
	mov	x8, #0                          ; =0x0
	cbz	x8, LBB175_10
LBB175_9:
	ldr	x9, [x23, _xt_simd_tab@PAGEOFF]
	add	x8, x9, x8, lsl #4
	ldur	x8, [x8, #-8]
	subs	x20, x8, x19
	b.hi	LBB175_11
LBB175_10:
	mov	x20, #-1                        ; =0xffffffffffffffff
LBB175_11:
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB175_13
; %bb.12:
Lloh358:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh359:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB175_13:
	cmp	x20, #1
	b.lt	LBB175_15
; %bb.14:
	ldr	x8, [x24, __xtc_simd_free_hook@PAGEOFF]
	mov	x0, x19
	mov	x1, x20
	blr	x8
LBB175_15:
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB175_17
; %bb.16:
Lloh360:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh361:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB175_17:
	ldr	x8, [x22, _xt_simd_n@PAGEOFF]
	cbz	x8, LBB175_21
; %bb.18:
	mov	x9, #0                          ; =0x0
	ldr	x10, [x23, _xt_simd_tab@PAGEOFF]
	and	x11, x19, #0xffffffffffffff
	mov	x12, x8
LBB175_19:                              ; =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x10, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	LBB175_19
; %bb.20:
	cbnz	x9, LBB175_22
	b	LBB175_27
LBB175_21:
	mov	x9, #0                          ; =0x0
	cbz	x9, LBB175_27
LBB175_22:
	ldr	x10, [x23, _xt_simd_tab@PAGEOFF]
	add	x10, x10, x9, lsl #4
	ldur	x11, [x10, #-16]
	cmp	x11, x19
	b.ne	LBB175_27
; %bb.23:
	subs	x11, x8, x9
	b.ls	LBB175_26
; %bb.24:
Lloh362:
	adrp	x12, _xt_simd_flag@PAGE
Lloh363:
	ldr	x12, [x12, _xt_simd_flag@PAGEOFF]
	add	x9, x12, x9
LBB175_25:                              ; =>This Inner Loop Header: Depth=1
	ldp	x12, x13, [x10]
	stp	x12, x13, [x10, #-16]
	ldrb	w12, [x9]
	sturb	w12, [x9, #-1]
	add	x9, x9, #1
	add	x10, x10, #16
	subs	x11, x11, #1
	b.ne	LBB175_25
LBB175_26:
	sub	x8, x8, #1
	str	x8, [x22, _xt_simd_n@PAGEOFF]
LBB175_27:
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp], #64             ; 16-byte Folded Reload
	cbz	w8, LBB175_29
; %bb.28:
Lloh364:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh365:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	b	_pthread_mutex_unlock
LBB175_29:
	ret
	.loh AdrpAdd	Lloh356, Lloh357
	.loh AdrpAdd	Lloh358, Lloh359
	.loh AdrpAdd	Lloh360, Lloh361
	.loh AdrpLdr	Lloh362, Lloh363
	.loh AdrpAdd	Lloh364, Lloh365
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_on_div_zero               ; -- Begin function _xtc_on_div_zero
	.p2align	2
__xtc_on_div_zero:                      ; @_xtc_on_div_zero
	.cfi_startproc
; %bb.0:
Lloh366:
	adrp	x8, _xt_dz_hook_recv@PAGE
	str	x1, [x8, _xt_dz_hook_recv@PAGEOFF]
Lloh367:
	adrp	x8, _xt_dz_hook_code@PAGE
	str	x0, [x8, _xt_dz_hook_code@PAGEOFF]
	ret
	.loh AdrpAdrp	Lloh366, Lloh367
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_freed_check_on            ; -- Begin function _xtc_freed_check_on
	.p2align	2
__xtc_freed_check_on:                   ; @_xtc_freed_check_on
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh368:
	adrp	x0, l_.str.14@PAGE
Lloh369:
	add	x0, x0, l_.str.14@PAGEOFF
	bl	_getenv
	cbz	x0, LBB177_3
; %bb.1:
	ldrb	w8, [x0]
	cbz	w8, LBB177_3
; %bb.2:
	mov	x1, #0                          ; =0x0
	mov	w2, #10                         ; =0xa
	bl	_strtoul
	b	LBB177_4
LBB177_3:
	mov	w0, #64                         ; =0x40
LBB177_4:
	cmp	x0, #1
	csinc	x8, x0, xzr, hi
	lsl	x8, x8, #20
Lloh370:
	adrp	x9, _xt_cf_cap@PAGE
	str	x8, [x9, _xt_cf_cap@PAGEOFF]
	mov	w8, #1                          ; =0x1
Lloh371:
	adrp	x9, _xt_cf_on@PAGE
	strb	w8, [x9, _xt_cf_on@PAGEOFF]
	ldp	x29, x30, [sp], #16             ; 16-byte Folded Reload
	ret
	.loh AdrpAdd	Lloh368, Lloh369
	.loh AdrpAdrp	Lloh370, Lloh371
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_freed_site                ; -- Begin function _xtc_freed_site
	.p2align	2
__xtc_freed_site:                       ; @_xtc_freed_site
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #64
	stp	x22, x21, [sp, #16]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #48]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 64
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x8, #61453                      ; =0xf00d
	movk	x8, #61453, lsl #16
	movk	x8, #57005, lsl #32
	cmp	x0, x8
	mov	x19, #61453                     ; =0xf00d
	movk	x19, #61453, lsl #16
	movk	x19, #2989, lsl #32
	ccmp	x0, x19, #4, ne
	b.eq	LBB178_6
; %bb.1:
	cbz	x0, LBB178_5
; %bb.2:
	adrp	x8, _xt_cf_on@PAGE
	ldrb	w8, [x8, _xt_cf_on@PAGEOFF]
	cbz	w8, LBB178_5
; %bb.3:
	ldur	w8, [x0, #-8]
	mov	w9, #20292                      ; =0x4f44
	movk	w9, #22612, lsl #16
	cmp	w8, w9
	b.ne	LBB178_5
; %bb.4:
Lloh372:
	adrp	x2, l_.str.18@PAGE
Lloh373:
	add	x2, x2, l_.str.18@PAGEOFF
	mov	x19, x1
	bl	__xtc_check_live
	mov	x1, x19
LBB178_5:
	adrp	x8, _xt_cf_rel@PAGE
	str	x1, [x8, _xt_cf_rel@PAGEOFF]
	ldp	x29, x30, [sp, #48]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #32]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             ; 16-byte Folded Reload
	add	sp, sp, #64
	ret
LBB178_6:
	mov	x20, x0
	mov	x0, #0                          ; =0x0
	mov	x21, x1
	bl	_fflush
Lloh374:
	adrp	x8, ___stderrp@GOTPAGE
Lloh375:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh376:
	ldr	x0, [x8]
Lloh377:
	adrp	x8, l_.str.17@PAGE
Lloh378:
	add	x8, x8, l_.str.17@PAGEOFF
Lloh379:
	adrp	x9, l_.str.16@PAGE
Lloh380:
	add	x9, x9, l_.str.16@PAGEOFF
	cmp	x20, x19
	csel	x8, x9, x8, eq
	stp	x21, x8, [sp]
Lloh381:
	adrp	x1, l_.str.15@PAGE
Lloh382:
	add	x1, x1, l_.str.15@PAGEOFF
	bl	_fprintf
	mov	w0, #70                         ; =0x46
	bl	__exit
	.loh AdrpAdd	Lloh372, Lloh373
	.loh AdrpAdd	Lloh381, Lloh382
	.loh AdrpAdd	Lloh379, Lloh380
	.loh AdrpAdd	Lloh377, Lloh378
	.loh AdrpLdrGotLdr	Lloh374, Lloh375, Lloh376
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_check_live                ; -- Begin function _xtc_check_live
	.p2align	2
__xtc_check_live:                       ; @_xtc_check_live
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #96
	stp	x22, x21, [sp, #48]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #80]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 96
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	cbz	x0, LBB179_3
; %bb.1:
	adrp	x8, _xt_cf_on@PAGE
	ldrb	w8, [x8, _xt_cf_on@PAGEOFF]
	cbz	w8, LBB179_3
; %bb.2:
	ldr	w8, [x0, #-8]!
	mov	w9, #20292                      ; =0x4f44
	movk	w9, #22612, lsl #16
	cmp	w8, w9
	b.eq	LBB179_4
LBB179_3:
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	add	sp, sp, #96
	ret
LBB179_4:
	mov	x20, x0
	stp	x2, x1, [sp, #32]               ; 16-byte Folded Spill
Lloh383:
	adrp	x19, _xt_cf_lk@PAGE
Lloh384:
	add	x19, x19, _xt_cf_lk@PAGEOFF
	mov	w21, #1                         ; =0x1
	swpa	w21, w8, [x19]
	cbz	w8, LBB179_6
LBB179_5:                               ; =>This Inner Loop Header: Depth=1
	mov	w0, #1                          ; =0x1
	bl	_usleep
	swpa	w21, w8, [x19]
	cbnz	w8, LBB179_5
LBB179_6:
	mov	x8, #0                          ; =0x0
Lloh385:
	adrp	x9, _xt_cf_blk@PAGE
Lloh386:
	add	x9, x9, _xt_cf_blk@PAGEOFF
LBB179_7:                               ; =>This Inner Loop Header: Depth=1
	ldr	x10, [x9, x8]
	cmp	x10, x20
	b.eq	LBB179_10
; %bb.8:                                ;   in Loop: Header=BB179_7 Depth=1
	add	x8, x8, #8
	cmp	x8, #128, lsl #12               ; =524288
	b.ne	LBB179_7
; %bb.9:
	mov	x20, #0                         ; =0x0
	b	LBB179_11
LBB179_10:
Lloh387:
	adrp	x9, _xt_cf_where@PAGE
Lloh388:
	add	x9, x9, _xt_cf_where@PAGEOFF
	ldr	x20, [x9, x8]
LBB179_11:
	stlr	wzr, [x19]
	mov	x0, #0                          ; =0x0
	bl	_fflush
Lloh389:
	adrp	x8, ___stderrp@GOTPAGE
Lloh390:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh391:
	ldr	x0, [x8]
	cbnz	x20, LBB179_13
; %bb.12:
	ldp	x9, x8, [sp, #32]               ; 16-byte Folded Reload
	stp	x8, x9, [sp]
Lloh392:
	adrp	x1, l_.str.20@PAGE
Lloh393:
	add	x1, x1, l_.str.20@PAGEOFF
	b	LBB179_14
LBB179_13:
	ldp	x9, x8, [sp, #32]               ; 16-byte Folded Reload
	stp	x9, x20, [sp, #8]
	str	x8, [sp]
Lloh394:
	adrp	x1, l_.str.19@PAGE
Lloh395:
	add	x1, x1, l_.str.19@PAGEOFF
LBB179_14:
	bl	_fprintf
	mov	w0, #70                         ; =0x46
	bl	__exit
	.loh AdrpAdd	Lloh383, Lloh384
	.loh AdrpAdd	Lloh385, Lloh386
	.loh AdrpAdd	Lloh387, Lloh388
	.loh AdrpLdrGotLdr	Lloh389, Lloh390, Lloh391
	.loh AdrpAdd	Lloh392, Lloh393
	.loh AdrpAdd	Lloh394, Lloh395
	.cfi_endproc
                                        ; -- End function
	.globl	__xtc_set_plain_plugin          ; -- Begin function _xtc_set_plain_plugin
	.p2align	2
__xtc_set_plain_plugin:                 ; @_xtc_set_plain_plugin
	.cfi_startproc
; %bb.0:
	adrp	x8, _xt_plain_plugin@PAGE
	str	w0, [x8, _xt_plain_plugin@PAGEOFF]
	ret
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function xt_simd_fault
_xt_simd_fault:                         ; @xt_simd_fault
	.cfi_startproc
; %bb.0:
	stp	x22, x21, [sp, #-48]!           ; 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #32]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 48
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	mov	x19, x0
	ldr	x20, [x1, #24]
	adrp	x21, __xt_threads_active@PAGE
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB181_2
; %bb.1:
Lloh396:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh397:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_lock
LBB181_2:
Lloh398:
	adrp	x8, _xt_simd_n@PAGE
Lloh399:
	ldr	x10, [x8, _xt_simd_n@PAGEOFF]
Lloh400:
	adrp	x8, _xt_simd_tab@PAGE
	mov	x9, #0                          ; =0x0
	cbz	x10, LBB181_5
; %bb.3:
	ldr	x11, [x8, _xt_simd_tab@PAGEOFF]
	and	x12, x20, #0xffffffffffffff
LBB181_4:                               ; =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	ldr	x14, [x11, x14, lsl #3]
	lsr	x13, x13, #1
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	LBB181_4
LBB181_5:
	cbz	x9, LBB181_11
; %bb.6:
	and	x11, x20, #0xffffffffffffff
	ldr	x8, [x8, _xt_simd_tab@PAGEOFF]
	sub	x10, x9, #1
	add	x9, x8, x10, lsl #4
	ldr	x9, [x9, #8]
	and	x12, x9, #0xffffffffffffff
	cmp	x11, x12
	b.hs	LBB181_11
; %bb.7:
	lsl	x11, x10, #1
Lloh401:
	adrp	x12, _xt_simd_flag@PAGE
Lloh402:
	ldr	x12, [x12, _xt_simd_flag@PAGEOFF]
	ldrb	w13, [x12, x10]
	tbnz	w13, #1, LBB181_20
; %bb.8:
	tbz	w13, #0, LBB181_10
; %bb.9:
	and	w13, w13, #0xfc
	strb	w13, [x12, x10]
	ldr	x8, [x8, x11, lsl #3]
	mov	w10, #16383                     ; =0x3fff
	sub	x9, x9, x8
	add	x9, x9, x10
	and	x0, x8, #0xffffffffffffff
	and	x1, x9, #0xffffffffffffc000
	mov	w2, #3                          ; =0x3
	bl	_mprotect
LBB181_10:
	mov	x20, #0                         ; =0x0
	b	LBB181_21
LBB181_11:
	mov	x20, #0                         ; =0x0
	mov	w22, #0                         ; =0x0
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbz	w8, LBB181_13
LBB181_12:
Lloh403:
	adrp	x0, _xt_rt_mtx@PAGE
Lloh404:
	add	x0, x0, _xt_rt_mtx@PAGEOFF
	bl	_pthread_mutex_unlock
LBB181_13:
	cbz	x20, LBB181_17
; %bb.14:
Lloh405:
	adrp	x8, _xt_simd_hook_code@PAGE
Lloh406:
	ldr	x8, [x8, _xt_simd_hook_code@PAGEOFF]
	cbz	x8, LBB181_16
; %bb.15:
Lloh407:
	adrp	x9, _xt_simd_hook_recv@PAGE
Lloh408:
	ldr	x0, [x9, _xt_simd_hook_recv@PAGEOFF]
	mov	x1, x20
	mov	w2, #0                          ; =0x0
	blr	x8
	cbnz	w0, LBB181_17
LBB181_16:
	mov	w22, #0                         ; =0x0
LBB181_17:
	cbz	w22, LBB181_19
; %bb.18:
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
	ret
LBB181_19:
	cmp	w19, #11
	cset	w8, ne
Lloh409:
	adrp	x9, _xt_simd_old@PAGE
Lloh410:
	add	x9, x9, _xt_simd_old@PAGEOFF
	add	x1, x9, w8, uxtw #4
	mov	x0, x19
	mov	x2, #0                          ; =0x0
	ldp	x29, x30, [sp, #32]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #16]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp], #48             ; 16-byte Folded Reload
	b	_sigaction
LBB181_20:
	ldr	x20, [x8, x11, lsl #3]
LBB181_21:
	mov	w22, #1                         ; =0x1
	ldr	w8, [x21, __xt_threads_active@PAGEOFF]
	cbnz	w8, LBB181_12
	b	LBB181_13
	.loh AdrpAdd	Lloh396, Lloh397
	.loh AdrpAdrp	Lloh398, Lloh400
	.loh AdrpLdr	Lloh398, Lloh399
	.loh AdrpLdr	Lloh401, Lloh402
	.loh AdrpAdd	Lloh403, Lloh404
	.loh AdrpLdr	Lloh405, Lloh406
	.loh AdrpLdr	Lloh407, Lloh408
	.loh AdrpAdd	Lloh409, Lloh410
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function xt_wtab_put
_xt_wtab_put:                           ; @xt_wtab_put
	.cfi_startproc
; %bb.0:
	stp	x28, x27, [sp, #-96]!           ; 16-byte Folded Spill
	stp	x26, x25, [sp, #16]             ; 16-byte Folded Spill
	stp	x24, x23, [sp, #32]             ; 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             ; 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             ; 16-byte Folded Spill
	stp	x29, x30, [sp, #80]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 96
	.cfi_offset w30, -8
	.cfi_offset w29, -16
	.cfi_offset w19, -24
	.cfi_offset w20, -32
	.cfi_offset w21, -40
	.cfi_offset w22, -48
	.cfi_offset w23, -56
	.cfi_offset w24, -64
	.cfi_offset w25, -72
	.cfi_offset w26, -80
	.cfi_offset w27, -88
	.cfi_offset w28, -96
	mov	x19, x1
	mov	x20, x0
	adrp	x22, _xt_wtab_used@PAGE
	ldr	x8, [x22, _xt_wtab_used@PAGEOFF]
	lsl	x8, x8, #1
	add	x8, x8, #2
	adrp	x24, _xt_wtab_cap@PAGE
	ldr	x26, [x24, _xt_wtab_cap@PAGEOFF]
	adrp	x25, _xt_wtab@PAGE
	adrp	x23, _xt_wtab_n@PAGE
	cmp	x8, x26
	b.ls	LBB182_10
; %bb.1:
	ldr	x21, [x25, _xt_wtab@PAGEOFF]
	lsl	x8, x26, #1
	mov	w9, #64                         ; =0x40
	cmp	x26, #0
	csel	x8, x9, x8, eq
	ldr	x9, [x23, _xt_wtab_n@PAGEOFF]
	lsl	x9, x9, #1
LBB182_2:                               ; =>This Inner Loop Header: Depth=1
	mov	x0, x8
	lsl	x8, x8, #1
	cmp	x9, x0
	b.hs	LBB182_2
; %bb.3:
	str	x0, [x24, _xt_wtab_cap@PAGEOFF]
	mov	w1, #16                         ; =0x10
	bl	_calloc
	str	x0, [x25, _xt_wtab@PAGEOFF]
	cbz	x0, LBB182_15
; %bb.4:
	str	xzr, [x23, _xt_wtab_n@PAGEOFF]
	str	xzr, [x22, _xt_wtab_used@PAGEOFF]
	cbz	x26, LBB182_9
; %bb.5:
	add	x27, x21, #8
	b	LBB182_7
LBB182_6:                               ;   in Loop: Header=BB182_7 Depth=1
	add	x27, x27, #16
	subs	x26, x26, #1
	b.eq	LBB182_9
LBB182_7:                               ; =>This Inner Loop Header: Depth=1
	ldur	x0, [x27, #-8]
	cmp	x0, #2
	b.lo	LBB182_6
; %bb.8:                                ;   in Loop: Header=BB182_7 Depth=1
	ldr	x1, [x27]
	bl	_xt_wtab_put
	b	LBB182_6
LBB182_9:
	mov	x0, x21
	bl	_free
LBB182_10:
	lsr	x8, x20, #3
	eor	x8, x8, x20, lsr #20
	mov	w9, #54459                      ; =0xd4bb
	movk	w9, #60762, lsl #16
	mul	x8, x8, x9
	eor	x10, x8, x8, lsr #11
	ldr	x8, [x24, _xt_wtab_cap@PAGEOFF]
	sub	x9, x8, #1
	ldr	x8, [x25, _xt_wtab@PAGEOFF]
LBB182_11:                              ; =>This Inner Loop Header: Depth=1
	and	x12, x10, x9
	lsl	x10, x12, #4
	ldr	x11, [x8, x10]
	add	x10, x12, #1
	cmp	x11, #1
	b.hi	LBB182_11
; %bb.12:
	add	x8, x8, x12, lsl #4
	cbnz	x11, LBB182_14
; %bb.13:
	ldr	x9, [x22, _xt_wtab_used@PAGEOFF]
	add	x9, x9, #1
	str	x9, [x22, _xt_wtab_used@PAGEOFF]
LBB182_14:
	stp	x20, x19, [x8]
	ldr	x8, [x23, _xt_wtab_n@PAGEOFF]
	add	x8, x8, #1
	str	x8, [x23, _xt_wtab_n@PAGEOFF]
	ldp	x29, x30, [sp, #80]             ; 16-byte Folded Reload
	ldp	x20, x19, [sp, #64]             ; 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             ; 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             ; 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             ; 16-byte Folded Reload
	ldp	x28, x27, [sp], #96             ; 16-byte Folded Reload
	ret
LBB182_15:
	bl	_xt_wtab_put.cold.1
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function _xtc_alloc_object.cold.1
__xtc_alloc_object.cold.1:              ; @_xtc_alloc_object.cold.1
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh411:
	adrp	x8, ___stderrp@GOTPAGE
Lloh412:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh413:
	ldr	x8, [x8]
	str	x0, [sp]
Lloh414:
	adrp	x1, l_.str.1@PAGE
Lloh415:
	add	x1, x1, l_.str.1@PAGEOFF
	mov	x0, x8
	bl	_fprintf
	bl	_abort
	.loh AdrpAdd	Lloh414, Lloh415
	.loh AdrpLdrGotLdr	Lloh411, Lloh412, Lloh413
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function _xtc_alloc_object.cold.2
__xtc_alloc_object.cold.2:              ; @_xtc_alloc_object.cold.2
	.cfi_startproc
; %bb.0:
	sub	sp, sp, #32
	stp	x29, x30, [sp, #16]             ; 16-byte Folded Spill
	.cfi_def_cfa_offset 32
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh416:
	adrp	x8, ___stderrp@GOTPAGE
Lloh417:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh418:
	ldr	x8, [x8]
	mov	w9, #1                          ; =0x1
	stp	x9, x0, [sp]
Lloh419:
	adrp	x1, l_.str.21@PAGE
Lloh420:
	add	x1, x1, l_.str.21@PAGEOFF
	mov	x0, x8
	bl	_fprintf
	bl	_abort
	.loh AdrpAdd	Lloh419, Lloh420
	.loh AdrpLdrGotLdr	Lloh416, Lloh417, Lloh418
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function _xtc_ca_elem_check.cold.1
__xtc_ca_elem_check.cold.1:             ; @_xtc_ca_elem_check.cold.1
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh421:
	adrp	x8, ___stderrp@GOTPAGE
Lloh422:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh423:
	ldr	x3, [x8]
Lloh424:
	adrp	x0, l_.str.2@PAGE
Lloh425:
	add	x0, x0, l_.str.2@PAGEOFF
	mov	w1, #109                        ; =0x6d
	mov	w2, #1                          ; =0x1
	bl	_fwrite
	bl	_abort
	.loh AdrpAdd	Lloh424, Lloh425
	.loh AdrpLdrGotLdr	Lloh421, Lloh422, Lloh423
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function _xtc_weak_register.cold.1
__xtc_weak_register.cold.1:             ; @_xtc_weak_register.cold.1
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh426:
	adrp	x8, ___stderrp@GOTPAGE
Lloh427:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh428:
	ldr	x3, [x8]
Lloh429:
	adrp	x0, l_.str.23@PAGE
Lloh430:
	add	x0, x0, l_.str.23@PAGEOFF
	bl	_OUTLINED_FUNCTION_0
	bl	_abort
	.loh AdrpAdd	Lloh429, Lloh430
	.loh AdrpLdrGotLdr	Lloh426, Lloh427, Lloh428
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function xt_wtab_put.cold.1
_xt_wtab_put.cold.1:                    ; @xt_wtab_put.cold.1
	.cfi_startproc
; %bb.0:
	stp	x29, x30, [sp, #-16]!           ; 16-byte Folded Spill
	.cfi_def_cfa_offset 16
	.cfi_offset w30, -8
	.cfi_offset w29, -16
Lloh431:
	adrp	x8, ___stderrp@GOTPAGE
Lloh432:
	ldr	x8, [x8, ___stderrp@GOTPAGEOFF]
Lloh433:
	ldr	x3, [x8]
Lloh434:
	adrp	x0, l_.str.23@PAGE
Lloh435:
	add	x0, x0, l_.str.23@PAGEOFF
	bl	_OUTLINED_FUNCTION_0
	bl	_abort
	.loh AdrpAdd	Lloh434, Lloh435
	.loh AdrpLdrGotLdr	Lloh431, Lloh432, Lloh433
	.cfi_endproc
                                        ; -- End function
	.p2align	2                               ; -- Begin function OUTLINED_FUNCTION_0
_OUTLINED_FUNCTION_0:                   ; @OUTLINED_FUNCTION_0 Thunk
	.cfi_startproc
; %bb.0:
	mov	w1, #37                         ; =0x25
	mov	w2, #1                          ; =0x1
	b	_fwrite
	.cfi_endproc
                                        ; -- End function
	.section	__TEXT,__cstring,cstring_literals
l_.str:                                 ; @.str
	.asciz	"xcc: out of memory allocating %lu x %lu bytes\n"

l_.str.1:                               ; @.str.1
	.asciz	"xcc: out of memory allocating %lu bytes\n"

	.globl	__xtc_simd_free_hook            ; @_xtc_simd_free_hook
.zerofill __DATA,__common,__xtc_simd_free_hook,8,3
.zerofill __DATA,__bss,_xt_simd_tab,8,3 ; @xt_simd_tab
.zerofill __DATA,__bss,_xt_simd_hook_recv,8,3 ; @xt_simd_hook_recv
.zerofill __DATA,__bss,_xt_simd_hook_code,8,3 ; @xt_simd_hook_code
.zerofill __DATA,__bss,_xt_plain_plugin,4,2 ; @xt_plain_plugin
.zerofill __DATA,__bss,_xt_simd_flag,8,3 ; @xt_simd_flag
.zerofill __DATA,__bss,_xt_btab,8,3     ; @xt_btab
l_.str.2:                               ; @.str.2
	.asciz	"xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n"

.zerofill __DATA,__bss,_xt_wtab_n,8,3   ; @xt_wtab_n
l_.str.3:                               ; @.str.3
	.asciz	"%.6f"

l_.str.4:                               ; @.str.4
	.asciz	"%.10f"

.zerofill __DATA,__bss,_xt_rand_seeded,1,2 ; @xt_rand_seeded
.zerofill __DATA,__bss,_xt_clk_origin,8,3 ; @xt_clk_origin
.zerofill __DATA,__bss,__xtc_bank_regions,6144,3 ; @_xtc_bank_regions
.zerofill __DATA,__bss,_xt_files,64,3   ; @xt_files
l_.str.5:                               ; @.str.5
	.asciz	"rb"

l_.str.6:                               ; @.str.6
	.space	1

	.private_extern	___xt_stack_guard       ; @__xt_stack_guard
	.comm	___xt_stack_guard,8,3
l_.str.7:                               ; @.str.7
	.asciz	"xcc: stack smashing detected (a local array was written past its end)\n"

.zerofill __DATA,__bss,_xt_argc_v,4,2   ; @xt_argc_v
.zerofill __DATA,__bss,_xt_argv_v,8,3   ; @xt_argv_v
.zerofill __DATA,__bss,_xt_exit_drain_recv,8,3 ; @xt_exit_drain_recv
.zerofill __DATA,__bss,_xt_exit_drain_code,8,3 ; @xt_exit_drain_code
.zerofill __DATA,__bss,_xt_warm_busy,4,2 ; @xt_warm_busy
	.globl	__xt_threads_active             ; @_xt_threads_active
.zerofill __DATA,__common,__xt_threads_active,4,2
.zerofill __DATA,__bss,_xt_rt_mtx,64,3  ; @xt_rt_mtx
.zerofill __DATA,__bss,_xt_sinit_n,4,2  ; @xt_sinit_n
.zerofill __DATA,__bss,_xt_sinit_flag,256,3 ; @xt_sinit_flag
.zerofill __DATA,__bss,_xt_sinit_owner,128,2 ; @xt_sinit_owner
	.section	__DATA,__data
	.globl	__xt_simd_level                 ; @_xt_simd_level
	.p2align	2, 0x0
__xt_simd_level:
	.long	4294967295                      ; 0xffffffff

	.section	__TEXT,__cstring,cstring_literals
l_.str.8:                               ; @.str.8
	.asciz	"hw.optional.arm.FEAT_DIT"

	.private_extern	___xt_has_dit           ; @__xt_has_dit
	.comm	___xt_has_dit,1,0
l_.str.9:                               ; @.str.9
	.asciz	"XC_SIMD"

l_.str.10:                              ; @.str.10
	.asciz	"base"

l_.str.11:                              ; @.str.11
	.asciz	"fp16"

l_.str.12:                              ; @.str.12
	.asciz	"xc: XC_SIMD=fp16, but this machine has no FP16 arithmetic; using base\n"

.zerofill __DATA,__bss,_xt_dz_hook_code,8,3 ; @xt_dz_hook_code
.zerofill __DATA,__bss,_xt_dz_hook_recv,8,3 ; @xt_dz_hook_recv
.zerofill __DATA,__bss,_xt_dz_owner,4,2 ; @xt_dz_owner
l_.str.13:                              ; @.str.13
	.asciz	"xcc: %s: integer division by zero\n"

l_.str.14:                              ; @.str.14
	.asciz	"XC_FREED_QUARANTINE"

.zerofill __DATA,__bss,_xt_cf_cap,8,3   ; @xt_cf_cap
.zerofill __DATA,__bss,_xt_cf_on,1,2    ; @xt_cf_on
l_.str.15:                              ; @.str.15
	.asciz	"xcc: %s: release of an object that was %s\n"

l_.str.16:                              ; @.str.16
	.asciz	"never set on this path"

l_.str.17:                              ; @.str.17
	.asciz	"already released"

l_.str.18:                              ; @.str.18
	.asciz	"object"

.zerofill __DATA,__bss,_xt_cf_rel,8,3   ; @xt_cf_rel
.zerofill __DATA,__bss,_xt_cf_at,4,2    ; @xt_cf_at
.zerofill __DATA,__bss,_xt_cf_blk,524288,3 ; @xt_cf_blk
.zerofill __DATA,__bss,_xt_cf_len,524288,3 ; @xt_cf_len
.zerofill __DATA,__bss,_xt_cf_held,8,3  ; @xt_cf_held
.zerofill __DATA,__bss,_xt_cf_where,524288,3 ; @xt_cf_where
l_.str.19:                              ; @.str.19
	.asciz	"xcc: %s: use of a freed %s (freed by the release at %s)\n"

l_.str.20:                              ; @.str.20
	.asciz	"xcc: %s: use of a freed %s\n"

l_.str.21:                              ; @.str.21
	.asciz	"xcc: an allocation of %lu x %lu bytes overflows\n"

.zerofill __DATA,__bss,_xt_simd_n,8,3   ; @xt_simd_n
.zerofill __DATA,__bss,_xt_simd_cap,8,3 ; @xt_simd_cap
.zerofill __DATA,__bss,_xt_simd_installed,1,2 ; @xt_simd_installed
.zerofill __DATA,__bss,_xt_simd_old,32,3 ; @xt_simd_old
.zerofill __DATA,__bss,_xt_arena,8,3    ; @xt_arena
.zerofill __DATA,__bss,_xt_aspan,8,3    ; @xt_aspan
.zerofill __DATA,__bss,_xt_amap,8,3     ; @xt_amap
.zerofill __DATA,__bss,_xt_afree,64,3   ; @xt_afree
.zerofill __DATA,__bss,_xt_atop,8,3     ; @xt_atop
.zerofill __DATA,__bss,_xt_aruns,8,3    ; @xt_aruns
l_.str.22:                              ; @.str.22
	.asciz	"XC_CLASS_ARENA_LIMIT"

.zerofill __DATA,__bss,_xt_wcell_free,8,3 ; @xt_wcell_free
l_.str.23:                              ; @.str.23
	.asciz	"xcc: out of memory (weak references)\n"

.zerofill __DATA,__bss,_xt_wtab_used,8,3 ; @xt_wtab_used
.zerofill __DATA,__bss,_xt_wtab_cap,8,3 ; @xt_wtab_cap
.zerofill __DATA,__bss,_xt_wtab,8,3     ; @xt_wtab
l_.str.24:                              ; @.str.24
	.asciz	"%.*f"

l_.str.25:                              ; @.str.25
	.asciz	"hw.optional.arm.FEAT_FP16"

.zerofill __DATA,__bss,_xt_cf_lk,4,2    ; @xt_cf_lk
.subsections_via_symbols
