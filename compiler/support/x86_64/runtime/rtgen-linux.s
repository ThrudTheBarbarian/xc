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
	.globl	_xtc_dealloc_get                # -- Begin function _xtc_dealloc_get
	.p2align	4, 0x90
	.type	_xtc_dealloc_get,@function
_xtc_dealloc_get:                       # @_xtc_dealloc_get
# %bb.0:
	mov	rax, qword ptr [rdi - 24]
	ret
.Lfunc_end9:
	.size	_xtc_dealloc_get, .Lfunc_end9-_xtc_dealloc_get
                                        # -- End function
	.globl	_xtc_dealloc_set                # -- Begin function _xtc_dealloc_set
	.p2align	4, 0x90
	.type	_xtc_dealloc_set,@function
_xtc_dealloc_set:                       # @_xtc_dealloc_set
# %bb.0:
	mov	qword ptr [rdi - 24], rsi
	ret
.Lfunc_end10:
	.size	_xtc_dealloc_set, .Lfunc_end10-_xtc_dealloc_set
                                        # -- End function
	.globl	_xtc_alloc_usable               # -- Begin function _xtc_alloc_usable
	.p2align	4, 0x90
	.type	_xtc_alloc_usable,@function
_xtc_alloc_usable:                      # @_xtc_alloc_usable
# %bb.0:
	mov	rax, qword ptr [rdi - 40]
	imul	rax, qword ptr [rdi - 32]
	ret
.Lfunc_end11:
	.size	_xtc_alloc_usable, .Lfunc_end11-_xtc_alloc_usable
                                        # -- End function
	.globl	_xtc_alloc_object               # -- Begin function _xtc_alloc_object
	.p2align	4, 0x90
	.type	_xtc_alloc_object,@function
_xtc_alloc_object:                      # @_xtc_alloc_object
# %bb.0:
	push	rbx
	cmp	rdi, -1048576
	jb	.LBB12_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	rbx, rdi
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
	mov	rdi, rbx
.LBB12_2:
	add	rdi, 8
	call	_xt_calloc
	test	rax, rax
	je	.LBB12_3
# %bb.4:
	movabs	rcx, 5776887630
	mov	qword ptr [rax], rcx
	add	rax, 8
	pop	rbx
	ret
.LBB12_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end12:
	.size	_xtc_alloc_object, .Lfunc_end12-_xtc_alloc_object
                                        # -- End function
	.globl	_xtc_simd_register              # -- Begin function _xtc_simd_register
	.p2align	4, 0x90
	.type	_xtc_simd_register,@function
_xtc_simd_register:                     # @_xtc_simd_register
# %bb.0:
	test	rdi, rdi
	je	.LBB13_76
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
	je	.LBB13_75
# %bb.2:
	mov	r14, rdi
	mov	eax, r14d
	or	eax, ebx
	and	eax, 4095
	jne	.LBB13_75
# %bb.3:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_6
	.p2align	4, 0x90
.LBB13_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB13_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB13_6
.LBB13_5:                               #   Parent Loop BB13_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB13_5
	jmp	.LBB13_4
.LBB13_6:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB13_66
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
	jne	.LBB13_17
# %bb.8:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB13_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	.p2align	4, 0x90
.LBB13_10:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	qword ptr [r13 + 8*rsi], rdi
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB13_10
.LBB13_11:
	test	rax, rax
	je	.LBB13_14
# %bb.12:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB13_13:                              # =>This Inner Loop Header: Depth=1
	movzx	esi, byte ptr [rcx + rdx]
	mov	byte ptr [r15 + rdx], sil
	inc	rdx
	cmp	rax, rdx
	jne	.LBB13_13
.LBB13_14:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	test	rdi, rdi
	je	.LBB13_36
# %bb.15:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB13_16
# %bb.20:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB13_22
	jmp	.LBB13_23
	.p2align	4, 0x90
.LBB13_21:                              #   Parent Loop BB13_22 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB13_21
.LBB13_22:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB13_21 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB13_21
.LBB13_23:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB13_34
# %bb.24:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_16
# %bb.25:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB13_16:
	call	free@PLT
.LBB13_36:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	test	rdi, rdi
	je	.LBB13_60
# %bb.37:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB13_38
# %bb.39:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB13_41
	jmp	.LBB13_42
	.p2align	4, 0x90
.LBB13_40:                              #   Parent Loop BB13_41 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB13_40
.LBB13_41:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB13_40 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB13_40
.LBB13_42:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB13_58
# %bb.43:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_38
# %bb.44:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB13_38:
	call	free@PLT
.LBB13_60:
	mov	qword ptr [rip + xt_simd_tab], r13
	mov	qword ptr [rip + xt_simd_flag], r15
	mov	qword ptr [rip + xt_simd_cap], r12
	jmp	.LBB13_65
.LBB13_17:
	test	r13, r13
	je	.LBB13_48
# %bb.18:
	mov	rdi, r13
	add	rdi, -8
	mov	rax, qword ptr [r13 - 8]
	cmp	rax, 64
	jae	.LBB13_19
# %bb.27:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB13_29
	jmp	.LBB13_30
	.p2align	4, 0x90
.LBB13_28:                              #   Parent Loop BB13_29 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB13_28
.LBB13_29:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB13_28 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB13_28
.LBB13_30:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB13_46
# %bb.31:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_19
# %bb.32:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB13_19:
	call	free@PLT
.LBB13_48:
	test	r15, r15
	je	.LBB13_63
# %bb.49:
	mov	rdi, r15
	add	rdi, -8
	mov	rax, qword ptr [r15 - 8]
	cmp	rax, 64
	jae	.LBB13_50
# %bb.51:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB13_53
	jmp	.LBB13_54
	.p2align	4, 0x90
.LBB13_52:                              #   Parent Loop BB13_53 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB13_52
.LBB13_53:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB13_52 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB13_52
.LBB13_54:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB13_61
# %bb.55:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_50
# %bb.56:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB13_50:
	call	free@PLT
.LBB13_63:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_65
# %bb.64:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB13_65:
	test	bpl, bpl
	je	.LBB13_75
.LBB13_66:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB13_70
# %bb.67:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	mov	rdi, rax
	.p2align	4, 0x90
.LBB13_68:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], r14
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rcx, r8
	cmp	rcx, rdi
	jb	.LBB13_68
# %bb.69:
	cmp	rax, rcx
	ja	.LBB13_71
	jmp	.LBB13_73
.LBB13_70:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB13_73
.LBB13_71:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	rdi, rax
	shl	rdi, 4
	add	rdi, qword ptr [rip + xt_simd_tab]
	mov	rsi, rax
	.p2align	4, 0x90
.LBB13_72:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdi - 16]
	movups	xmmword ptr [rdi], xmm0
	add	rdi, -16
	movzx	r8d, byte ptr [rdx + rsi - 1]
	mov	byte ptr [rdx + rsi], r8b
	dec	rsi
	cmp	rsi, rcx
	ja	.LBB13_72
.LBB13_73:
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
	je	.LBB13_75
# %bb.74:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB13_75:
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
.LBB13_76:
	ret
.LBB13_34:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_36
# %bb.35:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB13_36
.LBB13_58:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_60
# %bb.59:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB13_60
.LBB13_46:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_48
# %bb.47:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB13_48
.LBB13_61:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_63
# %bb.62:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB13_63
.Lfunc_end13:
	.size	_xtc_simd_register, .Lfunc_end13-_xtc_simd_register
                                        # -- End function
	.globl	_xtc_simd_base                  # -- Begin function _xtc_simd_base
	.p2align	4, 0x90
	.type	_xtc_simd_base,@function
_xtc_simd_base:                         # @_xtc_simd_base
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
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB14_9
# %bb.4:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB14_5:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB14_5
# %bb.6:
	test	rax, rax
	jne	.LBB14_7
	jmp	.LBB14_10
.LBB14_9:
	xor	eax, eax
	test	rax, rax
	je	.LBB14_10
.LBB14_7:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	cmp	qword ptr [rcx + rax - 8], rdi
	jbe	.LBB14_10
# %bb.8:
	mov	rax, qword ptr [rcx + rax - 16]
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB14_11
	jmp	.LBB14_12
.LBB14_10:
	xor	eax, eax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB14_12
.LBB14_11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB14_12:
	ret
.Lfunc_end14:
	.size	_xtc_simd_base, .Lfunc_end14-_xtc_simd_base
                                        # -- End function
	.globl	_xt_rt_lock                     # -- Begin function _xt_rt_lock
	.p2align	4, 0x90
	.type	_xt_rt_lock,@function
_xt_rt_lock:                            # @_xt_rt_lock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB15_3
	.p2align	4, 0x90
.LBB15_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB15_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB15_3
.LBB15_2:                               #   Parent Loop BB15_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB15_2
	jmp	.LBB15_1
.LBB15_3:
	ret
.Lfunc_end15:
	.size	_xt_rt_lock, .Lfunc_end15-_xt_rt_lock
                                        # -- End function
	.globl	_xt_rt_unlock                   # -- Begin function _xt_rt_unlock
	.p2align	4, 0x90
	.type	_xt_rt_unlock,@function
_xt_rt_unlock:                          # @_xt_rt_unlock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB16_2
# %bb.1:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB16_2:
	ret
.Lfunc_end16:
	.size	_xt_rt_unlock, .Lfunc_end16-_xt_rt_unlock
                                        # -- End function
	.globl	_xtc_simd_span                  # -- Begin function _xtc_simd_span
	.p2align	4, 0x90
	.type	_xtc_simd_span,@function
_xtc_simd_span:                         # @_xtc_simd_span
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
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB17_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB17_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rax + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rax, r9
	cmovbe	rcx, r8
	cmp	rcx, rax
	jb	.LBB17_6
	jmp	.LBB17_7
.LBB17_4:
	xor	ecx, ecx
.LBB17_7:
	mov	rax, -1
	test	rcx, rcx
	je	.LBB17_10
# %bb.8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	shl	rcx, 4
	mov	rcx, qword ptr [rdx + rcx - 8]
	sub	rcx, rdi
	jbe	.LBB17_10
# %bb.9:
	mov	rax, rcx
.LBB17_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB17_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB17_12:
	ret
.Lfunc_end17:
	.size	_xtc_simd_span, .Lfunc_end17-_xtc_simd_span
                                        # -- End function
	.globl	_xtc_simd_on_fetch              # -- Begin function _xtc_simd_on_fetch
	.p2align	4, 0x90
	.type	_xtc_simd_on_fetch,@function
_xtc_simd_on_fetch:                     # @_xtc_simd_on_fetch
# %bb.0:
	mov	qword ptr [rip + xt_simd_hook_recv], rsi
	mov	qword ptr [rip + xt_simd_hook_code], rdi
	ret
.Lfunc_end18:
	.size	_xtc_simd_on_fetch, .Lfunc_end18-_xtc_simd_on_fetch
                                        # -- End function
	.globl	_xtc_simd_watch                 # -- Begin function _xtc_simd_watch
	.p2align	4, 0x90
	.type	_xtc_simd_watch,@function
_xtc_simd_watch:                        # @_xtc_simd_watch
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	sub	rsp, 32
	xor	ebx, ebx
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB19_18
# %bb.1:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB19_4
	.p2align	4, 0x90
.LBB19_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB19_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB19_4
.LBB19_3:                               #   Parent Loop BB19_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB19_3
	jmp	.LBB19_2
.LBB19_4:
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	ebx, ebx
	test	rax, rax
	je	.LBB19_5
# %bb.6:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r15d, r15d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB19_7:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r15]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r15, rsi
	cmp	r15, rax
	jb	.LBB19_7
# %bb.8:
	test	r15, r15
	jne	.LBB19_9
	jmp	.LBB19_16
.LBB19_5:
	xor	r15d, r15d
	test	r15, r15
	je	.LBB19_16
.LBB19_9:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r15
	mov	r12, r15
	shl	r12, 4
	cmp	qword ptr [rax + r12], rdi
	jne	.LBB19_16
# %bb.10:
	mov	rax, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rax + r15], 2
	jne	.LBB19_16
# %bb.11:
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB19_14
# %bb.12:
	test	byte ptr [rip + xt_simd_installed], 1
	jne	.LBB19_14
# %bb.13:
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
.LBB19_14:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rsi, qword ptr [rax + r12 + 8]
	sub	rsi, qword ptr [rax + r12]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 1
	call	_sys_mprotect@PLT
	test	rax, rax
	jne	.LBB19_16
# %bb.15:
	mov	rax, qword ptr [rip + xt_simd_flag]
	or	byte ptr [rax + r15], 1
	mov	ebx, 1
.LBB19_16:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB19_18
# %bb.17:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB19_18:
	mov	eax, ebx
	add	rsp, 32
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.Lfunc_end19:
	.size	_xtc_simd_watch, .Lfunc_end19-_xtc_simd_watch
                                        # -- End function
	.globl	_xtc_simd_park                  # -- Begin function _xtc_simd_park
	.p2align	4, 0x90
	.type	_xtc_simd_park,@function
_xtc_simd_park:                         # @_xtc_simd_park
# %bb.0:
	push	r15
	push	r14
	push	r12
	push	rbx
	sub	rsp, 40
	xor	ebx, ebx
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB20_17
# %bb.1:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB20_4
	.p2align	4, 0x90
.LBB20_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB20_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB20_4
.LBB20_3:                               #   Parent Loop BB20_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB20_3
	jmp	.LBB20_2
.LBB20_4:
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	ebx, ebx
	test	rax, rax
	je	.LBB20_5
# %bb.6:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r14d, r14d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB20_7:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r14]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r14, rsi
	cmp	r14, rax
	jb	.LBB20_7
# %bb.8:
	test	r14, r14
	jne	.LBB20_9
	jmp	.LBB20_15
.LBB20_5:
	xor	r14d, r14d
	test	r14, r14
	je	.LBB20_15
.LBB20_9:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r14
	mov	r15, r14
	shl	r15, 4
	cmp	qword ptr [rax + r15], rdi
	jne	.LBB20_15
# %bb.10:
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB20_13
# %bb.11:
	test	byte ptr [rip + xt_simd_installed], 1
	jne	.LBB20_13
# %bb.12:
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
.LBB20_13:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rsi, qword ptr [rax + r15 + 8]
	sub	rsi, qword ptr [rax + r15]
	add	rsi, 16383
	and	rsi, -16384
	xor	ebx, ebx
	xor	edx, edx
	call	_sys_mprotect@PLT
	test	rax, rax
	jne	.LBB20_15
# %bb.14:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	ecx, byte ptr [rax + r14]
	and	cl, -4
	or	cl, 2
	mov	byte ptr [rax + r14], cl
	mov	ebx, 1
.LBB20_15:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB20_17
# %bb.16:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB20_17:
	mov	eax, ebx
	add	rsp, 40
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
	ret
.Lfunc_end20:
	.size	_xtc_simd_park, .Lfunc_end20-_xtc_simd_park
                                        # -- End function
	.globl	_xtc_simd_unpark                # -- Begin function _xtc_simd_unpark
	.p2align	4, 0x90
	.type	_xtc_simd_unpark,@function
_xtc_simd_unpark:                       # @_xtc_simd_unpark
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB21_3
	.p2align	4, 0x90
.LBB21_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB21_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB21_3
.LBB21_2:                               #   Parent Loop BB21_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB21_2
	jmp	.LBB21_1
.LBB21_3:
	push	rbx
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB21_4
# %bb.5:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	ebx, ebx
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB21_6:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + rbx]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	rbx, rsi
	cmp	rbx, rax
	jb	.LBB21_6
# %bb.7:
	test	rbx, rbx
	jne	.LBB21_8
	jmp	.LBB21_11
.LBB21_4:
	xor	ebx, ebx
	test	rbx, rbx
	je	.LBB21_11
.LBB21_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	rbx
	mov	rcx, rbx
	shl	rcx, 4
	cmp	qword ptr [rax + rcx], rdi
	jne	.LBB21_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rdx + rbx], 2
	je	.LBB21_11
# %bb.10:
	mov	rsi, qword ptr [rax + rcx + 8]
	sub	rsi, qword ptr [rax + rcx]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	_sys_mprotect@PLT
	mov	rax, qword ptr [rip + xt_simd_flag]
	and	byte ptr [rax + rbx], -3
.LBB21_11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	pop	rbx
	je	.LBB21_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB21_13:
	ret
.Lfunc_end21:
	.size	_xtc_simd_unpark, .Lfunc_end21-_xtc_simd_unpark
                                        # -- End function
	.globl	_xtc_simd_unwatch               # -- Begin function _xtc_simd_unwatch
	.p2align	4, 0x90
	.type	_xtc_simd_unwatch,@function
_xtc_simd_unwatch:                      # @_xtc_simd_unwatch
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_3
	.p2align	4, 0x90
.LBB22_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB22_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB22_3
.LBB22_2:                               #   Parent Loop BB22_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB22_2
	jmp	.LBB22_1
.LBB22_3:
	push	rax
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB22_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB22_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB22_6
# %bb.7:
	test	rax, rax
	jne	.LBB22_8
	jmp	.LBB22_11
.LBB22_4:
	xor	eax, eax
	test	rax, rax
	je	.LBB22_11
.LBB22_8:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	dec	rax
	mov	rdx, rax
	shl	rdx, 4
	cmp	qword ptr [rcx + rdx], rdi
	jne	.LBB22_11
# %bb.9:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	movzx	r8d, byte ptr [rsi + rax]
	test	r8b, 1
	je	.LBB22_11
# %bb.10:
	and	r8b, -2
	mov	byte ptr [rsi + rax], r8b
	mov	rsi, qword ptr [rcx + rdx + 8]
	sub	rsi, qword ptr [rcx + rdx]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	_sys_mprotect@PLT
.LBB22_11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	lea	rsp, [rsp + 8]
	je	.LBB22_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB22_13:
	ret
.Lfunc_end22:
	.size	_xtc_simd_unwatch, .Lfunc_end22-_xtc_simd_unwatch
                                        # -- End function
	.globl	_xtc_simd_dirty                 # -- Begin function _xtc_simd_dirty
	.p2align	4, 0x90
	.type	_xtc_simd_dirty,@function
_xtc_simd_dirty:                        # @_xtc_simd_dirty
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB23_3
	.p2align	4, 0x90
.LBB23_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB23_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB23_3
.LBB23_2:                               #   Parent Loop BB23_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB23_2
	jmp	.LBB23_1
.LBB23_3:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB23_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB23_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rax + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rax, r9
	cmovbe	rcx, r8
	cmp	rcx, rax
	jb	.LBB23_6
	jmp	.LBB23_7
.LBB23_4:
	xor	ecx, ecx
.LBB23_7:
	mov	eax, 1
	test	rcx, rcx
	je	.LBB23_10
# %bb.8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	dec	rcx
	mov	rsi, rcx
	shl	rsi, 4
	cmp	qword ptr [rdx + rsi], rdi
	jne	.LBB23_10
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	eax, byte ptr [rax + rcx]
	not	eax
	and	eax, 1
.LBB23_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB23_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB23_12:
	ret
.Lfunc_end23:
	.size	_xtc_simd_dirty, .Lfunc_end23-_xtc_simd_dirty
                                        # -- End function
	.globl	_xtc_alloc_aligned              # -- Begin function _xtc_alloc_aligned
	.p2align	4, 0x90
	.type	_xtc_alloc_aligned,@function
_xtc_alloc_aligned:                     # @_xtc_alloc_aligned
# %bb.0:
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end24:
	.size	_xtc_alloc_aligned, .Lfunc_end24-_xtc_alloc_aligned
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
	je	.LBB25_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r12
	cmp	rax, r15
	jae	.LBB25_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB25_3:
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
	je	.LBB25_18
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
	je	.LBB25_7
	.p2align	4, 0x90
.LBB25_5:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB25_6 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB25_7
.LBB25_6:                               #   Parent Loop BB25_5 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB25_6
	jmp	.LBB25_5
.LBB25_7:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB25_68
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
	jne	.LBB25_19
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB25_12
# %bb.10:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	.p2align	4, 0x90
.LBB25_11:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	qword ptr [r12 + 8*rsi], rdi
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB25_11
.LBB25_12:
	test	rax, rax
	je	.LBB25_15
# %bb.13:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB25_14:                              # =>This Inner Loop Header: Depth=1
	movzx	esi, byte ptr [rcx + rdx]
	mov	byte ptr [r14 + rdx], sil
	inc	rdx
	cmp	rax, rdx
	jne	.LBB25_14
.LBB25_15:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	test	rdi, rdi
	je	.LBB25_38
# %bb.16:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB25_17
# %bb.22:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB25_24
	jmp	.LBB25_25
	.p2align	4, 0x90
.LBB25_23:                              #   Parent Loop BB25_24 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB25_23
.LBB25_24:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB25_23 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB25_23
.LBB25_25:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB25_36
# %bb.26:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_17
# %bb.27:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB25_17:
	call	free@PLT
.LBB25_38:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	test	rdi, rdi
	je	.LBB25_62
# %bb.39:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB25_40
# %bb.41:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB25_43
	jmp	.LBB25_44
	.p2align	4, 0x90
.LBB25_42:                              #   Parent Loop BB25_43 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB25_42
.LBB25_43:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB25_42 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB25_42
.LBB25_44:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB25_60
# %bb.45:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_40
# %bb.46:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB25_40:
	call	free@PLT
.LBB25_62:
	mov	qword ptr [rip + xt_simd_tab], r12
	mov	qword ptr [rip + xt_simd_flag], r14
	mov	qword ptr [rip + xt_simd_cap], r15
	jmp	.LBB25_67
.LBB25_18:
	xor	ebx, ebx
	jmp	.LBB25_77
.LBB25_19:
	test	r12, r12
	je	.LBB25_50
# %bb.20:
	mov	rdi, r12
	add	rdi, -8
	mov	rax, qword ptr [r12 - 8]
	cmp	rax, 64
	jae	.LBB25_21
# %bb.29:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB25_31
	jmp	.LBB25_32
	.p2align	4, 0x90
.LBB25_30:                              #   Parent Loop BB25_31 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB25_30
.LBB25_31:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB25_30 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB25_30
.LBB25_32:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB25_48
# %bb.33:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_21
# %bb.34:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB25_21:
	call	free@PLT
.LBB25_50:
	test	r14, r14
	je	.LBB25_65
