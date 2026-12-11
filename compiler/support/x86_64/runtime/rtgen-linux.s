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

# rtgen-linux.s — GENERATED from src/xtc/support-src/rt-freestanding.c by the
# recipe at the top of that file (Homebrew clang 22.1.3,
# -DXT_SINIT_C_INCLUDED=1 -DXT_NO_WEAK_SEAM=1), plus two hand-applied pieces:
#   * _xt_main_tls_pad — 240 reserved bytes below the main tcb (static TLS)
#   * the _xtc_sinit_run tail, appended per the convention documented there
// regenerated with: Apple clang version 17.0.0 (clang-1700.3.19.1)
	.text
	.intel_syntax noprefix
	.file	"rt-freestanding.c"
                                        # Start of file scope inline assembly
	.globl	xt_sigrestore
	.type	xt_sigrestore,@function
xt_sigrestore:
	mov	eax, 15
	syscall

                                        # End of file scope inline assembly
	.globl	_xt_calloc                      # -- Begin function _xt_calloc
	.p2align	4, 0x90
	.type	_xt_calloc,@function
_xt_calloc:                             # @_xt_calloc
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rsi, [rdi + 8]
	cmp	rsi, 1025
	jb	.LBB0_3
# %bb.1:
	mov	edi, 1
	call	calloc@PLT
	test	rax, rax
	je	.LBB0_15
# %bb.2:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB0_16
.LBB0_3:
	mov	rbx, rdi
	add	rdi, 23
	mov	r14, rdi
	shr	r14, 4
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB0_6
	.p2align	4, 0x90
.LBB0_4:                                # =>This Loop Header: Depth=1
                                        #     Child Loop BB0_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB0_6
.LBB0_5:                                #   Parent Loop BB0_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB0_5
	jmp	.LBB0_4
.LBB0_6:
	lea	rcx, [rip + xt_cache]
	mov	rax, qword ptr [rcx + 8*r14 - 8]
	test	rax, rax
	je	.LBB0_10
# %bb.7:
	mov	rdx, qword ptr [rax]
	lea	rsi, [rip + xt_cache_n]
	dec	dword ptr [rsi + 4*r14 - 4]
	mov	qword ptr [rcx + 8*r14 - 8], rdx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB0_13
# %bb.8:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB0_13
.LBB0_10:
	and	rdi, -16
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB0_12
# %bb.11:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB0_12:
	call	malloc@PLT
	test	rax, rax
	je	.LBB0_15
.LBB0_13:
	dec	r14
	mov	qword ptr [rax], r14
	add	rax, 8
	test	rbx, rbx
	je	.LBB0_16
# %bb.14:
	mov	rdi, rax
	xor	esi, esi
	mov	rdx, rbx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	memset@PLT                      # TAILCALL
.LBB0_15:
	xor	eax, eax
.LBB0_16:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end0:
	.size	_xt_calloc, .Lfunc_end0-_xt_calloc
                                        # -- End function
	.globl	_xt_alloc_lock                  # -- Begin function _xt_alloc_lock
	.p2align	4, 0x90
	.type	_xt_alloc_lock,@function
_xt_alloc_lock:                         # @_xt_alloc_lock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB1_3
	.p2align	4, 0x90
.LBB1_1:                                # =>This Loop Header: Depth=1
                                        #     Child Loop BB1_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB1_3
.LBB1_2:                                #   Parent Loop BB1_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB1_2
	jmp	.LBB1_1
.LBB1_3:
	ret
.Lfunc_end1:
	.size	_xt_alloc_lock, .Lfunc_end1-_xt_alloc_lock
                                        # -- End function
	.globl	_xt_alloc_unlock                # -- Begin function _xt_alloc_unlock
	.p2align	4, 0x90
	.type	_xt_alloc_unlock,@function
_xt_alloc_unlock:                       # @_xt_alloc_unlock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB2_2
# %bb.1:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB2_2:
	ret
.Lfunc_end2:
	.size	_xt_alloc_unlock, .Lfunc_end2-_xt_alloc_unlock
                                        # -- End function
	.globl	_xt_free                        # -- Begin function _xt_free
	.p2align	4, 0x90
	.type	_xt_free,@function
_xt_free:                               # @_xt_free
# %bb.0:
	test	rdi, rdi
	je	.LBB3_10
# %bb.1:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	free@PLT                        # TAILCALL
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB3_5
	.p2align	4, 0x90
.LBB3_3:                                # =>This Loop Header: Depth=1
                                        #     Child Loop BB3_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB3_5
.LBB3_4:                                #   Parent Loop BB3_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB3_4
	jmp	.LBB3_3
.LBB3_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB3_8
# %bb.6:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB3_8:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB3_10
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB3_10:
	ret
.Lfunc_end3:
	.size	_xt_free, .Lfunc_end3-_xt_free
                                        # -- End function
	.globl	memset                          # -- Begin function memset
	.p2align	4, 0x90
	.type	memset,@function
memset:                                 # @memset
# %bb.0:
	mov	rcx, rdx
	mov	rdx, rdi
	cmp	rcx, 31
	ja	.LBB4_5
# %bb.1:
	test	rcx, rcx
	je	.LBB4_4
# %bb.2:
	xor	eax, eax
	.p2align	4, 0x90
.LBB4_3:                                # =>This Inner Loop Header: Depth=1
	mov	byte ptr [rdx + rax], sil
	inc	rax
	cmp	rcx, rax
	jne	.LBB4_3
.LBB4_4:
	mov	rax, rdx
	ret
.LBB4_5:
	mov	eax, esi
	mov	rdi, rdx
	#APP

	.byte	243
	.byte	170
	# rep stosb
	#NO_APP
	mov	rax, rdx
	ret
.Lfunc_end4:
	.size	memset, .Lfunc_end4-memset
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xt_fmt_f
.LCPI5_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI5_1:
	.quad	0x4024000000000000              # double 10
	.text
	.globl	_xt_fmt_f
	.p2align	4, 0x90
	.type	_xt_fmt_f,@function
_xt_fmt_f:                              # @_xt_fmt_f
# %bb.0:
	push	rbx
	xor	eax, eax
	test	ecx, ecx
	cmovg	eax, ecx
	cmp	eax, 24
	mov	r9d, 24
	cmovl	r9d, eax
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB5_1
# %bb.2:
	lea	rsi, [rdi + 1]
	mov	byte ptr [rdi], 45
	xorpd	xmm0, xmmword ptr [rip + .LCPI5_0]
	jmp	.LBB5_3
.LBB5_1:
	mov	rsi, rdi
.LBB5_3:
	cvttsd2si	rdx, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rdx
	xor	r10d, r10d
	movabs	r11, -3689348814741910323
	.p2align	4, 0x90
.LBB5_4:                                # =>This Inner Loop Header: Depth=1
	mov	r8, rdx
	mov	rax, rdx
	mul	r11
	shr	rdx, 3
	lea	eax, [rdx + rdx]
	lea	eax, [rax + 4*rax]
	mov	ebx, r8d
	sub	ebx, eax
	or	bl, 48
	lea	rax, [r10 + 1]
	mov	byte ptr [rsp + r10 - 32], bl
	cmp	r8, 10
	jb	.LBB5_6
# %bb.5:                                #   in Loop: Header=BB5_4 Depth=1
	cmp	r10, 23
	mov	r10, rax
	jb	.LBB5_4
	.p2align	4, 0x90
.LBB5_6:                                # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax - 1]
	mov	r8d, edx
	movzx	r8d, byte ptr [rsp + r8 - 32]
	mov	byte ptr [rsi], r8b
	inc	rsi
	cmp	rax, 1
	mov	rax, rdx
	jg	.LBB5_6
# %bb.7:
	test	ecx, ecx
	jle	.LBB5_11
# %bb.8:
	subsd	xmm0, xmm1
	mov	byte ptr [rsi], 46
	neg	r9d
	mov	eax, 1
	movsd	xmm1, qword ptr [rip + .LCPI5_1] # xmm1 = [1.0E+1,0.0E+0]
	mov	ecx, 9
	xor	edx, edx
	.p2align	4, 0x90
.LBB5_9:                                # =>This Inner Loop Header: Depth=1
	mulsd	xmm0, xmm1
	cvttsd2si	r8d, xmm0
	cmp	r8d, 9
	cmovge	r8d, ecx
	test	r8d, r8d
	cmovle	r8d, edx
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, r8d
                                        # kill: def $r8b killed $r8b killed $r8d
	or	r8b, 48
	mov	byte ptr [rsi + rax], r8b
	subsd	xmm0, xmm2
	inc	rax
	lea	r8d, [r9 + rax]
	cmp	r8d, 1
	jne	.LBB5_9
# %bb.10:
	add	rsi, rax
.LBB5_11:
	mov	byte ptr [rsi], 0
	sub	esi, edi
	mov	eax, esi
	pop	rbx
	ret
.Lfunc_end5:
	.size	_xt_fmt_f, .Lfunc_end5-_xt_fmt_f
                                        # -- End function
	.globl	_xt_stack_guard_init            # -- Begin function _xt_stack_guard_init
	.p2align	4, 0x90
	.type	_xt_stack_guard_init,@function
_xt_stack_guard_init:                   # @_xt_stack_guard_init
# %bb.0:
	push	rbx
	mov	qword ptr [rsp - 8], 0
	lea	rdi, [rsp - 8]
	mov	eax, 318
	mov	esi, 8
	xor	edx, edx
	#APP

	syscall

	#NO_APP
	cmp	rax, 8
	jne	.LBB6_1
# %bb.2:
	cmp	qword ptr [rsp - 8], 0
	je	.LBB6_3
.LBB6_9:
	cmp	qword ptr [rsp - 8], 0
	je	.LBB6_10
.LBB6_11:
	mov	rax, -256
	and	rax, qword ptr [rsp - 8]
	movabs	rcx, 6364786164175470592
	cmovne	rcx, rax
	mov	qword ptr [rip + __xt_stack_guard], rcx
	pop	rbx
	ret
.LBB6_1:
	mov	qword ptr [rsp - 8], 0
	cmp	qword ptr [rsp - 8], 0
	jne	.LBB6_9
.LBB6_3:
	xor	esi, esi
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	ecx, 1073741824
	je	.LBB6_8
# %bb.4:
	mov	ecx, 10
                                        # implicit-def: $rsi
	.p2align	4, 0x90
.LBB6_5:                                # =>This Inner Loop Header: Depth=1
	#APP

	.byte	72
	.byte	15
	.byte	199
	.byte	240

	#NO_APP
	test	rax, rax
	cmovne	rsi, rax
	jne	.LBB6_8
# %bb.6:                                #   in Loop: Header=BB6_5 Depth=1
	dec	ecx
	jne	.LBB6_5
# %bb.7:
	xor	esi, esi
.LBB6_8:
	mov	qword ptr [rsp - 8], rsi
	cmp	qword ptr [rsp - 8], 0
	jne	.LBB6_11
.LBB6_10:
	#APP

	.byte	15
	.byte	49

	#NO_APP
                                        # kill: def $edx killed $edx def $rdx
	shl	rdx, 32
	mov	eax, eax
	or	rax, rdx
	movabs	rcx, -7046029254386353131
	imul	rcx, rax
	mov	rax, rdi
	shl	rax, 17
	shr	rdi, 13
	xor	rdi, rax
	lea	rax, [rip + _xt_stack_guard_init]
	movabs	rdx, -4417276706812531889
	imul	rdx, rax
	xor	rdx, rdi
	xor	rdx, rcx
	mov	rax, rdx
	shr	rax, 31
	xor	rax, rdx
	movabs	rcx, -7723592293110705685
	imul	rcx, rax
	mov	rax, rcx
	shr	rax, 29
	xor	rax, rcx
	mov	qword ptr [rsp - 8], rax
	jmp	.LBB6_11
.Lfunc_end6:
	.size	_xt_stack_guard_init, .Lfunc_end6-_xt_stack_guard_init
                                        # -- End function
	.globl	__xt_stack_fail                 # -- Begin function __xt_stack_fail
	.p2align	4, 0x90
	.type	__xt_stack_fail,@function
__xt_stack_fail:                        # @__xt_stack_fail
# %bb.0:
	push	rax
	lea	rsi, [rip + __xt_stack_fail.msg]
	mov	edx, 70
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	pop	rax
	jmp	_xt_exit@PLT                    # TAILCALL
.Lfunc_end7:
	.size	__xt_stack_fail, .Lfunc_end7-__xt_stack_fail
                                        # -- End function
	.globl	_xtc_alloc                      # -- Begin function _xtc_alloc
	.p2align	4, 0x90
	.type	_xtc_alloc,@function
_xtc_alloc:                             # @_xtc_alloc
# %bb.0:
	push	r15
	push	r14
	push	rbx
	mov	rbx, rdx
	mov	r15, rsi
	mov	r14, rdi
	test	rsi, rsi
	je	.LBB8_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r15
	cmp	rax, r14
	jae	.LBB8_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB8_3:
	mov	rax, r15
	imul	rax, r14
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB8_4
# %bb.5:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], r15
	mov	qword ptr [rax + 8], r14
	mov	qword ptr [rax + 16], rbx
	mov	qword ptr [rax + 24], 0
	add	rax, 40
	jmp	.LBB8_6
.LBB8_4:
	xor	eax, eax
.LBB8_6:
	pop	rbx
	pop	r14
	pop	r15
	ret
.Lfunc_end8:
	.size	_xtc_alloc, .Lfunc_end8-_xtc_alloc
                                        # -- End function
	.globl	_xtc_alloc_object               # -- Begin function _xtc_alloc_object
	.p2align	4, 0x90
	.type	_xtc_alloc_object,@function
_xtc_alloc_object:                      # @_xtc_alloc_object
# %bb.0:
	push	rbx
	cmp	rdi, -1048576
	jb	.LBB9_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	rbx, rdi
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
	mov	rdi, rbx
.LBB9_2:
	add	rdi, 8
	call	_xt_calloc
	test	rax, rax
	je	.LBB9_3
# %bb.4:
	movabs	rcx, 5776887630
	mov	qword ptr [rax], rcx
	add	rax, 8
	pop	rbx
	ret
.LBB9_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end9:
	.size	_xtc_alloc_object, .Lfunc_end9-_xtc_alloc_object
                                        # -- End function
	.globl	_xtc_simd_register              # -- Begin function _xtc_simd_register
	.p2align	4, 0x90
	.type	_xtc_simd_register,@function
_xtc_simd_register:                     # @_xtc_simd_register
# %bb.0:
	test	rdi, rdi
	je	.LBB10_76
# %bb.1:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	push	rax
	mov	rbx, rsi
	test	rsi, rsi
	je	.LBB10_75
# %bb.2:
	mov	r14, rdi
	mov	eax, r14d
	or	eax, ebx
	and	eax, 4095
	jne	.LBB10_75
# %bb.3:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_6
	.p2align	4, 0x90
.LBB10_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB10_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB10_6
.LBB10_5:                               #   Parent Loop BB10_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB10_5
	jmp	.LBB10_4
.LBB10_6:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB10_66
# %bb.7:
	lea	rcx, [rax + rax]
	test	rax, rax
	mov	r12d, 64
	cmovne	r12, rcx
	mov	rdi, r12
	shl	rdi, 4
	call	_xt_calloc
	mov	r13, rax
	mov	rdi, r12
	call	_xt_calloc
	mov	r15, rax
	test	r13, r13
	setne	al
	test	r15, r15
	setne	bpl
	and	bpl, al
	cmp	bpl, 1
	jne	.LBB10_17
# %bb.8:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB10_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	.p2align	4, 0x90
.LBB10_10:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	qword ptr [r13 + 8*rsi], rdi
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB10_10
.LBB10_11:
	test	rax, rax
	je	.LBB10_14
# %bb.12:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB10_13:                              # =>This Inner Loop Header: Depth=1
	movzx	esi, byte ptr [rcx + rdx]
	mov	byte ptr [r15 + rdx], sil
	inc	rdx
	cmp	rax, rdx
	jne	.LBB10_13
.LBB10_14:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	test	rdi, rdi
	je	.LBB10_36
# %bb.15:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB10_16
# %bb.20:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB10_22
	jmp	.LBB10_23
	.p2align	4, 0x90
.LBB10_21:                              #   Parent Loop BB10_22 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB10_21
.LBB10_22:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB10_21 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB10_21
.LBB10_23:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB10_34
# %bb.24:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_16
# %bb.25:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB10_16:
	call	free@PLT
.LBB10_36:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	test	rdi, rdi
	je	.LBB10_60
# %bb.37:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB10_38
# %bb.39:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB10_41
	jmp	.LBB10_42
	.p2align	4, 0x90
.LBB10_40:                              #   Parent Loop BB10_41 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB10_40
.LBB10_41:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB10_40 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB10_40
.LBB10_42:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB10_58
# %bb.43:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_38
# %bb.44:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB10_38:
	call	free@PLT
.LBB10_60:
	mov	qword ptr [rip + xt_simd_tab], r13
	mov	qword ptr [rip + xt_simd_flag], r15
	mov	qword ptr [rip + xt_simd_cap], r12
	jmp	.LBB10_65
.LBB10_17:
	test	r13, r13
	je	.LBB10_48
# %bb.18:
	mov	rdi, r13
	add	rdi, -8
	mov	rax, qword ptr [r13 - 8]
	cmp	rax, 64
	jae	.LBB10_19
# %bb.27:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB10_29
	jmp	.LBB10_30
	.p2align	4, 0x90
.LBB10_28:                              #   Parent Loop BB10_29 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB10_28
.LBB10_29:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB10_28 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB10_28
.LBB10_30:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB10_46
# %bb.31:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_19
# %bb.32:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB10_19:
	call	free@PLT
.LBB10_48:
	test	r15, r15
	je	.LBB10_63
# %bb.49:
	mov	rdi, r15
	add	rdi, -8
	mov	rax, qword ptr [r15 - 8]
	cmp	rax, 64
	jae	.LBB10_50
# %bb.51:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB10_53
	jmp	.LBB10_54
	.p2align	4, 0x90
.LBB10_52:                              #   Parent Loop BB10_53 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB10_52
.LBB10_53:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB10_52 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB10_52
.LBB10_54:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB10_61
# %bb.55:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_50
# %bb.56:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB10_50:
	call	free@PLT
.LBB10_63:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_65
# %bb.64:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB10_65:
	test	bpl, bpl
	je	.LBB10_75
.LBB10_66:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB10_70
# %bb.67:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	mov	rdi, rax
	.p2align	4, 0x90
.LBB10_68:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], r14
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rcx, r8
	cmp	rcx, rdi
	jb	.LBB10_68
# %bb.69:
	cmp	rax, rcx
	ja	.LBB10_71
	jmp	.LBB10_73
.LBB10_70:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB10_73
.LBB10_71:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	rdi, rax
	shl	rdi, 4
	add	rdi, qword ptr [rip + xt_simd_tab]
	mov	rsi, rax
	.p2align	4, 0x90
.LBB10_72:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdi - 16]
	movups	xmmword ptr [rdi], xmm0
	add	rdi, -16
	movzx	r8d, byte ptr [rdx + rsi - 1]
	mov	byte ptr [rdx + rsi], r8b
	dec	rsi
	cmp	rsi, rcx
	ja	.LBB10_72
.LBB10_73:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	rsi, rcx
	shl	rsi, 4
	mov	qword ptr [rdx + rsi], r14
	add	rbx, r14
	mov	qword ptr [rdx + rsi + 8], rbx
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	byte ptr [rdx + rcx], 0
	inc	rax
	mov	qword ptr [rip + xt_simd_n], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_75
# %bb.74:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB10_75:
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
.LBB10_76:
	ret
.LBB10_34:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_36
# %bb.35:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB10_36
.LBB10_58:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_60
# %bb.59:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB10_60
.LBB10_46:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_48
# %bb.47:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB10_48
.LBB10_61:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB10_63
# %bb.62:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB10_63
.Lfunc_end10:
	.size	_xtc_simd_register, .Lfunc_end10-_xtc_simd_register
                                        # -- End function
	.globl	_xtc_simd_base                  # -- Begin function _xtc_simd_base
	.p2align	4, 0x90
	.type	_xtc_simd_base,@function
_xtc_simd_base:                         # @_xtc_simd_base
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB11_3
	.p2align	4, 0x90
.LBB11_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB11_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB11_3
.LBB11_2:                               #   Parent Loop BB11_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB11_2
	jmp	.LBB11_1
.LBB11_3:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB11_9
# %bb.4:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB11_5:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB11_5
# %bb.6:
	test	rax, rax
	jne	.LBB11_7
	jmp	.LBB11_10
.LBB11_9:
	xor	eax, eax
	test	rax, rax
	je	.LBB11_10
.LBB11_7:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	cmp	qword ptr [rcx + rax - 8], rdi
	jbe	.LBB11_10
# %bb.8:
	mov	rax, qword ptr [rcx + rax - 16]
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB11_11
	jmp	.LBB11_12
.LBB11_10:
	xor	eax, eax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB11_12
.LBB11_11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB11_12:
	ret
.Lfunc_end11:
	.size	_xtc_simd_base, .Lfunc_end11-_xtc_simd_base
                                        # -- End function
	.globl	_xt_rt_lock                     # -- Begin function _xt_rt_lock
	.p2align	4, 0x90
	.type	_xt_rt_lock,@function
_xt_rt_lock:                            # @_xt_rt_lock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB12_3
	.p2align	4, 0x90
.LBB12_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB12_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB12_3
.LBB12_2:                               #   Parent Loop BB12_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB12_2
	jmp	.LBB12_1
.LBB12_3:
	ret
.Lfunc_end12:
	.size	_xt_rt_lock, .Lfunc_end12-_xt_rt_lock
                                        # -- End function
	.globl	_xt_rt_unlock                   # -- Begin function _xt_rt_unlock
	.p2align	4, 0x90
	.type	_xt_rt_unlock,@function
_xt_rt_unlock:                          # @_xt_rt_unlock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_2
# %bb.1:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB13_2:
	ret
.Lfunc_end13:
	.size	_xt_rt_unlock, .Lfunc_end13-_xt_rt_unlock
                                        # -- End function
	.globl	_xtc_simd_span                  # -- Begin function _xtc_simd_span
	.p2align	4, 0x90
	.type	_xtc_simd_span,@function
_xtc_simd_span:                         # @_xtc_simd_span
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB14_3
	.p2align	4, 0x90
.LBB14_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB14_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB14_3
.LBB14_2:                               #   Parent Loop BB14_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB14_2
	jmp	.LBB14_1
.LBB14_3:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB14_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB14_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rax + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rax, r9
	cmovbe	rcx, r8
	cmp	rcx, rax
	jb	.LBB14_6
	jmp	.LBB14_7
.LBB14_4:
	xor	ecx, ecx
.LBB14_7:
	mov	rax, -1
	test	rcx, rcx
	je	.LBB14_10
# %bb.8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	shl	rcx, 4
	mov	rcx, qword ptr [rdx + rcx - 8]
	sub	rcx, rdi
	jbe	.LBB14_10
# %bb.9:
	mov	rax, rcx
.LBB14_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB14_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB14_12:
	ret
.Lfunc_end14:
	.size	_xtc_simd_span, .Lfunc_end14-_xtc_simd_span
                                        # -- End function
	.globl	_xtc_simd_on_fetch              # -- Begin function _xtc_simd_on_fetch
	.p2align	4, 0x90
	.type	_xtc_simd_on_fetch,@function
_xtc_simd_on_fetch:                     # @_xtc_simd_on_fetch
# %bb.0:
	mov	qword ptr [rip + xt_simd_hook_recv], rsi
	mov	qword ptr [rip + xt_simd_hook_code], rdi
	ret
.Lfunc_end15:
	.size	_xtc_simd_on_fetch, .Lfunc_end15-_xtc_simd_on_fetch
                                        # -- End function
	.globl	_xtc_simd_watch                 # -- Begin function _xtc_simd_watch
	.p2align	4, 0x90
	.type	_xtc_simd_watch,@function
_xtc_simd_watch:                        # @_xtc_simd_watch
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB16_3
	.p2align	4, 0x90
.LBB16_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB16_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB16_3
.LBB16_2:                               #   Parent Loop BB16_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB16_2
	jmp	.LBB16_1
.LBB16_3:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	sub	rsp, 32
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	ebx, ebx
	test	rax, rax
	je	.LBB16_4
# %bb.5:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r15d, r15d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB16_6:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r15]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r15, rsi
	cmp	r15, rax
	jb	.LBB16_6
# %bb.7:
	test	r15, r15
	jne	.LBB16_8
	jmp	.LBB16_14
.LBB16_4:
	xor	r15d, r15d
	test	r15, r15
	je	.LBB16_14
.LBB16_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r15
	mov	r12, r15
	shl	r12, 4
	cmp	qword ptr [rax + r12], rdi
	jne	.LBB16_14
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rax + r15], 2
	jne	.LBB16_14
# %bb.10:
	cmp	byte ptr [rip + xt_simd_installed], 0
	jne	.LBB16_12
# %bb.11:
	lea	rax, [rip + xt_simd_fault]
	mov	qword ptr [rsp], rax
	mov	qword ptr [rsp + 8], 1140850692
	mov	rax, qword ptr [rip + xt_sigrestore@GOTPCREL]
	mov	qword ptr [rsp + 16], rax
	mov	qword ptr [rsp + 24], 0
	lea	rdx, [rip + xt_simd_old]
	mov	r14, rsp
	mov	r13, rdi
	mov	edi, 11
	mov	ecx, 8
	mov	rsi, r14
	call	_sys_rt_sigaction@PLT
	lea	rdx, [rip + xt_simd_old+32]
	mov	edi, 7
	mov	ecx, 8
	mov	rsi, r14
	call	_sys_rt_sigaction@PLT
	mov	rdi, r13
	mov	byte ptr [rip + xt_simd_installed], 1
