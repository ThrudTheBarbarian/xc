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

@ libxtgen-arm9.s — GENERATED, do not edit.
@
@ Compiled ONCE from support/arm9/runtime/libxt-pic.c so a build needs no C
@ compiler: the arrangement rtgen-linux.s already has on x86-64. Our own
@ assembler reads it back byte-identically to arm-none-eabi-as.
@
@ Regenerate with:
@   arm-none-eabi-gcc -mcpu=cortex-a9 -mfloat-abi=softfp -mfpu=vfpv3 -O2 \
@       -mword-relocations -S -I support/arm9/runtime \
@       -o support/arm9/runtime/libxtgen-arm9.s support/arm9/runtime/libxt-pic.c
@
@ TWO flags are load-bearing and neither is an optimisation:
@   -mword-relocations  keeps gcc off movw/movt symbol pairs, which need
@                       R_ARM_MOVW_ABS_NC — a relocation the XTOS loader
@                       cannot express. It uses a literal pool instead,
@                       which relocates as R_ARM_RELATIVE like everything
@                       else.
@   NOT -fPIC           the GOT idioms that produces are gcc's own; our
@                       linker makes an ET_DYN out of absolute words by
@                       emitting R_ARM_RELATIVE itself, which is exactly
@                       what the xtc back end's --pic mode does.
	.cpu cortex-a9
	.arch armv7-a
	.fpu vfpv3
	.arch_extension mp
	.arch_extension sec
	.eabi_attribute 20, 1
	.eabi_attribute 21, 1
	.eabi_attribute 23, 3
	.eabi_attribute 24, 1
	.eabi_attribute 25, 1
	.eabi_attribute 26, 1
	.eabi_attribute 30, 2
	.eabi_attribute 34, 1
	.eabi_attribute 18, 4
	.file	"libxt-pic.c"
	.text
	.align	2
	.syntax unified
	.arm
	.type	xt_lock, %function
xt_lock:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r1, #1
	mov	r3, r0
	b	.L4
.L2:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r1, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	beq	.L15
.L4:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r2, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	beq	.L2
	str	r7, [sp, #-4]!
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
	mov	ip, #2
.L6:
	.syntax divided
@ 131 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r1, [r3]
@ 0 "" 2
@ 132 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, ip, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L6
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, #0
	mov	r7, #276
	mov	r0, r3
	mov	r1, #2
	beq	.L16
	mvn	r2, #0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	b	.L6
.L15:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
.L16:
	ldr	r7, [sp], #4
	bx	lr
	.size	xt_lock, .-xt_lock
	.align	2
	.syntax unified
	.arm
	.type	xt_thread_entry, %function
xt_thread_entry:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, lr}
	ldrd	r4, [r0]
	bl	free
	cmp	r4, #0
	popeq	{r4, r5, r6, pc}
	mov	r0, r5
	mov	r3, r4
	pop	{r4, r5, r6, lr}
	bx	r3	@ indirect register sibling call
	.size	xt_thread_entry, .-xt_thread_entry
	.align	2
	.global	_exit
	.syntax unified
	.arm
	.type	_exit, %function
_exit:
	@ Volatile: function does not return.
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	movw	r7, #257
	.syntax divided
@ 45 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
.L21:
	b	.L21
	.size	_exit, .-_exit
	.align	2
	.global	_xtc_dealloc_get
	.syntax unified
	.arm
	.type	_xtc_dealloc_get, %function