# %bb.51:
	mov	rdi, r14
	add	rdi, -8
	mov	rax, qword ptr [r14 - 8]
	cmp	rax, 64
	jae	.LBB25_52
# %bb.53:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB25_55
	jmp	.LBB25_56
	.p2align	4, 0x90
.LBB25_54:                              #   Parent Loop BB25_55 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB25_54
.LBB25_55:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB25_54 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB25_54
.LBB25_56:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB25_63
# %bb.57:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_52
# %bb.58:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB25_52:
	call	free@PLT
.LBB25_65:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_67
# %bb.66:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB25_67:
	test	bpl, bpl
	je	.LBB25_77
.LBB25_68:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB25_72
# %bb.69:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	mov	rdi, rax
	.p2align	4, 0x90
.LBB25_70:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rcx, r8
	cmp	rcx, rdi
	jb	.LBB25_70
# %bb.71:
	cmp	rax, rcx
	ja	.LBB25_73
	jmp	.LBB25_75
.LBB25_72:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB25_75
.LBB25_73:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	rdi, rax
	shl	rdi, 4
	add	rdi, qword ptr [rip + xt_simd_tab]
	mov	rsi, rax
	.p2align	4, 0x90
.LBB25_74:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdi - 16]
	movups	xmmword ptr [rdi], xmm0
	add	rdi, -16
	movzx	r8d, byte ptr [rdx + rsi - 1]
	mov	byte ptr [rdx + rsi], r8b
	dec	rsi
	cmp	rsi, rcx
	ja	.LBB25_74
.LBB25_75:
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
	je	.LBB25_77
# %bb.76:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB25_77:
	mov	rax, rbx
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.LBB25_36:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_38
# %bb.37:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB25_38
.LBB25_60:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_62
# %bb.61:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB25_62
.LBB25_48:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_50
# %bb.49:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB25_50
.LBB25_63:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB25_65
# %bb.64:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB25_65
.Lfunc_end25:
	.size	xt_alloc_aligned, .Lfunc_end25-xt_alloc_aligned
                                        # -- End function
	.globl	_xtc_alloc_pages                # -- Begin function _xtc_alloc_pages
	.p2align	4, 0x90
	.type	_xtc_alloc_pages,@function
_xtc_alloc_pages:                       # @_xtc_alloc_pages
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end26:
	.size	_xtc_alloc_pages, .Lfunc_end26-_xtc_alloc_pages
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
	je	.LBB27_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r14
	cmp	rax, rbx
	jae	.LBB27_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB27_3:
	mov	rdi, r14
	imul	rdi, rbx
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB27_4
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
	jmp	.LBB27_6
.LBB27_4:
	xor	eax, eax
.LBB27_6:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end27:
	.size	_xtc_alloc_line, .Lfunc_end27-_xtc_alloc_line
                                        # -- End function
	.globl	_xtc_new_simd_u8                # -- Begin function _xtc_new_simd_u8
	.p2align	4, 0x90
	.type	_xtc_new_simd_u8,@function
_xtc_new_simd_u8:                       # @_xtc_new_simd_u8
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end28:
	.size	_xtc_new_simd_u8, .Lfunc_end28-_xtc_new_simd_u8
                                        # -- End function
	.globl	_xtc_new_simd_i8                # -- Begin function _xtc_new_simd_i8
	.p2align	4, 0x90
	.type	_xtc_new_simd_i8,@function
_xtc_new_simd_i8:                       # @_xtc_new_simd_i8
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end29:
	.size	_xtc_new_simd_i8, .Lfunc_end29-_xtc_new_simd_i8
                                        # -- End function
	.globl	_xtc_new_simd_bool              # -- Begin function _xtc_new_simd_bool
	.p2align	4, 0x90
	.type	_xtc_new_simd_bool,@function
_xtc_new_simd_bool:                     # @_xtc_new_simd_bool
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end30:
	.size	_xtc_new_simd_bool, .Lfunc_end30-_xtc_new_simd_bool
                                        # -- End function
	.globl	_xtc_new_simd_u16               # -- Begin function _xtc_new_simd_u16
	.p2align	4, 0x90
	.type	_xtc_new_simd_u16,@function
_xtc_new_simd_u16:                      # @_xtc_new_simd_u16
# %bb.0:
	mov	esi, 2
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end31:
	.size	_xtc_new_simd_u16, .Lfunc_end31-_xtc_new_simd_u16
                                        # -- End function
	.globl	_xtc_new_simd_i16               # -- Begin function _xtc_new_simd_i16
	.p2align	4, 0x90
	.type	_xtc_new_simd_i16,@function
_xtc_new_simd_i16:                      # @_xtc_new_simd_i16
# %bb.0:
	mov	esi, 2
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end32:
	.size	_xtc_new_simd_i16, .Lfunc_end32-_xtc_new_simd_i16
                                        # -- End function
	.globl	_xtc_new_simd_u32               # -- Begin function _xtc_new_simd_u32
	.p2align	4, 0x90
	.type	_xtc_new_simd_u32,@function
_xtc_new_simd_u32:                      # @_xtc_new_simd_u32
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end33:
	.size	_xtc_new_simd_u32, .Lfunc_end33-_xtc_new_simd_u32
                                        # -- End function
	.globl	_xtc_new_simd_i32               # -- Begin function _xtc_new_simd_i32
	.p2align	4, 0x90
	.type	_xtc_new_simd_i32,@function
_xtc_new_simd_i32:                      # @_xtc_new_simd_i32
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end34:
	.size	_xtc_new_simd_i32, .Lfunc_end34-_xtc_new_simd_i32
                                        # -- End function
	.globl	_xtc_new_simd_float             # -- Begin function _xtc_new_simd_float
	.p2align	4, 0x90
	.type	_xtc_new_simd_float,@function
_xtc_new_simd_float:                    # @_xtc_new_simd_float
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end35:
	.size	_xtc_new_simd_float, .Lfunc_end35-_xtc_new_simd_float
                                        # -- End function
	.globl	_xtc_new_simd_u64               # -- Begin function _xtc_new_simd_u64
	.p2align	4, 0x90
	.type	_xtc_new_simd_u64,@function
_xtc_new_simd_u64:                      # @_xtc_new_simd_u64
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end36:
	.size	_xtc_new_simd_u64, .Lfunc_end36-_xtc_new_simd_u64
                                        # -- End function
	.globl	_xtc_new_simd_i64               # -- Begin function _xtc_new_simd_i64
	.p2align	4, 0x90
	.type	_xtc_new_simd_i64,@function
_xtc_new_simd_i64:                      # @_xtc_new_simd_i64
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end37:
	.size	_xtc_new_simd_i64, .Lfunc_end37-_xtc_new_simd_i64
                                        # -- End function
	.globl	_xtc_new_simd_double            # -- Begin function _xtc_new_simd_double
	.p2align	4, 0x90
	.type	_xtc_new_simd_double,@function
_xtc_new_simd_double:                   # @_xtc_new_simd_double
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end38:
	.size	_xtc_new_simd_double, .Lfunc_end38-_xtc_new_simd_double
                                        # -- End function
	.globl	_xtc_new_simd_pointer           # -- Begin function _xtc_new_simd_pointer
	.p2align	4, 0x90
	.type	_xtc_new_simd_pointer,@function
_xtc_new_simd_pointer:                  # @_xtc_new_simd_pointer
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end39:
	.size	_xtc_new_simd_pointer, .Lfunc_end39-_xtc_new_simd_pointer
                                        # -- End function
	.globl	_xtc_new_simd_string            # -- Begin function _xtc_new_simd_string
	.p2align	4, 0x90
	.type	_xtc_new_simd_string,@function
_xtc_new_simd_string:                   # @_xtc_new_simd_string
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end40:
	.size	_xtc_new_simd_string, .Lfunc_end40-_xtc_new_simd_string
                                        # -- End function
	.globl	_xtc_new_u8                     # -- Begin function _xtc_new_u8
	.p2align	4, 0x90
	.type	_xtc_new_u8,@function
_xtc_new_u8:                            # @_xtc_new_u8
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB41_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB41_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB41_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB41_8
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
.LBB41_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc
	test	rax, rax
	je	.LBB41_8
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
.LBB41_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end41:
	.size	_xtc_new_u8, .Lfunc_end41-_xtc_new_u8
                                        # -- End function
	.globl	_xtc_new_i8                     # -- Begin function _xtc_new_i8
	.p2align	4, 0x90
	.type	_xtc_new_i8,@function
_xtc_new_i8:                            # @_xtc_new_i8
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB42_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB42_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB42_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB42_8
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
.LBB42_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc
	test	rax, rax
	je	.LBB42_8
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
.LBB42_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end42:
	.size	_xtc_new_i8, .Lfunc_end42-_xtc_new_i8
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
	jb	.LBB43_2
# %bb.1:
	mov	esi, 2
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB43_2:
	movabs	rax, 9223372036854251520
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
	mov	qword ptr [rax - 40], 2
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
	mov	qword ptr [rax], 2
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
	.size	_xtc_new_u16, .Lfunc_end43-_xtc_new_u16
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
	jb	.LBB44_2
# %bb.1:
	mov	esi, 2
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB44_2:
	movabs	rax, 9223372036854251520
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB44_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB44_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB44_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB44_12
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
	jmp	.LBB44_13
.LBB44_7:
	cmp	rdi, rax
	jb	.LBB44_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB44_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB44_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 2
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB44_13
.LBB44_12:
	xor	eax, eax
.LBB44_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end44:
	.size	_xtc_new_i16, .Lfunc_end44-_xtc_new_i16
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
	jb	.LBB45_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB45_2:
	movabs	rax, 4611686018427125760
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
	mov	qword ptr [rax - 40], 4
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
	mov	qword ptr [rax], 4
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
	.size	_xtc_new_u32, .Lfunc_end45-_xtc_new_u32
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
	jb	.LBB46_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB46_2:
	movabs	rax, 4611686018427125760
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
	mov	qword ptr [rax - 40], 4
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
	mov	qword ptr [rax], 4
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
	.size	_xtc_new_i32, .Lfunc_end46-_xtc_new_i32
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
	jb	.LBB47_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB47_2:
	lea	rax, [8*rbx]
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB47_3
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
.LBB47_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end47:
	.size	_xtc_new_pointer, .Lfunc_end47-_xtc_new_pointer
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
	jb	.LBB48_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB48_2:
	movabs	rax, 2305843009213562880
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
	mov	qword ptr [rax - 40], 8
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
	mov	qword ptr [rax], 8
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
	.size	_xtc_new_u64, .Lfunc_end48-_xtc_new_u64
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
	.size	_xtc_new_i64, .Lfunc_end49-_xtc_new_i64
                                        # -- End function
	.globl	_xtc_new_bool                   # -- Begin function _xtc_new_bool
	.p2align	4, 0x90
	.type	_xtc_new_bool,@function
_xtc_new_bool:                          # @_xtc_new_bool
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB50_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB50_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB50_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc
	test	rax, rax
	je	.LBB50_8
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
.LBB50_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc
	test	rax, rax
	je	.LBB50_8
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
.LBB50_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end50:
	.size	_xtc_new_bool, .Lfunc_end50-_xtc_new_bool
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
	jb	.LBB51_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB51_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB51_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB51_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB51_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB51_12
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
	jmp	.LBB51_13
.LBB51_7:
	cmp	rdi, rax
	jb	.LBB51_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB51_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB51_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB51_13
.LBB51_12:
	xor	eax, eax
.LBB51_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end51:
	.size	_xtc_new_float, .Lfunc_end51-_xtc_new_float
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
	jb	.LBB52_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB52_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB52_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB52_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB52_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc
	test	rax, rax
	je	.LBB52_12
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
	jmp	.LBB52_13
.LBB52_7:
	cmp	rdi, rax
	jb	.LBB52_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB52_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB52_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB52_13
.LBB52_12:
	xor	eax, eax
.LBB52_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end52:
	.size	_xtc_new_double, .Lfunc_end52-_xtc_new_double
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
	jb	.LBB53_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB53_2:
	lea	rax, [8*rbx]
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc
	test	rax, rax
	je	.LBB53_3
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
.LBB53_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end53:
	.size	_xtc_new_string, .Lfunc_end53-_xtc_new_string
                                        # -- End function
	.globl	_xtc_count                      # -- Begin function _xtc_count
	.p2align	4, 0x90
	.type	_xtc_count,@function
_xtc_count:                             # @_xtc_count
# %bb.0:
	mov	eax, dword ptr [rdi - 32]
	ret
.Lfunc_end54:
	.size	_xtc_count, .Lfunc_end54-_xtc_count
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
	jne	.LBB55_19
# %bb.1:
	mov	edi, 1
	mov	esi, 524296
	call	calloc@PLT
	test	rax, rax
	je	.LBB55_2
# %bb.3:
	mov	r14, rax
	mov	qword ptr [rax], 64
	add	r14, 8
	jmp	.LBB55_4
.LBB55_2:
	xor	r14d, r14d
.LBB55_4:
	xor	ecx, ecx
	test	r14, r14
	je	.LBB55_18
# %bb.5:
	xor	eax, eax
	lock		cmpxchg	qword ptr [rip + xt_btab], r14
	cmove	rax, rcx
	mov	rcx, r14
	je	.LBB55_18
# %bb.6:
	lea	rdi, [r14 - 8]
	mov	rcx, qword ptr [r14 - 8]
	cmp	rcx, 64
	jb	.LBB55_8
# %bb.7:
	mov	r15, rax
	jmp	.LBB55_14
.LBB55_8:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB55_11
	.p2align	4, 0x90
.LBB55_9:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB55_10 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB55_11
.LBB55_10:                              #   Parent Loop BB55_9 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB55_10
	jmp	.LBB55_9
.LBB55_11:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rcx]
	cmp	esi, 64
	jb	.LBB55_15
# %bb.12:
	mov	r15, rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB55_14
# %bb.13:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB55_14:
	call	free@PLT
	mov	rcx, r15
.LBB55_18:
	test	r14, r14
	je	.LBB55_23
.LBB55_19:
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
	je	.LBB55_23
# %bb.20:
	and	r8b, dil
	jne	.LBB55_23
# %bb.21:
	cmp	rsi, 4095
	mov	edi, 4095
	cmovb	rdi, rsi
	not	rdi
	.p2align	4, 0x90
.LBB55_22:                              # =>This Inner Loop Header: Depth=1
	mov	rsi, rax
	shr	rsi, 48
	mov	qword ptr [rcx + 8*rsi], rbx
	add	rax, rdx
	inc	rdi
	jne	.LBB55_22
.LBB55_23:
	pop	rbx
	pop	r14
	pop	r15
	ret
.LBB55_15:
	lea	r8, [rip + xt_cache]
	mov	r9, qword ptr [r8 + 8*rcx]
	mov	qword ptr [rdi], r9
	mov	qword ptr [r8 + 8*rcx], rdi
	inc	esi
	mov	dword ptr [rdx + 4*rcx], esi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB55_17
# %bb.16:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB55_17:
	mov	rcx, rax
	test	r14, r14
	jne	.LBB55_19
	jmp	.LBB55_23
.Lfunc_end55:
	.size	_xtc_block_note, .Lfunc_end55-_xtc_block_note
                                        # -- End function
	.globl	_xtc_block_find                 # -- Begin function _xtc_block_find
	.p2align	4, 0x90
	.type	_xtc_block_find,@function
_xtc_block_find:                        # @_xtc_block_find
# %bb.0:
	mov	rax, qword ptr [rip + xt_btab]
	test	rax, rax
	je	.LBB56_1
# %bb.3:
	mov	rcx, rdi
	shr	rcx, 16
	movabs	rdx, -7046029254386353131
	imul	rdx, rcx
	shr	rdx, 48
	mov	rcx, qword ptr [rax + 8*rdx]
	lea	rax, [rcx - 1]
	cmp	rax, rdi
	jae	.LBB56_1
# %bb.4:
	sub	rdi, rcx
	mov	rdx, qword ptr [rcx - 40]
	imul	rdx, qword ptr [rcx - 32]
	xor	eax, eax
	cmp	rdi, rdx
	cmovbe	rax, rcx
	ret
.LBB56_1:
	xor	eax, eax
	ret
.Lfunc_end56:
	.size	_xtc_block_find, .Lfunc_end56-_xtc_block_find
                                        # -- End function
	.globl	_xtc_arena_init                 # -- Begin function _xtc_arena_init
	.p2align	4, 0x90
	.type	_xtc_arena_init,@function
_xtc_arena_init:                        # @_xtc_arena_init
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB57_3
	.p2align	4, 0x90
.LBB57_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB57_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB57_3
.LBB57_2:                               #   Parent Loop BB57_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB57_2
	jmp	.LBB57_1
.LBB57_3:
	push	rax
	call	xt_arena_reserve
	cmp	dword ptr [rip + _xt_threads_active], 0
	lea	rsp, [rsp + 8]
	je	.LBB57_5
# %bb.4:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB57_5:
	ret
.Lfunc_end57:
	.size	_xtc_arena_init, .Lfunc_end57-_xtc_arena_init
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_arena_reserve
	.type	xt_arena_reserve,@function
xt_arena_reserve:                       # @xt_arena_reserve
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	push	rax
	mov	r14d, 1
	cmp	qword ptr [rip + xt_arena], 0
	jne	.LBB58_32
# %bb.1:
	lea	rdi, [rip + .L.str.2]
	call	getenv@PLT
	test	rax, rax
	je	.LBB58_7
# %bb.2:
	movzx	ecx, byte ptr [rax]
	lea	edx, [rcx - 48]
	cmp	dl, 9
	ja	.LBB58_7
# %bb.3:
	inc	rax
	xor	ebx, ebx
	.p2align	4, 0x90
.LBB58_4:                               # =>This Inner Loop Header: Depth=1
	lea	rdx, [rbx + 4*rbx]
	add	cl, -48
	movzx	ecx, cl
	lea	rbx, [rcx + 2*rdx]
	movzx	ecx, byte ptr [rax]
	lea	edx, [rcx - 48]
	inc	rax
	cmp	dl, 10
	jb	.LBB58_4
# %bb.5:
	add	rbx, 4095
	and	rbx, -4096
	jmp	.LBB58_8
.LBB58_7:
	xor	ebx, ebx
.LBB58_8:
	mov	r15d, 1610612736
	mov	r14, -1
	mov	edi, 268435456
	mov	esi, 1610612736
	mov	ecx, 1064994
	xor	edx, edx
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	mov	r13, rax
	cmp	rax, -4095
	cmovae	r13, r14
	cmp	r13, 268435456
	je	.LBB58_23
# %bb.9:
	cmp	r13, -1
	je	.LBB58_11
# %bb.10:
	mov	esi, 1610612736
	mov	rdi, r13
	call	_sys_munmap@PLT
.LBB58_11:
	mov	r13d, 268435456
	xor	r14d, r14d
	xor	r15d, r15d
	mov	qword ptr [rsp], 0              # 8-byte Folded Spill
	xor	r12d, r12d
	jmp	.LBB58_14
	.p2align	4, 0x90
.LBB58_12:                              #   in Loop: Header=BB58_14 Depth=1
	mov	esi, 16777216
	mov	rdi, r13
	call	_sys_munmap@PLT
	test	r15, r15
	cmove	r14, r13
	add	r15, 16777216
	cmp	r15, r12
	cmova	r12, r15
	mov	rax, qword ptr [rsp]            # 8-byte Reload
	cmova	rax, r14
	mov	qword ptr [rsp], rax            # 8-byte Spill
.LBB58_13:                              #   in Loop: Header=BB58_14 Depth=1
	lea	rax, [r13 + 16777216]
	cmp	r13, 1862270976
	mov	r13, rax
	jae	.LBB58_18
.LBB58_14:                              # =>This Inner Loop Header: Depth=1
	mov	esi, 16777216
	mov	ecx, 1064994
	mov	rdi, r13
	xor	edx, edx
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	mov	rbp, rax
	cmp	rax, -4095
	mov	rax, -1
	cmovae	rbp, rax
	cmp	rbp, r13
	sete	al
	cmp	rbp, -1
	sete	cl
	or	cl, al
	jne	.LBB58_16
# %bb.15:                               #   in Loop: Header=BB58_14 Depth=1
	mov	esi, 16777216
	mov	rdi, rbp
	call	_sys_munmap@PLT
.LBB58_16:                              #   in Loop: Header=BB58_14 Depth=1
	cmp	rbp, r13
	je	.LBB58_12
# %bb.17:                               #   in Loop: Header=BB58_14 Depth=1
	xor	r15d, r15d
	jmp	.LBB58_13
.LBB58_18:
	mov	r14b, 1
	mov	r13d, 268435456
	test	r12, r12
	je	.LBB58_24
# %bb.19:
	mov	ecx, 1064994
	mov	r15, qword ptr [rsp]            # 8-byte Reload
	mov	rdi, r15
	mov	rsi, r12
	xor	edx, edx
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	mov	rbp, rax
	cmp	rax, -4095
	mov	rax, -1
	cmovae	rbp, rax
	cmp	rbp, r15
	sete	al
	cmp	rbp, -1
	sete	cl
	or	cl, al
	jne	.LBB58_21
# %bb.20:
	mov	rdi, rbp
	mov	rsi, r12
	call	_sys_munmap@PLT
.LBB58_21:
	cmp	rbp, r15
	mov	rax, r15
	mov	r15d, 1610612736
	jne	.LBB58_25
# %bb.22:
	xor	r14d, r14d
	mov	r13, rax
	mov	r15, r12
	jmp	.LBB58_25
.LBB58_23:
	xor	r14d, r14d
	jmp	.LBB58_25
.LBB58_24:
	mov	r15d, 1610612736
.LBB58_25:
	test	r14b, r14b
	mov	r14d, 0
	jne	.LBB58_32
# %bb.26:
	test	rbx, rbx
	je	.LBB58_29
# %bb.27:
	mov	rsi, r15
	sub	rsi, rbx
	jbe	.LBB58_29
# %bb.28:
	lea	rdi, [rbx + r13]
	call	_sys_munmap@PLT
	mov	r15, rbx
.LBB58_29:
	mov	rsi, r15
	shr	rsi, 10
	and	rsi, -4
	xor	r14d, r14d
	mov	edx, 3
	mov	ecx, 34
	xor	edi, edi
	mov	r8, -1
	xor	r9d, r9d
	call	_sys_mmap@PLT
	cmp	rax, -4095
	jb	.LBB58_31