.LBB16_12:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rsi, qword ptr [rax + r12 + 8]
	sub	rsi, qword ptr [rax + r12]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 1
	call	_sys_mprotect@PLT
	test	rax, rax
	jne	.LBB16_14
# %bb.13:
	mov	rax, qword ptr [rip + xt_simd_flag]
	or	byte ptr [rax + r15], 1
	mov	ebx, 1
.LBB16_14:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB16_16
# %bb.15:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB16_16:
	mov	eax, ebx
	add	rsp, 32
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.Lfunc_end16:
	.size	_xtc_simd_watch, .Lfunc_end16-_xtc_simd_watch
                                        # -- End function
	.globl	_xtc_simd_park                  # -- Begin function _xtc_simd_park
	.p2align	4, 0x90
	.type	_xtc_simd_park,@function
_xtc_simd_park:                         # @_xtc_simd_park
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB17_3
	.p2align	4, 0x90
.LBB17_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB17_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB17_3
.LBB17_2:                               #   Parent Loop BB17_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB17_2
	jmp	.LBB17_1
.LBB17_3:
	push	r15
	push	r14
	push	r12
	push	rbx
	sub	rsp, 40
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	ebx, ebx
	test	rax, rax
	je	.LBB17_4
# %bb.5:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r14d, r14d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB17_6:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r14]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r14, rsi
	cmp	r14, rax
	jb	.LBB17_6
# %bb.7:
	test	r14, r14
	jne	.LBB17_8
	jmp	.LBB17_13
.LBB17_4:
	xor	r14d, r14d
	test	r14, r14
	je	.LBB17_13
.LBB17_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r14
	mov	r15, r14
	shl	r15, 4
	cmp	qword ptr [rax + r15], rdi
	jne	.LBB17_13
# %bb.9:
	cmp	byte ptr [rip + xt_simd_installed], 0
	jne	.LBB17_11
# %bb.10:
	lea	rax, [rip + xt_simd_fault]
	mov	qword ptr [rsp + 8], rax
	mov	qword ptr [rsp + 16], 1140850692
	mov	rax, qword ptr [rip + xt_sigrestore@GOTPCREL]
	mov	qword ptr [rsp + 24], rax
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_simd_old]
	lea	rbx, [rsp + 8]
	mov	r12, rdi
	mov	edi, 11
	mov	ecx, 8
	mov	rsi, rbx
	call	_sys_rt_sigaction@PLT
	lea	rdx, [rip + xt_simd_old+32]
	mov	edi, 7
	mov	ecx, 8
	mov	rsi, rbx
	call	_sys_rt_sigaction@PLT
	mov	rdi, r12
	mov	byte ptr [rip + xt_simd_installed], 1
.LBB17_11:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rsi, qword ptr [rax + r15 + 8]
	sub	rsi, qword ptr [rax + r15]
	add	rsi, 16383
	and	rsi, -16384
	xor	ebx, ebx
	xor	edx, edx
	call	_sys_mprotect@PLT
	test	rax, rax
	jne	.LBB17_13
# %bb.12:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	ecx, byte ptr [rax + r14]
	and	cl, -4
	or	cl, 2
	mov	byte ptr [rax + r14], cl
	mov	ebx, 1
.LBB17_13:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB17_15
# %bb.14:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB17_15:
	mov	eax, ebx
	add	rsp, 40
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
	ret
.Lfunc_end17:
	.size	_xtc_simd_park, .Lfunc_end17-_xtc_simd_park
                                        # -- End function
	.globl	_xtc_simd_unpark                # -- Begin function _xtc_simd_unpark
	.p2align	4, 0x90
	.type	_xtc_simd_unpark,@function
_xtc_simd_unpark:                       # @_xtc_simd_unpark
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB18_3
	.p2align	4, 0x90
.LBB18_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB18_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB18_3
.LBB18_2:                               #   Parent Loop BB18_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB18_2
	jmp	.LBB18_1
.LBB18_3:
	push	rbx
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB18_4
# %bb.5:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	ebx, ebx
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB18_6:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + rbx]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	rbx, rsi
	cmp	rbx, rax
	jb	.LBB18_6
# %bb.7:
	test	rbx, rbx
	jne	.LBB18_8
	jmp	.LBB18_11
.LBB18_4:
	xor	ebx, ebx
	test	rbx, rbx
	je	.LBB18_11
.LBB18_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	rbx
	mov	rcx, rbx
	shl	rcx, 4
	cmp	qword ptr [rax + rcx], rdi
	jne	.LBB18_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rdx + rbx], 2
	je	.LBB18_11
# %bb.10:
	mov	rsi, qword ptr [rax + rcx + 8]
	sub	rsi, qword ptr [rax + rcx]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	_sys_mprotect@PLT
	mov	rax, qword ptr [rip + xt_simd_flag]
	and	byte ptr [rax + rbx], -3
.LBB18_11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	pop	rbx
	je	.LBB18_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB18_13:
	ret
.Lfunc_end18:
	.size	_xtc_simd_unpark, .Lfunc_end18-_xtc_simd_unpark
                                        # -- End function
	.globl	_xtc_simd_unwatch               # -- Begin function _xtc_simd_unwatch
	.p2align	4, 0x90
	.type	_xtc_simd_unwatch,@function
_xtc_simd_unwatch:                      # @_xtc_simd_unwatch
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB19_3
	.p2align	4, 0x90
.LBB19_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB19_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB19_3
.LBB19_2:                               #   Parent Loop BB19_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB19_2
	jmp	.LBB19_1
.LBB19_3:
	push	rax
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB19_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB19_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB19_6
# %bb.7:
	test	rax, rax
	jne	.LBB19_8
	jmp	.LBB19_11
.LBB19_4:
	xor	eax, eax
	test	rax, rax
	je	.LBB19_11
.LBB19_8:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	dec	rax
	mov	rdx, rax
	shl	rdx, 4
	cmp	qword ptr [rcx + rdx], rdi
	jne	.LBB19_11
# %bb.9:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	movzx	r8d, byte ptr [rsi + rax]
	test	r8b, 1
	je	.LBB19_11
# %bb.10:
	and	r8b, -2
	mov	byte ptr [rsi + rax], r8b
	mov	rsi, qword ptr [rcx + rdx + 8]
	sub	rsi, qword ptr [rcx + rdx]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	_sys_mprotect@PLT
.LBB19_11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	lea	rsp, [rsp + 8]
	je	.LBB19_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB19_13:
	ret
.Lfunc_end19:
	.size	_xtc_simd_unwatch, .Lfunc_end19-_xtc_simd_unwatch
                                        # -- End function
	.globl	_xtc_simd_dirty                 # -- Begin function _xtc_simd_dirty
	.p2align	4, 0x90
	.type	_xtc_simd_dirty,@function
_xtc_simd_dirty:                        # @_xtc_simd_dirty
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB20_3
	.p2align	4, 0x90
.LBB20_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB20_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB20_3
.LBB20_2:                               #   Parent Loop BB20_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB20_2
	jmp	.LBB20_1
.LBB20_3:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB20_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB20_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rax + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rax, r9
	cmovbe	rcx, r8
	cmp	rcx, rax
	jb	.LBB20_6
	jmp	.LBB20_7
.LBB20_4:
	xor	ecx, ecx
.LBB20_7:
	mov	eax, 1
	test	rcx, rcx
	je	.LBB20_10
# %bb.8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	dec	rcx
	mov	rsi, rcx
	shl	rsi, 4
	cmp	qword ptr [rdx + rsi], rdi
	jne	.LBB20_10
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	eax, byte ptr [rax + rcx]
	not	eax
	and	eax, 1
.LBB20_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB20_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB20_12:
	ret
.Lfunc_end20:
	.size	_xtc_simd_dirty, .Lfunc_end20-_xtc_simd_dirty
                                        # -- End function
	.globl	_xtc_alloc_aligned              # -- Begin function _xtc_alloc_aligned
	.p2align	4, 0x90
	.type	_xtc_alloc_aligned,@function
_xtc_alloc_aligned:                     # @_xtc_alloc_aligned
# %bb.0:
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end21:
	.size	_xtc_alloc_aligned, .Lfunc_end21-_xtc_alloc_aligned
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_alloc_aligned
	.type	xt_alloc_aligned,@function
xt_alloc_aligned:                       # @xt_alloc_aligned
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	push	rax
	mov	r14, rdx
	mov	r12, rsi
	mov	r15, rdi
	test	rsi, rsi
	je	.LBB22_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r12
	cmp	rax, r15
	jae	.LBB22_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB22_3:
	mov	r13, r12
	imul	r13, r15
	cmp	r13, 17
	mov	edi, 16
	cmovae	rdi, r13
	add	rdi, 16383
	and	rdi, -16384
	add	rdi, 16432
	call	_xt_calloc
	test	rax, rax
	je	.LBB22_18
# %bb.4:
	mov	rbx, rax
	add	rbx, 16431
	and	rbx, -16384
	movabs	rcx, 5776887619
	mov	qword ptr [rbx - 8], rcx
	mov	qword ptr [rbx - 40], r12
	mov	qword ptr [rbx - 32], r15
	mov	qword ptr [rbx - 24], r14
	mov	qword ptr [rbx - 16], 0
	mov	qword ptr [rbx - 48], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_7
	.p2align	4, 0x90
.LBB22_5:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB22_6 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB22_7
.LBB22_6:                               #   Parent Loop BB22_5 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB22_6
	jmp	.LBB22_5
.LBB22_7:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB22_68
# %bb.8:
	lea	rcx, [rax + rax]
	test	rax, rax
	mov	r15d, 64
	cmovne	r15, rcx
	mov	rdi, r15
	shl	rdi, 4
	call	_xt_calloc
	mov	r12, rax
	mov	rdi, r15
	call	_xt_calloc
	mov	r14, rax
	test	r12, r12
	setne	al
	test	r14, r14
	setne	bpl
	and	bpl, al
	cmp	bpl, 1
	jne	.LBB22_19
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB22_12
# %bb.10:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	.p2align	4, 0x90
.LBB22_11:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	qword ptr [r12 + 8*rsi], rdi
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB22_11
.LBB22_12:
	test	rax, rax
	je	.LBB22_15
# %bb.13:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB22_14:                              # =>This Inner Loop Header: Depth=1
	movzx	esi, byte ptr [rcx + rdx]
	mov	byte ptr [r14 + rdx], sil
	inc	rdx
	cmp	rax, rdx
	jne	.LBB22_14
.LBB22_15:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	test	rdi, rdi
	je	.LBB22_38
# %bb.16:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB22_17
# %bb.22:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB22_24
	jmp	.LBB22_25
	.p2align	4, 0x90
.LBB22_23:                              #   Parent Loop BB22_24 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB22_23
.LBB22_24:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB22_23 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB22_23
.LBB22_25:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB22_36
# %bb.26:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_17
# %bb.27:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB22_17:
	call	free@PLT
.LBB22_38:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	test	rdi, rdi
	je	.LBB22_62
# %bb.39:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB22_40
# %bb.41:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB22_43
	jmp	.LBB22_44
	.p2align	4, 0x90
.LBB22_42:                              #   Parent Loop BB22_43 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB22_42
.LBB22_43:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB22_42 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB22_42
.LBB22_44:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB22_60
# %bb.45:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_40
# %bb.46:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB22_40:
	call	free@PLT
.LBB22_62:
	mov	qword ptr [rip + xt_simd_tab], r12
	mov	qword ptr [rip + xt_simd_flag], r14
	mov	qword ptr [rip + xt_simd_cap], r15
	jmp	.LBB22_67
.LBB22_18:
	xor	ebx, ebx
	jmp	.LBB22_77
.LBB22_19:
	test	r12, r12
	je	.LBB22_50
# %bb.20:
	mov	rdi, r12
	add	rdi, -8
	mov	rax, qword ptr [r12 - 8]
	cmp	rax, 64
	jae	.LBB22_21
# %bb.29:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB22_31
	jmp	.LBB22_32
	.p2align	4, 0x90
.LBB22_30:                              #   Parent Loop BB22_31 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB22_30
.LBB22_31:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB22_30 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB22_30
.LBB22_32:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB22_48
# %bb.33:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_21
# %bb.34:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB22_21:
	call	free@PLT
.LBB22_50:
	test	r14, r14
	je	.LBB22_65
# %bb.51:
	mov	rdi, r14
	add	rdi, -8
	mov	rax, qword ptr [r14 - 8]
	cmp	rax, 64
	jae	.LBB22_52
# %bb.53:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB22_55
	jmp	.LBB22_56
	.p2align	4, 0x90
.LBB22_54:                              #   Parent Loop BB22_55 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB22_54
.LBB22_55:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB22_54 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB22_54
.LBB22_56:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB22_63
# %bb.57:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_52
# %bb.58:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB22_52:
	call	free@PLT
.LBB22_65:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_67
# %bb.66:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB22_67:
	test	bpl, bpl
	je	.LBB22_77
.LBB22_68:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB22_72
# %bb.69:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	mov	rdi, rax
	.p2align	4, 0x90
.LBB22_70:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rcx, r8
	cmp	rcx, rdi
	jb	.LBB22_70
# %bb.71:
	cmp	rax, rcx
	ja	.LBB22_73
	jmp	.LBB22_75
.LBB22_72:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB22_75
.LBB22_73:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	rdi, rax
	shl	rdi, 4
	add	rdi, qword ptr [rip + xt_simd_tab]
	mov	rsi, rax
	.p2align	4, 0x90
.LBB22_74:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdi - 16]
	movups	xmmword ptr [rdi], xmm0
	add	rdi, -16
	movzx	r8d, byte ptr [rdx + rsi - 1]
	mov	byte ptr [rdx + rsi], r8b
	dec	rsi
	cmp	rsi, rcx
	ja	.LBB22_74
.LBB22_75:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	rsi, rcx
	shl	rsi, 4
	mov	qword ptr [rdx + rsi], rbx
	add	r13, rbx
	mov	qword ptr [rdx + rsi + 8], r13
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	byte ptr [rdx + rcx], 0
	inc	rax
	mov	qword ptr [rip + xt_simd_n], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_77
# %bb.76:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB22_77:
	mov	rax, rbx
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.LBB22_36:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_38
# %bb.37:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB22_38
.LBB22_60:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_62
# %bb.61:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB22_62
.LBB22_48:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_50
# %bb.49:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB22_50
.LBB22_63:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_65
# %bb.64:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB22_65
.Lfunc_end22:
	.size	xt_alloc_aligned, .Lfunc_end22-xt_alloc_aligned
                                        # -- End function
	.globl	_xtc_alloc_pages                # -- Begin function _xtc_alloc_pages
	.p2align	4, 0x90
	.type	_xtc_alloc_pages,@function
_xtc_alloc_pages:                       # @_xtc_alloc_pages
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end23:
	.size	_xtc_alloc_pages, .Lfunc_end23-_xtc_alloc_pages
                                        # -- End function
	.globl	_xtc_alloc_line                 # -- Begin function _xtc_alloc_line
	.p2align	4, 0x90
	.type	_xtc_alloc_line,@function
_xtc_alloc_line:                        # @_xtc_alloc_line
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	r14, rsi
	mov	rbx, rdi
	test	rsi, rsi
	je	.LBB24_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r14
	cmp	rax, rbx
	jae	.LBB24_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB24_3:
	mov	rdi, r14
	imul	rdi, rbx
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB24_4
# %bb.5:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], r14
	mov	qword ptr [rax - 32], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB24_6
.LBB24_4:
	xor	eax, eax
.LBB24_6:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end24:
	.size	_xtc_alloc_line, .Lfunc_end24-_xtc_alloc_line
                                        # -- End function
	.globl	_xtc_new_simd_u8                # -- Begin function _xtc_new_simd_u8
	.p2align	4, 0x90
	.type	_xtc_new_simd_u8,@function
_xtc_new_simd_u8:                       # @_xtc_new_simd_u8
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end25:
	.size	_xtc_new_simd_u8, .Lfunc_end25-_xtc_new_simd_u8
                                        # -- End function
	.globl	_xtc_new_simd_i8                # -- Begin function _xtc_new_simd_i8
	.p2align	4, 0x90
	.type	_xtc_new_simd_i8,@function
_xtc_new_simd_i8:                       # @_xtc_new_simd_i8
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end26:
	.size	_xtc_new_simd_i8, .Lfunc_end26-_xtc_new_simd_i8
                                        # -- End function
	.globl	_xtc_new_simd_bool              # -- Begin function _xtc_new_simd_bool
	.p2align	4, 0x90
	.type	_xtc_new_simd_bool,@function
_xtc_new_simd_bool:                     # @_xtc_new_simd_bool
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end27:
	.size	_xtc_new_simd_bool, .Lfunc_end27-_xtc_new_simd_bool
                                        # -- End function
	.globl	_xtc_new_simd_u16               # -- Begin function _xtc_new_simd_u16
	.p2align	4, 0x90
	.type	_xtc_new_simd_u16,@function
_xtc_new_simd_u16:                      # @_xtc_new_simd_u16
# %bb.0:
	mov	esi, 2
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end28:
	.size	_xtc_new_simd_u16, .Lfunc_end28-_xtc_new_simd_u16
                                        # -- End function
	.globl	_xtc_new_simd_i16               # -- Begin function _xtc_new_simd_i16
	.p2align	4, 0x90
	.type	_xtc_new_simd_i16,@function
_xtc_new_simd_i16:                      # @_xtc_new_simd_i16
# %bb.0:
	mov	esi, 2
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end29:
	.size	_xtc_new_simd_i16, .Lfunc_end29-_xtc_new_simd_i16
                                        # -- End function
	.globl	_xtc_new_simd_u32               # -- Begin function _xtc_new_simd_u32
	.p2align	4, 0x90
	.type	_xtc_new_simd_u32,@function
_xtc_new_simd_u32:                      # @_xtc_new_simd_u32
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end30:
	.size	_xtc_new_simd_u32, .Lfunc_end30-_xtc_new_simd_u32
                                        # -- End function
	.globl	_xtc_new_simd_i32               # -- Begin function _xtc_new_simd_i32
	.p2align	4, 0x90
	.type	_xtc_new_simd_i32,@function
_xtc_new_simd_i32:                      # @_xtc_new_simd_i32
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end31:
	.size	_xtc_new_simd_i32, .Lfunc_end31-_xtc_new_simd_i32
                                        # -- End function
	.globl	_xtc_new_simd_float             # -- Begin function _xtc_new_simd_float
	.p2align	4, 0x90
	.type	_xtc_new_simd_float,@function
_xtc_new_simd_float:                    # @_xtc_new_simd_float
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end32:
	.size	_xtc_new_simd_float, .Lfunc_end32-_xtc_new_simd_float
                                        # -- End function
	.globl	_xtc_new_simd_u64               # -- Begin function _xtc_new_simd_u64
	.p2align	4, 0x90
	.type	_xtc_new_simd_u64,@function
_xtc_new_simd_u64:                      # @_xtc_new_simd_u64
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end33:
	.size	_xtc_new_simd_u64, .Lfunc_end33-_xtc_new_simd_u64
                                        # -- End function
	.globl	_xtc_new_simd_i64               # -- Begin function _xtc_new_simd_i64
	.p2align	4, 0x90
	.type	_xtc_new_simd_i64,@function
_xtc_new_simd_i64:                      # @_xtc_new_simd_i64
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end34:
	.size	_xtc_new_simd_i64, .Lfunc_end34-_xtc_new_simd_i64
                                        # -- End function
	.globl	_xtc_new_simd_double            # -- Begin function _xtc_new_simd_double
	.p2align	4, 0x90
	.type	_xtc_new_simd_double,@function
_xtc_new_simd_double:                   # @_xtc_new_simd_double
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end35:
	.size	_xtc_new_simd_double, .Lfunc_end35-_xtc_new_simd_double
                                        # -- End function
	.globl	_xtc_new_simd_pointer           # -- Begin function _xtc_new_simd_pointer
	.p2align	4, 0x90
	.type	_xtc_new_simd_pointer,@function
_xtc_new_simd_pointer:                  # @_xtc_new_simd_pointer
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end36:
	.size	_xtc_new_simd_pointer, .Lfunc_end36-_xtc_new_simd_pointer
                                        # -- End function
	.globl	_xtc_new_simd_string            # -- Begin function _xtc_new_simd_string
	.p2align	4, 0x90
	.type	_xtc_new_simd_string,@function
_xtc_new_simd_string:                   # @_xtc_new_simd_string
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end37:
	.size	_xtc_new_simd_string, .Lfunc_end37-_xtc_new_simd_string
                                        # -- End function
	.globl	_xtc_new_u8                     # -- Begin function _xtc_new_u8
	.p2align	4, 0x90
	.type	_xtc_new_u8,@function
_xtc_new_u8:                            # @_xtc_new_u8
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB38_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB38_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB38_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB38_8
# %bb.4:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 1
	mov	qword ptr [rax - 32], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	pop	rbx
	ret
.LBB38_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc
	test	rax, rax
	je	.LBB38_8
# %bb.6:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 1
	mov	qword ptr [rax + 8], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	pop	rbx
	ret
.LBB38_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end38:
	.size	_xtc_new_u8, .Lfunc_end38-_xtc_new_u8
                                        # -- End function
	.globl	_xtc_new_i8                     # -- Begin function _xtc_new_i8
	.p2align	4, 0x90
	.type	_xtc_new_i8,@function
_xtc_new_i8:                            # @_xtc_new_i8
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB39_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB39_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB39_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB39_8
# %bb.4:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 1
	mov	qword ptr [rax - 32], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	pop	rbx
	ret
.LBB39_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc
	test	rax, rax
	je	.LBB39_8
# %bb.6:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 1
	mov	qword ptr [rax + 8], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	pop	rbx
	ret
.LBB39_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end39:
	.size	_xtc_new_i8, .Lfunc_end39-_xtc_new_i8
                                        # -- End function
	.globl	_xtc_new_u16                    # -- Begin function _xtc_new_u16
	.p2align	4, 0x90
	.type	_xtc_new_u16,@function
_xtc_new_u16:                           # @_xtc_new_u16
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [rdi + rdi]
	cmp	rbx, 65536
	jb	.LBB40_2
# %bb.1:
	mov	esi, 2
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB40_2:
	movabs	rax, 9223372036854251520
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB40_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB40_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB40_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB40_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 2
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB40_13
.LBB40_7:
	cmp	rdi, rax
	jb	.LBB40_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB40_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB40_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 2
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB40_13
.LBB40_12:
	xor	eax, eax
.LBB40_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end40:
	.size	_xtc_new_u16, .Lfunc_end40-_xtc_new_u16
                                        # -- End function
	.globl	_xtc_new_i16                    # -- Begin function _xtc_new_i16
	.p2align	4, 0x90
	.type	_xtc_new_i16,@function
_xtc_new_i16:                           # @_xtc_new_i16
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [rdi + rdi]
	cmp	rbx, 65536
	jb	.LBB41_2
# %bb.1:
	mov	esi, 2
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB41_2:
	movabs	rax, 9223372036854251520
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB41_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB41_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB41_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB41_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 2
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB41_13
.LBB41_7:
	cmp	rdi, rax
	jb	.LBB41_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB41_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB41_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 2
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB41_13
.LBB41_12:
	xor	eax, eax
.LBB41_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end41:
	.size	_xtc_new_i16, .Lfunc_end41-_xtc_new_i16
                                        # -- End function
	.globl	_xtc_new_u32                    # -- Begin function _xtc_new_u32
	.p2align	4, 0x90
	.type	_xtc_new_u32,@function
_xtc_new_u32:                           # @_xtc_new_u32
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [4*rdi]
	cmp	rbx, 65536
	jb	.LBB42_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB42_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB42_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB42_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB42_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB42_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 4
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB42_13
.LBB42_7:
	cmp	rdi, rax
	jb	.LBB42_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB42_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB42_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB42_13
.LBB42_12:
	xor	eax, eax
.LBB42_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end42:
	.size	_xtc_new_u32, .Lfunc_end42-_xtc_new_u32
                                        # -- End function
	.globl	_xtc_new_i32                    # -- Begin function _xtc_new_i32
	.p2align	4, 0x90
	.type	_xtc_new_i32,@function
_xtc_new_i32:                           # @_xtc_new_i32
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [4*rdi]
	cmp	rbx, 65536
	jb	.LBB43_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB43_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB43_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB43_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB43_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB43_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 4
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB43_13
.LBB43_7:
	cmp	rdi, rax
	jb	.LBB43_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB43_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB43_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB43_13
.LBB43_12:
	xor	eax, eax
.LBB43_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end43:
	.size	_xtc_new_i32, .Lfunc_end43-_xtc_new_i32
                                        # -- End function
	.globl	_xtc_new_pointer                # -- Begin function _xtc_new_pointer
	.p2align	4, 0x90
	.type	_xtc_new_pointer,@function
_xtc_new_pointer:                       # @_xtc_new_pointer
# %bb.0:
	push	rbx
	mov	rbx, rdi
	movabs	rax, 2305843009213562880
	cmp	rdi, rax
	jb	.LBB44_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB44_2:
	lea	rax, [8*rbx]
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB44_3
# %bb.4:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	pop	rbx
	ret
.LBB44_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end44:
	.size	_xtc_new_pointer, .Lfunc_end44-_xtc_new_pointer
                                        # -- End function
	.globl	_xtc_new_u64                    # -- Begin function _xtc_new_u64
	.p2align	4, 0x90
	.type	_xtc_new_u64,@function
_xtc_new_u64:                           # @_xtc_new_u64
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [8*rdi]
	cmp	rbx, 65536
	jb	.LBB45_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB45_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB45_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB45_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB45_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB45_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 8
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB45_13
.LBB45_7:
	cmp	rdi, rax
	jb	.LBB45_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB45_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB45_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB45_13
.LBB45_12:
	xor	eax, eax
.LBB45_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end45:
	.size	_xtc_new_u64, .Lfunc_end45-_xtc_new_u64
                                        # -- End function
	.globl	_xtc_new_i64                    # -- Begin function _xtc_new_i64
	.p2align	4, 0x90
	.type	_xtc_new_i64,@function
