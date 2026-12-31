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

// rt-android.s — the self-hosted arm64/Android runtime (ARC/heap/weak +
// print + math + threads + files). GENERATED from src/xtc/support-src/rt.c
// by tools/regen-runtimes.py (android) — do not hand-edit; regenerate.
//
// The Android twin of rt-macos.s, and generated the same way: clang runs
// ONCE, here, and never during a user compile — XAArm64Assembler assembles
// this text like any other, which is what keeps `-A android` free of the NDK.
// It must come from the NDK clang rather than the host one because
// Darwin/arm64 passes varargs on the STACK and AAPCS64 passes them in
// registers, so a macOS-generated runtime would hand Android's printf its
// arguments in the wrong places.
//
// Object header = 38 bytes, magic 0x58544F42 at base, refcount u16 at obj-2,
// weak head at obj-10 — the same contract every other target uses. Imports
// (bionic): libc.so for calloc/free/stdio/pthread, libm.so for the _xm_*
// wrappers' tail calls.
// regenerated with: Android (12027248, +pgo, -bolt, +lto, -mlgo, based on r522817) clang version 18.0.1 (https://android.googlesource.com/toolchain/llvm-project d8003a456d14a3deb8054cdaa529ffbf02d9b262)
	.text
	.file	"rt.c"
	.globl	_xtc_alloc                      // -- Begin function _xtc_alloc
	.p2align	2
	.type	_xtc_alloc,@function