# %bb.30:
	mov	rdi, r13
	mov	rsi, r15
	call	_sys_munmap@PLT
	jmp	.LBB58_32
.LBB58_31:
	mov	qword ptr [rip + xt_aspan], r15
	mov	qword ptr [rip + xt_amap], rax
	mov	qword ptr [rip + xt_arena], r13
	mov	r14d, 1
.LBB58_32:
	mov	eax, r14d
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end58:
	.size	xt_arena_reserve, .Lfunc_end58-xt_arena_reserve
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
	mov	r15, rdx
	mov	rbp, rsi
	mov	r12, rdi
	test	rsi, rsi
	je	.LBB59_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	rbp
	cmp	rax, r12
	jae	.LBB59_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB59_3:
	mov	rax, rbp
	imul	rax, r12
	cmp	rax, 17
	mov	ecx, 16
	cmovae	rcx, rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB59_6
	.p2align	4, 0x90
.LBB59_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB59_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB59_6
.LBB59_5:                               #   Parent Loop BB59_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB59_5
	jmp	.LBB59_4
.LBB59_6:
	mov	rbx, rcx
	lea	r14, [rcx + 40]
	call	xt_arena_reserve
	test	eax, eax
	je	.LBB59_21
# %bb.7:
	cmp	r14, 2048
	mov	qword ptr [rsp + 8], r14        # 8-byte Spill
	ja	.LBB59_22
# %bb.8:
	xor	ecx, ecx
	cmp	r14, 17
	jb	.LBB59_11
# %bb.9:
	xor	ecx, ecx
	mov	eax, 16
	.p2align	4, 0x90
.LBB59_10:                              # =>This Inner Loop Header: Depth=1
	add	rax, rax
	inc	ecx
	cmp	rax, r14
	jb	.LBB59_10
.LBB59_11:
	mov	r13d, 16
	shl	r13, cl
	movsxd	r14, ecx
	lea	rdx, [rip + xt_afree]
	cmp	qword ptr [rdx + 8*r14], 0
	jne	.LBB59_60
# %bb.12:
	mov	qword ptr [rsp + 24], rbp       # 8-byte Spill
	mov	qword ptr [rsp + 32], r12       # 8-byte Spill
	mov	qword ptr [rsp + 40], r15       # 8-byte Spill
	mov	rbp, qword ptr [rip + xt_aruns]
	test	rbp, rbp
	sete	r12b
	je	.LBB59_43
# %bb.13:
	lea	rbx, [rip + xt_aruns]
	xor	r12d, r12d
                                        # implicit-def: $rdi
	.p2align	4, 0x90
.LBB59_14:                              # =>This Inner Loop Header: Depth=1
	mov	r15, qword ptr [rbp + 8]
	test	r15, r15
	je	.LBB59_19
# %bb.15:                               #   in Loop: Header=BB59_14 Depth=1
	cmp	r15, 1
	jne	.LBB59_17
# %bb.16:                               #   in Loop: Header=BB59_14 Depth=1
	mov	rax, qword ptr [rbp]
	jmp	.LBB59_18
	.p2align	4, 0x90
.LBB59_17:                              #   in Loop: Header=BB59_14 Depth=1
	lea	rax, [rbp + 4096]
	lea	rcx, [r15 - 1]
	mov	qword ptr [rbp + 4104], rcx
	mov	rcx, qword ptr [rbp]
	mov	qword ptr [rbp + 4096], rcx
.LBB59_18:                              #   in Loop: Header=BB59_14 Depth=1
	mov	qword ptr [rbx], rax
	mov	edx, 4096
	mov	rdi, rbp
	xor	esi, esi
	call	memset@PLT
	mov	rdi, rbp
.LBB59_19:                              #   in Loop: Header=BB59_14 Depth=1
	test	r15, r15
	jne	.LBB59_44
# %bb.20:                               #   in Loop: Header=BB59_14 Depth=1
	mov	rbx, qword ptr [rbx]
	mov	rbp, qword ptr [rbx]
	test	rbp, rbp
	sete	r12b
	jne	.LBB59_14
	jmp	.LBB59_44
.LBB59_21:
	xor	eax, eax
	jmp	.LBB59_64
.LBB59_22:
	mov	qword ptr [rsp + 24], rbp       # 8-byte Spill
	mov	qword ptr [rsp + 32], r12       # 8-byte Spill
	mov	qword ptr [rsp + 40], r15       # 8-byte Spill
	mov	rsi, rbx
	add	rsi, 4135
	mov	r14, rsi
	shr	r14, 12
	mov	rbp, qword ptr [rip + xt_aruns]
	test	rbp, rbp
	sete	r15b
	mov	qword ptr [rsp + 16], rsi       # 8-byte Spill
	je	.LBB59_33
# %bb.23:
	mov	rbx, rsi
	and	rbx, -4096
	cmp	rbx, 1
	mov	rax, rbx
	adc	rax, 0
	mov	qword ptr [rsp + 48], rax       # 8-byte Spill
	lea	r13, [rip + xt_aruns]
	xor	r15d, r15d
                                        # implicit-def: $rax
	.p2align	4, 0x90
.LBB59_24:                              # =>This Inner Loop Header: Depth=1
	mov	r12, qword ptr [rbp + 8]
	mov	rcx, r12
	sub	rcx, r14
	jb	.LBB59_31
# %bb.25:                               #   in Loop: Header=BB59_24 Depth=1
	jbe	.LBB59_27
# %bb.26:                               #   in Loop: Header=BB59_24 Depth=1
	lea	rax, [rbx + rbp]
	mov	qword ptr [rbp + rbx + 8], rcx
	mov	rcx, qword ptr [rbp]
	mov	qword ptr [rbp + rbx], rcx
	jmp	.LBB59_28
	.p2align	4, 0x90
.LBB59_27:                              #   in Loop: Header=BB59_24 Depth=1
	mov	rax, qword ptr [rbp]
.LBB59_28:                              #   in Loop: Header=BB59_24 Depth=1
	mov	qword ptr [r13], rax
	cmp	rsi, 4096
	jb	.LBB59_30
# %bb.29:                               #   in Loop: Header=BB59_24 Depth=1
	mov	rdi, rbp
	xor	esi, esi
	mov	rdx, qword ptr [rsp + 48]       # 8-byte Reload
	call	memset@PLT
	mov	rsi, qword ptr [rsp + 16]       # 8-byte Reload
.LBB59_30:                              #   in Loop: Header=BB59_24 Depth=1
	mov	rax, rbp
.LBB59_31:                              #   in Loop: Header=BB59_24 Depth=1
	cmp	r12, r14
	jae	.LBB59_34
# %bb.32:                               #   in Loop: Header=BB59_24 Depth=1
	mov	r13, qword ptr [r13]
	mov	rbp, qword ptr [r13]
	test	rbp, rbp
	sete	r15b
	jne	.LBB59_24
	jmp	.LBB59_34
.LBB59_33:
                                        # implicit-def: $rax
.LBB59_34:
	test	r15b, 1
	mov	r15, qword ptr [rsp + 40]       # 8-byte Reload
	mov	r12, qword ptr [rsp + 32]       # 8-byte Reload
	mov	rbp, qword ptr [rsp + 24]       # 8-byte Reload
	je	.LBB59_37
# %bb.35:
	mov	rdi, qword ptr [rip + xt_atop]
	lea	rax, [rdi + r14]
	mov	rcx, qword ptr [rip + xt_aspan]
	shr	rcx, 12
	cmp	rax, rcx
	jbe	.LBB59_41
# %bb.36:
	xor	eax, eax
.LBB59_37:
	test	rax, rax
	je	.LBB59_49
.LBB59_38:
	cmp	rsi, 4096
	jb	.LBB59_50
# %bb.39:
	mov	rcx, rax
	sub	rcx, qword ptr [rip + xt_arena]
	shr	rcx, 12
	lea	edx, [rcx + 1]
	shl	rcx, 2
	add	rcx, qword ptr [rip + xt_amap]
	xor	esi, esi
	.p2align	4, 0x90
.LBB59_40:                              # =>This Inner Loop Header: Depth=1
	mov	dword ptr [rcx + 4*rsi], edx
	inc	rsi
	cmp	r14, rsi
	jne	.LBB59_40
	jmp	.LBB59_50
.LBB59_41:
	shl	rdi, 12
	add	rdi, qword ptr [rip + xt_arena]
	and	rsi, -4096
	mov	edx, 3
	mov	rbx, rdi
	call	_sys_mprotect@PLT
	test	eax, eax
	je	.LBB59_47
# %bb.42:
	xor	eax, eax
	jmp	.LBB59_48
.LBB59_43:
                                        # implicit-def: $rdi
.LBB59_44:
	test	r12b, 1
	mov	r15, qword ptr [rsp + 40]       # 8-byte Reload
	mov	r12, qword ptr [rsp + 32]       # 8-byte Reload
	mov	rbp, qword ptr [rsp + 24]       # 8-byte Reload
	lea	rbx, [rip + xt_afree]
	je	.LBB59_54
# %bb.45:
	mov	rdi, qword ptr [rip + xt_atop]
	lea	rax, [rdi + 1]
	mov	rcx, qword ptr [rip + xt_aspan]
	shr	rcx, 12
	cmp	rax, rcx
	ja	.LBB59_46
# %bb.51:
	shl	rdi, 12
	add	rdi, qword ptr [rip + xt_arena]
	mov	esi, 4096
	mov	edx, 3
	mov	qword ptr [rsp + 16], rdi       # 8-byte Spill
	call	_sys_mprotect@PLT
	test	eax, eax
	je	.LBB59_53
.LBB59_46:
	xor	edi, edi
.LBB59_54:
	test	rdi, rdi
	je	.LBB59_58
.LBB59_55:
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
.LBB59_56:                              # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax + rcx]
	mov	rsi, qword ptr [rbx + 8*r14]
	mov	qword ptr [rax + rcx], rsi
	mov	qword ptr [rbx + 8*r14], rdx
	sub	rcx, r13
	jne	.LBB59_56
# %bb.57:
	xor	ebx, ebx
	jmp	.LBB59_59
.LBB59_47:
	add	qword ptr [rip + xt_atop], r14
	mov	rax, rbx
.LBB59_48:
	mov	rsi, qword ptr [rsp + 16]       # 8-byte Reload
	test	rax, rax
	jne	.LBB59_38
.LBB59_49:
	xor	eax, eax
.LBB59_50:
	mov	r14, qword ptr [rsp + 8]        # 8-byte Reload
	jmp	.LBB59_64
.LBB59_53:
	inc	qword ptr [rip + xt_atop]
	mov	rdi, qword ptr [rsp + 16]       # 8-byte Reload
	test	rdi, rdi
	jne	.LBB59_55
.LBB59_58:
	mov	ebx, 2
.LBB59_59:
	test	rdi, rdi
	lea	rdx, [rip + xt_afree]
	je	.LBB59_62
.LBB59_60:
	mov	rax, qword ptr [rdx + 8*r14]
	mov	rcx, qword ptr [rax]
	mov	qword ptr [rdx + 8*r14], rcx
	xor	ebx, ebx
	cmp	r14d, 59
	ja	.LBB59_63
# %bb.61:
	cmp	r13, 1
	adc	r13, 0
	xor	ebx, ebx
	mov	rdi, rax
	xor	esi, esi
	mov	rdx, r13
	mov	r14, rax
	call	memset@PLT
	mov	rax, r14
	jmp	.LBB59_63
.LBB59_62:
	xor	eax, eax
.LBB59_63:
	mov	r14, qword ptr [rsp + 8]        # 8-byte Reload
	test	bl, 1
	jne	.LBB59_72
.LBB59_64:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB59_66
# %bb.65:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB59_66:
	test	rax, rax
	jne	.LBB59_73
.LBB59_67:
	test	rbp, rbp
	je	.LBB59_70
# %bb.68:
	mov	rax, -1048577
	xor	edx, edx
	div	rbp
	cmp	rax, r12
	jae	.LBB59_70
# %bb.69:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB59_70:
	mov	rdi, r14
	call	_xt_calloc
	test	rax, rax
	jne	.LBB59_73
# %bb.71:
	xor	eax, eax
	jmp	.LBB59_74
.LBB59_72:
                                        # implicit-def: $rax
	test	rax, rax
	je	.LBB59_67
.LBB59_73:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], rbp
	mov	qword ptr [rax + 8], r12
	mov	qword ptr [rax + 16], r15
	mov	qword ptr [rax + 24], 0
	add	rax, 40
.LBB59_74:
	add	rsp, 56
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end59:
	.size	_xtc_alloc_classarray, .Lfunc_end59-_xtc_alloc_classarray
                                        # -- End function
	.globl	_xtc_classarray_block           # -- Begin function _xtc_classarray_block
	.p2align	4, 0x90
	.type	_xtc_classarray_block,@function
_xtc_classarray_block:                  # @_xtc_classarray_block
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB60_1
# %bb.3:
	cmp	rax, rdi
	ja	.LBB60_1
# %bb.4:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB60_1
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB60_1
# %bb.6:
	test	ecx, ecx
	js	.LBB60_7
# %bb.8:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	mov	rdi, rcx
	jmp	.LBB60_2
.LBB60_1:
	xor	edi, edi
.LBB60_2:
	lea	rax, [rdi + 40]
	test	rdi, rdi
	cmove	rax, rdi
	ret
.LBB60_7:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	sub	rdi, rdx
	jmp	.LBB60_2
.Lfunc_end60:
	.size	_xtc_classarray_block, .Lfunc_end60-_xtc_classarray_block
                                        # -- End function
	.globl	_xtc_ca_elem_check              # -- Begin function _xtc_ca_elem_check
	.p2align	4, 0x90
	.type	_xtc_ca_elem_check,@function
_xtc_ca_elem_check:                     # @_xtc_ca_elem_check
# %bb.0:
	test	rdi, rdi
	je	.LBB61_11
# %bb.1:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB61_10
# %bb.2:
	cmp	rax, rdi
	ja	.LBB61_10
# %bb.5:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB61_10
# %bb.6:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB61_10
# %bb.7:
	test	ecx, ecx
	js	.LBB61_12
# %bb.8:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	mov	rdi, rcx
	test	rdi, rdi
	jne	.LBB61_11
.LBB61_13:
	push	rax
	lea	rsi, [rip + _xtc_ca_elem_check.msg]
	mov	edx, 109
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	pop	rax
	jmp	_xt_exit@PLT                    # TAILCALL
.LBB61_10:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB61_13
.LBB61_11:
	ret
.LBB61_12:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	sub	rdi, rdx
	test	rdi, rdi
	jne	.LBB61_11
	jmp	.LBB61_13
.Lfunc_end61:
	.size	_xtc_ca_elem_check, .Lfunc_end61-_xtc_ca_elem_check
                                        # -- End function
	.globl	_xtc_retain_tagged              # -- Begin function _xtc_retain_tagged
	.p2align	4, 0x90
	.type	_xtc_retain_tagged,@function
_xtc_retain_tagged:                     # @_xtc_retain_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB62_9
# %bb.1:
	cmp	rax, rdi
	ja	.LBB62_9
# %bb.4:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB62_9
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB62_9
# %bb.6:
	test	ecx, ecx
	js	.LBB62_12
# %bb.7:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	test	rcx, rcx
	jne	.LBB62_10
.LBB62_13:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB62_14
	.p2align	4, 0x90
.LBB62_16:                              #   in Loop: Header=BB62_14 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB62_18
.LBB62_17:                              #   in Loop: Header=BB62_14 Depth=1
	dec	eax
	je	.LBB62_19
.LBB62_14:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB62_16
# %bb.15:                               #   in Loop: Header=BB62_14 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB62_17
.LBB62_18:
	mov	rdi, rcx
.LBB62_19:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB62_22
# %bb.20:
	add	rdi, -4
	jmp	.LBB62_21
.LBB62_9:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB62_13
.LBB62_10:
	mov	eax, dword ptr [rcx + 36]
	test	eax, eax
	je	.LBB62_22
# %bb.11:
	add	rcx, 36
	mov	rdi, rcx
.LBB62_21:
	lock		inc	dword ptr [rdi]
.LBB62_22:
	ret
.LBB62_12:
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
	jne	.LBB62_10
	jmp	.LBB62_13
.Lfunc_end62:
	.size	_xtc_retain_tagged, .Lfunc_end62-_xtc_retain_tagged
                                        # -- End function
	.globl	_xtc_retain_fwd                 # -- Begin function _xtc_retain_fwd
	.p2align	4, 0x90
	.type	_xtc_retain_fwd,@function
_xtc_retain_fwd:                        # @_xtc_retain_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rcx
	.p2align	4, 0x90
.LBB63_2:                               # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB63_3
# %bb.4:                                #   in Loop: Header=BB63_2 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB63_1
	jmp	.LBB63_6
	.p2align	4, 0x90
.LBB63_3:                               #   in Loop: Header=BB63_2 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB63_6
.LBB63_1:                               #   in Loop: Header=BB63_2 Depth=1
	dec	eax
	jne	.LBB63_2
	jmp	.LBB63_7
.LBB63_6:
	mov	rdi, rcx
.LBB63_7:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB63_9
# %bb.8:
	lock		inc	dword ptr [rdi - 4]
.LBB63_9:
	ret
.Lfunc_end63:
	.size	_xtc_retain_fwd, .Lfunc_end63-_xtc_retain_fwd
                                        # -- End function
	.globl	_xtc_release_tagged             # -- Begin function _xtc_release_tagged
	.p2align	4, 0x90
	.type	_xtc_release_tagged,@function
_xtc_release_tagged:                    # @_xtc_release_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB64_3
# %bb.1:
	cmp	rax, rdi
	ja	.LBB64_3
# %bb.4:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB64_3
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB64_3
# %bb.6:
	test	ecx, ecx
	js	.LBB64_10
# %bb.7:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	jmp	.LBB64_11
.LBB64_3:
	xor	ecx, ecx
.LBB64_11:
	lea	rax, [rcx + 40]
	test	rcx, rcx
	cmove	rax, rcx
	je	.LBB64_15
# %bb.12:
	mov	ecx, dword ptr [rax - 4]
	test	ecx, ecx
	je	.LBB64_24
# %bb.13:
	lea	rcx, [rax - 4]
	lock		dec	dword ptr [rcx]
	jne	.LBB64_24
# %bb.14:
	mov	rdi, rax
	jmp	_xtc_dealloc                    # TAILCALL
.LBB64_15:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB64_16
	.p2align	4, 0x90
.LBB64_18:                              #   in Loop: Header=BB64_16 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB64_20
.LBB64_19:                              #   in Loop: Header=BB64_16 Depth=1
	dec	eax
	je	.LBB64_21
.LBB64_16:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB64_18
# %bb.17:                               #   in Loop: Header=BB64_16 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB64_19
.LBB64_20:
	mov	rdi, rcx
.LBB64_21:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB64_24
# %bb.22:
	lea	rax, [rdi - 4]
	lock		dec	dword ptr [rax]
	jne	.LBB64_24
# %bb.23:
	jmp	_xtc_dealloc                    # TAILCALL
.LBB64_24:
	ret
.LBB64_10:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	mov	rcx, rdi
	sub	rcx, rdx
	jmp	.LBB64_11
.Lfunc_end64:
	.size	_xtc_release_tagged, .Lfunc_end64-_xtc_release_tagged
                                        # -- End function
	.globl	_xtc_release_fwd                # -- Begin function _xtc_release_fwd
	.p2align	4, 0x90
	.type	_xtc_release_fwd,@function
_xtc_release_fwd:                       # @_xtc_release_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rcx
	.p2align	4, 0x90
.LBB65_2:                               # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB65_3
# %bb.4:                                #   in Loop: Header=BB65_2 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB65_1
	jmp	.LBB65_6
	.p2align	4, 0x90
.LBB65_3:                               #   in Loop: Header=BB65_2 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB65_6
.LBB65_1:                               #   in Loop: Header=BB65_2 Depth=1
	dec	eax
	jne	.LBB65_2
	jmp	.LBB65_7
.LBB65_6:
	mov	rdi, rcx
.LBB65_7:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB65_9
# %bb.8:
	lea	rax, [rdi - 4]
	lock		dec	dword ptr [rax]
	je	_xtc_dealloc                    # TAILCALL
.LBB65_9:
	ret
.Lfunc_end65:
	.size	_xtc_release_fwd, .Lfunc_end65-_xtc_release_fwd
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
	jne	.LBB66_10
# %bb.1:
	cmp	eax, 1481920335
	jne	.LBB66_3
# %bb.2:
	mov	rdi, rbx
	call	_xtc_weak_zero_for
.LBB66_3:
	mov	rax, qword ptr [rbx]
	mov	rax, qword ptr [rax + 24]
	test	rax, rax
	je	.LBB66_5
# %bb.4:
	mov	dword ptr [rbx - 4], -2147483648
	mov	rdi, rbx
	call	rax
.LBB66_5:
	mov	rdi, rbx
	call	xt_cf_keep
	test	eax, eax
	jne	.LBB66_102
# %bb.6:
	mov	rax, qword ptr [rbx - 16]
	add	rbx, -16
	cmp	rax, 64
	jae	.LBB66_93
# %bb.7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_32
	.p2align	4, 0x90
.LBB66_8:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB66_9 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB66_32
.LBB66_9:                               #   Parent Loop BB66_8 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB66_9
	jmp	.LBB66_8
.LBB66_10:
	mov	rdi, rbx
	call	_xtc_weak_zero_for
	mov	rcx, qword ptr [rip + xt_btab]
	test	rcx, rcx
	je	.LBB66_14
# %bb.11:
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
	jne	.LBB66_14
# %bb.12:
	cmp	rax, 4095
	mov	esi, 4095
	cmovb	rsi, rax
	movabs	rdi, -7046029254386353131
	not	rsi
	imul	rdx, rdi
	xor	r8d, r8d
	.p2align	4, 0x90
.LBB66_13:                              # =>This Inner Loop Header: Depth=1
	mov	r9, rdx
	shr	r9, 48
	mov	rax, rbx
	lock		cmpxchg	qword ptr [rcx + 8*r9], r8
	add	rdx, rdi
	inc	rsi
	jne	.LBB66_13