_xtc_new_i64:                           # @_xtc_new_i64
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [8*rdi]
	cmp	rbx, 65536
	jb	.LBB46_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB46_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB46_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB46_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB46_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB46_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 8
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB46_13
.LBB46_7:
	cmp	rdi, rax
	jb	.LBB46_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB46_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB46_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB46_13
.LBB46_12:
	xor	eax, eax
.LBB46_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end46:
	.size	_xtc_new_i64, .Lfunc_end46-_xtc_new_i64
                                        # -- End function
	.globl	_xtc_new_bool                   # -- Begin function _xtc_new_bool
	.p2align	4, 0x90
	.type	_xtc_new_bool,@function
_xtc_new_bool:                          # @_xtc_new_bool
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB47_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB47_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB47_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB47_8
# %bb.4:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 1
	mov	qword ptr [rax - 32], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	pop	rbx
	ret
.LBB47_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc
	test	rax, rax
	je	.LBB47_8
# %bb.6:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 1
	mov	qword ptr [rax + 8], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	pop	rbx
	ret
.LBB47_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end47:
	.size	_xtc_new_bool, .Lfunc_end47-_xtc_new_bool
                                        # -- End function
	.globl	_xtc_new_float                  # -- Begin function _xtc_new_float
	.p2align	4, 0x90
	.type	_xtc_new_float,@function
_xtc_new_float:                         # @_xtc_new_float
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [4*rdi]
	cmp	rbx, 65536
	jb	.LBB48_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB48_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB48_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB48_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB48_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB48_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 4
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB48_13
.LBB48_7:
	cmp	rdi, rax
	jb	.LBB48_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB48_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB48_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB48_13
.LBB48_12:
	xor	eax, eax
.LBB48_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end48:
	.size	_xtc_new_float, .Lfunc_end48-_xtc_new_float
                                        # -- End function
	.globl	_xtc_new_double                 # -- Begin function _xtc_new_double
	.p2align	4, 0x90
	.type	_xtc_new_double,@function
_xtc_new_double:                        # @_xtc_new_double
# %bb.0:
	push	r14
	push	rbx
	push	rax
	lea	rbx, [8*rdi]
	cmp	rbx, 65536
	jb	.LBB49_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB49_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB49_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB49_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB49_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB49_12
# %bb.6:
	mov	rcx, rax
	add	rax, 111
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], 8
	mov	qword ptr [rax - 32], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB49_13
.LBB49_7:
	cmp	rdi, rax
	jb	.LBB49_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB49_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB49_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB49_13
.LBB49_12:
	xor	eax, eax
.LBB49_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end49:
	.size	_xtc_new_double, .Lfunc_end49-_xtc_new_double
                                        # -- End function
	.globl	_xtc_new_string                 # -- Begin function _xtc_new_string
	.p2align	4, 0x90
	.type	_xtc_new_string,@function
_xtc_new_string:                        # @_xtc_new_string
# %bb.0:
	push	rbx
	mov	rbx, rdi
	movabs	rax, 2305843009213562880
	cmp	rdi, rax
	jb	.LBB50_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB50_2:
	lea	rax, [8*rbx]
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB50_3
# %bb.4:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], rbx
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	pop	rbx
	ret
.LBB50_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end50:
	.size	_xtc_new_string, .Lfunc_end50-_xtc_new_string
                                        # -- End function
	.globl	_xtc_count                      # -- Begin function _xtc_count
	.p2align	4, 0x90
	.type	_xtc_count,@function
_xtc_count:                             # @_xtc_count
# %bb.0:
	mov	eax, dword ptr [rdi - 32]
	ret
.Lfunc_end51:
	.size	_xtc_count, .Lfunc_end51-_xtc_count
                                        # -- End function
	.globl	_xtc_block_note                 # -- Begin function _xtc_block_note
	.p2align	4, 0x90
	.type	_xtc_block_note,@function
_xtc_block_note:                        # @_xtc_block_note
# %bb.0:
	push	r15
	push	r14
	push	rbx
	mov	rbx, rdi
	mov	rcx, qword ptr [rip + xt_btab]
	test	rcx, rcx
	jne	.LBB52_19
# %bb.1:
	mov	edi, 1
	mov	esi, 524296
	call	calloc@PLT
	test	rax, rax
	je	.LBB52_2
# %bb.3:
	mov	r14, rax
	mov	qword ptr [rax], 64
	add	r14, 8
	jmp	.LBB52_4
.LBB52_2:
	xor	r14d, r14d
.LBB52_4:
	xor	ecx, ecx
	test	r14, r14
	je	.LBB52_18
# %bb.5:
	xor	eax, eax
	lock		cmpxchg	qword ptr [rip + xt_btab], r14
	cmove	rax, rcx
	mov	rcx, r14
	je	.LBB52_18
# %bb.6:
	lea	rdi, [r14 - 8]
	mov	rcx, qword ptr [r14 - 8]
	cmp	rcx, 64
	jb	.LBB52_8
# %bb.7:
	mov	r15, rax
	jmp	.LBB52_14
.LBB52_8:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB52_11
	.p2align	4, 0x90
.LBB52_9:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB52_10 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB52_11
.LBB52_10:                              #   Parent Loop BB52_9 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB52_10
	jmp	.LBB52_9
.LBB52_11:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rcx]
	cmp	esi, 64
	jb	.LBB52_15
# %bb.12:
	mov	r15, rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB52_14
# %bb.13:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB52_14:
	call	free@PLT
	mov	rcx, r15
.LBB52_18:
	test	r14, r14
	je	.LBB52_23
.LBB52_19:
	mov	rdx, qword ptr [rbx - 40]
	imul	rdx, qword ptr [rbx - 32]
	mov	rax, rbx
	shr	rax, 16
	xor	esi, esi
	sub	rdx, 1
	cmovae	rsi, rdx
	movabs	rdx, -7046029254386353131
	add	rsi, rbx
	shr	rsi, 16
	sub	rsi, rax
	setb	dil
	cmp	rsi, 4096
	setb	r8b
	imul	rax, rdx
	mov	r9, rax
	shr	r9, 48
	mov	r9, qword ptr [rcx + 8*r9]
	cmp	r9, rbx
	je	.LBB52_23
# %bb.20:
	and	r8b, dil
	jne	.LBB52_23
# %bb.21:
	cmp	rsi, 4095
	mov	edi, 4095
	cmovb	rdi, rsi
	not	rdi
	.p2align	4, 0x90
.LBB52_22:                              # =>This Inner Loop Header: Depth=1
	mov	rsi, rax
	shr	rsi, 48
	mov	qword ptr [rcx + 8*rsi], rbx
	add	rax, rdx
	inc	rdi
	jne	.LBB52_22
.LBB52_23:
	pop	rbx
	pop	r14
	pop	r15
	ret
.LBB52_15:
	lea	r8, [rip + xt_cache]
	mov	r9, qword ptr [r8 + 8*rcx]
	mov	qword ptr [rdi], r9
	mov	qword ptr [r8 + 8*rcx], rdi
	inc	esi
	mov	dword ptr [rdx + 4*rcx], esi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB52_17
# %bb.16:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB52_17:
	mov	rcx, rax
	test	r14, r14
	jne	.LBB52_19
	jmp	.LBB52_23
.Lfunc_end52:
	.size	_xtc_block_note, .Lfunc_end52-_xtc_block_note
                                        # -- End function
	.globl	_xtc_block_find                 # -- Begin function _xtc_block_find
	.p2align	4, 0x90
	.type	_xtc_block_find,@function
_xtc_block_find:                        # @_xtc_block_find
# %bb.0:
	mov	rax, qword ptr [rip + xt_btab]
	test	rax, rax
	je	.LBB53_1
# %bb.3:
	mov	rcx, rdi
	shr	rcx, 16
	movabs	rdx, -7046029254386353131
	imul	rdx, rcx
	shr	rdx, 48
	mov	rcx, qword ptr [rax + 8*rdx]
	lea	rax, [rcx - 1]
	cmp	rax, rdi
	jae	.LBB53_1
# %bb.4:
	sub	rdi, rcx
	mov	rdx, qword ptr [rcx - 40]
	imul	rdx, qword ptr [rcx - 32]
	xor	eax, eax
	cmp	rdi, rdx
	cmovbe	rax, rcx
	ret
.LBB53_1:
	xor	eax, eax
	ret
.Lfunc_end53:
	.size	_xtc_block_find, .Lfunc_end53-_xtc_block_find
                                        # -- End function
	.globl	_xtc_arena_init                 # -- Begin function _xtc_arena_init
	.p2align	4, 0x90
	.type	_xtc_arena_init,@function
_xtc_arena_init:                        # @_xtc_arena_init
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB54_3
	.p2align	4, 0x90
.LBB54_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB54_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB54_3
.LBB54_2:                               #   Parent Loop BB54_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB54_2
	jmp	.LBB54_1
.LBB54_3:
	push	rax
	call	xt_arena_reserve
	cmp	dword ptr [rip + _xt_threads_active], 0
	lea	rsp, [rsp + 8]
	je	.LBB54_5
# %bb.4:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB54_5:
	ret
.Lfunc_end54:
	.size	_xtc_arena_init, .Lfunc_end54-_xtc_arena_init
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_arena_reserve
	.type	xt_arena_reserve,@function
xt_arena_reserve:                       # @xt_arena_reserve
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	ebx, 1
	cmp	qword ptr [rip + xt_arena], 0
	je	.LBB55_1
.LBB55_7:
	mov	eax, ebx
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.LBB55_1:
	xor	ebx, ebx
	mov	r14, -1
	mov	edi, 268435456
	mov	esi, 1610612736
	mov	ecx, 16418
	xor	edx, edx
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	cmp	rax, -4095
	cmovae	rax, r14
	cmp	rax, -1
	je	.LBB55_7
# %bb.2:
	cmp	rax, 268435456
	jne	.LBB55_3
# %bb.4:
	xor	ebx, ebx
	mov	esi, 1572864
	mov	edx, 3
	mov	ecx, 34
	xor	edi, edi
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	cmp	rax, -4095
	jb	.LBB55_6
# %bb.5:
	mov	edi, 268435456
	mov	esi, 1610612736
	call	_sys_munmap@PLT
	jmp	.LBB55_7
.LBB55_3:
	mov	esi, 1610612736
	mov	rdi, rax
	call	_sys_munmap@PLT
	jmp	.LBB55_7
.LBB55_6:
	mov	byte ptr [rip + xt_aspan], 1
	mov	qword ptr [rip + xt_amap], rax
	mov	qword ptr [rip + xt_arena], 268435456
	mov	ebx, 1
	jmp	.LBB55_7
.Lfunc_end55:
	.size	xt_arena_reserve, .Lfunc_end55-xt_arena_reserve
                                        # -- End function
	.globl	_xtc_alloc_classarray           # -- Begin function _xtc_alloc_classarray
	.p2align	4, 0x90
	.type	_xtc_alloc_classarray,@function
_xtc_alloc_classarray:                  # @_xtc_alloc_classarray
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	sub	rsp, 56
	mov	r14, rdx
	mov	rbx, rsi
	mov	r15, rdi
	test	rsi, rsi
	je	.LBB56_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	rbx
	cmp	rax, r15
	jae	.LBB56_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB56_3:
	mov	rax, rbx
	imul	rax, r15
	cmp	rax, 17
	mov	r12d, 16
	cmovae	r12, rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB56_6
	.p2align	4, 0x90
.LBB56_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB56_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB56_6
.LBB56_5:                               #   Parent Loop BB56_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB56_5
	jmp	.LBB56_4
.LBB56_6:
	call	xt_arena_reserve
	test	eax, eax
	je	.LBB56_7
# %bb.8:
	lea	rax, [r12 + 40]
	cmp	rax, 2048
	mov	qword ptr [rsp + 16], rbx       # 8-byte Spill
	ja	.LBB56_39
# %bb.9:
	xor	ecx, ecx
	cmp	rax, 17
	jb	.LBB56_12
# %bb.10:
	xor	ecx, ecx
	mov	edx, 16
	.p2align	4, 0x90
.LBB56_11:                              # =>This Inner Loop Header: Depth=1
	add	rdx, rdx
	inc	ecx
	cmp	rdx, rax
	jb	.LBB56_11
.LBB56_12:
	mov	r13d, 16
	shl	r13, cl
	movsxd	rbx, ecx
	lea	r12, [rip + xt_afree]
	cmp	qword ptr [r12 + 8*rbx], 0
	jne	.LBB56_35
# %bb.13:
	mov	qword ptr [rsp + 24], r15       # 8-byte Spill
	mov	qword ptr [rsp + 8], r14        # 8-byte Spill
	mov	rbp, qword ptr [rip + xt_aruns]
	test	rbp, rbp
	sete	r15b
	je	.LBB56_14
# %bb.15:
	lea	r12, [rip + xt_aruns]
	xor	r15d, r15d
                                        # implicit-def: $rdi
	.p2align	4, 0x90
.LBB56_16:                              # =>This Inner Loop Header: Depth=1
	mov	r14, qword ptr [rbp + 8]
	test	r14, r14
	je	.LBB56_21
# %bb.17:                               #   in Loop: Header=BB56_16 Depth=1
	cmp	r14, 1
	jne	.LBB56_18
# %bb.19:                               #   in Loop: Header=BB56_16 Depth=1
	mov	rax, qword ptr [rbp]
	jmp	.LBB56_20
	.p2align	4, 0x90
.LBB56_18:                              #   in Loop: Header=BB56_16 Depth=1
	lea	rax, [rbp + 4096]
	lea	rcx, [r14 - 1]
	mov	qword ptr [rbp + 4104], rcx
	mov	rcx, qword ptr [rbp]
	mov	qword ptr [rbp + 4096], rcx
.LBB56_20:                              #   in Loop: Header=BB56_16 Depth=1
	mov	qword ptr [r12], rax
	mov	edx, 4096
	mov	rdi, rbp
	xor	esi, esi
	call	memset@PLT
	mov	rdi, rbp
.LBB56_21:                              #   in Loop: Header=BB56_16 Depth=1
	test	r14, r14
	jne	.LBB56_23
# %bb.22:                               #   in Loop: Header=BB56_16 Depth=1
	mov	r12, qword ptr [r12]
	mov	rbp, qword ptr [r12]
	test	rbp, rbp
	sete	r15b
	jne	.LBB56_16
	jmp	.LBB56_23
.LBB56_7:
	xor	r12d, r12d
	jmp	.LBB56_63
.LBB56_39:
	mov	rsi, r12
	mov	qword ptr [rsp + 24], r15       # 8-byte Spill
	mov	qword ptr [rsp + 8], r14        # 8-byte Spill
	add	rsi, 4135
	mov	r14, rsi
	shr	r14, 12
	mov	rbp, qword ptr [rip + xt_aruns]
	test	rbp, rbp
	sete	r15b
	mov	qword ptr [rsp + 32], rsi       # 8-byte Spill
	je	.LBB56_40
# %bb.41:
	mov	rax, rsi
	and	rax, -4096
	cmp	rax, 1
	mov	qword ptr [rsp + 48], rax       # 8-byte Spill
	adc	rax, 0
	mov	qword ptr [rsp + 40], rax       # 8-byte Spill
	lea	r13, [rip + xt_aruns]
	xor	r15d, r15d
                                        # implicit-def: $r12
	.p2align	4, 0x90
.LBB56_42:                              # =>This Inner Loop Header: Depth=1
	mov	rbx, qword ptr [rbp + 8]
	mov	rcx, rbx
	sub	rcx, r14
	jb	.LBB56_49
# %bb.43:                               #   in Loop: Header=BB56_42 Depth=1
	jbe	.LBB56_45
# %bb.44:                               #   in Loop: Header=BB56_42 Depth=1
	mov	rdx, qword ptr [rsp + 48]       # 8-byte Reload
	lea	rax, [rdx + rbp]
	mov	qword ptr [rbp + rdx + 8], rcx
	mov	rcx, qword ptr [rbp]
	mov	qword ptr [rbp + rdx], rcx
	jmp	.LBB56_46
	.p2align	4, 0x90
.LBB56_45:                              #   in Loop: Header=BB56_42 Depth=1
	mov	rax, qword ptr [rbp]
.LBB56_46:                              #   in Loop: Header=BB56_42 Depth=1
	mov	qword ptr [r13], rax
	cmp	rsi, 4096
	jb	.LBB56_48
# %bb.47:                               #   in Loop: Header=BB56_42 Depth=1
	mov	rdi, rbp
	xor	esi, esi
	mov	rdx, qword ptr [rsp + 40]       # 8-byte Reload
	call	memset@PLT
	mov	rsi, qword ptr [rsp + 32]       # 8-byte Reload
.LBB56_48:                              #   in Loop: Header=BB56_42 Depth=1
	mov	r12, rbp
.LBB56_49:                              #   in Loop: Header=BB56_42 Depth=1
	cmp	rbx, r14
	jae	.LBB56_51
# %bb.50:                               #   in Loop: Header=BB56_42 Depth=1
	mov	r13, qword ptr [r13]
	mov	rbp, qword ptr [r13]
	test	rbp, rbp
	sete	r15b
	jne	.LBB56_42
	jmp	.LBB56_51
.LBB56_40:
                                        # implicit-def: $r12
.LBB56_51:
	test	r15b, 1
	mov	r15, qword ptr [rsp + 24]       # 8-byte Reload
	mov	rbx, qword ptr [rsp + 16]       # 8-byte Reload
	je	.LBB56_57
# %bb.52:
	mov	rax, qword ptr [rip + xt_atop]
	lea	rcx, [rax + r14]
	xor	r12d, r12d
	cmp	byte ptr [rip + xt_aspan], 0
	mov	edx, 393216
	cmove	rdx, r12
	cmp	rcx, rdx
	ja	.LBB56_57
# %bb.53:
	shl	rax, 12
	mov	r12, rax
	add	r12, qword ptr [rip + xt_arena]
	and	rsi, -4096
	mov	edx, 3
	mov	rdi, r12
	call	_sys_mprotect@PLT
	test	eax, eax
	je	.LBB56_55
# %bb.54:
	xor	r12d, r12d
	jmp	.LBB56_56
.LBB56_14:
                                        # implicit-def: $rdi
.LBB56_23:
	test	r15b, 1
	mov	r14, qword ptr [rsp + 8]        # 8-byte Reload
	mov	r15, qword ptr [rsp + 24]       # 8-byte Reload
	lea	r12, [rip + xt_afree]
	je	.LBB56_28
# %bb.24:
	mov	rbp, qword ptr [rip + xt_atop]
	lea	rcx, [rbp + 1]
	xor	edi, edi
	cmp	byte ptr [rip + xt_aspan], 0
	mov	edx, 393216
	cmove	rdx, rdi
	cmp	rcx, rdx
	ja	.LBB56_28
# %bb.25:
	shl	rbp, 12
	add	rbp, qword ptr [rip + xt_arena]
	mov	esi, 4096
	mov	edx, 3
	mov	rdi, rbp
	call	_sys_mprotect@PLT
	test	eax, eax
	je	.LBB56_27
# %bb.26:
	xor	edi, edi
	jmp	.LBB56_28
.LBB56_55:
	add	qword ptr [rip + xt_atop], r14
.LBB56_56:
	mov	rsi, qword ptr [rsp + 32]       # 8-byte Reload
.LBB56_57:
	test	r12, r12
	je	.LBB56_58
# %bb.59:
	cmp	rsi, 4096
	jb	.LBB56_62
# %bb.60:
	mov	rax, r12
	sub	rax, qword ptr [rip + xt_arena]
	shr	rax, 12
	lea	ecx, [rax + 1]
	shl	rax, 2
	add	rax, qword ptr [rip + xt_amap]
	xor	edx, edx
	.p2align	4, 0x90
.LBB56_61:                              # =>This Inner Loop Header: Depth=1
	mov	dword ptr [rax + 4*rdx], ecx
	inc	rdx
	cmp	r14, rdx
	jne	.LBB56_61
	jmp	.LBB56_62
.LBB56_58:
	xor	r12d, r12d
.LBB56_62:
	mov	r14, qword ptr [rsp + 8]        # 8-byte Reload
	jmp	.LBB56_63
.LBB56_27:
	inc	qword ptr [rip + xt_atop]
	mov	rdi, rbp
.LBB56_28:
	test	rdi, rdi
	je	.LBB56_29
# %bb.30:
	mov	eax, r13d
	or	eax, -2147483648
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rdx, rdi
	sub	rdx, qword ptr [rip + xt_arena]
	shr	rdx, 12
	mov	dword ptr [rcx + 4*rdx], eax
	mov	rax, rdi
	sub	rax, r13
	mov	ecx, 4096
	.p2align	4, 0x90
.LBB56_31:                              # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax + rcx]
	mov	rsi, qword ptr [r12 + 8*rbx]
	mov	qword ptr [rax + rcx], rsi
	mov	qword ptr [r12 + 8*rbx], rdx
	sub	rcx, r13
	jne	.LBB56_31
# %bb.32:
	xor	ebp, ebp
	test	rdi, rdi
	je	.LBB56_34
.LBB56_35:
	mov	rcx, r12
	mov	r12, qword ptr [r12 + 8*rbx]
	mov	rax, qword ptr [r12]
	mov	qword ptr [rcx + 8*rbx], rax
	xor	ebp, ebp
	cmp	ebx, 59
	ja	.LBB56_37
# %bb.36:
	cmp	r13, 1
	adc	r13, 0
	xor	ebp, ebp
	mov	rdi, r12
	xor	esi, esi
	mov	rdx, r13
	call	memset@PLT
	jmp	.LBB56_37
.LBB56_29:
	mov	ebp, 2
	test	rdi, rdi
	jne	.LBB56_35
.LBB56_34:
	xor	r12d, r12d
.LBB56_37:
	mov	rbx, qword ptr [rsp + 16]       # 8-byte Reload
	test	bpl, 1
	jne	.LBB56_38
.LBB56_63:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB56_65
# %bb.64:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB56_65:
	test	r12, r12
	jne	.LBB56_67
.LBB56_66:
	lea	rsi, [rip + _xtc_alloc_classarray.msg]
	mov	edx, 42
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB56_67:
	movabs	rax, 5776887618
	mov	qword ptr [r12 + 32], rax
	mov	qword ptr [r12], rbx
	mov	qword ptr [r12 + 8], r15
	mov	qword ptr [r12 + 16], r14
	mov	qword ptr [r12 + 24], 0
	add	r12, 40
	mov	rax, r12
	add	rsp, 56
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.LBB56_38:
                                        # implicit-def: $r12
	test	r12, r12
	jne	.LBB56_67
	jmp	.LBB56_66
.Lfunc_end56:
	.size	_xtc_alloc_classarray, .Lfunc_end56-_xtc_alloc_classarray
                                        # -- End function
	.globl	_xtc_classarray_block           # -- Begin function _xtc_classarray_block
	.p2align	4, 0x90
	.type	_xtc_classarray_block,@function
_xtc_classarray_block:                  # @_xtc_classarray_block
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB57_1
# %bb.3:
	cmp	rax, rdi
	ja	.LBB57_1
# %bb.4:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rcx, [rax + 1610612736]
	cmove	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB57_1
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB57_1
# %bb.6:
	test	ecx, ecx
	js	.LBB57_7
# %bb.8:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	mov	rdi, rcx
	jmp	.LBB57_2
.LBB57_1:
	xor	edi, edi
.LBB57_2:
	lea	rax, [rdi + 40]
	test	rdi, rdi
	cmove	rax, rdi
	ret
.LBB57_7:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	sub	rdi, rdx
	jmp	.LBB57_2
.Lfunc_end57:
	.size	_xtc_classarray_block, .Lfunc_end57-_xtc_classarray_block
                                        # -- End function
	.globl	_xtc_retain_tagged              # -- Begin function _xtc_retain_tagged
	.p2align	4, 0x90
	.type	_xtc_retain_tagged,@function
_xtc_retain_tagged:                     # @_xtc_retain_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB58_9
# %bb.1:
	cmp	rax, rdi
	ja	.LBB58_9
# %bb.4:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rcx, [rax + 1610612736]
	cmove	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB58_9
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB58_9
# %bb.6:
	test	ecx, ecx
	js	.LBB58_12
# %bb.7:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	test	rcx, rcx
	jne	.LBB58_10
.LBB58_13:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB58_14
	.p2align	4, 0x90
.LBB58_16:                              #   in Loop: Header=BB58_14 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB58_18
.LBB58_17:                              #   in Loop: Header=BB58_14 Depth=1
	dec	eax
	je	.LBB58_19
.LBB58_14:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB58_16
# %bb.15:                               #   in Loop: Header=BB58_14 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB58_17
.LBB58_18:
	mov	rdi, rcx
.LBB58_19:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB58_22
# %bb.20:
	add	rdi, -4
	jmp	.LBB58_21
.LBB58_9:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB58_13
.LBB58_10:
	mov	eax, dword ptr [rcx + 36]
	test	eax, eax
	je	.LBB58_22
# %bb.11:
	add	rcx, 36
	mov	rdi, rcx
.LBB58_21:
	lock		inc	dword ptr [rdi]
.LBB58_22:
	ret
.LBB58_12:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	mov	rcx, rdi
	sub	rcx, rdx
	test	rcx, rcx
	jne	.LBB58_10
	jmp	.LBB58_13
.Lfunc_end58:
	.size	_xtc_retain_tagged, .Lfunc_end58-_xtc_retain_tagged
                                        # -- End function
	.globl	_xtc_retain_fwd                 # -- Begin function _xtc_retain_fwd
	.p2align	4, 0x90
	.type	_xtc_retain_fwd,@function
_xtc_retain_fwd:                        # @_xtc_retain_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rcx
	.p2align	4, 0x90
.LBB59_2:                               # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB59_3
# %bb.4:                                #   in Loop: Header=BB59_2 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB59_1
	jmp	.LBB59_6
	.p2align	4, 0x90
