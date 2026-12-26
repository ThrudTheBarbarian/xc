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

@ rtgen-arm9.s — GENERATED, do not edit.
@
@ Compiled ONCE from support/arm9/runtime/rt-arm9.c so a build needs no C
@ compiler: the arrangement rtgen-linux.s already has on x86-64. Our own
@ assembler reads it back byte-identically to arm-none-eabi-as.
@
@ Regenerate with:
@   arm-none-eabi-gcc -mcpu=cortex-a9 -mfloat-abi=softfp -mfpu=vfpv3 -O2 \
@       -mword-relocations -S -I support/arm9/runtime \
@       -o support/arm9/runtime/rtgen-arm9.s support/arm9/runtime/rt-arm9.c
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
	.file	"rt-arm9.c"
	.text
	.align	2
	.syntax unified
	.arm
	.type	xt_ca_pages, %function
xt_ca_pages:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, r7, r8, r9, r10, lr}
	mov	r5, r0
	ldr	r6, .L27
	mov	r4, r6
	b	.L2
.L6:
	ldr	r3, [r4, #4]
	cmp	r5, r3
	bls	.L24
.L2:
	mov	r1, r4
	ldr	r4, [r4]
	cmp	r4, #0
	bne	.L6
	ldr	r7, [r6, #4]
	cmp	r7, #0
	ble	.L7
	ldr	r2, .L27+4
	mov	r3, r4
	add	r1, r2, #64
	b	.L9
.L8:
	add	r3, r3, #1
	cmp	r3, r7
	beq	.L25
.L9:
	ldr	r0, [r2], #4
	ldr	lr, [r1], #4
	add	ip, r0, r5
	cmp	ip, lr, lsr #12
	bhi	.L8
	add	r3, r6, r3, lsl #2
	ldr	r4, [r3, #136]
	str	ip, [r3, #8]
	add	r4, r4, r0, lsl #12
.L1:
	mov	r0, r4
	pop	{r4, r5, r6, r7, r8, r9, r10, pc}
.L24:
	ldr	ip, [r4]
	lslcc	r2, r5, #12
	lslcs	r2, r5, #12
	subcc	r3, r3, r5
	strcc	ip, [r4, r5, lsl #12]
	addcc	ip, r4, r2
	strcc	r3, [ip, #4]
	cmp	r2, #0
	str	ip, [r1]
	beq	.L1
	mov	r1, #0
	mov	r0, r4
	bl	memset
	mov	r0, r4
	pop	{r4, r5, r6, r7, r8, r9, r10, pc}
.L25:
	cmp	r7, #16
	beq	.L1
.L7:
	cmp	r5, #256
	mov	r1, #4
	movcs	r9, r5
	movcc	r9, #256
	mov	r0, r9
	add	r9, r9, #1
	lsl	r9, r9, #12
	bl	calloc
	mov	r1, r9
	mov	r8, r0
	mov	r0, #1
	bl	calloc
	cmp	r0, #0
	cmpne	r8, #0
	mov	r10, r0
	moveq	r2, #1
	movne	r2, #0
	beq	.L26
	add	r3, r0, #4080
	lsl	r4, r7, #2
	add	r3, r3, #15
	bic	r3, r3, #4080
	cmp	r7, #0
	add	r0, r6, r4
	sub	r1, r9, #4096
	bic	r3, r3, #15
	str	r8, [r0, #200]
	add	ip, r3, r1
	str	r2, [r0, #8]
	str	r3, [r0, #136]
	str	r1, [r0, #72]
	ble	.L11
	ldr	r1, .L27+8
	sub	r0, r1, #64
	add	r8, r4, r1
.L12:
	ldr	r2, [r1], #4
	ldr	lr, [r0], #4
	cmp	r3, r2
	movcs	r3, r2
	add	r2, r2, lr
	cmp	ip, r2
	movcc	ip, r2
	cmp	r8, r1
	bne	.L12
	sub	r1, ip, r3
.L11:
	ldr	r0, .L27+12
	add	r7, r7, #1
	add	r2, r6, r4
	str	r3, [r0, r7, lsl #3]
	add	r3, r0, r7, lsl #3
	str	r1, [r3, #4]
	dmb	ish
	ldr	r1, .L27+16
	str	r7, [r6, #4]
	dmb	ish
	str	r3, [r1]
	ldr	r4, [r2, #136]
	str	r5, [r2, #8]
	mov	r0, r4
	pop	{r4, r5, r6, r7, r8, r9, r10, pc}
.L26:
	mov	r0, r8
	bl	free
	mov	r0, r10
	bl	free
	b	.L1
.L28:
	.align	2
.L27:
	.word	.LANCHOR0
	.word	.LANCHOR0+8
	.word	.LANCHOR0+136
	.word	.LANCHOR0+264
	.word	.LANCHOR1
	.size	xt_ca_pages, .-xt_ca_pages
	.global	__aeabi_uidiv
	.align	2
	.syntax unified
	.arm
	.type	xt_ca_array, %function
xt_ca_array:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, lr}
	ldr	r6, .L43
	ldr	r5, [r6, #4]
	dmb	ish
	cmp	r5, #0
	ble	.L36
	add	ip, r6, #136
	add	r1, r6, #72
	mov	r3, #0
	b	.L33
.L31:
	add	r3, r3, #1
	cmp	r5, r3
	beq	.L36
.L33:
	ldr	r4, [ip], #4
	ldr	lr, [r1], #4
	sub	r2, r0, r4
	cmp	r2, lr
	bcs	.L31
	add	r3, r6, r3, lsl #2
	lsr	r1, r2, #12
	ldr	ip, [r3, #200]
	ldr	r1, [ip, r1, lsl #2]
	cmp	r1, #0
	beq	.L36
	blt	.L42
	sub	r1, r1, #1
	add	r4, r4, r1, lsl #12
	add	r0, r4, #24
	pop	{r4, r5, r6, pc}
.L36:
	mov	r0, #0
	pop	{r4, r5, r6, pc}
.L42:
	bic	r2, r2, #4080
	bic	r5, r1, #-2147483648
	bic	r2, r2, #15
	mov	r1, r5
	add	r4, r2, r4
	sub	r0, r0, r4
	bl	__aeabi_uidiv
	mla	r4, r5, r0, r4
	add	r0, r4, #24
	pop	{r4, r5, r6, pc}
.L44:
	.align	2
.L43:
	.word	.LANCHOR0
	.size	xt_ca_array, .-xt_ca_array
	.align	2
	.global	_xtc_count
	.syntax unified
	.arm
	.type	_xtc_count, %function
_xtc_count:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldrh	r0, [r0, #-16]
	bx	lr
	.size	_xtc_count, .-_xtc_count
	.section	.rodata.str1.4,"aMS",%progbits,1
	.align	2
.LC0:
	.ascii	"xcc: new: %lu elements of %lu bytes is past 4 GB\012"
	.ascii	"\000"
	.align	2
.LC1:
	.ascii	"xcc: out of memory (%lu x %lu bytes)\012\000"
	.text
	.align	2
	.global	_xtc_alloc
	.syntax unified
	.arm
	.type	_xtc_alloc, %function
_xtc_alloc:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, lr}
	subs	r4, r1, #0
	mov	r5, r0
	mov	r6, r2
	beq	.L47
	umull	r2, r3, r4, r0
	cmp	r3, #0
	ldrne	r0, .L60
	ldrne	r1, .L60+4
	bne	.L58
.L47:
	mul	r1, r5, r4
	mov	r0, #1
	cmp	r1, #256
	movcc	r1, #256
	add	r1, r1, #24
	bl	calloc
	cmp	r0, #0
	beq	.L59
	movw	r3, #20290
	mov	r2, #0
	movt	r3, 22612
	str	r4, [r0, #4]
	str	r3, [r0]
	mov	r3, #1
	str	r5, [r0, #8]
	add	r0, r0, #24
	str	r6, [r0, #-12]
	str	r2, [r0, #-8]
	strh	r3, [r0, #-2]	@ movhi
	pop	{r4, r5, r6, pc}
.L59:
	ldr	r0, .L60
	ldr	r1, .L60+8
.L58:
	ldr	r0, [r0]
	mov	r3, r4
	mov	r2, r5
	ldr	r0, [r0, #12]
	bl	fprintf
	bl	abort
.L61:
	.align	2
.L60:
	.word	_impure_ptr
	.word	.LC0
	.word	.LC1
	.size	_xtc_alloc, .-_xtc_alloc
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
	.global	_xtc_alloc_usable
	.syntax unified
	.arm
	.type	_xtc_alloc_usable, %function
_xtc_alloc_usable:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, [r0, #-16]
	ldr	r0, [r0, #-20]
	mul	r0, r0, r3
	bx	lr
	.size	_xtc_alloc_usable, .-_xtc_alloc_usable
	.align	2
	.global	_xtc_alloc_classarray
	.syntax unified
	.arm
	.type	_xtc_alloc_classarray, %function
_xtc_alloc_classarray:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, r7, r8, r9, r10, lr}
	mul	r9, r1, r0
	ldr	r7, .L110
	mov	r6, r1
	mov	r8, r2
	mov	r5, r0
	mov	r2, #1
	cmp	r9, #16
	add	r3, r7, #400
	movcc	r9, #16
	add	r1, r9, #24
.L106:
	ldrex	r4, [r3]
	strex	r0, r2, [r3]
	cmp	r0, #0
	bne	.L106
	cmp	r4, #0
	dmb	ish
	bne	.L106
	cmp	r1, #2048
	bhi	.L67
	cmp	r1, #16
	bls	.L68
	mov	r3, #16
.L69:
	lsl	r3, r3, #1
	add	r4, r4, #1
	cmp	r1, r3
	bhi	.L69
	add	r2, r7, r4, lsl #2
	mov	r9, #16
	lsl	r9, r9, r4
	ldr	r3, [r2, #404]
	cmp	r3, #0
	beq	.L70
	ldr	r1, [r3]
	cmp	r9, #0
	str	r1, [r2, #404]
	beq	.L71
.L84:
	cmp	r9, #0
	mov	r0, r3
	movne	r2, r9
	moveq	r2, #1
	mov	r1, #0
	bl	memset
	mov	r3, r0
.L71:
	movw	r1, #20290
	mov	r2, #0
	movt	r1, 22612
	dmb	ish
	str	r2, [r7, #400]
	add	r0, r3, #24
	str	r1, [r3]
	mov	r1, #1
	str	r6, [r3, #4]
	str	r5, [r3, #8]
	str	r8, [r3, #12]
	str	r2, [r3, #16]
	strh	r1, [r3, #22]	@ movhi
	pop	{r4, r5, r6, r7, r8, r9, r10, pc}
.L67:
	add	r9, r9, #4096
	add	r9, r9, #23
	lsr	r9, r9, #12
	mov	r0, r9
	bl	xt_ca_pages
	subs	r3, r0, #0
	beq	.L78
	ldr	lr, [r7, #4]
	dmb	ish
	cmp	lr, #0
	ble	.L79
	ldr	r1, .L110+4
	sub	r0, r1, #64
	b	.L81
.L108:
	add	r4, r4, #1
	cmp	lr, r4
	beq	.L79
.L81:
	ldr	r2, [r1], #4
	ldr	ip, [r0], #4
	sub	r2, r3, r2
	cmp	r2, ip
	bcs	.L108
.L80:
	cmp	r9, #0
	lsr	r2, r2, #12
	beq	.L71
	add	r4, r7, r4, lsl #2
	add	r9, r9, r2
	ldr	r1, [r4, #200]
	add	r9, r1, r9, lsl #2
	add	r1, r1, r2, lsl #2
	add	r2, r2, #1
.L82:
	str	r2, [r1], #4
	cmp	r9, r1
	bne	.L82
	b	.L71
.L78:
	mov	r3, #0
	dmb	ish
	mov	r2, r8
	mov	r1, r6
	mov	r0, r5
	str	r3, [r7, #400]
	pop	{r4, r5, r6, r7, r8, r9, r10, lr}
	b	_xtc_alloc
.L70:
	mov	r0, #1
	bl	xt_ca_pages
	subs	r3, r0, #0
	beq	.L78
	ldr	r10, [r7, #4]
	dmb	ish
	cmp	r10, #0
	ble	.L73
	ldr	r0, .L110+4
	mov	r1, #0
	sub	ip, r0, #64
	b	.L75
.L109:
	add	r1, r1, #1
	cmp	r10, r1
	beq	.L73
.L75:
	ldr	r2, [r0], #4
	ldr	lr, [ip], #4
	sub	r2, r3, r2
	cmp	r2, lr
	bcs	.L109
.L74:
	add	r1, r7, r1, lsl #2
	add	ip, r3, #4096
	lsr	r2, r2, #12
	orr	r10, r9, #-2147483648
	ldr	lr, [r1, #200]
	add	r1, r3, r9
	add	r0, r1, r9
	cmp	ip, r0
	str	r10, [lr, r2, lsl #2]
	bcc	.L71
	lsl	r4, r4, #2
	mov	r2, r1
	add	r1, r7, r4
	ldr	r1, [r1, #404]
.L76:
	add	r0, r0, r9
	mov	lr, r1
	cmp	ip, r0
	mov	r1, r2
	str	lr, [r2], r9
	bcs	.L76
	add	r4, r7, r4
	str	r1, [r4, #404]
	b	.L71
.L79:
	ldr	r2, [r7, #200]
	mov	r4, #16
	sub	r2, r3, r2
	b	.L80
.L68:
	ldr	r3, [r7, #404]
	cmp	r3, #0
	moveq	r4, r3
	moveq	r9, #16
	beq	.L70
	ldr	r2, [r3]
	mov	r9, #16
	str	r2, [r7, #404]
	b	.L84
.L73:
	ldr	r2, [r7, #200]
	mov	r1, #16
	sub	r2, r3, r2
	b	.L74
.L111:
	.align	2
.L110:
	.word	.LANCHOR0
	.word	.LANCHOR0+136
	.size	_xtc_alloc_classarray, .-_xtc_alloc_classarray
	.align	2
	.global	_xtc_classarray_block
	.syntax unified
	.arm
	.type	_xtc_classarray_block, %function
_xtc_classarray_block:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	b	xt_ca_array
	.size	_xtc_classarray_block, .-_xtc_classarray_block
	.section	.rodata.str1.4
	.align	2
.LC2:
	.ascii	"xcc: a pointer into this array of instances is not "
	.ascii	"supported: the array is larger than the class-array"
	.ascii	" arena\012\000"
	.text
	.align	2
	.global	_xtc_ca_elem_check
	.syntax unified
	.arm
	.type	_xtc_ca_elem_check, %function
_xtc_ca_elem_check:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	cmp	r0, #0
	bxeq	lr
	push	{r4, lr}
	bl	xt_ca_array
	cmp	r0, #0
	popne	{r4, pc}
	ldr	r3, .L120
	mov	r2, #109
	mov	r1, #1
	ldr	r0, .L120+4
	ldr	r3, [r3]
	ldr	r3, [r3, #12]
	bl	fwrite
	bl	abort
.L121:
	.align	2
.L120:
	.word	_impure_ptr
	.word	.LC2
	.size	_xtc_ca_elem_check, .-_xtc_ca_elem_check
	.align	2
	.global	_xtc_weak_unregister
	.syntax unified
	.arm
	.type	_xtc_weak_unregister, %function
_xtc_weak_unregister:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r3, [r0, #-8]
	cmp	r3, #0
	bxeq	lr
	ldr	r2, [r3]
	cmp	r2, r0
	beq	.L124
.L125:
	mov	r3, #0
	str	r3, [r0, #-8]
	str	r3, [r0, #-4]
	bx	lr
.L124:
	ldr	r2, [r0, #-4]
	cmp	r2, #0
	str	r2, [r3]
	strne	r3, [r2, #-8]
	b	.L125
	.size	_xtc_weak_unregister, .-_xtc_weak_unregister
	.align	2
	.global	_xtc_weak_register
	.syntax unified
	.arm
	.type	_xtc_weak_register, %function
_xtc_weak_register:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	ldr	r3, [r0, #-8]
	push	{r4, r5, r6, lr}
	mov	r5, r0
	mov	r4, r1
	cmp	r3, #0
	beq	.L133
	ldr	r2, [r3]
	cmp	r0, r2
	beq	.L134
.L135:
	mov	r3, #0
	str	r3, [r5, #-8]
	str	r3, [r5, #-4]
.L133:
	cmp	r4, #0
	popeq	{r4, r5, r6, pc}
	mov	r0, r4
	bl	xt_ca_array
	cmp	r0, #0
	movne	r1, r0
	moveq	r1, r4
	ldrh	r3, [r1, #-2]
	cmp	r3, #49152
	beq	.L155
.L139:
	ldr	r2, [r1, #-24]
	movw	r3, #20290
	movt	r3, 22612
	cmp	r2, r3
	popne	{r4, r5, r6, pc}
	mov	r3, r1
	ldr	r2, [r3, #-8]!
	cmp	r2, #0
	str	r3, [r5, #-8]
	subne	r3, r5, #4
	str	r2, [r5, #-4]
	strne	r3, [r2, #-8]
	str	r5, [r1, #-8]
	pop	{r4, r5, r6, pc}
.L134:
	ldr	r2, [r0, #-4]
	cmp	r2, #0
	str	r2, [r3]
	strne	r3, [r2, #-8]
	b	.L135
.L155:
	mov	r3, #256
	b	.L140
.L156:
	ldr	r2, [r1, #-8]
	subs	r3, r3, #1
	sub	r1, r1, r2
	beq	.L139
.L140:
	ldrh	r2, [r1, #-2]
	cmp	r2, #49152
	beq	.L156
	b	.L139
	.size	_xtc_weak_register, .-_xtc_weak_register
	.align	2
	.global	_xtc_weak_load
	.syntax unified
	.arm
	.type	_xtc_weak_load, %function
_xtc_weak_load:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	ldr	r0, [r0]
	bx	lr
	.size	_xtc_weak_load, .-_xtc_weak_load
	.align	2
	.global	_xtc_weak_zero_for
	.syntax unified
	.arm
	.type	_xtc_weak_zero_for, %function
_xtc_weak_zero_for:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	cmp	r0, #0
	bxeq	lr
	ldr	r3, [r0, #-8]
	cmp	r3, #0
	beq	.L160
	mov	r1, #0
.L161:
	mov	r2, r3
	ldr	r3, [r3, #-4]
	str	r1, [r2]
	str	r1, [r2, #-8]
	cmp	r3, #0
	str	r1, [r2, #-4]
	bne	.L161
.L160:
	mov	r3, #0
	str	r3, [r0, #-8]
	bx	lr
	.size	_xtc_weak_zero_for, .-_xtc_weak_zero_for
	.align	2
	.global	_xtc_dealloc
	.syntax unified
	.arm
	.type	_xtc_dealloc, %function
_xtc_dealloc:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, r7, r8, r9, r10, lr}
	subs	r4, r0, #0
	beq	.L170
	ldr	r3, [r4, #-8]
	cmp	r3, #0
	beq	.L172
	mov	r1, #0
.L171:
	mov	r2, r3
	ldr	r3, [r3, #-4]
	str	r1, [r2]
	str	r1, [r2, #-8]
	cmp	r3, #0
	str	r1, [r2, #-4]
	bne	.L171
.L172:
	mov	r3, #0
	str	r3, [r4, #-8]
.L170:
	ldr	r8, [r4, #-12]
	sub	r5, r4, #24
	cmp	r8, #0
	beq	.L176
	ldr	r9, [r4, #-16]
	mov	r3, #32768
	ldr	r10, [r4, #-20]
	strh	r3, [r4, #-2]	@ movhi
	cmp	r9, #0
	beq	.L176
	mov	r7, r4
	mov	r6, #0
.L177:
	mov	r0, r7
	add	r6, r6, #1
	blx	r8
	cmp	r9, r6
	add	r7, r7, r10
	bne	.L177
.L176:
	ldr	r6, .L208
	ldr	lr, [r6, #4]
	dmb	ish
	cmp	lr, #0
	addgt	r0, r6, #136
	addgt	r1, r6, #72
	movgt	r2, #0
	bgt	.L179
	b	.L175
.L204:
	add	r2, r2, #1
	cmp	lr, r2
	beq	.L175
.L179:
	ldr	r3, [r0], #4
	ldr	ip, [r1], #4
	sub	r3, r5, r3
	cmp	r3, ip
	bcs	.L204
	ldr	r1, .L208+4
	mov	r0, #1
.L206:
	ldrex	r3, [r1]
	strex	ip, r0, [r1]
	cmp	ip, #0
	bne	.L206
	cmp	r3, #0
	dmb	ish
	bne	.L206
	add	r2, r6, r2, lsl #2
	ldr	ip, [r2, #136]
	ldr	r1, [r2, #200]
	sub	ip, r5, ip
	lsr	ip, ip, #12
	ldr	r8, [r1, ip, lsl #2]
	add	r0, r1, ip, lsl #2
	cmp	r8, #0
	blt	.L180
	ldr	lr, [r2, #8]
	add	r2, ip, #1
	cmp	r2, lr
	bcs	.L181
	mov	r3, r0
	mov	r7, #1
	b	.L182
.L187:
	add	r7, r7, #1
	add	r1, ip, r7
	cmp	r1, lr
	bcs	.L186
.L182:
	ldr	r1, [r3, #4]!
	cmp	r8, r1
	beq	.L187
.L186:
	lsl	r2, r7, #2
	mov	r1, #0
	bl	memset
.L188:
	ldr	r3, [r6]
	str	r3, [r4, #-24]
	str	r7, [r4, #-20]
	str	r5, [r6]
.L185:
	mov	r3, #0
	dmb	ish
	str	r3, [r6, #400]
	pop	{r4, r5, r6, r7, r8, r9, r10, pc}
.L175:
	mov	r0, r5
	pop	{r4, r5, r6, r7, r8, r9, r10, lr}
	b	free
.L180:
	bic	r2, r8, #-2147483648
	cmp	r2, #16
	bls	.L183
	mov	r1, #16
.L184:
	lsl	r1, r1, #1
	add	r3, r3, #1
	cmp	r2, r1
	bhi	.L184
.L183:
	add	r3, r6, r3, lsl #2
	ldr	r2, [r3, #404]
	str	r5, [r3, #404]
	str	r2, [r4, #-24]
	b	.L185
.L181:
	mov	r7, #1
	str	r3, [r1, ip, lsl #2]
	b	.L188
.L209:
	.align	2
.L208:
	.word	.LANCHOR0
	.word	.LANCHOR0+400
	.size	_xtc_dealloc, .-_xtc_dealloc
	.align	2
	.global	_xtc_fwd_init
	.syntax unified
	.arm
	.type	_xtc_fwd_init, %function
_xtc_fwd_init:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r3, #49152
	sub	r1, r0, r1
	str	r1, [r0, #-8]
	strh	r3, [r0, #-4]	@ movhi
	strh	r3, [r0, #-2]	@ movhi
	bx	lr
	.size	_xtc_fwd_init, .-_xtc_fwd_init
	.align	2
	.global	_xtc_fwd_init_n
	.syntax unified
	.arm
	.type	_xtc_fwd_init_n, %function
_xtc_fwd_init_n:
	@ args = 12, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, r5, r6, lr}
	orrs	r1, r2, r3
	ldr	r6, [sp, #16]
	ldr	r5, [sp, #24]
	popeq	{r4, r5, r6, pc}
	mov	r1, #0
	mov	lr, #49152
	mov	ip, r1
.L213:
	adds	r1, r1, #1
	sub	r4, r0, r5
	adc	ip, ip, #0
	str	r4, [r0, #-8]
	cmp	r3, ip
	cmpeq	r2, r1
	strh	lr, [r0, #-4]	@ movhi
	strh	lr, [r0, #-2]	@ movhi
	add	r0, r0, r6
	bne	.L213
	pop	{r4, r5, r6, pc}
	.size	_xtc_fwd_init_n, .-_xtc_fwd_init_n
	.align	2
	.global	_xtc_retain_fwd
	.syntax unified
	.arm
	.type	_xtc_retain_fwd, %function
_xtc_retain_fwd:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r3, #256
	b	.L219
.L224:
	ldr	r2, [r0, #-8]
	subs	r3, r3, #1
	sub	r0, r0, r2
	beq	.L223
.L219:
	ldrh	r2, [r0, #-2]
	sub	r1, r0, #2
	cmp	r2, #49152
	beq	.L224
.L218:
	ldrh	r3, [r1]
	movw	r2, #49149
	sub	r3, r3, #1
	uxth	r3, r3
	cmp	r3, r2
	bxhi	lr
	dmb	ish
.L222:
	ldrexh	r3, [r1]
	add	r3, r3, #1
	strexh	r2, r3, [r1]
	cmp	r2, #0
	bxeq	lr
	b	.L222
.L223:
	sub	r1, r0, #2
	b	.L218
	.size	_xtc_retain_fwd, .-_xtc_retain_fwd
	.align	2
	.global	_xtc_release_fwd
	.syntax unified
	.arm
	.type	_xtc_release_fwd, %function
_xtc_release_fwd:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	@ link register save eliminated.
	mov	r3, #256
	b	.L227
.L234:
	ldr	r2, [r0, #-8]
	subs	r3, r3, #1
	sub	r0, r0, r2
	beq	.L233
.L227:
	ldrh	r2, [r0, #-2]
	sub	r1, r0, #2
	cmp	r2, #49152
	beq	.L234
.L226:
	ldrh	r3, [r1]
	movw	r2, #49149
	sub	r3, r3, #1
	uxth	r3, r3
	cmp	r3, r2
	bxhi	lr
	dmb	ish
.L232:
	ldrexh	r3, [r1]
	sub	r2, r3, #1
	strexh	ip, r2, [r1]
	cmp	ip, #0
	bne	.L232
	uxth	r3, r3
	dmb	ish
	cmp	r3, #1
	bxne	lr
	b	_xtc_dealloc
.L233:
	sub	r1, r0, #2
	b	.L226
	.size	_xtc_release_fwd, .-_xtc_release_fwd
	.align	2
	.global	_xtc_retain_ca
	.syntax unified
	.arm
	.type	_xtc_retain_ca, %function
_xtc_retain_ca:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, lr}
	mov	r4, r0
	bl	xt_ca_array
	cmp	r0, #0
	mov	r2, #256
	movne	r3, r0
	moveq	r3, r4
	b	.L238
.L244:
	ldr	r1, [r3, #-8]
	subs	r2, r2, #1
	sub	r3, r3, r1
	beq	.L243
.L238:
	ldrh	r1, [r3, #-2]
	sub	r0, r3, #2
	cmp	r1, #49152
	beq	.L244
.L237:
	ldrh	r3, [r0]
	movw	r2, #49149
	sub	r3, r3, #1
	uxth	r3, r3
	cmp	r3, r2
	pophi	{r4, pc}
	dmb	ish
.L241:
	ldrexh	r3, [r0]
	add	r3, r3, #1
	strexh	r2, r3, [r0]
	cmp	r2, #0
	popeq	{r4, pc}
	b	.L241
.L243:
	sub	r0, r3, #2
	b	.L237
	.size	_xtc_retain_ca, .-_xtc_retain_ca
	.align	2
	.global	_xtc_release_ca
	.syntax unified
	.arm
	.type	_xtc_release_ca, %function
_xtc_release_ca:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	push	{r4, lr}
	mov	r4, r0
	bl	xt_ca_array
	cmp	r0, #0
	moveq	r0, r4
	pop	{r4, lr}
	b	_xtc_release_fwd
	.size	_xtc_release_ca, .-_xtc_release_ca
	.align	2
	.global	_xtc_bank
	.syntax unified
	.arm
	.type	_xtc_bank, %function
_xtc_bank:
	@ args = 0, pretend = 0, frame = 0
	@ frame_needed = 0, uses_anonymous_args = 0
	cmp	r0, #1
	bhi	.L251
	push	{r4, lr}
	add	r1, r1, r0, lsl #8
	ldr	r4, .L256
	add	r4, r4, r1, lsl #2
	ldr	r0, [r4, #436]
	cmp	r0, #0
	popne	{r4, pc}
	mov	r1, #12288
	mov	r0, #1
	bl	calloc
	str	r0, [r4, #436]
	pop	{r4, pc}
.L251:
	mov	r0, #0
	bx	lr
.L257:
	.align	2
.L256:
	.word	.LANCHOR0
	.size	_xtc_bank, .-_xtc_bank
	.hidden	_xtc_ca_rangep
	.global	_xtc_ca_rangep
	.data
	.align	2
	.set	.LANCHOR1,. + 0
	.type	_xtc_ca_rangep, %object
	.size	_xtc_ca_rangep, 4
_xtc_ca_rangep:
	.word	xt_ca_pairs
	.bss
	.align	2
	.set	.LANCHOR0,. + 0
	.type	xt_ca_runs, %object
	.size	xt_ca_runs, 4
xt_ca_runs:
	.space	4
	.type	xt_ca_n, %object
	.size	xt_ca_n, 4
xt_ca_n:
	.space	4
	.type	xt_ca_top, %object
	.size	xt_ca_top, 64
xt_ca_top:
	.space	64
	.type	xt_ca_span, %object
	.size	xt_ca_span, 64
xt_ca_span:
	.space	64
	.type	xt_ca_lo, %object
	.size	xt_ca_lo, 64
xt_ca_lo:
	.space	64
	.type	xt_ca_map, %object
	.size	xt_ca_map, 64
xt_ca_map:
	.space	64
	.type	xt_ca_pairs, %object
	.size	xt_ca_pairs, 136
xt_ca_pairs:
	.space	136
	.type	xt_ca_lock, %object
	.size	xt_ca_lock, 4
xt_ca_lock:
	.space	4
	.type	xt_ca_free, %object
	.size	xt_ca_free, 32
xt_ca_free:
	.space	32
	.type	_xtc_bank_regions, %object
	.size	_xtc_bank_regions, 3072
_xtc_bank_regions:
	.space	3072
	.ident	"GCC: (GNU Arm Embedded Toolchain 10.3-2021.10) 10.3.1 20210824 (release)"