.LBB66_14:
	mov	r15, qword ptr [rbx - 24]
	cmp	dword ptr [rbx - 8], 1481920323
	jne	.LBB66_22
# %bb.15:
	test	r15, r15
	je	.LBB66_17
# %bb.16:
	mov	rdi, rbx
	call	r15
.LBB66_17:
	mov	rax, rbx
	shl	rax, 50
	jne	.LBB66_62
# %bb.18:
	mov	rdi, rbx
	call	_xtc_simd_unwatch
	cmp	qword ptr [rip + _xtc_simd_free_hook], 0
	movabs	r14, 2305843009213693950
	je	.LBB66_47
# %bb.19:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_36
	.p2align	4, 0x90
.LBB66_20:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB66_21 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB66_36
.LBB66_21:                              #   Parent Loop BB66_20 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB66_21
	jmp	.LBB66_20
.LBB66_22:
	test	r15, r15
	je	.LBB66_26
# %bb.23:
	mov	r12, qword ptr [rbx - 40]
	mov	r13, qword ptr [rbx - 32]
	mov	dword ptr [rbx - 4], -2147483648
	test	r13, r13
	je	.LBB66_26
# %bb.24:
	mov	r14, rbx
	.p2align	4, 0x90
.LBB66_25:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, r14
	call	r15
	add	r14, r12
	dec	r13
	jne	.LBB66_25
.LBB66_26:
	lea	r14, [rbx - 40]
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB66_71
# %bb.27:
	cmp	rax, r14
	ja	.LBB66_71
# %bb.28:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, r14
	jbe	.LBB66_71
# %bb.29:
	mov	rdx, r14
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB66_71
# %bb.30:
	test	ecx, ecx
	js	.LBB66_72
# %bb.31:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	cmp	rcx, r14
	jne	.LBB66_74
	jmp	.LBB66_78
.LBB66_71:
	xor	ecx, ecx
	cmp	rcx, r14
	je	.LBB66_78
.LBB66_74:
	mov	rax, qword ptr [rbx - 48]
	add	rbx, -48
	cmp	rax, 64
	jae	.LBB66_93
# %bb.75:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_32
	.p2align	4, 0x90
.LBB66_76:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB66_77 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB66_32
.LBB66_77:                              #   Parent Loop BB66_76 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB66_77
	jmp	.LBB66_76
.LBB66_32:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB66_33
# %bb.91:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_93
# %bb.92:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB66_93:
	mov	rdi, rbx
	jmp	.LBB66_94
.LBB66_33:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [rbx], rdi
	mov	qword ptr [rsi + 8*rax], rbx
	jmp	.LBB66_34
.LBB66_36:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB66_39
# %bb.37:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	.p2align	4, 0x90
.LBB66_38:                              # =>This Inner Loop Header: Depth=1
	lea	rsi, [rcx + rax]
	mov	rdi, rsi
	shr	rdi
	and	rsi, r14
	cmp	qword ptr [rdx + 8*rsi], rbx
	lea	rsi, [rdi + 1]
	cmova	rcx, rdi
	cmovbe	rax, rsi
	cmp	rax, rcx
	jb	.LBB66_38
	jmp	.LBB66_40
.LBB66_39:
	xor	eax, eax
.LBB66_40:
	mov	rsi, -1
	test	rax, rax
	je	.LBB66_43
# %bb.41:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	mov	rax, qword ptr [rcx + rax - 8]
	sub	rax, rbx
	jbe	.LBB66_43
# %bb.42:
	mov	rsi, rax
.LBB66_43:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_45
# %bb.44:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB66_45:
	test	rsi, rsi
	jle	.LBB66_47
# %bb.46:
	mov	rdi, rbx
	call	qword ptr [rip + _xtc_simd_free_hook]
.LBB66_47:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_50
	.p2align	4, 0x90
.LBB66_48:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB66_49 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB66_50
.LBB66_49:                              #   Parent Loop BB66_48 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB66_49
	jmp	.LBB66_48
.LBB66_50:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB66_54
# %bb.51:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	mov	rsi, rax
	.p2align	4, 0x90
.LBB66_52:                              # =>This Inner Loop Header: Depth=1
	lea	rdi, [rsi + rcx]
	mov	r8, rdi
	shr	r8
	and	rdi, r14
	cmp	qword ptr [rdx + 8*rdi], rbx
	lea	rdi, [r8 + 1]
	cmova	rsi, r8
	cmovbe	rcx, rdi
	cmp	rcx, rsi
	jb	.LBB66_52
# %bb.53:
	test	rcx, rcx
	jne	.LBB66_55
	jmp	.LBB66_60
.LBB66_54:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB66_60
.LBB66_55:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	rdi, rcx
	shl	rdi, 4
	cmp	qword ptr [rdx + rdi - 16], rbx
	jne	.LBB66_60
# %bb.56:
	cmp	rcx, rax
	jae	.LBB66_59
# %bb.57:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	add	rdx, rdi
	.p2align	4, 0x90
.LBB66_58:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdx]
	movups	xmmword ptr [rdx - 16], xmm0
	movzx	edi, byte ptr [rsi + rcx]
	mov	byte ptr [rsi + rcx - 1], dil
	inc	rcx
	add	rdx, 16
	cmp	rax, rcx
	jne	.LBB66_58
.LBB66_59:
	dec	rax
	mov	qword ptr [rip + xt_simd_n], rax
.LBB66_60:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_62
# %bb.61:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB66_62:
	mov	rdi, qword ptr [rbx - 48]
	test	rdi, rdi
	je	.LBB66_102
# %bb.63:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB66_94
# %bb.64:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_67
	.p2align	4, 0x90
.LBB66_65:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB66_66 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB66_67
.LBB66_66:                              #   Parent Loop BB66_65 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB66_66
	jmp	.LBB66_65
.LBB66_67:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB66_70
# %bb.68:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_94
# %bb.69:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB66_94:
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	jmp	free@PLT                        # TAILCALL
.LBB66_70:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
.LBB66_34:
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_102
# %bb.35:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB66_102
.LBB66_72:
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
	jne	.LBB66_74
.LBB66_78:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_81
	.p2align	4, 0x90
.LBB66_79:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB66_80 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB66_81
.LBB66_80:                              #   Parent Loop BB66_79 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB66_80
	jmp	.LBB66_79
.LBB66_81:
	mov	rdx, r14
	sub	rdx, qword ptr [rip + xt_arena]
	shr	rdx, 12
	mov	rcx, qword ptr [rip + xt_amap]
	mov	eax, dword ptr [rcx + 4*rdx]
	test	eax, eax
	js	.LBB66_95
# %bb.82:
	lea	rdi, [rcx + 4*rdx]
	mov	rcx, qword ptr [rip + xt_atop]
	lea	rsi, [rdx + 1]
	mov	r15d, 1
	cmp	rsi, rcx
	jae	.LBB66_87
# %bb.83:
	sub	rcx, rdx
	.p2align	4, 0x90
.LBB66_84:                              # =>This Inner Loop Header: Depth=1
	cmp	dword ptr [rdi + 4*r15], eax
	jne	.LBB66_87
# %bb.85:                               #   in Loop: Header=BB66_84 Depth=1
	inc	r15
	cmp	rcx, r15
	jne	.LBB66_84
# %bb.86:
	mov	r15, rcx
.LBB66_87:
	test	r15, r15
	je	.LBB66_89
# %bb.88:
	lea	rdx, [4*r15]
	xor	esi, esi
	call	memset@PLT
.LBB66_89:
	mov	qword ptr [rbx - 32], r15
	lea	rax, [rip + xt_aruns]
	jmp	.LBB66_100
.LBB66_95:
	and	eax, 2147483647
	cmp	eax, 17
	jb	.LBB66_98
# %bb.96:
	mov	edx, 16
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB66_97:                              # =>This Inner Loop Header: Depth=1
	add	rdx, rdx
	inc	rcx
	cmp	rdx, rax
	jb	.LBB66_97
	jmp	.LBB66_99
.LBB66_98:
	xor	ecx, ecx
.LBB66_99:
	lea	rax, [rip + xt_afree]
	lea	rax, [rax + 8*rcx]
.LBB66_100:
	mov	rcx, qword ptr [rax]
	mov	qword ptr [r14], rcx
	mov	qword ptr [rax], r14
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB66_102
# %bb.101:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB66_102:
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.Lfunc_end66:
	.size	_xtc_dealloc, .Lfunc_end66-_xtc_dealloc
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
.Lfunc_end67:
	.size	_xtc_retain_tagged_regs, .Lfunc_end67-_xtc_retain_tagged_regs
                                        # -- End function
	.globl	_xtc_weak_zero_for              # -- Begin function _xtc_weak_zero_for
	.p2align	4, 0x90
	.type	_xtc_weak_zero_for,@function
_xtc_weak_zero_for:                     # @_xtc_weak_zero_for
# %bb.0:
	test	rdi, rdi
	je	.LBB68_27
# %bb.1:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB68_4
	.p2align	4, 0x90
.LBB68_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB68_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB68_4
.LBB68_3:                               #   Parent Loop BB68_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB68_3
	jmp	.LBB68_2
.LBB68_4:
	mov	ecx, dword ptr [rdi - 8]
	mov	al, 1
	cmp	ecx, 1481920322
	je	.LBB68_14
# %bb.5:
	cmp	ecx, 1481920335
	jne	.LBB68_19
# %bb.6:
	mov	rcx, qword ptr [rip + xt_wtab_cap]
	test	rcx, rcx
	je	.LBB68_16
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
	jmp	.LBB68_10
	.p2align	4, 0x90
.LBB68_8:                               #   in Loop: Header=BB68_10 Depth=1
	add	r10, r8
	xor	r9d, r9d
	mov	rsi, r10
.LBB68_9:                               #   in Loop: Header=BB68_10 Depth=1
	test	r9b, r9b
	je	.LBB68_17
.LBB68_10:                              # =>This Inner Loop Header: Depth=1
	mov	r10, rdx
	shl	r10, 4
	mov	r9, qword ptr [r8 + r10]
	cmp	r9, rdi
	je	.LBB68_8
# %bb.11:                               #   in Loop: Header=BB68_10 Depth=1
	test	r9, r9
	je	.LBB68_13
# %bb.12:                               #   in Loop: Header=BB68_10 Depth=1
	inc	rdx
	and	rdx, rcx
	mov	r9b, 1
	jmp	.LBB68_9
	.p2align	4, 0x90
.LBB68_13:                              #   in Loop: Header=BB68_10 Depth=1
	xor	esi, esi
	xor	r9d, r9d
	jmp	.LBB68_9
.LBB68_14:
	add	rdi, -16
	test	rdi, rdi
	jne	.LBB68_20
	jmp	.LBB68_25
.LBB68_16:
	xor	esi, esi
.LBB68_17:
	test	rsi, rsi
	je	.LBB68_19
# %bb.18:
	mov	rdi, qword ptr [rsi + 8]
	mov	qword ptr [rsi], 1
	mov	qword ptr [rsi + 8], 0
	dec	qword ptr [rip + xt_wtab_n]
	xor	eax, eax
	test	rdi, rdi
	jne	.LBB68_20
	jmp	.LBB68_25
.LBB68_19:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB68_25
.LBB68_20:
	mov	rcx, qword ptr [rdi]
	test	rcx, rcx
	je	.LBB68_23
# %bb.21:
	xorps	xmm0, xmm0
	.p2align	4, 0x90
.LBB68_22:                              # =>This Inner Loop Header: Depth=1
	mov	rdx, qword ptr [rcx - 8]
	movups	xmmword ptr [rcx - 16], xmm0
	mov	qword ptr [rcx], 0
	mov	rcx, rdx
	test	rdx, rdx
	jne	.LBB68_22
.LBB68_23:
	mov	qword ptr [rdi], 0
	test	al, al
	jne	.LBB68_25
# %bb.24:
	mov	rax, qword ptr [rip + xt_wcell_free]
	mov	qword ptr [rdi], rax
	mov	qword ptr [rip + xt_wcell_free], rdi
.LBB68_25:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB68_27
# %bb.26:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB68_27:
	ret
.Lfunc_end68:
	.size	_xtc_weak_zero_for, .Lfunc_end68-_xtc_weak_zero_for
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function xt_cf_keep
.LCPI69_0:
	.zero	16
	.text
	.globl	xt_cf_keep
	.p2align	4, 0x90
	.type	xt_cf_keep,@function
xt_cf_keep:                             # @xt_cf_keep
# %bb.0:
	xor	ecx, ecx
	cmp	byte ptr [rip + xt_cf_on], 1
	jne	.LBB69_37
# %bb.1:
	push	r15
	push	r14
	push	r12
	push	rbx
	sub	rsp, 72
	mov	rax, qword ptr [rdi - 16]
	cmp	rax, 63
	ja	.LBB69_3
# %bb.2:
	shl	rax, 4
	or	rax, 8
	jmp	.LBB69_4
.LBB69_3:
	lea	rax, [rdi - 16]
	mov	rbx, rdi
	mov	rdi, rax
	call	malloc_usable_size@PLT
	mov	rdi, rbx
	add	rax, -8
.LBB69_4:
	xor	ecx, ecx
	mov	rdx, rax
	sub	rdx, 8
	mov	ebx, 0
	cmovae	rbx, rdx
	mov	rdx, qword ptr [rip + xt_cf_cap]
	shr	rdx, 2
	cmp	rbx, rdx
	ja	.LBB69_36
# %bb.5:
	lea	r15, [rdi - 8]
	cmp	rax, 9
	jb	.LBB69_7
# %bb.6:
	mov	esi, 165
	mov	rdx, rbx
	call	memset@PLT
.LBB69_7:
	mov	dword ptr [r15], 1481920324
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	je	.LBB69_10
# %bb.8:
	mov	r14, rsp
	.p2align	4, 0x90
.LBB69_9:                               # =>This Inner Loop Header: Depth=1
	xorps	xmm0, xmm0
	movaps	xmmword ptr [rsp], xmm0
	mov	rdi, r14
	xor	esi, esi
	call	_sys_nanosleep@PLT
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	jne	.LBB69_9
.LBB69_10:
	mov	eax, dword ptr [rip + xt_cf_at]
	lea	ecx, [rax + 1]
	mov	dword ptr [rip + xt_cf_at], ecx
	movzx	edi, ax
	mov	ecx, edi
	lea	rdx, [rip + xt_cf_blk]
	mov	rcx, qword ptr [rdx + 8*rcx]
	test	rcx, rcx
	je	.LBB69_12
# %bb.11:
	mov	qword ptr [rsp], rcx
	lea	rcx, [rip + xt_cf_len]
	mov	rcx, qword ptr [rcx + 8*rdi]
	sub	qword ptr [rip + xt_cf_held], rcx
	mov	ecx, 1
	jmp	.LBB69_13
.LBB69_12:
	xor	ecx, ecx
.LBB69_13:
	shl	edi, 3
	mov	qword ptr [rdi + rdx], r15
	mov	rsi, qword ptr [rip + xt_cf_rel]
	lea	r8, [rip + xt_cf_where]
	mov	qword ptr [rdi + r8], rsi
	lea	rsi, [rip + xt_cf_len]
	mov	qword ptr [rdi + rsi], rbx
	add	rbx, qword ptr [rip + xt_cf_held]
	mov	qword ptr [rip + xt_cf_held], rbx
	mov	qword ptr [rip + xt_cf_rel], 0
	mov	rdi, qword ptr [rip + xt_cf_cap]
	cmp	rbx, rdi
	jbe	.LBB69_20
# %bb.14:
	mov	r8d, 1
	.p2align	4, 0x90
.LBB69_15:                              # =>This Inner Loop Header: Depth=1
	lea	r9d, [rax + r8]
	movzx	r9d, r9w
	mov	r10, qword ptr [rdx + 8*r9]
	test	r10, r10
	je	.LBB69_17
# %bb.16:                               #   in Loop: Header=BB69_15 Depth=1
	movsxd	r11, ecx
	inc	ecx
	mov	qword ptr [rsp + 8*r11], r10
	shl	r9d, 3
	sub	rbx, qword ptr [r9 + rsi]
	mov	qword ptr [rip + xt_cf_held], rbx
	mov	qword ptr [r9 + rdx], 0
.LBB69_17:                              #   in Loop: Header=BB69_15 Depth=1
	cmp	rbx, rdi
	jbe	.LBB69_20
# %bb.18:                               #   in Loop: Header=BB69_15 Depth=1
	cmp	ecx, 7
	jg	.LBB69_20
# %bb.19:                               #   in Loop: Header=BB69_15 Depth=1
	lea	r9d, [r8 + 1]
	cmp	r8d, 65535
	mov	r8d, r9d
	jb	.LBB69_15
.LBB69_20:
	mov	dword ptr [rip + xt_cf_lk], 0
	test	ecx, ecx
	jle	.LBB69_35
# %bb.21:
	mov	ebx, ecx
	xor	r14d, r14d
	lea	r15, [rip + xt_cache_n]
	lea	r12, [rip + xt_cache]
	jmp	.LBB69_24
	.p2align	4, 0x90
.LBB69_22:                              #   in Loop: Header=BB69_24 Depth=1
	call	free@PLT
.LBB69_23:                              #   in Loop: Header=BB69_24 Depth=1
	inc	r14
	cmp	r14, rbx
	je	.LBB69_35
.LBB69_24:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB69_27 Depth 2
                                        #       Child Loop BB69_28 Depth 3
	mov	rdi, qword ptr [rsp + 8*r14]
	test	rdi, rdi
	je	.LBB69_23
# %bb.25:                               #   in Loop: Header=BB69_24 Depth=1
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB69_22
# %bb.26:                               #   in Loop: Header=BB69_24 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB69_29
	.p2align	4, 0x90
.LBB69_27:                              #   Parent Loop BB69_24 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB69_28 Depth 3
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB69_29
.LBB69_28:                              #   Parent Loop BB69_24 Depth=1
                                        #     Parent Loop BB69_27 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB69_28
	jmp	.LBB69_27
	.p2align	4, 0x90
.LBB69_29:                              #   in Loop: Header=BB69_24 Depth=1
	mov	ecx, dword ptr [r15 + 4*rax]
	cmp	ecx, 64
	jb	.LBB69_33
# %bb.30:                               #   in Loop: Header=BB69_24 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB69_22
# %bb.31:                               #   in Loop: Header=BB69_24 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB69_22
.LBB69_33:                              #   in Loop: Header=BB69_24 Depth=1
	mov	rdx, qword ptr [r12 + 8*rax]
	mov	qword ptr [rdi], rdx
	mov	qword ptr [r12 + 8*rax], rdi
	inc	ecx
	mov	dword ptr [r15 + 4*rax], ecx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB69_23
# %bb.34:                               #   in Loop: Header=BB69_24 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB69_23
.LBB69_35:
	mov	ecx, 1
.LBB69_36:
	add	rsp, 72
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
.LBB69_37:
	mov	eax, ecx
	ret
.Lfunc_end69:
	.size	xt_cf_keep, .Lfunc_end69-xt_cf_keep
                                        # -- End function
	.globl	_xtc_weak_unregister            # -- Begin function _xtc_weak_unregister
	.p2align	4, 0x90
	.type	_xtc_weak_unregister,@function
_xtc_weak_unregister:                   # @_xtc_weak_unregister
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB70_3
	.p2align	4, 0x90
.LBB70_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB70_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB70_3
.LBB70_2:                               #   Parent Loop BB70_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB70_2
	jmp	.LBB70_1
.LBB70_3:
	mov	rax, qword ptr [rdi - 16]
	test	rax, rax
	je	.LBB70_8
# %bb.4:
	lea	rcx, [rdi - 16]
	cmp	qword ptr [rax], rdi
	jne	.LBB70_7
# %bb.5:
	mov	rdx, qword ptr [rdi - 8]
	mov	qword ptr [rax], rdx
	test	rdx, rdx
	je	.LBB70_7
# %bb.6:
	mov	qword ptr [rdx - 16], rax
.LBB70_7:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rcx], xmm0
.LBB70_8:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB70_10
# %bb.9:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB70_10:
	ret
.Lfunc_end70:
	.size	_xtc_weak_unregister, .Lfunc_end70-_xtc_weak_unregister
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
.Lfunc_end71:
	.size	_xtc_fwd_init, .Lfunc_end71-_xtc_fwd_init
                                        # -- End function
	.globl	_xtc_fwd_init_n                 # -- Begin function _xtc_fwd_init_n
	.p2align	4, 0x90
	.type	_xtc_fwd_init_n,@function
_xtc_fwd_init_n:                        # @_xtc_fwd_init_n
# %bb.0:
	test	rsi, rsi
	je	.LBB72_3
# %bb.1:
	mov	eax, edi
	sub	eax, ecx
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB72_2:                               # =>This Inner Loop Header: Depth=1
	lea	r8d, [rax + rcx]
	mov	dword ptr [rdi + rcx - 8], r8d
	mov	dword ptr [rdi + rcx - 4], -1073692672
	add	rcx, rdx
	dec	rsi
	jne	.LBB72_2
.LBB72_3:
	ret
.Lfunc_end72:
	.size	_xtc_fwd_init_n, .Lfunc_end72-_xtc_fwd_init_n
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
	je	.LBB73_4
# %bb.1:
	mov	rcx, qword ptr [rip + xt_arena]
	test	rcx, rcx
	je	.LBB73_5
# %bb.2:
	cmp	rcx, rsi
	ja	.LBB73_5
# %bb.6:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, rcx
	cmp	rax, rsi
	jbe	.LBB73_5
# %bb.7:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB73_5
# %bb.8:
	test	r8d, r8d
	js	.LBB73_12
# %bb.9:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	test	r8, r8
	jne	.LBB73_13
	jmp	.LBB73_37
.LBB73_5:
	xor	r8d, r8d
	test	r8, r8
	je	.LBB73_37
.LBB73_13:
	test	rcx, rcx
	je	.LBB73_16
# %bb.14:
	cmp	rcx, rsi
	ja	.LBB73_16
# %bb.17:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, rcx
	cmp	rax, rsi
	jbe	.LBB73_16
# %bb.18:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB73_16
# %bb.19:
	test	r8d, r8d
	js	.LBB73_23
# %bb.20:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	jmp	.LBB73_24
.LBB73_4:
	xor	esi, esi
	jmp	.LBB73_37
.LBB73_16:
	xor	r8d, r8d