.LBB59_3:                               #   in Loop: Header=BB59_2 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB59_6
.LBB59_1:                               #   in Loop: Header=BB59_2 Depth=1
	dec	eax
	jne	.LBB59_2
	jmp	.LBB59_7
.LBB59_6:
	mov	rdi, rcx
.LBB59_7:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB59_9
# %bb.8:
	lock		inc	dword ptr [rdi - 4]
.LBB59_9:
	ret
.Lfunc_end59:
	.size	_xtc_retain_fwd, .Lfunc_end59-_xtc_retain_fwd
                                        # -- End function
	.globl	_xtc_release_tagged             # -- Begin function _xtc_release_tagged
	.p2align	4, 0x90
	.type	_xtc_release_tagged,@function
_xtc_release_tagged:                    # @_xtc_release_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB60_3
# %bb.1:
	cmp	rax, rdi
	ja	.LBB60_3
# %bb.4:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rcx, [rax + 1610612736]
	cmove	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB60_3
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB60_3
# %bb.6:
	test	ecx, ecx
	js	.LBB60_10
# %bb.7:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	jmp	.LBB60_11
.LBB60_3:
	xor	ecx, ecx
.LBB60_11:
	lea	rax, [rcx + 40]
	test	rcx, rcx
	cmove	rax, rcx
	je	.LBB60_15
# %bb.12:
	mov	ecx, dword ptr [rax - 4]
	test	ecx, ecx
	je	.LBB60_24
# %bb.13:
	lea	rcx, [rax - 4]
	lock		dec	dword ptr [rcx]
	jne	.LBB60_24
# %bb.14:
	mov	rdi, rax
	jmp	_xtc_dealloc                    # TAILCALL
.LBB60_15:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB60_16
	.p2align	4, 0x90
.LBB60_18:                              #   in Loop: Header=BB60_16 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB60_20
.LBB60_19:                              #   in Loop: Header=BB60_16 Depth=1
	dec	eax
	je	.LBB60_21
.LBB60_16:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB60_18
# %bb.17:                               #   in Loop: Header=BB60_16 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB60_19
.LBB60_20:
	mov	rdi, rcx
.LBB60_21:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB60_24
# %bb.22:
	lea	rax, [rdi - 4]
	lock		dec	dword ptr [rax]
	jne	.LBB60_24
# %bb.23:
	jmp	_xtc_dealloc                    # TAILCALL
.LBB60_24:
	ret
.LBB60_10:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	mov	rcx, rdi
	sub	rcx, rdx
	jmp	.LBB60_11
.Lfunc_end60:
	.size	_xtc_release_tagged, .Lfunc_end60-_xtc_release_tagged
                                        # -- End function
	.globl	_xtc_release_fwd                # -- Begin function _xtc_release_fwd
	.p2align	4, 0x90
	.type	_xtc_release_fwd,@function
_xtc_release_fwd:                       # @_xtc_release_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rcx
	.p2align	4, 0x90
.LBB61_2:                               # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB61_3
# %bb.4:                                #   in Loop: Header=BB61_2 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB61_1
	jmp	.LBB61_6
	.p2align	4, 0x90
.LBB61_3:                               #   in Loop: Header=BB61_2 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB61_6
.LBB61_1:                               #   in Loop: Header=BB61_2 Depth=1
	dec	eax
	jne	.LBB61_2
	jmp	.LBB61_7
.LBB61_6:
	mov	rdi, rcx
.LBB61_7:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB61_9
# %bb.8:
	lea	rax, [rdi - 4]
	lock		dec	dword ptr [rax]
	je	_xtc_dealloc                    # TAILCALL
.LBB61_9:
	ret
.Lfunc_end61:
	.size	_xtc_release_fwd, .Lfunc_end61-_xtc_release_fwd
                                        # -- End function
	.globl	_xtc_dealloc                    # -- Begin function _xtc_dealloc
	.p2align	4, 0x90
	.type	_xtc_dealloc,@function
_xtc_dealloc:                           # @_xtc_dealloc
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	mov	rbx, rdi
	mov	eax, dword ptr [rdi - 8]
	mov	ecx, eax
	and	ecx, -2
	cmp	ecx, 1481920334
	jne	.LBB62_9
# %bb.1:
	cmp	eax, 1481920335
	jne	.LBB62_3
# %bb.2:
	mov	rdi, rbx
	call	_xtc_weak_zero_for
.LBB62_3:
	mov	rax, qword ptr [rbx]
	mov	rax, qword ptr [rax + 24]
	test	rax, rax
	je	.LBB62_5
# %bb.4:
	mov	dword ptr [rbx - 4], -2147483648
	mov	rdi, rbx
	call	rax
.LBB62_5:
	mov	rax, qword ptr [rbx - 16]
	add	rbx, -16
	cmp	rax, 64
	jae	.LBB62_92
# %bb.6:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_21
	.p2align	4, 0x90
.LBB62_7:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB62_8 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB62_21
.LBB62_8:                               #   Parent Loop BB62_7 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB62_8
	jmp	.LBB62_7
.LBB62_9:
	mov	rdi, rbx
	call	_xtc_weak_zero_for
	mov	rcx, qword ptr [rip + xt_btab]
	test	rcx, rcx
	je	.LBB62_13
# %bb.10:
	mov	rsi, qword ptr [rbx - 40]
	imul	rsi, qword ptr [rbx - 32]
	mov	rdx, rbx
	shr	rdx, 16
	xor	eax, eax
	sub	rsi, 1
	cmovae	rax, rsi
	add	rax, rbx
	shr	rax, 16
	sub	rax, rdx
	setb	sil
	cmp	rax, 4096
	setb	dil
	test	sil, dil
	jne	.LBB62_13
# %bb.11:
	cmp	rax, 4095
	mov	esi, 4095
	cmovb	rsi, rax
	movabs	rdi, -7046029254386353131
	not	rsi
	imul	rdx, rdi
	xor	r8d, r8d
	.p2align	4, 0x90
.LBB62_12:                              # =>This Inner Loop Header: Depth=1
	mov	r9, rdx
	shr	r9, 48
	mov	rax, rbx
	lock		cmpxchg	qword ptr [rcx + 8*r9], r8
	add	rdx, rdi
	inc	rsi
	jne	.LBB62_12
.LBB62_13:
	mov	r15, qword ptr [rbx - 24]
	cmp	dword ptr [rbx - 8], 1481920323
	jne	.LBB62_25
# %bb.14:
	test	r15, r15
	je	.LBB62_16
# %bb.15:
	mov	rdi, rbx
	call	r15
.LBB62_16:
	mov	rax, rbx
	shl	rax, 50
	jne	.LBB62_62
# %bb.17:
	mov	rdi, rbx
	call	_xtc_simd_unwatch
	cmp	qword ptr [rip + _xtc_simd_free_hook], 0
	movabs	r14, 2305843009213693950
	je	.LBB62_47
# %bb.18:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_36
	.p2align	4, 0x90
.LBB62_19:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB62_20 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB62_36
.LBB62_20:                              #   Parent Loop BB62_19 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB62_20
	jmp	.LBB62_19
.LBB62_25:
	test	r15, r15
	je	.LBB62_29
# %bb.26:
	mov	r12, qword ptr [rbx - 40]
	mov	r13, qword ptr [rbx - 32]
	mov	dword ptr [rbx - 4], -2147483648
	test	r13, r13
	je	.LBB62_29
# %bb.27:
	mov	r14, rbx
	.p2align	4, 0x90
.LBB62_28:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, r14
	call	r15
	add	r14, r12
	dec	r13
	jne	.LBB62_28
.LBB62_29:
	lea	r14, [rbx - 40]
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB62_31
# %bb.30:
	cmp	rax, r14
	ja	.LBB62_31
# %bb.32:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rcx, [rax + 1610612736]
	cmove	rcx, rax
	cmp	rcx, r14
	jbe	.LBB62_31
# %bb.33:
	mov	rdx, r14
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB62_31
# %bb.34:
	test	ecx, ecx
	js	.LBB62_71
# %bb.35:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	cmp	rcx, r14
	jne	.LBB62_73
	jmp	.LBB62_77
.LBB62_31:
	xor	ecx, ecx
	cmp	rcx, r14
	je	.LBB62_77
.LBB62_73:
	mov	rax, qword ptr [rbx - 48]
	add	rbx, -48
	cmp	rax, 64
	jae	.LBB62_92
# %bb.74:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_21
	.p2align	4, 0x90
.LBB62_75:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB62_76 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB62_21
.LBB62_76:                              #   Parent Loop BB62_75 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB62_76
	jmp	.LBB62_75
.LBB62_21:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB62_22
# %bb.90:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_92
# %bb.91:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB62_92:
	mov	rdi, rbx
.LBB62_93:
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	jmp	free@PLT                        # TAILCALL
.LBB62_22:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [rbx], rdi
	mov	qword ptr [rsi + 8*rax], rbx
.LBB62_23:
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_101
# %bb.24:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB62_101
.LBB62_36:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB62_39
# %bb.37:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	.p2align	4, 0x90
.LBB62_38:                              # =>This Inner Loop Header: Depth=1
	lea	rsi, [rcx + rax]
	mov	rdi, rsi
	shr	rdi
	and	rsi, r14
	cmp	qword ptr [rdx + 8*rsi], rbx
	lea	rsi, [rdi + 1]
	cmova	rcx, rdi
	cmovbe	rax, rsi
	cmp	rax, rcx
	jb	.LBB62_38
	jmp	.LBB62_40
.LBB62_39:
	xor	eax, eax
.LBB62_40:
	mov	rsi, -1
	test	rax, rax
	je	.LBB62_43
# %bb.41:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	mov	rax, qword ptr [rcx + rax - 8]
	sub	rax, rbx
	jbe	.LBB62_43
# %bb.42:
	mov	rsi, rax
.LBB62_43:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_45
# %bb.44:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB62_45:
	test	rsi, rsi
	jle	.LBB62_47
# %bb.46:
	mov	rdi, rbx
	call	qword ptr [rip + _xtc_simd_free_hook]
.LBB62_47:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB62_49
	jmp	.LBB62_50
	.p2align	4, 0x90
.LBB62_48:                              #   Parent Loop BB62_49 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB62_48
.LBB62_49:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB62_48 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	jne	.LBB62_48
.LBB62_50:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB62_54
# %bb.51:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	mov	rsi, rax
	.p2align	4, 0x90
.LBB62_52:                              # =>This Inner Loop Header: Depth=1
	lea	rdi, [rsi + rcx]
	mov	r8, rdi
	shr	r8
	and	rdi, r14
	cmp	qword ptr [rdx + 8*rdi], rbx
	lea	rdi, [r8 + 1]
	cmova	rsi, r8
	cmovbe	rcx, rdi
	cmp	rcx, rsi
	jb	.LBB62_52
# %bb.53:
	test	rcx, rcx
	jne	.LBB62_55
	jmp	.LBB62_60
.LBB62_54:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB62_60
.LBB62_55:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	rdi, rcx
	shl	rdi, 4
	cmp	qword ptr [rdx + rdi - 16], rbx
	jne	.LBB62_60
# %bb.56:
	cmp	rcx, rax
	jae	.LBB62_59
# %bb.57:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	add	rdx, rdi
	.p2align	4, 0x90
.LBB62_58:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdx]
	movups	xmmword ptr [rdx - 16], xmm0
	movzx	edi, byte ptr [rsi + rcx]
	mov	byte ptr [rsi + rcx - 1], dil
	inc	rcx
	add	rdx, 16
	cmp	rax, rcx
	jne	.LBB62_58
.LBB62_59:
	dec	rax
	mov	qword ptr [rip + xt_simd_n], rax
.LBB62_60:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_62
# %bb.61:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB62_62:
	mov	rdi, qword ptr [rbx - 48]
	test	rdi, rdi
	je	.LBB62_101
# %bb.63:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB62_93
# %bb.64:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_67
	.p2align	4, 0x90
.LBB62_65:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB62_66 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB62_67
.LBB62_66:                              #   Parent Loop BB62_65 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB62_66
	jmp	.LBB62_65
.LBB62_67:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB62_70
# %bb.68:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_93
# %bb.69:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB62_93
.LBB62_70:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	jmp	.LBB62_23
.LBB62_71:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, r14
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	mov	rcx, r14
	sub	rcx, rdx
	cmp	rcx, r14
	jne	.LBB62_73
.LBB62_77:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB62_79
	jmp	.LBB62_80
	.p2align	4, 0x90
.LBB62_78:                              #   Parent Loop BB62_79 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB62_78
.LBB62_79:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB62_78 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	jne	.LBB62_78
.LBB62_80:
	mov	rdx, r14
	sub	rdx, qword ptr [rip + xt_arena]
	shr	rdx, 12
	mov	rcx, qword ptr [rip + xt_amap]
	mov	eax, dword ptr [rcx + 4*rdx]
	test	eax, eax
	js	.LBB62_94
# %bb.81:
	lea	rdi, [rcx + 4*rdx]
	mov	rcx, qword ptr [rip + xt_atop]
	lea	rsi, [rdx + 1]
	mov	r15d, 1
	cmp	rsi, rcx
	jae	.LBB62_86
# %bb.82:
	sub	rcx, rdx
	.p2align	4, 0x90
.LBB62_83:                              # =>This Inner Loop Header: Depth=1
	cmp	dword ptr [rdi + 4*r15], eax
	jne	.LBB62_86
# %bb.84:                               #   in Loop: Header=BB62_83 Depth=1
	inc	r15
	cmp	rcx, r15
	jne	.LBB62_83
# %bb.85:
	mov	r15, rcx
.LBB62_86:
	test	r15, r15
	je	.LBB62_88
# %bb.87:
	lea	rdx, [4*r15]
	xor	esi, esi
	call	memset@PLT
.LBB62_88:
	mov	qword ptr [rbx - 32], r15
	lea	rax, [rip + xt_aruns]
	jmp	.LBB62_99
.LBB62_94:
	and	eax, 2147483647
	cmp	eax, 17
	jb	.LBB62_97
# %bb.95:
	mov	edx, 16
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB62_96:                              # =>This Inner Loop Header: Depth=1
	add	rdx, rdx
	inc	rcx
	cmp	rdx, rax
	jb	.LBB62_96
	jmp	.LBB62_98
.LBB62_97:
	xor	ecx, ecx
.LBB62_98:
	lea	rax, [rip + xt_afree]
	lea	rax, [rax + 8*rcx]
.LBB62_99:
	mov	rcx, qword ptr [rax]
	mov	qword ptr [r14], rcx
	mov	qword ptr [rax], r14
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB62_101
# %bb.100:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB62_101:
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.Lfunc_end62:
	.size	_xtc_dealloc, .Lfunc_end62-_xtc_dealloc
                                        # -- End function
	.globl	_xtc_retain_tagged_regs         # -- Begin function _xtc_retain_tagged_regs
	.p2align	4, 0x90
	.type	_xtc_retain_tagged_regs,@function
_xtc_retain_tagged_regs:                # @_xtc_retain_tagged_regs
# %bb.0:
	#APP

	push	rax
	push	rcx
	push	rdx
	push	rsi
	push	rdi
	push	r8
	push	r9
	push	r10
	push	r11
	sub	rsp, 256
	movdqu	xmmword ptr [rsp], xmm0
	movdqu	xmmword ptr [rsp + 16], xmm1
	movdqu	xmmword ptr [rsp + 32], xmm2
	movdqu	xmmword ptr [rsp + 48], xmm3
	movdqu	xmmword ptr [rsp + 64], xmm4
	movdqu	xmmword ptr [rsp + 80], xmm5
	movdqu	xmmword ptr [rsp + 96], xmm6
	movdqu	xmmword ptr [rsp + 112], xmm7
	movdqu	xmmword ptr [rsp + 128], xmm8
	movdqu	xmmword ptr [rsp + 144], xmm9
	movdqu	xmmword ptr [rsp + 160], xmm10
	movdqu	xmmword ptr [rsp + 176], xmm11
	movdqu	xmmword ptr [rsp + 192], xmm12
	movdqu	xmmword ptr [rsp + 208], xmm13
	movdqu	xmmword ptr [rsp + 224], xmm14
	movdqu	xmmword ptr [rsp + 240], xmm15
	mov	rdi, rax
	call	_xtc_retain_tagged
	movdqu	xmm0, xmmword ptr [rsp]
	movdqu	xmm1, xmmword ptr [rsp + 16]
	movdqu	xmm2, xmmword ptr [rsp + 32]
	movdqu	xmm3, xmmword ptr [rsp + 48]
	movdqu	xmm4, xmmword ptr [rsp + 64]
	movdqu	xmm5, xmmword ptr [rsp + 80]
	movdqu	xmm6, xmmword ptr [rsp + 96]
	movdqu	xmm7, xmmword ptr [rsp + 112]
	movdqu	xmm8, xmmword ptr [rsp + 128]
	movdqu	xmm9, xmmword ptr [rsp + 144]
	movdqu	xmm10, xmmword ptr [rsp + 160]
	movdqu	xmm11, xmmword ptr [rsp + 176]
	movdqu	xmm12, xmmword ptr [rsp + 192]
	movdqu	xmm13, xmmword ptr [rsp + 208]
	movdqu	xmm14, xmmword ptr [rsp + 224]
	movdqu	xmm15, xmmword ptr [rsp + 240]
	add	rsp, 256
	pop	r11
	pop	r10
	pop	r9
	pop	r8
	pop	rdi
	pop	rsi
	pop	rdx
	pop	rcx
	pop	rax
	ret


	#NO_APP
.Lfunc_end63:
	.size	_xtc_retain_tagged_regs, .Lfunc_end63-_xtc_retain_tagged_regs
                                        # -- End function
	.globl	_xtc_weak_zero_for              # -- Begin function _xtc_weak_zero_for
	.p2align	4, 0x90
	.type	_xtc_weak_zero_for,@function
_xtc_weak_zero_for:                     # @_xtc_weak_zero_for
# %bb.0:
	test	rdi, rdi
	je	.LBB64_27
# %bb.1:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB64_4
	.p2align	4, 0x90
.LBB64_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB64_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB64_4
.LBB64_3:                               #   Parent Loop BB64_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB64_3
	jmp	.LBB64_2
.LBB64_4:
	mov	ecx, dword ptr [rdi - 8]
	mov	al, 1
	cmp	ecx, 1481920322
	je	.LBB64_14
# %bb.5:
	cmp	ecx, 1481920335
	jne	.LBB64_19
# %bb.6:
	mov	rcx, qword ptr [rip + xt_wtab_cap]
	test	rcx, rcx
	je	.LBB64_16
# %bb.7:
	mov	rdx, rdi
	shr	rdx, 3
	mov	rsi, rdi
	shr	rsi, 20
	xor	rsi, rdx
	mov	r8d, 3982152891
	imul	r8, rsi
	mov	rdx, r8
	shr	rdx, 11
	xor	rdx, r8
	dec	rcx
	and	rdx, rcx
	mov	r8, qword ptr [rip + xt_wtab]
                                        # implicit-def: $rsi
	jmp	.LBB64_10
	.p2align	4, 0x90
.LBB64_8:                               #   in Loop: Header=BB64_10 Depth=1
	add	r10, r8
	xor	r9d, r9d
	mov	rsi, r10
.LBB64_9:                               #   in Loop: Header=BB64_10 Depth=1
	test	r9b, r9b
	je	.LBB64_17
.LBB64_10:                              # =>This Inner Loop Header: Depth=1
	mov	r10, rdx
	shl	r10, 4
	mov	r9, qword ptr [r8 + r10]
	cmp	r9, rdi
	je	.LBB64_8
# %bb.11:                               #   in Loop: Header=BB64_10 Depth=1
	test	r9, r9
	je	.LBB64_13
# %bb.12:                               #   in Loop: Header=BB64_10 Depth=1
	inc	rdx
	and	rdx, rcx
	mov	r9b, 1
	jmp	.LBB64_9
	.p2align	4, 0x90
.LBB64_13:                              #   in Loop: Header=BB64_10 Depth=1
	xor	esi, esi
	xor	r9d, r9d
	jmp	.LBB64_9
.LBB64_14:
	add	rdi, -16
	test	rdi, rdi
	jne	.LBB64_20
	jmp	.LBB64_25
.LBB64_16:
	xor	esi, esi
.LBB64_17:
	test	rsi, rsi
	je	.LBB64_19
# %bb.18:
	mov	rdi, qword ptr [rsi + 8]
	mov	qword ptr [rsi], 1
	mov	qword ptr [rsi + 8], 0
	dec	qword ptr [rip + xt_wtab_n]
	xor	eax, eax
	test	rdi, rdi
	jne	.LBB64_20
	jmp	.LBB64_25
.LBB64_19:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB64_25
.LBB64_20:
	mov	rcx, qword ptr [rdi]
	test	rcx, rcx
	je	.LBB64_23
# %bb.21:
	xorps	xmm0, xmm0
	.p2align	4, 0x90
.LBB64_22:                              # =>This Inner Loop Header: Depth=1
	mov	rdx, qword ptr [rcx - 8]
	movups	xmmword ptr [rcx - 16], xmm0
	mov	qword ptr [rcx], 0
	mov	rcx, rdx
	test	rdx, rdx
	jne	.LBB64_22
.LBB64_23:
	mov	qword ptr [rdi], 0
	test	al, al
	jne	.LBB64_25
# %bb.24:
	mov	rax, qword ptr [rip + xt_wcell_free]
	mov	qword ptr [rdi], rax
	mov	qword ptr [rip + xt_wcell_free], rdi
.LBB64_25:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB64_27
# %bb.26:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB64_27:
	ret
.Lfunc_end64:
	.size	_xtc_weak_zero_for, .Lfunc_end64-_xtc_weak_zero_for
                                        # -- End function
	.globl	_xtc_weak_unregister            # -- Begin function _xtc_weak_unregister
	.p2align	4, 0x90
	.type	_xtc_weak_unregister,@function
_xtc_weak_unregister:                   # @_xtc_weak_unregister
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB65_3
	.p2align	4, 0x90
.LBB65_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB65_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB65_3
.LBB65_2:                               #   Parent Loop BB65_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB65_2
	jmp	.LBB65_1
.LBB65_3:
	mov	rax, qword ptr [rdi - 16]
	test	rax, rax
	je	.LBB65_8
# %bb.4:
	lea	rcx, [rdi - 16]
	cmp	qword ptr [rax], rdi
	jne	.LBB65_7
# %bb.5:
	mov	rdx, qword ptr [rdi - 8]
	mov	qword ptr [rax], rdx
	test	rdx, rdx
	je	.LBB65_7
# %bb.6:
	mov	qword ptr [rdx - 16], rax
.LBB65_7:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rcx], xmm0
.LBB65_8:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB65_10
# %bb.9:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB65_10:
	ret
.Lfunc_end65:
	.size	_xtc_weak_unregister, .Lfunc_end65-_xtc_weak_unregister
                                        # -- End function
	.globl	_xtc_fwd_init                   # -- Begin function _xtc_fwd_init
	.p2align	4, 0x90
	.type	_xtc_fwd_init,@function
_xtc_fwd_init:                          # @_xtc_fwd_init
# %bb.0:
	mov	eax, edi
	sub	eax, esi
	mov	dword ptr [rdi - 8], eax
	mov	dword ptr [rdi - 4], -1073692672
	ret
.Lfunc_end66:
	.size	_xtc_fwd_init, .Lfunc_end66-_xtc_fwd_init
                                        # -- End function
	.globl	_xtc_fwd_init_n                 # -- Begin function _xtc_fwd_init_n
	.p2align	4, 0x90
	.type	_xtc_fwd_init_n,@function
_xtc_fwd_init_n:                        # @_xtc_fwd_init_n
# %bb.0:
	test	rsi, rsi
	je	.LBB67_3
# %bb.1:
	mov	eax, edi
	sub	eax, ecx
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB67_2:                               # =>This Inner Loop Header: Depth=1
	lea	r8d, [rax + rcx]
	mov	dword ptr [rdi + rcx - 8], r8d
	mov	dword ptr [rdi + rcx - 4], -1073692672
	add	rcx, rdx
	dec	rsi
	jne	.LBB67_2
.LBB67_3:
	ret
.Lfunc_end67:
	.size	_xtc_fwd_init_n, .Lfunc_end67-_xtc_fwd_init_n
                                        # -- End function
	.globl	_xtc_weak_register              # -- Begin function _xtc_weak_register
	.p2align	4, 0x90
	.type	_xtc_weak_register,@function
_xtc_weak_register:                     # @_xtc_weak_register
# %bb.0:
	push	r15
	push	r14
	push	rbx
	test	rsi, rsi
	je	.LBB68_4
# %bb.1:
	mov	rcx, qword ptr [rip + xt_arena]
	test	rcx, rcx
	je	.LBB68_5
# %bb.2:
	cmp	rcx, rsi
	ja	.LBB68_5
# %bb.6:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rax, [rcx + 1610612736]
	cmove	rax, rcx
	cmp	rax, rsi
	jbe	.LBB68_5
# %bb.7:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB68_5
# %bb.8:
	test	r8d, r8d
	js	.LBB68_12
# %bb.9:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	test	r8, r8
	jne	.LBB68_13
	jmp	.LBB68_37
.LBB68_5:
	xor	r8d, r8d
	test	r8, r8
	je	.LBB68_37
.LBB68_13:
	test	rcx, rcx
	je	.LBB68_16
# %bb.14:
	cmp	rcx, rsi
	ja	.LBB68_16
# %bb.17:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rax, [rcx + 1610612736]
	cmove	rax, rcx
	cmp	rax, rsi
	jbe	.LBB68_16
# %bb.18:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB68_16
# %bb.19:
	test	r8d, r8d
	js	.LBB68_23
# %bb.20:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	jmp	.LBB68_24
.LBB68_4:
	xor	esi, esi
	jmp	.LBB68_37
.LBB68_16:
	xor	r8d, r8d
.LBB68_24:
	add	r8, 40
	cmp	r8, rsi
	je	.LBB68_37