_xtc_alloc:                             // @_xtc_alloc
// %bb.0:
	stp	x30, x21, [sp, #-32]!           // 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	mov	x21, x2
	mov	x19, x1
	mov	x20, x0
	cbz	x1, .Lrt_BB0_2
// %bb.1:
	mov	x8, #-1048577                   // =0xffffffffffefffff
	udiv	x8, x8, x19
	cmp	x8, x20
	b.lo	.Lrt_BB0_5
.Lrt_BB0_2:
	mul	x8, x19, x20
	mov	w9, #16                         // =0x10
	mov	w0, #1                          // =0x1
	cmp	x8, #16
	csel	x8, x8, x9, hi
	add	x1, x8, #40
	bl	calloc
	cbz	x0, .Lrt_BB0_4
// %bb.3:
	mov	x9, #20290                      // =0x4f42
	mov	x8, x0
	movk	x9, #22612, lsl #16
	stp	x21, xzr, [x8, #16]
	movk	x9, #1, lsl #32
	str	x9, [x0, #32]
	stp	x19, x20, [x0], #40
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x21, [sp], #32             // 16-byte Folded Reload
	ret
.Lrt_BB0_4:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str
	add	x1, x1, :lo12:.Lrt_.str
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x20
	mov	x3, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_BB0_5:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.20
	add	x1, x1, :lo12:.Lrt_.str.20
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x20
	mov	x3, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_func_end0:
	.size	_xtc_alloc, .Lrt_func_end0-_xtc_alloc
                                        // -- End function
	.globl	_xtc_dealloc_get                // -- Begin function _xtc_dealloc_get
	.p2align	2
	.type	_xtc_dealloc_get,@function
_xtc_dealloc_get:                       // @_xtc_dealloc_get
// %bb.0:
	ldur	x0, [x0, #-24]
	ret
.Lrt_func_end1:
	.size	_xtc_dealloc_get, .Lrt_func_end1-_xtc_dealloc_get
                                        // -- End function
	.globl	_xtc_dealloc_set                // -- Begin function _xtc_dealloc_set
	.p2align	2
	.type	_xtc_dealloc_set,@function
_xtc_dealloc_set:                       // @_xtc_dealloc_set
// %bb.0:
	stur	x1, [x0, #-24]
	ret
.Lrt_func_end2:
	.size	_xtc_dealloc_set, .Lrt_func_end2-_xtc_dealloc_set
                                        // -- End function
	.globl	_xtc_alloc_usable               // -- Begin function _xtc_alloc_usable
	.p2align	2
	.type	_xtc_alloc_usable,@function
_xtc_alloc_usable:                      // @_xtc_alloc_usable
// %bb.0:
	ldp	x9, x8, [x0, #-40]
	mul	x0, x9, x8
	ret
.Lrt_func_end3:
	.size	_xtc_alloc_usable, .Lrt_func_end3-_xtc_alloc_usable
                                        // -- End function
	.globl	_xtc_alloc_object               // -- Begin function _xtc_alloc_object
	.p2align	2
	.type	_xtc_alloc_object,@function
_xtc_alloc_object:                      // @_xtc_alloc_object
// %bb.0:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	x19, x0
	cmn	x0, #256, lsl #12               // =1048576
	b.hs	.Lrt_BB4_3
// %bb.1:
	add	x1, x19, #8
	mov	w0, #1                          // =0x1
	bl	calloc
	cbz	x0, .Lrt_BB4_4
// %bb.2:
	mov	x8, #20302                      // =0x4f4e
	movk	x8, #22612, lsl #16
	movk	x8, #1, lsl #32
	str	x8, [x0], #8
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	ret
.Lrt_BB4_3:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.20
	add	x1, x1, :lo12:.Lrt_.str.20
	ldr	x8, [x8, :got_lo12:stderr]
	mov	w2, #1                          // =0x1
	mov	x3, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_BB4_4:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.1
	add	x1, x1, :lo12:.Lrt_.str.1
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_func_end4:
	.size	_xtc_alloc_object, .Lrt_func_end4-_xtc_alloc_object
                                        // -- End function
	.globl	_xtc_new_u8                     // -- Begin function _xtc_new_u8
	.p2align	2
	.type	_xtc_new_u8,@function
_xtc_new_u8:                            // @_xtc_new_u8
// %bb.0:
	mov	w1, #1                          // =0x1
	cmp	x0, #16, lsl #12                // =65536
	b.lo	.Lrt_BB5_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB5_2:
	cmp	x0, #1024
	b.lo	.Lrt_BB5_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB5_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end5:
	.size	_xtc_new_u8, .Lrt_func_end5-_xtc_new_u8
                                        // -- End function
	.globl	_xtc_alloc_aligned              // -- Begin function _xtc_alloc_aligned
	.p2align	2
	.type	_xtc_alloc_aligned,@function
_xtc_alloc_aligned:                     // @_xtc_alloc_aligned
// %bb.0:
	stp	x29, x30, [sp, #-96]!           // 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	mov	x22, x2
	mov	x21, x0
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	mov	x20, x1
	stp	x28, x27, [sp, #16]             // 16-byte Folded Spill
	stp	x26, x25, [sp, #32]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	cbz	x1, .Lrt_BB6_2
// %bb.1:
	mov	x8, #-1048577                   // =0xffffffffffefffff
	udiv	x8, x8, x20
	cmp	x8, x21
	b.lo	.Lrt_BB6_28
.Lrt_BB6_2:
	mul	x23, x20, x21
	mov	w8, #16                         // =0x10
	mov	w9, #16383                      // =0x3fff
	mov	w0, #1                          // =0x1
	cmp	x23, #16
	csel	x8, x23, x8, hi
	add	x8, x8, x9
	mov	w9, #16432                      // =0x4030
	and	x8, x8, #0xffffffffffffc000
	add	x1, x8, x9
	bl	calloc
	cbz	x0, .Lrt_BB6_27
// %bb.3:
	mov	w8, #16431                      // =0x402f
	add	x28, x0, x8
	mov	x8, #20291                      // =0x4f43
	and	x19, x28, #0xffffffffffffc000
	movk	x8, #22612, lsl #16
	stp	x21, x22, [x19, #-32]
	movk	x8, #1, lsl #32
	adrp	x21, _xt_threads_active
	stp	xzr, x8, [x19, #-16]
	ldr	w8, [x21, :lo12:_xt_threads_active]
	stp	x0, x20, [x19, #-48]
	cbz	w8, .Lrt_BB6_5
// %bb.4:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB6_5:
	adrp	x25, xt_simd_n
	adrp	x29, xt_simd_cap
	adrp	x27, xt_simd_tab
	ldr	x26, [x25, :lo12:xt_simd_n]
	ldr	x8, [x29, :lo12:xt_simd_cap]
	adrp	x22, xt_simd_flag
	cmp	x26, x8
	b.ne	.Lrt_BB6_17
// %bb.6:
	lsl	x9, x8, #1
	cmp	x8, #0
	mov	w8, #64                         // =0x40
	mov	w1, #8                          // =0x8
	csel	x20, x8, x9, eq
	lsl	x0, x20, #1
	bl	calloc
	mov	x21, x0
	mov	x0, x20
	mov	w1, #1                          // =0x1
	bl	calloc
	cmp	x21, #0
	mov	x22, x0
	ccmp	x0, #0, #4, ne
	cset	w24, ne
	b.eq	.Lrt_BB6_14
// %bb.7:
	lsl	x8, x26, #1
	cbz	x8, .Lrt_BB6_10
// %bb.8:
	ldr	x9, [x27, :lo12:xt_simd_tab]
	mov	x10, x21
.Lrt_BB6_9:                                // =>This Inner Loop Header: Depth=1
	ldr	x11, [x9], #8
	subs	x8, x8, #1
	str	x11, [x10], #8
	b.ne	.Lrt_BB6_9
.Lrt_BB6_10:
	cbz	x26, .Lrt_BB6_13
// %bb.11:
	adrp	x8, xt_simd_flag
	mov	x9, x22
	ldr	x8, [x8, :lo12:xt_simd_flag]
.Lrt_BB6_12:                               // =>This Inner Loop Header: Depth=1
	ldrb	w10, [x8], #1
	subs	x26, x26, #1
	strb	w10, [x9], #1
	b.ne	.Lrt_BB6_12
.Lrt_BB6_13:
	ldr	x0, [x27, :lo12:xt_simd_tab]
	bl	free
	adrp	x26, xt_simd_flag
	ldr	x0, [x26, :lo12:xt_simd_flag]
	bl	free
	str	x21, [x27, :lo12:xt_simd_tab]
	adrp	x21, _xt_threads_active
	str	x22, [x26, :lo12:xt_simd_flag]
	mov	x22, x26
	str	x20, [x29, :lo12:xt_simd_cap]
	b	.Lrt_BB6_16
.Lrt_BB6_14:
	mov	x0, x21
	bl	free
	mov	x0, x22
	bl	free
	adrp	x21, _xt_threads_active
	adrp	x22, xt_simd_flag
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB6_16
// %bb.15:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB6_16:
	cbz	w24, .Lrt_BB6_26
.Lrt_BB6_17:
	ldr	x8, [x25, :lo12:xt_simd_n]
	cbz	x8, .Lrt_BB6_21
// %bb.18:
	ldr	x10, [x27, :lo12:xt_simd_tab]
	mov	x9, xzr
	and	x11, x28, #0xffffffffffc000
	mov	x12, x8
.Lrt_BB6_19:                               // =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x10, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	.Lrt_BB6_19
// %bb.20:
	cmp	x8, x9
	b.hi	.Lrt_BB6_22
	b	.Lrt_BB6_24
.Lrt_BB6_21:
	mov	x9, xzr
	cmp	x8, x9
	b.ls	.Lrt_BB6_24
.Lrt_BB6_22:
	ldr	x10, [x27, :lo12:xt_simd_tab]
	mov	x11, x8
	add	x13, x10, x8, lsl #4
	ldr	x10, [x22, :lo12:xt_simd_flag]
	mov	x12, x13
.Lrt_BB6_23:                               // =>This Inner Loop Header: Depth=1
	ldr	x14, [x12, #-16]!
	ldur	x15, [x13, #-8]
	stp	x14, x15, [x13]
	add	x13, x10, x11
	sub	x11, x11, #1
	ldurb	w14, [x13, #-1]
	cmp	x11, x9
	strb	w14, [x13]
	mov	x13, x12
	b.hi	.Lrt_BB6_23
.Lrt_BB6_24:
	ldr	x10, [x27, :lo12:xt_simd_tab]
	add	x11, x19, x23
	add	x8, x8, #1
	add	x10, x10, x9, lsl #4
	stp	x19, x11, [x10]
	ldr	x10, [x22, :lo12:xt_simd_flag]
	strb	wzr, [x10, x9]
	ldr	w9, [x21, :lo12:_xt_threads_active]
	str	x8, [x25, :lo12:xt_simd_n]
	cbz	w9, .Lrt_BB6_26
// %bb.25:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB6_26:
	mov	x0, x19
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             // 16-byte Folded Reload
	ldp	x29, x30, [sp], #96             // 16-byte Folded Reload
	ret
.Lrt_BB6_27:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str
	add	x1, x1, :lo12:.Lrt_.str
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x21
	mov	x3, x20
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_BB6_28:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.20
	add	x1, x1, :lo12:.Lrt_.str.20
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x21
	mov	x3, x20
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_func_end6:
	.size	_xtc_alloc_aligned, .Lrt_func_end6-_xtc_alloc_aligned
                                        // -- End function
	.globl	_xtc_alloc_line                 // -- Begin function _xtc_alloc_line
	.p2align	2
	.type	_xtc_alloc_line,@function
_xtc_alloc_line:                        // @_xtc_alloc_line
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	mov	x19, x1
	mov	x20, x0
	cbz	x1, .Lrt_BB7_2
// %bb.1:
	mov	x8, #-1048577                   // =0xffffffffffefffff
	udiv	x8, x8, x19
	cmp	x8, x20
	b.lo	.Lrt_BB7_5
.Lrt_BB7_2:
	mov	x8, #112                        // =0x70
	madd	x1, x19, x20, x8
	mov	w0, #1                          // =0x1
	bl	calloc
	cbz	x0, .Lrt_BB7_4
// %bb.3:
	add	x9, x0, #111
	mov	x8, x0
	mov	x10, #20291                     // =0x4f43
	and	x0, x9, #0xffffffffffffffc0
	movk	x10, #22612, lsl #16
	stp	x20, xzr, [x0, #-32]
	movk	x10, #1, lsl #32
	stp	x8, x19, [x0, #-48]
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	stp	xzr, x10, [x0, #-16]
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_BB7_4:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str
	add	x1, x1, :lo12:.Lrt_.str
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x20
	mov	x3, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_BB7_5:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.20
	add	x1, x1, :lo12:.Lrt_.str.20
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x20
	mov	x3, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_func_end7:
	.size	_xtc_alloc_line, .Lrt_func_end7-_xtc_alloc_line
                                        // -- End function
	.globl	_xtc_new_i8                     // -- Begin function _xtc_new_i8
	.p2align	2
	.type	_xtc_new_i8,@function
_xtc_new_i8:                            // @_xtc_new_i8
// %bb.0:
	mov	w1, #1                          // =0x1
	cmp	x0, #16, lsl #12                // =65536
	b.lo	.Lrt_BB8_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB8_2:
	cmp	x0, #1024
	b.lo	.Lrt_BB8_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB8_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end8:
	.size	_xtc_new_i8, .Lrt_func_end8-_xtc_new_i8
                                        // -- End function
	.globl	_xtc_new_u16                    // -- Begin function _xtc_new_u16
	.p2align	2
	.type	_xtc_new_u16,@function
_xtc_new_u16:                           // @_xtc_new_u16
// %bb.0:
	lsl	x8, x0, #1
	mov	w1, #2                          // =0x2
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB9_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB9_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB9_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB9_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end9:
	.size	_xtc_new_u16, .Lrt_func_end9-_xtc_new_u16
                                        // -- End function
	.globl	_xtc_new_i16                    // -- Begin function _xtc_new_i16
	.p2align	2
	.type	_xtc_new_i16,@function
_xtc_new_i16:                           // @_xtc_new_i16
// %bb.0:
	lsl	x8, x0, #1
	mov	w1, #2                          // =0x2
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB10_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB10_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB10_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB10_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end10:
	.size	_xtc_new_i16, .Lrt_func_end10-_xtc_new_i16
                                        // -- End function
	.globl	_xtc_new_u32                    // -- Begin function _xtc_new_u32
	.p2align	2
	.type	_xtc_new_u32,@function
_xtc_new_u32:                           // @_xtc_new_u32
// %bb.0:
	lsl	x8, x0, #2
	mov	w1, #4                          // =0x4
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB11_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB11_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB11_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB11_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end11:
	.size	_xtc_new_u32, .Lrt_func_end11-_xtc_new_u32
                                        // -- End function
	.globl	_xtc_new_i32                    // -- Begin function _xtc_new_i32
	.p2align	2
	.type	_xtc_new_i32,@function
_xtc_new_i32:                           // @_xtc_new_i32
// %bb.0:
	lsl	x8, x0, #2
	mov	w1, #4                          // =0x4
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB12_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB12_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB12_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB12_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end12:
	.size	_xtc_new_i32, .Lrt_func_end12-_xtc_new_i32
                                        // -- End function
	.globl	_xtc_new_u64                    // -- Begin function _xtc_new_u64
	.p2align	2
	.type	_xtc_new_u64,@function
_xtc_new_u64:                           // @_xtc_new_u64
// %bb.0:
	lsl	x8, x0, #3
	mov	w1, #8                          // =0x8
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB13_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB13_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB13_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB13_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end13:
	.size	_xtc_new_u64, .Lrt_func_end13-_xtc_new_u64
                                        // -- End function
	.globl	_xtc_new_i64                    // -- Begin function _xtc_new_i64
	.p2align	2
	.type	_xtc_new_i64,@function
_xtc_new_i64:                           // @_xtc_new_i64
// %bb.0:
	lsl	x8, x0, #3
	mov	w1, #8                          // =0x8
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB14_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB14_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB14_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB14_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end14:
	.size	_xtc_new_i64, .Lrt_func_end14-_xtc_new_i64
                                        // -- End function
	.globl	_xtc_new_pointer                // -- Begin function _xtc_new_pointer
	.p2align	2
	.type	_xtc_new_pointer,@function
_xtc_new_pointer:                       // @_xtc_new_pointer
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end15:
	.size	_xtc_new_pointer, .Lrt_func_end15-_xtc_new_pointer
                                        // -- End function
	.globl	_xtc_new_bool                   // -- Begin function _xtc_new_bool
	.p2align	2
	.type	_xtc_new_bool,@function
_xtc_new_bool:                          // @_xtc_new_bool
// %bb.0:
	mov	w1, #1                          // =0x1
	cmp	x0, #16, lsl #12                // =65536
	b.lo	.Lrt_BB16_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB16_2:
	cmp	x0, #1024
	b.lo	.Lrt_BB16_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB16_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end16:
	.size	_xtc_new_bool, .Lrt_func_end16-_xtc_new_bool
                                        // -- End function
	.globl	_xtc_new_float                  // -- Begin function _xtc_new_float
	.p2align	2
	.type	_xtc_new_float,@function
_xtc_new_float:                         // @_xtc_new_float
// %bb.0:
	lsl	x8, x0, #2
	mov	w1, #4                          // =0x4
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB17_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB17_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB17_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB17_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end17:
	.size	_xtc_new_float, .Lrt_func_end17-_xtc_new_float
                                        // -- End function
	.globl	_xtc_new_double                 // -- Begin function _xtc_new_double
	.p2align	2
	.type	_xtc_new_double,@function
_xtc_new_double:                        // @_xtc_new_double
// %bb.0:
	lsl	x8, x0, #3
	mov	w1, #8                          // =0x8
	cmp	x8, #16, lsl #12                // =65536
	b.lo	.Lrt_BB18_2
// %bb.1:
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_BB18_2:
	cmp	x8, #1024
	b.lo	.Lrt_BB18_4
// %bb.3:
	b	_xtc_alloc_line
.Lrt_BB18_4:
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end18:
	.size	_xtc_new_double, .Lrt_func_end18-_xtc_new_double
                                        // -- End function
	.globl	_xtc_new_string                 // -- Begin function _xtc_new_string
	.p2align	2
	.type	_xtc_new_string,@function
_xtc_new_string:                        // @_xtc_new_string
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc
.Lrt_func_end19:
	.size	_xtc_new_string, .Lrt_func_end19-_xtc_new_string
                                        // -- End function
	.globl	_xtc_simd_register              // -- Begin function _xtc_simd_register
	.p2align	2
	.type	_xtc_simd_register,@function
_xtc_simd_register:                     // @_xtc_simd_register
// %bb.0:
	stp	x29, x30, [sp, #-96]!           // 16-byte Folded Spill
	stp	x28, x27, [sp, #16]             // 16-byte Folded Spill
	stp	x26, x25, [sp, #32]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	cbz	x0, .Lrt_BB20_26
// %bb.1:
	mov	x20, x1
	cbz	x1, .Lrt_BB20_26
// %bb.2:
	mov	x19, x0
	orr	w8, w19, w20
	and	x8, x8, #0xfff
	cbnz	x8, .Lrt_BB20_26
// %bb.3:
	adrp	x21, _xt_threads_active
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB20_5
// %bb.4:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB20_5:
	adrp	x25, xt_simd_n
	adrp	x28, xt_simd_cap
	adrp	x27, xt_simd_tab
	ldr	x24, [x25, :lo12:xt_simd_n]
	ldr	x8, [x28, :lo12:xt_simd_cap]
	adrp	x26, xt_simd_flag
	cmp	x24, x8
	b.ne	.Lrt_BB20_17
// %bb.6:
	lsl	x9, x8, #1
	cmp	x8, #0
	mov	w8, #64                         // =0x40
	mov	w1, #8                          // =0x8
	csel	x21, x8, x9, eq
	lsl	x0, x21, #1
	bl	calloc
	mov	x22, x0
	mov	x0, x21
	mov	w1, #1                          // =0x1
	bl	calloc
	cmp	x22, #0
	mov	x23, x0
	ccmp	x0, #0, #4, ne
	cset	w29, ne
	b.eq	.Lrt_BB20_14
// %bb.7:
	lsl	x8, x24, #1
	cbz	x8, .Lrt_BB20_10
// %bb.8:
	ldr	x9, [x27, :lo12:xt_simd_tab]
	mov	x10, x22
.Lrt_BB20_9:                               // =>This Inner Loop Header: Depth=1
	ldr	x11, [x9], #8
	subs	x8, x8, #1
	str	x11, [x10], #8
	b.ne	.Lrt_BB20_9
.Lrt_BB20_10:
	cbz	x24, .Lrt_BB20_13
// %bb.11:
	ldr	x8, [x26, :lo12:xt_simd_flag]
	mov	x9, x23
.Lrt_BB20_12:                              // =>This Inner Loop Header: Depth=1
	ldrb	w10, [x8], #1
	subs	x24, x24, #1
	strb	w10, [x9], #1
	b.ne	.Lrt_BB20_12
.Lrt_BB20_13:
	ldr	x0, [x27, :lo12:xt_simd_tab]
	bl	free
	ldr	x0, [x26, :lo12:xt_simd_flag]
	bl	free
	str	x22, [x27, :lo12:xt_simd_tab]
	str	x23, [x26, :lo12:xt_simd_flag]
	str	x21, [x28, :lo12:xt_simd_cap]
	adrp	x21, _xt_threads_active
	b	.Lrt_BB20_16
.Lrt_BB20_14:
	mov	x0, x22
	bl	free
	mov	x0, x23
	bl	free
	adrp	x21, _xt_threads_active
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB20_16
// %bb.15:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB20_16:
	cbz	w29, .Lrt_BB20_26
.Lrt_BB20_17:
	ldr	x8, [x25, :lo12:xt_simd_n]
	cbz	x8, .Lrt_BB20_21
// %bb.18:
	ldr	x10, [x27, :lo12:xt_simd_tab]
	mov	x9, xzr
	and	x11, x19, #0xffffffffffffff
	mov	x12, x8
.Lrt_BB20_19:                              // =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x10, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	.Lrt_BB20_19
// %bb.20:
	cmp	x8, x9
	b.hi	.Lrt_BB20_22
	b	.Lrt_BB20_24
.Lrt_BB20_21:
	mov	x9, xzr
	cmp	x8, x9
	b.ls	.Lrt_BB20_24
.Lrt_BB20_22:
	ldr	x10, [x27, :lo12:xt_simd_tab]
	mov	x11, x8
	add	x13, x10, x8, lsl #4
	ldr	x10, [x26, :lo12:xt_simd_flag]
	mov	x12, x13
.Lrt_BB20_23:                              // =>This Inner Loop Header: Depth=1
	ldr	x14, [x12, #-16]!
	ldur	x15, [x13, #-8]
	stp	x14, x15, [x13]
	add	x13, x10, x11
	sub	x11, x11, #1
	ldurb	w14, [x13, #-1]
	cmp	x11, x9
	strb	w14, [x13]
	mov	x13, x12
	b.hi	.Lrt_BB20_23
.Lrt_BB20_24:
	ldr	x10, [x27, :lo12:xt_simd_tab]
	add	x11, x19, x20
	add	x8, x8, #1
	add	x10, x10, x9, lsl #4
	stp	x19, x11, [x10]
	ldr	x10, [x26, :lo12:xt_simd_flag]
	strb	wzr, [x10, x9]
	ldr	w9, [x21, :lo12:_xt_threads_active]
	str	x8, [x25, :lo12:xt_simd_n]
	cbz	w9, .Lrt_BB20_26
// %bb.25:
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             // 16-byte Folded Reload
	ldp	x29, x30, [sp], #96             // 16-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB20_26:
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             // 16-byte Folded Reload
	ldp	x29, x30, [sp], #96             // 16-byte Folded Reload
	ret
.Lrt_func_end20:
	.size	_xtc_simd_register, .Lrt_func_end20-_xtc_simd_register
                                        // -- End function
	.globl	_xtc_simd_base                  // -- Begin function _xtc_simd_base
	.p2align	2
	.type	_xtc_simd_base,@function
_xtc_simd_base:                         // @_xtc_simd_base
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB21_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB21_2:
	adrp	x8, xt_simd_n
	mov	x9, xzr
	ldr	x10, [x8, :lo12:xt_simd_n]
	adrp	x8, xt_simd_tab
	cbz	x10, .Lrt_BB21_5
// %bb.3:
	ldr	x11, [x8, :lo12:xt_simd_tab]
	and	x12, x19, #0xffffffffffffff
.Lrt_BB21_4:                               // =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x11, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	.Lrt_BB21_4
.Lrt_BB21_5:
	cbz	x9, .Lrt_BB21_8
// %bb.6:
	ldr	x8, [x8, :lo12:xt_simd_tab]
	add	x8, x8, x9, lsl #4
	ldur	x9, [x8, #-8]
	cmp	x9, x19
	b.ls	.Lrt_BB21_8
// %bb.7:
	ldur	x19, [x8, #-16]
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbnz	w8, .Lrt_BB21_9
	b	.Lrt_BB21_10
.Lrt_BB21_8:
	mov	x19, xzr
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB21_10
.Lrt_BB21_9:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB21_10:
	mov	x0, x19
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end21:
	.size	_xtc_simd_base, .Lrt_func_end21-_xtc_simd_base
                                        // -- End function
	.globl	_xt_rt_lock                     // -- Begin function _xt_rt_lock
	.p2align	2
	.type	_xt_rt_lock,@function
_xt_rt_lock:                            // @_xt_rt_lock
// %bb.0:
	adrp	x8, _xt_threads_active
	ldr	w8, [x8, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB22_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	b	pthread_mutex_lock
.Lrt_BB22_2:
	ret
.Lrt_func_end22:
	.size	_xt_rt_lock, .Lrt_func_end22-_xt_rt_lock
                                        // -- End function
	.globl	_xt_rt_unlock                   // -- Begin function _xt_rt_unlock
	.p2align	2
	.type	_xt_rt_unlock,@function
_xt_rt_unlock:                          // @_xt_rt_unlock
// %bb.0:
	adrp	x8, _xt_threads_active
	ldr	w8, [x8, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB23_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	b	pthread_mutex_unlock
.Lrt_BB23_2:
	ret
.Lrt_func_end23:
	.size	_xt_rt_unlock, .Lrt_func_end23-_xt_rt_unlock
                                        // -- End function
	.globl	_xtc_simd_span                  // -- Begin function _xtc_simd_span
	.p2align	2
	.type	_xtc_simd_span,@function
_xtc_simd_span:                         // @_xtc_simd_span
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB24_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB24_2:
	adrp	x8, xt_simd_n
	mov	x9, xzr
	ldr	x10, [x8, :lo12:xt_simd_n]
	adrp	x8, xt_simd_tab
	cbz	x10, .Lrt_BB24_5
// %bb.3:
	ldr	x11, [x8, :lo12:xt_simd_tab]
	and	x12, x19, #0xffffffffffffff
.Lrt_BB24_4:                               // =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x11, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	.Lrt_BB24_4
.Lrt_BB24_5:
	cbz	x9, .Lrt_BB24_7
// %bb.6:
	ldr	x8, [x8, :lo12:xt_simd_tab]
	add	x8, x8, x9, lsl #4
	ldur	x8, [x8, #-8]
	subs	x19, x8, x19
	b.hi	.Lrt_BB24_8
.Lrt_BB24_7:
	mov	x19, #-1                        // =0xffffffffffffffff
.Lrt_BB24_8:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB24_10
// %bb.9:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB24_10:
	mov	x0, x19
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end24:
	.size	_xtc_simd_span, .Lrt_func_end24-_xtc_simd_span
                                        // -- End function
	.globl	_xtc_simd_on_fetch              // -- Begin function _xtc_simd_on_fetch
	.p2align	2
	.type	_xtc_simd_on_fetch,@function
_xtc_simd_on_fetch:                     // @_xtc_simd_on_fetch
// %bb.0:
	adrp	x8, xt_simd_hook_recv
	adrp	x9, xt_simd_hook_code
	str	x1, [x8, :lo12:xt_simd_hook_recv]
	str	x0, [x9, :lo12:xt_simd_hook_code]
	ret
.Lrt_func_end25:
	.size	_xtc_simd_on_fetch, .Lrt_func_end25-_xtc_simd_on_fetch
                                        // -- End function
	.globl	_xtc_simd_watch                 // -- Begin function _xtc_simd_watch
	.p2align	2
	.type	_xtc_simd_watch,@function
_xtc_simd_watch:                        // @_xtc_simd_watch
// %bb.0:
	sub	sp, sp, #112
	stp	x20, x19, [sp, #96]             // 16-byte Folded Spill
	adrp	x19, xt_plain_plugin
	ldr	w8, [x19, :lo12:xt_plain_plugin]
	str	x30, [sp, #32]                  // 8-byte Folded Spill
	stp	x26, x25, [sp, #48]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #64]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #80]             // 16-byte Folded Spill
	cbz	w8, .Lrt_BB26_2
// %bb.1:
	mov	w0, wzr
	b	.Lrt_BB26_16
.Lrt_BB26_2:
	adrp	x20, _xt_threads_active
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB26_4
// %bb.3:
	adrp	x8, xt_rt_mtx
	add	x8, x8, :lo12:xt_rt_mtx
	mov	x21, x0
	mov	x0, x8
	bl	pthread_mutex_lock
	mov	x0, x21
.Lrt_BB26_4:
	adrp	x8, xt_simd_n
	adrp	x21, xt_simd_tab
	ldr	x9, [x8, :lo12:xt_simd_n]
	mov	x8, xzr
	cbz	x9, .Lrt_BB26_7
// %bb.5:
	ldr	x10, [x21, :lo12:xt_simd_tab]
	and	x11, x0, #0xffffffffffffff
.Lrt_BB26_6:                               // =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	lsr	x12, x12, #1
	ldr	x13, [x10, x13, lsl #3]
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	.Lrt_BB26_6
.Lrt_BB26_7:
	cbz	x8, .Lrt_BB26_14
// %bb.8:
	sub	x22, x8, #1
	ldr	x8, [x21, :lo12:xt_simd_tab]
	lsl	x9, x22, #4
	ldr	x8, [x8, x9]
	cmp	x8, x0
	b.ne	.Lrt_BB26_14
// %bb.9:
	adrp	x23, xt_simd_flag
	ldr	x8, [x23, :lo12:xt_simd_flag]
	ldrb	w8, [x8, x22]
	tbnz	w8, #1, .Lrt_BB26_14
// %bb.10:
	ldr	w8, [x19, :lo12:xt_plain_plugin]
	lsl	x24, x22, #1
	cbnz	w8, .Lrt_BB26_13
// %bb.11:
	adrp	x25, xt_simd_installed
	ldrb	w8, [x25, :lo12:xt_simd_installed]
	tbnz	w8, #0, .Lrt_BB26_13
// %bb.12:
	adrp	x8, xt_simd_fault
	add	x8, x8, :lo12:xt_simd_fault
	mov	x26, x0
	str	x8, [sp, #8]
	mov	w8, #4                          // =0x4
	movk	w8, #16384, lsl #16
	str	w8, [sp]
	mov	x8, sp
	add	x0, x8, #16
	bl	sigemptyset
	adrp	x19, xt_simd_old
	add	x19, x19, :lo12:xt_simd_old
	mov	x1, sp
	mov	w0, #11                         // =0xb
	mov	x2, x19
	str	xzr, [sp, #24]
	bl	sigaction
	mov	x1, sp
	add	x2, x19, #32
	mov	w0, #7                          // =0x7
	bl	sigaction
	mov	x0, x26
	mov	w8, #1                          // =0x1
	strb	w8, [x25, :lo12:xt_simd_installed]
.Lrt_BB26_13:
	lsl	x8, x24, #3
	ldr	x9, [x21, :lo12:xt_simd_tab]
	and	x0, x0, #0xffffffffffffff
	mov	w2, #1                          // =0x1
	orr	x10, x8, #0x8
	ldr	x8, [x9, x8]
	ldr	x10, [x9, x10]
	mov	w9, #16383                      // =0x3fff
	sub	x8, x10, x8
	add	x8, x8, x9
	and	x1, x8, #0xffffffffffffc000
	bl	mprotect
	cbz	w0, .Lrt_BB26_17
.Lrt_BB26_14:
	mov	w0, wzr
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB26_16
.Lrt_BB26_15:
	adrp	x8, xt_rt_mtx
	add	x8, x8, :lo12:xt_rt_mtx
	mov	w19, w0
	mov	x0, x8
	bl	pthread_mutex_unlock
	mov	w0, w19
.Lrt_BB26_16:
	ldp	x20, x19, [sp, #96]             // 16-byte Folded Reload
	ldr	x30, [sp, #32]                  // 8-byte Folded Reload
	ldp	x22, x21, [sp, #80]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #64]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #48]             // 16-byte Folded Reload
	add	sp, sp, #112
	ret
.Lrt_BB26_17:
	ldr	x8, [x23, :lo12:xt_simd_flag]
	mov	w0, #1                          // =0x1
	ldrb	w9, [x8, x22]
	orr	w9, w9, #0x1
	strb	w9, [x8, x22]
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbnz	w8, .Lrt_BB26_15
	b	.Lrt_BB26_16
.Lrt_func_end26:
	.size	_xtc_simd_watch, .Lrt_func_end26-_xtc_simd_watch
                                        // -- End function
	.globl	_xtc_simd_park                  // -- Begin function _xtc_simd_park
	.p2align	2
	.type	_xtc_simd_park,@function
_xtc_simd_park:                         // @_xtc_simd_park
// %bb.0:
	sub	sp, sp, #96
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	adrp	x19, xt_plain_plugin
	ldr	w8, [x19, :lo12:xt_plain_plugin]
	stp	x30, x25, [sp, #32]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	cbz	w8, .Lrt_BB27_2
// %bb.1:
	mov	w0, wzr
	b	.Lrt_BB27_12
.Lrt_BB27_2:
	adrp	x20, _xt_threads_active
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB27_4
// %bb.3:
	adrp	x8, xt_rt_mtx
	add	x8, x8, :lo12:xt_rt_mtx
	mov	x21, x0
	mov	x0, x8
	bl	pthread_mutex_lock
	mov	x0, x21
.Lrt_BB27_4:
	adrp	x8, xt_simd_n
	adrp	x21, xt_simd_tab
	ldr	x9, [x8, :lo12:xt_simd_n]
	mov	x8, xzr
	cbz	x9, .Lrt_BB27_7
// %bb.5:
	ldr	x10, [x21, :lo12:xt_simd_tab]
	and	x11, x0, #0xffffffffffffff
.Lrt_BB27_6:                               // =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	lsr	x12, x12, #1
	ldr	x13, [x10, x13, lsl #3]
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	.Lrt_BB27_6
.Lrt_BB27_7:
	cbz	x8, .Lrt_BB27_9
// %bb.8:
	sub	x22, x8, #1
	ldr	x8, [x21, :lo12:xt_simd_tab]
	lsl	x9, x22, #4
	ldr	x8, [x8, x9]
	cmp	x8, x0
	b.eq	.Lrt_BB27_13
.Lrt_BB27_9:
	mov	w0, wzr
.Lrt_BB27_10:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB27_12
// %bb.11:
	adrp	x8, xt_rt_mtx
	add	x8, x8, :lo12:xt_rt_mtx
	mov	w19, w0
	mov	x0, x8
	bl	pthread_mutex_unlock
	mov	w0, w19
.Lrt_BB27_12:
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x30, x25, [sp, #32]             // 16-byte Folded Reload
	add	sp, sp, #96
	ret
.Lrt_BB27_13:
	ldr	w8, [x19, :lo12:xt_plain_plugin]
	lsl	x23, x22, #1
	cbnz	w8, .Lrt_BB27_16
// %bb.14:
	adrp	x24, xt_simd_installed
	ldrb	w8, [x24, :lo12:xt_simd_installed]
	tbnz	w8, #0, .Lrt_BB27_16
// %bb.15:
	adrp	x8, xt_simd_fault
	add	x8, x8, :lo12:xt_simd_fault
	mov	x25, x0
	str	x8, [sp, #8]
	mov	w8, #4                          // =0x4
	movk	w8, #16384, lsl #16
	str	w8, [sp]
	mov	x8, sp
	add	x0, x8, #16
	bl	sigemptyset
	adrp	x19, xt_simd_old
	add	x19, x19, :lo12:xt_simd_old
	mov	x1, sp
	mov	w0, #11                         // =0xb
	mov	x2, x19
	str	xzr, [sp, #24]
	bl	sigaction
	mov	x1, sp
	add	x2, x19, #32
	mov	w0, #7                          // =0x7
	bl	sigaction
	mov	x0, x25
	mov	w8, #1                          // =0x1
	strb	w8, [x24, :lo12:xt_simd_installed]
.Lrt_BB27_16:
	lsl	x8, x23, #3
	ldr	x9, [x21, :lo12:xt_simd_tab]
	and	x0, x0, #0xffffffffffffff
	mov	w2, wzr
	orr	x10, x8, #0x8
	ldr	x8, [x9, x8]
	ldr	x10, [x9, x10]
	mov	w9, #16383                      // =0x3fff
	sub	x8, x10, x8
	add	x8, x8, x9
	and	x1, x8, #0xffffffffffffc000
	bl	mprotect
	mov	w8, w0
	mov	w0, wzr
	cbnz	w8, .Lrt_BB27_10
// %bb.17:
	adrp	x8, xt_simd_flag
	mov	w0, #1                          // =0x1
	ldr	x8, [x8, :lo12:xt_simd_flag]
	ldrb	w9, [x8, x22]
	and	w9, w9, #0xfc
	orr	w9, w9, #0x2
	strb	w9, [x8, x22]
	b	.Lrt_BB27_10
.Lrt_func_end27:
	.size	_xtc_simd_park, .Lrt_func_end27-_xtc_simd_park
                                        // -- End function
	.globl	_xtc_simd_unpark                // -- Begin function _xtc_simd_unpark
	.p2align	2
	.type	_xtc_simd_unpark,@function
_xtc_simd_unpark:                       // @_xtc_simd_unpark
// %bb.0:
	str	x30, [sp, #-48]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	stp	x22, x21, [sp, #16]             // 16-byte Folded Spill
	cbz	w8, .Lrt_BB28_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB28_2:
	adrp	x8, xt_simd_n
	mov	x9, xzr
	ldr	x10, [x8, :lo12:xt_simd_n]
	adrp	x8, xt_simd_tab
	cbz	x10, .Lrt_BB28_5
// %bb.3:
	ldr	x11, [x8, :lo12:xt_simd_tab]
	and	x12, x19, #0xffffffffffffff
.Lrt_BB28_4:                               // =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x11, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	.Lrt_BB28_4
.Lrt_BB28_5:
	cbz	x9, .Lrt_BB28_9
// %bb.6:
	sub	x21, x9, #1
	ldr	x8, [x8, :lo12:xt_simd_tab]
	lsl	x9, x21, #4
	ldr	x9, [x8, x9]
	cmp	x9, x19
	b.ne	.Lrt_BB28_9
// %bb.7:
	adrp	x22, xt_simd_flag
	ldr	x10, [x22, :lo12:xt_simd_flag]
	ldrb	w10, [x10, x21]
	tbz	w10, #1, .Lrt_BB28_9
// %bb.8:
	lsl	x10, x21, #1
	and	x0, x19, #0xffffffffffffff
	mov	w2, #3                          // =0x3
	lsl	x10, x10, #3
	orr	x10, x10, #0x8
	ldr	x8, [x8, x10]
	sub	x8, x8, x9
	mov	w9, #16383                      // =0x3fff
	add	x8, x8, x9
	and	x1, x8, #0xffffffffffffc000
	bl	mprotect
	ldr	x8, [x22, :lo12:xt_simd_flag]
	ldrb	w9, [x8, x21]
	and	w9, w9, #0xfffffffd
	strb	w9, [x8, x21]
.Lrt_BB28_9:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB28_11
// %bb.10:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldp	x22, x21, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #48                  // 8-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB28_11:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #48                  // 8-byte Folded Reload
	ret
.Lrt_func_end28:
	.size	_xtc_simd_unpark, .Lrt_func_end28-_xtc_simd_unpark
                                        // -- End function
	.globl	_xtc_simd_unwatch               // -- Begin function _xtc_simd_unwatch
	.p2align	2
	.type	_xtc_simd_unwatch,@function
_xtc_simd_unwatch:                      // @_xtc_simd_unwatch
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB29_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB29_2:
	adrp	x8, xt_simd_n
	mov	x9, xzr
	ldr	x10, [x8, :lo12:xt_simd_n]
	adrp	x8, xt_simd_tab
	cbz	x10, .Lrt_BB29_5
// %bb.3:
	ldr	x11, [x8, :lo12:xt_simd_tab]
	and	x12, x19, #0xffffffffffffff
.Lrt_BB29_4:                               // =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x11, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	.Lrt_BB29_4
.Lrt_BB29_5:
	cbz	x9, .Lrt_BB29_9
// %bb.6:
	sub	x9, x9, #1
	ldr	x8, [x8, :lo12:xt_simd_tab]
	lsl	x10, x9, #4
	ldr	x10, [x8, x10]
	cmp	x10, x19
	b.ne	.Lrt_BB29_9
// %bb.7:
	adrp	x11, xt_simd_flag
	ldr	x11, [x11, :lo12:xt_simd_flag]
	ldrb	w12, [x11, x9]
	tbz	w12, #0, .Lrt_BB29_9
// %bb.8:
	lsl	x13, x9, #1
	and	w12, w12, #0xfe
	strb	w12, [x11, x9]
	and	x0, x19, #0xffffffffffffff
	mov	w2, #3                          // =0x3
	lsl	x13, x13, #3
	orr	x9, x13, #0x8
	ldr	x8, [x8, x9]
	mov	w9, #16383                      // =0x3fff
	sub	x8, x8, x10
	add	x8, x8, x9
	and	x1, x8, #0xffffffffffffc000
	bl	mprotect
.Lrt_BB29_9:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB29_11
// %bb.10:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB29_11:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end29:
	.size	_xtc_simd_unwatch, .Lrt_func_end29-_xtc_simd_unwatch
                                        // -- End function
	.globl	_xtc_simd_dirty                 // -- Begin function _xtc_simd_dirty
	.p2align	2
	.type	_xtc_simd_dirty,@function
_xtc_simd_dirty:                        // @_xtc_simd_dirty
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB30_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB30_2:
	adrp	x8, xt_simd_n
	mov	x9, xzr
	ldr	x10, [x8, :lo12:xt_simd_n]
	adrp	x8, xt_simd_tab
	cbz	x10, .Lrt_BB30_5
// %bb.3:
	ldr	x11, [x8, :lo12:xt_simd_tab]
	and	x12, x19, #0xffffffffffffff
.Lrt_BB30_4:                               // =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x11, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	.Lrt_BB30_4
.Lrt_BB30_5:
	cbz	x9, .Lrt_BB30_8
// %bb.6:
	sub	x9, x9, #1
	ldr	x8, [x8, :lo12:xt_simd_tab]
	lsl	x10, x9, #4
	ldr	x8, [x8, x10]
	cmp	x8, x19
	mov	w19, #1                         // =0x1
	b.ne	.Lrt_BB30_9
// %bb.7:
	adrp	x8, xt_simd_flag
	ldr	x8, [x8, :lo12:xt_simd_flag]
	ldrb	w8, [x8, x9]
	bic	w19, w19, w8
	b	.Lrt_BB30_9
.Lrt_BB30_8:
	mov	w19, #1                         // =0x1
.Lrt_BB30_9:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB30_11
// %bb.10:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB30_11:
	mov	w0, w19
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end30:
	.size	_xtc_simd_dirty, .Lrt_func_end30-_xtc_simd_dirty
                                        // -- End function
	.globl	_xtc_new_simd_u8                // -- Begin function _xtc_new_simd_u8
	.p2align	2
	.type	_xtc_new_simd_u8,@function
_xtc_new_simd_u8:                       // @_xtc_new_simd_u8
// %bb.0:
	mov	w1, #1                          // =0x1
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end31:
	.size	_xtc_new_simd_u8, .Lrt_func_end31-_xtc_new_simd_u8
                                        // -- End function
	.globl	_xtc_new_simd_i8                // -- Begin function _xtc_new_simd_i8
	.p2align	2
	.type	_xtc_new_simd_i8,@function
_xtc_new_simd_i8:                       // @_xtc_new_simd_i8
// %bb.0:
	mov	w1, #1                          // =0x1
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end32:
	.size	_xtc_new_simd_i8, .Lrt_func_end32-_xtc_new_simd_i8
                                        // -- End function
	.globl	_xtc_new_simd_bool              // -- Begin function _xtc_new_simd_bool
	.p2align	2
	.type	_xtc_new_simd_bool,@function
_xtc_new_simd_bool:                     // @_xtc_new_simd_bool
// %bb.0:
	mov	w1, #1                          // =0x1
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end33:
	.size	_xtc_new_simd_bool, .Lrt_func_end33-_xtc_new_simd_bool
                                        // -- End function
	.globl	_xtc_new_simd_u16               // -- Begin function _xtc_new_simd_u16
	.p2align	2
	.type	_xtc_new_simd_u16,@function
_xtc_new_simd_u16:                      // @_xtc_new_simd_u16
// %bb.0:
	mov	w1, #2                          // =0x2
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end34:
	.size	_xtc_new_simd_u16, .Lrt_func_end34-_xtc_new_simd_u16
                                        // -- End function
	.globl	_xtc_new_simd_i16               // -- Begin function _xtc_new_simd_i16
	.p2align	2
	.type	_xtc_new_simd_i16,@function
_xtc_new_simd_i16:                      // @_xtc_new_simd_i16
// %bb.0:
	mov	w1, #2                          // =0x2
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end35:
	.size	_xtc_new_simd_i16, .Lrt_func_end35-_xtc_new_simd_i16
                                        // -- End function
	.globl	_xtc_new_simd_u32               // -- Begin function _xtc_new_simd_u32
	.p2align	2
	.type	_xtc_new_simd_u32,@function
_xtc_new_simd_u32:                      // @_xtc_new_simd_u32
// %bb.0:
	mov	w1, #4                          // =0x4
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end36:
	.size	_xtc_new_simd_u32, .Lrt_func_end36-_xtc_new_simd_u32
                                        // -- End function
	.globl	_xtc_new_simd_i32               // -- Begin function _xtc_new_simd_i32
	.p2align	2
	.type	_xtc_new_simd_i32,@function
_xtc_new_simd_i32:                      // @_xtc_new_simd_i32
// %bb.0:
	mov	w1, #4                          // =0x4
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end37:
	.size	_xtc_new_simd_i32, .Lrt_func_end37-_xtc_new_simd_i32
                                        // -- End function
	.globl	_xtc_new_simd_float             // -- Begin function _xtc_new_simd_float
	.p2align	2
	.type	_xtc_new_simd_float,@function
_xtc_new_simd_float:                    // @_xtc_new_simd_float
// %bb.0:
	mov	w1, #4                          // =0x4
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end38:
	.size	_xtc_new_simd_float, .Lrt_func_end38-_xtc_new_simd_float
                                        // -- End function
	.globl	_xtc_new_simd_u64               // -- Begin function _xtc_new_simd_u64
	.p2align	2
	.type	_xtc_new_simd_u64,@function
_xtc_new_simd_u64:                      // @_xtc_new_simd_u64
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end39:
	.size	_xtc_new_simd_u64, .Lrt_func_end39-_xtc_new_simd_u64
                                        // -- End function
	.globl	_xtc_new_simd_i64               // -- Begin function _xtc_new_simd_i64
	.p2align	2
	.type	_xtc_new_simd_i64,@function
_xtc_new_simd_i64:                      // @_xtc_new_simd_i64
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end40:
	.size	_xtc_new_simd_i64, .Lrt_func_end40-_xtc_new_simd_i64
                                        // -- End function
	.globl	_xtc_new_simd_double            // -- Begin function _xtc_new_simd_double
	.p2align	2
	.type	_xtc_new_simd_double,@function
_xtc_new_simd_double:                   // @_xtc_new_simd_double
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end41:
	.size	_xtc_new_simd_double, .Lrt_func_end41-_xtc_new_simd_double
                                        // -- End function
	.globl	_xtc_new_simd_pointer           // -- Begin function _xtc_new_simd_pointer
	.p2align	2
	.type	_xtc_new_simd_pointer,@function
_xtc_new_simd_pointer:                  // @_xtc_new_simd_pointer
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end42:
	.size	_xtc_new_simd_pointer, .Lrt_func_end42-_xtc_new_simd_pointer
                                        // -- End function
	.globl	_xtc_new_simd_string            // -- Begin function _xtc_new_simd_string
	.p2align	2
	.type	_xtc_new_simd_string,@function
_xtc_new_simd_string:                   // @_xtc_new_simd_string
// %bb.0:
	mov	w1, #8                          // =0x8
	mov	x2, xzr
	b	_xtc_alloc_aligned
.Lrt_func_end43:
	.size	_xtc_new_simd_string, .Lrt_func_end43-_xtc_new_simd_string
                                        // -- End function
	.globl	_xtc_block_note                 // -- Begin function _xtc_block_note
	.p2align	2
	.type	_xtc_block_note,@function
_xtc_block_note:                        // @_xtc_block_note
// %bb.0:
	stp	x30, x21, [sp, #-32]!           // 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, xt_btab
	add	x20, x20, :lo12:xt_btab
	ldar	x8, [x20]
	mov	x19, x0
	cbnz	x8, .Lrt_BB44_9
// %bb.1:
	mov	w0, #1                          // =0x1
	mov	w1, #524288                     // =0x80000
	bl	calloc
	cbz	x0, .Lrt_BB44_5
.Lrt_BB44_2:                               // =>This Inner Loop Header: Depth=1
	ldaxr	x21, [x20]
	cbnz	x21, .Lrt_BB44_6
// %bb.3:                               //   in Loop: Header=BB44_2 Depth=1
	stlxr	w8, x0, [x20]
	cbnz	w8, .Lrt_BB44_2
// %bb.4:
	mov	w9, #1                          // =0x1
	mov	x8, x0
	tbz	w9, #0, .Lrt_BB44_7
	b	.Lrt_BB44_8
.Lrt_BB44_5:
	mov	x8, xzr
	b	.Lrt_BB44_8
.Lrt_BB44_6:
	mov	w9, wzr
	clrex
	mov	x8, x0
	tbnz	w9, #0, .Lrt_BB44_8
.Lrt_BB44_7:
	mov	x20, x0
	bl	free
	mov	x0, x20
	mov	x8, x21
.Lrt_BB44_8:
	cbz	x0, .Lrt_BB44_13
.Lrt_BB44_9:
	ldp	x10, x9, [x19, #-40]
	lsr	x12, x19, #16
	mul	x11, x10, x9
	mov	x9, #31765                      // =0x7c15
	movk	x9, #32586, lsl #16
	movk	x9, #31161, lsl #32
	movk	x9, #40503, lsl #48
	mul	x10, x12, x9
	subs	x11, x11, #1
	csel	x11, xzr, x11, lo
	add	x11, x11, x19
	lsr	x13, x11, #16
	lsr	x14, x10, #45
	sub	x11, x13, x12
	and	x14, x14, #0x7fff8
	cmp	x11, #1, lsl #12                // =4096
	ldr	x14, [x8, x14]
	ccmp	x13, x12, #2, lo
	cset	w12, lo
	cmp	x14, x19
	b.eq	.Lrt_BB44_13
// %bb.10:
	tbnz	w12, #0, .Lrt_BB44_13
// %bb.11:
	cmp	x11, #4095
	mov	w12, #4095                      // =0xfff
	csel	x11, x11, x12, lo
	mvn	x11, x11
.Lrt_BB44_12:                              // =>This Inner Loop Header: Depth=1
	lsr	x12, x10, #45
	adds	x11, x11, #1
	add	x10, x10, x9
	and	x12, x12, #0x7fff8
	str	x19, [x8, x12]
	b.lo	.Lrt_BB44_12
.Lrt_BB44_13:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x21, [sp], #32             // 16-byte Folded Reload
	ret
.Lrt_func_end44:
	.size	_xtc_block_note, .Lrt_func_end44-_xtc_block_note
                                        // -- End function
	.globl	_xtc_block_find                 // -- Begin function _xtc_block_find
	.p2align	2
	.type	_xtc_block_find,@function
_xtc_block_find:                        // @_xtc_block_find
// %bb.0:
	adrp	x8, xt_btab
	add	x8, x8, :lo12:xt_btab
	ldar	x8, [x8]
	cbz	x8, .Lrt_BB45_3
// %bb.1:
	mov	x10, #31765                     // =0x7c15
	lsr	x9, x0, #16
	movk	x10, #32586, lsl #16
	movk	x10, #31161, lsl #32
	movk	x10, #40503, lsl #48
	mul	x9, x9, x10
	lsr	x9, x9, #45
	and	x9, x9, #0x7fff8
	ldr	x8, [x8, x9]
	sub	x9, x8, #1
	cmp	x9, x0
	b.hs	.Lrt_BB45_3
// %bb.2:
	ldp	x10, x9, [x8, #-40]
	mul	x9, x10, x9
	sub	x10, x0, x8
	cmp	x10, x9
	csel	x0, xzr, x8, hi
	ret
.Lrt_BB45_3:
	mov	x0, xzr
	ret
.Lrt_func_end45:
	.size	_xtc_block_find, .Lrt_func_end45-_xtc_block_find
                                        // -- End function
	.globl	_xtc_count                      // -- Begin function _xtc_count
	.p2align	2
	.type	_xtc_count,@function
_xtc_count:                             // @_xtc_count
// %bb.0:
	ldur	x0, [x0, #-32]
	ret
.Lrt_func_end46:
	.size	_xtc_count, .Lrt_func_end46-_xtc_count
                                        // -- End function
	.globl	_xtc_dealloc                    // -- Begin function _xtc_dealloc
	.p2align	2
	.type	_xtc_dealloc,@function
_xtc_dealloc:                           // @_xtc_dealloc
// %bb.0:
	str	x30, [sp, #-64]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	mov	x20, x0
	mov	x19, x0
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	mov	w21, #20291                     // =0x4f43
	ldr	w8, [x20, #-8]!
	movk	w21, #22612, lsl #16
	add	w10, w21, #11
	stp	x24, x23, [sp, #16]             // 16-byte Folded Spill
	and	w9, w8, #0xfffffffe
	cmp	w9, w10
	b.ne	.Lrt_BB47_7
// %bb.1:
	add	w9, w21, #12
	cmp	w8, w9
	b.ne	.Lrt_BB47_3
// %bb.2:
	mov	x0, x19
	bl	_xtc_weak_zero_for
.Lrt_BB47_3:
	ldr	x8, [x19]
	ldr	x8, [x8, #24]
	cbz	x8, .Lrt_BB47_5
// %bb.4:
	mov	w9, #-2147483648                // =0x80000000
	mov	x0, x19
	stur	w9, [x19, #-4]
	blr	x8
.Lrt_BB47_5:
	mov	x0, x19
	bl	xt_cf_keep
	cbz	w0, .Lrt_BB47_39
.Lrt_BB47_6:
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	ret
.Lrt_BB47_7:
	mov	x0, x19
	bl	_xtc_weak_zero_for
	adrp	x8, xt_btab
	add	x8, x8, :lo12:xt_btab
	ldar	x8, [x8]
	cbz	x8, .Lrt_BB47_10
// %bb.8:
	ldp	x10, x9, [x19, #-40]
	mul	x9, x10, x9
	subs	x9, x9, #1
	csel	x9, xzr, x9, lo
	add	x10, x9, x19
	lsr	x9, x19, #16
	lsr	x10, x10, #16
	subs	x10, x10, x9
	b.hs	.Lrt_BB47_31
// %bb.9:
	cmp	x10, #1, lsl #12                // =4096
	b.hs	.Lrt_BB47_31
.Lrt_BB47_10:
	mov	x20, x19
	ldr	x23, [x20, #-40]!
	ldr	w8, [x20, #32]
	ldr	x22, [x20, #16]
	cmp	w8, w21
	b.ne	.Lrt_BB47_21
// %bb.11:
	cbz	x22, .Lrt_BB47_13
// %bb.12:
	mov	x0, x19
	blr	x22
.Lrt_BB47_13:
	tst	x19, #0x3fff
	b.ne	.Lrt_BB47_61
// %bb.14:
	mov	x0, x19
	bl	_xtc_simd_unwatch
	adrp	x23, _xtc_simd_free_hook
	adrp	x21, xt_simd_n
	adrp	x22, xt_simd_tab
	ldr	x8, [x23, :lo12:_xtc_simd_free_hook]
	cbz	x8, .Lrt_BB47_47
// %bb.15:
	adrp	x24, _xt_threads_active
	ldr	w8, [x24, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB47_17
// %bb.16:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB47_17:
	ldr	x9, [x21, :lo12:xt_simd_n]
	cbz	x9, .Lrt_BB47_40
// %bb.18:
	ldr	x10, [x22, :lo12:xt_simd_tab]
	mov	x8, xzr
	and	x11, x19, #0xffffffffffc000
.Lrt_BB47_19:                              // =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	lsr	x12, x12, #1
	ldr	x13, [x10, x13, lsl #3]
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	.Lrt_BB47_19
// %bb.20:
	cbnz	x8, .Lrt_BB47_41
	b	.Lrt_BB47_42
.Lrt_BB47_21:
	cbz	x22, .Lrt_BB47_25
// %bb.22:
	ldr	x24, [x20, #8]
	mov	w8, #-2147483648                // =0x80000000
	stur	w8, [x19, #-4]
	cbz	x24, .Lrt_BB47_25
// %bb.23:
	mov	x21, x19
.Lrt_BB47_24:                              // =>This Inner Loop Header: Depth=1
	mov	x0, x21
	blr	x22
	subs	x24, x24, #1
	add	x21, x21, x23
	b.ne	.Lrt_BB47_24
.Lrt_BB47_25:
	adrp	x22, xt_arena
	ldr	x8, [x22, :lo12:xt_arena]
	cbz	x8, .Lrt_BB47_38
// %bb.26:
	and	x9, x20, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	.Lrt_BB47_37
// %bb.27:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	.Lrt_BB47_37
// %bb.28:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB47_37
// %bb.29:
	tbnz	w11, #31, .Lrt_BB47_63
// %bb.30:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #16
	cmp	x8, x20
	b.ne	.Lrt_BB47_39
	b	.Lrt_BB47_64
.Lrt_BB47_31:
	cmp	x10, #4095
	mov	w11, #4095                      // =0xfff
	csel	x10, x10, x11, lo
	mov	x11, #31765                     // =0x7c15
	movk	x11, #32586, lsl #16
	add	x10, x10, x9
	movk	x11, #31161, lsl #32
	movk	x11, #40503, lsl #48
	b	.Lrt_BB47_34
.Lrt_BB47_32:                              //   in Loop: Header=BB47_34 Depth=1
	clrex
.Lrt_BB47_33:                              //   in Loop: Header=BB47_34 Depth=1
	cmp	x9, x10
	add	x9, x9, #1
	b.eq	.Lrt_BB47_10
.Lrt_BB47_34:                              // =>This Loop Header: Depth=1
                                        //     Child Loop BB47_35 Depth 2
	mul	x12, x9, x11
	lsr	x12, x12, #48
	add	x12, x8, x12, lsl #3
.Lrt_BB47_35:                              //   Parent Loop BB47_34 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldaxr	x13, [x12]
	cmp	x13, x19
	b.ne	.Lrt_BB47_32
// %bb.36:                              //   in Loop: Header=BB47_35 Depth=2
	stlxr	w13, xzr, [x12]
	cbnz	w13, .Lrt_BB47_35
	b	.Lrt_BB47_33
.Lrt_BB47_37:
	mov	x8, xzr
.Lrt_BB47_38:
	cmp	x8, x20
	b.eq	.Lrt_BB47_64
.Lrt_BB47_39:
	mov	x0, x20
	b	.Lrt_BB47_62
.Lrt_BB47_40:
	mov	x8, xzr
	cbz	x8, .Lrt_BB47_42
.Lrt_BB47_41:
	ldr	x9, [x22, :lo12:xt_simd_tab]
	add	x8, x9, x8, lsl #4
	ldur	x8, [x8, #-8]
	subs	x20, x8, x19
	b.hi	.Lrt_BB47_43
.Lrt_BB47_42:
	mov	x20, #-1                        // =0xffffffffffffffff
.Lrt_BB47_43:
	ldr	w8, [x24, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB47_45
// %bb.44:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB47_45:
	cmp	x20, #1
	b.lt	.Lrt_BB47_47
// %bb.46:
	ldr	x8, [x23, :lo12:_xtc_simd_free_hook]
	mov	x0, x19
	mov	x1, x20
	blr	x8
.Lrt_BB47_47:
	adrp	x20, _xt_threads_active
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB47_49
// %bb.48:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB47_49:
	ldr	x8, [x21, :lo12:xt_simd_n]
	cbz	x8, .Lrt_BB47_53
// %bb.50:
	ldr	x10, [x22, :lo12:xt_simd_tab]
	mov	x9, xzr
	and	x11, x19, #0xffffffffffc000
	mov	x12, x8
.Lrt_BB47_51:                              // =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x10, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	.Lrt_BB47_51
// %bb.52:
	cbnz	x9, .Lrt_BB47_54
	b	.Lrt_BB47_59
.Lrt_BB47_53:
	mov	x9, xzr
	cbz	x9, .Lrt_BB47_59
.Lrt_BB47_54:
	ldr	x10, [x22, :lo12:xt_simd_tab]
	add	x10, x10, x9, lsl #4
	ldur	x11, [x10, #-16]
	cmp	x11, x19
	b.ne	.Lrt_BB47_59
// %bb.55:
	subs	x11, x8, x9
	b.ls	.Lrt_BB47_58
// %bb.56:
	adrp	x12, xt_simd_flag
	ldr	x12, [x12, :lo12:xt_simd_flag]
	add	x9, x12, x9
.Lrt_BB47_57:                              // =>This Inner Loop Header: Depth=1
	ldp	x12, x13, [x10]
	subs	x11, x11, #1
	stp	x12, x13, [x10, #-16]
	add	x10, x10, #16
	ldrb	w12, [x9]
	sturb	w12, [x9, #-1]
	add	x9, x9, #1
	b.ne	.Lrt_BB47_57
.Lrt_BB47_58:
	sub	x8, x8, #1
	str	x8, [x21, :lo12:xt_simd_n]
.Lrt_BB47_59:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB47_61
// %bb.60:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB47_61:
	ldur	x0, [x19, #-48]
.Lrt_BB47_62:
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	b	free
.Lrt_BB47_63:
	and	x10, x10, #0xffffffffffff0000
	add	x8, x10, x8
	and	x10, x11, #0x7fffffff
	sub	x8, x9, x8
	udiv	x11, x8, x10
	neg	x8, x8
	madd	x8, x11, x10, x8
	add	x8, x9, x8
	cmp	x8, x20
	b.ne	.Lrt_BB47_39
.Lrt_BB47_64:
	adrp	x21, _xt_threads_active
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB47_66
// %bb.65:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB47_66:
	ldr	x8, [x22, :lo12:xt_arena]
	adrp	x10, xt_amap
	sub	x8, x20, x8
	lsr	x9, x8, #16
	ldr	x8, [x10, :lo12:xt_amap]
	add	x0, x8, x9, lsl #2
	ldr	w8, [x0]
	tbnz	w8, #31, .Lrt_BB47_72
// %bb.67:
	adrp	x10, xt_atop
	add	x11, x9, #1
	ldr	x10, [x10, :lo12:xt_atop]
	cmp	x11, x10
	b.hs	.Lrt_BB47_75
// %bb.68:
	sub	x9, x10, x9
	mov	w22, #1                         // =0x1
.Lrt_BB47_69:                              // =>This Inner Loop Header: Depth=1
	ldr	w10, [x0, x22, lsl #2]
	cmp	w10, w8
	b.ne	.Lrt_BB47_76
// %bb.70:                              //   in Loop: Header=BB47_69 Depth=1
	add	x22, x22, #1
	cmp	x9, x22
	b.ne	.Lrt_BB47_69
// %bb.71:
	mov	x22, x9
	b	.Lrt_BB47_76
.Lrt_BB47_72:
	and	x8, x8, #0x7fffffff
	cmp	w8, #17
	b.lo	.Lrt_BB47_79
// %bb.73:
	mov	x9, xzr
	mov	w10, #16                        // =0x10
.Lrt_BB47_74:                              // =>This Inner Loop Header: Depth=1
	lsl	x10, x10, #1
	add	x9, x9, #1
	cmp	x10, x8
	b.lo	.Lrt_BB47_74
	b	.Lrt_BB47_80
.Lrt_BB47_75:
	mov	w22, #1                         // =0x1
.Lrt_BB47_76:
	cbz	x22, .Lrt_BB47_78
// %bb.77:
	lsl	x2, x22, #2
	mov	w1, wzr
	bl	memset
.Lrt_BB47_78:
	adrp	x8, xt_aruns
	add	x8, x8, :lo12:xt_aruns
	stur	x22, [x19, #-32]
	b	.Lrt_BB47_81
.Lrt_BB47_79:
	mov	x9, xzr
.Lrt_BB47_80:
	adrp	x8, xt_afree
	add	x8, x8, :lo12:xt_afree
	add	x8, x8, x9, lsl #3
.Lrt_BB47_81:
	ldr	x9, [x8]
	ldr	w10, [x21, :lo12:_xt_threads_active]
	str	x9, [x20]
	str	x20, [x8]
	cbz	w10, .Lrt_BB47_6
// %bb.82:
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_func_end47:
	.size	_xtc_dealloc, .Lrt_func_end47-_xtc_dealloc
                                        // -- End function
	.globl	_xtc_weak_zero_for              // -- Begin function _xtc_weak_zero_for
	.p2align	2
	.type	_xtc_weak_zero_for,@function
_xtc_weak_zero_for:                     // @_xtc_weak_zero_for
// %bb.0:
	cbz	x0, .Lrt_BB48_18
// %bb.1:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB48_3
// %bb.2:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB48_3:
	mov	w8, #20290                      // =0x4f42
	ldur	w9, [x19, #-8]
	mov	w10, #13                        // =0xd
	movk	w8, #22612, lsl #16
	orr	w10, w8, w10
	cmp	w9, w10
	b.ne	.Lrt_BB48_8
// %bb.4:
	adrp	x8, xt_wtab_cap
	ldr	x8, [x8, :lo12:xt_wtab_cap]
	cbz	x8, .Lrt_BB48_12
// %bb.5:
	lsr	x9, x19, #3
	mov	w10, #54459                     // =0xd4bb
	sub	x8, x8, #1
	movk	w10, #60762, lsl #16
	mov	w12, #1                         // =0x1
	eor	x9, x9, x19, lsr #20
	mul	x9, x9, x10
	adrp	x10, xt_wtab
	ldr	x10, [x10, :lo12:xt_wtab]
	eor	x9, x9, x9, lsr #11
	and	x11, x8, x9
                                        // implicit-def: $x9
.Lrt_BB48_6:                               // =>This Inner Loop Header: Depth=1
	add	x13, x10, x11, lsl #4
	add	x15, x11, #1
	and	x15, x15, x8
	ldr	x14, [x13]
	cmp	x14, #0
	csel	x15, x11, x15, eq
	csel	x9, xzr, x9, eq
	csel	w16, wzr, w12, eq
	cmp	x14, x19
	csel	w14, wzr, w16, eq
	csel	x11, x11, x15, eq
	csel	x9, x13, x9, eq
	tbnz	w14, #0, .Lrt_BB48_6
// %bb.7:
	cbnz	x9, .Lrt_BB48_13
	b	.Lrt_BB48_16
.Lrt_BB48_8:
	and	w9, w9, #0xfffffffe
	cmp	w9, w8
	b.ne	.Lrt_BB48_16
// %bb.9:
	ldur	x8, [x19, #-16]
	cbz	x8, .Lrt_BB48_11
.Lrt_BB48_10:                              // =>This Inner Loop Header: Depth=1
	ldur	x9, [x8, #-8]
	stp	xzr, xzr, [x8, #-8]
	stur	xzr, [x8, #-16]
	mov	x8, x9
	cbnz	x9, .Lrt_BB48_10
.Lrt_BB48_11:
	stur	xzr, [x19, #-16]
	b	.Lrt_BB48_16
.Lrt_BB48_12:
	mov	x9, xzr
	cbz	x9, .Lrt_BB48_16
.Lrt_BB48_13:
	mov	w10, #1                         // =0x1
	ldr	x8, [x9, #8]
	adrp	x11, xt_wtab_n
	stp	x10, xzr, [x9]
	ldr	x10, [x11, :lo12:xt_wtab_n]
	ldr	x9, [x8]
	sub	x10, x10, #1
	str	x10, [x11, :lo12:xt_wtab_n]
	cbz	x9, .Lrt_BB48_15
.Lrt_BB48_14:                              // =>This Inner Loop Header: Depth=1
	ldur	x10, [x9, #-8]
	stp	xzr, xzr, [x9, #-8]
	stur	xzr, [x9, #-16]
	mov	x9, x10
	cbnz	x10, .Lrt_BB48_14
.Lrt_BB48_15:
	str	xzr, [x8]
	adrp	x9, xt_wcell_free
	ldr	x10, [x9, :lo12:xt_wcell_free]
	str	x10, [x8]
	str	x8, [x9, :lo12:xt_wcell_free]
.Lrt_BB48_16:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	cbz	w8, .Lrt_BB48_18
// %bb.17:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	b	pthread_mutex_unlock
.Lrt_BB48_18:
	ret
.Lrt_func_end48:
	.size	_xtc_weak_zero_for, .Lrt_func_end48-_xtc_weak_zero_for
                                        // -- End function
	.globl	xt_cf_keep                      // -- Begin function xt_cf_keep
	.p2align	2
	.type	xt_cf_keep,@function
xt_cf_keep:                             // @xt_cf_keep
// %bb.0:
	adrp	x8, xt_cf_on
	ldrb	w8, [x8, :lo12:xt_cf_on]
	cmp	w8, #1
	b.ne	.Lrt_BB49_4
// %bb.1:
	sub	sp, sp, #112
	stp	x20, x19, [sp, #96]             // 16-byte Folded Spill
	sub	x19, x0, #8
	mov	x20, x0
	mov	x0, x19
	stp	x30, x23, [sp, #64]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #80]             // 16-byte Folded Spill
	bl	malloc_usable_size
	cmp	x0, #9
	b.lo	.Lrt_BB49_3
// %bb.2:
	adrp	x21, xt_cf_cap
	ldr	x8, [x21, :lo12:xt_cf_cap]
	cmp	x0, x8, lsr #2
	b.ls	.Lrt_BB49_5
.Lrt_BB49_3:
	mov	w0, wzr
	b	.Lrt_BB49_25
.Lrt_BB49_4:
	mov	w0, wzr
	ret
.Lrt_BB49_5:
	mov	x22, x0
	sub	x2, x0, #8
	mov	x0, x20
	mov	w1, #165                        // =0xa5
	bl	memset
	mov	w8, #20292                      // =0x4f44
	movk	w8, #22612, lsl #16
	stur	w8, [x20, #-8]
	adrp	x20, xt_cf_lk
	add	x20, x20, :lo12:xt_cf_lk
	mov	w8, #1                          // =0x1
.Lrt_BB49_6:                               // =>This Inner Loop Header: Depth=1
	ldaxr	w9, [x20]
	stxr	w10, w8, [x20]
	cbnz	w10, .Lrt_BB49_6
// %bb.7:
	cbz	w9, .Lrt_BB49_12
// %bb.8:
	mov	w23, #1                         // =0x1
.Lrt_BB49_9:                               // =>This Loop Header: Depth=1
                                        //     Child Loop BB49_10 Depth 2
	mov	w0, #1                          // =0x1
	bl	usleep
.Lrt_BB49_10:                              //   Parent Loop BB49_9 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldaxr	w8, [x20]
	stxr	w9, w23, [x20]
	cbnz	w9, .Lrt_BB49_10
// %bb.11:                              //   in Loop: Header=BB49_9 Depth=1
	cbnz	w8, .Lrt_BB49_9
.Lrt_BB49_12:
	adrp	x10, xt_cf_at
	adrp	x9, xt_cf_blk
	add	x9, x9, :lo12:xt_cf_blk
	ldr	w8, [x10, :lo12:xt_cf_at]
	and	x13, x8, #0xffff
	add	w11, w8, #1
	ldr	x12, [x9, x13, lsl #3]
	str	w11, [x10, :lo12:xt_cf_at]
	adrp	x10, xt_cf_len
	add	x10, x10, :lo12:xt_cf_len
	adrp	x11, xt_cf_held
	cbz	x12, .Lrt_BB49_14
// %bb.13:
	ldr	x14, [x10, x13, lsl #3]
	ldr	x15, [x11, :lo12:xt_cf_held]
	str	x12, [sp]
	sub	x12, x15, x14
	str	x12, [x11, :lo12:xt_cf_held]
	mov	w12, #1                         // =0x1
.Lrt_BB49_14:
	lsl	x14, x13, #3
	adrp	x15, xt_cf_rel
	ldr	x17, [x11, :lo12:xt_cf_held]
	adrp	x16, xt_cf_where
	add	x16, x16, :lo12:xt_cf_where
	ldr	x0, [x15, :lo12:xt_cf_rel]
	ldr	x13, [x21, :lo12:xt_cf_cap]
	str	x19, [x9, x14]
	str	x0, [x16, x14]
	str	x22, [x10, x14]
	add	x14, x17, x22
	cmp	x14, x13
	str	x14, [x11, :lo12:xt_cf_held]
	str	xzr, [x15, :lo12:xt_cf_rel]
	b.ls	.Lrt_BB49_21
// %bb.15:
	mov	w15, #1                         // =0x1
	mov	w16, #65535                     // =0xffff
	mov	x17, sp
.Lrt_BB49_16:                              // =>This Inner Loop Header: Depth=1
	add	w0, w8, w15
	and	w1, w0, #0xffff
	ldr	x0, [x9, w1, uxtw #3]
	cbz	x0, .Lrt_BB49_18
// %bb.17:                              //   in Loop: Header=BB49_16 Depth=1
	lsl	x1, x1, #3
	str	x0, [x17, w12, sxtw #3]
	add	w12, w12, #1
	ldr	x2, [x10, x1]
	str	xzr, [x9, x1]
	sub	x14, x14, x2
	str	x14, [x11, :lo12:xt_cf_held]
.Lrt_BB49_18:                              //   in Loop: Header=BB49_16 Depth=1
	cmp	x14, x13
	b.ls	.Lrt_BB49_21
// %bb.19:                              //   in Loop: Header=BB49_16 Depth=1
	cmp	w12, #7
	b.gt	.Lrt_BB49_21
// %bb.20:                              //   in Loop: Header=BB49_16 Depth=1
	cmp	w15, w16
	add	w15, w15, #1
	b.lo	.Lrt_BB49_16
.Lrt_BB49_21:
	cmp	w12, #1
	stlr	wzr, [x20]
	b.lt	.Lrt_BB49_24
// %bb.22:
	mov	w19, w12
	mov	x20, sp
.Lrt_BB49_23:                              // =>This Inner Loop Header: Depth=1
	ldr	x0, [x20], #8
	bl	free
	subs	x19, x19, #1
	b.ne	.Lrt_BB49_23
.Lrt_BB49_24:
	mov	w0, #1                          // =0x1
.Lrt_BB49_25:
	ldp	x20, x19, [sp, #96]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #80]             // 16-byte Folded Reload
	ldp	x30, x23, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #112
	ret
.Lrt_func_end49:
	.size	xt_cf_keep, .Lrt_func_end49-xt_cf_keep
                                        // -- End function
	.globl	_xtc_weak_unregister            // -- Begin function _xtc_weak_unregister
	.p2align	2
	.type	_xtc_weak_unregister,@function
_xtc_weak_unregister:                   // @_xtc_weak_unregister
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x20, _xt_threads_active
	mov	x19, x0
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB50_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB50_2:
	mov	x8, x19
	ldr	x9, [x8, #-16]!
	cbz	x9, .Lrt_BB50_7
// %bb.3:
	ldr	x10, [x9]
	cmp	x10, x19
	b.ne	.Lrt_BB50_6
// %bb.4:
	ldur	x10, [x19, #-8]
	str	x10, [x9]
	cbz	x10, .Lrt_BB50_6
// %bb.5:
	stur	x9, [x10, #-16]
.Lrt_BB50_6:
	stp	xzr, xzr, [x8]
.Lrt_BB50_7:
	ldr	w8, [x20, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB50_9
// %bb.8:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB50_9:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end50:
	.size	_xtc_weak_unregister, .Lrt_func_end50-_xtc_weak_unregister
                                        // -- End function
	.globl	_xtc_fwd_init                   // -- Begin function _xtc_fwd_init
	.p2align	2
	.type	_xtc_fwd_init,@function
_xtc_fwd_init:                          // @_xtc_fwd_init
// %bb.0:
	mov	w8, #-1073692672                // =0xc000c000
	sub	w9, w0, w1
	stp	w9, w8, [x0, #-8]
	ret
.Lrt_func_end51:
	.size	_xtc_fwd_init, .Lrt_func_end51-_xtc_fwd_init
                                        // -- End function
	.globl	_xtc_fwd_init_n                 // -- Begin function _xtc_fwd_init_n
	.p2align	2
	.type	_xtc_fwd_init_n,@function
_xtc_fwd_init_n:                        // @_xtc_fwd_init_n
// %bb.0:
	cbz	x1, .Lrt_BB52_3
// %bb.1:
	mov	x8, xzr
	sub	w9, w0, w3
	mov	w10, #-1073692672               // =0xc000c000
.Lrt_BB52_2:                               // =>This Inner Loop Header: Depth=1
	add	w11, w9, w8
	add	x12, x0, x8
	subs	x1, x1, #1
	add	x8, x8, x2
	stp	w11, w10, [x12, #-8]
	b.ne	.Lrt_BB52_2
.Lrt_BB52_3:
	ret
.Lrt_func_end52:
	.size	_xtc_fwd_init_n, .Lrt_func_end52-_xtc_fwd_init_n
                                        // -- End function
	.globl	_xtc_retain_fwd                 // -- Begin function _xtc_retain_fwd
	.p2align	2
	.type	_xtc_retain_fwd,@function
_xtc_retain_fwd:                        // @_xtc_retain_fwd
// %bb.0:
	mov	w8, #256                        // =0x100
                                        // implicit-def: $x1
.Lrt_BB53_1:                               // =>This Inner Loop Header: Depth=1
	ldur	w9, [x0, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	.Lrt_BB53_3
// %bb.2:                               //   in Loop: Header=BB53_1 Depth=1
	ldur	w10, [x0, #-8]
	sub	x0, x0, x10
	cmp	w9, #2
	b.hi	.Lrt_BB53_4
	b	.Lrt_BB53_6
.Lrt_BB53_3:                               //   in Loop: Header=BB53_1 Depth=1
	mov	x1, x0
	cmp	w9, #2
	b.ls	.Lrt_BB53_6
.Lrt_BB53_4:                               //   in Loop: Header=BB53_1 Depth=1
	subs	w8, w8, #1
	b.ne	.Lrt_BB53_1
// %bb.5:
	ldur	w8, [x0, #-4]
	cbnz	w8, .Lrt_BB53_7
	b	.Lrt_BB53_9
.Lrt_BB53_6:
	mov	x0, x1
	ldur	w8, [x0, #-4]
	cbz	w8, .Lrt_BB53_9
.Lrt_BB53_7:
	sub	x8, x0, #4
.Lrt_BB53_8:                               // =>This Inner Loop Header: Depth=1
	ldxr	w9, [x8]
	add	w9, w9, #1
	stlxr	w10, w9, [x8]
	cbnz	w10, .Lrt_BB53_8
.Lrt_BB53_9:
	ret
.Lrt_func_end53:
	.size	_xtc_retain_fwd, .Lrt_func_end53-_xtc_retain_fwd
                                        // -- End function
	.globl	_xtc_release_fwd                // -- Begin function _xtc_release_fwd
	.p2align	2
	.type	_xtc_release_fwd,@function
_xtc_release_fwd:                       // @_xtc_release_fwd
// %bb.0:
	mov	w8, #256                        // =0x100
                                        // implicit-def: $x1
.Lrt_BB54_1:                               // =>This Inner Loop Header: Depth=1
	ldur	w9, [x0, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	.Lrt_BB54_3
// %bb.2:                               //   in Loop: Header=BB54_1 Depth=1
	ldur	w10, [x0, #-8]
	sub	x0, x0, x10
	cmp	w9, #2
	b.hi	.Lrt_BB54_4
	b	.Lrt_BB54_6
.Lrt_BB54_3:                               //   in Loop: Header=BB54_1 Depth=1
	mov	x1, x0
	cmp	w9, #2
	b.ls	.Lrt_BB54_6
.Lrt_BB54_4:                               //   in Loop: Header=BB54_1 Depth=1
	subs	w8, w8, #1
	b.ne	.Lrt_BB54_1
// %bb.5:
	ldur	w8, [x0, #-4]
	cbnz	w8, .Lrt_BB54_7
	b	.Lrt_BB54_11
.Lrt_BB54_6:
	mov	x0, x1
	ldur	w8, [x0, #-4]
	cbz	w8, .Lrt_BB54_11
.Lrt_BB54_7:
	sub	x8, x0, #4
.Lrt_BB54_8:                               // =>This Inner Loop Header: Depth=1
	ldaxr	w9, [x8]
	subs	w9, w9, #1
	stlxr	w10, w9, [x8]
	cbnz	w10, .Lrt_BB54_8
// %bb.9:
	b.ne	.Lrt_BB54_11
// %bb.10:
	b	_xtc_dealloc
.Lrt_BB54_11:
	ret
.Lrt_func_end54:
	.size	_xtc_release_fwd, .Lrt_func_end54-_xtc_release_fwd
                                        // -- End function
	.globl	_xtc_alloc_classarray           // -- Begin function _xtc_alloc_classarray
	.p2align	2
	.type	_xtc_alloc_classarray,@function
_xtc_alloc_classarray:                  // @_xtc_alloc_classarray
// %bb.0:
	sub	sp, sp, #112
	stp	x22, x21, [sp, #80]             // 16-byte Folded Spill
	mov	x21, x0
	stp	x20, x19, [sp, #96]             // 16-byte Folded Spill
	mov	x20, x2
	mov	x19, x1
	stp	x29, x30, [sp, #16]             // 16-byte Folded Spill
	stp	x28, x27, [sp, #32]             // 16-byte Folded Spill
	stp	x26, x25, [sp, #48]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #64]             // 16-byte Folded Spill
	cbz	x1, .Lrt_BB55_2
// %bb.1:
	mov	x8, #-1048577                   // =0xffffffffffefffff
	udiv	x8, x8, x19
	cmp	x8, x21
	b.lo	.Lrt_BB55_78
.Lrt_BB55_2:
	mul	x8, x19, x21
	adrp	x25, _xt_threads_active
	mov	w10, #16                        // =0x10
	ldr	w9, [x25, :lo12:_xt_threads_active]
	cmp	x8, #16
	csel	x23, x8, x10, hi
	cbz	w9, .Lrt_BB55_4
// %bb.3:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB55_4:
	adrp	x8, xt_arena
	ldr	x8, [x8, :lo12:xt_arena]
	cbz	x8, .Lrt_BB55_10
// %bb.5:
	mov	w8, #1                          // =0x1
	cbz	w8, .Lrt_BB55_45
.Lrt_BB55_6:
	add	x9, x23, #40
	cmp	x9, #2048
	b.hi	.Lrt_BB55_12
// %bb.7:
	cmp	x9, #17
	b.lo	.Lrt_BB55_26
// %bb.8:
	mov	w8, wzr
	mov	w10, #16                        // =0x10
.Lrt_BB55_9:                               // =>This Inner Loop Header: Depth=1
	lsl	x10, x10, #1
	add	w8, w8, #1
	cmp	x10, x9
	b.lo	.Lrt_BB55_9
	b	.Lrt_BB55_27
.Lrt_BB55_10:
	adrp	x0, .Lrt_.str.21
	add	x0, x0, :lo12:.Lrt_.str.21
	bl	getenv
	str	x21, [sp, #8]                   // 8-byte Folded Spill
	cbz	x0, .Lrt_BB55_32
// %bb.11:
	mov	x1, xzr
	mov	w2, #10                         // =0xa
	bl	strtoull
	mov	w8, #65535                      // =0xffff
	add	x8, x0, x8
	and	x8, x8, #0xffffffffffff0000
	b	.Lrt_BB55_33
.Lrt_BB55_12:
	adrp	x8, xt_aruns
	add	x9, x23, #16, lsl #12           // =65536
	ldr	x22, [x8, :lo12:xt_aruns]
	add	x28, x9, #39
	lsr	x27, x28, #16
	cmp	x22, #0
	cset	w29, eq
	cbz	x22, .Lrt_BB55_50
// %bb.13:
	mov	w29, wzr
	and	x24, x28, #0xffffffffffff0000
	adrp	x26, xt_aruns
	add	x26, x26, :lo12:xt_aruns
                                        // implicit-def: $x23
.Lrt_BB55_14:                              // =>This Inner Loop Header: Depth=1
	ldr	x25, [x22, #8]
	subs	x9, x25, x27
	b.lo	.Lrt_BB55_19
// %bb.15:                              //   in Loop: Header=BB55_14 Depth=1
	b.ls	.Lrt_BB55_17
// %bb.16:                              //   in Loop: Header=BB55_14 Depth=1
	ldr	x10, [x22]
	add	x8, x22, x24
	stp	x10, x9, [x8]
	b	.Lrt_BB55_18
.Lrt_BB55_17:                              //   in Loop: Header=BB55_14 Depth=1
	ldr	x8, [x22]
.Lrt_BB55_18:                              //   in Loop: Header=BB55_14 Depth=1
	mov	x0, x22
	mov	w1, wzr
	mov	x2, x24
	str	x8, [x26]
	bl	memset
	mov	x23, x22
.Lrt_BB55_19:                              //   in Loop: Header=BB55_14 Depth=1
	cmp	x25, x27
	b.hs	.Lrt_BB55_21
// %bb.20:                              //   in Loop: Header=BB55_14 Depth=1
	ldr	x26, [x26]
	ldr	x22, [x26]
	cmp	x22, #0
	cset	w29, eq
	cbnz	x22, .Lrt_BB55_14
.Lrt_BB55_21:
	tbnz	w29, #0, .Lrt_BB55_51
.Lrt_BB55_22:
	cbz	x23, .Lrt_BB55_53
.Lrt_BB55_23:
	cmp	x28, #16, lsl #12               // =65536
	adrp	x25, _xt_threads_active
	b.lo	.Lrt_BB55_46
// %bb.24:
	adrp	x8, xt_arena
	adrp	x9, xt_amap
	ldr	x8, [x8, :lo12:xt_arena]
	sub	x8, x23, x8
	lsr	x10, x8, #16
	ldr	x8, [x9, :lo12:xt_amap]
	add	x8, x8, x10, lsl #2
	add	w9, w10, #1
.Lrt_BB55_25:                              // =>This Inner Loop Header: Depth=1
	subs	x27, x27, #1
	str	w9, [x8], #4
	b.ne	.Lrt_BB55_25
	b	.Lrt_BB55_46
.Lrt_BB55_26:
	mov	w8, wzr
.Lrt_BB55_27:
	mov	w9, w8
	mov	w10, #16                        // =0x10
	adrp	x24, xt_afree
	add	x24, x24, :lo12:xt_afree
	sxtw	x9, w9
	lsl	x22, x10, x8
	ldr	x11, [x24, w8, sxtw #3]
	lsl	x27, x9, #3
	cbz	x11, .Lrt_BB55_54
.Lrt_BB55_28:
	ldr	x23, [x24, x27]
	mov	w1, wzr
	mov	x2, x22
	ldr	x8, [x23]
	mov	x0, x23
	str	x8, [x24, x27]
	bl	memset
	mov	w8, wzr
.Lrt_BB55_29:
	orr	w8, w8, #0x2
	cmp	w8, #2
	b.eq	.Lrt_BB55_46
// %bb.30:
                                        // implicit-def: $x23
	cbnz	x23, .Lrt_BB55_49
.Lrt_BB55_31:
	mov	x0, x21
	mov	x1, x19
	mov	x2, x20
	ldp	x20, x19, [sp, #96]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #80]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #64]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #48]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #32]             // 16-byte Folded Reload
	ldp	x29, x30, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #112
	b	_xtc_alloc
.Lrt_BB55_32:
	mov	x8, xzr
.Lrt_BB55_33:
	cmp	x8, #0
	mov	w9, #-2147483648                // =0x80000000
	mov	w10, #67108864                  // =0x4000000
	csel	x22, x9, x8, eq
	csel	x27, x10, x8, eq
	mov	x21, x20
	cmp	x22, x27
	cset	w24, hs
	b.lo	.Lrt_BB55_44
// %bb.34:
	adrp	x28, xt_arena_reserve.xt_hints
	add	x28, x28, :lo12:xt_arena_reserve.xt_hints
	mov	x29, #4294967296                // =0x100000000
	b	.Lrt_BB55_36
.Lrt_BB55_35:                              //   in Loop: Header=BB55_36 Depth=1
	lsr	x22, x22, #1
	cmp	x22, x27
	cset	w24, hs
	b.lo	.Lrt_BB55_44
.Lrt_BB55_36:                              // =>This Loop Header: Depth=1
                                        //     Child Loop BB55_39 Depth 2
	lsr	x26, x22, #14
	mov	x25, xzr
	b	.Lrt_BB55_39
.Lrt_BB55_37:                              //   in Loop: Header=BB55_39 Depth=2
	mov	x1, x22
	bl	munmap
.Lrt_BB55_38:                              //   in Loop: Header=BB55_39 Depth=2
	add	x25, x25, #8
	cmp	x25, #24
	b.eq	.Lrt_BB55_35
.Lrt_BB55_39:                              //   Parent Loop BB55_36 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldr	x0, [x28, x25]
	mov	x1, x22
	mov	w2, wzr
	mov	w3, #16418                      // =0x4022
	mov	w4, #-1                         // =0xffffffff
	mov	x5, xzr
	bl	mmap
	cmn	x0, #1
	b.eq	.Lrt_BB55_38
// %bb.40:                              //   in Loop: Header=BB55_39 Depth=2
	cmp	x0, #16, lsl #12                // =65536
	b.lo	.Lrt_BB55_37
// %bb.41:                              //   in Loop: Header=BB55_39 Depth=2
	add	x8, x22, x0
	cmp	x8, x29
	b.hi	.Lrt_BB55_37
// %bb.42:                              //   in Loop: Header=BB55_39 Depth=2
	and	x1, x26, #0x3fffffffffffc
	mov	x20, x0
	mov	x0, xzr
	mov	w2, #3                          // =0x3
	mov	w3, #16418                      // =0x4022
	mov	w4, #-1                         // =0xffffffff
	mov	x5, xzr
	bl	mmap
	mov	x8, x0
	mov	x0, x20
	cmn	x8, #1
	b.eq	.Lrt_BB55_37
// %bb.43:
	adrp	x10, xt_amap
	adrp	x9, xt_aspan
	str	x8, [x10, :lo12:xt_amap]
	adrp	x8, xt_arena
	add	x8, x8, :lo12:xt_arena
	str	x22, [x9, :lo12:xt_aspan]
	stlr	x0, [x8]
.Lrt_BB55_44:
	mov	x20, x21
	ldr	x21, [sp, #8]                   // 8-byte Folded Reload
	and	w8, w24, #0x1
	adrp	x25, _xt_threads_active
	cbnz	w8, .Lrt_BB55_6
.Lrt_BB55_45:
	mov	x23, xzr
.Lrt_BB55_46:
	ldr	w8, [x25, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB55_48
.Lrt_BB55_47:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB55_48:
	cbz	x23, .Lrt_BB55_31
.Lrt_BB55_49:
	mov	x8, #20290                      // =0x4f42
	stp	x19, x21, [x23]
	add	x0, x23, #40
	movk	x8, #22612, lsl #16
	str	x20, [x23, #16]
	movk	x8, #1, lsl #32
	ldp	x20, x19, [sp, #96]             // 16-byte Folded Reload
	stp	xzr, x8, [x23, #24]
	ldp	x22, x21, [sp, #80]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #64]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #48]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #32]             // 16-byte Folded Reload
	ldp	x29, x30, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #112
	ret
.Lrt_BB55_50:
                                        // implicit-def: $x23
	tbz	w29, #0, .Lrt_BB55_22
.Lrt_BB55_51:
	adrp	x22, xt_atop
	adrp	x9, xt_aspan
	ldr	x8, [x22, :lo12:xt_atop]
	ldr	x9, [x9, :lo12:xt_aspan]
	add	x10, x8, x27
	cmp	x10, x9, lsr #16
	b.ls	.Lrt_BB55_63
// %bb.52:
	mov	x23, xzr
	cbnz	x23, .Lrt_BB55_23
.Lrt_BB55_53:
	adrp	x25, _xt_threads_active
	ldr	w8, [x25, :lo12:_xt_threads_active]
	cbnz	w8, .Lrt_BB55_47
	b	.Lrt_BB55_48
.Lrt_BB55_54:
	adrp	x8, xt_aruns
	ldr	x23, [x8, :lo12:xt_aruns]
	cmp	x23, #0
	cset	w29, eq
	cbz	x23, .Lrt_BB55_65
// %bb.55:
	mov	w29, wzr
	adrp	x26, xt_aruns
	add	x26, x26, :lo12:xt_aruns
                                        // implicit-def: $x28
.Lrt_BB55_56:                              // =>This Inner Loop Header: Depth=1
	ldr	x25, [x23, #8]
	cbz	x25, .Lrt_BB55_61
// %bb.57:                              //   in Loop: Header=BB55_56 Depth=1
	subs	x9, x25, #1
	b.ne	.Lrt_BB55_59
// %bb.58:                              //   in Loop: Header=BB55_56 Depth=1
	ldr	x8, [x23]
	b	.Lrt_BB55_60
.Lrt_BB55_59:                              //   in Loop: Header=BB55_56 Depth=1
	ldr	x10, [x23]
	add	x8, x23, #16, lsl #12           // =65536
	stp	x10, x9, [x8]
.Lrt_BB55_60:                              //   in Loop: Header=BB55_56 Depth=1
	mov	x0, x23
	mov	w1, wzr
	mov	w2, #65536                      // =0x10000
	str	x8, [x26]
	bl	memset
	mov	x28, x23
.Lrt_BB55_61:                              //   in Loop: Header=BB55_56 Depth=1
	cbnz	x25, .Lrt_BB55_66
// %bb.62:                              //   in Loop: Header=BB55_56 Depth=1
	ldr	x26, [x26]
	ldr	x23, [x26]
	cmp	x23, #0
	cset	w29, eq
	cbnz	x23, .Lrt_BB55_56
	b	.Lrt_BB55_66
.Lrt_BB55_63:
	adrp	x9, xt_arena
	and	x1, x28, #0xffffffffffff0000
	mov	w2, #3                          // =0x3
	ldr	x9, [x9, :lo12:xt_arena]
	add	x23, x9, x8, lsl #16
	and	x0, x23, #0xffffffffffffff
	bl	mprotect
	cbz	w0, .Lrt_BB55_74
// %bb.64:
	mov	x23, xzr
	cbnz	x23, .Lrt_BB55_23
	b	.Lrt_BB55_53
.Lrt_BB55_65:
                                        // implicit-def: $x28
.Lrt_BB55_66:
	tbz	w29, #0, .Lrt_BB55_70
// %bb.67:
	adrp	x23, xt_atop
	adrp	x9, xt_aspan
	ldr	x8, [x23, :lo12:xt_atop]
	ldr	x9, [x9, :lo12:xt_aspan]
	add	x10, x8, #1
	cmp	x10, x9, lsr #16
	b.hi	.Lrt_BB55_69
// %bb.68:
	adrp	x9, xt_arena
	mov	w1, #65536                      // =0x10000
	mov	w2, #3                          // =0x3
	ldr	x9, [x9, :lo12:xt_arena]
	add	x28, x9, x8, lsl #16
	and	x0, x28, #0xffffffffffffff
	bl	mprotect
	cbz	w0, .Lrt_BB55_75
.Lrt_BB55_69:
	mov	x28, xzr
.Lrt_BB55_70:
	cbz	x28, .Lrt_BB55_76
.Lrt_BB55_71:
	adrp	x8, xt_arena
	adrp	x9, xt_amap
	orr	w10, w22, #0x80000000
	ldr	x8, [x8, :lo12:xt_arena]
	ldr	x9, [x9, :lo12:xt_amap]
	adrp	x25, _xt_threads_active
	sub	x8, x28, x8
	lsr	x8, x8, #14
	and	x8, x8, #0x3fffffffffffc
	str	w10, [x9, x8]
	sub	x8, x28, x22
	mov	w9, #65536                      // =0x10000
.Lrt_BB55_72:                              // =>This Inner Loop Header: Depth=1
	ldr	x10, [x24, x27]
	add	x11, x8, x9
	subs	x9, x9, x22
	str	x10, [x11]
	str	x11, [x24, x27]
	b.ne	.Lrt_BB55_72
// %bb.73:
	mov	w8, wzr
	cbnz	x28, .Lrt_BB55_28
	b	.Lrt_BB55_77
.Lrt_BB55_74:
	ldr	x8, [x22, :lo12:xt_atop]
	add	x8, x8, x27
	str	x8, [x22, :lo12:xt_atop]
	cbnz	x23, .Lrt_BB55_23
	b	.Lrt_BB55_53
.Lrt_BB55_75:
	ldr	x8, [x23, :lo12:xt_atop]
	add	x8, x8, #1
	str	x8, [x23, :lo12:xt_atop]
	cbnz	x28, .Lrt_BB55_71
.Lrt_BB55_76:
	mov	w8, #2                          // =0x2
	adrp	x25, _xt_threads_active
	cbnz	x28, .Lrt_BB55_28
.Lrt_BB55_77:
	mov	x23, xzr
	b	.Lrt_BB55_29
.Lrt_BB55_78:
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.20
	add	x1, x1, :lo12:.Lrt_.str.20
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x21
	mov	x3, x19
	ldr	x0, [x8]
	bl	fprintf
	bl	abort
.Lrt_func_end55:
	.size	_xtc_alloc_classarray, .Lrt_func_end55-_xtc_alloc_classarray
                                        // -- End function
	.globl	_xtc_ca_elem_check              // -- Begin function _xtc_ca_elem_check
	.p2align	2
	.type	_xtc_ca_elem_check,@function
_xtc_ca_elem_check:                     // @_xtc_ca_elem_check
// %bb.0:
	cbz	x0, .Lrt_BB56_7
// %bb.1:
	adrp	x8, xt_arena
	ldr	x9, [x8, :lo12:xt_arena]
	cbz	x9, .Lrt_BB56_8
// %bb.2:
	and	x8, x0, #0x7fffffffffffffff
	subs	x10, x8, x9
	b.lo	.Lrt_BB56_8
// %bb.3:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x9
	cmp	x8, x11
	b.hs	.Lrt_BB56_8
// %bb.4:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB56_8
// %bb.5:
	tbz	w11, #31, .Lrt_BB56_7
// %bb.6:
	and	x10, x10, #0xffffffffffff0000
	add	x9, x10, x9
	and	x10, x11, #0x7fffffff
	sub	x9, x8, x9
	udiv	x11, x9, x10
	msub	x9, x11, x10, x9
	cmp	x8, x9
	b.eq	.Lrt_BB56_8
.Lrt_BB56_7:
	ret
.Lrt_BB56_8:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	adrp	x8, :got:stderr
	adrp	x0, .Lrt_.str.2
	add	x0, x0, :lo12:.Lrt_.str.2
	ldr	x8, [x8, :got_lo12:stderr]
	mov	w1, #109                        // =0x6d
	mov	w2, #1                          // =0x1
	ldr	x3, [x8]
	bl	fwrite
	bl	abort
.Lrt_func_end56:
	.size	_xtc_ca_elem_check, .Lrt_func_end56-_xtc_ca_elem_check
                                        // -- End function
	.globl	_xtc_classarray_block           // -- Begin function _xtc_classarray_block
	.p2align	2
	.type	_xtc_classarray_block,@function
_xtc_classarray_block:                  // @_xtc_classarray_block
// %bb.0:
	adrp	x8, xt_arena
	ldr	x8, [x8, :lo12:xt_arena]
	cbz	x8, .Lrt_BB57_7
// %bb.1:
	and	x9, x0, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	.Lrt_BB57_6
// %bb.2:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	.Lrt_BB57_6
// %bb.3:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB57_6
// %bb.4:
	tbnz	w11, #31, .Lrt_BB57_8
// %bb.5:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #16
	b	.Lrt_BB57_7
.Lrt_BB57_6:
	mov	x8, xzr
.Lrt_BB57_7:
	add	x9, x8, #40
	cmp	x8, #0
	csel	x0, xzr, x9, eq
	ret
.Lrt_BB57_8:
	and	x10, x10, #0xffffffffffff0000
	add	x8, x10, x8
	and	x10, x11, #0x7fffffff
	sub	x8, x9, x8
	udiv	x11, x8, x10
	neg	x8, x8
	madd	x8, x11, x10, x8
	add	x8, x9, x8
	b	.Lrt_BB57_7
.Lrt_func_end57:
	.size	_xtc_classarray_block, .Lrt_func_end57-_xtc_classarray_block
                                        // -- End function
	.globl	_xtc_retain_tagged              // -- Begin function _xtc_retain_tagged
	.p2align	2
	.type	_xtc_retain_tagged,@function
_xtc_retain_tagged:                     // @_xtc_retain_tagged
// %bb.0:
	cmp	x0, #16, lsl #12                // =65536
	b.lo	.Lrt_BB58_21
// %bb.1:
	adrp	x8, xt_arena
	ldr	x8, [x8, :lo12:xt_arena]
	cbz	x8, .Lrt_BB58_17
// %bb.2:
	and	x9, x0, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	.Lrt_BB58_7
// %bb.3:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	.Lrt_BB58_7
// %bb.4:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB58_16
// %bb.5:
	tbnz	w11, #31, .Lrt_BB58_22
// %bb.6:
	sub	w9, w11, #1
	add	x8, x8, x9, lsl #16
	cbnz	x8, .Lrt_BB58_18
	b	.Lrt_BB58_8
.Lrt_BB58_7:
	mov	x8, xzr
	cbnz	x8, .Lrt_BB58_18
.Lrt_BB58_8:
	mov	w8, #256                        // =0x100
                                        // implicit-def: $x1
	b	.Lrt_BB58_11
.Lrt_BB58_9:                               //   in Loop: Header=BB58_11 Depth=1
	mov	x1, x0
	cmp	w9, #2
	b.ls	.Lrt_BB58_13
.Lrt_BB58_10:                              //   in Loop: Header=BB58_11 Depth=1
	subs	w8, w8, #1
	b.eq	.Lrt_BB58_14
.Lrt_BB58_11:                              // =>This Inner Loop Header: Depth=1
	ldur	w9, [x0, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	.Lrt_BB58_9
// %bb.12:                              //   in Loop: Header=BB58_11 Depth=1
	ldur	w10, [x0, #-8]
	sub	x0, x0, x10
	cmp	w9, #2
	b.hi	.Lrt_BB58_10
.Lrt_BB58_13:
	mov	x0, x1
	ldur	w8, [x0, #-4]
	cbnz	w8, .Lrt_BB58_15
	b	.Lrt_BB58_21
.Lrt_BB58_14:
	ldur	w8, [x0, #-4]
	cbz	w8, .Lrt_BB58_21
.Lrt_BB58_15:
	sub	x8, x0, #4
	b	.Lrt_BB58_20
.Lrt_BB58_16:
	mov	x8, xzr
.Lrt_BB58_17:
	cbz	x8, .Lrt_BB58_8
.Lrt_BB58_18:
	ldr	w9, [x8, #36]
	cbz	w9, .Lrt_BB58_21
// %bb.19:
	add	x8, x8, #36
.Lrt_BB58_20:                              // =>This Inner Loop Header: Depth=1
	ldxr	w9, [x8]
	add	w9, w9, #1
	stlxr	w10, w9, [x8]
	cbnz	w10, .Lrt_BB58_20
.Lrt_BB58_21:
	ret
.Lrt_BB58_22:
	and	x10, x10, #0xffffffffffff0000
	add	x8, x10, x8
	and	x10, x11, #0x7fffffff
	sub	x8, x9, x8
	udiv	x11, x8, x10
	neg	x8, x8
	madd	x8, x11, x10, x8
	add	x8, x9, x8
	cbnz	x8, .Lrt_BB58_18
	b	.Lrt_BB58_8
.Lrt_func_end58:
	.size	_xtc_retain_tagged, .Lrt_func_end58-_xtc_retain_tagged
                                        // -- End function
	.globl	_xtc_release_tagged             // -- Begin function _xtc_release_tagged
	.p2align	2
	.type	_xtc_release_tagged,@function
_xtc_release_tagged:                    // @_xtc_release_tagged
// %bb.0:
	cmp	x0, #16, lsl #12                // =65536
	b.hs	.Lrt_BB59_2
.Lrt_BB59_1:
	ret
.Lrt_BB59_2:
	adrp	x8, xt_arena
	ldr	x8, [x8, :lo12:xt_arena]
	cbz	x8, .Lrt_BB59_8
// %bb.3:
	and	x9, x0, #0x7fffffffffffffff
	subs	x10, x9, x8
	b.lo	.Lrt_BB59_8
// %bb.4:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x8
	cmp	x9, x11
	b.hs	.Lrt_BB59_8
// %bb.5:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB59_8
// %bb.6:
	tbnz	w11, #31, .Lrt_BB59_26
// %bb.7:
	sub	w9, w11, #1
	add	x9, x8, x9, lsl #16
	b	.Lrt_BB59_9
.Lrt_BB59_8:
	mov	x9, xzr
.Lrt_BB59_9:
	add	x8, x9, #40
	cmp	x9, #0
	csel	x8, xzr, x8, eq
	cbz	x9, .Lrt_BB59_15
// %bb.10:
	ldur	w9, [x8, #-4]
	cbz	w9, .Lrt_BB59_1
// %bb.11:
	sub	x9, x8, #4
.Lrt_BB59_12:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w10, [x9]
	subs	w10, w10, #1
	stlxr	w11, w10, [x9]
	cbnz	w11, .Lrt_BB59_12
// %bb.13:
	b.ne	.Lrt_BB59_1
// %bb.14:
	mov	x0, x8
	b	_xtc_dealloc
.Lrt_BB59_15:
	mov	w8, #256                        // =0x100
                                        // implicit-def: $x1
	b	.Lrt_BB59_18
.Lrt_BB59_16:                              //   in Loop: Header=BB59_18 Depth=1
	mov	x1, x0
	cmp	w9, #2
	b.ls	.Lrt_BB59_20
.Lrt_BB59_17:                              //   in Loop: Header=BB59_18 Depth=1
	subs	w8, w8, #1
	b.eq	.Lrt_BB59_21
.Lrt_BB59_18:                              // =>This Inner Loop Header: Depth=1
	ldur	w9, [x0, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	.Lrt_BB59_16
// %bb.19:                              //   in Loop: Header=BB59_18 Depth=1
	ldur	w10, [x0, #-8]
	sub	x0, x0, x10
	cmp	w9, #2
	b.hi	.Lrt_BB59_17
.Lrt_BB59_20:
	mov	x0, x1
	ldur	w8, [x0, #-4]
	cbnz	w8, .Lrt_BB59_22
	b	.Lrt_BB59_1
.Lrt_BB59_21:
	ldur	w8, [x0, #-4]
	cbz	w8, .Lrt_BB59_1
.Lrt_BB59_22:
	sub	x8, x0, #4
.Lrt_BB59_23:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w9, [x8]
	subs	w9, w9, #1
	stlxr	w10, w9, [x8]
	cbnz	w10, .Lrt_BB59_23
// %bb.24:
	b.ne	.Lrt_BB59_1
// %bb.25:
	b	_xtc_dealloc
.Lrt_BB59_26:
	and	x10, x10, #0xffffffffffff0000
	add	x8, x10, x8
	and	x10, x11, #0x7fffffff
	sub	x8, x9, x8
	udiv	x11, x8, x10
	neg	x8, x8
	madd	x8, x11, x10, x8
	add	x9, x9, x8
	b	.Lrt_BB59_9
.Lrt_func_end59:
	.size	_xtc_release_tagged, .Lrt_func_end59-_xtc_release_tagged
                                        // -- End function
	.globl	_xtc_retain_tagged_regs         // -- Begin function _xtc_retain_tagged_regs
	.p2align	2
	.type	_xtc_retain_tagged_regs,@function
_xtc_retain_tagged_regs:                // @_xtc_retain_tagged_regs
// %bb.0:
	//APP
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
	bl	_xtc_retain_tagged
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

	//NO_APP
.Lrt_func_end60:
	.size	_xtc_retain_tagged_regs, .Lrt_func_end60-_xtc_retain_tagged_regs
                                        // -- End function
	.globl	_xtc_weak_register              // -- Begin function _xtc_weak_register
	.p2align	2
	.type	_xtc_weak_register,@function
_xtc_weak_register:                     // @_xtc_weak_register
// %bb.0:
	str	x30, [sp, #-64]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	mov	x20, x1
	mov	x19, x0
	stp	x24, x23, [sp, #16]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	cbz	x1, .Lrt_BB61_16
// %bb.1:
	adrp	x8, xt_arena
	ldr	x9, [x8, :lo12:xt_arena]
	and	x8, x20, #0x7fffffffffffffff
	cbz	x9, .Lrt_BB61_7
// %bb.2:
	subs	x10, x8, x9
	b.lo	.Lrt_BB61_7
// %bb.3:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x9
	cmp	x8, x11
	b.hs	.Lrt_BB61_7
// %bb.4:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB61_7
// %bb.5:
	tbnz	w11, #31, .Lrt_BB61_56
// %bb.6:
	sub	w10, w11, #1
	add	x10, x9, x10, lsl #16
	cbnz	x10, .Lrt_BB61_8
	b	.Lrt_BB61_16
.Lrt_BB61_7:
	mov	x10, xzr
	cbz	x10, .Lrt_BB61_16
.Lrt_BB61_8:
	cbz	x9, .Lrt_BB61_14
// %bb.9:
	subs	x10, x8, x9
	b.lo	.Lrt_BB61_14
// %bb.10:
	adrp	x11, xt_aspan
	ldr	x11, [x11, :lo12:xt_aspan]
	add	x11, x11, x9
	cmp	x8, x11
	b.hs	.Lrt_BB61_14
// %bb.11:
	adrp	x11, xt_amap
	lsr	x12, x10, #14
	ldr	x11, [x11, :lo12:xt_amap]
	and	x12, x12, #0x3fffffffffffc
	ldr	w11, [x11, x12]
	cbz	w11, .Lrt_BB61_14
// %bb.12:
	tbnz	w11, #31, .Lrt_BB61_57
// %bb.13:
	sub	w8, w11, #1
	add	x8, x9, x8, lsl #16
	b	.Lrt_BB61_15
.Lrt_BB61_14:
	mov	x8, xzr
.Lrt_BB61_15:
	add	x9, x8, #40
	cmp	x8, #0
	csel	x20, xzr, x9, eq
.Lrt_BB61_16:
	cmp	x20, #16, lsl #12               // =65536
	b.lo	.Lrt_BB61_24
// %bb.17:
	ldur	w8, [x20, #-4]
	lsr	w8, w8, #30
	cmp	w8, #3
	b.lo	.Lrt_BB61_24
// %bb.18:
	mov	w8, #256                        // =0x100
                                        // implicit-def: $x0
	b	.Lrt_BB61_21
.Lrt_BB61_19:                              //   in Loop: Header=BB61_21 Depth=1
	mov	x0, x20
	cmp	w9, #2
	b.ls	.Lrt_BB61_23
.Lrt_BB61_20:                              //   in Loop: Header=BB61_21 Depth=1
	subs	w8, w8, #1
	b.eq	.Lrt_BB61_24
.Lrt_BB61_21:                              // =>This Inner Loop Header: Depth=1
	ldur	w9, [x20, #-4]
	lsr	w9, w9, #30
	cmp	w9, #3
	b.lo	.Lrt_BB61_19
// %bb.22:                              //   in Loop: Header=BB61_21 Depth=1
	ldur	w10, [x20, #-8]
	sub	x20, x20, x10
	cmp	w9, #2
	b.hi	.Lrt_BB61_20
.Lrt_BB61_23:
	mov	x20, x0
.Lrt_BB61_24:
	adrp	x22, _xt_threads_active
	ldr	w8, [x22, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB61_26
// %bb.25:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB61_26:
	mov	x8, x19
	ldr	x9, [x8, #-16]!
	cbz	x9, .Lrt_BB61_31
// %bb.27:
	ldr	x10, [x9]
	cmp	x10, x19
	b.ne	.Lrt_BB61_30
// %bb.28:
	ldur	x10, [x19, #-8]
	str	x10, [x9]
	cbz	x10, .Lrt_BB61_30
// %bb.29:
	stur	x9, [x10, #-16]
.Lrt_BB61_30:
	stp	xzr, xzr, [x8]
.Lrt_BB61_31:
	cbz	x20, .Lrt_BB61_37
// %bb.32:
	ldur	w8, [x20, #-8]
	mov	w10, #20302                     // =0x4f4e
	movk	w10, #22612, lsl #16
	and	w9, w8, #0xfffffffe
	cmp	w9, w10
	b.eq	.Lrt_BB61_42
// %bb.33:
	mov	w8, #20290                      // =0x4f42
	movk	w8, #22612, lsl #16
	cmp	w9, w8
	b.ne	.Lrt_BB61_37
// %bb.34:
	sub	x21, x20, #16
	cbnz	x21, .Lrt_BB61_38
.Lrt_BB61_35:
	ldr	w8, [x22, :lo12:_xt_threads_active]
	cbnz	w8, .Lrt_BB61_41
.Lrt_BB61_36:
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	ret
.Lrt_BB61_37:
	mov	x21, xzr
	cbz	x21, .Lrt_BB61_35
.Lrt_BB61_38:
	ldr	x8, [x21]
	mov	x9, x19
	str	x8, [x9, #-8]!
	stur	x21, [x9, #-8]
	cbz	x8, .Lrt_BB61_40
// %bb.39:
	stur	x9, [x8, #-16]
.Lrt_BB61_40:
	ldr	w8, [x22, :lo12:_xt_threads_active]
	str	x19, [x21]
	cbz	w8, .Lrt_BB61_36
.Lrt_BB61_41:
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB61_42:
	mov	w23, #20303                     // =0x4f4f
	movk	w23, #22612, lsl #16
	cmp	w8, w23
	b.ne	.Lrt_BB61_48
// %bb.43:
	adrp	x8, xt_wtab_cap
	ldr	x8, [x8, :lo12:xt_wtab_cap]
	cbz	x8, .Lrt_BB61_55
// %bb.44:
	lsr	x9, x20, #3
	mov	w10, #54459                     // =0xd4bb
	sub	x8, x8, #1
	movk	w10, #60762, lsl #16
	mov	w11, #1                         // =0x1
                                        // implicit-def: $x12
	eor	x9, x9, x20, lsr #20
	mul	x9, x9, x10
	eor	x10, x9, x9, lsr #11
	adrp	x9, xt_wtab
	ldr	x9, [x9, :lo12:xt_wtab]
	and	x10, x8, x10
.Lrt_BB61_45:                              // =>This Inner Loop Header: Depth=1
	add	x13, x9, x10, lsl #4
	add	x15, x10, #1
	and	x15, x15, x8
	ldr	x14, [x13]
	cmp	x14, #0
	csel	x15, x10, x15, eq
	csel	x12, xzr, x12, eq
	csel	w16, wzr, w11, eq
	cmp	x14, x20
	csel	w14, wzr, w16, eq
	csel	x10, x10, x15, eq
	csel	x12, x13, x12, eq
	tbnz	w14, #0, .Lrt_BB61_45
// %bb.46:
	cbz	x12, .Lrt_BB61_49
.Lrt_BB61_47:
	ldr	x21, [x12, #8]
	cbnz	x21, .Lrt_BB61_38
	b	.Lrt_BB61_35
.Lrt_BB61_48:
	mov	x12, xzr
	cbnz	x12, .Lrt_BB61_47
.Lrt_BB61_49:
	adrp	x24, xt_wcell_free
	ldr	x8, [x24, :lo12:xt_wcell_free]
	cbnz	x8, .Lrt_BB61_54
// %bb.50:
	mov	w0, #512                        // =0x200
	mov	w1, #8                          // =0x8
	bl	calloc
	cbz	x0, .Lrt_BB61_58
// %bb.51:
	mov	x8, xzr
.Lrt_BB61_52:                              // =>This Inner Loop Header: Depth=1
	add	x9, x0, x8
	add	x8, x8, #8
	add	x10, x9, #8
	cmp	x8, #4088
	str	x10, [x9]
	b.ne	.Lrt_BB61_52
// %bb.53:
	str	xzr, [x0, #4088]
	str	x0, [x24, :lo12:xt_wcell_free]
.Lrt_BB61_54:
	ldr	x21, [x24, :lo12:xt_wcell_free]
	mov	x0, x20
	ldr	x8, [x21]
	mov	x1, x21
	str	x8, [x24, :lo12:xt_wcell_free]
	str	xzr, [x21]
	bl	xt_wtab_put
	stur	w23, [x20, #-8]
	cbnz	x21, .Lrt_BB61_38
	b	.Lrt_BB61_35
.Lrt_BB61_55:
	mov	x12, xzr
	cbnz	x12, .Lrt_BB61_47
	b	.Lrt_BB61_49
.Lrt_BB61_56:
	and	x10, x10, #0xffffffffffff0000
	and	x11, x11, #0x7fffffff
	add	x10, x10, x9
	sub	x10, x8, x10
	udiv	x12, x10, x11
	neg	x10, x10
	madd	x10, x12, x11, x10
	add	x10, x8, x10
	cbnz	x10, .Lrt_BB61_8
	b	.Lrt_BB61_16
.Lrt_BB61_57:
	and	x10, x10, #0xffffffffffff0000
	add	x9, x10, x9
	and	x10, x11, #0x7fffffff
	sub	x9, x8, x9
	udiv	x11, x9, x10
	neg	x9, x9
	madd	x9, x11, x10, x9
	add	x8, x8, x9
	b	.Lrt_BB61_15
.Lrt_BB61_58:
	adrp	x8, :got:stderr
	adrp	x0, .Lrt_.str.22
	add	x0, x0, :lo12:.Lrt_.str.22
	ldr	x8, [x8, :got_lo12:stderr]
	mov	w1, #37                         // =0x25
	mov	w2, #1                          // =0x1
	ldr	x3, [x8]
	bl	fwrite
	bl	abort
.Lrt_func_end61:
	.size	_xtc_weak_register, .Lrt_func_end61-_xtc_weak_register
                                        // -- End function
	.globl	_xtc_weak_load                  // -- Begin function _xtc_weak_load
	.p2align	2
	.type	_xtc_weak_load,@function
_xtc_weak_load:                         // @_xtc_weak_load
// %bb.0:
	ldr	x0, [x0]
	ret
.Lrt_func_end62:
	.size	_xtc_weak_load, .Lrt_func_end62-_xtc_weak_load
                                        // -- End function
	.globl	_putc                           // -- Begin function _putc
	.p2align	2
	.type	_putc,@function
_putc:                                  // @_putc
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	strb	w0, [sp, #12]
	add	x1, sp, #12
	mov	w0, #1                          // =0x1
	mov	w2, #1                          // =0x1
	bl	write
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end63:
	.size	_putc, .Lrt_func_end63-_putc
                                        // -- End function
	.globl	_xtc_pf                         // -- Begin function _xtc_pf
	.p2align	2
	.type	_xtc_pf,@function
_xtc_pf:                                // @_xtc_pf
// %bb.0:
	sub	sp, sp, #80
	fcvt	d0, s0
	adrp	x2, .Lrt_.str.3
	add	x2, x2, :lo12:.Lrt_.str.3
	mov	x0, sp
	mov	w1, #64                         // =0x40
	stp	x30, x19, [sp, #64]             // 16-byte Folded Spill
	mov	x19, sp
	bl	snprintf
	mov	x8, xzr
.Lrt_BB64_1:                               // =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, .Lrt_BB64_1
// %bb.2:
	sub	x2, x8, #1
	mov	x1, sp
	mov	w0, #1                          // =0x1
	bl	write
	ldp	x30, x19, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #80
	ret
.Lrt_func_end64:
	.size	_xtc_pf, .Lrt_func_end64-_xtc_pf
                                        // -- End function
	.globl	_xtc_pd                         // -- Begin function _xtc_pd
	.p2align	2
	.type	_xtc_pd,@function
_xtc_pd:                                // @_xtc_pd
// %bb.0:
	sub	sp, sp, #80
	adrp	x2, .Lrt_.str.4
	add	x2, x2, :lo12:.Lrt_.str.4
	mov	x0, sp
	mov	w1, #64                         // =0x40
	stp	x30, x19, [sp, #64]             // 16-byte Folded Spill
	mov	x19, sp
	bl	snprintf
	mov	x8, xzr
.Lrt_BB65_1:                               // =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, .Lrt_BB65_1
// %bb.2:
	sub	x2, x8, #1
	mov	x1, sp
	mov	w0, #1                          // =0x1
	bl	write
	ldp	x30, x19, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #80
	ret
.Lrt_func_end65:
	.size	_xtc_pd, .Lrt_func_end65-_xtc_pd
                                        // -- End function
	.globl	_xtc_pfp                        // -- Begin function _xtc_pfp
	.p2align	2
	.type	_xtc_pfp,@function
_xtc_pfp:                               // @_xtc_pfp
// %bb.0:
	sub	sp, sp, #80
	fcvt	d0, s0
	tst	w0, #0xff
	stp	x30, x19, [sp, #64]             // 16-byte Folded Spill
	b.eq	.Lrt_BB66_7
// %bb.1:
	and	w8, w0, #0xff
	adrp	x2, .Lrt_.str.23
	add	x2, x2, :lo12:.Lrt_.str.23
	mov	x0, sp
	add	w3, w8, #1
	mov	w1, #64                         // =0x40
	mov	x19, sp
	bl	snprintf
	mov	x8, xzr
.Lrt_BB66_2:                               // =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, .Lrt_BB66_2
// %bb.3:
	cmp	x8, #1
	b.eq	.Lrt_BB66_5
// %bb.4:
	mov	x9, sp
	add	x8, x9, x8
	sturb	wzr, [x8, #-2]
.Lrt_BB66_5:
	mov	x8, xzr
	mov	x9, sp
.Lrt_BB66_6:                               // =>This Inner Loop Header: Depth=1
	ldrb	w10, [x9, x8]
	add	x8, x8, #1
	cbnz	w10, .Lrt_BB66_6
	b	.Lrt_BB66_9
.Lrt_BB66_7:
	adrp	x2, .Lrt_.str.3
	add	x2, x2, :lo12:.Lrt_.str.3
	mov	x0, sp
	mov	w1, #64                         // =0x40
	mov	x19, sp
	bl	snprintf
	mov	x8, xzr
.Lrt_BB66_8:                               // =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, .Lrt_BB66_8
.Lrt_BB66_9:
	sub	x2, x8, #1
	mov	x1, sp
	mov	w0, #1                          // =0x1
	bl	write
	ldp	x30, x19, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #80
	ret
.Lrt_func_end66:
	.size	_xtc_pfp, .Lrt_func_end66-_xtc_pfp
                                        // -- End function
	.globl	_xtc_pdp                        // -- Begin function _xtc_pdp
	.p2align	2
	.type	_xtc_pdp,@function
_xtc_pdp:                               // @_xtc_pdp
// %bb.0:
	sub	sp, sp, #80
	tst	w0, #0xff
	stp	x30, x19, [sp, #64]             // 16-byte Folded Spill
	b.eq	.Lrt_BB67_7
// %bb.1:
	and	w8, w0, #0xff
	adrp	x2, .Lrt_.str.23
	add	x2, x2, :lo12:.Lrt_.str.23
	mov	x0, sp
	add	w3, w8, #1
	mov	w1, #64                         // =0x40
	mov	x19, sp
	bl	snprintf
	mov	x8, xzr
.Lrt_BB67_2:                               // =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, .Lrt_BB67_2
// %bb.3:
	cmp	x8, #1
	b.eq	.Lrt_BB67_5
// %bb.4:
	mov	x9, sp
	add	x8, x9, x8
	sturb	wzr, [x8, #-2]
.Lrt_BB67_5:
	mov	x8, xzr
	mov	x9, sp
.Lrt_BB67_6:                               // =>This Inner Loop Header: Depth=1
	ldrb	w10, [x9, x8]
	add	x8, x8, #1
	cbnz	w10, .Lrt_BB67_6
	b	.Lrt_BB67_9
.Lrt_BB67_7:
	adrp	x2, .Lrt_.str.4
	add	x2, x2, :lo12:.Lrt_.str.4
	mov	x0, sp
	mov	w1, #64                         // =0x40
	mov	x19, sp
	bl	snprintf
	mov	x8, xzr
.Lrt_BB67_8:                               // =>This Inner Loop Header: Depth=1
	ldrb	w9, [x19, x8]
	add	x8, x8, #1
	cbnz	w9, .Lrt_BB67_8
.Lrt_BB67_9:
	sub	x2, x8, #1
	mov	x1, sp
	mov	w0, #1                          // =0x1
	bl	write
	ldp	x30, x19, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #80
	ret
.Lrt_func_end67:
	.size	_xtc_pdp, .Lrt_func_end67-_xtc_pdp
                                        // -- End function
	.globl	_xm_sqrtf                       // -- Begin function _xm_sqrtf
	.p2align	2
	.type	_xm_sqrtf,@function
_xm_sqrtf:                              // @_xm_sqrtf
// %bb.0:
	fsqrt	s0, s0
	ret
.Lrt_func_end68:
	.size	_xm_sqrtf, .Lrt_func_end68-_xm_sqrtf
                                        // -- End function
	.globl	_xm_sqrt                        // -- Begin function _xm_sqrt
	.p2align	2
	.type	_xm_sqrt,@function
_xm_sqrt:                               // @_xm_sqrt
// %bb.0:
	fsqrt	d0, d0
	ret
.Lrt_func_end69:
	.size	_xm_sqrt, .Lrt_func_end69-_xm_sqrt
                                        // -- End function
	.globl	_xm_sinf                        // -- Begin function _xm_sinf
	.p2align	2
	.type	_xm_sinf,@function
_xm_sinf:                               // @_xm_sinf
// %bb.0:
	b	sinf
.Lrt_func_end70:
	.size	_xm_sinf, .Lrt_func_end70-_xm_sinf
                                        // -- End function
	.globl	_xm_sin                         // -- Begin function _xm_sin
	.p2align	2
	.type	_xm_sin,@function
_xm_sin:                                // @_xm_sin
// %bb.0:
	b	sin
.Lrt_func_end71:
	.size	_xm_sin, .Lrt_func_end71-_xm_sin
                                        // -- End function
	.globl	_xm_cosf                        // -- Begin function _xm_cosf
	.p2align	2
	.type	_xm_cosf,@function
_xm_cosf:                               // @_xm_cosf
// %bb.0:
	b	cosf
.Lrt_func_end72:
	.size	_xm_cosf, .Lrt_func_end72-_xm_cosf
                                        // -- End function
	.globl	_xm_cos                         // -- Begin function _xm_cos
	.p2align	2
	.type	_xm_cos,@function
_xm_cos:                                // @_xm_cos
// %bb.0:
	b	cos
.Lrt_func_end73:
	.size	_xm_cos, .Lrt_func_end73-_xm_cos
                                        // -- End function
	.globl	_xm_tanf                        // -- Begin function _xm_tanf
	.p2align	2
	.type	_xm_tanf,@function
_xm_tanf:                               // @_xm_tanf
// %bb.0:
	b	tanf
.Lrt_func_end74:
	.size	_xm_tanf, .Lrt_func_end74-_xm_tanf
                                        // -- End function
	.globl	_xm_tan                         // -- Begin function _xm_tan
	.p2align	2
	.type	_xm_tan,@function
_xm_tan:                                // @_xm_tan
// %bb.0:
	b	tan
.Lrt_func_end75:
	.size	_xm_tan, .Lrt_func_end75-_xm_tan
                                        // -- End function
	.globl	_xm_atanf                       // -- Begin function _xm_atanf
	.p2align	2
	.type	_xm_atanf,@function
_xm_atanf:                              // @_xm_atanf
// %bb.0:
	b	atanf
.Lrt_func_end76:
	.size	_xm_atanf, .Lrt_func_end76-_xm_atanf
                                        // -- End function
	.globl	_xm_atan                        // -- Begin function _xm_atan
	.p2align	2
	.type	_xm_atan,@function
_xm_atan:                               // @_xm_atan
// %bb.0:
	b	atan
.Lrt_func_end77:
	.size	_xm_atan, .Lrt_func_end77-_xm_atan
                                        // -- End function
	.globl	_xm_lnf                         // -- Begin function _xm_lnf
	.p2align	2
	.type	_xm_lnf,@function
_xm_lnf:                                // @_xm_lnf
// %bb.0:
	b	logf
.Lrt_func_end78:
	.size	_xm_lnf, .Lrt_func_end78-_xm_lnf
                                        // -- End function
	.globl	_xm_ln                          // -- Begin function _xm_ln
	.p2align	2
	.type	_xm_ln,@function
_xm_ln:                                 // @_xm_ln
// %bb.0:
	b	log
.Lrt_func_end79:
	.size	_xm_ln, .Lrt_func_end79-_xm_ln
                                        // -- End function
	.globl	_xm_expf                        // -- Begin function _xm_expf
	.p2align	2
	.type	_xm_expf,@function
_xm_expf:                               // @_xm_expf
// %bb.0:
	b	expf
.Lrt_func_end80:
	.size	_xm_expf, .Lrt_func_end80-_xm_expf
                                        // -- End function
	.globl	_xm_exp                         // -- Begin function _xm_exp
	.p2align	2
	.type	_xm_exp,@function
_xm_exp:                                // @_xm_exp
// %bb.0:
	b	exp
.Lrt_func_end81:
	.size	_xm_exp, .Lrt_func_end81-_xm_exp
                                        // -- End function
	.globl	_xm_powf                        // -- Begin function _xm_powf
	.p2align	2
	.type	_xm_powf,@function
_xm_powf:                               // @_xm_powf
// %bb.0:
	b	powf
.Lrt_func_end82:
	.size	_xm_powf, .Lrt_func_end82-_xm_powf
                                        // -- End function
	.globl	_xm_pow                         // -- Begin function _xm_pow
	.p2align	2
	.type	_xm_pow,@function
_xm_pow:                                // @_xm_pow
// %bb.0:
	b	pow
.Lrt_func_end83:
	.size	_xm_pow, .Lrt_func_end83-_xm_pow
                                        // -- End function
	.globl	_xm_asinf                       // -- Begin function _xm_asinf
	.p2align	2
	.type	_xm_asinf,@function
_xm_asinf:                              // @_xm_asinf
// %bb.0:
	b	asinf
.Lrt_func_end84:
	.size	_xm_asinf, .Lrt_func_end84-_xm_asinf
                                        // -- End function
	.globl	_xm_asin                        // -- Begin function _xm_asin
	.p2align	2
	.type	_xm_asin,@function
_xm_asin:                               // @_xm_asin
// %bb.0:
	b	asin
.Lrt_func_end85:
	.size	_xm_asin, .Lrt_func_end85-_xm_asin
                                        // -- End function
	.globl	_xm_acosf                       // -- Begin function _xm_acosf
	.p2align	2
	.type	_xm_acosf,@function
_xm_acosf:                              // @_xm_acosf
// %bb.0:
	b	acosf
.Lrt_func_end86:
	.size	_xm_acosf, .Lrt_func_end86-_xm_acosf
                                        // -- End function
	.globl	_xm_acos                        // -- Begin function _xm_acos
	.p2align	2
	.type	_xm_acos,@function
_xm_acos:                               // @_xm_acos
// %bb.0:
	b	acos
.Lrt_func_end87:
	.size	_xm_acos, .Lrt_func_end87-_xm_acos
                                        // -- End function
	.globl	_xm_atan2f                      // -- Begin function _xm_atan2f
	.p2align	2
	.type	_xm_atan2f,@function
_xm_atan2f:                             // @_xm_atan2f
// %bb.0:
	b	atan2f
.Lrt_func_end88:
	.size	_xm_atan2f, .Lrt_func_end88-_xm_atan2f
                                        // -- End function
	.globl	_xm_atan2                       // -- Begin function _xm_atan2
	.p2align	2
	.type	_xm_atan2,@function
_xm_atan2:                              // @_xm_atan2
// %bb.0:
	b	atan2
.Lrt_func_end89:
	.size	_xm_atan2, .Lrt_func_end89-_xm_atan2
                                        // -- End function
	.globl	_xm_sinhf                       // -- Begin function _xm_sinhf
	.p2align	2
	.type	_xm_sinhf,@function
_xm_sinhf:                              // @_xm_sinhf
// %bb.0:
	b	sinhf
.Lrt_func_end90:
	.size	_xm_sinhf, .Lrt_func_end90-_xm_sinhf
                                        // -- End function
	.globl	_xm_sinh                        // -- Begin function _xm_sinh
	.p2align	2
	.type	_xm_sinh,@function
_xm_sinh:                               // @_xm_sinh
// %bb.0:
	b	sinh
.Lrt_func_end91:
	.size	_xm_sinh, .Lrt_func_end91-_xm_sinh
                                        // -- End function
	.globl	_xm_coshf                       // -- Begin function _xm_coshf
	.p2align	2
	.type	_xm_coshf,@function
_xm_coshf:                              // @_xm_coshf
// %bb.0:
	b	coshf
.Lrt_func_end92:
	.size	_xm_coshf, .Lrt_func_end92-_xm_coshf
                                        // -- End function
	.globl	_xm_cosh                        // -- Begin function _xm_cosh
	.p2align	2
	.type	_xm_cosh,@function
_xm_cosh:                               // @_xm_cosh
// %bb.0:
	b	cosh
.Lrt_func_end93:
	.size	_xm_cosh, .Lrt_func_end93-_xm_cosh
                                        // -- End function
	.globl	_xm_tanhf                       // -- Begin function _xm_tanhf
	.p2align	2
	.type	_xm_tanhf,@function
_xm_tanhf:                              // @_xm_tanhf
// %bb.0:
	b	tanhf
.Lrt_func_end94:
	.size	_xm_tanhf, .Lrt_func_end94-_xm_tanhf
                                        // -- End function
	.globl	_xm_tanh                        // -- Begin function _xm_tanh
	.p2align	2
	.type	_xm_tanh,@function
_xm_tanh:                               // @_xm_tanh
// %bb.0:
	b	tanh
.Lrt_func_end95:
	.size	_xm_tanh, .Lrt_func_end95-_xm_tanh
                                        // -- End function
	.globl	_xm_log10f                      // -- Begin function _xm_log10f
	.p2align	2
	.type	_xm_log10f,@function
_xm_log10f:                             // @_xm_log10f
// %bb.0:
	b	log10f
.Lrt_func_end96:
	.size	_xm_log10f, .Lrt_func_end96-_xm_log10f
                                        // -- End function
	.globl	_xm_log10                       // -- Begin function _xm_log10
	.p2align	2
	.type	_xm_log10,@function
_xm_log10:                              // @_xm_log10
// %bb.0:
	b	log10
.Lrt_func_end97:
	.size	_xm_log10, .Lrt_func_end97-_xm_log10
                                        // -- End function
	.globl	_xm_log2f                       // -- Begin function _xm_log2f
	.p2align	2
	.type	_xm_log2f,@function
_xm_log2f:                              // @_xm_log2f
// %bb.0:
	b	log2f
.Lrt_func_end98:
	.size	_xm_log2f, .Lrt_func_end98-_xm_log2f
                                        // -- End function
	.globl	_xm_log2                        // -- Begin function _xm_log2
	.p2align	2
	.type	_xm_log2,@function
_xm_log2:                               // @_xm_log2
// %bb.0:
	b	log2
.Lrt_func_end99:
	.size	_xm_log2, .Lrt_func_end99-_xm_log2
                                        // -- End function
	.globl	_xm_hypotf                      // -- Begin function _xm_hypotf
	.p2align	2
	.type	_xm_hypotf,@function
_xm_hypotf:                             // @_xm_hypotf
// %bb.0:
	b	hypotf
.Lrt_func_end100:
	.size	_xm_hypotf, .Lrt_func_end100-_xm_hypotf
                                        // -- End function
	.globl	_xm_hypot                       // -- Begin function _xm_hypot
	.p2align	2
	.type	_xm_hypot,@function
_xm_hypot:                              // @_xm_hypot
// %bb.0:
	b	hypot
.Lrt_func_end101:
	.size	_xm_hypot, .Lrt_func_end101-_xm_hypot
                                        // -- End function
	.globl	_xm_cbrtf                       // -- Begin function _xm_cbrtf
	.p2align	2
	.type	_xm_cbrtf,@function
_xm_cbrtf:                              // @_xm_cbrtf
// %bb.0:
	b	cbrtf
.Lrt_func_end102:
	.size	_xm_cbrtf, .Lrt_func_end102-_xm_cbrtf
                                        // -- End function
	.globl	_xm_cbrt                        // -- Begin function _xm_cbrt
	.p2align	2
	.type	_xm_cbrt,@function
_xm_cbrt:                               // @_xm_cbrt
// %bb.0:
	b	cbrt
.Lrt_func_end103:
	.size	_xm_cbrt, .Lrt_func_end103-_xm_cbrt
                                        // -- End function
	.globl	_xm_fmodf                       // -- Begin function _xm_fmodf
	.p2align	2
	.type	_xm_fmodf,@function
_xm_fmodf:                              // @_xm_fmodf
// %bb.0:
	b	fmodf
.Lrt_func_end104:
	.size	_xm_fmodf, .Lrt_func_end104-_xm_fmodf
                                        // -- End function
	.globl	_xm_fmod                        // -- Begin function _xm_fmod
	.p2align	2
	.type	_xm_fmod,@function
_xm_fmod:                               // @_xm_fmod
// %bb.0:
	b	fmod
.Lrt_func_end105:
	.size	_xm_fmod, .Lrt_func_end105-_xm_fmod
                                        // -- End function
	.globl	_xt_srand                       // -- Begin function _xt_srand
	.p2align	2
	.type	_xt_srand,@function
_xt_srand:                              // @_xt_srand
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	bl	srandom
	adrp	x8, xt_rand_seeded
	mov	w9, #1                          // =0x1
	strb	w9, [x8, :lo12:xt_rand_seeded]
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end106:
	.size	_xt_srand, .Lrt_func_end106-_xt_srand
                                        // -- End function
	.globl	_xt_rand_u32                    // -- Begin function _xt_rand_u32
	.p2align	2
	.type	_xt_rand_u32,@function
_xt_rand_u32:                           // @_xt_rand_u32
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x19, xt_rand_seeded
	ldrb	w8, [x19, :lo12:xt_rand_seeded]
	tbnz	w8, #0, .Lrt_BB107_2
// %bb.1:
	mov	w0, #1                          // =0x1
	mov	w20, #1                         // =0x1
	bl	srandom
	strb	w20, [x19, :lo12:xt_rand_seeded]
.Lrt_BB107_2:
	bl	random
	mov	x19, x0
	bl	random
	eor	w0, w0, w19, lsl #16
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end107:
	.size	_xt_rand_u32, .Lrt_func_end107-_xt_rand_u32
                                        // -- End function
	.globl	_xt_rand_f                      // -- Begin function _xt_rand_f
	.p2align	2
	.type	_xt_rand_f,@function
_xt_rand_f:                             // @_xt_rand_f
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x19, xt_rand_seeded
	ldrb	w8, [x19, :lo12:xt_rand_seeded]
	tbnz	w8, #0, .Lrt_BB108_2
// %bb.1:
	mov	w0, #1                          // =0x1
	mov	w20, #1                         // =0x1
	bl	srandom
	strb	w20, [x19, :lo12:xt_rand_seeded]
.Lrt_BB108_2:
	bl	random
	scvtf	s0, x0, #31
	fmov	s1, #0.50000000
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	fmadd	s0, s0, s1, s1
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end108:
	.size	_xt_rand_f, .Lrt_func_end108-_xt_rand_f
                                        // -- End function
	.globl	_xt_rand_d                      // -- Begin function _xt_rand_d
	.p2align	2
	.type	_xt_rand_d,@function
_xt_rand_d:                             // @_xt_rand_d
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x19, xt_rand_seeded
	ldrb	w8, [x19, :lo12:xt_rand_seeded]
	tbnz	w8, #0, .Lrt_BB109_2
// %bb.1:
	mov	w0, #1                          // =0x1
	mov	w20, #1                         // =0x1
	bl	srandom
	strb	w20, [x19, :lo12:xt_rand_seeded]
.Lrt_BB109_2:
	bl	random
	scvtf	d0, x0, #31
	fmov	d1, #0.50000000
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	fmadd	d0, d0, d1, d1
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end109:
	.size	_xt_rand_d, .Lrt_func_end109-_xt_rand_d
                                        // -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          // -- Begin function _xt_clk_reset
.Lrt_CPI110_0:
	.xword	0x3e112e0be826d695              // double 1.0000000000000001E-9
	.text
	.globl	_xt_clk_reset
	.p2align	2
	.type	_xt_clk_reset,@function
_xt_clk_reset:                          // @_xt_clk_reset
// %bb.0:
	sub	sp, sp, #32
	mov	x1, sp
	mov	w0, #1                          // =0x1
	str	x30, [sp, #16]                  // 8-byte Folded Spill
	bl	clock_gettime
	ldp	d0, d1, [sp]
	adrp	x8, .Lrt_CPI110_0
	ldr	d2, [x8, :lo12:.Lrt_CPI110_0]
	adrp	x8, xt_clk_origin
	ldr	x30, [sp, #16]                  // 8-byte Folded Reload
	scvtf	d0, d0
	scvtf	d1, d1
	fmadd	d0, d1, d2, d0
	str	d0, [x8, :lo12:xt_clk_origin]
	add	sp, sp, #32
	ret
.Lrt_func_end110:
	.size	_xt_clk_reset, .Lrt_func_end110-_xt_clk_reset
                                        // -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          // -- Begin function _xt_clk_ticks
.Lrt_CPI111_0:
	.xword	0x3e112e0be826d695              // double 1.0000000000000001E-9
	.text
	.globl	_xt_clk_ticks
	.p2align	2
	.type	_xt_clk_ticks,@function
_xt_clk_ticks:                          // @_xt_clk_ticks
// %bb.0:
	sub	sp, sp, #32
	mov	x1, sp
	mov	w0, #1                          // =0x1
	str	x30, [sp, #16]                  // 8-byte Folded Spill
	bl	clock_gettime
	ldp	d0, d1, [sp]
	adrp	x8, .Lrt_CPI111_0
	ldr	d2, [x8, :lo12:.Lrt_CPI111_0]
	adrp	x8, xt_clk_origin
	ldr	x30, [sp, #16]                  // 8-byte Folded Reload
	scvtf	d0, d0
	scvtf	d1, d1
	fmadd	d0, d1, d2, d0
	ldr	d1, [x8, :lo12:xt_clk_origin]
	mov	x8, #145685290680320            // =0x848000000000
	movk	x8, #16686, lsl #48
	fsub	d0, d0, d1
	fmov	d1, x8
	fmul	d0, d0, d1
	fcvtzu	w0, d0
	add	sp, sp, #32
	ret
.Lrt_func_end111:
	.size	_xt_clk_ticks, .Lrt_func_end111-_xt_clk_ticks
                                        // -- End function
	.globl	_xt_clk_delay                   // -- Begin function _xt_clk_delay
	.p2align	2
	.type	_xt_clk_delay,@function
_xt_clk_delay:                          // @_xt_clk_delay
// %bb.0:
	ucvtf	d0, w0
	mov	x8, #4633641066610819072        // =0x404e000000000000
	fmov	d1, x8
	mov	x8, #225833675390976            // =0xcd6500000000
	movk	x8, #16845, lsl #48
	fmov	d2, x8
	fdiv	d0, d0, d1
	fcvtzs	d1, d0
	fcvtzs	x8, d0
	scvtf	d1, d1
	fsub	d1, d0, d1
	fmul	d1, d1, d2
	fcvtzs	x9, d1
	str	x8, [sp, #-32]!
	mov	x0, sp
	mov	x1, xzr
	stp	x9, x30, [sp, #8]               // 8-byte Folded Spill
	bl	nanosleep
	ldr	x30, [sp, #16]                  // 8-byte Folded Reload
	add	sp, sp, #32
	ret
.Lrt_func_end112:
	.size	_xt_clk_delay, .Lrt_func_end112-_xt_clk_delay
                                        // -- End function
	.globl	_xtc_bank                       // -- Begin function _xtc_bank
	.p2align	2
	.type	_xtc_bank,@function
_xtc_bank:                              // @_xtc_bank
// %bb.0:
                                        // kill: def $w0 killed $w0 def $x0
	and	w8, w0, #0xff
                                        // kill: def $w1 killed $w1 def $x1
	cmp	w8, #1
	b.ls	.Lrt_BB113_2
// %bb.1:
	mov	x0, xzr
	ret
.Lrt_BB113_2:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	and	x8, x0, #0xff
	adrp	x9, _xtc_bank_regions
	add	x9, x9, :lo12:_xtc_bank_regions
	add	x8, x9, x8, lsl #11
	add	x19, x8, w1, uxtb #3
	ldr	x8, [x19]
	cbnz	x8, .Lrt_BB113_4
// %bb.3:
	mov	w0, #1                          // =0x1
	mov	w1, #12288                      // =0x3000
	bl	calloc
	str	x0, [x19]
.Lrt_BB113_4:
	ldr	x0, [x19]
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	ret
.Lrt_func_end113:
	.size	_xtc_bank, .Lrt_func_end113-_xtc_bank
                                        // -- End function
	.globl	_xt_file_open                   // -- Begin function _xt_file_open
	.p2align	2
	.type	_xt_file_open,@function
_xt_file_open:                          // @_xt_file_open
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	bl	fopen
	cbz	x0, .Lrt_BB114_15
// %bb.1:
	adrp	x9, xt_files
	add	x9, x9, :lo12:xt_files
.Lrt_BB114_2:                              // =>This Inner Loop Header: Depth=1
	ldaxr	x8, [x9]
	cbnz	x8, .Lrt_BB114_5
// %bb.3:                               //   in Loop: Header=BB114_2 Depth=1
	stlxr	w8, x0, [x9]
	cbnz	w8, .Lrt_BB114_2
// %bb.4:
	mov	w9, wzr
	cbnz	w9, .Lrt_BB114_14
	b	.Lrt_BB114_16
.Lrt_BB114_5:
	mov	w8, wzr
	mov	x10, xzr
	clrex
	b	.Lrt_BB114_8
.Lrt_BB114_6:                              //   in Loop: Header=BB114_8 Depth=1
	mov	w12, wzr
	clrex
.Lrt_BB114_7:                              //   in Loop: Header=BB114_8 Depth=1
	cmp	w12, #0
	csel	w8, w10, w8, ne
	cbnz	w12, .Lrt_BB114_13
.Lrt_BB114_8:                              // =>This Loop Header: Depth=1
                                        //     Child Loop BB114_10 Depth 2
	mov	x11, x10
	add	x10, x10, #1
	cmp	x10, #8
	b.eq	.Lrt_BB114_13
// %bb.9:                               //   in Loop: Header=BB114_8 Depth=1
	add	x12, x9, x10, lsl #3
.Lrt_BB114_10:                             //   Parent Loop BB114_8 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldaxr	x13, [x12]
	cbnz	x13, .Lrt_BB114_6
// %bb.11:                              //   in Loop: Header=BB114_10 Depth=2
	stlxr	w13, x0, [x12]
	cbnz	w13, .Lrt_BB114_10
// %bb.12:                              //   in Loop: Header=BB114_8 Depth=1
	mov	w12, #1                         // =0x1
	b	.Lrt_BB114_7
.Lrt_BB114_13:
	cmp	x11, #6
	cset	w9, hi
	cbz	w9, .Lrt_BB114_16
.Lrt_BB114_14:
	bl	fclose
.Lrt_BB114_15:
	mov	w8, #-1                         // =0xffffffff
.Lrt_BB114_16:
	mov	w0, w8
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end114:
	.size	_xt_file_open, .Lrt_func_end114-_xt_file_open
                                        // -- End function
	.globl	_xt_file_read                   // -- Begin function _xt_file_read
	.p2align	2
	.type	_xt_file_read,@function
_xt_file_read:                          // @_xt_file_read
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	cmp	w0, #7
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	b.ls	.Lrt_BB115_2
// %bb.1:
	mov	x19, xzr
	cbnz	x19, .Lrt_BB115_3
	b	.Lrt_BB115_5
.Lrt_BB115_2:
	adrp	x8, xt_files
	add	x8, x8, :lo12:xt_files
	add	x8, x8, w0, uxtw #3
	ldar	x19, [x8]
	cbz	x19, .Lrt_BB115_5
.Lrt_BB115_3:
	mov	w2, w2
	mov	x0, x1
	mov	w1, #1                          // =0x1
	mov	x3, x19
	bl	fread
	mov	x20, x0
	cbnz	x0, .Lrt_BB115_6
// %bb.4:
	mov	x0, x19
	bl	ferror
	cbz	w0, .Lrt_BB115_6
.Lrt_BB115_5:
	mov	w20, #-1                        // =0xffffffff
.Lrt_BB115_6:
	mov	w0, w20
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end115:
	.size	_xt_file_read, .Lrt_func_end115-_xt_file_read
                                        // -- End function
	.globl	_xt_file_write                  // -- Begin function _xt_file_write
	.p2align	2
	.type	_xt_file_write,@function
_xt_file_write:                         // @_xt_file_write
// %bb.0:
	cmp	w0, #7
	b.ls	.Lrt_BB116_3
// %bb.1:
	mov	x3, xzr
	cbz	x3, .Lrt_BB116_4
.Lrt_BB116_2:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	mov	w2, w2
	mov	x0, x1
	mov	w1, #1                          // =0x1
	bl	fwrite
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
                                        // kill: def $w0 killed $w0 killed $x0
	ret
.Lrt_BB116_3:
	adrp	x8, xt_files
	add	x8, x8, :lo12:xt_files
	add	x8, x8, w0, uxtw #3
	ldar	x3, [x8]
	cbnz	x3, .Lrt_BB116_2
.Lrt_BB116_4:
	mov	w0, #-1                         // =0xffffffff
                                        // kill: def $w0 killed $w0 killed $x0
	ret
.Lrt_func_end116:
	.size	_xt_file_write, .Lrt_func_end116-_xt_file_write
                                        // -- End function
	.globl	_xt_file_close                  // -- Begin function _xt_file_close
	.p2align	2
	.type	_xt_file_close,@function
_xt_file_close:                         // @_xt_file_close
// %bb.0:
	cmp	w0, #7
	b.hi	.Lrt_BB117_5
// %bb.1:
	adrp	x8, xt_files
	add	x8, x8, :lo12:xt_files
	add	x8, x8, w0, uxtw #3
.Lrt_BB117_2:                              // =>This Inner Loop Header: Depth=1
	ldaxr	x0, [x8]
	stlxr	w9, xzr, [x8]
	cbnz	w9, .Lrt_BB117_2
// %bb.3:
	cbz	x0, .Lrt_BB117_5
// %bb.4:
	b	fclose
.Lrt_BB117_5:
	ret
.Lrt_func_end117:
	.size	_xt_file_close, .Lrt_func_end117-_xt_file_close
                                        // -- End function
	.globl	_xt_file_size                   // -- Begin function _xt_file_size
	.p2align	2
	.type	_xt_file_size,@function
_xt_file_size:                          // @_xt_file_size
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	adrp	x1, .Lrt_.str.5
	add	x1, x1, :lo12:.Lrt_.str.5
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	bl	fopen
	cbz	x0, .Lrt_BB118_3
// %bb.1:
	mov	x1, xzr
	mov	w2, #2                          // =0x2
	mov	x19, x0
	bl	fseek
	cbz	w0, .Lrt_BB118_4
// %bb.2:
	mov	x0, x19
	bl	fclose
.Lrt_BB118_3:
	mov	w0, #-1                         // =0xffffffff
	b	.Lrt_BB118_5
.Lrt_BB118_4:
	mov	x0, x19
	bl	ftell
	mov	x20, x0
	mov	x0, x19
	bl	fclose
	cmp	x20, #0
	csinv	w0, w20, wzr, ge
.Lrt_BB118_5:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end118:
	.size	_xt_file_size, .Lrt_func_end118-_xt_file_size
                                        // -- End function
	.globl	_xt_file_exists                 // -- Begin function _xt_file_exists
	.p2align	2
	.type	_xt_file_exists,@function
_xt_file_exists:                        // @_xt_file_exists
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	adrp	x1, .Lrt_.str.5
	add	x1, x1, :lo12:.Lrt_.str.5
	bl	fopen
	cbz	x0, .Lrt_BB119_2
// %bb.1:
	bl	fclose
	mov	w0, #1                          // =0x1
.Lrt_BB119_2:
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end119:
	.size	_xt_file_exists, .Lrt_func_end119-_xt_file_exists
                                        // -- End function
	.globl	_xt_getenv                      // -- Begin function _xt_getenv
	.p2align	2
	.type	_xt_getenv,@function
_xt_getenv:                             // @_xt_getenv
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	bl	getenv
	cmp	x0, #0
	adrp	x8, .Lrt_.str.6
	add	x8, x8, :lo12:.Lrt_.str.6
	csel	x0, x8, x0, eq
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end120:
	.size	_xt_getenv, .Lrt_func_end120-_xt_getenv
                                        // -- End function
	.globl	_xt_mkdir                       // -- Begin function _xt_mkdir
	.p2align	2
	.type	_xt_mkdir,@function
_xt_mkdir:                              // @_xt_mkdir
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	mov	w1, #448                        // =0x1c0
	bl	mkdir
	cbz	w0, .Lrt_BB121_2
// %bb.1:
	bl	__errno
	ldr	w8, [x0]
	cmp	w8, #17
	cset	w0, eq
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_BB121_2:
	mov	w0, #1                          // =0x1
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end121:
	.size	_xt_mkdir, .Lrt_func_end121-_xt_mkdir
                                        // -- End function
	.globl	_xt_file_chmod_exec             // -- Begin function _xt_file_chmod_exec
	.p2align	2
	.type	_xt_file_chmod_exec,@function
_xt_file_chmod_exec:                    // @_xt_file_chmod_exec
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	mov	w1, #493                        // =0x1ed
	bl	chmod
	cmp	w0, #0
	cset	w0, eq
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end122:
	.size	_xt_file_chmod_exec, .Lrt_func_end122-_xt_file_chmod_exec
                                        // -- End function
	.globl	_xt_stack_guard_init            // -- Begin function _xt_stack_guard_init
	.p2align	2
	.type	_xt_stack_guard_init,@function
_xt_stack_guard_init:                   // @_xt_stack_guard_init
// %bb.0:
	stp	x30, xzr, [sp, #-16]!           // 8-byte Folded Spill
	add	x0, sp, #8
	mov	w1, #8                          // =0x8
	bl	arc4random_buf
	ldr	x8, [sp, #8]
	mov	x9, #1392508928                 // =0x53000000
	movk	x9, #17227, lsl #32
	ands	x8, x8, #0xffffffffffffff00
	movk	x9, #22612, lsl #48
	csel	x8, x9, x8, eq
	adrp	x9, __xt_stack_guard
	str	x8, [x9, :lo12:__xt_stack_guard]
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end123:
	.size	_xt_stack_guard_init, .Lrt_func_end123-_xt_stack_guard_init
                                        // -- End function
	.globl	__xt_stack_fail                 // -- Begin function __xt_stack_fail
	.p2align	2
	.type	__xt_stack_fail,@function
__xt_stack_fail:                        // @__xt_stack_fail
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	adrp	x8, :got:stderr
	adrp	x0, .Lrt_.str.7
	add	x0, x0, :lo12:.Lrt_.str.7
	ldr	x8, [x8, :got_lo12:stderr]
	mov	w1, #70                         // =0x46
	mov	w2, #1                          // =0x1
	ldr	x3, [x8]
	bl	fwrite
	bl	abort
.Lrt_func_end124:
	.size	__xt_stack_fail, .Lrt_func_end124-__xt_stack_fail
                                        // -- End function
	.globl	_xt_set_args                    // -- Begin function _xt_set_args
	.p2align	2
	.type	_xt_set_args,@function
_xt_set_args:                           // @_xt_set_args
// %bb.0:
	adrp	x8, xt_argc_v
	adrp	x9, xt_argv_v
	str	w0, [x8, :lo12:xt_argc_v]
	str	x1, [x9, :lo12:xt_argv_v]
	ret
.Lrt_func_end125:
	.size	_xt_set_args, .Lrt_func_end125-_xt_set_args
                                        // -- End function
	.globl	_xt_argc                        // -- Begin function _xt_argc
	.p2align	2
	.type	_xt_argc,@function
_xt_argc:                               // @_xt_argc
// %bb.0:
	adrp	x8, xt_argc_v
	ldr	w0, [x8, :lo12:xt_argc_v]
	ret
.Lrt_func_end126:
	.size	_xt_argc, .Lrt_func_end126-_xt_argc
                                        // -- End function
	.globl	_xt_argv                        // -- Begin function _xt_argv
	.p2align	2
	.type	_xt_argv,@function
_xt_argv:                               // @_xt_argv
// %bb.0:
	tbnz	w0, #31, .Lrt_BB127_4
// %bb.1:
	adrp	x9, xt_argc_v
	mov	w8, w0
	ldr	w9, [x9, :lo12:xt_argc_v]
	cmp	w9, w0
	adrp	x0, .Lrt_.str.6
	add	x0, x0, :lo12:.Lrt_.str.6
	b.le	.Lrt_BB127_5
// %bb.2:
	adrp	x9, xt_argv_v
	ldr	x9, [x9, :lo12:xt_argv_v]
	cbz	x9, .Lrt_BB127_5
// %bb.3:
	ldr	x0, [x9, w8, uxtw #3]
	ret
.Lrt_BB127_4:
	adrp	x0, .Lrt_.str.6
	add	x0, x0, :lo12:.Lrt_.str.6
.Lrt_BB127_5:
	ret
.Lrt_func_end127:
	.size	_xt_argv, .Lrt_func_end127-_xt_argv
                                        // -- End function
	.globl	_xtc_on_exit_drain              // -- Begin function _xtc_on_exit_drain
	.p2align	2
	.type	_xtc_on_exit_drain,@function
_xtc_on_exit_drain:                     // @_xtc_on_exit_drain
// %bb.0:
	adrp	x8, xt_exit_drain_recv
	adrp	x9, xt_exit_drain_code
	str	x1, [x8, :lo12:xt_exit_drain_recv]
	str	x0, [x9, :lo12:xt_exit_drain_code]
	ret
.Lrt_func_end128:
	.size	_xtc_on_exit_drain, .Lrt_func_end128-_xtc_on_exit_drain
                                        // -- End function
	.globl	_xt_exit                        // -- Begin function _xt_exit
	.p2align	2
	.type	_xt_exit,@function
_xt_exit:                               // @_xt_exit
// %bb.0:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	w19, w0
	bl	xt_exit_drain
	mov	x0, xzr
	bl	fflush
	mov	w0, w19
	bl	_exit
.Lrt_func_end129:
	.size	_xt_exit, .Lrt_func_end129-_xt_exit
                                        // -- End function
	.p2align	2                               // -- Begin function xt_exit_drain
	.type	xt_exit_drain,@function
xt_exit_drain:                          // @xt_exit_drain
// %bb.0:
	adrp	x8, xt_exit_drain_code
	ldr	x1, [x8, :lo12:xt_exit_drain_code]
	cbz	x1, .Lrt_BB130_2
// %bb.1:
	adrp	x9, xt_exit_drain_recv
	str	xzr, [x8, :lo12:xt_exit_drain_code]
	ldr	x0, [x9, :lo12:xt_exit_drain_recv]
	br	x1
.Lrt_BB130_2:
	ret
.Lrt_func_end130:
	.size	xt_exit_drain, .Lrt_func_end130-xt_exit_drain
                                        // -- End function
	.globl	_xtc_warm_busy                  // -- Begin function _xtc_warm_busy
	.p2align	2
	.type	_xtc_warm_busy,@function
_xtc_warm_busy:                         // @_xtc_warm_busy
// %bb.0:
	adrp	x8, xt_warm_busy
	add	x8, x8, :lo12:xt_warm_busy
	stlr	w0, [x8]
	ret
.Lrt_func_end131:
	.size	_xtc_warm_busy, .Lrt_func_end131-_xtc_warm_busy
                                        // -- End function
	.globl	_xtc_exit_wait                  // -- Begin function _xtc_exit_wait
	.p2align	2
	.type	_xtc_exit_wait,@function
_xtc_exit_wait:                         // @_xtc_exit_wait
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	adrp	x9, xt_exit_drain_code
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	ldr	x8, [x9, :lo12:xt_exit_drain_code]
	cbz	x8, .Lrt_BB132_2
// %bb.1:
	adrp	x10, xt_exit_drain_recv
	str	xzr, [x9, :lo12:xt_exit_drain_code]
	ldr	x0, [x10, :lo12:xt_exit_drain_recv]
	blr	x8
.Lrt_BB132_2:
	mov	w19, #5000                      // =0x1388
	adrp	x20, xt_warm_busy
	add	x20, x20, :lo12:xt_warm_busy
.Lrt_BB132_3:                              // =>This Inner Loop Header: Depth=1
	ldar	w8, [x20]
	cbz	w8, .Lrt_BB132_5
// %bb.4:                               //   in Loop: Header=BB132_3 Depth=1
	mov	w0, #1000                       // =0x3e8
	bl	usleep
	subs	w19, w19, #1
	b.ne	.Lrt_BB132_3
.Lrt_BB132_5:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end132:
	.size	_xtc_exit_wait, .Lrt_func_end132-_xtc_exit_wait
                                        // -- End function
	.globl	_xt_file_exists_exact           // -- Begin function _xt_file_exists_exact
	.p2align	2
	.type	_xt_file_exists_exact,@function
_xt_file_exists_exact:                  // @_xt_file_exists_exact
// %bb.0:
	str	x29, [sp, #-64]!                // 8-byte Folded Spill
	stp	x30, x23, [sp, #16]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	sub	sp, sp, #1024
	mov	w1, #47                         // =0x2f
	mov	x20, x0
	bl	strrchr
	cmp	x0, #0
	csinc	x19, x20, x0, eq
	cbz	x0, .Lrt_BB133_4
// %bb.1:
	sub	x21, x0, x20
	cmp	x21, #1023
	b.hi	.Lrt_BB133_11
// %bb.2:
	mov	x22, x0
	mov	x0, sp
	mov	x1, x20
	mov	x2, x21
	mov	x23, sp
	bl	memcpy
	cmp	x22, x20
	strb	wzr, [x23, x21]
	b.ne	.Lrt_BB133_6
// %bb.3:
	mov	w8, #47                         // =0x2f
	b	.Lrt_BB133_5
.Lrt_BB133_4:
	mov	w8, #46                         // =0x2e
.Lrt_BB133_5:
	strb	w8, [sp]
	strb	wzr, [sp, #1]
.Lrt_BB133_6:
	mov	x0, sp
	bl	opendir
	cbz	x0, .Lrt_BB133_11
// %bb.7:
	mov	x20, x0
.Lrt_BB133_8:                              // =>This Inner Loop Header: Depth=1
	mov	x0, x20
	bl	readdir
	cbz	x0, .Lrt_BB133_12
// %bb.9:                               //   in Loop: Header=BB133_8 Depth=1
	add	x0, x0, #19
	mov	x1, x19
	bl	strcmp
	cbnz	w0, .Lrt_BB133_8
// %bb.10:
	mov	w19, #1                         // =0x1
	b	.Lrt_BB133_13
.Lrt_BB133_11:
	mov	w19, wzr
	b	.Lrt_BB133_14
.Lrt_BB133_12:
	mov	w19, wzr
.Lrt_BB133_13:
	mov	x0, x20
	bl	closedir
.Lrt_BB133_14:
	mov	w0, w19
	add	sp, sp, #1024
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x29, [sp], #64                  // 8-byte Folded Reload
	ret
.Lrt_func_end133:
	.size	_xt_file_exists_exact, .Lrt_func_end133-_xt_file_exists_exact
                                        // -- End function
	.globl	_xt_threads_multi               // -- Begin function _xt_threads_multi
	.p2align	2
	.type	_xt_threads_multi,@function
_xt_threads_multi:                      // @_xt_threads_multi
// %bb.0:
	adrp	x8, _xt_threads_active
	ldr	w0, [x8, :lo12:_xt_threads_active]
	ret
.Lrt_func_end134:
	.size	_xt_threads_multi, .Lrt_func_end134-_xt_threads_multi
                                        // -- End function
	.globl	_xt_thread_create               // -- Begin function _xt_thread_create
	.p2align	2
	.type	_xt_thread_create,@function
_xt_thread_create:                      // @_xt_thread_create
// %bb.0:
	cbz	x0, .Lrt_BB135_11
// %bb.1:
	stp	x30, x21, [sp, #-32]!           // 16-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	adrp	x19, _xt_threads_active
	mov	x20, x0
	ldr	w8, [x19, :lo12:_xt_threads_active]
	mov	x21, x1
	cbnz	w8, .Lrt_BB135_3
// %bb.2:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	mov	x1, xzr
	bl	pthread_mutex_init
	mov	w8, #1                          // =0x1
	str	w8, [x19, :lo12:_xt_threads_active]
.Lrt_BB135_3:
	mov	w0, #16                         // =0x10
	bl	malloc
	cbz	x0, .Lrt_BB135_10
// %bb.4:
	mov	x19, x0
	stp	x20, x21, [x0]
	mov	w0, #8                          // =0x8
	bl	malloc
	cbz	x0, .Lrt_BB135_7
// %bb.5:
	adrp	x2, xt_thread_entry
	add	x2, x2, :lo12:xt_thread_entry
	mov	x1, xzr
	mov	x3, x19
	mov	x20, x0
	bl	pthread_create
	cbz	w0, .Lrt_BB135_9
// %bb.6:
	mov	x0, x19
	bl	free
	mov	x0, x20
	b	.Lrt_BB135_8
.Lrt_BB135_7:
	mov	x0, x19
.Lrt_BB135_8:
	bl	free
	mov	x0, xzr
	b	.Lrt_BB135_10
.Lrt_BB135_9:
	mov	x0, x20
.Lrt_BB135_10:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x21, [sp], #32             // 16-byte Folded Reload
.Lrt_BB135_11:
	ret
.Lrt_func_end135:
	.size	_xt_thread_create, .Lrt_func_end135-_xt_thread_create
                                        // -- End function
	.p2align	2                               // -- Begin function xt_thread_entry
	.type	xt_thread_entry,@function
xt_thread_entry:                        // @xt_thread_entry
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	ldp	x20, x19, [x0]
	bl	free
	cbz	x20, .Lrt_BB136_2
// %bb.1:
	mov	x0, x19
	blr	x20
.Lrt_BB136_2:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	mov	x0, xzr
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end136:
	.size	xt_thread_entry, .Lrt_func_end136-xt_thread_entry
                                        // -- End function
	.globl	_xt_thread_join                 // -- Begin function _xt_thread_join
	.p2align	2
	.type	_xt_thread_join,@function
_xt_thread_join:                        // @_xt_thread_join
// %bb.0:
	cbz	x0, .Lrt_BB137_2
// %bb.1:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	ldr	x8, [x0]
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	add	x1, sp, #8
	mov	x19, x0
	str	xzr, [sp, #8]
	mov	x0, x8
	bl	pthread_join
	mov	w20, w0
	mov	x0, x19
	bl	free
	cmp	w20, #0
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	csetm	w0, ne
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_BB137_2:
	mov	w0, #-1                         // =0xffffffff
	ret
.Lrt_func_end137:
	.size	_xt_thread_join, .Lrt_func_end137-_xt_thread_join
                                        // -- End function
	.globl	_xt_thread_detach               // -- Begin function _xt_thread_detach
	.p2align	2
	.type	_xt_thread_detach,@function
_xt_thread_detach:                      // @_xt_thread_detach
// %bb.0:
	cbz	x0, .Lrt_BB138_2
// %bb.1:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	ldr	x8, [x0]
	mov	x19, x0
	mov	x0, x8
	bl	pthread_detach
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	b	free
.Lrt_BB138_2:
	ret
.Lrt_func_end138:
	.size	_xt_thread_detach, .Lrt_func_end138-_xt_thread_detach
                                        // -- End function
	.globl	_xt_thread_yield                // -- Begin function _xt_thread_yield
	.p2align	2
	.type	_xt_thread_yield,@function
_xt_thread_yield:                       // @_xt_thread_yield
// %bb.0:
	b	sched_yield
.Lrt_func_end139:
	.size	_xt_thread_yield, .Lrt_func_end139-_xt_thread_yield
                                        // -- End function
	.globl	_xt_thread_sleep_ms             // -- Begin function _xt_thread_sleep_ms
	.p2align	2
	.type	_xt_thread_sleep_ms,@function
_xt_thread_sleep_ms:                    // @_xt_thread_sleep_ms
// %bb.0:
	mov	w8, #19923                      // =0x4dd3
	mov	w9, #1000                       // =0x3e8
	mov	w10, #16960                     // =0x4240
	movk	w8, #4194, lsl #16
	movk	w10, #15, lsl #16
	umull	x8, w0, w8
	lsr	x8, x8, #38
	msub	w9, w8, w9, w0
	mul	w9, w9, w10
	str	x8, [sp, #-32]!
	mov	x0, sp
	mov	x1, xzr
	stp	x9, x30, [sp, #8]               // 8-byte Folded Spill
	bl	nanosleep
	ldr	x30, [sp, #16]                  // 8-byte Folded Reload
	add	sp, sp, #32
	ret
.Lrt_func_end140:
	.size	_xt_thread_sleep_ms, .Lrt_func_end140-_xt_thread_sleep_ms
                                        // -- End function
	.globl	_xt_thread_self_id              // -- Begin function _xt_thread_self_id
	.p2align	2
	.type	_xt_thread_self_id,@function
_xt_thread_self_id:                     // @_xt_thread_self_id
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	bl	pthread_self
	lsr	x8, x0, #4
	lsr	x9, x0, #32
	eor	w0, w8, w9
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end141:
	.size	_xt_thread_self_id, .Lrt_func_end141-_xt_thread_self_id
                                        // -- End function
	.globl	_xt_thread_cpu_count            // -- Begin function _xt_thread_cpu_count
	.p2align	2
	.type	_xt_thread_cpu_count,@function
_xt_thread_cpu_count:                   // @_xt_thread_cpu_count
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	mov	w0, #97                         // =0x61
	bl	sysconf
	cmp	x0, #0
	csinc	w0, w0, wzr, gt
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end142:
	.size	_xt_thread_cpu_count, .Lrt_func_end142-_xt_thread_cpu_count
                                        // -- End function
	.globl	_xt_mutex_new                   // -- Begin function _xt_mutex_new
	.p2align	2
	.type	_xt_mutex_new,@function
_xt_mutex_new:                          // @_xt_mutex_new
// %bb.0:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	w0, #40                         // =0x28
	bl	malloc
	cbz	x0, .Lrt_BB143_3
// %bb.1:
	mov	x1, xzr
	mov	x19, x0
	bl	pthread_mutex_init
	cbz	w0, .Lrt_BB143_4
// %bb.2:
	mov	x0, x19
	bl	free
	mov	x0, xzr
.Lrt_BB143_3:
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	ret
.Lrt_BB143_4:
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	ret
.Lrt_func_end143:
	.size	_xt_mutex_new, .Lrt_func_end143-_xt_mutex_new
                                        // -- End function
	.globl	_xt_mutex_free                  // -- Begin function _xt_mutex_free
	.p2align	2
	.type	_xt_mutex_free,@function
_xt_mutex_free:                         // @_xt_mutex_free
// %bb.0:
	cbz	x0, .Lrt_BB144_2
// %bb.1:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	x19, x0
	bl	pthread_mutex_destroy
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	b	free
.Lrt_BB144_2:
	ret
.Lrt_func_end144:
	.size	_xt_mutex_free, .Lrt_func_end144-_xt_mutex_free
                                        // -- End function
	.globl	_xt_mutex_lock                  // -- Begin function _xt_mutex_lock
	.p2align	2
	.type	_xt_mutex_lock,@function
_xt_mutex_lock:                         // @_xt_mutex_lock
// %bb.0:
	cbz	x0, .Lrt_BB145_2
// %bb.1:
	b	pthread_mutex_lock
.Lrt_BB145_2:
	ret
.Lrt_func_end145:
	.size	_xt_mutex_lock, .Lrt_func_end145-_xt_mutex_lock
                                        // -- End function
	.globl	_xt_mutex_unlock                // -- Begin function _xt_mutex_unlock
	.p2align	2
	.type	_xt_mutex_unlock,@function
_xt_mutex_unlock:                       // @_xt_mutex_unlock
// %bb.0:
	cbz	x0, .Lrt_BB146_2
// %bb.1:
	b	pthread_mutex_unlock
.Lrt_BB146_2:
	ret
.Lrt_func_end146:
	.size	_xt_mutex_unlock, .Lrt_func_end146-_xt_mutex_unlock
                                        // -- End function
	.globl	_xt_mutex_trylock               // -- Begin function _xt_mutex_trylock
	.p2align	2
	.type	_xt_mutex_trylock,@function
_xt_mutex_trylock:                      // @_xt_mutex_trylock
// %bb.0:
	cbz	x0, .Lrt_BB147_2
// %bb.1:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	bl	pthread_mutex_trylock
	cmp	w0, #0
	cset	w0, eq
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
.Lrt_BB147_2:
	ret
.Lrt_func_end147:
	.size	_xt_mutex_trylock, .Lrt_func_end147-_xt_mutex_trylock
                                        // -- End function
	.globl	_xt_cond_new                    // -- Begin function _xt_cond_new
	.p2align	2
	.type	_xt_cond_new,@function
_xt_cond_new:                           // @_xt_cond_new
// %bb.0:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	w0, #48                         // =0x30
	bl	malloc
	cbz	x0, .Lrt_BB148_3
// %bb.1:
	mov	x1, xzr
	mov	x19, x0
	bl	pthread_cond_init
	cbz	w0, .Lrt_BB148_4
// %bb.2:
	mov	x0, x19
	bl	free
	mov	x0, xzr
.Lrt_BB148_3:
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	ret
.Lrt_BB148_4:
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	ret
.Lrt_func_end148:
	.size	_xt_cond_new, .Lrt_func_end148-_xt_cond_new
                                        // -- End function
	.globl	_xt_cond_free                   // -- Begin function _xt_cond_free
	.p2align	2
	.type	_xt_cond_free,@function
_xt_cond_free:                          // @_xt_cond_free
// %bb.0:
	cbz	x0, .Lrt_BB149_2
// %bb.1:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	x19, x0
	bl	pthread_cond_destroy
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	b	free
.Lrt_BB149_2:
	ret
.Lrt_func_end149:
	.size	_xt_cond_free, .Lrt_func_end149-_xt_cond_free
                                        // -- End function
	.globl	_xt_cond_wait                   // -- Begin function _xt_cond_wait
	.p2align	2
	.type	_xt_cond_wait,@function
_xt_cond_wait:                          // @_xt_cond_wait
// %bb.0:
	cbz	x0, .Lrt_BB150_3
// %bb.1:
	cbz	x1, .Lrt_BB150_3
// %bb.2:
	b	pthread_cond_wait
.Lrt_BB150_3:
	ret
.Lrt_func_end150:
	.size	_xt_cond_wait, .Lrt_func_end150-_xt_cond_wait
                                        // -- End function
	.globl	_xt_cond_signal                 // -- Begin function _xt_cond_signal
	.p2align	2
	.type	_xt_cond_signal,@function
_xt_cond_signal:                        // @_xt_cond_signal
// %bb.0:
	cbz	x0, .Lrt_BB151_2
// %bb.1:
	b	pthread_cond_signal
.Lrt_BB151_2:
	ret
.Lrt_func_end151:
	.size	_xt_cond_signal, .Lrt_func_end151-_xt_cond_signal
                                        // -- End function
	.globl	_xt_cond_broadcast              // -- Begin function _xt_cond_broadcast
	.p2align	2
	.type	_xt_cond_broadcast,@function
_xt_cond_broadcast:                     // @_xt_cond_broadcast
// %bb.0:
	cbz	x0, .Lrt_BB152_2
// %bb.1:
	b	pthread_cond_broadcast
.Lrt_BB152_2:
	ret
.Lrt_func_end152:
	.size	_xt_cond_broadcast, .Lrt_func_end152-_xt_cond_broadcast
                                        // -- End function
	.globl	_xt_sem_new                     // -- Begin function _xt_sem_new
	.p2align	2
	.type	_xt_sem_new,@function
_xt_sem_new:                            // @_xt_sem_new
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	mov	w19, w0
	mov	w0, #92                         // =0x5c
	bl	malloc
	cbz	x0, .Lrt_BB153_5
// %bb.1:
	mov	x1, xzr
	mov	x20, x0
	bl	pthread_mutex_init
	cbnz	w0, .Lrt_BB153_4
// %bb.2:
	add	x0, x20, #40
	mov	x1, xzr
	bl	pthread_cond_init
	cbz	w0, .Lrt_BB153_6
// %bb.3:
	mov	x0, x20
	bl	pthread_mutex_destroy
.Lrt_BB153_4:
	mov	x0, x20
	bl	free
	mov	x0, xzr
.Lrt_BB153_5:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_BB153_6:
	bic	w8, w19, w19, asr #31
	mov	x0, x20
	str	w8, [x20, #88]
	b	.Lrt_BB153_5
.Lrt_func_end153:
	.size	_xt_sem_new, .Lrt_func_end153-_xt_sem_new
                                        // -- End function
	.globl	_xt_sem_free                    // -- Begin function _xt_sem_free
	.p2align	2
	.type	_xt_sem_free,@function
_xt_sem_free:                           // @_xt_sem_free
// %bb.0:
	cbz	x0, .Lrt_BB154_2
// %bb.1:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	x19, x0
	add	x0, x0, #40
	bl	pthread_cond_destroy
	mov	x0, x19
	bl	pthread_mutex_destroy
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	b	free
.Lrt_BB154_2:
	ret
.Lrt_func_end154:
	.size	_xt_sem_free, .Lrt_func_end154-_xt_sem_free
                                        // -- End function
	.globl	_xt_sem_wait                    // -- Begin function _xt_sem_wait
	.p2align	2
	.type	_xt_sem_wait,@function
_xt_sem_wait:                           // @_xt_sem_wait
// %bb.0:
	cbz	x0, .Lrt_BB155_4
// %bb.1:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	x19, x0
	bl	pthread_mutex_lock
	ldr	w8, [x19, #88]
	cmp	w8, #0
	b.gt	.Lrt_BB155_3
.Lrt_BB155_2:                              // =>This Inner Loop Header: Depth=1
	add	x0, x19, #40
	mov	x1, x19
	bl	pthread_cond_wait
	ldr	w8, [x19, #88]
	cmp	w8, #1
	b.lt	.Lrt_BB155_2
.Lrt_BB155_3:
	sub	w8, w8, #1
	mov	x0, x19
	str	w8, [x19, #88]
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB155_4:
	ret
.Lrt_func_end155:
	.size	_xt_sem_wait, .Lrt_func_end155-_xt_sem_wait
                                        // -- End function
	.globl	_xt_sem_trywait                 // -- Begin function _xt_sem_trywait
	.p2align	2
	.type	_xt_sem_trywait,@function
_xt_sem_trywait:                        // @_xt_sem_trywait
// %bb.0:
	str	x30, [sp, #-32]!                // 8-byte Folded Spill
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	cbz	x0, .Lrt_BB156_3
// %bb.1:
	mov	x19, x0
	bl	pthread_mutex_lock
	ldr	w8, [x19, #88]
	subs	w8, w8, #1
	b.lt	.Lrt_BB156_4
// %bb.2:
	mov	w20, #1                         // =0x1
	str	w8, [x19, #88]
	b	.Lrt_BB156_5
.Lrt_BB156_3:
	mov	w20, wzr
	b	.Lrt_BB156_6
.Lrt_BB156_4:
	mov	w20, wzr
.Lrt_BB156_5:
	mov	x0, x19
	bl	pthread_mutex_unlock
.Lrt_BB156_6:
	mov	w0, w20
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #32                  // 8-byte Folded Reload
	ret
.Lrt_func_end156:
	.size	_xt_sem_trywait, .Lrt_func_end156-_xt_sem_trywait
                                        // -- End function
	.globl	_xt_sem_post                    // -- Begin function _xt_sem_post
	.p2align	2
	.type	_xt_sem_post,@function
_xt_sem_post:                           // @_xt_sem_post
// %bb.0:
	cbz	x0, .Lrt_BB157_2
// %bb.1:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	mov	x19, x0
	bl	pthread_mutex_lock
	ldr	w8, [x19, #88]
	add	x0, x19, #40
	add	w8, w8, #1
	str	w8, [x19, #88]
	bl	pthread_cond_signal
	mov	x0, x19
	ldp	x30, x19, [sp], #16             // 16-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB157_2:
	ret
.Lrt_func_end157:
	.size	_xt_sem_post, .Lrt_func_end157-_xt_sem_post
                                        // -- End function
	.globl	_xt_tls_new                     // -- Begin function _xt_tls_new
	.p2align	2
	.type	_xt_tls_new,@function
_xt_tls_new:                            // @_xt_tls_new
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	add	x0, sp, #12
	mov	x1, xzr
	bl	pthread_key_create
	ldr	w8, [sp, #12]
	cmp	w0, #0
	csinv	w0, w8, wzr, eq
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end158:
	.size	_xt_tls_new, .Lrt_func_end158-_xt_tls_new
                                        // -- End function
	.globl	_xt_tls_set                     // -- Begin function _xt_tls_set
	.p2align	2
	.type	_xt_tls_set,@function
_xt_tls_set:                            // @_xt_tls_set
// %bb.0:
	cmn	w0, #1
	b.eq	.Lrt_BB159_2
// %bb.1:
	b	pthread_setspecific
.Lrt_BB159_2:
	ret
.Lrt_func_end159:
	.size	_xt_tls_set, .Lrt_func_end159-_xt_tls_set
                                        // -- End function
	.globl	_xt_tls_get                     // -- Begin function _xt_tls_get
	.p2align	2
	.type	_xt_tls_get,@function
_xt_tls_get:                            // @_xt_tls_get
// %bb.0:
	cmn	w0, #1
	b.eq	.Lrt_BB160_2
// %bb.1:
	b	pthread_getspecific
.Lrt_BB160_2:
	mov	x0, xzr
	ret
.Lrt_func_end160:
	.size	_xt_tls_get, .Lrt_func_end160-_xt_tls_get
                                        // -- End function
	.globl	_xt_atomic_load_i32             // -- Begin function _xt_atomic_load_i32
	.p2align	2
	.type	_xt_atomic_load_i32,@function
_xt_atomic_load_i32:                    // @_xt_atomic_load_i32
// %bb.0:
	cbz	x0, .Lrt_BB161_2
// %bb.1:
	ldar	w0, [x0]
.Lrt_BB161_2:
	ret
.Lrt_func_end161:
	.size	_xt_atomic_load_i32, .Lrt_func_end161-_xt_atomic_load_i32
                                        // -- End function
	.globl	_xt_atomic_store_i32            // -- Begin function _xt_atomic_store_i32
	.p2align	2
	.type	_xt_atomic_store_i32,@function
_xt_atomic_store_i32:                   // @_xt_atomic_store_i32
// %bb.0:
	cbz	x0, .Lrt_BB162_2
// %bb.1:
	stlr	w1, [x0]
.Lrt_BB162_2:
	ret
.Lrt_func_end162:
	.size	_xt_atomic_store_i32, .Lrt_func_end162-_xt_atomic_store_i32
                                        // -- End function
	.globl	_xt_atomic_add_i32              // -- Begin function _xt_atomic_add_i32
	.p2align	2
	.type	_xt_atomic_add_i32,@function
_xt_atomic_add_i32:                     // @_xt_atomic_add_i32
// %bb.0:
	cbz	x0, .Lrt_BB163_3
.Lrt_BB163_1:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w8, [x0]
	add	w8, w8, w1
	stlxr	w9, w8, [x0]
	cbnz	w9, .Lrt_BB163_1
// %bb.2:
	mov	w0, w8
	ret
.Lrt_BB163_3:
	mov	w0, wzr
	ret
.Lrt_func_end163:
	.size	_xt_atomic_add_i32, .Lrt_func_end163-_xt_atomic_add_i32
                                        // -- End function
	.globl	_xt_atomic_xchg_i32             // -- Begin function _xt_atomic_xchg_i32
	.p2align	2
	.type	_xt_atomic_xchg_i32,@function
_xt_atomic_xchg_i32:                    // @_xt_atomic_xchg_i32
// %bb.0:
	cbz	x0, .Lrt_BB164_3
// %bb.1:
	mov	x8, x0
.Lrt_BB164_2:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w0, [x8]
	stlxr	w9, w1, [x8]
	cbnz	w9, .Lrt_BB164_2
.Lrt_BB164_3:
                                        // kill: def $w0 killed $w0 killed $x0
	ret
.Lrt_func_end164:
	.size	_xt_atomic_xchg_i32, .Lrt_func_end164-_xt_atomic_xchg_i32
                                        // -- End function
	.globl	_xt_atomic_cas_i32              // -- Begin function _xt_atomic_cas_i32
	.p2align	2
	.type	_xt_atomic_cas_i32,@function
_xt_atomic_cas_i32:                     // @_xt_atomic_cas_i32
// %bb.0:
	cbz	x0, .Lrt_BB165_5
.Lrt_BB165_1:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w8, [x0]
	cmp	w8, w1
	b.ne	.Lrt_BB165_4
// %bb.2:                               //   in Loop: Header=BB165_1 Depth=1
	stlxr	w8, w2, [x0]
	cbnz	w8, .Lrt_BB165_1
// %bb.3:
	mov	w0, #1                          // =0x1
	ret
.Lrt_BB165_4:
	mov	w0, wzr
	clrex
.Lrt_BB165_5:
	ret
.Lrt_func_end165:
	.size	_xt_atomic_cas_i32, .Lrt_func_end165-_xt_atomic_cas_i32
                                        // -- End function
	.globl	_xt_atomic_load_ptr             // -- Begin function _xt_atomic_load_ptr
	.p2align	2
	.type	_xt_atomic_load_ptr,@function
_xt_atomic_load_ptr:                    // @_xt_atomic_load_ptr
// %bb.0:
	cbz	x0, .Lrt_BB166_2
// %bb.1:
	ldar	x0, [x0]
.Lrt_BB166_2:
	ret
.Lrt_func_end166:
	.size	_xt_atomic_load_ptr, .Lrt_func_end166-_xt_atomic_load_ptr
                                        // -- End function
	.globl	_xt_atomic_store_ptr            // -- Begin function _xt_atomic_store_ptr
	.p2align	2
	.type	_xt_atomic_store_ptr,@function
_xt_atomic_store_ptr:                   // @_xt_atomic_store_ptr
// %bb.0:
	cbz	x0, .Lrt_BB167_2
// %bb.1:
	stlr	x1, [x0]
.Lrt_BB167_2:
	ret
.Lrt_func_end167:
	.size	_xt_atomic_store_ptr, .Lrt_func_end167-_xt_atomic_store_ptr
                                        // -- End function
	.globl	_xt_atomic_cas_ptr              // -- Begin function _xt_atomic_cas_ptr
	.p2align	2
	.type	_xt_atomic_cas_ptr,@function
_xt_atomic_cas_ptr:                     // @_xt_atomic_cas_ptr
// %bb.0:
	cbz	x0, .Lrt_BB168_5
.Lrt_BB168_1:                              // =>This Inner Loop Header: Depth=1
	ldaxr	x8, [x0]
	cmp	x8, x1
	b.ne	.Lrt_BB168_4
// %bb.2:                               //   in Loop: Header=BB168_1 Depth=1
	stlxr	w8, x2, [x0]
	cbnz	w8, .Lrt_BB168_1
// %bb.3:
	mov	w0, #1                          // =0x1
	ret
.Lrt_BB168_4:
	mov	w0, wzr
	clrex
.Lrt_BB168_5:
	ret
.Lrt_func_end168:
	.size	_xt_atomic_cas_ptr, .Lrt_func_end168-_xt_atomic_cas_ptr
                                        // -- End function
	.globl	_xtc_sinit_run                  // -- Begin function _xtc_sinit_run
	.p2align	2
	.type	_xtc_sinit_run,@function
_xtc_sinit_run:                         // @_xtc_sinit_run
// %bb.0:
	str	x30, [sp, #-96]!                // 8-byte Folded Spill
	stp	x28, x27, [sp, #16]             // 16-byte Folded Spill
	stp	x26, x25, [sp, #32]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	cbz	x0, .Lrt_BB169_35
// %bb.1:
	mov	x20, x2
	mov	x19, x0
	mov	x21, x1
	adrp	x23, _xt_threads_active
	adrp	x25, xt_sinit_flag
	add	x25, x25, :lo12:xt_sinit_flag
	mov	w26, #1                         // =0x1
	adrp	x27, xt_sinit_owner
	add	x27, x27, :lo12:xt_sinit_owner
	adrp	x24, xt_sinit_n
	adrp	x22, xt_rt_mtx
	add	x22, x22, :lo12:xt_rt_mtx
	b	.Lrt_BB169_4
.Lrt_BB169_2:                              //   in Loop: Header=BB169_4 Depth=1
	mov	w8, #1                          // =0x1
.Lrt_BB169_3:                              //   in Loop: Header=BB169_4 Depth=1
	cbnz	w8, .Lrt_BB169_23
.Lrt_BB169_4:                              // =>This Loop Header: Depth=1
                                        //     Child Loop BB169_17 Depth 2
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB169_6
// %bb.5:                               //   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	pthread_mutex_lock
.Lrt_BB169_6:                              //   in Loop: Header=BB169_4 Depth=1
	ldrb	w8, [x19]
	cbz	w8, .Lrt_BB169_10
// %bb.7:                               //   in Loop: Header=BB169_4 Depth=1
	cmp	w8, #2
	b.ne	.Lrt_BB169_14
.Lrt_BB169_8:                              //   in Loop: Header=BB169_4 Depth=1
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB169_2
// %bb.9:                               //   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	pthread_mutex_unlock
	b	.Lrt_BB169_2
.Lrt_BB169_10:                             //   in Loop: Header=BB169_4 Depth=1
	strb	w26, [x19]
	ldrsw	x28, [x24, :lo12:xt_sinit_n]
	cmp	w28, #31
	b.gt	.Lrt_BB169_12
// %bb.11:                              //   in Loop: Header=BB169_4 Depth=1
	str	x19, [x25, x28, lsl #3]
	bl	pthread_self
	lsr	x9, x0, #4
	lsr	x10, x0, #32
	add	w8, w28, #1
	str	w8, [x24, :lo12:xt_sinit_n]
	eor	w9, w9, w10
	str	w9, [x27, x28, lsl #2]
.Lrt_BB169_12:                             //   in Loop: Header=BB169_4 Depth=1
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB169_22
// %bb.13:                              //   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	pthread_mutex_unlock
	mov	w8, #2                          // =0x2
	b	.Lrt_BB169_3
.Lrt_BB169_14:                             //   in Loop: Header=BB169_4 Depth=1
	bl	pthread_self
	ldr	w8, [x24, :lo12:xt_sinit_n]
	cmp	w8, #1
	b.lt	.Lrt_BB169_19
// %bb.15:                              //   in Loop: Header=BB169_4 Depth=1
	lsr	x9, x0, #4
	lsr	x10, x0, #32
	mov	x11, x27
	eor	w9, w9, w10
	mov	x10, x25
	b	.Lrt_BB169_17
.Lrt_BB169_16:                             //   in Loop: Header=BB169_17 Depth=2
	subs	x8, x8, #1
	add	x11, x11, #4
	add	x10, x10, #8
	b.eq	.Lrt_BB169_19
.Lrt_BB169_17:                             //   Parent Loop BB169_4 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldr	x12, [x10]
	cmp	x12, x19
	b.ne	.Lrt_BB169_16
// %bb.18:                              //   in Loop: Header=BB169_17 Depth=2
	ldr	w12, [x11]
	cmp	w12, w9
	b.ne	.Lrt_BB169_16
	b	.Lrt_BB169_8
.Lrt_BB169_19:                             //   in Loop: Header=BB169_4 Depth=1
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB169_21
// %bb.20:                              //   in Loop: Header=BB169_4 Depth=1
	mov	x0, x22
	bl	pthread_mutex_unlock
.Lrt_BB169_21:                             //   in Loop: Header=BB169_4 Depth=1
	bl	sched_yield
	mov	w8, wzr
	b	.Lrt_BB169_3
.Lrt_BB169_22:                             //   in Loop: Header=BB169_4 Depth=1
	mov	w8, #2                          // =0x2
	b	.Lrt_BB169_3
.Lrt_BB169_23:
	cmp	w8, #1
	b.eq	.Lrt_BB169_35
// %bb.24:
	cbz	x21, .Lrt_BB169_26
// %bb.25:
	mov	x0, x20
	blr	x21
.Lrt_BB169_26:
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB169_28
// %bb.27:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB169_28:
	mov	w8, #2                          // =0x2
	strb	w8, [x19]
	ldr	w8, [x24, :lo12:xt_sinit_n]
	cmp	w8, #1
	b.lt	.Lrt_BB169_32
// %bb.29:
	adrp	x9, xt_sinit_owner
	add	x9, x9, :lo12:xt_sinit_owner
	adrp	x12, xt_sinit_flag
	add	x12, x12, :lo12:xt_sinit_flag
	mov	x13, x8
	mov	x11, x9
	mov	x10, x12
.Lrt_BB169_30:                             // =>This Inner Loop Header: Depth=1
	ldr	x14, [x10]
	cmp	x14, x19
	b.eq	.Lrt_BB169_34
// %bb.31:                              //   in Loop: Header=BB169_30 Depth=1
	subs	x13, x13, #1
	add	x11, x11, #4
	add	x10, x10, #8
	b.ne	.Lrt_BB169_30
.Lrt_BB169_32:
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB169_35
.Lrt_BB169_33:
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #96                  // 8-byte Folded Reload
	b	pthread_mutex_unlock
.Lrt_BB169_34:
	sxtw	x8, w8
	sub	x8, x8, #1
	ldr	x12, [x12, x8, lsl #3]
	str	w8, [x24, :lo12:xt_sinit_n]
	ldr	w8, [x9, x8, lsl #2]
	str	x12, [x10]
	str	w8, [x11]
	ldr	w8, [x23, :lo12:_xt_threads_active]
	cbnz	w8, .Lrt_BB169_33
.Lrt_BB169_35:
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #96                  // 8-byte Folded Reload
	ret
.Lrt_func_end169:
	.size	_xtc_sinit_run, .Lrt_func_end169-_xtc_sinit_run
                                        // -- End function
	.globl	_xt_thread_exiting              // -- Begin function _xt_thread_exiting
	.p2align	2
	.type	_xt_thread_exiting,@function
_xt_thread_exiting:                     // @_xt_thread_exiting
// %bb.0:
	ret
.Lrt_func_end170:
	.size	_xt_thread_exiting, .Lrt_func_end170-_xt_thread_exiting
                                        // -- End function
	.globl	_xt_dit_init                    // -- Begin function _xt_dit_init
	.p2align	2
	.type	_xt_dit_init,@function
_xt_dit_init:                           // @_xt_dit_init
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	mov	w0, #16                         // =0x10
	bl	getauxval
	tbz	w0, #24, .Lrt_BB171_2
// %bb.1:
	adrp	x8, __xt_has_dit
	mov	w9, #1                          // =0x1
	strb	w9, [x8, :lo12:__xt_has_dit]
.Lrt_BB171_2:
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end171:
	.size	_xt_dit_init, .Lrt_func_end171-_xt_dit_init
                                        // -- End function
	.globl	_xt_simd_select                 // -- Begin function _xt_simd_select
	.p2align	2
	.type	_xt_simd_select,@function
_xt_simd_select:                        // @_xt_simd_select
// %bb.0:
	stp	x30, x23, [sp, #-48]!           // 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	mov	x19, x0
	mov	w0, #16                         // =0x10
	stp	x22, x21, [sp, #16]             // 16-byte Folded Spill
	mov	w20, w1
	bl	getauxval
	and	x23, x0, #0x600
	adrp	x0, .Lrt_.str.8
	add	x0, x0, :lo12:.Lrt_.str.8
	cmp	x23, #1536
	cset	w22, eq
	bl	getenv
	cbz	x0, .Lrt_BB172_6
// %bb.1:
	adrp	x1, .Lrt_.str.9
	add	x1, x1, :lo12:.Lrt_.str.9
	mov	x21, x0
	bl	strcmp
	cmp	w0, #0
	csel	w8, wzr, w22, eq
	cbz	w0, .Lrt_BB172_5
// %bb.2:
	adrp	x1, .Lrt_.str.10
	add	x1, x1, :lo12:.Lrt_.str.10
	mov	x0, x21
	bl	strcmp
	cbnz	w0, .Lrt_BB172_6
// %bb.3:
	cmp	x23, #1536
	b.eq	.Lrt_BB172_6
// %bb.4:
	adrp	x8, :got:stderr
	adrp	x0, .Lrt_.str.11
	add	x0, x0, :lo12:.Lrt_.str.11
	ldr	x8, [x8, :got_lo12:stderr]
	mov	w1, #70                         // =0x46
	mov	w2, #1                          // =0x1
	ldr	x3, [x8]
	bl	fwrite
	mov	w22, wzr
	b	.Lrt_BB172_6
.Lrt_BB172_5:
	mov	w22, w8
.Lrt_BB172_6:
	adrp	x8, _xt_simd_level
	str	w22, [x8, :lo12:_xt_simd_level]
	cbz	w20, .Lrt_BB172_9
// %bb.7:
	mov	w9, w20
	mov	w10, w22
	mov	x8, xzr
	add	x9, x9, w20, uxtw #1
	add	x10, x10, #1
.Lrt_BB172_8:                              // =>This Inner Loop Header: Depth=1
	add	w11, w10, w8
	ldr	x12, [x19, w8, uxtw #3]
	add	x8, x8, #3
	ldr	x11, [x19, w11, uxtw #3]
	cmp	x9, x8
	str	x11, [x12]
	b.ne	.Lrt_BB172_8
.Lrt_BB172_9:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x23, [sp], #48             // 16-byte Folded Reload
	ret
.Lrt_func_end172:
	.size	_xt_simd_select, .Lrt_func_end172-_xt_simd_select
                                        // -- End function
	.globl	_xt_div_zero                    // -- Begin function _xt_div_zero
	.p2align	2
	.type	_xt_div_zero,@function
_xt_div_zero:                           // @_xt_div_zero
// %bb.0:
	stp	x30, x19, [sp, #-16]!           // 16-byte Folded Spill
	adrp	x8, xt_dz_hook_code
	mov	x19, x0
	ldr	x8, [x8, :lo12:xt_dz_hook_code]
	cbz	x8, .Lrt_BB173_2
// %bb.1:
	adrp	x9, xt_dz_hook_recv
	mov	x1, x19
	ldr	x0, [x9, :lo12:xt_dz_hook_recv]
	blr	x8
.Lrt_BB173_2:
	bl	pthread_self
	lsr	x8, x0, #4
	lsr	x9, x0, #32
	adrp	x10, xt_dz_owner
	add	x10, x10, :lo12:xt_dz_owner
	eor	w8, w8, w9
	add	w8, w8, #1
.Lrt_BB173_3:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w9, [x10]
	cbnz	w9, .Lrt_BB173_6
// %bb.4:                               //   in Loop: Header=BB173_3 Depth=1
	stlxr	w11, w8, [x10]
	cbnz	w11, .Lrt_BB173_3
// %bb.5:
	mov	w10, #1                         // =0x1
	b	.Lrt_BB173_7
.Lrt_BB173_6:
	mov	w10, wzr
	clrex
.Lrt_BB173_7:
	tbnz	w10, #0, .Lrt_BB173_10
// %bb.8:
	cmp	w9, w8
	b.eq	.Lrt_BB173_10
.Lrt_BB173_9:                              // =>This Inner Loop Header: Depth=1
	mov	w0, #34464                      // =0x86a0
	movk	w0, #1, lsl #16
	bl	usleep
	b	.Lrt_BB173_9
.Lrt_BB173_10:
	cbz	w10, .Lrt_BB173_13
// %bb.11:
	adrp	x9, xt_exit_drain_code
	ldr	x8, [x9, :lo12:xt_exit_drain_code]
	cbz	x8, .Lrt_BB173_13
// %bb.12:
	adrp	x10, xt_exit_drain_recv
	str	xzr, [x9, :lo12:xt_exit_drain_code]
	ldr	x0, [x10, :lo12:xt_exit_drain_recv]
	blr	x8
.Lrt_BB173_13:
	mov	x0, xzr
	bl	fflush
	adrp	x8, :got:stderr
	adrp	x1, .Lrt_.str.12
	add	x1, x1, :lo12:.Lrt_.str.12
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x2, x19
	ldr	x0, [x8]
	bl	fprintf
	mov	w0, #70                         // =0x46
	bl	_exit
.Lrt_func_end173:
	.size	_xt_div_zero, .Lrt_func_end173-_xt_div_zero
                                        // -- End function
	.globl	_xtc_simd_set_free_hook         // -- Begin function _xtc_simd_set_free_hook
	.p2align	2
	.type	_xtc_simd_set_free_hook,@function
_xtc_simd_set_free_hook:                // @_xtc_simd_set_free_hook
// %bb.0:
	adrp	x8, _xtc_simd_free_hook
	str	x0, [x8, :lo12:_xtc_simd_free_hook]
	ret
.Lrt_func_end174:
	.size	_xtc_simd_set_free_hook, .Lrt_func_end174-_xtc_simd_set_free_hook
                                        // -- End function
	.globl	_xtc_simd_unregister            // -- Begin function _xtc_simd_unregister
	.p2align	2
	.type	_xtc_simd_unregister,@function
_xtc_simd_unregister:                   // @_xtc_simd_unregister
// %bb.0:
	cbz	x0, .Lrt_BB175_29
// %bb.1:
	str	x30, [sp, #-64]!                // 8-byte Folded Spill
	stp	x24, x23, [sp, #16]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	mov	x19, x0
	bl	_xtc_simd_unwatch
	adrp	x24, _xtc_simd_free_hook
	adrp	x21, _xt_threads_active
	adrp	x22, xt_simd_n
	ldr	x8, [x24, :lo12:_xtc_simd_free_hook]
	adrp	x23, xt_simd_tab
	cbz	x8, .Lrt_BB175_15
// %bb.2:
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB175_4
// %bb.3:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB175_4:
	ldr	x9, [x22, :lo12:xt_simd_n]
	cbz	x9, .Lrt_BB175_8
// %bb.5:
	ldr	x10, [x23, :lo12:xt_simd_tab]
	mov	x8, xzr
	and	x11, x19, #0xffffffffffffff
.Lrt_BB175_6:                              // =>This Inner Loop Header: Depth=1
	add	x12, x9, x8
	and	x13, x12, #0x1ffffffffffffffe
	lsr	x12, x12, #1
	ldr	x13, [x10, x13, lsl #3]
	and	x13, x13, #0xffffffffffffff
	cmp	x13, x11
	csel	x9, x12, x9, hi
	csinc	x8, x8, x12, hi
	cmp	x8, x9
	b.lo	.Lrt_BB175_6
// %bb.7:
	cbnz	x8, .Lrt_BB175_9
	b	.Lrt_BB175_10
.Lrt_BB175_8:
	mov	x8, xzr
	cbz	x8, .Lrt_BB175_10
.Lrt_BB175_9:
	ldr	x9, [x23, :lo12:xt_simd_tab]
	add	x8, x9, x8, lsl #4
	ldur	x8, [x8, #-8]
	subs	x20, x8, x19
	b.hi	.Lrt_BB175_11
.Lrt_BB175_10:
	mov	x20, #-1                        // =0xffffffffffffffff
.Lrt_BB175_11:
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB175_13
// %bb.12:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB175_13:
	cmp	x20, #1
	b.lt	.Lrt_BB175_15
// %bb.14:
	ldr	x8, [x24, :lo12:_xtc_simd_free_hook]
	mov	x0, x19
	mov	x1, x20
	blr	x8
.Lrt_BB175_15:
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB175_17
// %bb.16:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB175_17:
	ldr	x8, [x22, :lo12:xt_simd_n]
	cbz	x8, .Lrt_BB175_21
// %bb.18:
	ldr	x10, [x23, :lo12:xt_simd_tab]
	mov	x9, xzr
	and	x11, x19, #0xffffffffffffff
	mov	x12, x8
.Lrt_BB175_19:                             // =>This Inner Loop Header: Depth=1
	add	x13, x12, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x10, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x11
	csel	x12, x13, x12, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x12
	b.lo	.Lrt_BB175_19
// %bb.20:
	cbnz	x9, .Lrt_BB175_22
	b	.Lrt_BB175_27
.Lrt_BB175_21:
	mov	x9, xzr
	cbz	x9, .Lrt_BB175_27
.Lrt_BB175_22:
	ldr	x10, [x23, :lo12:xt_simd_tab]
	add	x10, x10, x9, lsl #4
	ldur	x11, [x10, #-16]
	cmp	x11, x19
	b.ne	.Lrt_BB175_27
// %bb.23:
	subs	x11, x8, x9
	b.ls	.Lrt_BB175_26
// %bb.24:
	adrp	x12, xt_simd_flag
	ldr	x12, [x12, :lo12:xt_simd_flag]
	add	x9, x12, x9
.Lrt_BB175_25:                             // =>This Inner Loop Header: Depth=1
	ldp	x12, x13, [x10]
	subs	x11, x11, #1
	stp	x12, x13, [x10, #-16]
	add	x10, x10, #16
	ldrb	w12, [x9]
	sturb	w12, [x9, #-1]
	add	x9, x9, #1
	b.ne	.Lrt_BB175_25
.Lrt_BB175_26:
	sub	x8, x8, #1
	str	x8, [x22, :lo12:xt_simd_n]
.Lrt_BB175_27:
	ldr	w8, [x21, :lo12:_xt_threads_active]
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	cbz	w8, .Lrt_BB175_29
// %bb.28:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	b	pthread_mutex_unlock
.Lrt_BB175_29:
	ret
.Lrt_func_end175:
	.size	_xtc_simd_unregister, .Lrt_func_end175-_xtc_simd_unregister
                                        // -- End function
	.globl	_xtc_on_div_zero                // -- Begin function _xtc_on_div_zero
	.p2align	2
	.type	_xtc_on_div_zero,@function
_xtc_on_div_zero:                       // @_xtc_on_div_zero
// %bb.0:
	adrp	x8, xt_dz_hook_recv
	adrp	x9, xt_dz_hook_code
	str	x1, [x8, :lo12:xt_dz_hook_recv]
	str	x0, [x9, :lo12:xt_dz_hook_code]
	ret
.Lrt_func_end176:
	.size	_xtc_on_div_zero, .Lrt_func_end176-_xtc_on_div_zero
                                        // -- End function
	.globl	_xtc_freed_check_on             // -- Begin function _xtc_freed_check_on
	.p2align	2
	.type	_xtc_freed_check_on,@function
_xtc_freed_check_on:                    // @_xtc_freed_check_on
// %bb.0:
	str	x30, [sp, #-16]!                // 8-byte Folded Spill
	adrp	x0, .Lrt_.str.13
	add	x0, x0, :lo12:.Lrt_.str.13
	bl	getenv
	cbz	x0, .Lrt_BB177_3
// %bb.1:
	ldrb	w8, [x0]
	cbz	w8, .Lrt_BB177_3
// %bb.2:
	mov	x1, xzr
	mov	w2, #10                         // =0xa
	bl	strtoul
	b	.Lrt_BB177_4
.Lrt_BB177_3:
	mov	w0, #64                         // =0x40
.Lrt_BB177_4:
	cmp	x0, #1
	adrp	x9, xt_cf_cap
	adrp	x10, xt_cf_on
	csinc	x8, x0, xzr, hi
	mov	w11, #1                         // =0x1
	lsl	x8, x8, #20
	strb	w11, [x10, :lo12:xt_cf_on]
	str	x8, [x9, :lo12:xt_cf_cap]
	ldr	x30, [sp], #16                  // 8-byte Folded Reload
	ret
.Lrt_func_end177:
	.size	_xtc_freed_check_on, .Lrt_func_end177-_xtc_freed_check_on
                                        // -- End function
	.globl	_xtc_freed_site                 // -- Begin function _xtc_freed_site
	.p2align	2
	.type	_xtc_freed_site,@function
_xtc_freed_site:                        // @_xtc_freed_site
// %bb.0:
	stp	x30, x21, [sp, #-32]!           // 16-byte Folded Spill
	mov	x8, #61453                      // =0xf00d
	stp	x20, x19, [sp, #16]             // 16-byte Folded Spill
	movk	x8, #61453, lsl #16
	movk	x8, #57005, lsl #32
	cmp	x0, x8
	mov	x8, #61453                      // =0xf00d
	movk	x8, #61453, lsl #16
	movk	x8, #2989, lsl #32
	b.eq	.Lrt_BB178_7
// %bb.1:
	cmp	x0, x8
	b.eq	.Lrt_BB178_7
// %bb.2:
	cbz	x0, .Lrt_BB178_6
// %bb.3:
	adrp	x8, xt_cf_on
	ldrb	w8, [x8, :lo12:xt_cf_on]
	cbz	w8, .Lrt_BB178_6
// %bb.4:
	ldur	w8, [x0, #-8]
	mov	w9, #20292                      // =0x4f44
	movk	w9, #22612, lsl #16
	cmp	w8, w9
	b.ne	.Lrt_BB178_6
// %bb.5:
	adrp	x2, .Lrt_.str.17
	add	x2, x2, :lo12:.Lrt_.str.17
	mov	x19, x1
	bl	_xtc_check_live
	mov	x1, x19
.Lrt_BB178_6:
	ldp	x20, x19, [sp, #16]             // 16-byte Folded Reload
	adrp	x8, xt_cf_rel
	str	x1, [x8, :lo12:xt_cf_rel]
	ldp	x30, x21, [sp], #32             // 16-byte Folded Reload
	ret
.Lrt_BB178_7:
	mov	x20, x0
	mov	x0, xzr
	mov	x19, x1
	mov	x21, x8
	bl	fflush
	adrp	x8, :got:stderr
	cmp	x20, x21
	adrp	x9, .Lrt_.str.15
	add	x9, x9, :lo12:.Lrt_.str.15
	ldr	x8, [x8, :got_lo12:stderr]
	adrp	x1, .Lrt_.str.14
	add	x1, x1, :lo12:.Lrt_.str.14
	mov	x2, x19
	ldr	x0, [x8]
	adrp	x8, .Lrt_.str.16
	add	x8, x8, :lo12:.Lrt_.str.16
	csel	x3, x9, x8, eq
	bl	fprintf
	mov	w0, #70                         // =0x46
	bl	_exit
.Lrt_func_end178:
	.size	_xtc_freed_site, .Lrt_func_end178-_xtc_freed_site
                                        // -- End function
	.globl	_xtc_check_live                 // -- Begin function _xtc_check_live
	.p2align	2
	.type	_xtc_check_live,@function
_xtc_check_live:                        // @_xtc_check_live
// %bb.0:
	sub	sp, sp, #48
	stp	x30, x21, [sp, #16]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	cbz	x0, .Lrt_BB179_3
// %bb.1:
	adrp	x8, xt_cf_on
	ldrb	w8, [x8, :lo12:xt_cf_on]
	cbz	w8, .Lrt_BB179_3
// %bb.2:
	ldr	w8, [x0, #-8]!
	mov	w9, #20292                      // =0x4f44
	movk	w9, #22612, lsl #16
	cmp	w8, w9
	b.eq	.Lrt_BB179_4
.Lrt_BB179_3:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x21, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #48
	ret
.Lrt_BB179_4:
	mov	x19, x0
	adrp	x20, xt_cf_lk
	add	x20, x20, :lo12:xt_cf_lk
	mov	w8, #1                          // =0x1
	stp	x1, x2, [sp]                    // 16-byte Folded Spill
.Lrt_BB179_5:                              // =>This Inner Loop Header: Depth=1
	ldaxr	w9, [x20]
	stxr	w10, w8, [x20]
	cbnz	w10, .Lrt_BB179_5
// %bb.6:
	cbz	w9, .Lrt_BB179_11
// %bb.7:
	mov	w21, #1                         // =0x1
.Lrt_BB179_8:                              // =>This Loop Header: Depth=1
                                        //     Child Loop BB179_9 Depth 2
	mov	w0, #1                          // =0x1
	bl	usleep
.Lrt_BB179_9:                              //   Parent Loop BB179_8 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldaxr	w8, [x20]
	stxr	w9, w21, [x20]
	cbnz	w9, .Lrt_BB179_9
// %bb.10:                              //   in Loop: Header=BB179_8 Depth=1
	cbnz	w8, .Lrt_BB179_8
.Lrt_BB179_11:
	mov	x8, xzr
	adrp	x9, xt_cf_blk
	add	x9, x9, :lo12:xt_cf_blk
.Lrt_BB179_12:                             // =>This Inner Loop Header: Depth=1
	ldr	x10, [x9, x8]
	cmp	x10, x19
	b.eq	.Lrt_BB179_15
// %bb.13:                              //   in Loop: Header=BB179_12 Depth=1
	add	x8, x8, #8
	cmp	x8, #128, lsl #12               // =524288
	b.ne	.Lrt_BB179_12
// %bb.14:
	mov	x19, xzr
	b	.Lrt_BB179_16
.Lrt_BB179_15:
	adrp	x9, xt_cf_where
	add	x9, x9, :lo12:xt_cf_where
	ldr	x19, [x9, x8]
.Lrt_BB179_16:
	mov	x0, xzr
	stlr	wzr, [x20]
	bl	fflush
	adrp	x8, :got:stderr
	ldr	x8, [x8, :got_lo12:stderr]
	ldr	x0, [x8]
	cbnz	x19, .Lrt_BB179_18
// %bb.17:
	ldp	x2, x3, [sp]                    // 16-byte Folded Reload
	adrp	x1, .Lrt_.str.19
	add	x1, x1, :lo12:.Lrt_.str.19
	bl	fprintf
	mov	w0, #70                         // =0x46
	bl	_exit
.Lrt_BB179_18:
	ldp	x2, x3, [sp]                    // 16-byte Folded Reload
	adrp	x1, .Lrt_.str.18
	add	x1, x1, :lo12:.Lrt_.str.18
	mov	x4, x19
	bl	fprintf
	mov	w0, #70                         // =0x46
	bl	_exit
.Lrt_func_end179:
	.size	_xtc_check_live, .Lrt_func_end179-_xtc_check_live
                                        // -- End function
	.globl	_xtc_set_plain_plugin           // -- Begin function _xtc_set_plain_plugin
	.p2align	2
	.type	_xtc_set_plain_plugin,@function
_xtc_set_plain_plugin:                  // @_xtc_set_plain_plugin
// %bb.0:
	adrp	x8, xt_plain_plugin
	str	w0, [x8, :lo12:xt_plain_plugin]
	ret
.Lrt_func_end180:
	.size	_xtc_set_plain_plugin, .Lrt_func_end180-_xtc_set_plain_plugin
                                        // -- End function
	.p2align	2                               // -- Begin function xt_simd_fault
	.type	xt_simd_fault,@function
xt_simd_fault:                          // @xt_simd_fault
// %bb.0:
	str	x30, [sp, #-48]!                // 8-byte Folded Spill
	stp	x22, x21, [sp, #16]             // 16-byte Folded Spill
	adrp	x21, _xt_threads_active
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	ldr	w8, [x21, :lo12:_xt_threads_active]
	ldr	x20, [x1, #16]
	mov	w19, w0
	cbz	w8, .Lrt_BB181_2
// %bb.1:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_lock
.Lrt_BB181_2:
	adrp	x8, xt_simd_n
	mov	x9, xzr
	ldr	x10, [x8, :lo12:xt_simd_n]
	adrp	x8, xt_simd_tab
	cbz	x10, .Lrt_BB181_5
// %bb.3:
	ldr	x11, [x8, :lo12:xt_simd_tab]
	and	x12, x20, #0xffffffffffffff
.Lrt_BB181_4:                              // =>This Inner Loop Header: Depth=1
	add	x13, x10, x9
	and	x14, x13, #0x1ffffffffffffffe
	lsr	x13, x13, #1
	ldr	x14, [x11, x14, lsl #3]
	and	x14, x14, #0xffffffffffffff
	cmp	x14, x12
	csel	x10, x13, x10, hi
	csinc	x9, x9, x13, hi
	cmp	x9, x10
	b.lo	.Lrt_BB181_4
.Lrt_BB181_5:
	cbz	x9, .Lrt_BB181_11
// %bb.6:
	ldr	x8, [x8, :lo12:xt_simd_tab]
	sub	x9, x9, #1
	and	x11, x20, #0xffffffffffffff
	add	x10, x8, x9, lsl #4
	ldr	x10, [x10, #8]
	and	x12, x10, #0xffffffffffffff
	cmp	x11, x12
	b.hs	.Lrt_BB181_11
// %bb.7:
	adrp	x11, xt_simd_flag
	ldr	x12, [x11, :lo12:xt_simd_flag]
	lsl	x11, x9, #1
	ldrb	w13, [x12, x9]
	tbnz	w13, #1, .Lrt_BB181_20
// %bb.8:
	tbz	w13, #0, .Lrt_BB181_10
// %bb.9:
	and	w13, w13, #0xfc
	strb	w13, [x12, x9]
	mov	w2, #3                          // =0x3
	ldr	x8, [x8, x11, lsl #3]
	sub	x9, x10, x8
	mov	w10, #16383                     // =0x3fff
	and	x0, x8, #0xffffffffffffff
	add	x9, x9, x10
	and	x1, x9, #0xffffffffffffc000
	bl	mprotect
.Lrt_BB181_10:
	mov	x20, xzr
	b	.Lrt_BB181_21
.Lrt_BB181_11:
	mov	x20, xzr
	mov	w22, wzr
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbz	w8, .Lrt_BB181_13
.Lrt_BB181_12:
	adrp	x0, xt_rt_mtx
	add	x0, x0, :lo12:xt_rt_mtx
	bl	pthread_mutex_unlock
.Lrt_BB181_13:
	cbz	x20, .Lrt_BB181_17
// %bb.14:
	adrp	x8, xt_simd_hook_code
	ldr	x8, [x8, :lo12:xt_simd_hook_code]
	cbz	x8, .Lrt_BB181_16
// %bb.15:
	adrp	x9, xt_simd_hook_recv
	mov	x1, x20
	mov	w2, wzr
	ldr	x0, [x9, :lo12:xt_simd_hook_recv]
	blr	x8
	cbnz	w0, .Lrt_BB181_17
.Lrt_BB181_16:
	mov	w22, wzr
.Lrt_BB181_17:
	cbz	w22, .Lrt_BB181_19
// %bb.18:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #48                  // 8-byte Folded Reload
	ret
.Lrt_BB181_19:
	cmp	w19, #11
	mov	w0, w19
	adrp	x9, xt_simd_old
	add	x9, x9, :lo12:xt_simd_old
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             // 16-byte Folded Reload
	cset	w8, ne
	add	x1, x9, x8, lsl #5
	mov	x2, xzr
	ldr	x30, [sp], #48                  // 8-byte Folded Reload
	b	sigaction
.Lrt_BB181_20:
	ldr	x20, [x8, x11, lsl #3]
.Lrt_BB181_21:
	mov	w22, #1                         // =0x1
	ldr	w8, [x21, :lo12:_xt_threads_active]
	cbnz	w8, .Lrt_BB181_12
	b	.Lrt_BB181_13
.Lrt_func_end181:
	.size	xt_simd_fault, .Lrt_func_end181-xt_simd_fault
                                        // -- End function
	.p2align	2                               // -- Begin function xt_wtab_put
	.type	xt_wtab_put,@function
xt_wtab_put:                            // @xt_wtab_put
// %bb.0:
	stp	x30, x27, [sp, #-80]!           // 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             // 16-byte Folded Spill
	adrp	x22, xt_wtab_used
	ldr	x8, [x22, :lo12:xt_wtab_used]
	stp	x24, x23, [sp, #32]             // 16-byte Folded Spill
	adrp	x24, xt_wtab_cap
	stp	x26, x25, [sp, #16]             // 16-byte Folded Spill
	ldr	x26, [x24, :lo12:xt_wtab_cap]
	adrp	x25, xt_wtab
	lsl	x8, x8, #1
	stp	x20, x19, [sp, #64]             // 16-byte Folded Spill
	mov	x19, x1
	mov	x20, x0
	adrp	x23, xt_wtab_n
	add	x8, x8, #2
	cmp	x8, x26
	b.ls	.Lrt_BB182_10
// %bb.1:
	ldr	x8, [x23, :lo12:xt_wtab_n]
	lsl	x9, x26, #1
	ldr	x21, [x25, :lo12:xt_wtab]
	cmp	x26, #0
	mov	w10, #64                        // =0x40
	lsl	x8, x8, #1
	csel	x9, x10, x9, eq
.Lrt_BB182_2:                              // =>This Inner Loop Header: Depth=1
	mov	x0, x9
	lsl	x9, x9, #1
	cmp	x8, x0
	b.hs	.Lrt_BB182_2
// %bb.3:
	mov	w1, #16                         // =0x10
	str	x0, [x24, :lo12:xt_wtab_cap]
	bl	calloc
	str	x0, [x25, :lo12:xt_wtab]
	cbz	x0, .Lrt_BB182_15
// %bb.4:
	str	xzr, [x23, :lo12:xt_wtab_n]
	str	xzr, [x22, :lo12:xt_wtab_used]
	cbz	x26, .Lrt_BB182_9
// %bb.5:
	add	x27, x21, #8
	b	.Lrt_BB182_7
.Lrt_BB182_6:                              //   in Loop: Header=BB182_7 Depth=1
	subs	x26, x26, #1
	add	x27, x27, #16
	b.eq	.Lrt_BB182_9
.Lrt_BB182_7:                              // =>This Inner Loop Header: Depth=1
	ldur	x0, [x27, #-8]
	cmp	x0, #2
	b.lo	.Lrt_BB182_6
// %bb.8:                               //   in Loop: Header=BB182_7 Depth=1
	ldr	x1, [x27]
	bl	xt_wtab_put
	b	.Lrt_BB182_6
.Lrt_BB182_9:
	mov	x0, x21
	bl	free
.Lrt_BB182_10:
	lsr	x8, x20, #3
	mov	w9, #54459                      // =0xd4bb
	movk	w9, #60762, lsl #16
	eor	x8, x8, x20, lsr #20
	mul	x8, x8, x9
	ldr	x9, [x24, :lo12:xt_wtab_cap]
	sub	x10, x9, #1
	eor	x11, x8, x8, lsr #11
	ldr	x8, [x25, :lo12:xt_wtab]
.Lrt_BB182_11:                             // =>This Inner Loop Header: Depth=1
	and	x9, x11, x10
	lsl	x11, x9, #4
	ldr	x12, [x8, x11]
	add	x11, x9, #1
	cmp	x12, #1
	b.hi	.Lrt_BB182_11
// %bb.12:
	cbnz	x12, .Lrt_BB182_14
// %bb.13:
	ldr	x10, [x22, :lo12:xt_wtab_used]
	add	x10, x10, #1
	str	x10, [x22, :lo12:xt_wtab_used]
.Lrt_BB182_14:
	add	x8, x8, x9, lsl #4
	ldr	x9, [x23, :lo12:xt_wtab_n]
	ldp	x22, x21, [sp, #48]             // 16-byte Folded Reload
	stp	x20, x19, [x8]
	add	x8, x9, #1
	str	x8, [x23, :lo12:xt_wtab_n]
	ldp	x20, x19, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x27, [sp], #80             // 16-byte Folded Reload
	ret
.Lrt_BB182_15:
	adrp	x8, :got:stderr
	adrp	x0, .Lrt_.str.22
	add	x0, x0, :lo12:.Lrt_.str.22
	ldr	x8, [x8, :got_lo12:stderr]
	mov	w1, #37                         // =0x25
	mov	w2, #1                          // =0x1
	ldr	x3, [x8]
	bl	fwrite
	bl	abort
.Lrt_func_end182:
	.size	xt_wtab_put, .Lrt_func_end182-xt_wtab_put
                                        // -- End function
	.type	.Lrt_.str,@object                  // @.str
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lrt_.str:
	.asciz	"xcc: out of memory allocating %lu x %lu bytes\n"
	.size	.Lrt_.str, 47

	.type	.Lrt_.str.1,@object                // @.str.1
.Lrt_.str.1:
	.asciz	"xcc: out of memory allocating %lu bytes\n"
	.size	.Lrt_.str.1, 41

	.type	_xtc_simd_free_hook,@object     // @_xtc_simd_free_hook
	.bss
	.globl	_xtc_simd_free_hook
	.p2align	3, 0x0
_xtc_simd_free_hook:
	.xword	0
	.size	_xtc_simd_free_hook, 8

	.type	xt_simd_tab,@object             // @xt_simd_tab
	.local	xt_simd_tab
	.comm	xt_simd_tab,8,8
	.type	xt_simd_hook_recv,@object       // @xt_simd_hook_recv
	.local	xt_simd_hook_recv
	.comm	xt_simd_hook_recv,8,8
	.type	xt_simd_hook_code,@object       // @xt_simd_hook_code
	.local	xt_simd_hook_code
	.comm	xt_simd_hook_code,8,8
	.type	xt_plain_plugin,@object         // @xt_plain_plugin
	.local	xt_plain_plugin
	.comm	xt_plain_plugin,4,4
	.type	xt_simd_flag,@object            // @xt_simd_flag
	.local	xt_simd_flag
	.comm	xt_simd_flag,8,8
	.type	xt_btab,@object                 // @xt_btab
	.local	xt_btab
	.comm	xt_btab,8,8
	.type	.Lrt_.str.2,@object                // @.str.2
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lrt_.str.2:
	.asciz	"xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n"
	.size	.Lrt_.str.2, 110

	.type	xt_wtab_n,@object               // @xt_wtab_n
	.local	xt_wtab_n
	.comm	xt_wtab_n,8,8
	.type	.Lrt_.str.3,@object                // @.str.3
.Lrt_.str.3:
	.asciz	"%.6f"
	.size	.Lrt_.str.3, 5

	.type	.Lrt_.str.4,@object                // @.str.4
.Lrt_.str.4:
	.asciz	"%.10f"
	.size	.Lrt_.str.4, 6

	.type	xt_rand_seeded,@object          // @xt_rand_seeded
	.local	xt_rand_seeded
	.comm	xt_rand_seeded,1,4
	.type	xt_clk_origin,@object           // @xt_clk_origin
	.local	xt_clk_origin
	.comm	xt_clk_origin,8,8
	.type	_xtc_bank_regions,@object       // @_xtc_bank_regions
	.local	_xtc_bank_regions
	.comm	_xtc_bank_regions,6144,8
	.type	xt_files,@object                // @xt_files
	.local	xt_files
	.comm	xt_files,64,8
	.type	.Lrt_.str.5,@object                // @.str.5
.Lrt_.str.5:
	.asciz	"rb"
	.size	.Lrt_.str.5, 3

	.type	.Lrt_.str.6,@object                // @.str.6
.Lrt_.str.6:
	.zero	1
	.size	.Lrt_.str.6, 1

	.hidden	__xt_stack_guard                // @__xt_stack_guard
	.type	__xt_stack_guard,@object
	.bss
	.globl	__xt_stack_guard
	.p2align	3, 0x0
__xt_stack_guard:
	.xword	0                               // 0x0
	.size	__xt_stack_guard, 8

	.type	.Lrt_.str.7,@object                // @.str.7
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lrt_.str.7:
	.asciz	"xcc: stack smashing detected (a local array was written past its end)\n"
	.size	.Lrt_.str.7, 71

	.type	xt_argc_v,@object               // @xt_argc_v
	.local	xt_argc_v
	.comm	xt_argc_v,4,4
	.type	xt_argv_v,@object               // @xt_argv_v
	.local	xt_argv_v
	.comm	xt_argv_v,8,8
	.type	xt_exit_drain_recv,@object      // @xt_exit_drain_recv
	.local	xt_exit_drain_recv
	.comm	xt_exit_drain_recv,8,8
	.type	xt_exit_drain_code,@object      // @xt_exit_drain_code
	.local	xt_exit_drain_code
	.comm	xt_exit_drain_code,8,8
	.type	xt_warm_busy,@object            // @xt_warm_busy
	.local	xt_warm_busy
	.comm	xt_warm_busy,4,4
	.type	_xt_threads_active,@object      // @_xt_threads_active
	.bss
	.globl	_xt_threads_active
	.p2align	2, 0x0
_xt_threads_active:
	.word	0                               // 0x0
	.size	_xt_threads_active, 4

	.type	xt_rt_mtx,@object               // @xt_rt_mtx
	.local	xt_rt_mtx
	.comm	xt_rt_mtx,40,4
	.type	xt_sinit_n,@object              // @xt_sinit_n
	.local	xt_sinit_n
	.comm	xt_sinit_n,4,4
	.type	xt_sinit_flag,@object           // @xt_sinit_flag
	.local	xt_sinit_flag
	.comm	xt_sinit_flag,256,8
	.type	xt_sinit_owner,@object          // @xt_sinit_owner
	.local	xt_sinit_owner
	.comm	xt_sinit_owner,128,4
	.type	_xt_simd_level,@object          // @_xt_simd_level
	.data
	.globl	_xt_simd_level
	.p2align	2, 0x0
_xt_simd_level:
	.word	4294967295                      // 0xffffffff
	.size	_xt_simd_level, 4

	.hidden	__xt_has_dit                    // @__xt_has_dit
	.type	__xt_has_dit,@object
	.bss
	.globl	__xt_has_dit
	.p2align	2, 0x0
__xt_has_dit:
	.byte	0                               // 0x0
	.size	__xt_has_dit, 1

	.type	.Lrt_.str.8,@object                // @.str.8
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lrt_.str.8:
	.asciz	"XC_SIMD"
	.size	.Lrt_.str.8, 8

	.type	.Lrt_.str.9,@object                // @.str.9
.Lrt_.str.9:
	.asciz	"base"
	.size	.Lrt_.str.9, 5

	.type	.Lrt_.str.10,@object               // @.str.10
.Lrt_.str.10:
	.asciz	"fp16"
	.size	.Lrt_.str.10, 5

	.type	.Lrt_.str.11,@object               // @.str.11
.Lrt_.str.11:
	.asciz	"xc: XC_SIMD=fp16, but this machine has no FP16 arithmetic; using base\n"
	.size	.Lrt_.str.11, 71

	.type	xt_dz_hook_code,@object         // @xt_dz_hook_code
	.local	xt_dz_hook_code
	.comm	xt_dz_hook_code,8,8
	.type	xt_dz_hook_recv,@object         // @xt_dz_hook_recv
	.local	xt_dz_hook_recv
	.comm	xt_dz_hook_recv,8,8
	.type	xt_dz_owner,@object             // @xt_dz_owner
	.local	xt_dz_owner
	.comm	xt_dz_owner,4,4
	.type	.Lrt_.str.12,@object               // @.str.12
.Lrt_.str.12:
	.asciz	"xcc: %s: integer division by zero\n"
	.size	.Lrt_.str.12, 35

	.type	.Lrt_.str.13,@object               // @.str.13
.Lrt_.str.13:
	.asciz	"XC_FREED_QUARANTINE"
	.size	.Lrt_.str.13, 20

	.type	xt_cf_cap,@object               // @xt_cf_cap
	.local	xt_cf_cap
	.comm	xt_cf_cap,8,8
	.type	xt_cf_on,@object                // @xt_cf_on
	.local	xt_cf_on
	.comm	xt_cf_on,1,4
	.type	.Lrt_.str.14,@object               // @.str.14
.Lrt_.str.14:
	.asciz	"xcc: %s: release of an object that was %s\n"
	.size	.Lrt_.str.14, 43

	.type	.Lrt_.str.15,@object               // @.str.15
.Lrt_.str.15:
	.asciz	"never set on this path"
	.size	.Lrt_.str.15, 23

	.type	.Lrt_.str.16,@object               // @.str.16
.Lrt_.str.16:
	.asciz	"already released"
	.size	.Lrt_.str.16, 17

	.type	.Lrt_.str.17,@object               // @.str.17
.Lrt_.str.17:
	.asciz	"object"
	.size	.Lrt_.str.17, 7

	.type	xt_cf_rel,@object               // @xt_cf_rel
	.local	xt_cf_rel
	.comm	xt_cf_rel,8,8
	.type	xt_cf_at,@object                // @xt_cf_at
	.local	xt_cf_at
	.comm	xt_cf_at,4,4
	.type	xt_cf_blk,@object               // @xt_cf_blk
	.local	xt_cf_blk
	.comm	xt_cf_blk,524288,8
	.type	xt_cf_len,@object               // @xt_cf_len
	.local	xt_cf_len
	.comm	xt_cf_len,524288,8
	.type	xt_cf_held,@object              // @xt_cf_held
	.local	xt_cf_held
	.comm	xt_cf_held,8,8
	.type	xt_cf_where,@object             // @xt_cf_where
	.local	xt_cf_where
	.comm	xt_cf_where,524288,8
	.type	.Lrt_.str.18,@object               // @.str.18
.Lrt_.str.18:
	.asciz	"xcc: %s: use of a freed %s (freed by the release at %s)\n"
	.size	.Lrt_.str.18, 57

	.type	.Lrt_.str.19,@object               // @.str.19
.Lrt_.str.19:
	.asciz	"xcc: %s: use of a freed %s\n"
	.size	.Lrt_.str.19, 28

	.type	.Lrt_.str.20,@object               // @.str.20
.Lrt_.str.20:
	.asciz	"xcc: an allocation of %lu x %lu bytes overflows\n"
	.size	.Lrt_.str.20, 49

	.type	xt_simd_n,@object               // @xt_simd_n
	.local	xt_simd_n
	.comm	xt_simd_n,8,8
	.type	xt_simd_cap,@object             // @xt_simd_cap
	.local	xt_simd_cap
	.comm	xt_simd_cap,8,8
	.type	xt_simd_installed,@object       // @xt_simd_installed
	.local	xt_simd_installed
	.comm	xt_simd_installed,1,4
	.type	xt_simd_old,@object             // @xt_simd_old
	.local	xt_simd_old
	.comm	xt_simd_old,64,8
	.type	xt_arena,@object                // @xt_arena
	.local	xt_arena
	.comm	xt_arena,8,8
	.type	xt_aspan,@object                // @xt_aspan
	.local	xt_aspan
	.comm	xt_aspan,8,8
	.type	xt_amap,@object                 // @xt_amap
	.local	xt_amap
	.comm	xt_amap,8,8
	.type	xt_afree,@object                // @xt_afree
	.local	xt_afree
	.comm	xt_afree,64,8
	.type	xt_atop,@object                 // @xt_atop
	.local	xt_atop
	.comm	xt_atop,8,8
	.type	xt_aruns,@object                // @xt_aruns
	.local	xt_aruns
	.comm	xt_aruns,8,8
	.type	.Lrt_.str.21,@object               // @.str.21
.Lrt_.str.21:
	.asciz	"XC_CLASS_ARENA_LIMIT"
	.size	.Lrt_.str.21, 21

	.type	xt_arena_reserve.xt_hints,@object // @xt_arena_reserve.xt_hints
	.section	.rodata,"a",@progbits
	.p2align	3, 0x0
xt_arena_reserve.xt_hints:
	.xword	268435456                       // 0x10000000
	.xword	1073741824                      // 0x40000000
	.xword	2147483648                      // 0x80000000
	.size	xt_arena_reserve.xt_hints, 24

	.type	xt_wcell_free,@object           // @xt_wcell_free
	.local	xt_wcell_free
	.comm	xt_wcell_free,8,8
	.type	.Lrt_.str.22,@object               // @.str.22
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lrt_.str.22:
	.asciz	"xcc: out of memory (weak references)\n"
	.size	.Lrt_.str.22, 38

	.type	xt_wtab_used,@object            // @xt_wtab_used
	.local	xt_wtab_used
	.comm	xt_wtab_used,8,8
	.type	xt_wtab_cap,@object             // @xt_wtab_cap
	.local	xt_wtab_cap
	.comm	xt_wtab_cap,8,8
	.type	xt_wtab,@object                 // @xt_wtab
	.local	xt_wtab
	.comm	xt_wtab,8,8
	.type	.Lrt_.str.23,@object               // @.str.23
.Lrt_.str.23:
	.asciz	"%.*f"
	.size	.Lrt_.str.23, 5

	.type	xt_cf_lk,@object                // @xt_cf_lk
	.local	xt_cf_lk
	.comm	xt_cf_lk,4,4
	.ident	"Android (12027248, +pgo, -bolt, +lto, -mlgo, based on r522817) clang version 18.0.1 (https://android.googlesource.com/toolchain/llvm-project d8003a456d14a3deb8054cdaa529ffbf02d9b262)"
	.section	".note.GNU-stack","",@progbits