.LBB73_24:
	add	r8, 40
	cmp	r8, rsi
	je	.LBB73_37
# %bb.25:
	test	rcx, rcx
	je	.LBB73_28
# %bb.26:
	cmp	rcx, rsi
	ja	.LBB73_28
# %bb.29:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, rcx
	cmp	rax, rsi
	jbe	.LBB73_28
# %bb.30:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB73_28
# %bb.31:
	test	r8d, r8d
	js	.LBB73_35
# %bb.32:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	jmp	.LBB73_36
.LBB73_28:
	xor	r8d, r8d
.LBB73_36:
	lea	rsi, [r8 + 40]
	test	r8, r8
	cmove	rsi, r8
.LBB73_37:
	cmp	rsi, 65536
	jb	.LBB73_44
# %bb.38:
	cmp	dword ptr [rsi - 4], -1073741824
	jb	.LBB73_44
# %bb.39:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB73_40
	.p2align	4, 0x90
.LBB73_42:                              #   in Loop: Header=BB73_40 Depth=1
	mov	rcx, rsi
	cmp	edx, -1073741825
	jbe	.LBB73_47
.LBB73_43:                              #   in Loop: Header=BB73_40 Depth=1
	dec	eax
	je	.LBB73_44
.LBB73_40:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rsi - 4]
	cmp	edx, -1073741824
	jb	.LBB73_42
# %bb.41:                               #   in Loop: Header=BB73_40 Depth=1
	mov	r8d, dword ptr [rsi - 8]
	sub	rsi, r8
	cmp	edx, -1073741825
	ja	.LBB73_43
.LBB73_47:
	mov	rsi, rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB73_45
	jmp	.LBB73_48
.LBB73_44:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB73_48
	.p2align	4, 0x90
.LBB73_45:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB73_46 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB73_48
.LBB73_46:                              #   Parent Loop BB73_45 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB73_46
	jmp	.LBB73_45
.LBB73_48:
	mov	rax, qword ptr [rdi - 16]
	test	rax, rax
	je	.LBB73_53
# %bb.49:
	lea	rcx, [rdi - 16]
	cmp	qword ptr [rax], rdi
	jne	.LBB73_52
# %bb.50:
	mov	rdx, qword ptr [rdi - 8]
	mov	qword ptr [rax], rdx
	test	rdx, rdx
	je	.LBB73_52
# %bb.51:
	mov	qword ptr [rdx - 16], rax
.LBB73_52:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rcx], xmm0
.LBB73_53:
	test	rsi, rsi
	je	.LBB73_56
# %bb.54:
	mov	eax, dword ptr [rsi - 8]
	cmp	eax, 1481920322
	jne	.LBB73_57
# %bb.55:
	add	rsi, -16
	test	rsi, rsi
	jne	.LBB73_80
	jmp	.LBB73_83
.LBB73_57:
	mov	ecx, eax
	and	ecx, -2
	cmp	ecx, 1481920334
	jne	.LBB73_56
# %bb.58:
	cmp	eax, 1481920335
	jne	.LBB73_68
# %bb.59:
	mov	rax, qword ptr [rip + xt_wtab_cap]
	test	rax, rax
	je	.LBB73_71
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
	jmp	.LBB73_63
	.p2align	4, 0x90
.LBB73_61:                              #   in Loop: Header=BB73_63 Depth=1
	add	r10, r8
	xor	r9d, r9d
	mov	rdx, r10
.LBB73_62:                              #   in Loop: Header=BB73_63 Depth=1
	test	r9b, r9b
	je	.LBB73_69
.LBB73_63:                              # =>This Inner Loop Header: Depth=1
	mov	r10, rcx
	shl	r10, 4
	mov	r9, qword ptr [r8 + r10]
	cmp	r9, rsi
	je	.LBB73_61
# %bb.64:                               #   in Loop: Header=BB73_63 Depth=1
	test	r9, r9
	je	.LBB73_66
# %bb.65:                               #   in Loop: Header=BB73_63 Depth=1
	inc	rcx
	and	rcx, rax
	mov	r9b, 1
	jmp	.LBB73_62
	.p2align	4, 0x90
.LBB73_66:                              #   in Loop: Header=BB73_63 Depth=1
	xor	edx, edx
	xor	r9d, r9d
	jmp	.LBB73_62
.LBB73_56:
	xor	esi, esi
	test	rsi, rsi
	je	.LBB73_83
.LBB73_80:
	mov	rax, qword ptr [rsi]
	mov	qword ptr [rdi - 16], rsi
	mov	qword ptr [rdi - 8], rax
	test	rax, rax
	je	.LBB73_82
# %bb.81:
	lea	rcx, [rdi - 8]
	mov	qword ptr [rax - 16], rcx
.LBB73_82:
	mov	qword ptr [rsi], rdi
.LBB73_83:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB73_85
# %bb.84:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB73_85:
	pop	rbx
	pop	r14
	pop	r15
	ret
.LBB73_68:
	xor	edx, edx
.LBB73_69:
	test	rdx, rdx
	je	.LBB73_72
.LBB73_70:
	mov	rsi, qword ptr [rdx + 8]
	test	rsi, rsi
	jne	.LBB73_80
	jmp	.LBB73_83
.LBB73_71:
	xor	edx, edx
	test	rdx, rdx
	jne	.LBB73_70
.LBB73_72:
	mov	r14, rdi
	cmp	qword ptr [rip + xt_wcell_free], 0
	jne	.LBB73_79
# %bb.73:
	mov	rbx, rsi
	mov	edi, 1
	mov	esi, 4104
	call	calloc@PLT
	test	rax, rax
	je	.LBB73_75
# %bb.74:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB73_76
.LBB73_12:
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
	jne	.LBB73_13
	jmp	.LBB73_37
.LBB73_23:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	mov	r8, rsi
	sub	r8, rdx
	jmp	.LBB73_24
.LBB73_35:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	sub	rsi, rdx
	mov	r8, rsi
	jmp	.LBB73_36
.LBB73_75:
	xor	eax, eax
.LBB73_76:
	lea	rcx, [rax + 8]
	mov	edx, 511
	mov	rsi, rbx
	.p2align	4, 0x90
.LBB73_77:                              # =>This Inner Loop Header: Depth=1
	mov	qword ptr [rcx - 8], rcx
	add	rcx, 8
	dec	rdx
	jne	.LBB73_77
# %bb.78:
	mov	qword ptr [rax + 4088], 0
	mov	qword ptr [rip + xt_wcell_free], rax
.LBB73_79:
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
	jne	.LBB73_80
	jmp	.LBB73_83
.Lfunc_end73:
	.size	_xtc_weak_register, .Lfunc_end73-_xtc_weak_register
                                        # -- End function
	.globl	_xtc_weak_load                  # -- Begin function _xtc_weak_load
	.p2align	4, 0x90
	.type	_xtc_weak_load,@function
_xtc_weak_load:                         # @_xtc_weak_load
# %bb.0:
	mov	rax, qword ptr [rdi]
	ret
.Lfunc_end74:
	.size	_xtc_weak_load, .Lfunc_end74-_xtc_weak_load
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
.Lfunc_end75:
	.size	srandom, .Lfunc_end75-srandom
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
.Lfunc_end76:
	.size	random, .Lfunc_end76-random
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
.Lfunc_end77:
	.size	_xt_srand, .Lfunc_end77-_xt_srand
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
.Lfunc_end78:
	.size	_xt_rand_u32, .Lfunc_end78-_xt_rand_u32
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function _xt_rand_f
.LCPI79_0:
	.long	0x30000000                      # float 4.65661287E-10
.LCPI79_1:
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
	mulss	xmm0, dword ptr [rip + .LCPI79_0]
	movss	xmm1, dword ptr [rip + .LCPI79_1] # xmm1 = [5.0E-1,0.0E+0,0.0E+0,0.0E+0]
	mulss	xmm0, xmm1
	addss	xmm0, xmm1
	ret
.Lfunc_end79:
	.size	_xt_rand_f, .Lfunc_end79-_xt_rand_f
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_rand_d
.LCPI80_0:
	.quad	0x3e00000000000000              # double 4.6566128730773926E-10
.LCPI80_1:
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
	mulsd	xmm0, qword ptr [rip + .LCPI80_0]
	movsd	xmm1, qword ptr [rip + .LCPI80_1] # xmm1 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, xmm1
	ret
.Lfunc_end80:
	.size	_xt_rand_d, .Lfunc_end80-_xt_rand_d
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_reset
.LCPI81_0:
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
	mulsd	xmm1, qword ptr [rip + .LCPI81_0]
	addsd	xmm1, xmm0
	movsd	qword ptr [rip + xt_clk_origin], xmm1
	add	rsp, 24
	ret
.Lfunc_end81:
	.size	_xt_clk_reset, .Lfunc_end81-_xt_clk_reset
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_ticks
.LCPI82_0:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI82_1:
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
	mulsd	xmm1, qword ptr [rip + .LCPI82_0]
	addsd	xmm1, xmm0
	subsd	xmm1, qword ptr [rip + xt_clk_origin]
	mulsd	xmm1, qword ptr [rip + .LCPI82_1]
	cvttsd2si	rax, xmm1
                                        # kill: def $eax killed $eax killed $rax
	add	rsp, 24
	ret
.Lfunc_end82:
	.size	_xt_clk_ticks, .Lfunc_end82-_xt_clk_ticks
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_delay
.LCPI83_0:
	.quad	0x404e000000000000              # double 60
.LCPI83_1:
	.quad	0x41cdcd6500000000              # double 1.0E+9
.LCPI83_2:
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
	divsd	xmm0, qword ptr [rip + .LCPI83_0]
	mulsd	xmm0, qword ptr [rip + .LCPI83_1]
	cvttsd2si	rax, xmm0
	mov	rcx, rax
	sar	rcx, 63
	subsd	xmm0, qword ptr [rip + .LCPI83_2]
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
.Lfunc_end83:
	.size	_xt_clk_delay, .Lfunc_end83-_xt_clk_delay
                                        # -- End function
	.globl	_xtc_bank                       # -- Begin function _xtc_bank
	.p2align	4, 0x90
	.type	_xtc_bank,@function
_xtc_bank:                              # @_xtc_bank
# %bb.0:
	cmp	dil, 1
	jbe	.LBB84_2
# %bb.1:
	xor	eax, eax
	ret
.LBB84_2:
	push	rbx
	movzx	eax, dil
	shl	eax, 11
	lea	rcx, [rip + xt_bank_regions]
	add	rcx, rax
	movzx	eax, sil
	lea	rbx, [rcx + 8*rax]
	cmp	qword ptr [rcx + 8*rax], 0
	jne	.LBB84_7
# %bb.3:
	mov	edi, 1
	mov	esi, 12296
	call	calloc@PLT
	test	rax, rax
	je	.LBB84_4
# %bb.5:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB84_6
.LBB84_4:
	xor	eax, eax
.LBB84_6:
	mov	qword ptr [rbx], rax
.LBB84_7:
	mov	rax, qword ptr [rbx]
	pop	rbx
	ret
.Lfunc_end84:
	.size	_xtc_bank, .Lfunc_end84-_xtc_bank
                                        # -- End function
	.globl	_xt_threads_multi               # -- Begin function _xt_threads_multi
	.p2align	4, 0x90
	.type	_xt_threads_multi,@function
_xt_threads_multi:                      # @_xt_threads_multi
# %bb.0:
	mov	eax, dword ptr [rip + _xt_threads_active]
	ret
.Lfunc_end85:
	.size	_xt_threads_multi, .Lfunc_end85-_xt_threads_multi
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
	je	.LBB86_74
# %bb.1:
	mov	r12, rsi
	mov	r13, rdi
	call	_xt_libc_addr@PLT
	mov	byte ptr [rax + 1], 1
	mov	byte ptr [rax + 3], 1
	mov	dword ptr [rax + 4], 1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_3
# %bb.2:
	call	xt_reap_sweep
.LBB86_3:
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
	jb	.LBB86_75
# %bb.4:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_7
	.p2align	4, 0x90
.LBB86_5:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_6 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB86_7
.LBB86_6:                               #   Parent Loop BB86_5 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB86_6
	jmp	.LBB86_5
.LBB86_7:
	mov	rax, qword ptr [rip + xt_cache+16]
	test	rax, rax
	je	.LBB86_10
# %bb.8:
	mov	rcx, qword ptr [rax]
	dec	dword ptr [rip + xt_cache_n+8]
	mov	qword ptr [rip + xt_cache+16], rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_13
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB86_13
.LBB86_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_12
# %bb.11:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB86_12:
	mov	edi, 48
	call	malloc@PLT
	test	rax, rax
	je	.LBB86_52
.LBB86_13:
	mov	qword ptr [rax], 2
	lea	rbx, [rax + 8]
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 8], xmm0
	movups	xmmword ptr [rax + 24], xmm0
	mov	qword ptr [rax + 40], 0
	test	rbx, rbx
	je	.LBB86_74
.LBB86_14:
	mov	qword ptr [rbx + 8], r14
	mov	qword ptr [rbx + 16], 1048576
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_17
	.p2align	4, 0x90
.LBB86_15:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_16 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB86_17
.LBB86_16:                              #   Parent Loop BB86_15 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB86_16
	jmp	.LBB86_15
.LBB86_17:
	mov	r15, qword ptr [rip + xt_cache+8]
	test	r15, r15
	je	.LBB86_20
# %bb.18:
	mov	rax, qword ptr [r15]
	dec	dword ptr [rip + xt_cache_n+4]
	mov	qword ptr [rip + xt_cache+8], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_23
# %bb.19:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB86_23
.LBB86_20:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_22
# %bb.21:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB86_22:
	mov	edi, 32
	call	malloc@PLT
	mov	r15, rax
	test	rax, rax
	je	.LBB86_53
.LBB86_23:
	mov	qword ptr [r15], 1
	xorps	xmm0, xmm0
	movups	xmmword ptr [r15 + 8], xmm0
	add	r15, 8
	test	r15, r15
	je	.LBB86_74
.LBB86_24:
	mov	qword ptr [r15], r13
	mov	qword ptr [r15 + 8], r12
	mov	edi, 1
	mov	esi, 1792
	call	calloc@PLT
	test	rax, rax
	je	.LBB86_35
# %bb.25:
	mov	r13, rax
	mov	qword ptr [rax], 64
	add	r13, 8
	test	r13, r13
	je	.LBB86_36
.LBB86_26:
	lea	r12, [r13 + 256]
	call	_xt_tls_hdr_addr@PLT
	mov	rcx, qword ptr [rax]
	test	rcx, rcx
	je	.LBB86_29
# %bb.27:
	mov	rdx, r12
	sub	rdx, rcx
	xor	esi, esi
	.p2align	4, 0x90
.LBB86_28:                              # =>This Inner Loop Header: Depth=1
	movzx	edi, byte ptr [rax + rsi + 8]
	mov	byte ptr [rdx + rsi], dil
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB86_28
.LBB86_29:
	lea	rbp, [r13 + 760]
	call	_xt_libc_addr@PLT
	add	rax, 56
	mov	qword ptr [r13 + 424], rax
	mov	qword ptr [r13 + 384], rbp
	test	r12, r12
	je	.LBB86_37
.LBB86_30:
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
	jns	.LBB86_75
# %bb.31:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB86_57
# %bb.32:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_54
.LBB86_33:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_34 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB86_54
.LBB86_34:                              #   Parent Loop BB86_33 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB86_34
	jmp	.LBB86_33
.LBB86_35:
	xor	r13d, r13d
	test	r13, r13
	jne	.LBB86_26
.LBB86_36:
	xor	r12d, r12d
	test	r12, r12
	jne	.LBB86_30
.LBB86_37:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB86_44
# %bb.38:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB86_40
	jmp	.LBB86_41
	.p2align	4, 0x90
.LBB86_39:                              #   Parent Loop BB86_40 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB86_39
.LBB86_40:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_39 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB86_39
.LBB86_41:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB86_76
# %bb.42:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_44
# %bb.43:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB86_44:
	mov	rdi, r15
	call	free@PLT
.LBB86_45:
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB86_73
# %bb.46:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB86_48
	jmp	.LBB86_49
	.p2align	4, 0x90
.LBB86_47:                              #   Parent Loop BB86_48 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB86_47
.LBB86_48:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_47 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB86_47
	jmp	.LBB86_49
.LBB86_52:
	xor	ebx, ebx
	test	rbx, rbx
	jne	.LBB86_14
	jmp	.LBB86_74
.LBB86_53:
	xor	r15d, r15d
	test	r15, r15
	jne	.LBB86_24
	jmp	.LBB86_74
.LBB86_54:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB86_78
# %bb.55:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_57
# %bb.56:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB86_57:
	mov	rdi, r15
	call	free@PLT
.LBB86_58:
	mov	rax, qword ptr [r12 - 264]
	add	r12, -264
	cmp	rax, 64
	jae	.LBB86_65
# %bb.59:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_62
.LBB86_60:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_61 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB86_62
.LBB86_61:                              #   Parent Loop BB86_60 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB86_61
	jmp	.LBB86_60
.LBB86_62:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB86_80
# %bb.63:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_65
# %bb.64:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB86_65:
	mov	rdi, r12
	call	free@PLT
.LBB86_66:
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB86_73
# %bb.67:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_49
.LBB86_68:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_69 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB86_49
.LBB86_69:                              #   Parent Loop BB86_68 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB86_69
	jmp	.LBB86_68
.LBB86_49:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB86_50
# %bb.71:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_73
# %bb.72:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB86_73:
	mov	rdi, rbx
	call	free@PLT
.LBB86_74:
	xor	ebx, ebx
.LBB86_75:
	mov	rax, rbx
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.LBB86_50:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [rbx], rdi
	mov	qword ptr [rsi + 8*rax], rbx
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_74
# %bb.51:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB86_74
.LBB86_76:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r15], rdi
	mov	qword ptr [rsi + 8*rax], r15
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_45
# %bb.77:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB86_45
.LBB86_78:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r15], rdi
	mov	qword ptr [rsi + 8*rax], r15
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_58
# %bb.79:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB86_58
.LBB86_80:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r12], rdi
	mov	qword ptr [rsi + 8*rax], r12
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_66
# %bb.81:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB86_66
.Lfunc_end86:
	.size	_xt_thread_create, .Lfunc_end86-_xt_thread_create
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_reap_sweep
	.type	xt_reap_sweep,@function
xt_reap_sweep:                          # @xt_reap_sweep
# %bb.0:
	.p2align	4, 0x90
.LBB87_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB87_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_reap_spin], eax
	test	eax, eax
	je	.LBB87_3
.LBB87_2:                               #   Parent Loop BB87_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_reap_spin]
	test	eax, eax
	jne	.LBB87_2
	jmp	.LBB87_1
.LBB87_3:
	push	r15
	push	r14
	push	r12
	push	rbx
	push	rax
	mov	rbx, qword ptr [rip + xt_reap_head]
	test	rbx, rbx
	je	.LBB87_32
# %bb.4:
	lea	r12, [rip + xt_reap_head]
	lea	r14, [rip + xt_cache_n]
	lea	r15, [rip + xt_cache]
	jmp	.LBB87_7
	.p2align	4, 0x90
.LBB87_5:                               #   in Loop: Header=BB87_7 Depth=1
	add	rbx, 24
	mov	r12, rbx
.LBB87_6:                               #   in Loop: Header=BB87_7 Depth=1
	mov	rbx, qword ptr [r12]
	test	rbx, rbx
	je	.LBB87_32
.LBB87_7:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB87_14 Depth 2
                                        #       Child Loop BB87_15 Depth 3
                                        #     Child Loop BB87_24 Depth 2
                                        #       Child Loop BB87_25 Depth 3
	mov	eax, dword ptr [rbx]
	test	eax, eax
	jne	.LBB87_5
# %bb.8:                                #   in Loop: Header=BB87_7 Depth=1
	mov	rax, qword ptr [rbx + 24]
	mov	qword ptr [r12], rax
	mov	rdi, qword ptr [rbx + 8]
	test	rdi, rdi
	je	.LBB87_10
# %bb.9:                                #   in Loop: Header=BB87_7 Depth=1
	mov	rsi, qword ptr [rbx + 16]
	call	_sys_munmap@PLT
.LBB87_10:                              #   in Loop: Header=BB87_7 Depth=1
	mov	rdi, qword ptr [rbx + 32]
	test	rdi, rdi
	je	.LBB87_22
# %bb.11:                               #   in Loop: Header=BB87_7 Depth=1
	mov	rax, qword ptr [rdi - 264]
	add	rdi, -264
	cmp	rax, 64
	jae	.LBB87_12
# %bb.13:                               #   in Loop: Header=BB87_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_16
	.p2align	4, 0x90
.LBB87_14:                              #   Parent Loop BB87_7 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB87_15 Depth 3
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB87_16
.LBB87_15:                              #   Parent Loop BB87_7 Depth=1
                                        #     Parent Loop BB87_14 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB87_15
	jmp	.LBB87_14
.LBB87_16:                              #   in Loop: Header=BB87_7 Depth=1
	mov	ecx, dword ptr [r14 + 4*rax]
	cmp	ecx, 64
	jb	.LBB87_20
# %bb.17:                               #   in Loop: Header=BB87_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_12
# %bb.18:                               #   in Loop: Header=BB87_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB87_12:                              #   in Loop: Header=BB87_7 Depth=1
	call	free@PLT
.LBB87_22:                              #   in Loop: Header=BB87_7 Depth=1
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB87_29
# %bb.23:                               #   in Loop: Header=BB87_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_26
	.p2align	4, 0x90
.LBB87_24:                              #   Parent Loop BB87_7 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB87_25 Depth 3
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB87_26
.LBB87_25:                              #   Parent Loop BB87_7 Depth=1
                                        #     Parent Loop BB87_24 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB87_25
	jmp	.LBB87_24
.LBB87_26:                              #   in Loop: Header=BB87_7 Depth=1
	mov	ecx, dword ptr [r14 + 4*rax]
	cmp	ecx, 64
	jb	.LBB87_30
# %bb.27:                               #   in Loop: Header=BB87_7 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_29
# %bb.28:                               #   in Loop: Header=BB87_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB87_29:                              #   in Loop: Header=BB87_7 Depth=1
	mov	rdi, rbx
	call	free@PLT
	jmp	.LBB87_6