# %bb.25:
	test	rcx, rcx
	je	.LBB68_28
# %bb.26:
	cmp	rcx, rsi
	ja	.LBB68_28
# %bb.29:
	cmp	byte ptr [rip + xt_aspan], 0
	lea	rax, [rcx + 1610612736]
	cmove	rax, rcx
	cmp	rax, rsi
	jbe	.LBB68_28
# %bb.30:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB68_28
# %bb.31:
	test	r8d, r8d
	js	.LBB68_35
# %bb.32:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	jmp	.LBB68_36
.LBB68_28:
	xor	r8d, r8d
.LBB68_36:
	lea	rsi, [r8 + 40]
	test	r8, r8
	cmove	rsi, r8
.LBB68_37:
	cmp	rsi, 65536
	jb	.LBB68_44
# %bb.38:
	cmp	dword ptr [rsi - 4], -1073741824
	jb	.LBB68_44
# %bb.39:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB68_40
	.p2align	4, 0x90
.LBB68_42:                              #   in Loop: Header=BB68_40 Depth=1
	mov	rcx, rsi
	cmp	edx, -1073741825
	jbe	.LBB68_47
.LBB68_43:                              #   in Loop: Header=BB68_40 Depth=1
	dec	eax
	je	.LBB68_44
.LBB68_40:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rsi - 4]
	cmp	edx, -1073741824
	jb	.LBB68_42
# %bb.41:                               #   in Loop: Header=BB68_40 Depth=1
	mov	r8d, dword ptr [rsi - 8]
	sub	rsi, r8
	cmp	edx, -1073741825
	ja	.LBB68_43
.LBB68_47:
	mov	rsi, rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB68_45
	jmp	.LBB68_48
.LBB68_44:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB68_48
	.p2align	4, 0x90
.LBB68_45:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB68_46 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB68_48
.LBB68_46:                              #   Parent Loop BB68_45 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB68_46
	jmp	.LBB68_45
.LBB68_48:
	mov	rax, qword ptr [rdi - 16]
	test	rax, rax
	je	.LBB68_53
# %bb.49:
	lea	rcx, [rdi - 16]
	cmp	qword ptr [rax], rdi
	jne	.LBB68_52
# %bb.50:
	mov	rdx, qword ptr [rdi - 8]
	mov	qword ptr [rax], rdx
	test	rdx, rdx
	je	.LBB68_52
# %bb.51:
	mov	qword ptr [rdx - 16], rax
.LBB68_52:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rcx], xmm0
.LBB68_53:
	test	rsi, rsi
	je	.LBB68_56
# %bb.54:
	mov	eax, dword ptr [rsi - 8]
	cmp	eax, 1481920322
	jne	.LBB68_57
# %bb.55:
	add	rsi, -16
	test	rsi, rsi
	jne	.LBB68_80
	jmp	.LBB68_83
.LBB68_57:
	mov	ecx, eax
	and	ecx, -2
	cmp	ecx, 1481920334
	jne	.LBB68_56
# %bb.58:
	cmp	eax, 1481920335
	jne	.LBB68_68
# %bb.59:
	mov	rax, qword ptr [rip + xt_wtab_cap]
	test	rax, rax
	je	.LBB68_71
# %bb.60:
	mov	rcx, rsi
	shr	rcx, 3
	mov	rdx, rsi
	shr	rdx, 20
	xor	rdx, rcx
	mov	r8d, 3982152891
	imul	r8, rdx
	mov	rcx, r8
	shr	rcx, 11
	xor	rcx, r8
	dec	rax
	and	rcx, rax
	mov	r8, qword ptr [rip + xt_wtab]
                                        # implicit-def: $rdx
	jmp	.LBB68_63
	.p2align	4, 0x90
.LBB68_61:                              #   in Loop: Header=BB68_63 Depth=1
	add	r10, r8
	xor	r9d, r9d
	mov	rdx, r10
.LBB68_62:                              #   in Loop: Header=BB68_63 Depth=1
	test	r9b, r9b
	je	.LBB68_69
.LBB68_63:                              # =>This Inner Loop Header: Depth=1
	mov	r10, rcx
	shl	r10, 4
	mov	r9, qword ptr [r8 + r10]
	cmp	r9, rsi
	je	.LBB68_61
# %bb.64:                               #   in Loop: Header=BB68_63 Depth=1
	test	r9, r9
	je	.LBB68_66
# %bb.65:                               #   in Loop: Header=BB68_63 Depth=1
	inc	rcx
	and	rcx, rax
	mov	r9b, 1
	jmp	.LBB68_62
	.p2align	4, 0x90
.LBB68_66:                              #   in Loop: Header=BB68_63 Depth=1
	xor	edx, edx
	xor	r9d, r9d
	jmp	.LBB68_62
.LBB68_56:
	xor	esi, esi
	test	rsi, rsi
	je	.LBB68_83
.LBB68_80:
	mov	rax, qword ptr [rsi]
	mov	qword ptr [rdi - 16], rsi
	mov	qword ptr [rdi - 8], rax
	test	rax, rax
	je	.LBB68_82
# %bb.81:
	lea	rcx, [rdi - 8]
	mov	qword ptr [rax - 16], rcx
.LBB68_82:
	mov	qword ptr [rsi], rdi
.LBB68_83:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB68_85
# %bb.84:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB68_85:
	pop	rbx
	pop	r14
	pop	r15
	ret
.LBB68_68:
	xor	edx, edx
.LBB68_69:
	test	rdx, rdx
	je	.LBB68_72
.LBB68_70:
	mov	rsi, qword ptr [rdx + 8]
	test	rsi, rsi
	jne	.LBB68_80
	jmp	.LBB68_83
.LBB68_71:
	xor	edx, edx
	test	rdx, rdx
	jne	.LBB68_70
.LBB68_72:
	mov	r14, rdi
	cmp	qword ptr [rip + xt_wcell_free], 0
	jne	.LBB68_79
# %bb.73:
	mov	rbx, rsi
	mov	edi, 1
	mov	esi, 4104
	call	calloc@PLT
	test	rax, rax
	je	.LBB68_75
# %bb.74:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB68_76
.LBB68_12:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	mov	r8, rsi
	sub	r8, rdx
	test	r8, r8
	jne	.LBB68_13
	jmp	.LBB68_37
.LBB68_23:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	mov	r8, rsi
	sub	r8, rdx
	jmp	.LBB68_24
.LBB68_35:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	sub	rsi, rdx
	mov	r8, rsi
	jmp	.LBB68_36
.LBB68_75:
	xor	eax, eax
.LBB68_76:
	lea	rcx, [rax + 8]
	mov	edx, 511
	mov	rsi, rbx
	.p2align	4, 0x90
.LBB68_77:                              # =>This Inner Loop Header: Depth=1
	mov	qword ptr [rcx - 8], rcx
	add	rcx, 8
	dec	rdx
	jne	.LBB68_77
# %bb.78:
	mov	qword ptr [rax + 4088], 0
	mov	qword ptr [rip + xt_wcell_free], rax
.LBB68_79:
	mov	rbx, qword ptr [rip + xt_wcell_free]
	mov	rax, qword ptr [rbx]
	mov	qword ptr [rip + xt_wcell_free], rax
	mov	qword ptr [rbx], 0
	mov	rdi, rsi
	mov	r15, rsi
	mov	rsi, rbx
	call	xt_wtab_put
	mov	rsi, rbx
	mov	dword ptr [r15 - 8], 1481920335
	mov	rdi, r14
	test	rsi, rsi
	jne	.LBB68_80
	jmp	.LBB68_83
.Lfunc_end68:
	.size	_xtc_weak_register, .Lfunc_end68-_xtc_weak_register
                                        # -- End function
	.globl	_xtc_weak_load                  # -- Begin function _xtc_weak_load
	.p2align	4, 0x90
	.type	_xtc_weak_load,@function
_xtc_weak_load:                         # @_xtc_weak_load
# %bb.0:
	mov	rax, qword ptr [rdi]
	ret
.Lfunc_end69:
	.size	_xtc_weak_load, .Lfunc_end69-_xtc_weak_load
                                        # -- End function
	.globl	srandom                         # -- Begin function srandom
	.p2align	4, 0x90
	.type	srandom,@function
srandom:                                # @srandom
# %bb.0:
                                        # kill: def $edi killed $edi def $rdi
	cmp	edi, 1
	adc	edi, 0
	mov	qword ptr [rip + xt_rand_state], rdi
	ret
.Lfunc_end70:
	.size	srandom, .Lfunc_end70-srandom
                                        # -- End function
	.globl	random                          # -- Begin function random
	.p2align	4, 0x90
	.type	random,@function
random:                                 # @random
# %bb.0:
	mov	rax, qword ptr [rip + xt_rand_state]
	mov	rcx, rax
	shl	rcx, 13
	xor	rcx, rax
	mov	rdx, rcx
	shr	rdx, 7
	xor	rdx, rcx
	mov	rax, rdx
	shl	rax, 17
	xor	rax, rdx
	mov	qword ptr [rip + xt_rand_state], rax
	shr	rax, 17
	and	eax, 2147483647
	ret
.Lfunc_end71:
	.size	random, .Lfunc_end71-random
                                        # -- End function
	.globl	_xt_srand                       # -- Begin function _xt_srand
	.p2align	4, 0x90
	.type	_xt_srand,@function
_xt_srand:                              # @_xt_srand
# %bb.0:
                                        # kill: def $edi killed $edi def $rdi
	cmp	edi, 1
	adc	edi, 0
	mov	qword ptr [rip + xt_rand_state], rdi
	ret
.Lfunc_end72:
	.size	_xt_srand, .Lfunc_end72-_xt_srand
                                        # -- End function
	.globl	_xt_rand_u32                    # -- Begin function _xt_rand_u32
	.p2align	4, 0x90
	.type	_xt_rand_u32,@function
_xt_rand_u32:                           # @_xt_rand_u32
# %bb.0:
	mov	rax, qword ptr [rip + xt_rand_state]
	mov	rcx, rax
	shl	rcx, 13
	xor	rcx, rax
	mov	rax, rcx
	shr	rax, 7
	xor	rax, rcx
	mov	rcx, rax
	shl	rcx, 17
	xor	rcx, rax
	mov	rax, rcx
	shl	rax, 13
	xor	rax, rcx
	shr	rcx
	and	ecx, -65536
	mov	rdx, rax
	shr	rdx, 7
	xor	rdx, rax
	mov	rax, rdx
	shl	rax, 17
	xor	rax, rdx
	mov	qword ptr [rip + xt_rand_state], rax
	shr	rax, 17
	and	eax, 2147483647
	xor	eax, ecx
                                        # kill: def $eax killed $eax killed $rax
	ret
.Lfunc_end73:
	.size	_xt_rand_u32, .Lfunc_end73-_xt_rand_u32
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function _xt_rand_f
.LCPI74_0:
	.long	0x30000000                      # float 4.65661287E-10
.LCPI74_1:
	.long	0x3f000000                      # float 0.5
	.text
	.globl	_xt_rand_f
	.p2align	4, 0x90
	.type	_xt_rand_f,@function
_xt_rand_f:                             # @_xt_rand_f
# %bb.0:
	mov	rax, qword ptr [rip + xt_rand_state]
	mov	rcx, rax
	shl	rcx, 13
	xor	rcx, rax
	mov	rax, rcx
	shr	rax, 7
	xor	rax, rcx
	mov	rcx, rax
	shl	rcx, 17
	xor	rcx, rax
	mov	qword ptr [rip + xt_rand_state], rcx
	shr	rcx, 17
	and	ecx, 2147483647
	cvtsi2ss	xmm0, ecx
	mulss	xmm0, dword ptr [rip + .LCPI74_0]
	movss	xmm1, dword ptr [rip + .LCPI74_1] # xmm1 = [5.0E-1,0.0E+0,0.0E+0,0.0E+0]
	mulss	xmm0, xmm1
	addss	xmm0, xmm1
	ret
.Lfunc_end74:
	.size	_xt_rand_f, .Lfunc_end74-_xt_rand_f
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_rand_d
.LCPI75_0:
	.quad	0x3e00000000000000              # double 4.6566128730773926E-10
.LCPI75_1:
	.quad	0x3fe0000000000000              # double 0.5
	.text
	.globl	_xt_rand_d
	.p2align	4, 0x90
	.type	_xt_rand_d,@function
_xt_rand_d:                             # @_xt_rand_d
# %bb.0:
	mov	rax, qword ptr [rip + xt_rand_state]
	mov	rcx, rax
	shl	rcx, 13
	xor	rcx, rax
	mov	rax, rcx
	shr	rax, 7
	xor	rax, rcx
	mov	rcx, rax
	shl	rcx, 17
	xor	rcx, rax
	mov	qword ptr [rip + xt_rand_state], rcx
	shr	rcx, 17
	and	ecx, 2147483647
	cvtsi2sd	xmm0, ecx
	mulsd	xmm0, qword ptr [rip + .LCPI75_0]
	movsd	xmm1, qword ptr [rip + .LCPI75_1] # xmm1 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, xmm1
	ret
.Lfunc_end75:
	.size	_xt_rand_d, .Lfunc_end75-_xt_rand_d
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_reset
.LCPI76_0:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
	.text
	.globl	_xt_clk_reset
	.p2align	4, 0x90
	.type	_xt_clk_reset,@function
_xt_clk_reset:                          # @_xt_clk_reset
# %bb.0:
	sub	rsp, 24
	mov	rsi, rsp
	mov	edi, 1
	call	_sys_clock_gettime@PLT
	cvtsi2sd	xmm0, qword ptr [rsp]
	cvtsi2sd	xmm1, qword ptr [rsp + 8]
	mulsd	xmm1, qword ptr [rip + .LCPI76_0]
	addsd	xmm1, xmm0
	movsd	qword ptr [rip + xt_clk_origin], xmm1
	add	rsp, 24
	ret
.Lfunc_end76:
	.size	_xt_clk_reset, .Lfunc_end76-_xt_clk_reset
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_ticks
.LCPI77_0:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI77_1:
	.quad	0x412e848000000000              # double 1.0E+6
	.text
	.globl	_xt_clk_ticks
	.p2align	4, 0x90
	.type	_xt_clk_ticks,@function
_xt_clk_ticks:                          # @_xt_clk_ticks
# %bb.0:
	sub	rsp, 24
	mov	rsi, rsp
	mov	edi, 1
	call	_sys_clock_gettime@PLT
	cvtsi2sd	xmm0, qword ptr [rsp]
	cvtsi2sd	xmm1, qword ptr [rsp + 8]
	mulsd	xmm1, qword ptr [rip + .LCPI77_0]
	addsd	xmm1, xmm0
	subsd	xmm1, qword ptr [rip + xt_clk_origin]
	mulsd	xmm1, qword ptr [rip + .LCPI77_1]
	cvttsd2si	rax, xmm1
                                        # kill: def $eax killed $eax killed $rax
	add	rsp, 24
	ret
.Lfunc_end77:
	.size	_xt_clk_ticks, .Lfunc_end77-_xt_clk_ticks
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_delay
.LCPI78_0:
	.quad	0x404e000000000000              # double 60
.LCPI78_1:
	.quad	0x41cdcd6500000000              # double 1.0E+9
.LCPI78_2:
	.quad	0x43e0000000000000              # double 9.2233720368547758E+18
	.text
	.globl	_xt_clk_delay
	.p2align	4, 0x90
	.type	_xt_clk_delay,@function
_xt_clk_delay:                          # @_xt_clk_delay
# %bb.0:
	sub	rsp, 24
	mov	eax, edi
	cvtsi2sd	xmm0, rax
	divsd	xmm0, qword ptr [rip + .LCPI78_0]
	mulsd	xmm0, qword ptr [rip + .LCPI78_1]
	cvttsd2si	rax, xmm0
	mov	rcx, rax
	sar	rcx, 63
	subsd	xmm0, qword ptr [rip + .LCPI78_2]
	cvttsd2si	rsi, xmm0
	and	rsi, rcx
	or	rsi, rax
	mov	rax, rsi
	shr	rax, 9
	movabs	rcx, 19342813113834067
	mul	rcx
	shr	rdx, 11
	mov	qword ptr [rsp], rdx
	imul	rax, rdx, 1000000000
	sub	rsi, rax
	mov	qword ptr [rsp + 8], rsi
	mov	rdi, rsp
	xor	esi, esi
	call	_sys_nanosleep@PLT
	add	rsp, 24
	ret
.Lfunc_end78:
	.size	_xt_clk_delay, .Lfunc_end78-_xt_clk_delay
                                        # -- End function
	.globl	_xtc_bank                       # -- Begin function _xtc_bank
	.p2align	4, 0x90
	.type	_xtc_bank,@function
_xtc_bank:                              # @_xtc_bank
# %bb.0:
	cmp	dil, 1
	jbe	.LBB79_2
# %bb.1:
	xor	eax, eax
	ret
.LBB79_2:
	push	rbx
	movzx	eax, dil
	shl	eax, 11
	lea	rcx, [rip + xt_bank_regions]
	add	rcx, rax
	movzx	eax, sil
	lea	rbx, [rcx + 8*rax]
	cmp	qword ptr [rcx + 8*rax], 0
	jne	.LBB79_7
# %bb.3:
	mov	edi, 1
	mov	esi, 12296
	call	calloc@PLT
	test	rax, rax
	je	.LBB79_4
# %bb.5:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB79_6
.LBB79_4:
	xor	eax, eax
.LBB79_6:
	mov	qword ptr [rbx], rax
.LBB79_7:
	mov	rax, qword ptr [rbx]
	pop	rbx
	ret
.Lfunc_end79:
	.size	_xtc_bank, .Lfunc_end79-_xtc_bank
                                        # -- End function
	.globl	_xt_threads_multi               # -- Begin function _xt_threads_multi
	.p2align	4, 0x90
	.type	_xt_threads_multi,@function
_xt_threads_multi:                      # @_xt_threads_multi
# %bb.0:
	mov	eax, dword ptr [rip + _xt_threads_active]
	ret
.Lfunc_end80:
	.size	_xt_threads_multi, .Lfunc_end80-_xt_threads_multi
                                        # -- End function
	.globl	_xt_thread_create               # -- Begin function _xt_thread_create
	.p2align	4, 0x90
	.type	_xt_thread_create,@function
_xt_thread_create:                      # @_xt_thread_create
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	push	rax
	test	rdi, rdi
	je	.LBB81_74
# %bb.1:
	mov	r12, rsi
	mov	r13, rdi
	call	_xt_libc_addr@PLT
	mov	byte ptr [rax + 1], 1
	mov	byte ptr [rax + 3], 1
	mov	dword ptr [rax + 4], 1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_3
# %bb.2:
	call	xt_reap_sweep
.LBB81_3:
	mov	dword ptr [rip + _xt_threads_active], 1
	xor	ebx, ebx
	mov	esi, 1048576
	mov	edx, 3
	mov	ecx, 34
	xor	edi, edi
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	mov	r14, rax
	add	rax, 4095
	cmp	rax, 4096
	jb	.LBB81_75
# %bb.4:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_7
	.p2align	4, 0x90
.LBB81_5:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_6 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB81_7
.LBB81_6:                               #   Parent Loop BB81_5 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB81_6
	jmp	.LBB81_5
.LBB81_7:
	mov	rax, qword ptr [rip + xt_cache+16]
	test	rax, rax
	je	.LBB81_10
# %bb.8:
	mov	rcx, qword ptr [rax]
	dec	dword ptr [rip + xt_cache_n+8]
	mov	qword ptr [rip + xt_cache+16], rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_13
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB81_13
.LBB81_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_12
# %bb.11:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB81_12:
	mov	edi, 48
	call	malloc@PLT
	test	rax, rax
	je	.LBB81_52
.LBB81_13:
	mov	qword ptr [rax], 2
	lea	rbx, [rax + 8]
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 8], xmm0
	movups	xmmword ptr [rax + 24], xmm0
	mov	qword ptr [rax + 40], 0
	test	rbx, rbx
	je	.LBB81_74
.LBB81_14:
	mov	qword ptr [rbx + 8], r14
	mov	qword ptr [rbx + 16], 1048576
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_17
	.p2align	4, 0x90
.LBB81_15:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_16 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB81_17
.LBB81_16:                              #   Parent Loop BB81_15 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB81_16
	jmp	.LBB81_15
.LBB81_17:
	mov	r15, qword ptr [rip + xt_cache+8]
	test	r15, r15
	je	.LBB81_20
# %bb.18:
	mov	rax, qword ptr [r15]
	dec	dword ptr [rip + xt_cache_n+4]
	mov	qword ptr [rip + xt_cache+8], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_23
# %bb.19:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB81_23
.LBB81_20:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_22
# %bb.21:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB81_22:
	mov	edi, 32
	call	malloc@PLT
	mov	r15, rax
	test	rax, rax
	je	.LBB81_53
.LBB81_23:
	mov	qword ptr [r15], 1
	xorps	xmm0, xmm0
	movups	xmmword ptr [r15 + 8], xmm0
	add	r15, 8
	test	r15, r15
	je	.LBB81_74
.LBB81_24:
	mov	qword ptr [r15], r13
	mov	qword ptr [r15 + 8], r12
	mov	edi, 1
	mov	esi, 1792
	call	calloc@PLT
	test	rax, rax
	je	.LBB81_35
# %bb.25:
	mov	r13, rax
	mov	qword ptr [rax], 64
	add	r13, 8
	test	r13, r13
	je	.LBB81_36
.LBB81_26:
	lea	r12, [r13 + 256]
	call	_xt_tls_hdr_addr@PLT
	mov	rcx, qword ptr [rax]
	test	rcx, rcx
	je	.LBB81_29
# %bb.27:
	mov	rdx, r12
	sub	rdx, rcx
	xor	esi, esi
	.p2align	4, 0x90
.LBB81_28:                              # =>This Inner Loop Header: Depth=1
	movzx	edi, byte ptr [rax + rsi + 8]
	mov	byte ptr [rdx + rsi], dil
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB81_28
.LBB81_29:
	lea	rbp, [r13 + 760]
	call	_xt_libc_addr@PLT
	add	rax, 56
	mov	qword ptr [r13 + 424], rax
	mov	qword ptr [r13 + 384], rbp
	test	r12, r12
	je	.LBB81_37
.LBB81_30:
	mov	qword ptr [r12], r12
	mov	qword ptr [rbx + 32], r12
	add	r14, 1048576
	and	r14, -16
	lea	rcx, [rip + xt_thread_entry]
	mov	esi, 4001536
	mov	rdi, r14
	mov	rdx, rbx
	mov	r8, r15
	mov	r9, r12
	call	_sys_clone_thread@PLT
	test	rax, rax
	jns	.LBB81_75
# %bb.31:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB81_57
# %bb.32:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_54
.LBB81_33:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_34 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB81_54
.LBB81_34:                              #   Parent Loop BB81_33 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB81_34
	jmp	.LBB81_33
.LBB81_35:
	xor	r13d, r13d
	test	r13, r13
	jne	.LBB81_26
.LBB81_36:
	xor	r12d, r12d
	test	r12, r12
	jne	.LBB81_30
.LBB81_37:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB81_44
# %bb.38:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB81_40
	jmp	.LBB81_41
	.p2align	4, 0x90
.LBB81_39:                              #   Parent Loop BB81_40 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB81_39
.LBB81_40:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_39 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB81_39
.LBB81_41:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB81_76
# %bb.42:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_44
# %bb.43:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB81_44:
	mov	rdi, r15
	call	free@PLT
.LBB81_45:
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB81_73
# %bb.46:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB81_48
	jmp	.LBB81_49
	.p2align	4, 0x90
.LBB81_47:                              #   Parent Loop BB81_48 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB81_47
.LBB81_48:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_47 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB81_47
	jmp	.LBB81_49
.LBB81_52:
	xor	ebx, ebx
	test	rbx, rbx
	jne	.LBB81_14
	jmp	.LBB81_74
.LBB81_53:
	xor	r15d, r15d
	test	r15, r15
	jne	.LBB81_24
	jmp	.LBB81_74
.LBB81_54:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB81_78
# %bb.55:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_57
# %bb.56:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB81_57:
	mov	rdi, r15
	call	free@PLT
.LBB81_58:
	mov	rax, qword ptr [r12 - 264]
	add	r12, -264
	cmp	rax, 64
	jae	.LBB81_65
# %bb.59:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_62
.LBB81_60:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_61 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB81_62
.LBB81_61:                              #   Parent Loop BB81_60 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB81_61
	jmp	.LBB81_60
.LBB81_62:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB81_80
# %bb.63:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_65
# %bb.64:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB81_65:
	mov	rdi, r12
	call	free@PLT
.LBB81_66:
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB81_73
# %bb.67:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_49
.LBB81_68:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_69 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB81_49
.LBB81_69:                              #   Parent Loop BB81_68 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB81_69
	jmp	.LBB81_68
.LBB81_49:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB81_50
# %bb.71:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_73
# %bb.72:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB81_73:
	mov	rdi, rbx
	call	free@PLT
.LBB81_74:
	xor	ebx, ebx
.LBB81_75:
	mov	rax, rbx
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.LBB81_50:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [rbx], rdi
	mov	qword ptr [rsi + 8*rax], rbx
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_74
# %bb.51:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB81_74
.LBB81_76:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r15], rdi
	mov	qword ptr [rsi + 8*rax], r15
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_45
# %bb.77:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB81_45
.LBB81_78:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r15], rdi
	mov	qword ptr [rsi + 8*rax], r15
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_58
# %bb.79:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB81_58
.LBB81_80:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r12], rdi
	mov	qword ptr [rsi + 8*rax], r12
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB81_66
# %bb.81:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB81_66
.Lfunc_end81:
	.size	_xt_thread_create, .Lfunc_end81-_xt_thread_create
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_reap_sweep
	.type	xt_reap_sweep,@function
xt_reap_sweep:                          # @xt_reap_sweep
# %bb.0:
	.p2align	4, 0x90