_xtc_dealloc_get:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r0, [r0, #-12]
	bx	lr
	.size	_xtc_dealloc_get, .-_xtc_dealloc_get
	.align	2
	.global	_xtc_dealloc_set
	.syntax unified
	.arm
	.type	_xtc_dealloc_set, %function
_xtc_dealloc_set:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r1, [r0, #-12]
	bx	lr
	.size	_xtc_dealloc_set, .-_xtc_dealloc_set
	.align	2
	.global	_xt_clk_reset
	.syntax unified
	.arm
	.type	_xt_clk_reset, %function
_xt_clk_reset:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L26
	mov	r2, #0
	str	r2, [r3]
	bx	lr
.L27:
	.align	2
.L26:
	.word	.LANCHOR0
	.size	_xt_clk_reset, .-_xt_clk_reset
	.align	2
	.global	_xt_clk_ticks
	.syntax unified
	.arm
	.type	_xt_clk_ticks, %function
_xt_clk_ticks:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L29
	ldr	r0, [r3]
	add	r0, r0, #1000
	str	r0, [r3]
	bx	lr
.L30:
	.align	2
.L29:
	.word	.LANCHOR0
	.size	_xt_clk_ticks, .-_xt_clk_ticks
	.align	2
	.global	_xt_clk_delay
	.syntax unified
	.arm
	.type	_xt_clk_delay, %function
_xt_clk_delay:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r2, .L32
	mov	r1, #1000
	ldr	r3, [r2]
	mla	r3, r1, r0, r3
	str	r3, [r2]
	bx	lr
.L33:
	.align	2
.L32:
	.word	.LANCHOR0
	.size	_xt_clk_delay, .-_xt_clk_delay
	.align	2
	.global	_xt_file_open
	.syntax unified
	.arm
	.type	_xt_file_open, %function
_xt_file_open:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r1, #0
	str	r7, [sp, #-4]!
	beq	.L35
	ldrb	r3, [r1]	@ zero_extendqisi2
	cmp	r3, #114
	moveq	r1, #0
	beq	.L35
	movw	r2, #521
	cmp	r3, #97
	movw	r1, #1537
	moveq	r1, r2
.L35:
	mov	r7, #768
	mov	r2, #0
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_open, .-_xt_file_open
	.align	2
	.global	_xt_file_read
	.syntax unified
	.arm
	.type	_xt_file_read, %function
_xt_file_read:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	movw	r7, #770
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_read, .-_xt_file_read
	.align	2
	.global	_xt_file_write
	.syntax unified
	.arm
	.type	_xt_file_write, %function
_xt_file_write:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	movw	r7, #771
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_write, .-_xt_file_write
	.align	2
	.global	_xt_file_close
	.syntax unified
	.arm
	.type	_xt_file_close, %function
_xt_file_close:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r1, #0
	str	r7, [sp, #-4]!
	mov	r2, r1
	movw	r7, #769
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_close, .-_xt_file_close
	.align	2
	.global	pipe
	.syntax unified
	.arm
	.type	pipe, %function
pipe:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r1, #0
	str	r7, [sp, #-4]!
	mov	r2, r1
	movw	r7, #783
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	pipe, .-pipe
	.align	2
	.global	poll
	.syntax unified
	.arm
	.type	poll, %function
poll:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	movw	r7, #1283
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	poll, .-poll
	.align	2
	.global	_xt_file_size
	.syntax unified
	.arm
	.type	_xt_file_size, %function
_xt_file_size:
	@ args = 0, pretend = 0, frame = 16
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	sub	sp, sp, #20
	movw	r7, #773
	add	r1, sp, #4
	mov	r2, #0
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, r2
	ldreq	r0, [sp, #8]
	mvnne	r0, #0
	add	sp, sp, #20
	@ sp needed
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_size, .-_xt_file_size
	.align	2
	.global	_xt_file_exists
	.syntax unified
	.arm
	.type	_xt_file_exists, %function
_xt_file_exists:
	@ args = 0, pretend = 0, frame = 16
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	sub	sp, sp, #20
	movw	r7, #773
	add	r1, sp, #4
	mov	r2, #0
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	clz	r0, r0
	lsr	r0, r0, #5
	add	sp, sp, #20
	@ sp needed
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_exists, .-_xt_file_exists
	.align	2
	.global	_xt_file_exists_exact
	.syntax unified
	.arm
	.type	_xt_file_exists_exact, %function
_xt_file_exists_exact:
	@ args = 0, pretend = 0, frame = 16
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	sub	sp, sp, #20
	movw	r7, #773
	add	r1, sp, #4
	mov	r2, #0
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	clz	r0, r0
	lsr	r0, r0, #5
	add	sp, sp, #20
	@ sp needed
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_file_exists_exact, .-_xt_file_exists_exact
	.align	2
	.global	_xt_mkdir
	.syntax unified
	.arm
	.type	_xt_mkdir, %function
_xt_mkdir:
	@ args = 0, pretend = 0, frame = 16
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	str	r7, [sp, #-4]!
	mov	r3, r0
	sub	sp, sp, #20
	movw	r7, #779
	mov	r1, #448
	mov	r2, #0
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, r2
	moveq	r0, #1
	beq	.L58
	movw	r7, #773
	mov	r0, r3
	add	r1, sp, #4
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, r2
	ldreq	r0, [sp, #4]
	movne	r0, r2
	andeq	r0, r0, #61440
	subeq	r0, r0, #16384
	clzeq	r0, r0
	lsreq	r0, r0, #5
.L58:
	add	sp, sp, #20
	@ sp needed
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_mkdir, .-_xt_mkdir
	.align	2
	.global	_xt_capture_args
	.syntax unified
	.arm
	.type	_xt_capture_args, %function
_xt_capture_args:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L64
	strd	r0, [r3, #4]
	bx	lr
.L65:
	.align	2
.L64:
	.word	.LANCHOR0
	.size	_xt_capture_args, .-_xt_capture_args
	.align	2
	.global	_xt_argc
	.syntax unified
	.arm
	.type	_xt_argc, %function
_xt_argc:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L67
	ldr	r0, [r3, #4]
	bx	lr
.L68:
	.align	2
.L67:
	.word	.LANCHOR0
	.size	_xt_argc, .-_xt_argc
	.section	.rodata.str1.4,"aMS",%progbits,1
	.align	2
.LC0:
	.ascii	"\000"
	.text
	.align	2
	.global	_xt_argv
	.syntax unified
	.arm
	.type	_xt_argv, %function
_xt_argv:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	blt	.L73
	ldr	r3, .L74
	ldr	r2, [r3, #4]
	cmp	r2, r0
	ble	.L73
	ldr	r3, [r3, #8]
	cmp	r3, #0
	beq	.L73
	ldr	r0, [r3, r0, lsl #2]
	bx	lr
.L73:
	ldr	r0, .L74+4
	bx	lr
.L75:
	.align	2
.L74:
	.word	.LANCHOR0
	.word	.LC0
	.size	_xt_argv, .-_xt_argv
	.align	2
	.global	_xt_exit
	.syntax unified
	.arm
	.type	_xt_exit, %function
_xt_exit:
	@ Volatile: function does not return.
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r1, #0
	str	r7, [sp, #-4]!
	mov	r2, r1
	movw	r7, #257
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
.L77:
	b	.L77
	.size	_xt_exit, .-_xt_exit
	.align	2
	.global	_xt_threads_multi
	.syntax unified
	.arm
	.type	_xt_threads_multi, %function
_xt_threads_multi:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L80
	ldr	r0, [r3, #12]
	bx	lr
.L81:
	.align	2
.L80:
	.word	.LANCHOR0
	.size	_xt_threads_multi, .-_xt_threads_multi
	.align	2
	.global	_xt_thread_create
	.syntax unified
	.arm
	.type	_xt_thread_create, %function
_xt_thread_create:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r7, lr}
	subs	r4, r0, #0
	beq	.L91
	ldr	r3, .L92
	mov	r2, #1
	mov	r0, #8
	mov	r5, r1
	str	r2, [r3, #12]
	bl	malloc
	subs	r1, r0, #0
	beq	.L91
	ldr	r0, .L92+4
	movw	r7, #270
	strd	r4, [r1]
	mov	r2, #0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, #0
	popgt	{r4, r5, r7, pc}
	mov	r0, r1
	bl	free
.L91:
	mov	r0, #0
	pop	{r4, r5, r7, pc}
.L93:
	.align	2
.L92:
	.word	.LANCHOR0
	.word	xt_thread_entry
	.size	_xt_thread_create, .-_xt_thread_create
	.align	2
	.global	_xt_thread_join
	.syntax unified
	.arm
	.type	_xt_thread_join, %function
_xt_thread_join:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	beq	.L96
	mov	r1, #0
	str	r7, [sp, #-4]!
	mov	r2, r1
	mov	r7, #272
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	subs	r0, r0, r1
	ldr	r7, [sp], #4
	movne	r0, #1
	rsb	r0, r0, #0
	bx	lr
.L96:
	mvn	r0, #0
	bx	lr
	.size	_xt_thread_join, .-_xt_thread_join
	.align	2
	.global	_xt_thread_detach
	.syntax unified
	.arm
	.type	_xt_thread_detach, %function
_xt_thread_detach:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	mov	r1, #0
	str	r7, [sp, #-4]!
	mov	r2, r1
	movw	r7, #273
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_thread_detach, .-_xt_thread_detach
	.align	2
	.global	_xt_thread_yield
	.syntax unified
	.arm
	.type	_xt_thread_yield, %function
_xt_thread_yield:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r0, #0
	str	r7, [sp, #-4]!
	mov	r1, r0
	movw	r7, #1026
	mov	r2, r0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_thread_yield, .-_xt_thread_yield
	.align	2
	.global	_xt_thread_sleep_ms
	.syntax unified
	.arm
	.type	_xt_thread_sleep_ms, %function
_xt_thread_sleep_ms:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r3, #1000
	mov	r1, #0
	str	r7, [sp, #-4]!
	mul	r0, r3, r0
	movw	r7, #1026
	mov	r2, r1
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_thread_sleep_ms, .-_xt_thread_sleep_ms
	.align	2
	.global	_xt_thread_self_id
	.syntax unified
	.arm
	.type	_xt_thread_self_id, %function
_xt_thread_self_id:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r0, #0
	str	r7, [sp, #-4]!
	mov	r1, r0
	movw	r7, #274
	mov	r2, r0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, #0
	ldr	r7, [sp], #4
	addgt	r0, r0, #1
	movle	r0, #1
	bx	lr
	.size	_xt_thread_self_id, .-_xt_thread_self_id
	.align	2
	.global	_xt_thread_cpu_count
	.syntax unified
	.arm
	.type	_xt_thread_cpu_count, %function
_xt_thread_cpu_count:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r0, #1
	bx	lr
	.size	_xt_thread_cpu_count, .-_xt_thread_cpu_count
	.align	2
	.global	_xt_rt_lock
	.syntax unified
	.arm
	.type	_xt_rt_lock, %function
_xt_rt_lock:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r0, .L121
	ldr	r3, [r0, #12]
	cmp	r3, #0
	bxeq	lr
	add	r0, r0, #16
	b	xt_lock
.L122:
	.align	2
.L121:
	.word	.LANCHOR0
	.size	_xt_rt_lock, .-_xt_rt_lock
	.align	2
	.global	_xt_rt_unlock
	.syntax unified
	.arm
	.type	_xt_rt_unlock, %function
_xt_rt_unlock:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L133
	ldr	r2, [r3, #12]
	cmp	r2, #0
	bxeq	lr
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, #0
	add	r3, r3, #16
.L126:
	.syntax divided
@ 131 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r1, [r3]
@ 0 "" 2
@ 132 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L126
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, #2
	bxne	lr
	str	r7, [sp, #-4]!
	mov	r1, #1
	ldr	r0, .L133+4
	movw	r7, #277
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
.L134:
	.align	2
.L133:
	.word	.LANCHOR0
	.word	.LANCHOR0+16
	.size	_xt_rt_unlock, .-_xt_rt_unlock
	.align	2
	.global	_xt_mutex_new
	.syntax unified
	.arm
	.type	_xt_mutex_new, %function
_xt_mutex_new:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, lr}
	mov	r0, #4
	bl	malloc
	cmp	r0, #0
	movne	r3, #0
	strne	r3, [r0]
	pop	{r4, pc}
	.size	_xt_mutex_new, .-_xt_mutex_new
	.align	2
	.global	_xt_mutex_free
	.syntax unified
	.arm
	.type	_xt_mutex_free, %function
_xt_mutex_free:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	b	free
	.size	_xt_mutex_free, .-_xt_mutex_free
	.align	2
	.global	_xt_mutex_lock
	.syntax unified
	.arm
	.type	_xt_mutex_lock, %function
_xt_mutex_lock:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	b	xt_lock
	.size	_xt_mutex_lock, .-_xt_mutex_lock
	.align	2
	.global	_xt_mutex_unlock
	.syntax unified
	.arm
	.type	_xt_mutex_unlock, %function
_xt_mutex_unlock:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	mov	r1, #0
.L147:
	.syntax divided
@ 131 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
@ 132 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r1, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L147
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #2
	bxne	lr
	str	r7, [sp, #-4]!
	mov	r1, #1
	movw	r7, #277
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_mutex_unlock, .-_xt_mutex_unlock
	.align	2
	.global	_xt_mutex_trylock
	.syntax unified
	.arm
	.type	_xt_mutex_trylock, %function
_xt_mutex_trylock:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	mov	r2, #1
	b	.L158
.L156:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r3, r2, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #0
	beq	.L161
.L158:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #0
	beq	.L156
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, #0
	bx	lr
.L161:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, #1
	bx	lr
	.size	_xt_mutex_trylock, .-_xt_mutex_trylock
	.align	2
	.global	_xt_cond_new
	.syntax unified
	.arm
	.type	_xt_cond_new, %function
_xt_cond_new:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, lr}
	mov	r0, #4
	bl	malloc
	cmp	r0, #0
	movne	r3, #0
	strne	r3, [r0]
	pop	{r4, pc}
	.size	_xt_cond_new, .-_xt_cond_new
	.align	2
	.global	_xt_cond_free
	.syntax unified
	.arm
	.type	_xt_cond_free, %function
_xt_cond_free:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	b	free
	.size	_xt_cond_free, .-_xt_cond_free
	.align	2
	.global	_xt_cond_wait
	.syntax unified
	.arm
	.type	_xt_cond_wait, %function
_xt_cond_wait:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	cmp	r1, #0
	cmpne	r0, #0
	push	{r4, r7, lr}
	moveq	lr, #1
	movne	lr, #0
	popeq	{r4, r7, pc}
	mov	ip, r0
	mov	r3, r1
	ldr	r4, [r0]
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
.L171:
	.syntax divided
@ 131 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r1, [r3]
@ 0 "" 2
@ 132 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, lr, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L171
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, #2
	bne	.L172
	movw	r7, #277
	mov	r0, r3
	mov	r1, #1
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
.L172:
	mov	r7, #276
	mov	r0, ip
	mov	r1, r4
	mvn	r2, #0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	pop	{r4, r7, lr}
	mov	r0, r3
	b	xt_lock
	.size	_xt_cond_wait, .-_xt_cond_wait
	.align	2
	.global	_xt_cond_signal
	.syntax unified
	.arm
	.type	_xt_cond_signal, %function
_xt_cond_signal:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	str	r7, [sp, #-4]!
.L177:
	.syntax divided
@ 144 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	add	r3, r3, #1
	.syntax divided
@ 146 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L177
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	movw	r7, #277
	mov	r1, #1
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_cond_signal, .-_xt_cond_signal
	.align	2
	.global	_xt_cond_broadcast
	.syntax unified
	.arm
	.type	_xt_cond_broadcast, %function
_xt_cond_broadcast:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	str	r7, [sp, #-4]!
.L187:
	.syntax divided
@ 144 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	add	r3, r3, #1
	.syntax divided
@ 146 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L187
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	movw	r7, #277
	mvn	r1, #0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_cond_broadcast, .-_xt_cond_broadcast
	.align	2
	.global	_xt_sem_new
	.syntax unified
	.arm
	.type	_xt_sem_new, %function
_xt_sem_new:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, lr}
	mov	r4, r0
	mov	r0, #4
	bl	malloc
	cmp	r0, #0
	bicne	r3, r4, r4, asr #31
	strne	r3, [r0]
	pop	{r4, pc}
	.size	_xt_sem_new, .-_xt_sem_new
	.align	2
	.global	_xt_sem_free
	.syntax unified
	.arm
	.type	_xt_sem_free, %function
_xt_sem_free:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	b	free
	.size	_xt_sem_free, .-_xt_sem_free
	.align	2
	.global	_xt_sem_wait
	.syntax unified
	.arm
	.type	_xt_sem_wait, %function
_xt_sem_wait:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	subs	r3, r0, #0
	bxeq	lr
	ldr	r1, [r3]
	cmp	r1, #0
	ble	.L221
.L223:
	sub	r0, r1, #1
	b	.L217
.L219:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	beq	.L222
.L217:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r2, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, r2
	beq	.L219
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r1, [r3]
	cmp	r1, #0
	bgt	.L223
.L221:
	str	r7, [sp, #-4]!
.L205:
	mov	r7, #276
	mov	r0, r3
	mov	r1, #0
	mvn	r2, #0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
.L204:
	ldr	r1, [r3]
	cmp	r1, #0
	ble	.L205
	sub	r0, r1, #1
	b	.L208
.L206:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	beq	.L224
.L208:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r2, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, r2
	beq	.L206
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
	b	.L204
.L222:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
.L224:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_sem_wait, .-_xt_sem_wait
	.align	2
	.global	_xt_sem_trywait
	.syntax unified
	.arm
	.type	_xt_sem_trywait, %function
_xt_sem_trywait:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	subs	r3, r0, #0
	beq	.L228
	ldr	r1, [r3]
	cmp	r1, #0
	ble	.L228
.L230:
	sub	r0, r1, #1
	b	.L231
.L229:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	beq	.L234
.L231:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r2, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, r2
	beq	.L229
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r1, [r3]
	cmp	r1, #0
	bgt	.L230
.L228:
	mov	r0, #0
	bx	lr
.L234:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, #1
	bx	lr
	.size	_xt_sem_trywait, .-_xt_sem_trywait
	.align	2
	.global	_xt_sem_post
	.syntax unified
	.arm
	.type	_xt_sem_post, %function
_xt_sem_post:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	str	r7, [sp, #-4]!
.L237:
	.syntax divided
@ 144 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	add	r3, r3, #1
	.syntax divided
@ 146 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L237
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	movw	r7, #277
	mov	r1, #1
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r7, [sp], #4
	bx	lr
	.size	_xt_sem_post, .-_xt_sem_post
	.align	2
	.global	_xt_tls_new
	.syntax unified
	.arm
	.type	_xt_tls_new, %function
_xt_tls_new:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, .L250
.L246:
	.syntax divided
@ 144 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	add	r1, r0, #1
	.syntax divided
@ 146 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r1, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L246
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, #31
	mvngt	r0, #0
	bx	lr
.L251:
	.align	2
.L250:
	.word	.LANCHOR0+20
	.size	_xt_tls_new, .-_xt_tls_new
	.align	2
	.global	_xt_tls_set
	.syntax unified
	.arm
	.type	_xt_tls_set, %function
_xt_tls_set:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	cmp	r0, #31
	bxhi	lr
	push	{r4, r5, r6, r7, r8, lr}
	mov	r4, r0
	mov	r5, r1
	.syntax divided
@ 452 "support/arm9/runtime/xt-threads-xtos.c" 1
	mrc p15,0,r3,c13,c0,2
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #0
	mov	r6, r3
	beq	.L263
	str	r5, [r3, r4, lsl #2]
	pop	{r4, r5, r6, r7, r8, pc}
.L263:
	mov	r1, #4
	mov	r0, #32
	bl	calloc
	subs	r3, r0, #0
	popeq	{r4, r5, r6, r7, r8, pc}
	movw	r7, #275
	mov	r1, r6
	mov	r2, r6
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	str	r5, [r3, r4, lsl #2]
	pop	{r4, r5, r6, r7, r8, pc}
	.size	_xt_tls_set, .-_xt_tls_set
	.align	2
	.global	_xt_tls_get
	.syntax unified
	.arm
	.type	_xt_tls_get, %function
_xt_tls_get:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	cmp	r0, #31
	bhi	.L272
	push	{r4, r5, r7, lr}
	mov	r4, r0
	.syntax divided
@ 452 "support/arm9/runtime/xt-threads-xtos.c" 1
	mrc p15,0,r3,c13,c0,2
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #0
	mov	r5, r3
	beq	.L275
	ldr	r0, [r3, r4, lsl #2]
	pop	{r4, r5, r7, pc}
.L275:
	mov	r1, #4
	mov	r0, #32
	bl	calloc
	subs	r3, r0, #0
	beq	.L265
	movw	r7, #275
	mov	r1, r5
	mov	r2, r5
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r0, [r3, r4, lsl #2]
	pop	{r4, r5, r7, pc}
.L265:
	mov	r0, #0
	pop	{r4, r5, r7, pc}
.L272:
	mov	r0, #0
	bx	lr
	.size	_xt_tls_get, .-_xt_tls_get
	.align	2
	.global	_xt_atomic_load_i32
	.syntax unified
	.arm
	.type	_xt_atomic_load_i32, %function
_xt_atomic_load_i32:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	ldr	r0, [r0]
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
	.size	_xt_atomic_load_i32, .-_xt_atomic_load_i32
	.align	2
	.global	_xt_atomic_store_i32
	.syntax unified
	.arm
	.type	_xt_atomic_store_i32, %function
_xt_atomic_store_i32:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	str	r1, [r0]
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
	.size	_xt_atomic_store_i32, .-_xt_atomic_store_i32
	.align	2
	.global	_xt_atomic_add_i32
	.syntax unified
	.arm
	.type	_xt_atomic_add_i32, %function
_xt_atomic_add_i32:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	subs	r3, r0, #0
	beq	.L287
.L286:
	.syntax divided
@ 144 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	add	r0, r1, r0
	.syntax divided
@ 146 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r0, [r3]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L286
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
.L287:
	mov	r0, r3
	bx	lr
	.size	_xt_atomic_add_i32, .-_xt_atomic_add_i32
	.align	2
	.global	_xt_atomic_xchg_i32
	.syntax unified
	.arm
	.type	_xt_atomic_xchg_i32, %function
_xt_atomic_xchg_i32:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
.L291:
	.syntax divided
@ 131 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r2, [r0]
@ 0 "" 2
@ 132 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r3, r1, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #0
	bne	.L291
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, r2
	bx	lr
	.size	_xt_atomic_xchg_i32, .-_xt_atomic_xchg_i32
	.align	2
	.global	_xt_atomic_cas_i32
	.syntax unified
	.arm
	.type	_xt_atomic_cas_i32, %function
_xt_atomic_cas_i32:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bne	.L298
	bx	lr
.L296:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex ip, r2, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	ip, #0
	beq	.L301
.L298:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, r3
	beq	.L296
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
.L297:
	sub	r0, r1, r3
	clz	r0, r0
	lsr	r0, r0, #5
	bx	lr
.L301:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	b	.L297
	.size	_xt_atomic_cas_i32, .-_xt_atomic_cas_i32
	.align	2
	.global	_xt_atomic_load_ptr
	.syntax unified
	.arm
	.type	_xt_atomic_load_ptr, %function
_xt_atomic_load_ptr:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	ldr	r0, [r0]
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
	.size	_xt_atomic_load_ptr, .-_xt_atomic_load_ptr
	.align	2
	.global	_xt_atomic_store_ptr
	.syntax unified
	.arm
	.type	_xt_atomic_store_ptr, %function
_xt_atomic_store_ptr:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	str	r1, [r0]
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	bx	lr
	.size	_xt_atomic_store_ptr, .-_xt_atomic_store_ptr
	.align	2
	.global	_xt_atomic_cas_ptr
	.syntax unified
	.arm
	.type	_xt_atomic_cas_ptr, %function
_xt_atomic_cas_ptr:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bne	.L314
	bx	lr
.L312:
	.syntax divided
@ 118 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex ip, r2, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	ip, #0
	beq	.L317
.L314:
	.syntax divided
@ 112 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r0]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r1, r3
	beq	.L312
	.syntax divided
@ 115 "support/arm9/runtime/xt-threads-xtos.c" 1
	clrex
@ 0 "" 2
	.arm
	.syntax unified
.L313:
	sub	r0, r1, r3
	clz	r0, r0
	lsr	r0, r0, #5
	bx	lr
.L317:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	b	.L313
	.size	_xt_atomic_cas_ptr, .-_xt_atomic_cas_ptr
	.align	2
	.global	_xtc_sinit_run
	.syntax unified
	.arm
	.type	_xtc_sinit_run, %function
_xtc_sinit_run:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, r7, r8, r9, r10, lr}
	subs	r4, r0, #0
	popeq	{r4, r5, r6, r7, r8, r9, r10, pc}
	mov	r8, r1
	mov	r9, r2
	ldr	r10, .L362
	ldr	r3, [r10, #12]
	add	r5, r10, #16
	add	r6, r10, #156
	cmp	r3, #0
	bne	.L358
.L321:
	ldrb	r0, [r4]	@ zero_extendqisi2
	cmp	r0, #2
	beq	.L337
.L322:
	cmp	r0, #0
	beq	.L359
	mov	r0, #0
	movw	r7, #274
	mov	r1, r0
	mov	r2, r0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r1, [r10, #24]
	cmp	r0, #0
	addgt	ip, r0, #1
	movle	ip, #1
	cmp	r1, #0
	ble	.L329
	ldr	r0, .L362+4
	mov	r3, #0
	b	.L332
.L330:
	add	r3, r3, #1
	cmp	r3, r1
	beq	.L329
.L332:
	ldr	r2, [r0], #4
	cmp	r2, r4
	bne	.L330
	ldr	r2, [r6, r3, lsl #2]
	cmp	r2, ip
	bne	.L330
	ldr	r3, [r10, #12]
	cmp	r3, #0
	popeq	{r4, r5, r6, r7, r8, r9, r10, pc}
	mov	ip, #1
.L340:
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	mov	r1, #0
.L333:
	.syntax divided
@ 131 "support/arm9/runtime/xt-threads-xtos.c" 1
	ldrex r3, [r5]
@ 0 "" 2
@ 132 "support/arm9/runtime/xt-threads-xtos.c" 1
	strex r2, r1, [r5]
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r2, #0
	bne	.L333
	.syntax divided
@ 104 "support/arm9/runtime/xt-threads-xtos.c" 1
	dmb ish
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r3, #2
	bne	.L334
	movw	r7, #277
	mov	r0, r5
	mov	r1, #1
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
.L334:
	cmp	ip, #0
	popne	{r4, r5, r6, r7, r8, r9, r10, pc}
.L341:
	mov	r0, #0
	movw	r7, #1026
	mov	r1, r0
	mov	r2, r0
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r3, [r10, #12]
	cmp	r3, #0
	beq	.L321
.L358:
	mov	r0, r5
	bl	xt_lock
	ldrb	r0, [r4]	@ zero_extendqisi2
	cmp	r0, #2
	bne	.L322
.L337:
	pop	{r4, r5, r6, r7, r8, r9, r10, lr}
	b	_xt_rt_unlock
.L329:
	ldr	r3, [r10, #12]
	cmp	r3, #0
	beq	.L341
	mov	ip, #0
	b	.L340
.L359:
	ldr	r2, [r10, #24]
	mov	r3, #1
	strb	r3, [r4]
	cmp	r2, #31
	ble	.L360
.L324:
	bl	_xt_rt_unlock
	cmp	r8, #0
	beq	.L327
	mov	r0, r9
	blx	r8
.L327:
	ldr	r3, [r10, #12]
	cmp	r3, #0
	bne	.L361
.L336:
	ldr	r0, [r10, #24]
	mov	r3, #2
	strb	r3, [r4]
	cmp	r0, #0
	ble	.L337
	ldr	r2, .L362+4
	mov	r3, #0
	b	.L339
.L338:
	add	r3, r3, #1
	cmp	r0, r3
	beq	.L337
.L339:
	ldr	r1, [r2], #4
	cmp	r1, r4
	bne	.L338
	sub	r0, r0, #1
	add	r3, r10, r3, lsl #2
	add	r2, r10, r0, lsl #2
	str	r0, [r10, #24]
	pop	{r4, r5, r6, r7, r8, r9, r10, lr}
	ldr	r1, [r2, #28]
	ldr	r2, [r2, #156]
	str	r1, [r3, #28]
	str	r2, [r3, #156]
	b	_xt_rt_unlock
.L360:
	lsl	ip, r2, #2
	movw	r7, #274
	mov	r1, r0
	add	lr, r10, ip
	mov	r2, r0
	str	r4, [lr, #28]
	.syntax divided
@ 87 "support/arm9/runtime/xt-threads-xtos.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	cmp	r0, #0
	add	r2, r10, ip
	addgt	r3, r0, r3
	str	r3, [r2, #156]
	ldr	r3, [r10, #24]
	add	r3, r3, #1
	str	r3, [r10, #24]
	b	.L324
.L361:
	ldr	r0, .L362+8
	bl	xt_lock
	b	.L336
.L363:
	.align	2
.L362:
	.word	.LANCHOR0
	.word	.LANCHOR0+28
	.word	.LANCHOR0+16
	.size	_xtc_sinit_run, .-_xtc_sinit_run
	.align	2
	.global	_xt_thread_exiting
	.syntax unified
	.arm
	.type	_xt_thread_exiting, %function
_xt_thread_exiting:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	bx	lr
	.size	_xt_thread_exiting, .-_xt_thread_exiting
	.align	2
	.global	_xt_div_zero
	.syntax unified
	.arm
	.type	_xt_div_zero, %function
_xt_div_zero:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r7, lr}
	mov	r4, r0
	ldrb	ip, [r0]	@ zero_extendqisi2
	cmp	ip, #0
	beq	.L366
	mov	r3, r0
	rsb	lr, r0, #1
.L367:
	add	ip, lr, r3
	ldrb	r2, [r3, #1]!	@ zero_extendqisi2
	cmp	r2, #0
	bne	.L367
.L366:
	ldr	r1, .L371
	movw	r7, #771
	mov	r0, #2
	mov	r2, #5
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, #2
	mov	r1, r4
	mov	r2, ip
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	ldr	r1, .L371+4
	mov	r0, #2
	mov	r2, #27
	.syntax divided
@ 124 "support/arm9/runtime/libxt-pic.c" 1
	svc #1
@ 0 "" 2
	.arm
	.syntax unified
	mov	r0, #70
	bl	_xt_exit
.L372:
	.align	2
.L371:
	.word	.LANCHOR1
	.word	.LANCHOR1+8
	.size	_xt_div_zero, .-_xt_div_zero
	.global	_xt_threads_active
	.section	.rodata
	.align	2
	.set	.LANCHOR1,. + 0
	.type	head.1, %object
	.size	head.1, 6
head.1:
	.ascii	"xcc: \000"
	.space	2
	.type	tail.0, %object
	.size	tail.0, 28
tail.0:
	.ascii	": integer division by zero\012\000"
	.bss
	.align	2
	.set	.LANCHOR0,. + 0
	.type	xt_ticks, %object
	.size	xt_ticks, 4
xt_ticks:
	.space	4
	.type	xt_argc, %object
	.size	xt_argc, 4
xt_argc:
	.space	4
	.type	xt_argv, %object
	.size	xt_argv, 4
xt_argv:
	.space	4
	.type	_xt_threads_active, %object
	.size	_xt_threads_active, 4
_xt_threads_active:
	.space	4
	.type	xt_rt_lock_obj, %object
	.size	xt_rt_lock_obj, 4
xt_rt_lock_obj:
	.space	4
	.type	xt_tls_next, %object
	.size	xt_tls_next, 4
xt_tls_next:
	.space	4
	.type	xt_sinit_n, %object
	.size	xt_sinit_n, 4
xt_sinit_n:
	.space	4
	.type	xt_sinit_flag, %object
	.size	xt_sinit_flag, 128
xt_sinit_flag:
	.space	128
	.type	xt_sinit_owner, %object
	.size	xt_sinit_owner, 128
xt_sinit_owner:
	.space	128
	.ident	"GCC: (GNU Arm Embedded Toolchain 10.3-2021.10) 10.3.1 20210824 (release)"