.LBB87_30:                              #   in Loop: Header=BB87_7 Depth=1
	mov	rdx, qword ptr [r15 + 8*rax]
	mov	qword ptr [rbx], rdx
	mov	qword ptr [r15 + 8*rax], rbx
	inc	ecx
	mov	dword ptr [r14 + 4*rax], ecx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_6
# %bb.31:                               #   in Loop: Header=BB87_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB87_6
.LBB87_20:                              #   in Loop: Header=BB87_7 Depth=1
	mov	rdx, qword ptr [r15 + 8*rax]
	mov	qword ptr [rdi], rdx
	mov	qword ptr [r15 + 8*rax], rdi
	inc	ecx
	mov	dword ptr [r14 + 4*rax], ecx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_22
# %bb.21:                               #   in Loop: Header=BB87_7 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB87_22
.LBB87_32:
	mov	dword ptr [rip + xt_reap_spin], 0
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
	ret
.Lfunc_end87:
	.size	xt_reap_sweep, .Lfunc_end87-xt_reap_sweep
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
	jb	.LBB88_2
# %bb.1:
	mov	r14, r9
	jmp	.LBB88_8
.LBB88_2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB88_5
	.p2align	4, 0x90
.LBB88_3:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB88_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB88_5
.LBB88_4:                               #   Parent Loop BB88_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB88_4
	jmp	.LBB88_3
.LBB88_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB88_9
# %bb.6:
	mov	r14, r9
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB88_8
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB88_8:
	call	free@PLT
	mov	r9, r14
.LBB88_11:
	test	r9, r9
	je	.LBB88_12
# %bb.13:
	mov	rdi, rbx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	r9                              # TAILCALL
.LBB88_12:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.LBB88_9:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB88_11
# %bb.10:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB88_11
.Lfunc_end88:
	.size	xt_thread_entry, .Lfunc_end88-xt_thread_entry
                                        # -- End function
	.globl	_xt_thread_join                 # -- Begin function _xt_thread_join
	.p2align	4, 0x90
	.type	_xt_thread_join,@function
_xt_thread_join:                        # @_xt_thread_join
# %bb.0:
	test	rdi, rdi
	je	.LBB89_9
# %bb.1:
	push	rbx
	mov	rbx, rdi
	.p2align	4, 0x90
.LBB89_2:                               # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rbx]
	test	eax, eax
	je	.LBB89_4
# %bb.3:                                #   in Loop: Header=BB89_2 Depth=1
	movsxd	rdx, eax
	mov	rdi, rbx
	xor	esi, esi
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	jmp	.LBB89_2
.LBB89_4:
	mov	rdi, qword ptr [rbx + 8]
	test	rdi, rdi
	je	.LBB89_6
# %bb.5:
	mov	rsi, qword ptr [rbx + 16]
	call	_sys_munmap@PLT
.LBB89_6:
	mov	rdi, qword ptr [rbx + 32]
	test	rdi, rdi
	je	.LBB89_19
# %bb.7:
	mov	rax, qword ptr [rdi - 264]
	add	rdi, -264
	cmp	rax, 64
	jae	.LBB89_8
# %bb.10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB89_13
	.p2align	4, 0x90
.LBB89_11:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB89_12 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB89_13
.LBB89_12:                              #   Parent Loop BB89_11 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB89_12
	jmp	.LBB89_11
.LBB89_9:
	mov	eax, -1
	ret
.LBB89_13:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB89_17
# %bb.14:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB89_8
# %bb.15:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB89_8:
	call	free@PLT
.LBB89_19:
	mov	rax, qword ptr [rbx - 8]
	add	rbx, -8
	cmp	rax, 64
	jae	.LBB89_26
# %bb.20:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB89_23
	.p2align	4, 0x90
.LBB89_21:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB89_22 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB89_23
.LBB89_22:                              #   Parent Loop BB89_21 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB89_22
	jmp	.LBB89_21
.LBB89_23:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB89_27
# %bb.24:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB89_26
# %bb.25:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB89_26:
	mov	rdi, rbx
	call	free@PLT
	xor	eax, eax
	pop	rbx
	ret
.LBB89_27:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [rbx], rdi
	mov	qword ptr [rsi + 8*rax], rbx
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	xor	eax, eax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB89_29
# %bb.28:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB89_29:
	pop	rbx
	ret
.LBB89_17:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB89_19
# %bb.18:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB89_19
.Lfunc_end89:
	.size	_xt_thread_join, .Lfunc_end89-_xt_thread_join
                                        # -- End function
	.globl	_xt_thread_detach               # -- Begin function _xt_thread_detach
	.p2align	4, 0x90
	.type	_xt_thread_detach,@function
_xt_thread_detach:                      # @_xt_thread_detach
# %bb.0:
	test	rdi, rdi
	je	.LBB90_25
# %bb.1:
	mov	eax, dword ptr [rdi]
	test	eax, eax
	je	.LBB90_2
	.p2align	4, 0x90
.LBB90_26:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB90_27 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_reap_spin], eax
	test	eax, eax
	je	.LBB90_28
.LBB90_27:                              #   Parent Loop BB90_26 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_reap_spin]
	test	eax, eax
	jne	.LBB90_27
	jmp	.LBB90_26
.LBB90_28:
	mov	rax, qword ptr [rip + xt_reap_head]
	mov	qword ptr [rdi + 24], rax
	mov	qword ptr [rip + xt_reap_head], rdi
	mov	dword ptr [rip + xt_reap_spin], 0
	jmp	xt_reap_sweep                   # TAILCALL
.LBB90_2:
	push	rbx
	mov	rax, qword ptr [rdi + 8]
	test	rax, rax
	je	.LBB90_4
# %bb.3:
	mov	rsi, qword ptr [rdi + 16]
	mov	rbx, rdi
	mov	rdi, rax
	call	_sys_munmap@PLT
	mov	rdi, rbx
.LBB90_4:
	mov	rax, qword ptr [rdi + 32]
	test	rax, rax
	je	.LBB90_16
# %bb.5:
	mov	rcx, qword ptr [rax - 264]
	add	rax, -264
	cmp	rcx, 64
	jb	.LBB90_7
# %bb.6:
	mov	rbx, rdi
	jmp	.LBB90_13
.LBB90_7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_10
	.p2align	4, 0x90
.LBB90_8:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB90_9 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB90_10
.LBB90_9:                               #   Parent Loop BB90_8 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB90_9
	jmp	.LBB90_8
.LBB90_10:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rcx]
	cmp	esi, 64
	jb	.LBB90_14
# %bb.11:
	mov	rbx, rdi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_13
# %bb.12:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB90_13:
	mov	rdi, rax
	call	free@PLT
	mov	rdi, rbx
.LBB90_16:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	pop	rbx
	jae	free@PLT                        # TAILCALL
# %bb.17:
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB90_18
	jmp	.LBB90_20
	.p2align	4, 0x90
.LBB90_19:                              #   Parent Loop BB90_18 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB90_19
.LBB90_18:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB90_19 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB90_19
.LBB90_20:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB90_23
# %bb.21:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.22:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB90_23:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_25
# %bb.24:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB90_25:
	ret
.LBB90_14:
	lea	r8, [rip + xt_cache]
	mov	r9, qword ptr [r8 + 8*rcx]
	mov	qword ptr [rax], r9
	mov	qword ptr [r8 + 8*rcx], rax
	inc	esi
	mov	dword ptr [rdx + 4*rcx], esi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB90_16
# %bb.15:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB90_16
.Lfunc_end90:
	.size	_xt_thread_detach, .Lfunc_end90-_xt_thread_detach
                                        # -- End function
	.globl	_xt_thread_yield                # -- Begin function _xt_thread_yield
	.p2align	4, 0x90
	.type	_xt_thread_yield,@function
_xt_thread_yield:                       # @_xt_thread_yield
# %bb.0:
	jmp	_sys_sched_yield@PLT            # TAILCALL
.Lfunc_end91:
	.size	_xt_thread_yield, .Lfunc_end91-_xt_thread_yield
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
.Lfunc_end92:
	.size	_xt_thread_sleep_ms, .Lfunc_end92-_xt_thread_sleep_ms
                                        # -- End function
	.globl	_xt_thread_self_id              # -- Begin function _xt_thread_self_id
	.p2align	4, 0x90
	.type	_xt_thread_self_id,@function
_xt_thread_self_id:                     # @_xt_thread_self_id
# %bb.0:
	jmp	_sys_gettid@PLT                 # TAILCALL
.Lfunc_end93:
	.size	_xt_thread_self_id, .Lfunc_end93-_xt_thread_self_id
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
	jle	.LBB94_1
# %bb.2:
	mov	rdx, rax
	shr	rdx, 3
	cmp	rdx, 16
	mov	ecx, 16
	cmovb	rcx, rdx
	cmp	rax, 8
	jb	.LBB94_7
# %bb.3:
	xor	eax, eax
	xor	ebx, ebx
	.p2align	4, 0x90
.LBB94_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB94_5 Depth 2
	mov	rdx, qword ptr [rsp + 8*rax]
	xor	esi, esi
	.p2align	4, 0x90
.LBB94_5:                               #   Parent Loop BB94_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	bt	rdx, rsi
	adc	ebx, 0
	inc	rsi
	cmp	rsi, 64
	jne	.LBB94_5
# %bb.6:                                #   in Loop: Header=BB94_4 Depth=1
	inc	rax
	cmp	rax, rcx
	jne	.LBB94_4
.LBB94_7:
	cmp	ebx, 2
	mov	eax, 1
	cmovge	eax, ebx
	jmp	.LBB94_8
.LBB94_1:
	mov	eax, 1
.LBB94_8:
	add	rsp, 128
	pop	rbx
	ret
.Lfunc_end94:
	.size	_xt_thread_cpu_count, .Lfunc_end94-_xt_thread_cpu_count
                                        # -- End function
	.globl	_xt_mutex_new                   # -- Begin function _xt_mutex_new
	.p2align	4, 0x90
	.type	_xt_mutex_new,@function
_xt_mutex_new:                          # @_xt_mutex_new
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
	.size	_xt_mutex_new, .Lfunc_end95-_xt_mutex_new
                                        # -- End function
	.globl	_xt_mutex_free                  # -- Begin function _xt_mutex_free
	.p2align	4, 0x90
	.type	_xt_mutex_free,@function
_xt_mutex_free:                         # @_xt_mutex_free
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
	.size	_xt_mutex_free, .Lfunc_end96-_xt_mutex_free
                                        # -- End function
	.globl	_xt_mutex_lock                  # -- Begin function _xt_mutex_lock
	.p2align	4, 0x90
	.type	_xt_mutex_lock,@function
_xt_mutex_lock:                         # @_xt_mutex_lock
# %bb.0:
	test	rdi, rdi
	je	.LBB97_6
# %bb.1:
	push	rbx
	mov	rbx, rdi
	mov	ecx, 1
	xor	eax, eax
	lock		cmpxchg	dword ptr [rdi], ecx
	je	.LBB97_5
# %bb.2:
	cmp	eax, 2
	jne	.LBB97_4
.LBB97_3:
	mov	edx, 2
	mov	rdi, rbx
	xor	esi, esi
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
.LBB97_4:
	mov	eax, 2
	xchg	dword ptr [rbx], eax
	test	eax, eax
	jne	.LBB97_3
.LBB97_5:
	pop	rbx
.LBB97_6:
	ret
.Lfunc_end97:
	.size	_xt_mutex_lock, .Lfunc_end97-_xt_mutex_lock
                                        # -- End function
	.globl	_xt_mutex_unlock                # -- Begin function _xt_mutex_unlock
	.p2align	4, 0x90
	.type	_xt_mutex_unlock,@function
_xt_mutex_unlock:                       # @_xt_mutex_unlock
# %bb.0:
	test	rdi, rdi
	je	.LBB98_2
# %bb.1:
	lock		dec	dword ptr [rdi]
	jne	.LBB98_3
.LBB98_2:
	ret
.LBB98_3:
	mov	dword ptr [rdi], 0
	mov	esi, 1
	mov	edx, 1
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.Lfunc_end98:
	.size	_xt_mutex_unlock, .Lfunc_end98-_xt_mutex_unlock
                                        # -- End function
	.globl	_xt_mutex_trylock               # -- Begin function _xt_mutex_trylock
	.p2align	4, 0x90
	.type	_xt_mutex_trylock,@function
_xt_mutex_trylock:                      # @_xt_mutex_trylock
# %bb.0:
	test	rdi, rdi
	je	.LBB99_1
# %bb.2:
	mov	ecx, 1
	xor	eax, eax
	lock		cmpxchg	dword ptr [rdi], ecx
	mov	eax, 0
	sete	al
	ret
.LBB99_1:
	xor	eax, eax
	ret
.Lfunc_end99:
	.size	_xt_mutex_trylock, .Lfunc_end99-_xt_mutex_trylock
                                        # -- End function
	.globl	_xt_cond_new                    # -- Begin function _xt_cond_new
	.p2align	4, 0x90
	.type	_xt_cond_new,@function
_xt_cond_new:                           # @_xt_cond_new
# %bb.0:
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
	push	rax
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
	pop	rcx
	ret
.LBB100_10:
	xor	eax, eax
	pop	rcx
	ret
.Lfunc_end100:
	.size	_xt_cond_new, .Lfunc_end100-_xt_cond_new
                                        # -- End function
	.globl	_xt_cond_free                   # -- Begin function _xt_cond_free
	.p2align	4, 0x90
	.type	_xt_cond_free,@function
_xt_cond_free:                          # @_xt_cond_free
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
	.size	_xt_cond_free, .Lfunc_end101-_xt_cond_free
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
	jne	.LBB102_8
# %bb.1:
	push	r15
	push	r14
	push	rbx
	mov	rbx, rsi
	mov	eax, dword ptr [rdi]
	movsxd	r14, eax
	lock		dec	dword ptr [rsi]
	je	.LBB102_3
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
.LBB102_3:
	xor	esi, esi
	mov	rdx, r14
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	mov	ecx, 1
	xor	eax, eax
	lock		cmpxchg	dword ptr [rbx], ecx
	je	.LBB102_7
# %bb.4:
	cmp	eax, 2
	jne	.LBB102_6
.LBB102_5:
	mov	edx, 2
	mov	rdi, rbx
	xor	esi, esi
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
.LBB102_6:
	mov	eax, 2
	xchg	dword ptr [rbx], eax
	test	eax, eax
	jne	.LBB102_5
.LBB102_7:
	pop	rbx
	pop	r14
	pop	r15
.LBB102_8:
	ret
.Lfunc_end102:
	.size	_xt_cond_wait, .Lfunc_end102-_xt_cond_wait
                                        # -- End function
	.globl	_xt_cond_signal                 # -- Begin function _xt_cond_signal
	.p2align	4, 0x90
	.type	_xt_cond_signal,@function
_xt_cond_signal:                        # @_xt_cond_signal
# %bb.0:
	test	rdi, rdi
	je	.LBB103_1
# %bb.2:
	lock		inc	dword ptr [rdi]
	mov	esi, 1
	mov	edx, 1
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.LBB103_1:
	ret
.Lfunc_end103:
	.size	_xt_cond_signal, .Lfunc_end103-_xt_cond_signal
                                        # -- End function
	.globl	_xt_cond_broadcast              # -- Begin function _xt_cond_broadcast
	.p2align	4, 0x90
	.type	_xt_cond_broadcast,@function
_xt_cond_broadcast:                     # @_xt_cond_broadcast
# %bb.0:
	test	rdi, rdi
	je	.LBB104_1
# %bb.2:
	lock		inc	dword ptr [rdi]
	mov	esi, 1
	mov	edx, 2147483647
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.LBB104_1:
	ret
.Lfunc_end104:
	.size	_xt_cond_broadcast, .Lfunc_end104-_xt_cond_broadcast
                                        # -- End function
	.globl	_xt_sem_new                     # -- Begin function _xt_sem_new
	.p2align	4, 0x90
	.type	_xt_sem_new,@function
_xt_sem_new:                            # @_xt_sem_new
# %bb.0:
	push	rbx
	mov	ebx, edi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB105_3
	.p2align	4, 0x90
.LBB105_1:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB105_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB105_3
.LBB105_2:                              #   Parent Loop BB105_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB105_2
	jmp	.LBB105_1
.LBB105_3:
	mov	rax, qword ptr [rip + xt_cache]
	test	rax, rax
	je	.LBB105_7
# %bb.4:
	mov	rcx, qword ptr [rax]
	dec	dword ptr [rip + xt_cache_n]
	mov	qword ptr [rip + xt_cache], rcx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB105_6
# %bb.5:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB105_6
.LBB105_7:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB105_9
# %bb.8:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB105_9:
	mov	edi, 16
	call	malloc@PLT
	test	rax, rax
	je	.LBB105_10
.LBB105_6:
	mov	qword ptr [rax], 0
	mov	dword ptr [rax + 8], 0
	add	rax, 8
	test	rax, rax
	je	.LBB105_13
.LBB105_12:
	xor	ecx, ecx
	test	ebx, ebx
	cmovg	ecx, ebx
	mov	dword ptr [rax], ecx
.LBB105_13:
	pop	rbx
	ret
.LBB105_10:
	xor	eax, eax
	test	rax, rax
	jne	.LBB105_12
	jmp	.LBB105_13
.Lfunc_end105:
	.size	_xt_sem_new, .Lfunc_end105-_xt_sem_new
                                        # -- End function
	.globl	_xt_sem_free                    # -- Begin function _xt_sem_free
	.p2align	4, 0x90
	.type	_xt_sem_free,@function
_xt_sem_free:                           # @_xt_sem_free
# %bb.0:
	test	rdi, rdi
	je	.LBB106_10
# %bb.1:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	free@PLT                        # TAILCALL
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB106_5
	.p2align	4, 0x90
.LBB106_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB106_4 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB106_5
.LBB106_4:                              #   Parent Loop BB106_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB106_4
	jmp	.LBB106_3
.LBB106_5:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB106_8
# %bb.6:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	free@PLT                        # TAILCALL
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB106_8:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB106_10
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB106_10:
	ret
.Lfunc_end106:
	.size	_xt_sem_free, .Lfunc_end106-_xt_sem_free
                                        # -- End function
	.globl	_xt_sem_wait                    # -- Begin function _xt_sem_wait
	.p2align	4, 0x90
	.type	_xt_sem_wait,@function
_xt_sem_wait:                           # @_xt_sem_wait
# %bb.0:
	test	rdi, rdi
	je	.LBB107_8
# %bb.1:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	.p2align	4, 0x90
.LBB107_2:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rbx]
	test	eax, eax
	jle	.LBB107_4
# %bb.3:                                #   in Loop: Header=BB107_2 Depth=1
	lea	ecx, [rax - 1]
	xor	edx, edx
                                        # kill: def $eax killed $eax killed $rax
	lock		cmpxchg	dword ptr [rbx], ecx
	setne	dl
	lea	r14d, [2*rdx + 1]
	test	r14d, r14d
	jne	.LBB107_6
	jmp	.LBB107_2
	.p2align	4, 0x90
.LBB107_4:                              #   in Loop: Header=BB107_2 Depth=1
	xor	r14d, r14d
	mov	rdi, rbx
	xor	esi, esi
	xor	edx, edx
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	call	_sys_futex@PLT
	test	r14d, r14d
	je	.LBB107_2
.LBB107_6:                              #   in Loop: Header=BB107_2 Depth=1
	cmp	r14d, 3
	je	.LBB107_2
# %bb.7:
	add	rsp, 8
	pop	rbx
	pop	r14
.LBB107_8:
	ret
.Lfunc_end107:
	.size	_xt_sem_wait, .Lfunc_end107-_xt_sem_wait
                                        # -- End function
	.globl	_xt_sem_trywait                 # -- Begin function _xt_sem_trywait
	.p2align	4, 0x90
	.type	_xt_sem_trywait,@function
_xt_sem_trywait:                        # @_xt_sem_trywait
# %bb.0:
	test	rdi, rdi
	je	.LBB108_1
# %bb.2:
	mov	edx, 1
                                        # implicit-def: $ecx
	jmp	.LBB108_3
	.p2align	4, 0x90
.LBB108_5:                              #   in Loop: Header=BB108_3 Depth=1
	lea	esi, [rax - 1]
                                        # kill: def $eax killed $eax killed $rax
	lock		cmpxchg	dword ptr [rdi], esi
	setne	al
	cmove	ecx, edx
	test	al, al
	je	.LBB108_7
.LBB108_3:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rdi]
	test	eax, eax
	jg	.LBB108_5
# %bb.4:                                #   in Loop: Header=BB108_3 Depth=1
	xor	eax, eax
	xor	ecx, ecx
	test	al, al
	jne	.LBB108_3
.LBB108_7:
	mov	eax, ecx
	ret
.LBB108_1:
	xor	eax, eax
	ret
.Lfunc_end108:
	.size	_xt_sem_trywait, .Lfunc_end108-_xt_sem_trywait
                                        # -- End function
	.globl	_xt_sem_post                    # -- Begin function _xt_sem_post
	.p2align	4, 0x90
	.type	_xt_sem_post,@function
_xt_sem_post:                           # @_xt_sem_post
# %bb.0:
	test	rdi, rdi
	je	.LBB109_1
# %bb.2:
	lock		inc	dword ptr [rdi]
	mov	esi, 1
	mov	edx, 1
	xor	ecx, ecx
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	_sys_futex@PLT                  # TAILCALL
.LBB109_1:
	ret
.Lfunc_end109:
	.size	_xt_sem_post, .Lfunc_end109-_xt_sem_post
                                        # -- End function
	.globl	_xt_tls_new                     # -- Begin function _xt_tls_new
	.p2align	4, 0x90
	.type	_xt_tls_new,@function
_xt_tls_new:                            # @_xt_tls_new
# %bb.0:
	.p2align	4, 0x90
.LBB110_2:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB110_1 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_tls_keyspin], eax
	test	eax, eax
	je	.LBB110_3
.LBB110_1:                              #   Parent Loop BB110_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_tls_keyspin]
	test	eax, eax
	jne	.LBB110_1
	jmp	.LBB110_2
.LBB110_3:
	mov	ecx, dword ptr [rip + xt_tls_next_key]
	mov	eax, -1
	cmp	ecx, 61
	ja	.LBB110_5