.LBB82_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB82_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_reap_spin], eax
	test	eax, eax
	je	.LBB82_3
.LBB82_2:                               #   Parent Loop BB82_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_reap_spin]
	test	eax, eax
	jne	.LBB82_2
	jmp	.LBB82_1
.LBB82_3:
	push	r15
	push	r14
	push	r12
	push	rbx
	push	rax
	mov	rbx, qword ptr [rip + xt_reap_head]
	test	rbx, rbx
	je	.LBB82_32
# %bb.4:
	lea	r12, [rip + xt_reap_head]
	lea	r14, [rip + xt_cache_n]
	lea	r15, [rip + xt_cache]
	jmp	.LBB82_7
	.p2align	4, 0x90
.LBB82_5:                               #   in Loop: Header=BB82_7 Depth=1
	add	rbx, 24
	mov	r12, rbx
.LBB82_6:                               #   in Loop: Header=BB82_7 Depth=1
	mov	rbx, qword ptr [r12]
	test	rbx, rbx
	je	.LBB82_32
.LBB82_7:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB82_14 Depth 2
                                        #       Child Loop BB82_15 Depth 3
                                        #     Child Loop BB82_24 Depth 2
                                        #       Child Loop BB82_25 Depth 3
	mov	eax, dword ptr [rbx]
	test	eax, eax
	jne	.LBB82_5
# %bb.8:                                #   in Loop: Header=BB82_7 Depth=1
	mov	rax, qword ptr [rbx + 24]
	mov	qword ptr [r12], rax
	mov	rdi, qword ptr [rbx + 8]
	test	rdi, rdi
	je	.LBB82_10
# %bb.9:                                #   in Loop: Header=BB82_7 Depth=1
	mov	rsi, qword ptr [rbx + 16]
	call	_sys_munmap@PLT
.LBB82_10:                              #   in Loop: Header=BB82_7 Depth=1
	mov	rdi, qword ptr [rbx + 32]
	test	rdi, rdi
	je	.LBB82_22
# %bb.11:                               #   in Loop: Header=BB82_7 Depth=1
	mov	rax, qword ptr [rdi - 264]
	add	rdi, -264
	cmp	rax, 64
	jae	.LBB82_12
# %bb.13:                               #   in Loop: Header=BB82_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB82_16
	.p2align	4, 0x90
.LBB82_14:                              #   Parent Loop BB82_7 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB82_15 Depth 3
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB82_16
.LBB82_15:                              #   Parent Loop BB82_7 Depth=1
                                        #     Parent Loop BB82_14 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB82_15
	jmp	.LBB82_14
.LBB82_16:                              #   in Loop: Header=BB82_7 Depth=1
	mov	ecx, dword ptr [r14 + 4*rax]
	cmp	ecx, 64
	jb	.LBB82_20
# %bb.17:                               #   in Loop: Header=BB82_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB82_12
# %bb.18:                               #   in Loop: Header=BB82_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB82_12:                              #   in Loop: Header=BB82_7 Depth=1
	call	free@PLT
.LBB82_22:                              #   in Loop: Header=BB82_7 Depth=1
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB82_29
# %bb.23:                               #   in Loop: Header=BB82_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB82_26
	.p2align	4, 0x90
.LBB82_24:                              #   Parent Loop BB82_7 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB82_25 Depth 3
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB82_26
.LBB82_25:                              #   Parent Loop BB82_7 Depth=1
                                        #     Parent Loop BB82_24 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB82_25
	jmp	.LBB82_24
.LBB82_26:                              #   in Loop: Header=BB82_7 Depth=1
	mov	ecx, dword ptr [r14 + 4*rax]
	cmp	ecx, 64
	jb	.LBB82_30
# %bb.27:                               #   in Loop: Header=BB82_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB82_29
# %bb.28:                               #   in Loop: Header=BB82_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB82_29:                              #   in Loop: Header=BB82_7 Depth=1
	mov	rdi, rbx
	call	free@PLT
	jmp	.LBB82_6
.LBB82_30:                              #   in Loop: Header=BB82_7 Depth=1
	mov	rdx, qword ptr [r15 + 8*rax]
	mov	qword ptr [rbx], rdx
	mov	qword ptr [r15 + 8*rax], rbx
	inc	ecx
	mov	dword ptr [r14 + 4*rax], ecx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB82_6
# %bb.31:                               #   in Loop: Header=BB82_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB82_6
.LBB82_20:                              #   in Loop: Header=BB82_7 Depth=1
	mov	rdx, qword ptr [r15 + 8*rax]
	mov	qword ptr [rdi], rdx
	mov	qword ptr [r15 + 8*rax], rdi
	inc	ecx
	mov	dword ptr [r14 + 4*rax], ecx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB82_22
# %bb.21:                               #   in Loop: Header=BB82_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB82_22
.LBB82_32:
	mov	dword ptr [rip + xt_reap_spin], 0
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
	ret
.Lfunc_end82:
	.size	xt_reap_sweep, .Lfunc_end82-xt_reap_sweep
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_thread_entry
	.type	xt_thread_entry,@function
xt_thread_entry:                        # @xt_thread_entry
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	rax, qword ptr [rdi - 8]
	mov	r9, qword ptr [rdi]
	mov	rbx, qword ptr [rdi + 8]
	add	rdi, -8
	cmp	rax, 64
	jb	.LBB83_2
# %bb.1:
	mov	r14, r9
	jmp	.LBB83_8
.LBB83_2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB83_5
	.p2align	4, 0x90
.LBB83_3:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB83_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB83_5
.LBB83_4:                               #   Parent Loop BB83_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB83_4
	jmp	.LBB83_3
.LBB83_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB83_9
# %bb.6:
	mov	r14, r9
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB83_8
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB83_8:
	call	free@PLT
	mov	r9, r14
.LBB83_11:
	test	r9, r9
	je	.LBB83_12
# %bb.13:
	mov	rdi, rbx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	r9                              # TAILCALL
.LBB83_12:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.LBB83_9:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB83_11
# %bb.10:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB83_11
.Lfunc_end83:
	.size	xt_thread_entry, .Lfunc_end83-xt_thread_entry
                                        # -- End function
	.globl	_xt_thread_join                 # -- Begin function _xt_thread_join
	.p2align	4, 0x90
	.type	_xt_thread_join,@function
_xt_thread_join:                        # @_xt_thread_join
# %bb.0:
	test	rdi, rdi
	je	.LBB84_9
# %bb.1:
	push	rbx
	mov	rbx, rdi
	.p2align	4, 0x90
.LBB84_2:                               # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rbx]
	test	eax, eax
	je	.LBB84_4
# %bb.3:                                #   in Loop: Header=BB84_2 Depth=1
	movsxd	rdx, eax
	mov	rdi, rbx
	xor	esi, esi
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	jmp	.LBB84_2
.LBB84_4:
	mov	rdi, qword ptr [rbx + 8]
	test	rdi, rdi
	je	.LBB84_6
# %bb.5:
	mov	rsi, qword ptr [rbx + 16]
	call	_sys_munmap@PLT
.LBB84_6:
	mov	rdi, qword ptr [rbx + 32]
	test	rdi, rdi
	je	.LBB84_19
# %bb.7:
	mov	rax, qword ptr [rdi - 264]
	add	rdi, -264
	cmp	rax, 64
	jae	.LBB84_8
# %bb.10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB84_13
	.p2align	4, 0x90
.LBB84_11:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB84_12 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB84_13
.LBB84_12:                              #   Parent Loop BB84_11 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB84_12
	jmp	.LBB84_11
.LBB84_9:
	mov	eax, -1
	ret
.LBB84_13:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB84_17
# %bb.14:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB84_8
# %bb.15:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB84_8:
	call	free@PLT
.LBB84_19:
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB84_26
# %bb.20:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB84_23
	.p2align	4, 0x90
.LBB84_21:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB84_22 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB84_23
.LBB84_22:                              #   Parent Loop BB84_21 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB84_22
	jmp	.LBB84_21
.LBB84_23:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB84_27
# %bb.24:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB84_26
# %bb.25:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB84_26:
	mov	rdi, rbx
	call	free@PLT
	xor	eax, eax
	pop	rbx
	ret
.LBB84_27:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [rbx], rdi
	mov	qword ptr [rsi + 8*rax], rbx
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	xor	eax, eax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB84_29
# %bb.28:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB84_29:
	pop	rbx
	ret
.LBB84_17:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB84_19
# %bb.18:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB84_19
.Lfunc_end84:
	.size	_xt_thread_join, .Lfunc_end84-_xt_thread_join
                                        # -- End function
	.globl	_xt_thread_detach               # -- Begin function _xt_thread_detach
	.p2align	4, 0x90
	.type	_xt_thread_detach,@function
_xt_thread_detach:                      # @_xt_thread_detach
# %bb.0:
	test	rdi, rdi
	je	.LBB85_25
# %bb.1:
	mov	eax, dword ptr [rdi]
	test	eax, eax
	je	.LBB85_2
	.p2align	4, 0x90
.LBB85_26:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB85_27 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_reap_spin], eax
	test	eax, eax
	je	.LBB85_28
.LBB85_27:                              #   Parent Loop BB85_26 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_reap_spin]
	test	eax, eax
	jne	.LBB85_27
	jmp	.LBB85_26
.LBB85_28:
	mov	rax, qword ptr [rip + xt_reap_head]
	mov	qword ptr [rdi + 24], rax
	mov	qword ptr [rip + xt_reap_head], rdi
	mov	dword ptr [rip + xt_reap_spin], 0
	jmp	xt_reap_sweep                   # TAILCALL
.LBB85_2:
	push	rbx
	mov	rax, qword ptr [rdi + 8]
	test	rax, rax
	je	.LBB85_4
# %bb.3:
	mov	rsi, qword ptr [rdi + 16]
	mov	rbx, rdi
	mov	rdi, rax
	call	_sys_munmap@PLT
	mov	rdi, rbx
.LBB85_4:
	mov	rax, qword ptr [rdi + 32]
	test	rax, rax
	je	.LBB85_16
# %bb.5:
	mov	rcx, qword ptr [rax - 264]
	add	rax, -264
	cmp	rcx, 64
	jb	.LBB85_7
# %bb.6:
	mov	rbx, rdi
	jmp	.LBB85_13
.LBB85_7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB85_10
	.p2align	4, 0x90
.LBB85_8:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB85_9 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB85_10
.LBB85_9:                               #   Parent Loop BB85_8 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB85_9
	jmp	.LBB85_8
.LBB85_10:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rcx]
	cmp	esi, 64
	jb	.LBB85_14
# %bb.11:
	mov	rbx, rdi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB85_13
# %bb.12:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB85_13:
	mov	rdi, rax
	call	free@PLT
	mov	rdi, rbx
.LBB85_16:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	pop	rbx
	jae	free@PLT                        # TAILCALL
# %bb.17:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB85_18
	jmp	.LBB85_20
	.p2align	4, 0x90
.LBB85_19:                              #   Parent Loop BB85_18 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB85_19
.LBB85_18:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB85_19 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB85_19
.LBB85_20:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB85_23
# %bb.21:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.22:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB85_23:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB85_25
# %bb.24:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB85_25:
	ret
.LBB85_14:
	lea	r8, [rip + xt_cache]
	mov	r9, qword ptr [r8 + 8*rcx]
	mov	qword ptr [rax], r9
	mov	qword ptr [r8 + 8*rcx], rax
	inc	esi
	mov	dword ptr [rdx + 4*rcx], esi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB85_16
# %bb.15:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB85_16
.Lfunc_end85:
	.size	_xt_thread_detach, .Lfunc_end85-_xt_thread_detach
                                        # -- End function
	.globl	_xt_thread_yield                # -- Begin function _xt_thread_yield
	.p2align	4, 0x90
	.type	_xt_thread_yield,@function
_xt_thread_yield:                       # @_xt_thread_yield
# %bb.0:
	jmp	_sys_sched_yield@PLT            # TAILCALL
.Lfunc_end86:
	.size	_xt_thread_yield, .Lfunc_end86-_xt_thread_yield
                                        # -- End function
	.globl	_xt_thread_sleep_ms             # -- Begin function _xt_thread_sleep_ms
	.p2align	4, 0x90
	.type	_xt_thread_sleep_ms,@function
_xt_thread_sleep_ms:                    # @_xt_thread_sleep_ms
# %bb.0:
	sub	rsp, 24
	mov	ecx, edi
	movabs	rdx, 18446744073709552
	mov	rax, rcx
	mul	rdx
	imul	rcx, rcx, 1000000
	mov	qword ptr [rsp], rdx
	movabs	rdx, 4835703278458517
	mov	rax, rcx
	mul	rdx
	shr	rdx, 18
	imul	rax, rdx, 1000000000
	sub	rcx, rax
	mov	qword ptr [rsp + 8], rcx
	mov	rdi, rsp
	xor	esi, esi
	call	_sys_nanosleep@PLT
	add	rsp, 24
	ret
.Lfunc_end87:
	.size	_xt_thread_sleep_ms, .Lfunc_end87-_xt_thread_sleep_ms
                                        # -- End function
	.globl	_xt_thread_self_id              # -- Begin function _xt_thread_self_id
	.p2align	4, 0x90
	.type	_xt_thread_self_id,@function
_xt_thread_self_id:                     # @_xt_thread_self_id
# %bb.0:
	jmp	_sys_gettid@PLT                 # TAILCALL
.Lfunc_end88:
	.size	_xt_thread_self_id, .Lfunc_end88-_xt_thread_self_id
                                        # -- End function
	.globl	_xt_thread_cpu_count            # -- Begin function _xt_thread_cpu_count
	.p2align	4, 0x90
	.type	_xt_thread_cpu_count,@function
_xt_thread_cpu_count:                   # @_xt_thread_cpu_count
# %bb.0:
	push	rbx
	sub	rsp, 128
	xorps	xmm0, xmm0
	movaps	xmmword ptr [rsp + 112], xmm0
	movaps	xmmword ptr [rsp + 96], xmm0
	movaps	xmmword ptr [rsp + 80], xmm0
	movaps	xmmword ptr [rsp + 64], xmm0
	movaps	xmmword ptr [rsp + 48], xmm0
	movaps	xmmword ptr [rsp + 32], xmm0
	movaps	xmmword ptr [rsp + 16], xmm0
	movaps	xmmword ptr [rsp], xmm0
	xor	ebx, ebx
	mov	rdx, rsp
	mov	esi, 128
	xor	edi, edi
	call	_sys_sched_getaffinity@PLT
	test	rax, rax
	jle	.LBB89_1
# %bb.2:
	mov	rdx, rax
	shr	rdx, 3
	cmp	rdx, 16
	mov	ecx, 16
	cmovb	rcx, rdx
	cmp	rax, 8
	jb	.LBB89_7
# %bb.3:
	xor	eax, eax
	xor	ebx, ebx
	.p2align	4, 0x90
.LBB89_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB89_5 Depth 2
	mov	rdx, qword ptr [rsp + 8*rax]
	xor	esi, esi
	.p2align	4, 0x90
.LBB89_5:                               #   Parent Loop BB89_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	bt	rdx, rsi
	adc	ebx, 0
	inc	rsi
	cmp	rsi, 64
	jne	.LBB89_5
# %bb.6:                                #   in Loop: Header=BB89_4 Depth=1
	inc	rax
	cmp	rax, rcx
	jne	.LBB89_4
.LBB89_7:
	cmp	ebx, 2
	mov	eax, 1
	cmovge	eax, ebx
	jmp	.LBB89_8
.LBB89_1:
	mov	eax, 1
.LBB89_8:
	add	rsp, 128
	pop	rbx
	ret
.Lfunc_end89:
	.size	_xt_thread_cpu_count, .Lfunc_end89-_xt_thread_cpu_count
                                        # -- End function
	.globl	_xt_mutex_new                   # -- Begin function _xt_mutex_new
	.p2align	4, 0x90
	.type	_xt_mutex_new,@function
_xt_mutex_new:                          # @_xt_mutex_new
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_3
	.p2align	4, 0x90
.LBB90_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB90_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB90_3
.LBB90_2:                               #   Parent Loop BB90_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB90_2
	jmp	.LBB90_1
.LBB90_3:
	push	rax
	mov	rax, qword ptr [rip + xt_cache]
	test	rax, rax
	je	.LBB90_7
# %bb.4:
	mov	rcx, qword ptr [rax]
	dec	dword ptr [rip + xt_cache_n]
	mov	qword ptr [rip + xt_cache], rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_6
# %bb.5:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB90_6
.LBB90_7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_9
# %bb.8:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB90_9:
	mov	edi, 16
	call	malloc@PLT
	test	rax, rax
	je	.LBB90_10
.LBB90_6:
	mov	qword ptr [rax], 0
	mov	dword ptr [rax + 8], 0
	add	rax, 8
	pop	rcx
	ret
.LBB90_10:
	xor	eax, eax
	pop	rcx
	ret
.Lfunc_end90:
	.size	_xt_mutex_new, .Lfunc_end90-_xt_mutex_new
                                        # -- End function
	.globl	_xt_mutex_free                  # -- Begin function _xt_mutex_free
	.p2align	4, 0x90
	.type	_xt_mutex_free,@function
_xt_mutex_free:                         # @_xt_mutex_free
# %bb.0:
	test	rdi, rdi
	je	.LBB91_10
# %bb.1:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	free@PLT                        # TAILCALL
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB91_5
	.p2align	4, 0x90
.LBB91_3:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB91_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB91_5
.LBB91_4:                               #   Parent Loop BB91_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB91_4
	jmp	.LBB91_3
.LBB91_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB91_8
# %bb.6:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB91_8:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB91_10
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB91_10:
	ret
.Lfunc_end91:
	.size	_xt_mutex_free, .Lfunc_end91-_xt_mutex_free
                                        # -- End function
	.globl	_xt_mutex_lock                  # -- Begin function _xt_mutex_lock
	.p2align	4, 0x90
	.type	_xt_mutex_lock,@function
_xt_mutex_lock:                         # @_xt_mutex_lock
# %bb.0:
	test	rdi, rdi
	je	.LBB92_6
# %bb.1:
	push	rbx
	mov	rbx, rdi
	mov	ecx, 1
	xor	eax, eax
	lock		cmpxchg	dword ptr [rdi], ecx
	je	.LBB92_5
# %bb.2:
	cmp	eax, 2
	jne	.LBB92_4
.LBB92_3:
	mov	edx, 2
	mov	rdi, rbx
	xor	esi, esi
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
.LBB92_4:
	mov	eax, 2
	xchg	dword ptr [rbx], eax
	test	eax, eax
	jne	.LBB92_3
.LBB92_5:
	pop	rbx
.LBB92_6:
	ret
.Lfunc_end92:
	.size	_xt_mutex_lock, .Lfunc_end92-_xt_mutex_lock
                                        # -- End function
	.globl	_xt_mutex_unlock                # -- Begin function _xt_mutex_unlock
	.p2align	4, 0x90
	.type	_xt_mutex_unlock,@function
_xt_mutex_unlock:                       # @_xt_mutex_unlock
# %bb.0:
	test	rdi, rdi
	je	.LBB93_2
# %bb.1:
	lock		dec	dword ptr [rdi]
	jne	.LBB93_3
.LBB93_2:
	ret
.LBB93_3:
	mov	dword ptr [rdi], 0
	mov	esi, 1
	mov	edx, 1
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.Lfunc_end93:
	.size	_xt_mutex_unlock, .Lfunc_end93-_xt_mutex_unlock
                                        # -- End function
	.globl	_xt_mutex_trylock               # -- Begin function _xt_mutex_trylock
	.p2align	4, 0x90
	.type	_xt_mutex_trylock,@function
_xt_mutex_trylock:                      # @_xt_mutex_trylock
# %bb.0:
	test	rdi, rdi
	je	.LBB94_1
# %bb.2:
	mov	ecx, 1
	xor	eax, eax
	lock		cmpxchg	dword ptr [rdi], ecx
	mov	eax, 0
	sete	al
	ret
.LBB94_1:
	xor	eax, eax
	ret
.Lfunc_end94:
	.size	_xt_mutex_trylock, .Lfunc_end94-_xt_mutex_trylock
                                        # -- End function
	.globl	_xt_cond_new                    # -- Begin function _xt_cond_new
	.p2align	4, 0x90
	.type	_xt_cond_new,@function
_xt_cond_new:                           # @_xt_cond_new
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB95_3
	.p2align	4, 0x90
.LBB95_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB95_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB95_3
.LBB95_2:                               #   Parent Loop BB95_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB95_2
	jmp	.LBB95_1
.LBB95_3:
	push	rax
	mov	rax, qword ptr [rip + xt_cache]
	test	rax, rax
	je	.LBB95_7
# %bb.4:
	mov	rcx, qword ptr [rax]
	dec	dword ptr [rip + xt_cache_n]
	mov	qword ptr [rip + xt_cache], rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB95_6
# %bb.5:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB95_6
.LBB95_7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB95_9
# %bb.8:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB95_9:
	mov	edi, 16
	call	malloc@PLT
	test	rax, rax
	je	.LBB95_10
.LBB95_6:
	mov	qword ptr [rax], 0
	mov	dword ptr [rax + 8], 0
	add	rax, 8
	pop	rcx
	ret
.LBB95_10:
	xor	eax, eax
	pop	rcx
	ret
.Lfunc_end95:
	.size	_xt_cond_new, .Lfunc_end95-_xt_cond_new
                                        # -- End function
	.globl	_xt_cond_free                   # -- Begin function _xt_cond_free
	.p2align	4, 0x90
	.type	_xt_cond_free,@function
_xt_cond_free:                          # @_xt_cond_free
# %bb.0:
	test	rdi, rdi
	je	.LBB96_10
# %bb.1:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	free@PLT                        # TAILCALL
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB96_5
	.p2align	4, 0x90
.LBB96_3:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB96_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB96_5
.LBB96_4:                               #   Parent Loop BB96_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB96_4
	jmp	.LBB96_3
.LBB96_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB96_8
# %bb.6:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB96_8:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB96_10
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB96_10:
	ret
.Lfunc_end96:
	.size	_xt_cond_free, .Lfunc_end96-_xt_cond_free
                                        # -- End function
	.globl	_xt_cond_wait                   # -- Begin function _xt_cond_wait
	.p2align	4, 0x90
	.type	_xt_cond_wait,@function
_xt_cond_wait:                          # @_xt_cond_wait
# %bb.0:
	test	rdi, rdi
	sete	al
	test	rsi, rsi
	sete	cl
	or	cl, al
	jne	.LBB97_8
# %bb.1:
	push	r15
	push	r14
	push	rbx
	mov	rbx, rsi
	mov	eax, dword ptr [rdi]
	movsxd	r14, eax
	lock		dec	dword ptr [rsi]
	je	.LBB97_3
# %bb.2:
	mov	dword ptr [rbx], 0
	mov	esi, 1
	mov	edx, 1
	mov	r15, rdi
	mov	rdi, rbx
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	mov	rdi, r15
.LBB97_3:
	xor	esi, esi
	mov	rdx, r14
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	mov	ecx, 1
	xor	eax, eax
	lock		cmpxchg	dword ptr [rbx], ecx
	je	.LBB97_7
# %bb.4:
	cmp	eax, 2
	jne	.LBB97_6
.LBB97_5:
	mov	edx, 2
	mov	rdi, rbx
	xor	esi, esi
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
.LBB97_6:
	mov	eax, 2
	xchg	dword ptr [rbx], eax
	test	eax, eax
	jne	.LBB97_5
.LBB97_7:
	pop	rbx
	pop	r14
	pop	r15
.LBB97_8:
	ret
.Lfunc_end97:
	.size	_xt_cond_wait, .Lfunc_end97-_xt_cond_wait
                                        # -- End function
	.globl	_xt_cond_signal                 # -- Begin function _xt_cond_signal
	.p2align	4, 0x90
	.type	_xt_cond_signal,@function
_xt_cond_signal:                        # @_xt_cond_signal
# %bb.0:
	test	rdi, rdi
	je	.LBB98_1
# %bb.2:
	lock		inc	dword ptr [rdi]
	mov	esi, 1
	mov	edx, 1
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.LBB98_1:
	ret
.Lfunc_end98:
	.size	_xt_cond_signal, .Lfunc_end98-_xt_cond_signal
                                        # -- End function
	.globl	_xt_cond_broadcast              # -- Begin function _xt_cond_broadcast
	.p2align	4, 0x90
	.type	_xt_cond_broadcast,@function
_xt_cond_broadcast:                     # @_xt_cond_broadcast
# %bb.0:
	test	rdi, rdi
	je	.LBB99_1
# %bb.2:
	lock		inc	dword ptr [rdi]
	mov	esi, 1
	mov	edx, 2147483647
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.LBB99_1:
	ret
.Lfunc_end99:
	.size	_xt_cond_broadcast, .Lfunc_end99-_xt_cond_broadcast
                                        # -- End function
	.globl	_xt_sem_new                     # -- Begin function _xt_sem_new
	.p2align	4, 0x90
	.type	_xt_sem_new,@function
_xt_sem_new:                            # @_xt_sem_new
# %bb.0:
	push	rbx
	mov	ebx, edi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB100_3
	.p2align	4, 0x90
.LBB100_1:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB100_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB100_3
.LBB100_2:                              #   Parent Loop BB100_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB100_2
	jmp	.LBB100_1
.LBB100_3:
	mov	rax, qword ptr [rip + xt_cache]
	test	rax, rax
	je	.LBB100_7
# %bb.4:
	mov	rcx, qword ptr [rax]
	dec	dword ptr [rip + xt_cache_n]
	mov	qword ptr [rip + xt_cache], rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB100_6
# %bb.5:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB100_6
.LBB100_7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB100_9
# %bb.8:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB100_9:
	mov	edi, 16
	call	malloc@PLT
	test	rax, rax
	je	.LBB100_10
.LBB100_6:
	mov	qword ptr [rax], 0
	mov	dword ptr [rax + 8], 0
	add	rax, 8
	test	rax, rax
	je	.LBB100_13