# %bb.4:
	lea	eax, [rcx + 1]
	mov	dword ptr [rip + xt_tls_next_key], eax
	mov	eax, ecx
.LBB110_5:
	mov	dword ptr [rip + xt_tls_keyspin], 0
	ret
.Lfunc_end110:
	.size	_xt_tls_new, .Lfunc_end110-_xt_tls_new
                                        # -- End function
	.globl	_xt_tls_set                     # -- Begin function _xt_tls_set
	.p2align	4, 0x90
	.type	_xt_tls_set,@function
_xt_tls_set:                            # @_xt_tls_set
# %bb.0:
	cmp	edi, 61
	ja	.LBB111_2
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
.LBB111_2:
	ret
.Lfunc_end111:
	.size	_xt_tls_set, .Lfunc_end111-_xt_tls_set
                                        # -- End function
	.globl	_xt_tls_get                     # -- Begin function _xt_tls_get
	.p2align	4, 0x90
	.type	_xt_tls_get,@function
_xt_tls_get:                            # @_xt_tls_get
# %bb.0:
	cmp	edi, 61
	jbe	.LBB112_2
# %bb.1:
	xor	eax, eax
	ret
.LBB112_2:
	push	rbx
	mov	ebx, edi
	call	_xt_tcb_get@PLT
	mov	ecx, ebx
	mov	rax, qword ptr [rax + 8*rcx + 8]
	pop	rbx
	ret
.Lfunc_end112:
	.size	_xt_tls_get, .Lfunc_end112-_xt_tls_get
                                        # -- End function
	.globl	_xtc_warm_busy                  # -- Begin function _xtc_warm_busy
	.p2align	4, 0x90
	.type	_xtc_warm_busy,@function
_xtc_warm_busy:                         # @_xtc_warm_busy
# %bb.0:
	xchg	dword ptr [rip + xt_warm_busy], edi
	ret
.Lfunc_end113:
	.size	_xtc_warm_busy, .Lfunc_end113-_xtc_warm_busy
                                        # -- End function
	.globl	_xtc_on_exit_drain              # -- Begin function _xtc_on_exit_drain
	.p2align	4, 0x90
	.type	_xtc_on_exit_drain,@function
_xtc_on_exit_drain:                     # @_xtc_on_exit_drain
# %bb.0:
	mov	qword ptr [rip + xt_exit_drain_recv], rsi
	mov	qword ptr [rip + xt_exit_drain_code], rdi
	ret
.Lfunc_end114:
	.size	_xtc_on_exit_drain, .Lfunc_end114-_xtc_on_exit_drain
                                        # -- End function
	.globl	_xtc_exit_wait                  # -- Begin function _xtc_exit_wait
	.p2align	4, 0x90
	.type	_xtc_exit_wait,@function
_xtc_exit_wait:                         # @_xtc_exit_wait
# %bb.0:
	push	rbp
	push	rbx
	sub	rsp, 24
	mov	rax, qword ptr [rip + xt_exit_drain_code]
	test	rax, rax
	je	.LBB115_2
# %bb.1:
	mov	qword ptr [rip + xt_exit_drain_code], 0
	mov	rdi, qword ptr [rip + xt_exit_drain_recv]
	call	rax
.LBB115_2:
	mov	ebp, 5000
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB115_3:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rip + xt_warm_busy]
	test	eax, eax
	je	.LBB115_5
# %bb.4:                                #   in Loop: Header=BB115_3 Depth=1
	mov	qword ptr [rsp], 0
	mov	qword ptr [rsp + 8], 1000000
	mov	rdi, rbx
	xor	esi, esi
	call	_sys_nanosleep@PLT
	dec	ebp
	jne	.LBB115_3
.LBB115_5:
	add	rsp, 24
	pop	rbx
	pop	rbp
	ret
.Lfunc_end115:
	.size	_xtc_exit_wait, .Lfunc_end115-_xtc_exit_wait
                                        # -- End function
	.globl	_xt_atomic_load_i32             # -- Begin function _xt_atomic_load_i32
	.p2align	4, 0x90
	.type	_xt_atomic_load_i32,@function
_xt_atomic_load_i32:                    # @_xt_atomic_load_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB116_1
# %bb.2:
	mov	eax, dword ptr [rdi]
	ret
.LBB116_1:
	xor	eax, eax
	ret
.Lfunc_end116:
	.size	_xt_atomic_load_i32, .Lfunc_end116-_xt_atomic_load_i32
                                        # -- End function
	.globl	_xt_atomic_store_i32            # -- Begin function _xt_atomic_store_i32
	.p2align	4, 0x90
	.type	_xt_atomic_store_i32,@function
_xt_atomic_store_i32:                   # @_xt_atomic_store_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB117_2
# %bb.1:
	xchg	dword ptr [rdi], esi
.LBB117_2:
	ret
.Lfunc_end117:
	.size	_xt_atomic_store_i32, .Lfunc_end117-_xt_atomic_store_i32
                                        # -- End function
	.globl	_xt_atomic_add_i32              # -- Begin function _xt_atomic_add_i32
	.p2align	4, 0x90
	.type	_xt_atomic_add_i32,@function
_xt_atomic_add_i32:                     # @_xt_atomic_add_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB118_1
# %bb.2:
	mov	eax, esi
	lock		xadd	dword ptr [rdi], eax
	add	eax, esi
	ret
.LBB118_1:
	xor	eax, eax
	ret
.Lfunc_end118:
	.size	_xt_atomic_add_i32, .Lfunc_end118-_xt_atomic_add_i32
                                        # -- End function
	.globl	_xt_atomic_xchg_i32             # -- Begin function _xt_atomic_xchg_i32
	.p2align	4, 0x90
	.type	_xt_atomic_xchg_i32,@function
_xt_atomic_xchg_i32:                    # @_xt_atomic_xchg_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB119_1
# %bb.2:
	mov	eax, esi
	xchg	dword ptr [rdi], eax
	ret
.LBB119_1:
	xor	eax, eax
	ret
.Lfunc_end119:
	.size	_xt_atomic_xchg_i32, .Lfunc_end119-_xt_atomic_xchg_i32
                                        # -- End function
	.globl	_xt_atomic_cas_i32              # -- Begin function _xt_atomic_cas_i32
	.p2align	4, 0x90
	.type	_xt_atomic_cas_i32,@function
_xt_atomic_cas_i32:                     # @_xt_atomic_cas_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB120_1
# %bb.2:
	mov	eax, esi
	lock		cmpxchg	dword ptr [rdi], edx
	mov	eax, 0
	sete	al
	ret
.LBB120_1:
	xor	eax, eax
	ret
.Lfunc_end120:
	.size	_xt_atomic_cas_i32, .Lfunc_end120-_xt_atomic_cas_i32
                                        # -- End function
	.globl	_xt_atomic_load_ptr             # -- Begin function _xt_atomic_load_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_load_ptr,@function
_xt_atomic_load_ptr:                    # @_xt_atomic_load_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB121_1
# %bb.2:
	mov	rax, qword ptr [rdi]
	ret
.LBB121_1:
	xor	eax, eax
	ret
.Lfunc_end121:
	.size	_xt_atomic_load_ptr, .Lfunc_end121-_xt_atomic_load_ptr
                                        # -- End function
	.globl	_xt_atomic_store_ptr            # -- Begin function _xt_atomic_store_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_store_ptr,@function
_xt_atomic_store_ptr:                   # @_xt_atomic_store_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB122_2
# %bb.1:
	xchg	qword ptr [rdi], rsi
.LBB122_2:
	ret
.Lfunc_end122:
	.size	_xt_atomic_store_ptr, .Lfunc_end122-_xt_atomic_store_ptr
                                        # -- End function
	.globl	_xt_atomic_cas_ptr              # -- Begin function _xt_atomic_cas_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_cas_ptr,@function
_xt_atomic_cas_ptr:                     # @_xt_atomic_cas_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB123_1
# %bb.2:
	mov	rax, rsi
	lock		cmpxchg	qword ptr [rdi], rdx
	mov	eax, 0
	sete	al
	ret
.LBB123_1:
	xor	eax, eax
	ret
.Lfunc_end123:
	.size	_xt_atomic_cas_ptr, .Lfunc_end123-_xt_atomic_cas_ptr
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
	jne	.LBB124_4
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
	jne	.LBB124_4
# %bb.2:
	xor	r15d, r15d
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB124_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	esi, 224
	xor	r15d, r15d
	or	esi, ebx
	sete	r15b
	inc	r15d
.LBB124_4:
	lea	rdi, [rip + .L.str.3]
	call	getenv@PLT
	test	rax, rax
	je	.LBB124_28
# %bb.5:
	movzx	ecx, byte ptr [rax]
	test	cl, cl
	je	.LBB124_6
# %bb.7:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.4]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB124_8:                              # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB124_10
# %bb.9:                                #   in Loop: Header=BB124_8 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB124_8
	jmp	.LBB124_10
.LBB124_6:
	lea	rdx, [rip + .L.str.4]
	mov	esi, ecx
.LBB124_10:
	xor	edi, edi
	cmp	sil, byte ptr [rdx]
	cmovne	edi, r15d
	je	.LBB124_29
# %bb.11:
	test	cl, cl
	je	.LBB124_12
# %bb.13:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB124_14:                             # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB124_16
# %bb.15:                               #   in Loop: Header=BB124_14 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB124_14
.LBB124_16:
	cmp	sil, byte ptr [rdx]
	jne	.LBB124_19
.LBB124_17:
	mov	edi, 1
	test	r15d, r15d
	jne	.LBB124_29
# %bb.18:
	lea	rsi, [rip + xt_simd_pick.msg]
	mov	edx, 66
	jmp	.LBB124_27
.LBB124_12:
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	cmp	sil, byte ptr [rdx]
	je	.LBB124_17
.LBB124_19:
	test	cl, cl
	je	.LBB124_20
# %bb.21:
	inc	rax
	lea	rdx, [rip + .L.str.6]
	.p2align	4, 0x90
.LBB124_22:                             # =>This Inner Loop Header: Depth=1
	cmp	cl, byte ptr [rdx]
	jne	.LBB124_24
# %bb.23:                               #   in Loop: Header=BB124_22 Depth=1
	inc	rdx
	movzx	ecx, byte ptr [rax]
	inc	rax
	test	cl, cl
	jne	.LBB124_22
	jmp	.LBB124_24
.LBB124_20:
	lea	rdx, [rip + .L.str.6]
.LBB124_24:
	cmp	r15d, 1
	ja	.LBB124_28
# %bb.25:
	cmp	cl, byte ptr [rdx]
	jne	.LBB124_28
# %bb.26:
	lea	rsi, [rip + xt_simd_pick.msg.7]
	mov	edx, 82
.LBB124_27:
	mov	edi, 2
	call	write@PLT
.LBB124_28:
	mov	edi, r15d
.LBB124_29:
	test	edi, edi
	mov	eax, 1
	cmovle	eax, edi
	mov	dword ptr [rip + _xt_simd_level], eax
	test	ebp, ebp
	je	.LBB124_32
# %bb.30:
	mov	ecx, ebp
	mov	eax, eax
	inc	rax
	lea	rcx, [rcx + 2*rcx]
	xor	edx, edx
	.p2align	4, 0x90
.LBB124_31:                             # =>This Inner Loop Header: Depth=1
	mov	esi, edx
	mov	rsi, qword ptr [r14 + 8*rsi]
	lea	edi, [rax + rdx]
	mov	rdi, qword ptr [r14 + 8*rdi]
	mov	qword ptr [rsi], rdi
	add	rdx, 3
	cmp	rcx, rdx
	jne	.LBB124_31
.LBB124_32:
	add	rsp, 8
	pop	rbx
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end124:
	.size	_xt_simd_select, .Lfunc_end124-_xt_simd_select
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
	jne	.LBB125_4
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
	jne	.LBB125_4
# %bb.2:
	xor	r15d, r15d
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB125_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	esi, 224
	xor	r15d, r15d
	or	esi, ebx
	sete	r15b
	inc	r15d
.LBB125_4:
	lea	rdi, [rip + .L.str.3]
	call	getenv@PLT
	test	rax, rax
	je	.LBB125_28
# %bb.5:
	movzx	ecx, byte ptr [rax]
	test	cl, cl
	je	.LBB125_6
# %bb.7:
	lea	rsi, [rax + 1]
	lea	rdx, [rip + .L.str.4]
	mov	edi, ecx
	.p2align	4, 0x90
.LBB125_8:                              # =>This Inner Loop Header: Depth=1
	cmp	dil, byte ptr [rdx]
	jne	.LBB125_10
# %bb.9:                                #   in Loop: Header=BB125_8 Depth=1
	inc	rdx
	movzx	edi, byte ptr [rsi]
	inc	rsi
	test	dil, dil
	jne	.LBB125_8
	jmp	.LBB125_10
.LBB125_6:
	lea	rdx, [rip + .L.str.4]
	mov	edi, ecx
.LBB125_10:
	xor	esi, esi
	cmp	dil, byte ptr [rdx]
	cmovne	esi, r15d
	je	.LBB125_29
# %bb.11:
	test	cl, cl
	je	.LBB125_12
# %bb.13:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB125_14:                             # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB125_16
# %bb.15:                               #   in Loop: Header=BB125_14 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB125_14
.LBB125_16:
	cmp	sil, byte ptr [rdx]
	jne	.LBB125_19
.LBB125_17:
	mov	esi, 1
	test	r15d, r15d
	jne	.LBB125_29
# %bb.18:
	lea	rsi, [rip + xt_simd_pick.msg]
	mov	edx, 66
	jmp	.LBB125_27
.LBB125_12:
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	cmp	sil, byte ptr [rdx]
	je	.LBB125_17
.LBB125_19:
	test	cl, cl
	je	.LBB125_20
# %bb.21:
	inc	rax
	lea	rdx, [rip + .L.str.6]
	.p2align	4, 0x90
.LBB125_22:                             # =>This Inner Loop Header: Depth=1
	cmp	cl, byte ptr [rdx]
	jne	.LBB125_24
# %bb.23:                               #   in Loop: Header=BB125_22 Depth=1
	inc	rdx
	movzx	ecx, byte ptr [rax]
	inc	rax
	test	cl, cl
	jne	.LBB125_22
	jmp	.LBB125_24
.LBB125_20:
	lea	rdx, [rip + .L.str.6]
.LBB125_24:
	cmp	r15d, 1
	ja	.LBB125_28
# %bb.25:
	cmp	cl, byte ptr [rdx]
	jne	.LBB125_28
# %bb.26:
	lea	rsi, [rip + xt_simd_pick.msg.7]
	mov	edx, 82
.LBB125_27:
	mov	edi, 2
	call	write@PLT
.LBB125_28:
	mov	esi, r15d
.LBB125_29:
	mov	dword ptr [rip + _xt_simd_level], esi
	test	ebp, ebp
	je	.LBB125_32
# %bb.30:
	mov	eax, ebp
	mov	ecx, esi
	inc	rcx
	shl	rax, 2
	xor	edx, edx
	.p2align	4, 0x90
.LBB125_31:                             # =>This Inner Loop Header: Depth=1
	mov	esi, edx
	mov	rsi, qword ptr [r14 + 8*rsi]
	lea	edi, [rcx + rdx]
	mov	rdi, qword ptr [r14 + 8*rdi]
	mov	qword ptr [rsi], rdi
	add	rdx, 4
	cmp	rax, rdx
	jne	.LBB125_31
.LBB125_32:
	add	rsp, 8
	pop	rbx
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end125:
	.size	_xt_simd_select4, .Lfunc_end125-_xt_simd_select4
                                        # -- End function
	.globl	_xt_thread_exiting              # -- Begin function _xt_thread_exiting
	.p2align	4, 0x90
	.type	_xt_thread_exiting,@function
_xt_thread_exiting:                     # @_xt_thread_exiting
# %bb.0:
	ret
.Lfunc_end126:
	.size	_xt_thread_exiting, .Lfunc_end126-_xt_thread_exiting
                                        # -- End function
	.globl	_xt_div_zero                    # -- Begin function _xt_div_zero
	.p2align	4, 0x90
	.type	_xt_div_zero,@function
_xt_div_zero:                           # @_xt_div_zero
# %bb.0:
	push	r14
	push	rbx
	sub	rsp, 24
	mov	rbx, rdi
	mov	rax, qword ptr [rip + xt_dz_hook_code]
	test	rax, rax
	je	.LBB127_2
# %bb.1:
	mov	rdi, qword ptr [rip + xt_dz_hook_recv]
	mov	rsi, rbx
	call	rax
.LBB127_2:
	call	_sys_gettid@PLT
	mov	rcx, rax
	inc	ecx
	xor	eax, eax
	lock		cmpxchg	dword ptr [rip + _xt_div_zero.owner], ecx
	sete	dl
	cmp	eax, ecx
	sete	al
	or	al, dl
	je	.LBB127_3
# %bb.5:
	test	dl, dl
	je	.LBB127_8
# %bb.6:
	mov	rax, qword ptr [rip + xt_exit_drain_code]
	test	rax, rax
	je	.LBB127_8
# %bb.7:
	mov	qword ptr [rip + xt_exit_drain_code], 0
	mov	rdi, qword ptr [rip + xt_exit_drain_recv]
	call	rax
.LBB127_8:
	mov	r14, -1
	.p2align	4, 0x90
.LBB127_9:                              # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + r14 + 1], 0
	lea	r14, [r14 + 1]
	jne	.LBB127_9
# %bb.10:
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
	add	rsp, 24
	pop	rbx
	pop	r14
	jmp	_xt_exit@PLT                    # TAILCALL
.LBB127_3:
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB127_4:                              # =>This Inner Loop Header: Depth=1
	mov	qword ptr [rsp], 0
	mov	qword ptr [rsp + 8], 100000000
	mov	rdi, rbx
	xor	esi, esi
	call	_sys_nanosleep@PLT
	jmp	.LBB127_4
.Lfunc_end127:
	.size	_xt_div_zero, .Lfunc_end127-_xt_div_zero
                                        # -- End function
	.globl	_xtc_simd_set_free_hook         # -- Begin function _xtc_simd_set_free_hook
	.p2align	4, 0x90
	.type	_xtc_simd_set_free_hook,@function
_xtc_simd_set_free_hook:                # @_xtc_simd_set_free_hook
# %bb.0:
	mov	qword ptr [rip + _xtc_simd_free_hook], rdi
	ret
.Lfunc_end128:
	.size	_xtc_simd_set_free_hook, .Lfunc_end128-_xtc_simd_set_free_hook
                                        # -- End function
	.globl	_xtc_simd_unregister            # -- Begin function _xtc_simd_unregister
	.p2align	4, 0x90
	.type	_xtc_simd_unregister,@function
_xtc_simd_unregister:                   # @_xtc_simd_unregister
# %bb.0:
	test	rdi, rdi
	je	.LBB129_31
# %bb.1:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	call	_xtc_simd_unwatch
	cmp	qword ptr [rip + _xtc_simd_free_hook], 0
	movabs	r14, 2305843009213693950
	je	.LBB129_16
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB129_5
	.p2align	4, 0x90
.LBB129_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB129_4 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB129_5
.LBB129_4:                              #   Parent Loop BB129_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB129_4
	jmp	.LBB129_3
.LBB129_5:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB129_6
# %bb.7:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	.p2align	4, 0x90
.LBB129_8:                              # =>This Inner Loop Header: Depth=1
	lea	rsi, [rcx + rax]
	mov	rdi, rsi
	shr	rdi
	and	rsi, r14
	cmp	qword ptr [rdx + 8*rsi], rbx
	lea	rsi, [rdi + 1]
	cmova	rcx, rdi
	cmovbe	rax, rsi
	cmp	rax, rcx
	jb	.LBB129_8
	jmp	.LBB129_9
.LBB129_6:
	xor	eax, eax
.LBB129_9:
	mov	rsi, -1
	test	rax, rax
	je	.LBB129_12
# %bb.10:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	mov	rax, qword ptr [rcx + rax - 8]
	sub	rax, rbx
	jbe	.LBB129_12
# %bb.11:
	mov	rsi, rax
.LBB129_12:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB129_14
# %bb.13:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB129_14:
	test	rsi, rsi
	jle	.LBB129_16
# %bb.15:
	mov	rdi, rbx
	call	qword ptr [rip + _xtc_simd_free_hook]
.LBB129_16:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB129_19
	.p2align	4, 0x90
.LBB129_17:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB129_18 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB129_19
.LBB129_18:                             #   Parent Loop BB129_17 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB129_18
	jmp	.LBB129_17
.LBB129_19:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB129_20
# %bb.21:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	mov	rsi, rax
	.p2align	4, 0x90
.LBB129_22:                             # =>This Inner Loop Header: Depth=1
	lea	rdi, [rsi + rcx]
	mov	r8, rdi
	shr	r8
	and	rdi, r14
	cmp	qword ptr [rdx + 8*rdi], rbx
	lea	rdi, [r8 + 1]
	cmova	rsi, r8
	cmovbe	rcx, rdi
	cmp	rcx, rsi
	jb	.LBB129_22
# %bb.23:
	test	rcx, rcx
	jne	.LBB129_24
	jmp	.LBB129_29
.LBB129_20:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB129_29
.LBB129_24:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	rdi, rcx
	shl	rdi, 4
	cmp	qword ptr [rdx + rdi - 16], rbx
	jne	.LBB129_29
# %bb.25:
	cmp	rcx, rax
	jae	.LBB129_28
# %bb.26:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	add	rdx, rdi
	.p2align	4, 0x90
.LBB129_27:                             # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdx]
	movups	xmmword ptr [rdx - 16], xmm0
	movzx	edi, byte ptr [rsi + rcx]
	mov	byte ptr [rsi + rcx - 1], dil
	inc	rcx
	add	rdx, 16
	cmp	rax, rcx
	jne	.LBB129_27
.LBB129_28:
	dec	rax
	mov	qword ptr [rip + xt_simd_n], rax
.LBB129_29:
	cmp	dword ptr [rip + _xt_threads_active], 0
	lea	rsp, [rsp + 8]
	pop	rbx
	pop	r14
	je	.LBB129_31
# %bb.30:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB129_31:
	ret
.Lfunc_end129:
	.size	_xtc_simd_unregister, .Lfunc_end129-_xtc_simd_unregister
                                        # -- End function
	.globl	_xtc_on_div_zero                # -- Begin function _xtc_on_div_zero
	.p2align	4, 0x90
	.type	_xtc_on_div_zero,@function