.LBB100_12:
	xor	ecx, ecx
	test	ebx, ebx
	cmovg	ecx, ebx
	mov	dword ptr [rax], ecx
.LBB100_13:
	pop	rbx
	ret
.LBB100_10:
	xor	eax, eax
	test	rax, rax
	jne	.LBB100_12
	jmp	.LBB100_13
.Lfunc_end100:
	.size	_xt_sem_new, .Lfunc_end100-_xt_sem_new
                                        # -- End function
	.globl	_xt_sem_free                    # -- Begin function _xt_sem_free
	.p2align	4, 0x90
	.type	_xt_sem_free,@function
_xt_sem_free:                           # @_xt_sem_free
# %bb.0:
	test	rdi, rdi
	je	.LBB101_10
# %bb.1:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	free@PLT                        # TAILCALL
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB101_5
	.p2align	4, 0x90
.LBB101_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB101_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB101_5
.LBB101_4:                              #   Parent Loop BB101_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB101_4
	jmp	.LBB101_3
.LBB101_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB101_8
# %bb.6:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB101_8:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB101_10
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB101_10:
	ret
.Lfunc_end101:
	.size	_xt_sem_free, .Lfunc_end101-_xt_sem_free
                                        # -- End function
	.globl	_xt_sem_wait                    # -- Begin function _xt_sem_wait
	.p2align	4, 0x90
	.type	_xt_sem_wait,@function
_xt_sem_wait:                           # @_xt_sem_wait
# %bb.0:
	test	rdi, rdi
	je	.LBB102_8
# %bb.1:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	.p2align	4, 0x90
.LBB102_2:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rbx]
	test	eax, eax
	jle	.LBB102_4
# %bb.3:                                #   in Loop: Header=BB102_2 Depth=1
	lea	ecx, [rax - 1]
	xor	edx, edx
                                        # kill: def $eax killed $eax killed $rax
	lock		cmpxchg	dword ptr [rbx], ecx
	setne	dl
	lea	r14d, [2*rdx + 1]
	test	r14d, r14d
	jne	.LBB102_6
	jmp	.LBB102_2
	.p2align	4, 0x90
.LBB102_4:                              #   in Loop: Header=BB102_2 Depth=1
	xor	r14d, r14d
	mov	rdi, rbx
	xor	esi, esi
	xor	edx, edx
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	test	r14d, r14d
	je	.LBB102_2
.LBB102_6:                              #   in Loop: Header=BB102_2 Depth=1
	cmp	r14d, 3
	je	.LBB102_2
# %bb.7:
	add	rsp, 8
	pop	rbx
	pop	r14
.LBB102_8:
	ret
.Lfunc_end102:
	.size	_xt_sem_wait, .Lfunc_end102-_xt_sem_wait
                                        # -- End function
	.globl	_xt_sem_trywait                 # -- Begin function _xt_sem_trywait
	.p2align	4, 0x90
	.type	_xt_sem_trywait,@function
_xt_sem_trywait:                        # @_xt_sem_trywait
# %bb.0:
	test	rdi, rdi
	je	.LBB103_1
# %bb.2:
	mov	edx, 1
                                        # implicit-def: $ecx
	jmp	.LBB103_3
	.p2align	4, 0x90
.LBB103_5:                              #   in Loop: Header=BB103_3 Depth=1
	lea	esi, [rax - 1]
                                        # kill: def $eax killed $eax killed $rax
	lock		cmpxchg	dword ptr [rdi], esi
	setne	al
	cmove	ecx, edx
	test	al, al
	je	.LBB103_7
.LBB103_3:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rdi]
	test	eax, eax
	jg	.LBB103_5
# %bb.4:                                #   in Loop: Header=BB103_3 Depth=1
	xor	eax, eax
	xor	ecx, ecx
	test	al, al
	jne	.LBB103_3
.LBB103_7:
	mov	eax, ecx
	ret
.LBB103_1:
	xor	eax, eax
	ret
.Lfunc_end103:
	.size	_xt_sem_trywait, .Lfunc_end103-_xt_sem_trywait
                                        # -- End function
	.globl	_xt_sem_post                    # -- Begin function _xt_sem_post
	.p2align	4, 0x90
	.type	_xt_sem_post,@function
_xt_sem_post:                           # @_xt_sem_post
# %bb.0:
	test	rdi, rdi
	je	.LBB104_1
# %bb.2:
	lock		inc	dword ptr [rdi]
	mov	esi, 1
	mov	edx, 1
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.LBB104_1:
	ret
.Lfunc_end104:
	.size	_xt_sem_post, .Lfunc_end104-_xt_sem_post
                                        # -- End function
	.globl	_xt_tls_new                     # -- Begin function _xt_tls_new
	.p2align	4, 0x90
	.type	_xt_tls_new,@function
_xt_tls_new:                            # @_xt_tls_new
# %bb.0:
	.p2align	4, 0x90
.LBB105_2:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB105_1 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_tls_keyspin], eax
	test	eax, eax
	je	.LBB105_3
.LBB105_1:                              #   Parent Loop BB105_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_tls_keyspin]
	test	eax, eax
	jne	.LBB105_1
	jmp	.LBB105_2
.LBB105_3:
	mov	ecx, dword ptr [rip + xt_tls_next_key]
	mov	eax, -1
	cmp	ecx, 61
	ja	.LBB105_5
# %bb.4:
	lea	eax, [rcx + 1]
	mov	dword ptr [rip + xt_tls_next_key], eax
	mov	eax, ecx
.LBB105_5:
	mov	dword ptr [rip + xt_tls_keyspin], 0
	ret
.Lfunc_end105:
	.size	_xt_tls_new, .Lfunc_end105-_xt_tls_new
                                        # -- End function
	.globl	_xt_tls_set                     # -- Begin function _xt_tls_set
	.p2align	4, 0x90
	.type	_xt_tls_set,@function
_xt_tls_set:                            # @_xt_tls_set
# %bb.0:
	cmp	edi, 61
	ja	.LBB106_2
# %bb.1:
	push	rbp
	push	rbx
	push	rax
	mov	rbx, rsi
	mov	ebp, edi
	call	_xt_tcb_get@PLT
	mov	ecx, ebp
	mov	qword ptr [rax + 8*rcx + 8], rbx
	add	rsp, 8
	pop	rbx
	pop	rbp
.LBB106_2:
	ret
.Lfunc_end106:
	.size	_xt_tls_set, .Lfunc_end106-_xt_tls_set
                                        # -- End function
	.globl	_xt_tls_get                     # -- Begin function _xt_tls_get
	.p2align	4, 0x90
	.type	_xt_tls_get,@function
_xt_tls_get:                            # @_xt_tls_get
# %bb.0:
	cmp	edi, 61
	jbe	.LBB107_2
# %bb.1:
	xor	eax, eax
	ret
.LBB107_2:
	push	rbx
	mov	ebx, edi
	call	_xt_tcb_get@PLT
	mov	ecx, ebx
	mov	rax, qword ptr [rax + 8*rcx + 8]
	pop	rbx
	ret
.Lfunc_end107:
	.size	_xt_tls_get, .Lfunc_end107-_xt_tls_get
                                        # -- End function
	.globl	_xtc_warm_busy                  # -- Begin function _xtc_warm_busy
	.p2align	4, 0x90
	.type	_xtc_warm_busy,@function
_xtc_warm_busy:                         # @_xtc_warm_busy
# %bb.0:
	xchg	dword ptr [rip + xt_warm_busy], edi
	ret
.Lfunc_end108:
	.size	_xtc_warm_busy, .Lfunc_end108-_xtc_warm_busy
                                        # -- End function
	.globl	_xtc_exit_wait                  # -- Begin function _xtc_exit_wait
	.p2align	4, 0x90
	.type	_xtc_exit_wait,@function
_xtc_exit_wait:                         # @_xtc_exit_wait
# %bb.0:
	push	rbp
	push	rbx
	sub	rsp, 24
	mov	ebp, 5000
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB109_1:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rip + xt_warm_busy]
	test	eax, eax
	je	.LBB109_3
# %bb.2:                                #   in Loop: Header=BB109_1 Depth=1
	mov	qword ptr [rsp], 0
	mov	qword ptr [rsp + 8], 1000000
	mov	rdi, rbx
	xor	esi, esi
	call	_sys_nanosleep@PLT
	dec	ebp
	jne	.LBB109_1
.LBB109_3:
	add	rsp, 24
	pop	rbx
	pop	rbp
	ret
.Lfunc_end109:
	.size	_xtc_exit_wait, .Lfunc_end109-_xtc_exit_wait
                                        # -- End function
	.globl	_xt_atomic_load_i32             # -- Begin function _xt_atomic_load_i32
	.p2align	4, 0x90
	.type	_xt_atomic_load_i32,@function
_xt_atomic_load_i32:                    # @_xt_atomic_load_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB110_1
# %bb.2:
	mov	eax, dword ptr [rdi]
	ret
.LBB110_1:
	xor	eax, eax
	ret
.Lfunc_end110:
	.size	_xt_atomic_load_i32, .Lfunc_end110-_xt_atomic_load_i32
                                        # -- End function
	.globl	_xt_atomic_store_i32            # -- Begin function _xt_atomic_store_i32
	.p2align	4, 0x90
	.type	_xt_atomic_store_i32,@function
_xt_atomic_store_i32:                   # @_xt_atomic_store_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB111_2
# %bb.1:
	xchg	dword ptr [rdi], esi
.LBB111_2:
	ret
.Lfunc_end111:
	.size	_xt_atomic_store_i32, .Lfunc_end111-_xt_atomic_store_i32
                                        # -- End function
	.globl	_xt_atomic_add_i32              # -- Begin function _xt_atomic_add_i32
	.p2align	4, 0x90
	.type	_xt_atomic_add_i32,@function
_xt_atomic_add_i32:                     # @_xt_atomic_add_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB112_1
# %bb.2:
	mov	eax, esi
	lock		xadd	dword ptr [rdi], eax
	add	eax, esi
	ret
.LBB112_1:
	xor	eax, eax
	ret
.Lfunc_end112:
	.size	_xt_atomic_add_i32, .Lfunc_end112-_xt_atomic_add_i32
                                        # -- End function
	.globl	_xt_atomic_xchg_i32             # -- Begin function _xt_atomic_xchg_i32
	.p2align	4, 0x90
	.type	_xt_atomic_xchg_i32,@function
_xt_atomic_xchg_i32:                    # @_xt_atomic_xchg_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB113_1
# %bb.2:
	mov	eax, esi
	xchg	dword ptr [rdi], eax
	ret
.LBB113_1:
	xor	eax, eax
	ret
.Lfunc_end113:
	.size	_xt_atomic_xchg_i32, .Lfunc_end113-_xt_atomic_xchg_i32
                                        # -- End function
	.globl	_xt_atomic_cas_i32              # -- Begin function _xt_atomic_cas_i32
	.p2align	4, 0x90
	.type	_xt_atomic_cas_i32,@function
_xt_atomic_cas_i32:                     # @_xt_atomic_cas_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB114_1
# %bb.2:
	mov	eax, esi
	lock		cmpxchg	dword ptr [rdi], edx
	mov	eax, 0
	sete	al
	ret
.LBB114_1:
	xor	eax, eax
	ret
.Lfunc_end114:
	.size	_xt_atomic_cas_i32, .Lfunc_end114-_xt_atomic_cas_i32
                                        # -- End function
	.globl	_xt_atomic_load_ptr             # -- Begin function _xt_atomic_load_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_load_ptr,@function
_xt_atomic_load_ptr:                    # @_xt_atomic_load_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB115_1
# %bb.2:
	mov	rax, qword ptr [rdi]
	ret
.LBB115_1:
	xor	eax, eax
	ret
.Lfunc_end115:
	.size	_xt_atomic_load_ptr, .Lfunc_end115-_xt_atomic_load_ptr
                                        # -- End function
	.globl	_xt_atomic_store_ptr            # -- Begin function _xt_atomic_store_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_store_ptr,@function
_xt_atomic_store_ptr:                   # @_xt_atomic_store_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB116_2
# %bb.1:
	xchg	qword ptr [rdi], rsi
.LBB116_2:
	ret
.Lfunc_end116:
	.size	_xt_atomic_store_ptr, .Lfunc_end116-_xt_atomic_store_ptr
                                        # -- End function
	.globl	_xt_atomic_cas_ptr              # -- Begin function _xt_atomic_cas_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_cas_ptr,@function
_xt_atomic_cas_ptr:                     # @_xt_atomic_cas_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB117_1
# %bb.2:
	mov	rax, rsi
	lock		cmpxchg	qword ptr [rdi], rdx
	mov	eax, 0
	sete	al
	ret
.LBB117_1:
	xor	eax, eax
	ret
.Lfunc_end117:
	.size	_xt_atomic_cas_ptr, .Lfunc_end117-_xt_atomic_cas_ptr
                                        # -- End function
	.globl	_xt_simd_select                 # -- Begin function _xt_simd_select
	.p2align	4, 0x90
	.type	_xt_simd_select,@function
_xt_simd_select:                        # @_xt_simd_select
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	rbx
	push	rax
	mov	ebp, esi
	mov	r14, rdi
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	xor	r15d, r15d
	not	ecx
	test	ecx, 402657280
	jne	.LBB118_4
# %bb.1:
	xor	r15d, r15d
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	1
	.byte	208

	#NO_APP
	mov	esi, eax
	not	esi
	test	sil, 6
	jne	.LBB118_4
# %bb.2:
	xor	r15d, r15d
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB118_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	esi, 224
	xor	r15d, r15d
	or	esi, ebx
	sete	r15b
	inc	r15d
.LBB118_4:
	lea	rdi, [rip + .L.str]
	call	getenv@PLT
	test	rax, rax
	je	.LBB118_27
# %bb.5:
	movzx	ecx, byte ptr [rax]
	test	cl, cl
	je	.LBB118_6
# %bb.7:
	lea	rsi, [rax + 1]
	lea	rdx, [rip + .L.str.1]
	mov	edi, ecx
	.p2align	4, 0x90
.LBB118_8:                              # =>This Inner Loop Header: Depth=1
	cmp	dil, byte ptr [rdx]
	jne	.LBB118_10
# %bb.9:                                #   in Loop: Header=BB118_8 Depth=1
	inc	rdx
	movzx	edi, byte ptr [rsi]
	inc	rsi
	test	dil, dil
	jne	.LBB118_8
	jmp	.LBB118_10
.LBB118_6:
	lea	rdx, [rip + .L.str.1]
	mov	edi, ecx
.LBB118_10:
	xor	esi, esi
	cmp	dil, byte ptr [rdx]
	cmovne	esi, r15d
	je	.LBB118_28
# %bb.11:
	test	cl, cl
	je	.LBB118_12
# %bb.13:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.2]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB118_14:                             # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB118_16
# %bb.15:                               #   in Loop: Header=BB118_14 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB118_14
.LBB118_16:
	cmp	sil, byte ptr [rdx]
	jne	.LBB118_19
.LBB118_17:
	mov	esi, 1
	test	r15d, r15d
	jne	.LBB118_28
# %bb.18:
	lea	rsi, [rip + xt_simd_pick.msg]
	mov	edx, 66
	mov	edi, 2
	call	write@PLT
	xor	esi, esi
	jmp	.LBB118_28
.LBB118_12:
	lea	rdx, [rip + .L.str.2]
	mov	esi, ecx
	cmp	sil, byte ptr [rdx]
	je	.LBB118_17
.LBB118_19:
	test	cl, cl
	je	.LBB118_20
# %bb.21:
	inc	rax
	lea	rdx, [rip + .L.str.3]
	.p2align	4, 0x90
.LBB118_22:                             # =>This Inner Loop Header: Depth=1
	cmp	cl, byte ptr [rdx]
	jne	.LBB118_24
# %bb.23:                               #   in Loop: Header=BB118_22 Depth=1
	inc	rdx
	movzx	ecx, byte ptr [rax]
	inc	rax
	test	cl, cl
	jne	.LBB118_22
	jmp	.LBB118_24
.LBB118_20:
	lea	rdx, [rip + .L.str.3]
.LBB118_24:
	cmp	r15d, 1
	ja	.LBB118_27
# %bb.25:
	cmp	cl, byte ptr [rdx]
	jne	.LBB118_27
# %bb.26:
	lea	rsi, [rip + xt_simd_pick.msg.4]
	mov	edx, 82
	mov	edi, 2
	call	write@PLT
.LBB118_27:
	mov	esi, r15d
.LBB118_28:
	xor	eax, eax
	test	esi, esi
	setne	al
	mov	dword ptr [rip + _xt_simd_level], eax
	test	ebp, ebp
	je	.LBB118_31
# %bb.29:
	cmp	esi, 1
	mov	eax, 1
	sbb	eax, -1
	mov	ecx, ebp
	lea	rcx, [rcx + 2*rcx]
	xor	edx, edx
	.p2align	4, 0x90
.LBB118_30:                             # =>This Inner Loop Header: Depth=1
	mov	esi, edx
	mov	rsi, qword ptr [r14 + 8*rsi]
	lea	edi, [rax + rdx]
	mov	rdi, qword ptr [r14 + 8*rdi]
	mov	qword ptr [rsi], rdi
	add	rdx, 3
	cmp	rcx, rdx
	jne	.LBB118_30
.LBB118_31:
	add	rsp, 8
	pop	rbx
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end118:
	.size	_xt_simd_select, .Lfunc_end118-_xt_simd_select
                                        # -- End function
	.globl	_xt_simd_select4                # -- Begin function _xt_simd_select4
	.p2align	4, 0x90
	.type	_xt_simd_select4,@function
_xt_simd_select4:                       # @_xt_simd_select4
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	rbx
	push	rax
	mov	ebp, esi
	mov	r14, rdi
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	xor	r15d, r15d
	not	ecx
	test	ecx, 402657280
	jne	.LBB119_4
# %bb.1:
	xor	r15d, r15d
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	1
	.byte	208

	#NO_APP
	mov	esi, eax
	not	esi
	test	sil, 6
	jne	.LBB119_4
# %bb.2:
	xor	r15d, r15d
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB119_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	esi, 224
	xor	r15d, r15d
	or	esi, ebx
	sete	r15b
	inc	r15d
.LBB119_4:
	lea	rdi, [rip + .L.str]
	call	getenv@PLT
	test	rax, rax
	je	.LBB119_27
# %bb.5:
	movzx	ecx, byte ptr [rax]
	test	cl, cl
	je	.LBB119_6
# %bb.7:
	lea	rsi, [rax + 1]
	lea	rdx, [rip + .L.str.1]
	mov	edi, ecx
	.p2align	4, 0x90
.LBB119_8:                              # =>This Inner Loop Header: Depth=1
	cmp	dil, byte ptr [rdx]
	jne	.LBB119_10
# %bb.9:                                #   in Loop: Header=BB119_8 Depth=1
	inc	rdx
	movzx	edi, byte ptr [rsi]
	inc	rsi
	test	dil, dil
	jne	.LBB119_8
	jmp	.LBB119_10
.LBB119_6:
	lea	rdx, [rip + .L.str.1]
	mov	edi, ecx
.LBB119_10:
	xor	esi, esi
	cmp	dil, byte ptr [rdx]
	cmovne	esi, r15d
	je	.LBB119_28
# %bb.11:
	test	cl, cl
	je	.LBB119_12
# %bb.13:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.2]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB119_14:                             # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB119_16
# %bb.15:                               #   in Loop: Header=BB119_14 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB119_14
.LBB119_16:
	cmp	sil, byte ptr [rdx]
	jne	.LBB119_19
.LBB119_17:
	mov	esi, 1
	test	r15d, r15d
	jne	.LBB119_28
# %bb.18:
	lea	rsi, [rip + xt_simd_pick.msg]
	mov	edx, 66
	mov	edi, 2
	call	write@PLT
	xor	esi, esi
	jmp	.LBB119_28
.LBB119_12:
	lea	rdx, [rip + .L.str.2]
	mov	esi, ecx
	cmp	sil, byte ptr [rdx]
	je	.LBB119_17
.LBB119_19:
	test	cl, cl
	je	.LBB119_20
# %bb.21:
	inc	rax
	lea	rdx, [rip + .L.str.3]
	.p2align	4, 0x90
.LBB119_22:                             # =>This Inner Loop Header: Depth=1
	cmp	cl, byte ptr [rdx]
	jne	.LBB119_24
# %bb.23:                               #   in Loop: Header=BB119_22 Depth=1
	inc	rdx
	movzx	ecx, byte ptr [rax]
	inc	rax
	test	cl, cl
	jne	.LBB119_22
	jmp	.LBB119_24
.LBB119_20:
	lea	rdx, [rip + .L.str.3]
.LBB119_24:
	cmp	r15d, 1
	ja	.LBB119_27
# %bb.25:
	cmp	cl, byte ptr [rdx]
	jne	.LBB119_27
# %bb.26:
	lea	rsi, [rip + xt_simd_pick.msg.4]
	mov	edx, 82
	mov	edi, 2
	call	write@PLT
.LBB119_27:
	mov	esi, r15d
.LBB119_28:
	mov	dword ptr [rip + _xt_simd_level], esi
	test	ebp, ebp
	je	.LBB119_31
# %bb.29:
	mov	eax, ebp
	mov	ecx, esi
	inc	rcx
	shl	rax, 2
	xor	edx, edx
	.p2align	4, 0x90
.LBB119_30:                             # =>This Inner Loop Header: Depth=1
	mov	esi, edx
	mov	rsi, qword ptr [r14 + 8*rsi]
	lea	edi, [rcx + rdx]
	mov	rdi, qword ptr [r14 + 8*rdi]
	mov	qword ptr [rsi], rdi
	add	rdx, 4
	cmp	rax, rdx
	jne	.LBB119_30
.LBB119_31:
	add	rsp, 8
	pop	rbx
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end119:
	.size	_xt_simd_select4, .Lfunc_end119-_xt_simd_select4
                                        # -- End function
	.globl	_xt_thread_exiting              # -- Begin function _xt_thread_exiting
	.p2align	4, 0x90
	.type	_xt_thread_exiting,@function
_xt_thread_exiting:                     # @_xt_thread_exiting
# %bb.0:
	ret
.Lfunc_end120:
	.size	_xt_thread_exiting, .Lfunc_end120-_xt_thread_exiting
                                        # -- End function
	.globl	_xt_div_zero                    # -- Begin function _xt_div_zero
	.p2align	4, 0x90
	.type	_xt_div_zero,@function
_xt_div_zero:                           # @_xt_div_zero
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	mov	r14, -1
	.p2align	4, 0x90
.LBB121_1:                              # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + r14 + 1], 0
	lea	r14, [r14 + 1]
	jne	.LBB121_1
# %bb.2:
	lea	rsi, [rip + _xt_div_zero.head]
	mov	edx, 5
	mov	edi, 2
	call	write@PLT
	mov	edi, 2
	mov	rsi, rbx
	mov	rdx, r14
	call	write@PLT
	lea	rsi, [rip + _xt_div_zero.tail]
	mov	edx, 27
	mov	edi, 2
	call	write@PLT
	mov	edi, 70
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	_xt_exit@PLT                    # TAILCALL
.Lfunc_end121:
	.size	_xt_div_zero, .Lfunc_end121-_xt_div_zero
                                        # -- End function
	.globl	_xtc_simd_set_free_hook         # -- Begin function _xtc_simd_set_free_hook
	.p2align	4, 0x90
	.type	_xtc_simd_set_free_hook,@function
_xtc_simd_set_free_hook:                # @_xtc_simd_set_free_hook
# %bb.0:
	mov	qword ptr [rip + _xtc_simd_free_hook], rdi
	ret
.Lfunc_end122:
	.size	_xtc_simd_set_free_hook, .Lfunc_end122-_xtc_simd_set_free_hook
                                        # -- End function
	.globl	_xtc_simd_unregister            # -- Begin function _xtc_simd_unregister
	.p2align	4, 0x90
	.type	_xtc_simd_unregister,@function
_xtc_simd_unregister:                   # @_xtc_simd_unregister
# %bb.0:
	test	rdi, rdi
	je	.LBB123_31
# %bb.1:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	call	_xtc_simd_unwatch
	cmp	qword ptr [rip + _xtc_simd_free_hook], 0
	movabs	r14, 2305843009213693950
	je	.LBB123_16
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB123_5
	.p2align	4, 0x90
.LBB123_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB123_4 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB123_5
.LBB123_4:                              #   Parent Loop BB123_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB123_4
	jmp	.LBB123_3
.LBB123_5:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB123_6
# %bb.7:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	.p2align	4, 0x90
.LBB123_8:                              # =>This Inner Loop Header: Depth=1
	lea	rsi, [rcx + rax]
	mov	rdi, rsi
	shr	rdi
	and	rsi, r14
	cmp	qword ptr [rdx + 8*rsi], rbx
	lea	rsi, [rdi + 1]
	cmova	rcx, rdi
	cmovbe	rax, rsi
	cmp	rax, rcx
	jb	.LBB123_8
	jmp	.LBB123_9
.LBB123_6:
	xor	eax, eax
.LBB123_9:
	mov	rsi, -1
	test	rax, rax
	je	.LBB123_12
# %bb.10:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	mov	rax, qword ptr [rcx + rax - 8]
	sub	rax, rbx
	jbe	.LBB123_12
# %bb.11:
	mov	rsi, rax
.LBB123_12:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB123_14
# %bb.13:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB123_14:
	test	rsi, rsi
	jle	.LBB123_16
# %bb.15:
	mov	rdi, rbx
	call	qword ptr [rip + _xtc_simd_free_hook]
.LBB123_16:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB123_19
	.p2align	4, 0x90
.LBB123_17:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB123_18 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB123_19
.LBB123_18:                             #   Parent Loop BB123_17 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB123_18
	jmp	.LBB123_17
.LBB123_19:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB123_20
# %bb.21:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	mov	rsi, rax
	.p2align	4, 0x90
.LBB123_22:                             # =>This Inner Loop Header: Depth=1
	lea	rdi, [rsi + rcx]
	mov	r8, rdi
	shr	r8
	and	rdi, r14
	cmp	qword ptr [rdx + 8*rdi], rbx
	lea	rdi, [r8 + 1]
	cmova	rsi, r8
	cmovbe	rcx, rdi
	cmp	rcx, rsi
	jb	.LBB123_22
# %bb.23:
	test	rcx, rcx
	jne	.LBB123_24
	jmp	.LBB123_29
.LBB123_20:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB123_29
.LBB123_24:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	rdi, rcx
	shl	rdi, 4
	cmp	qword ptr [rdx + rdi - 16], rbx
	jne	.LBB123_29
# %bb.25:
	cmp	rcx, rax
	jae	.LBB123_28
# %bb.26:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	add	rdx, rdi
	.p2align	4, 0x90
.LBB123_27:                             # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdx]
	movups	xmmword ptr [rdx - 16], xmm0
	movzx	edi, byte ptr [rsi + rcx]
	mov	byte ptr [rsi + rcx - 1], dil
	inc	rcx
	add	rdx, 16
	cmp	rax, rcx
	jne	.LBB123_27
.LBB123_28:
	dec	rax
	mov	qword ptr [rip + xt_simd_n], rax
.LBB123_29:
	cmp	dword ptr [rip + _xt_threads_active], 0
	lea	rsp, [rsp + 8]
	pop	rbx
	pop	r14
	je	.LBB123_31
# %bb.30:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB123_31:
	ret
.Lfunc_end123:
	.size	_xtc_simd_unregister, .Lfunc_end123-_xtc_simd_unregister
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_simd_fault
	.type	xt_simd_fault,@function
xt_simd_fault:                          # @xt_simd_fault
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	ebx, edi
	mov	rax, qword ptr [rsi + 16]
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB124_3
	.p2align	4, 0x90
.LBB124_1:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB124_2 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB124_3
.LBB124_2:                              #   Parent Loop BB124_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB124_2
	jmp	.LBB124_1
.LBB124_3:
	mov	rdx, qword ptr [rip + xt_simd_n]
	xor	r14d, r14d
	test	rdx, rdx
	je	.LBB124_4
# %bb.5:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rdi, 2305843009213693950
	.p2align	4, 0x90
.LBB124_6:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdx + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rdi
	cmp	qword ptr [rsi + 8*r8], rax
	lea	r8, [r9 + 1]
	cmova	rdx, r9
	cmovbe	rcx, r8
	cmp	rcx, rdx
	jb	.LBB124_6
# %bb.7:
	test	rcx, rcx
	jne	.LBB124_8
	jmp	.LBB124_14
.LBB124_4:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB124_14
.LBB124_8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	lea	rsi, [2*rcx - 2]
	cmp	qword ptr [rdx + 8*rsi + 8], rax
	jbe	.LBB124_9
# %bb.10:
	lea	rax, [rcx - 1]
	mov	rdi, qword ptr [rip + xt_simd_flag]
	movzx	r8d, byte ptr [rdi + rax]
	test	r8b, 2
	jne	.LBB124_11
# %bb.12:
	mov	r14d, 1
	test	r8b, 1
	je	.LBB124_14
# %bb.13:
	lea	rcx, [2*rcx - 1]
	and	r8b, -4
	mov	byte ptr [rdi + rax], r8b
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	rsi, qword ptr [rdx + 8*rcx]
	sub	rsi, rdi
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	_sys_mprotect@PLT
.LBB124_14:
	xor	esi, esi
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB124_16
	jmp	.LBB124_17
.LBB124_9:
	xor	esi, esi
	xor	r14d, r14d
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB124_17
.LBB124_16:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB124_17:
	test	rsi, rsi
	je	.LBB124_21
# %bb.18:
	mov	rax, qword ptr [rip + xt_simd_hook_code]
	test	rax, rax
	je	.LBB124_20
# %bb.19:
	mov	rdi, qword ptr [rip + xt_simd_hook_recv]
	xor	edx, edx
	call	rax
	test	eax, eax
	jne	.LBB124_21
.LBB124_20:
	xor	r14d, r14d
.LBB124_21:
	test	r14d, r14d
	je	.LBB124_23
# %bb.22:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.LBB124_23:
	movsxd	rdi, ebx
	xor	eax, eax
	cmp	edi, 11
	setne	al
	shl	eax, 5
	lea	rsi, [rip + xt_simd_old]
	add	rsi, rax
	mov	ecx, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	_sys_rt_sigaction@PLT           # TAILCALL
.LBB124_11:
	mov	rsi, qword ptr [rdx + 8*rsi]
	mov	r14d, 1
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB124_16
	jmp	.LBB124_17
.Lfunc_end124:
	.size	xt_simd_fault, .Lfunc_end124-xt_simd_fault
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_wtab_put
	.type	xt_wtab_put,@function
xt_wtab_put:                            # @xt_wtab_put
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	mov	rbx, rsi
	mov	r14, rdi
	mov	rax, qword ptr [rip + xt_wtab_used]
	lea	rax, [2*rax + 2]
	mov	r12, qword ptr [rip + xt_wtab_cap]
	cmp	rax, r12
	jbe	.LBB125_19
# %bb.1:
	mov	r15, qword ptr [rip + xt_wtab]
	lea	rcx, [r12 + r12]
	test	r12, r12
	mov	eax, 64
	cmovne	rax, rcx
	mov	rcx, qword ptr [rip + xt_wtab_n]
	add	rcx, rcx
	.p2align	4, 0x90
.LBB125_2:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, rax
	add	rax, rax
	cmp	rcx, rdi
	jae	.LBB125_2
# %bb.3:
	mov	qword ptr [rip + xt_wtab_cap], rdi
	shl	rdi, 4
	call	_xt_calloc
	mov	qword ptr [rip + xt_wtab], rax
	mov	qword ptr [rip + xt_wtab_n], 0
	mov	qword ptr [rip + xt_wtab_used], 0
	test	r12, r12
	je	.LBB125_8
# %bb.4:
	lea	r13, [r15 + 8]
	jmp	.LBB125_5
	.p2align	4, 0x90
.LBB125_7:                              #   in Loop: Header=BB125_5 Depth=1
	add	r13, 16
	dec	r12
	je	.LBB125_8
.LBB125_5:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [r13 - 8]
	cmp	rdi, 2
	jb	.LBB125_7
# %bb.6:                                #   in Loop: Header=BB125_5 Depth=1
	mov	rsi, qword ptr [r13]
	call	xt_wtab_put
	jmp	.LBB125_7
.LBB125_8:
	test	r15, r15
	je	.LBB125_19
# %bb.9:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB125_10
# %bb.11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB125_14
	.p2align	4, 0x90
.LBB125_12:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB125_13 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB125_14
.LBB125_13:                             #   Parent Loop BB125_12 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB125_13
	jmp	.LBB125_12
.LBB125_14:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB125_17
# %bb.15:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB125_10
# %bb.16:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB125_10:
	mov	rdi, r15
	call	free@PLT
.LBB125_19:
	mov	rax, r14
	shr	rax, 3
	mov	rcx, r14
	shr	rcx, 20
	xor	rcx, rax
	mov	eax, 3982152891
	imul	rax, rcx
	mov	rcx, rax
	shr	rcx, 11
	xor	rcx, rax
	mov	rsi, qword ptr [rip + xt_wtab_cap]
	dec	rsi
	mov	rax, qword ptr [rip + xt_wtab]
	.p2align	4, 0x90
.LBB125_20:                             # =>This Inner Loop Header: Depth=1
	and	rcx, rsi
	mov	rdx, rcx
	shl	rdx, 4
	mov	rdi, qword ptr [rax + rdx]
	inc	rcx
	cmp	rdi, 1
	ja	.LBB125_20
# %bb.21:
	lea	rcx, [rax + rdx]
	test	rdi, rdi
	jne	.LBB125_23
# %bb.22:
	inc	qword ptr [rip + xt_wtab_used]
.LBB125_23:
	mov	qword ptr [rcx], r14
	mov	qword ptr [rax + rdx + 8], rbx
	inc	qword ptr [rip + xt_wtab_n]
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.LBB125_17:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r15], rdi
	mov	qword ptr [rsi + 8*rax], r15
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB125_19
# %bb.18:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB125_19
.Lfunc_end125:
	.size	xt_wtab_put, .Lfunc_end125-xt_wtab_put
                                        # -- End function
	.type	xt_cache,@object                # @xt_cache
	.local	xt_cache
	.comm	xt_cache,512,16
	.type	xt_cache_n,@object              # @xt_cache_n
	.local	xt_cache_n
	.comm	xt_cache_n,256,16
	.hidden	__xt_stack_guard                # @__xt_stack_guard
	.type	__xt_stack_guard,@object
	.bss
	.globl	__xt_stack_guard
	.p2align	3, 0x0
__xt_stack_guard:
	.quad	0                               # 0x0
	.size	__xt_stack_guard, 8

	.type	__xt_stack_fail.msg,@object     # @__xt_stack_fail.msg
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
__xt_stack_fail.msg:
	.asciz	"xcc: stack smashing detected (a local array was written past its end)\n"
	.size	__xt_stack_fail.msg, 71

	.type	_xtc_simd_free_hook,@object     # @_xtc_simd_free_hook
	.bss
	.globl	_xtc_simd_free_hook
	.p2align	3, 0x0
_xtc_simd_free_hook:
	.quad	0
	.size	_xtc_simd_free_hook, 8

	.type	xt_simd_tab,@object             # @xt_simd_tab
	.local	xt_simd_tab
	.comm	xt_simd_tab,8,8
	.type	xt_simd_hook_recv,@object       # @xt_simd_hook_recv
	.local	xt_simd_hook_recv
	.comm	xt_simd_hook_recv,8,8
	.type	xt_simd_hook_code,@object       # @xt_simd_hook_code
	.local	xt_simd_hook_code
	.comm	xt_simd_hook_code,8,8
	.type	xt_simd_flag,@object            # @xt_simd_flag
	.local	xt_simd_flag
	.comm	xt_simd_flag,8,8
	.type	xt_btab,@object                 # @xt_btab
	.local	xt_btab
	.comm	xt_btab,8,8
	.type	_xtc_alloc_classarray.msg,@object # @_xtc_alloc_classarray.msg
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
_xtc_alloc_classarray.msg:
	.asciz	"xcc: cannot reserve the class-array arena\n"
	.size	_xtc_alloc_classarray.msg, 43

	.type	xt_wtab_n,@object               # @xt_wtab_n
	.local	xt_wtab_n
	.comm	xt_wtab_n,8,8
	.type	xt_rand_state,@object           # @xt_rand_state
	.data
	.p2align	3, 0x0
xt_rand_state:
	.quad	1                               # 0x1
	.size	xt_rand_state, 8

	.type	xt_clk_origin,@object           # @xt_clk_origin
	.local	xt_clk_origin
	.comm	xt_clk_origin,8,8
	.type	xt_bank_regions,@object         # @xt_bank_regions
	.local	xt_bank_regions
	.comm	xt_bank_regions,6144,16
	.type	_xt_threads_active,@object      # @_xt_threads_active
	.bss
	.globl	_xt_threads_active
	.p2align	2, 0x0
_xt_threads_active:
	.long	0                               # 0x0
	.size	_xt_threads_active, 4

	.type	xt_rt_spin,@object              # @xt_rt_spin
	.local	xt_rt_spin
	.comm	xt_rt_spin,4,4
	.type	xt_alloc_spin,@object           # @xt_alloc_spin
	.local	xt_alloc_spin
	.comm	xt_alloc_spin,4,4
	.type	xt_reap_spin,@object            # @xt_reap_spin
	.local	xt_reap_spin
	.comm	xt_reap_spin,4,4
	.type	xt_reap_head,@object            # @xt_reap_head
	.local	xt_reap_head
	.comm	xt_reap_head,8,8
	.type	xt_tls_keyspin,@object          # @xt_tls_keyspin
	.local	xt_tls_keyspin
	.comm	xt_tls_keyspin,4,4
	.type	xt_tls_next_key,@object         # @xt_tls_next_key
	.data
	.p2align	2, 0x0
xt_tls_next_key:
	.long	25                              # 0x19
	.size	xt_tls_next_key, 4

	.type	xt_warm_busy,@object            # @xt_warm_busy
	.local	xt_warm_busy
	.comm	xt_warm_busy,4,4
	.type	_xt_simd_level,@object          # @_xt_simd_level
	.globl	_xt_simd_level
	.p2align	2, 0x0
_xt_simd_level:
	.long	4294967295                      # 0xffffffff
	.size	_xt_simd_level, 4

	.type	_xt_div_zero.head,@object       # @_xt_div_zero.head
	.section	.rodata,"a",@progbits
_xt_div_zero.head:
	.asciz	"xcc: "
	.size	_xt_div_zero.head, 6

	.type	_xt_div_zero.tail,@object       # @_xt_div_zero.tail
	.p2align	4, 0x0
_xt_div_zero.tail:
	.asciz	": integer division by zero\n"
	.size	_xt_div_zero.tail, 28

	.type	_xt_main_tls_pad,@object
	.bss
# 240 bytes reserved BELOW the main tcb (hand-applied): the static-TLS block
# lives at [%fs - R, %fs) and the crt copies __xt_tls_hdr's image here. The
# linker caps R at 240; 240 is a multiple of 16, so the tcb that follows
# contiguously inherits the 16-alignment the TLS block base needs.
	.local	_xt_main_tls_pad
	.p2align	4, 0x0
_xt_main_tls_pad:
	.zero	240
	.size	_xt_main_tls_pad, 240
	.type	_xt_main_tcb,@object            # @_xt_main_tcb
	.globl	_xt_main_tcb
_xt_main_tcb:
	.zero	504
	.size	_xt_main_tcb, 504

	.type	xt_size_check.msg,@object       # @xt_size_check.msg
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
xt_size_check.msg:
	.asciz	"xcc: an allocation overflows its size\n"
	.size	xt_size_check.msg, 39

	.type	xt_simd_n,@object               # @xt_simd_n
	.local	xt_simd_n
	.comm	xt_simd_n,8,8
	.type	xt_simd_cap,@object             # @xt_simd_cap
	.local	xt_simd_cap
	.comm	xt_simd_cap,8,8
	.type	xt_simd_installed,@object       # @xt_simd_installed
	.local	xt_simd_installed
	.comm	xt_simd_installed,1,4
	.type	xt_simd_old,@object             # @xt_simd_old
	.local	xt_simd_old
	.comm	xt_simd_old,64,16
	.type	xt_arena,@object                # @xt_arena
	.local	xt_arena
	.comm	xt_arena,8,8
	.type	xt_aspan,@object                # @xt_aspan
	.local	xt_aspan
	.comm	xt_aspan,1,8
	.type	xt_amap,@object                 # @xt_amap
	.local	xt_amap
	.comm	xt_amap,8,8
	.type	xt_afree,@object                # @xt_afree
	.local	xt_afree
	.comm	xt_afree,64,16
	.type	xt_aruns,@object                # @xt_aruns
	.local	xt_aruns
	.comm	xt_aruns,8,8
	.type	xt_atop,@object                 # @xt_atop
	.local	xt_atop
	.comm	xt_atop,8,8
	.type	xt_wcell_free,@object           # @xt_wcell_free
	.local	xt_wcell_free
	.comm	xt_wcell_free,8,8
	.type	xt_wtab_used,@object            # @xt_wtab_used
	.local	xt_wtab_used
	.comm	xt_wtab_used,8,8
	.type	xt_wtab_cap,@object             # @xt_wtab_cap
	.local	xt_wtab_cap
	.comm	xt_wtab_cap,8,8
	.type	xt_wtab,@object                 # @xt_wtab
	.local	xt_wtab
	.comm	xt_wtab,8,8
	.type	.L.str,@object                  # @.str
	.section	.rodata.str1.1,"aMS",@progbits,1
.L.str:
	.asciz	"XC_SIMD"
	.size	.L.str, 8

	.type	.L.str.1,@object                # @.str.1
.L.str.1:
	.asciz	"base"
	.size	.L.str.1, 5

	.type	.L.str.2,@object                # @.str.2
.L.str.2:
	.asciz	"avx2"
	.size	.L.str.2, 5

	.type	xt_simd_pick.msg,@object        # @xt_simd_pick.msg
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
xt_simd_pick.msg:
	.asciz	"xc: XC_SIMD=avx2, but this machine has no usable AVX2; using base\n"
	.size	xt_simd_pick.msg, 67

	.type	.L.str.3,@object                # @.str.3
	.section	.rodata.str1.1,"aMS",@progbits,1
.L.str.3:
	.asciz	"avx512"
	.size	.L.str.3, 7

	.type	xt_simd_pick.msg.4,@object      # @xt_simd_pick.msg.4
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
xt_simd_pick.msg.4:
	.asciz	"xc: XC_SIMD=avx512, but this machine has no usable AVX-512; using the best it has\n"
	.size	xt_simd_pick.msg.4, 83

	.ident	"Apple clang version 17.0.0 (clang-1700.3.19.1)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
	.addrsig_sym _xt_stack_guard_init
	.addrsig_sym xt_thread_entry
	.addrsig_sym xt_simd_fault
	.addrsig_sym xt_sigrestore
	.addrsig_sym __xt_stack_fail.msg
	.addrsig_sym xt_btab
	.addrsig_sym _xtc_alloc_classarray.msg
	.addrsig_sym xt_rt_spin
	.addrsig_sym xt_alloc_spin
	.addrsig_sym xt_reap_spin
	.addrsig_sym xt_tls_keyspin
	.addrsig_sym _xt_div_zero.head
	.addrsig_sym _xt_div_zero.tail
	.addrsig_sym xt_size_check.msg
	.addrsig_sym xt_simd_old
	.addrsig_sym xt_simd_pick.msg
	.addrsig_sym xt_simd_pick.msg.4

// ── _xtc_sinit_run ─────────────────────────────────────────────────────────
// The race-free static-init once (support/generic/runtime/xt-sinit.c), emitted
// by lowering only for modules that thread. APPENDED rather than regenerated
// with the rest of this file: a fresh `clang -S` of the whole runtime emits
// instructions the in-house assemblers do not all implement.
//
// This tail carried the OLD two-call shape (_xtc_sinit_enter / _xtc_sinit_done)
// long after lowering moved to the single `_xtc_sinit_run`, so the freestanding
// runtime defined two symbols nothing called and lacked the one everything did.
// Nothing noticed because the in-house path was opt-in and no threads fixture
// ran through it; the moment it became the default, every threads_* fixture
// failed to link. A checked-in generated file is only as current as the last
// time somebody regenerated it.
//
// Every `.L` local label is renamed `.Lsi_`. Concatenating two separately
// compiled clang outputs collides on them, and the in-house linker refuses
// rather than silently picking one. Regenerate with
//   clang --target=x86_64-unknown-linux-gnu -S -O1 -masm=intel \
//         -fno-stack-protector -fomit-frame-pointer \
//         support/generic/runtime/xt-sinit.c
// then re-apply `.L` -> `.Lsi_`.
	.text
	.intel_syntax noprefix
	.file	"xt-sinit.c"
	.globl	_xtc_sinit_run                  # -- Begin function _xtc_sinit_run
	.p2align	4, 0x90
	.type	_xtc_sinit_run,@function
_xtc_sinit_run:                         # @_xtc_sinit_run
	.cfi_startproc
# %bb.0:
	push	r15
	.cfi_def_cfa_offset 16
	push	r14
	.cfi_def_cfa_offset 24
	push	r13
	.cfi_def_cfa_offset 32
	push	r12
	.cfi_def_cfa_offset 40
	push	rbx
	.cfi_def_cfa_offset 48
	.cfi_offset rbx, -48
	.cfi_offset r12, -40
	.cfi_offset r13, -32
	.cfi_offset r14, -24
	.cfi_offset r15, -16
	test	rdi, rdi
	je	.Lsi_BB0_24
# %bb.1:
	mov	r15, rdx
	mov	r14, rsi
	mov	rbx, rdi
	lea	r12, [rip + xt_sinit_flag]
	lea	r13, [rip + xt_sinit_owner]
	jmp	.Lsi_BB0_2
	.p2align	4, 0x90
.Lsi_BB0_4:                                #   in Loop: Header=BB0_2 Depth=1
	call	_xt_rt_unlock@PLT
	mov	eax, 1
.Lsi_BB0_14:                               #   in Loop: Header=BB0_2 Depth=1
	test	eax, eax
	jne	.Lsi_BB0_15
.Lsi_BB0_2:                                # =>This Loop Header: Depth=1
                                        #     Child Loop BB0_10 Depth 2
	call	_xt_rt_lock@PLT
	movzx	eax, byte ptr [rbx]
	test	eax, eax
	je	.Lsi_BB0_5
# %bb.3:                                #   in Loop: Header=BB0_2 Depth=1
	cmp	eax, 2
	je	.Lsi_BB0_4
# %bb.8:                                #   in Loop: Header=BB0_2 Depth=1
	call	_xt_thread_self_id@PLT
	movsxd	rcx, dword ptr [rip + xt_sinit_n]
	test	rcx, rcx
	jle	.Lsi_BB0_13
# %bb.9:                                #   in Loop: Header=BB0_2 Depth=1
	shl	rcx, 3
	xor	edx, edx
	mov	rsi, r13
	jmp	.Lsi_BB0_10
	.p2align	4, 0x90
.Lsi_BB0_12:                               #   in Loop: Header=BB0_10 Depth=2
	add	rsi, 4
	add	rdx, 8
	cmp	rcx, rdx
	je	.Lsi_BB0_13
.Lsi_BB0_10:                               #   Parent Loop BB0_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	cmp	qword ptr [rdx + r12], rbx
	jne	.Lsi_BB0_12
# %bb.11:                               #   in Loop: Header=BB0_10 Depth=2
	cmp	dword ptr [rsi], eax
	jne	.Lsi_BB0_12
	jmp	.Lsi_BB0_4
	.p2align	4, 0x90
.Lsi_BB0_5:                                #   in Loop: Header=BB0_2 Depth=1
	mov	byte ptr [rbx], 1
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	cmp	rax, 31
	jg	.Lsi_BB0_7
# %bb.6:                                #   in Loop: Header=BB0_2 Depth=1
	mov	qword ptr [r12 + 8*rax], rbx
	call	_xt_thread_self_id@PLT
	movsxd	rcx, dword ptr [rip + xt_sinit_n]
	mov	dword ptr [r13 + 4*rcx], eax
	lea	eax, [rcx + 1]
	mov	dword ptr [rip + xt_sinit_n], eax
.Lsi_BB0_7:                                #   in Loop: Header=BB0_2 Depth=1
	call	_xt_rt_unlock@PLT
	mov	eax, 2
	jmp	.Lsi_BB0_14
	.p2align	4, 0x90
.Lsi_BB0_13:                               #   in Loop: Header=BB0_2 Depth=1
	call	_xt_rt_unlock@PLT
	call	_xt_thread_yield@PLT
	xor	eax, eax
	jmp	.Lsi_BB0_14
.Lsi_BB0_15:
	cmp	eax, 1
	jne	.Lsi_BB0_16
.Lsi_BB0_24:
	pop	rbx
	.cfi_def_cfa_offset 40
	pop	r12
	.cfi_def_cfa_offset 32
	pop	r13
	.cfi_def_cfa_offset 24
	pop	r14
	.cfi_def_cfa_offset 16
	pop	r15
	.cfi_def_cfa_offset 8
	ret
.Lsi_BB0_16:
	.cfi_def_cfa_offset 48
	test	r14, r14
	je	.Lsi_BB0_18
# %bb.17:
	mov	rdi, r15
	call	r14
.Lsi_BB0_18:
	call	_xt_rt_lock@PLT
	mov	byte ptr [rbx], 2
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	test	rax, rax
	jle	.Lsi_BB0_23
# %bb.19:
	lea	rdx, [4*rax]
	xor	ecx, ecx
	.p2align	4, 0x90
.Lsi_BB0_21:                               # =>This Inner Loop Header: Depth=1
	cmp	qword ptr [r12], rbx
	je	.Lsi_BB0_22
# %bb.20:                               #   in Loop: Header=BB0_21 Depth=1
	add	rcx, 4
	add	r12, 8
	cmp	rdx, rcx
	jne	.Lsi_BB0_21
	jmp	.Lsi_BB0_23
.Lsi_BB0_22:
	lea	edx, [rax - 1]
	mov	dword ptr [rip + xt_sinit_n], edx
	lea	rdx, [rip + xt_sinit_flag]
	mov	rdx, qword ptr [rdx + 8*rax - 8]
	mov	qword ptr [r12], rdx
	lea	rdx, [rip + xt_sinit_owner]
	mov	eax, dword ptr [rdx + 4*rax - 4]
	mov	dword ptr [rcx + rdx], eax
.Lsi_BB0_23:
	pop	rbx
	.cfi_def_cfa_offset 40
	pop	r12
	.cfi_def_cfa_offset 32
	pop	r13
	.cfi_def_cfa_offset 24
	pop	r14
	.cfi_def_cfa_offset 16
	pop	r15
	.cfi_def_cfa_offset 8
	jmp	_xt_rt_unlock@PLT               # TAILCALL
.Lsi_func_end0:
	.size	_xtc_sinit_run, .Lsi_func_end0-_xtc_sinit_run
	.cfi_endproc
                                        # -- End function
	.type	xt_sinit_n,@object              # @xt_sinit_n
	.local	xt_sinit_n
	.comm	xt_sinit_n,4,4
	.type	xt_sinit_flag,@object           # @xt_sinit_flag
	.local	xt_sinit_flag
	.comm	xt_sinit_flag,256,16
	.type	xt_sinit_owner,@object          # @xt_sinit_owner
	.local	xt_sinit_owner
	.comm	xt_sinit_owner,128,16
	.ident	"Apple clang version 17.0.0 (clang-1700.3.19.1)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