_xtc_on_div_zero:                       # @_xtc_on_div_zero
# %bb.0:
	mov	qword ptr [rip + xt_dz_hook_recv], rsi
	mov	qword ptr [rip + xt_dz_hook_code], rdi
	ret
.Lfunc_end130:
	.size	_xtc_on_div_zero, .Lfunc_end130-_xtc_on_div_zero
                                        # -- End function
	.globl	_xtc_freed_check_on             # -- Begin function _xtc_freed_check_on
	.p2align	4, 0x90
	.type	_xtc_freed_check_on,@function
_xtc_freed_check_on:                    # @_xtc_freed_check_on
# %bb.0:
	push	rax
	lea	rdi, [rip + .L.str]
	call	getenv@PLT
	test	rax, rax
	sete	dl
	je	.LBB131_6
# %bb.1:
	movzx	esi, byte ptr [rax]
	add	sil, -48
	cmp	sil, 9
	ja	.LBB131_6
# %bb.2:
	inc	rax
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB131_3:                              # =>This Inner Loop Header: Depth=1
	lea	rcx, [rcx + 4*rcx]
	movzx	edx, sil
	lea	rcx, [rdx + 2*rcx]
	movzx	esi, byte ptr [rax]
	add	sil, -48
	inc	rax
	cmp	sil, 10
	jb	.LBB131_3
# %bb.4:
	xor	edx, edx
	jmp	.LBB131_7
.LBB131_6:
	xor	ecx, ecx
.LBB131_7:
	mov	rax, rcx
	shl	rax, 20
	test	rcx, rcx
	mov	ecx, 67108864
	cmove	rax, rcx
	test	dl, dl
	cmovne	rax, rcx
	mov	qword ptr [rip + xt_cf_cap], rax
	mov	byte ptr [rip + xt_cf_on], 1
	pop	rax
	ret
.Lfunc_end131:
	.size	_xtc_freed_check_on, .Lfunc_end131-_xtc_freed_check_on
                                        # -- End function
	.globl	_xtc_freed_site                 # -- Begin function _xtc_freed_site
	.p2align	4, 0x90
	.type	_xtc_freed_site,@function
_xtc_freed_site:                        # @_xtc_freed_site
# %bb.0:
	push	r15
	push	r14
	push	rbx
	mov	rbx, rsi
	mov	r14, rdi
	movabs	rax, 244838638153741
	movabs	r15, 12841684693005
	cmp	rdi, rax
	je	.LBB132_2
# %bb.1:
	cmp	r14, r15
	jne	.LBB132_10
.LBB132_2:
	lea	rsi, [rip + _xtc_freed_site.a]
	mov	edx, 5
	mov	edi, 2
	call	write@PLT
	xor	edx, edx
	test	rbx, rbx
	je	.LBB132_6
	.p2align	4, 0x90
.LBB132_4:                              # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + rdx], 0
	je	.LBB132_6
# %bb.5:                                #   in Loop: Header=BB132_4 Depth=1
	inc	rdx
	test	rbx, rbx
	jne	.LBB132_4
.LBB132_6:
	mov	edi, 2
	mov	rsi, rbx
	call	write@PLT
	lea	rsi, [rip + _xtc_freed_site.b]
	mov	edx, 32
	mov	edi, 2
	call	write@PLT
	cmp	r14, r15
	je	.LBB132_7
# %bb.8:
	lea	rsi, [rip + _xtc_freed_site.r]
	mov	edx, 17
	jmp	.LBB132_9
.LBB132_7:
	lea	rsi, [rip + _xtc_freed_site.n]
	mov	edx, 23
.LBB132_9:
	mov	edi, 2
	call	write@PLT
	mov	edi, 70
	call	_xt_exit@PLT
.LBB132_10:
	test	r14, r14
	je	.LBB132_14
# %bb.11:
	test	byte ptr [rip + xt_cf_on], 1
	je	.LBB132_14
# %bb.12:
	cmp	dword ptr [r14 - 8], 1481920324
	jne	.LBB132_14
# %bb.13:
	lea	rdx, [rip + .L.str.1]
	mov	rdi, r14
	mov	rsi, rbx
	call	_xtc_check_live
.LBB132_14:
	mov	qword ptr [rip + xt_cf_rel], rbx
	pop	rbx
	pop	r14
	pop	r15
	ret
.Lfunc_end132:
	.size	_xtc_freed_site, .Lfunc_end132-_xtc_freed_site
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xtc_check_live
.LCPI133_0:
	.zero	16
	.text
	.globl	_xtc_check_live
	.p2align	4, 0x90
	.type	_xtc_check_live,@function
_xtc_check_live:                        # @_xtc_check_live
# %bb.0:
	test	rdi, rdi
	je	.LBB133_22
# %bb.1:
	test	byte ptr [rip + xt_cf_on], 1
	je	.LBB133_22
# %bb.2:
	cmp	dword ptr [rdi - 8], 1481920324
	jne	.LBB133_22
# %bb.3:
	push	r15
	push	r14
	push	r12
	push	rbx
	sub	rsp, 24
	mov	r12, rdi
	mov	r15, rsi
	mov	r14, rdx
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	je	.LBB133_6
# %bb.4:
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB133_5:                              # =>This Inner Loop Header: Depth=1
	xorps	xmm0, xmm0
	movaps	xmmword ptr [rsp], xmm0
	mov	rdi, rbx
	xor	esi, esi
	call	_sys_nanosleep@PLT
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	jne	.LBB133_5
.LBB133_6:
	add	r12, -8
	xor	ebx, ebx
	lea	rcx, [rip + xt_cf_blk]
	xor	eax, eax
	.p2align	4, 0x90
.LBB133_8:                              # =>This Inner Loop Header: Depth=1
	cmp	qword ptr [rax + rcx], r12
	je	.LBB133_9
# %bb.7:                                #   in Loop: Header=BB133_8 Depth=1
	add	rax, 8
	cmp	rax, 524288
	jne	.LBB133_8
	jmp	.LBB133_10
.LBB133_9:
	lea	rcx, [rip + xt_cf_where]
	mov	rbx, qword ptr [rax + rcx]
.LBB133_10:
	mov	dword ptr [rip + xt_cf_lk], 0
	lea	rsi, [rip + _xtc_check_live.a]
	mov	edx, 5
	mov	edi, 2
	call	write@PLT
	mov	rsi, r15
	xor	edx, edx
	test	r15, r15
	je	.LBB133_13
	.p2align	4, 0x90
.LBB133_11:                             # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rsi + rdx], 0
	je	.LBB133_13
# %bb.12:                               #   in Loop: Header=BB133_11 Depth=1
	inc	rdx
	test	rsi, rsi
	jne	.LBB133_11
.LBB133_13:
	mov	edi, 2
	call	write@PLT
	lea	rsi, [rip + _xtc_check_live.b]
	mov	edx, 17
	mov	edi, 2
	call	write@PLT
	mov	rsi, r14
	xor	edx, edx
	test	r14, r14
	je	.LBB133_16
	.p2align	4, 0x90
.LBB133_14:                             # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rsi + rdx], 0
	je	.LBB133_16
# %bb.15:                               #   in Loop: Header=BB133_14 Depth=1
	inc	rdx
	test	rsi, rsi
	jne	.LBB133_14
.LBB133_16:
	mov	edi, 2
	call	write@PLT
	test	rbx, rbx
	je	.LBB133_20
# %bb.17:
	lea	rsi, [rip + _xtc_check_live.c]
	mov	edx, 26
	mov	edi, 2
	call	write@PLT
	mov	rdx, -1
	.p2align	4, 0x90
.LBB133_18:                             # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + rdx + 1], 0
	lea	rdx, [rdx + 1]
	jne	.LBB133_18
# %bb.19:
	mov	edi, 2
	mov	rsi, rbx
	call	write@PLT
	lea	rsi, [rip + _xtc_check_live.d]
	mov	edx, 2
	jmp	.LBB133_21
.LBB133_20:
	lea	rsi, [rip + _xtc_check_live.d+1]
	mov	edx, 1
.LBB133_21:
	mov	edi, 2
	call	write@PLT
	mov	edi, 70
	call	_xt_exit@PLT
	add	rsp, 24
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
.LBB133_22:
	ret
.Lfunc_end133:
	.size	_xtc_check_live, .Lfunc_end133-_xtc_check_live
                                        # -- End function
	.globl	_xtc_set_plain_plugin           # -- Begin function _xtc_set_plain_plugin
	.p2align	4, 0x90
	.type	_xtc_set_plain_plugin,@function
_xtc_set_plain_plugin:                  # @_xtc_set_plain_plugin
# %bb.0:
	mov	dword ptr [rip + xt_plain_plugin], edi
	ret
.Lfunc_end134:
	.size	_xtc_set_plain_plugin, .Lfunc_end134-_xtc_set_plain_plugin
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
	je	.LBB135_3
	.p2align	4, 0x90
.LBB135_1:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB135_2 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB135_3
.LBB135_2:                              #   Parent Loop BB135_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB135_2
	jmp	.LBB135_1
.LBB135_3:
	mov	rdx, qword ptr [rip + xt_simd_n]
	xor	r14d, r14d
	test	rdx, rdx
	je	.LBB135_4
# %bb.5:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rdi, 2305843009213693950
	.p2align	4, 0x90
.LBB135_6:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdx + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rdi
	cmp	qword ptr [rsi + 8*r8], rax
	lea	r8, [r9 + 1]
	cmova	rdx, r9
	cmovbe	rcx, r8
	cmp	rcx, rdx
	jb	.LBB135_6
# %bb.7:
	test	rcx, rcx
	jne	.LBB135_8
	jmp	.LBB135_14
.LBB135_4:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB135_14
.LBB135_8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	lea	rsi, [2*rcx - 2]
	cmp	qword ptr [rdx + 8*rsi + 8], rax
	jbe	.LBB135_9
# %bb.10:
	lea	rax, [rcx - 1]
	mov	rdi, qword ptr [rip + xt_simd_flag]
	movzx	r8d, byte ptr [rdi + rax]
	test	r8b, 2
	jne	.LBB135_11
# %bb.12:
	mov	r14d, 1
	test	r8b, 1
	je	.LBB135_14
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
.LBB135_14:
	xor	esi, esi
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB135_16
	jmp	.LBB135_17
.LBB135_9:
	xor	esi, esi
	xor	r14d, r14d
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB135_17
.LBB135_16:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB135_17:
	test	rsi, rsi
	je	.LBB135_21
# %bb.18:
	mov	rax, qword ptr [rip + xt_simd_hook_code]
	test	rax, rax
	je	.LBB135_20
# %bb.19:
	mov	rdi, qword ptr [rip + xt_simd_hook_recv]
	xor	edx, edx
	call	rax
	test	eax, eax
	jne	.LBB135_21
.LBB135_20:
	xor	r14d, r14d
.LBB135_21:
	test	r14d, r14d
	je	.LBB135_23
# %bb.22:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.LBB135_23:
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
.LBB135_11:
	mov	rsi, qword ptr [rdx + 8*rsi]
	mov	r14d, 1
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB135_16
	jmp	.LBB135_17
.Lfunc_end135:
	.size	xt_simd_fault, .Lfunc_end135-xt_simd_fault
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
	jbe	.LBB136_19
# %bb.1:
	mov	r15, qword ptr [rip + xt_wtab]
	lea	rcx, [r12 + r12]
	test	r12, r12
	mov	eax, 64
	cmovne	rax, rcx
	mov	rcx, qword ptr [rip + xt_wtab_n]
	add	rcx, rcx
	.p2align	4, 0x90
.LBB136_2:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, rax
	add	rax, rax
	cmp	rcx, rdi
	jae	.LBB136_2
# %bb.3:
	mov	qword ptr [rip + xt_wtab_cap], rdi
	shl	rdi, 4
	call	_xt_calloc
	mov	qword ptr [rip + xt_wtab], rax
	mov	qword ptr [rip + xt_wtab_n], 0
	mov	qword ptr [rip + xt_wtab_used], 0
	test	r12, r12
	je	.LBB136_8
# %bb.4:
	lea	r13, [r15 + 8]
	jmp	.LBB136_5
	.p2align	4, 0x90
.LBB136_7:                              #   in Loop: Header=BB136_5 Depth=1
	add	r13, 16
	dec	r12
	je	.LBB136_8
.LBB136_5:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [r13 - 8]
	cmp	rdi, 2
	jb	.LBB136_7
# %bb.6:                                #   in Loop: Header=BB136_5 Depth=1
	mov	rsi, qword ptr [r13]
	call	xt_wtab_put
	jmp	.LBB136_7
.LBB136_8:
	test	r15, r15
	je	.LBB136_19
# %bb.9:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB136_10
# %bb.11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB136_14
	.p2align	4, 0x90
.LBB136_12:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB136_13 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB136_14
.LBB136_13:                             #   Parent Loop BB136_12 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB136_13
	jmp	.LBB136_12
.LBB136_14:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB136_17
# %bb.15:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB136_10
# %bb.16:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB136_10:
	mov	rdi, r15
	call	free@PLT
.LBB136_19:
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
.LBB136_20:                             # =>This Inner Loop Header: Depth=1
	and	rcx, rsi
	mov	rdx, rcx
	shl	rdx, 4
	mov	rdi, qword ptr [rax + rdx]
	inc	rcx
	cmp	rdi, 1
	ja	.LBB136_20
# %bb.21:
	lea	rcx, [rax + rdx]
	test	rdi, rdi
	jne	.LBB136_23
# %bb.22:
	inc	qword ptr [rip + xt_wtab_used]
.LBB136_23:
	mov	qword ptr [rcx], r14
	mov	qword ptr [rax + rdx + 8], rbx
	inc	qword ptr [rip + xt_wtab_n]
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.LBB136_17:
	lea	rsi, [rip + xt_cache]
	mov	rdi, qword ptr [rsi + 8*rax]
	mov	qword ptr [r15], rdi
	mov	qword ptr [rsi + 8*rax], r15
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB136_19
# %bb.18:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB136_19
.Lfunc_end136:
	.size	xt_wtab_put, .Lfunc_end136-xt_wtab_put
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
	.type	xt_plain_plugin,@object         # @xt_plain_plugin
	.local	xt_plain_plugin
	.comm	xt_plain_plugin,4,4
	.type	xt_simd_flag,@object            # @xt_simd_flag
	.local	xt_simd_flag
	.comm	xt_simd_flag,8,8
	.type	xt_btab,@object                 # @xt_btab
	.local	xt_btab
	.comm	xt_btab,8,8
	.type	_xtc_ca_elem_check.msg,@object  # @_xtc_ca_elem_check.msg
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
_xtc_ca_elem_check.msg:
	.asciz	"xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n"
	.size	_xtc_ca_elem_check.msg, 110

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
	.type	xt_exit_drain_recv,@object      # @xt_exit_drain_recv
	.local	xt_exit_drain_recv
	.comm	xt_exit_drain_recv,8,8
	.type	xt_exit_drain_code,@object      # @xt_exit_drain_code
	.local	xt_exit_drain_code
	.comm	xt_exit_drain_code,8,8
	.type	_xt_simd_level,@object          # @_xt_simd_level
	.globl	_xt_simd_level
	.p2align	2, 0x0
_xt_simd_level:
	.long	4294967295                      # 0xffffffff
	.size	_xt_simd_level, 4

	.type	xt_dz_hook_code,@object         # @xt_dz_hook_code
	.local	xt_dz_hook_code
	.comm	xt_dz_hook_code,8,8
	.type	xt_dz_hook_recv,@object         # @xt_dz_hook_recv
	.local	xt_dz_hook_recv
	.comm	xt_dz_hook_recv,8,8
	.type	_xt_div_zero.owner,@object      # @_xt_div_zero.owner
	.local	_xt_div_zero.owner
	.comm	_xt_div_zero.owner,4,4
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

	.type	.L.str,@object                  # @.str
	.section	.rodata.str1.1,"aMS",@progbits,1
.L.str:
	.asciz	"XC_FREED_QUARANTINE"
	.size	.L.str, 20

	.type	xt_cf_cap,@object               # @xt_cf_cap
	.local	xt_cf_cap
	.comm	xt_cf_cap,8,8
	.type	xt_cf_on,@object                # @xt_cf_on
	.local	xt_cf_on
	.comm	xt_cf_on,1,4
	.type	_xtc_freed_site.a,@object       # @_xtc_freed_site.a
	.section	.rodata,"a",@progbits
_xtc_freed_site.a:
	.asciz	"xcc: "
	.size	_xtc_freed_site.a, 6

	.type	_xtc_freed_site.b,@object       # @_xtc_freed_site.b
	.p2align	4, 0x0
_xtc_freed_site.b:
	.asciz	": release of an object that was "
	.size	_xtc_freed_site.b, 33

	.type	_xtc_freed_site.n,@object       # @_xtc_freed_site.n
	.p2align	4, 0x0
_xtc_freed_site.n:
	.asciz	"never set on this path\n"
	.size	_xtc_freed_site.n, 24

	.type	_xtc_freed_site.r,@object       # @_xtc_freed_site.r
	.p2align	4, 0x0
_xtc_freed_site.r:
	.asciz	"already released\n"
	.size	_xtc_freed_site.r, 18

	.type	.L.str.1,@object                # @.str.1
	.section	.rodata.str1.1,"aMS",@progbits,1
.L.str.1:
	.asciz	"object"
	.size	.L.str.1, 7

	.type	xt_cf_rel,@object               # @xt_cf_rel
	.local	xt_cf_rel
	.comm	xt_cf_rel,8,8
	.type	xt_cf_at,@object                # @xt_cf_at
	.local	xt_cf_at
	.comm	xt_cf_at,4,4
	.type	xt_cf_blk,@object               # @xt_cf_blk
	.local	xt_cf_blk
	.comm	xt_cf_blk,524288,16
	.type	xt_cf_len,@object               # @xt_cf_len
	.local	xt_cf_len
	.comm	xt_cf_len,524288,16
	.type	xt_cf_held,@object              # @xt_cf_held
	.local	xt_cf_held
	.comm	xt_cf_held,8,8
	.type	xt_cf_where,@object             # @xt_cf_where
	.local	xt_cf_where
	.comm	xt_cf_where,524288,16
	.type	_xtc_check_live.a,@object       # @_xtc_check_live.a
	.section	.rodata,"a",@progbits
_xtc_check_live.a:
	.asciz	"xcc: "
	.size	_xtc_check_live.a, 6

	.type	_xtc_check_live.b,@object       # @_xtc_check_live.b
	.p2align	4, 0x0
_xtc_check_live.b:
	.asciz	": use of a freed "
	.size	_xtc_check_live.b, 18

	.type	_xtc_check_live.c,@object       # @_xtc_check_live.c
	.p2align	4, 0x0
_xtc_check_live.c:
	.asciz	" (freed by the release at "
	.size	_xtc_check_live.c, 27

	.type	_xtc_check_live.d,@object       # @_xtc_check_live.d
_xtc_check_live.d:
	.asciz	")\n"
	.size	_xtc_check_live.d, 3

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
	.comm	xt_aspan,8,8
	.type	xt_amap,@object                 # @xt_amap
	.local	xt_amap
	.comm	xt_amap,8,8
	.type	.L.str.2,@object                # @.str.2
	.section	.rodata.str1.1,"aMS",@progbits,1
.L.str.2:
	.asciz	"XC_CLASS_ARENA_LIMIT"
	.size	.L.str.2, 21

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
	.type	.L.str.3,@object                # @.str.3
.L.str.3:
	.asciz	"XC_SIMD"
	.size	.L.str.3, 8

	.type	.L.str.4,@object                # @.str.4
.L.str.4:
	.asciz	"base"
	.size	.L.str.4, 5

	.type	.L.str.5,@object                # @.str.5
.L.str.5:
	.asciz	"avx2"
	.size	.L.str.5, 5

	.type	xt_simd_pick.msg,@object        # @xt_simd_pick.msg
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
xt_simd_pick.msg:
	.asciz	"xc: XC_SIMD=avx2, but this machine has no usable AVX2; using base\n"
	.size	xt_simd_pick.msg, 67

	.type	.L.str.6,@object                # @.str.6
	.section	.rodata.str1.1,"aMS",@progbits,1
.L.str.6:
	.asciz	"avx512"
	.size	.L.str.6, 7

	.type	xt_simd_pick.msg.7,@object      # @xt_simd_pick.msg.7
	.section	.rodata,"a",@progbits
	.p2align	4, 0x0
xt_simd_pick.msg.7:
	.asciz	"xc: XC_SIMD=avx512, but this machine has no usable AVX-512; using the best it has\n"
	.size	xt_simd_pick.msg.7, 83

	.type	xt_cf_lk,@object                # @xt_cf_lk
	.local	xt_cf_lk
	.comm	xt_cf_lk,4,4
	.ident	"Apple clang version 17.0.0 (clang-1700.3.19.1)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
	.addrsig_sym _xt_stack_guard_init
	.addrsig_sym xt_thread_entry
	.addrsig_sym xt_simd_fault
	.addrsig_sym xt_sigrestore
	.addrsig_sym __xt_stack_fail.msg
	.addrsig_sym xt_btab
	.addrsig_sym _xtc_ca_elem_check.msg
	.addrsig_sym xt_rt_spin
	.addrsig_sym xt_alloc_spin
	.addrsig_sym xt_reap_spin
	.addrsig_sym xt_tls_keyspin
	.addrsig_sym _xt_div_zero.owner
	.addrsig_sym _xt_div_zero.head
	.addrsig_sym _xt_div_zero.tail
	.addrsig_sym _xtc_freed_site.a
	.addrsig_sym _xtc_freed_site.b
	.addrsig_sym _xtc_freed_site.n
	.addrsig_sym _xtc_freed_site.r
	.addrsig_sym _xtc_check_live.a
	.addrsig_sym _xtc_check_live.b
	.addrsig_sym _xtc_check_live.c
	.addrsig_sym _xtc_check_live.d
	.addrsig_sym xt_size_check.msg
	.addrsig_sym xt_simd_old
	.addrsig_sym xt_simd_pick.msg
	.addrsig_sym xt_simd_pick.msg.7
	.addrsig_sym xt_cf_lk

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
