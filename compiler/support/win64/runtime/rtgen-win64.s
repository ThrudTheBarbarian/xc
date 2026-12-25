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

# Generated from src/xtc/support-src/rt-freestanding.c (-DXT_WIN64) with the
# win64 command in that file's header, and NOT edited by hand. Keep it that
# way: this file was hand-maintained for a while and fell behind the C (bug
# 604), so a fix made in the C reached win64 only if someone re-applied it
# here (bug 601 was one). What used to be hand-applied now comes from the C:
# the process-heap allocator (HeapAlloc/HeapFree, shared by a program and its
# DLLs), _xtc_sinit_run, getpid. To change the win64 runtime, change the C and
# regenerate; then put this header and the licence back on top.
// regenerated with: Apple clang version 17.0.0 (clang-1700.3.19.1)
	.text
	.def	@feat.00;
	.scl	3;
	.type	0;
	.endef
	.globl	@feat.00
.set @feat.00, 0
	.intel_syntax noprefix
	.file	"rt-freestanding.c"
	.def	getpid;
	.scl	2;
	.type	32;
	.endef
	.globl	getpid                          # -- Begin function getpid
	.p2align	4, 0x90
getpid:                                 # @getpid
# %bb.0:
	jmp	GetCurrentProcessId             # TAILCALL
                                        # -- End function
	.def	write;
	.scl	2;
	.type	32;
	.endef
	.globl	write                           # -- Begin function write
	.p2align	4, 0x90
write:                                  # @write
# %bb.0:
	push	rsi
	push	rdi
	sub	rsp, 56
	mov	rsi, r8
	mov	rdi, rdx
	mov	dword ptr [rsp + 52], 0
	xor	eax, eax
	cmp	ecx, 2
	sete	al
	xor	eax, -11
	mov	ecx, eax
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	rdx, rdi
	mov	r8d, esi
	call	WriteFile
	mov	eax, dword ptr [rsp + 52]
	add	rsp, 56
	pop	rdi
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_calloc;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_calloc                      # -- Begin function _xt_calloc
	.p2align	4, 0x90
_xt_calloc:                             # @_xt_calloc
# %bb.0:
	push	rsi
	sub	rsp, 32
	mov	rsi, rcx
	call	GetProcessHeap
	add	rsi, 8
	mov	rcx, rax
	mov	edx, 8
	mov	r8, rsi
	call	HeapAlloc
	lea	rcx, [rax + 8]
	test	rax, rax
	cmovne	rax, rcx
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_free;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_free                        # -- Begin function _xt_free
	.p2align	4, 0x90
_xt_free:                               # @_xt_free
# %bb.0:
	push	rsi
	sub	rsp, 32
	test	rcx, rcx
	je	.LBB3_1
# %bb.2:
	mov	rsi, rcx
	call	GetProcessHeap
	add	rsi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rsi
	add	rsp, 32
	pop	rsi
	jmp	HeapFree                        # TAILCALL
.LBB3_1:
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	memset;
	.scl	2;
	.type	32;
	.endef
	.globl	memset                          # -- Begin function memset
	.p2align	4, 0x90
memset:                                 # @memset
# %bb.0:
	push	rdi
	mov	eax, edx
	mov	rdx, rcx
	cmp	r8, 31
	ja	.LBB4_4
# %bb.1:
	test	r8, r8
	je	.LBB4_5
# %bb.2:
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB4_3:                                # =>This Inner Loop Header: Depth=1
	mov	byte ptr [rdx + rcx], al
	inc	rcx
	cmp	r8, rcx
	jne	.LBB4_3
	jmp	.LBB4_5
.LBB4_4:
	mov	rcx, r8
	mov	rdi, rdx
	#APP

	.byte	243
	.byte	170
	# rep stosb
	#NO_APP
.LBB4_5:
	mov	rax, rdx
	pop	rdi
	ret
                                        # -- End function
	.def	_xt_fmt_f;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xt_fmt_f
.LCPI5_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI5_1:
	.quad	0x4024000000000000              # double 10
	.text
	.globl	_xt_fmt_f
	.p2align	4, 0x90
_xt_fmt_f:                              # @_xt_fmt_f
# %bb.0:
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 32
	xor	eax, eax
	test	r9d, r9d
	cmovg	eax, r9d
	cmp	eax, 24
	mov	r11d, 24
	cmovl	r11d, eax
	movsd	xmm0, qword ptr [rsp + 96]      # xmm0 = mem[0],zero
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB5_1
# %bb.2:
	lea	r8, [rcx + 1]
	mov	byte ptr [rcx], 45
	xorpd	xmm0, xmmword ptr [rip + .LCPI5_0]
	jmp	.LBB5_3
.LBB5_1:
	mov	r8, rcx
.LBB5_3:
	cvttsd2si	rdx, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rdx
	xor	esi, esi
	movabs	rdi, -3689348814741910323
	.p2align	4, 0x90
.LBB5_4:                                # =>This Inner Loop Header: Depth=1
	mov	r10, rdx
	mov	rax, rdx
	mul	rdi
	shr	rdx, 3
	lea	eax, [rdx + rdx]
	lea	eax, [rax + 4*rax]
	mov	ebx, r10d
	sub	ebx, eax
	or	bl, 48
	lea	rax, [rsi + 1]
	mov	byte ptr [rsp + rsi], bl
	cmp	r10, 10
	jb	.LBB5_6
# %bb.5:                                #   in Loop: Header=BB5_4 Depth=1
	cmp	rsi, 23
	mov	rsi, rax
	jb	.LBB5_4
	.p2align	4, 0x90
.LBB5_6:                                # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax - 1]
	mov	r10d, edx
	movzx	r10d, byte ptr [rsp + r10]
	mov	byte ptr [r8], r10b
	inc	r8
	cmp	rax, 1
	mov	rax, rdx
	jg	.LBB5_6
# %bb.7:
	test	r9d, r9d
	jle	.LBB5_11
# %bb.8:
	subsd	xmm0, xmm1
	mov	byte ptr [r8], 46
	neg	r11d
	mov	eax, 1
	movsd	xmm1, qword ptr [rip + .LCPI5_1] # xmm1 = [1.0E+1,0.0E+0]
	mov	edx, 9
	xor	r9d, r9d
	.p2align	4, 0x90
.LBB5_9:                                # =>This Inner Loop Header: Depth=1
	mulsd	xmm0, xmm1
	cvttsd2si	r10d, xmm0
	cmp	r10d, 9
	cmovge	r10d, edx
	test	r10d, r10d
	cmovle	r10d, r9d
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, r10d
                                        # kill: def $r10b killed $r10b killed $r10d
	or	r10b, 48
	mov	byte ptr [r8 + rax], r10b
	subsd	xmm0, xmm2
	inc	rax
	lea	r10d, [r11 + rax]
	cmp	r10d, 1
	jne	.LBB5_9
# %bb.10:
	add	r8, rax
.LBB5_11:
	mov	byte ptr [r8], 0
	sub	r8d, ecx
	mov	eax, r8d
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_stack_guard_init;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_stack_guard_init            # -- Begin function _xt_stack_guard_init
	.p2align	4, 0x90
_xt_stack_guard_init:                   # @_xt_stack_guard_init
# %bb.0:
	push	rbx
	push	rax
	mov	qword ptr [rsp], 0
	xor	r8d, r8d
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	ecx, 1073741824
	je	.LBB6_5
# %bb.1:
	mov	ecx, 10
                                        # implicit-def: $r8
	.p2align	4, 0x90
.LBB6_2:                                # =>This Inner Loop Header: Depth=1
	#APP

	.byte	72
	.byte	15
	.byte	199
	.byte	240

	#NO_APP
	test	rax, rax
	cmovne	r8, rax
	jne	.LBB6_5
# %bb.3:                                #   in Loop: Header=BB6_2 Depth=1
	dec	ecx
	jne	.LBB6_2
# %bb.4:
	xor	r8d, r8d
.LBB6_5:
	mov	qword ptr [rsp], r8
	test	r8, r8
	jne	.LBB6_7
# %bb.6:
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
	mov	rax, rsp
	mov	rdx, rax
	shl	rdx, 17
	shr	rax, 13
	xor	rax, rdx
	lea	rdx, [rip + _xt_stack_guard_init]
	movabs	r8, -4417276706812531889
	imul	r8, rdx
	xor	r8, rax
	xor	r8, rcx
	mov	rax, r8
	shr	rax, 31
	xor	rax, r8
	movabs	rcx, -7723592293110705685
	imul	rcx, rax
	mov	rax, rcx
	shr	rax, 29
	xor	rax, rcx
	mov	qword ptr [rsp], rax
.LBB6_7:
	mov	rax, -256
	and	rax, qword ptr [rsp]
	movabs	rcx, 6364786164175470592
	cmovne	rcx, rax
	mov	qword ptr [rip + __xt_stack_guard], rcx
	add	rsp, 8
	pop	rbx
	ret
                                        # -- End function
	.def	__xt_stack_fail;
	.scl	2;
	.type	32;
	.endef
	.globl	__xt_stack_fail                 # -- Begin function __xt_stack_fail
	.p2align	4, 0x90
__xt_stack_fail:                        # @__xt_stack_fail
# %bb.0:
	sub	rsp, 56
	mov	dword ptr [rsp + 52], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + __xt_stack_fail.msg]
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	r8d, 70
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
	add	rsp, 56
	ret
                                        # -- End function
	.def	_xtc_alloc;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_alloc                      # -- Begin function _xtc_alloc
	.p2align	4, 0x90
_xtc_alloc:                             # @_xtc_alloc
# %bb.0:
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 56
	mov	rsi, r8
	mov	rbx, rdx
	mov	rdi, rcx
	test	rdx, rdx
	je	.LBB8_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	rbx
	cmp	rax, rdi
	jae	.LBB8_3
# %bb.2:
	mov	dword ptr [rsp + 52], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_size_check.msg]
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	r8d, 38
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
.LBB8_3:
	mov	rax, rbx
	imul	rax, rdi
	cmp	rax, 257
	mov	r14d, 256
	cmovae	r14, rax
	call	GetProcessHeap
	add	r14, 48
	mov	rcx, rax
	mov	edx, 8
	mov	r8, r14
	call	HeapAlloc
	test	rax, rax
	je	.LBB8_4
# %bb.5:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 40], rcx
	mov	qword ptr [rax + 8], rbx
	mov	qword ptr [rax + 16], rdi
	mov	qword ptr [rax + 24], rsi
	mov	qword ptr [rax + 32], 0
	add	rax, 48
	jmp	.LBB8_6
.LBB8_4:
	xor	eax, eax
.LBB8_6:
	add	rsp, 56
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	ret
                                        # -- End function
	.def	_xtc_dealloc_get;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_dealloc_get                # -- Begin function _xtc_dealloc_get
	.p2align	4, 0x90
_xtc_dealloc_get:                       # @_xtc_dealloc_get
# %bb.0:
	mov	rax, qword ptr [rcx - 24]
	ret
                                        # -- End function
	.def	_xtc_dealloc_set;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_dealloc_set                # -- Begin function _xtc_dealloc_set
	.p2align	4, 0x90
_xtc_dealloc_set:                       # @_xtc_dealloc_set
# %bb.0:
	mov	qword ptr [rcx - 24], rdx
	ret
                                        # -- End function
	.def	_xtc_alloc_object;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_alloc_object               # -- Begin function _xtc_alloc_object
	.p2align	4, 0x90
_xtc_alloc_object:                      # @_xtc_alloc_object
# %bb.0:
	push	rsi
	sub	rsp, 48
	mov	rsi, rcx
	cmp	rcx, -1048576
	jb	.LBB11_2
# %bb.1:
	mov	dword ptr [rsp + 44], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_size_check.msg]
	lea	r9, [rsp + 44]
	mov	rcx, rax
	mov	r8d, 38
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
.LBB11_2:
	call	GetProcessHeap
	add	rsi, 16
	mov	rcx, rax
	mov	edx, 8
	mov	r8, rsi
	call	HeapAlloc
	test	rax, rax
	je	.LBB11_3
# %bb.4:
	movabs	rcx, 5776887630
	mov	qword ptr [rax + 8], rcx
	add	rax, 16
	jmp	.LBB11_5
.LBB11_3:
	xor	eax, eax
.LBB11_5:
	add	rsp, 48
	pop	rsi
	ret
                                        # -- End function
	.def	_xtc_simd_alias;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_alias                 # -- Begin function _xtc_simd_alias
	.p2align	4, 0x90
_xtc_simd_alias:                        # @_xtc_simd_alias
# %bb.0:
	test	rcx, rcx
	je	.LBB12_3
# %bb.1:
	mov	rax, rcx
	shl	rcx, 50
	jne	.LBB12_3
# %bb.4:
	cmp	dword ptr [rax - 8], 1481920323
	jne	.LBB12_3
# %bb.5:
	mov	rcx, qword ptr [rax - 48]
	test	cl, 1
	je	.LBB12_3
# %bb.8:
	and	rcx, -2
	cmp	dword ptr [rcx], 1313429332
	jne	.LBB12_3
# %bb.9:
	sub	rax, rcx
	add	rax, qword ptr [rcx + 16]
	ret
.LBB12_3:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xtc_simd_register;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_register              # -- Begin function _xtc_simd_register
	.p2align	4, 0x90
_xtc_simd_register:                     # @_xtc_simd_register
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rsi
	push	rdi
	push	rbp
	push	rbx
	sub	rsp, 40
	test	rcx, rcx
	je	.LBB13_35
# %bb.1:
	mov	rsi, rdx
	test	rdx, rdx
	je	.LBB13_35
# %bb.2:
	mov	rdi, rcx
	mov	eax, edi
	or	eax, esi
	and	eax, 4095
	jne	.LBB13_35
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
	jne	.LBB13_26
# %bb.7:
	lea	rcx, [rax + rax]
	test	rax, rax
	mov	r12d, 64
	cmovne	r12, rcx
	mov	rbx, r12
	shl	rbx, 4
	call	GetProcessHeap
	or	rbx, 8
	mov	rcx, rax
	mov	edx, 8
	mov	r8, rbx
	call	HeapAlloc
	mov	r15, rax
	lea	r14, [rax + 8]
	test	rax, rax
	setne	r13b
	cmove	r14, rax
	call	GetProcessHeap
	lea	r8, [r12 + 8]
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rbx, [rax + 8]
	test	rax, rax
	setne	bpl
	cmove	rbx, rax
	and	bpl, r13b
	cmp	bpl, 1
	jne	.LBB13_19
# %bb.8:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB13_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	r8d, r8d
	.p2align	4, 0x90
.LBB13_10:                              # =>This Inner Loop Header: Depth=1
	mov	r9, qword ptr [rdx + 8*r8]
	mov	qword ptr [r14 + 8*r8], r9
	inc	r8
	cmp	rcx, r8
	jne	.LBB13_10
.LBB13_11:
	test	rax, rax
	je	.LBB13_14
# %bb.12:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB13_13:                              # =>This Inner Loop Header: Depth=1
	movzx	r8d, byte ptr [rcx + rdx]
	mov	byte ptr [rbx + rdx], r8b
	inc	rdx
	cmp	rax, rdx
	jne	.LBB13_13
.LBB13_14:
	mov	r15, qword ptr [rip + xt_simd_tab]
	test	r15, r15
	je	.LBB13_16
# %bb.15:
	call	GetProcessHeap
	add	r15, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, r15
	call	HeapFree
.LBB13_16:
	mov	r15, qword ptr [rip + xt_simd_flag]
	test	r15, r15
	je	.LBB13_18
# %bb.17:
	call	GetProcessHeap
	add	r15, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, r15
	call	HeapFree
.LBB13_18:
	mov	qword ptr [rip + xt_simd_tab], r14
	mov	qword ptr [rip + xt_simd_flag], rbx
	mov	qword ptr [rip + xt_simd_cap], r12
	jmp	.LBB13_25
.LBB13_19:
	test	r15, r15
	je	.LBB13_21
# %bb.20:
	mov	r15, rax
	call	GetProcessHeap
	add	r14, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, r14
	call	HeapFree
	mov	rax, r15
.LBB13_21:
	test	rax, rax
	je	.LBB13_23
# %bb.22:
	call	GetProcessHeap
	add	rbx, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rbx
	call	HeapFree
.LBB13_23:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_25
# %bb.24:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB13_25:
	test	bpl, bpl
	je	.LBB13_35
.LBB13_26:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB13_27
# %bb.28:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	r8, 2305843009213693950
	mov	r9, rax
	.p2align	4, 0x90
.LBB13_29:                              # =>This Inner Loop Header: Depth=1
	lea	r10, [r9 + rcx]
	mov	r11, r10
	shr	r11
	and	r10, r8
	cmp	qword ptr [rdx + 8*r10], rdi
	lea	r10, [r11 + 1]
	cmova	r9, r11
	cmovbe	rcx, r10
	cmp	rcx, r9
	jb	.LBB13_29
# %bb.30:
	cmp	rax, rcx
	ja	.LBB13_31
	jmp	.LBB13_33
.LBB13_27:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB13_33
.LBB13_31:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	r9, rax
	shl	r9, 4
	add	r9, qword ptr [rip + xt_simd_tab]
	mov	r8, rax
	.p2align	4, 0x90
.LBB13_32:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [r9 - 16]
	movups	xmmword ptr [r9], xmm0
	add	r9, -16
	movzx	r10d, byte ptr [rdx + r8 - 1]
	mov	byte ptr [rdx + r8], r10b
	dec	r8
	cmp	r8, rcx
	ja	.LBB13_32
.LBB13_33:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	r8, rcx
	shl	r8, 4
	mov	qword ptr [rdx + r8], rdi
	add	rsi, rdi
	mov	qword ptr [rdx + r8 + 8], rsi
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	byte ptr [rdx + rcx], 0
	inc	rax
	mov	qword ptr [rip + xt_simd_n], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB13_35
# %bb.34:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB13_35:
	add	rsp, 40
	pop	rbx
	pop	rbp
	pop	rdi
	pop	rsi
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
                                        # -- End function
	.def	_xtc_simd_base;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_base                  # -- Begin function _xtc_simd_base
	.p2align	4, 0x90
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
	mov	rdx, qword ptr [rip + xt_simd_n]
	test	rdx, rdx
	je	.LBB14_9
# %bb.4:
	mov	r8, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	r9, 2305843009213693950
	.p2align	4, 0x90
.LBB14_5:                               # =>This Inner Loop Header: Depth=1
	lea	r10, [rdx + rax]
	mov	r11, r10
	shr	r11
	and	r10, r9
	cmp	qword ptr [r8 + 8*r10], rcx
	lea	r10, [r11 + 1]
	cmova	rdx, r11
	cmovbe	rax, r10
	cmp	rax, rdx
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
	mov	rdx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	cmp	qword ptr [rdx + rax - 8], rcx
	jbe	.LBB14_10
# %bb.8:
	mov	rax, qword ptr [rdx + rax - 16]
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
                                        # -- End function
	.def	_xt_rt_lock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_rt_lock                     # -- Begin function _xt_rt_lock
	.p2align	4, 0x90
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
                                        # -- End function
	.def	_xt_rt_unlock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_rt_unlock                   # -- Begin function _xt_rt_unlock
	.p2align	4, 0x90
_xt_rt_unlock:                          # @_xt_rt_unlock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB16_2
# %bb.1:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB16_2:
	ret
                                        # -- End function
	.def	_xtc_simd_span;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_span                  # -- Begin function _xtc_simd_span
	.p2align	4, 0x90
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
	mov	r8, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	movabs	r9, 2305843009213693950
	.p2align	4, 0x90
.LBB17_6:                               # =>This Inner Loop Header: Depth=1
	lea	r10, [rax + rdx]
	mov	r11, r10
	shr	r11
	and	r10, r9
	cmp	qword ptr [r8 + 8*r10], rcx
	lea	r10, [r11 + 1]
	cmova	rax, r11
	cmovbe	rdx, r10
	cmp	rdx, rax
	jb	.LBB17_6
	jmp	.LBB17_7
.LBB17_4:
	xor	edx, edx
.LBB17_7:
	mov	rax, -1
	test	rdx, rdx
	je	.LBB17_10
# %bb.8:
	mov	r8, qword ptr [rip + xt_simd_tab]
	shl	rdx, 4
	mov	rdx, qword ptr [r8 + rdx - 8]
	sub	rdx, rcx
	jbe	.LBB17_10
# %bb.9:
	mov	rax, rdx
.LBB17_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB17_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB17_12:
	ret
                                        # -- End function
	.def	_xtc_simd_on_fetch;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_on_fetch              # -- Begin function _xtc_simd_on_fetch
	.p2align	4, 0x90
_xtc_simd_on_fetch:                     # @_xtc_simd_on_fetch
# %bb.0:
	mov	qword ptr [rip + xt_simd_hook_recv], rdx
	mov	qword ptr [rip + xt_simd_hook_code], rcx
	ret
                                        # -- End function
	.def	_xtc_simd_watch;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_watch                 # -- Begin function _xtc_simd_watch
	.p2align	4, 0x90
_xtc_simd_watch:                        # @_xtc_simd_watch
# %bb.0:
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 40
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
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	esi, esi
	test	rax, rax
	je	.LBB19_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	edi, edi
	movabs	r8, 2305843009213693950
	.p2align	4, 0x90
.LBB19_6:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rax + rdi]
	mov	r10, r9
	shr	r10
	and	r9, r8
	cmp	qword ptr [rdx + 8*r9], rcx
	lea	r9, [r10 + 1]
	cmova	rax, r10
	cmovbe	rdi, r9
	cmp	rdi, rax
	jb	.LBB19_6
# %bb.7:
	test	rdi, rdi
	jne	.LBB19_8
	jmp	.LBB19_14
.LBB19_4:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB19_14
.LBB19_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	rdi
	mov	rbx, rdi
	shl	rbx, 4
	cmp	qword ptr [rax + rbx], rcx
	jne	.LBB19_14
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rax + rdi], 2
	jne	.LBB19_14
# %bb.10:
	cmp	byte ptr [rip + xt_simd_installed], 0
	jne	.LBB19_12
# %bb.11:
	lea	rdx, [rip + xt_simd_veh]
	mov	r14, rcx
	mov	ecx, 1
	call	AddVectoredExceptionHandler
	mov	rcx, r14
	mov	byte ptr [rip + xt_simd_installed], 1
.LBB19_12:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rdx, qword ptr [rax + rbx + 8]
	sub	rdx, qword ptr [rax + rbx]
	add	rdx, 16383
	and	rdx, -16384
	mov	dword ptr [rsp + 36], 0
	lea	r9, [rsp + 36]
	mov	r8d, 2
	call	VirtualProtect
	test	eax, eax
	je	.LBB19_14
# %bb.13:
	mov	rax, qword ptr [rip + xt_simd_flag]
	or	byte ptr [rax + rdi], 1
	mov	esi, 1
.LBB19_14:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB19_16
# %bb.15:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB19_16:
	mov	eax, esi
	add	rsp, 40
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	ret
                                        # -- End function
	.def	_xtc_simd_park;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_park                  # -- Begin function _xtc_simd_park
	.p2align	4, 0x90
_xtc_simd_park:                         # @_xtc_simd_park
# %bb.0:
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 40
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
	xor	esi, esi
	test	rax, rax
	je	.LBB20_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	edi, edi
	movabs	r8, 2305843009213693950
	.p2align	4, 0x90
.LBB20_6:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rax + rdi]
	mov	r10, r9
	shr	r10
	and	r9, r8
	cmp	qword ptr [rdx + 8*r9], rcx
	lea	r9, [r10 + 1]
	cmova	rax, r10
	cmovbe	rdi, r9
	cmp	rdi, rax
	jb	.LBB20_6
# %bb.7:
	test	rdi, rdi
	jne	.LBB20_8
	jmp	.LBB20_13
.LBB20_4:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB20_13
.LBB20_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	rdi
	mov	rbx, rdi
	shl	rbx, 4
	cmp	qword ptr [rax + rbx], rcx
	jne	.LBB20_13
# %bb.9:
	cmp	byte ptr [rip + xt_simd_installed], 0
	jne	.LBB20_11
# %bb.10:
	lea	rdx, [rip + xt_simd_veh]
	mov	r14, rcx
	mov	ecx, 1
	call	AddVectoredExceptionHandler
	mov	rcx, r14
	mov	byte ptr [rip + xt_simd_installed], 1
.LBB20_11:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rdx, qword ptr [rax + rbx + 8]
	sub	rdx, qword ptr [rax + rbx]
	add	rdx, 16383
	and	rdx, -16384
	mov	dword ptr [rsp + 36], 0
	lea	r9, [rsp + 36]
	mov	r8d, 1
	call	VirtualProtect
	test	eax, eax
	je	.LBB20_13
# %bb.12:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	ecx, byte ptr [rax + rdi]
	and	cl, -4
	or	cl, 2
	mov	byte ptr [rax + rdi], cl
	mov	esi, 1
.LBB20_13:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB20_15
# %bb.14:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB20_15:
	mov	eax, esi
	add	rsp, 40
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	ret
                                        # -- End function
	.def	_xtc_simd_unpark;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_unpark                # -- Begin function _xtc_simd_unpark
	.p2align	4, 0x90
_xtc_simd_unpark:                       # @_xtc_simd_unpark
# %bb.0:
	push	rsi
	sub	rsp, 48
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
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB21_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	movabs	r8, 2305843009213693950
	.p2align	4, 0x90
.LBB21_6:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rax + rsi]
	mov	r10, r9
	shr	r10
	and	r9, r8
	cmp	qword ptr [rdx + 8*r9], rcx
	lea	r9, [r10 + 1]
	cmova	rax, r10
	cmovbe	rsi, r9
	cmp	rsi, rax
	jb	.LBB21_6
# %bb.7:
	test	rsi, rsi
	jne	.LBB21_8
	jmp	.LBB21_11
.LBB21_4:
	xor	esi, esi
	test	rsi, rsi
	je	.LBB21_11
.LBB21_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	rsi
	mov	r8, rsi
	shl	r8, 4
	cmp	qword ptr [rax + r8], rcx
	jne	.LBB21_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rdx + rsi], 2
	je	.LBB21_11
# %bb.10:
	mov	rdx, qword ptr [rax + r8 + 8]
	sub	rdx, qword ptr [rax + r8]
	add	rdx, 16383
	and	rdx, -16384
	mov	dword ptr [rsp + 44], 0
	lea	r9, [rsp + 44]
	mov	r8d, 4
	call	VirtualProtect
	mov	rax, qword ptr [rip + xt_simd_flag]
	and	byte ptr [rax + rsi], -3
.LBB21_11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB21_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB21_13:
	add	rsp, 48
	pop	rsi
	ret
                                        # -- End function
	.def	_xtc_simd_unwatch;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_unwatch               # -- Begin function _xtc_simd_unwatch
	.p2align	4, 0x90
_xtc_simd_unwatch:                      # @_xtc_simd_unwatch
# %bb.0:
	sub	rsp, 40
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
	mov	rdx, qword ptr [rip + xt_simd_n]
	test	rdx, rdx
	je	.LBB22_4
# %bb.5:
	mov	r8, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	r9, 2305843009213693950
	.p2align	4, 0x90
.LBB22_6:                               # =>This Inner Loop Header: Depth=1
	lea	r10, [rdx + rax]
	mov	r11, r10
	shr	r11
	and	r10, r9
	cmp	qword ptr [r8 + 8*r10], rcx
	lea	r10, [r11 + 1]
	cmova	rdx, r11
	cmovbe	rax, r10
	cmp	rax, rdx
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
	mov	r8, qword ptr [rip + xt_simd_tab]
	dec	rax
	mov	r9, rax
	shl	r9, 4
	cmp	qword ptr [r8 + r9], rcx
	jne	.LBB22_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	movzx	r10d, byte ptr [rdx + rax]
	test	r10b, 1
	je	.LBB22_11
# %bb.10:
	and	r10b, -2
	mov	byte ptr [rdx + rax], r10b
	mov	rdx, qword ptr [r8 + r9 + 8]
	sub	rdx, qword ptr [r8 + r9]
	add	rdx, 16383
	and	rdx, -16384
	mov	dword ptr [rsp + 36], 0
	lea	r9, [rsp + 36]
	mov	r8d, 4
	call	VirtualProtect
.LBB22_11:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB22_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB22_13:
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xtc_simd_dirty;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_dirty                 # -- Begin function _xtc_simd_dirty
	.p2align	4, 0x90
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
	mov	r8, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	movabs	r9, 2305843009213693950
	.p2align	4, 0x90
.LBB23_6:                               # =>This Inner Loop Header: Depth=1
	lea	r10, [rax + rdx]
	mov	r11, r10
	shr	r11
	and	r10, r9
	cmp	qword ptr [r8 + 8*r10], rcx
	lea	r10, [r11 + 1]
	cmova	rax, r11
	cmovbe	rdx, r10
	cmp	rdx, rax
	jb	.LBB23_6
	jmp	.LBB23_7
.LBB23_4:
	xor	edx, edx
.LBB23_7:
	mov	eax, 1
	test	rdx, rdx
	je	.LBB23_10
# %bb.8:
	mov	r8, qword ptr [rip + xt_simd_tab]
	dec	rdx
	mov	r9, rdx
	shl	r9, 4
	cmp	qword ptr [r8 + r9], rcx
	jne	.LBB23_10
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	eax, byte ptr [rax + rdx]
	not	eax
	and	eax, 1
.LBB23_10:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB23_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB23_12:
	ret
                                        # -- End function
	.def	_xtc_twin_set;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_twin_set                   # -- Begin function _xtc_twin_set
	.p2align	4, 0x90
_xtc_twin_set:                          # @_xtc_twin_set
# %bb.0:
	xor	eax, eax
	test	ecx, ecx
	sete	al
	mov	dword ptr [rip + xt_twin_off], eax
	ret
                                        # -- End function
	.def	_xtc_alloc_aligned;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_alloc_aligned              # -- Begin function _xtc_alloc_aligned
	.p2align	4, 0x90
_xtc_alloc_aligned:                     # @_xtc_alloc_aligned
# %bb.0:
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	xt_alloc_aligned;
	.scl	3;
	.type	32;
	.endef
	.p2align	4, 0x90                         # -- Begin function xt_alloc_aligned
xt_alloc_aligned:                       # @xt_alloc_aligned
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rsi
	push	rdi
	push	rbp
	push	rbx
	sub	rsp, 72
	mov	r13, r8
	mov	r14, rdx
	mov	rbx, rcx
	test	rdx, rdx
	je	.LBB26_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r14
	cmp	rax, rbx
	jae	.LBB26_3
# %bb.2:
	mov	dword ptr [rsp + 60], 0
	mov	ecx, -12
	mov	esi, r9d
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_size_check.msg]
	lea	r9, [rsp + 60]
	mov	rcx, rax
	mov	r8d, 38
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
	mov	r9d, esi
.LBB26_3:
	mov	rbp, r14
	imul	rbp, rbx
	cmp	rbp, 17
	mov	r15d, 16
	cmovae	r15, rbp
	add	r15, 16383
	and	r15, -16384
	xor	r12d, r12d
	test	r9d, r9d
	je	.LBB26_14
# %bb.4:
	cmp	dword ptr [rip + xt_twin_off], 0
	jne	.LBB26_14
# %bb.5:
	lea	rdi, [r15 + 16384]
	mov	r9, rdi
	shr	r9, 32
	mov	dword ptr [rsp + 32], edi
	mov	qword ptr [rsp + 40], 0
	xor	r12d, r12d
	mov	rcx, -1
	xor	edx, edx
	mov	r8d, 4
                                        # kill: def $r9d killed $r9d killed $r9
	call	CreateFileMappingA
	test	rax, rax
	je	.LBB26_14
# %bb.6:
	mov	rsi, rax
	mov	qword ptr [rsp + 64], r13       # 8-byte Spill
	mov	qword ptr [rsp + 32], rdi
	xor	r13d, r13d
	mov	rcx, rax
	mov	edx, 6
	xor	r8d, r8d
	xor	r9d, r9d
	call	MapViewOfFile
	mov	r12, rax
	test	rax, rax
	je	.LBB26_8
# %bb.7:
	mov	qword ptr [rsp + 32], rdi
	mov	rcx, rsi
	mov	edx, 6
	xor	r8d, r8d
	xor	r9d, r9d
	call	MapViewOfFile
	mov	r13, rax
.LBB26_8:
	test	r13, r13
	je	.LBB26_9
# %bb.12:
	mov	dword ptr [r12], 1313429332
	mov	qword ptr [r12 + 8], rsi
	mov	qword ptr [r12 + 16], r13
	jmp	.LBB26_13
.LBB26_9:
	test	r12, r12
	je	.LBB26_11
# %bb.10:
	mov	rcx, r12
	call	UnmapViewOfFile
.LBB26_11:
	mov	rcx, rsi
	call	CloseHandle
	xor	r12d, r12d
.LBB26_13:
	mov	r13, qword ptr [rsp + 64]       # 8-byte Reload
.LBB26_14:
	mov	rax, r12
	or	rax, 1
	lea	rsi, [r12 + 16384]
	test	r12, r12
	cmove	rax, r12
	cmove	rsi, r12
	jne	.LBB26_18
# %bb.15:
	call	GetProcessHeap
	add	r15, 16440
	mov	rcx, rax
	mov	edx, 8
	mov	r8, r15
	call	HeapAlloc
	test	rax, rax
	je	.LBB26_16
# %bb.17:
	mov	rsi, rax
	add	rax, 8
	add	rsi, 16439
	and	rsi, -16384
.LBB26_18:
	movabs	rcx, 5776887619
	mov	qword ptr [rsi - 8], rcx
	mov	qword ptr [rsi - 40], r14
	mov	qword ptr [rsi - 32], rbx
	mov	qword ptr [rsi - 24], r13
	mov	qword ptr [rsi - 16], 0
	mov	qword ptr [rsi - 48], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB26_21
	.p2align	4, 0x90
.LBB26_19:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB26_20 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB26_21
.LBB26_20:                              #   Parent Loop BB26_19 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB26_20
	jmp	.LBB26_19
.LBB26_21:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB26_41
# %bb.22:
	lea	rcx, [rax + rax]
	test	rax, rax
	mov	r12d, 64
	cmovne	r12, rcx
	mov	rdi, r12
	shl	rdi, 4
	call	GetProcessHeap
	or	rdi, 8
	mov	rcx, rax
	mov	edx, 8
	mov	r8, rdi
	call	HeapAlloc
	mov	r14, rax
	lea	rbx, [rax + 8]
	test	rax, rax
	setne	r13b
	cmove	rbx, rax
	call	GetProcessHeap
	lea	r8, [r12 + 8]
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rdi, [rax + 8]
	test	rax, rax
	setne	r15b
	cmove	rdi, rax
	and	r15b, r13b
	cmp	r15b, 1
	jne	.LBB26_34
# %bb.23:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB26_26
# %bb.24:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	r8d, r8d
	.p2align	4, 0x90
.LBB26_25:                              # =>This Inner Loop Header: Depth=1
	mov	r9, qword ptr [rdx + 8*r8]
	mov	qword ptr [rbx + 8*r8], r9
	inc	r8
	cmp	rcx, r8
	jne	.LBB26_25
.LBB26_26:
	test	rax, rax
	je	.LBB26_29
# %bb.27:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB26_28:                              # =>This Inner Loop Header: Depth=1
	movzx	r8d, byte ptr [rcx + rdx]
	mov	byte ptr [rdi + rdx], r8b
	inc	rdx
	cmp	rax, rdx
	jne	.LBB26_28
.LBB26_29:
	mov	r14, qword ptr [rip + xt_simd_tab]
	test	r14, r14
	je	.LBB26_31
# %bb.30:
	call	GetProcessHeap
	add	r14, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, r14
	call	HeapFree
.LBB26_31:
	mov	r14, qword ptr [rip + xt_simd_flag]
	test	r14, r14
	je	.LBB26_33
# %bb.32:
	call	GetProcessHeap
	add	r14, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, r14
	call	HeapFree
.LBB26_33:
	mov	qword ptr [rip + xt_simd_tab], rbx
	mov	qword ptr [rip + xt_simd_flag], rdi
	mov	qword ptr [rip + xt_simd_cap], r12
	jmp	.LBB26_40
.LBB26_34:
	test	r14, r14
	je	.LBB26_36
# %bb.35:
	mov	r14, rax
	call	GetProcessHeap
	add	rbx, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rbx
	call	HeapFree
	mov	rax, r14
.LBB26_36:
	test	rax, rax
	je	.LBB26_38
# %bb.37:
	call	GetProcessHeap
	add	rdi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rdi
	call	HeapFree
.LBB26_38:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB26_40
# %bb.39:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB26_40:
	test	r15b, r15b
	je	.LBB26_50
.LBB26_41:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB26_42
# %bb.43:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	r8, 2305843009213693950
	mov	r9, rax
	.p2align	4, 0x90
.LBB26_44:                              # =>This Inner Loop Header: Depth=1
	lea	r10, [r9 + rcx]
	mov	r11, r10
	shr	r11
	and	r10, r8
	cmp	qword ptr [rdx + 8*r10], rsi
	lea	r10, [r11 + 1]
	cmova	r9, r11
	cmovbe	rcx, r10
	cmp	rcx, r9
	jb	.LBB26_44
# %bb.45:
	cmp	rax, rcx
	ja	.LBB26_46
	jmp	.LBB26_48
.LBB26_42:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB26_48
.LBB26_46:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	r9, rax
	shl	r9, 4
	add	r9, qword ptr [rip + xt_simd_tab]
	mov	r8, rax
	.p2align	4, 0x90
.LBB26_47:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [r9 - 16]
	movups	xmmword ptr [r9], xmm0
	add	r9, -16
	movzx	r10d, byte ptr [rdx + r8 - 1]
	mov	byte ptr [rdx + r8], r10b
	dec	r8
	cmp	r8, rcx
	ja	.LBB26_47
.LBB26_48:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	r8, rcx
	shl	r8, 4
	mov	qword ptr [rdx + r8], rsi
	add	rbp, rsi
	mov	qword ptr [rdx + r8 + 8], rbp
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	byte ptr [rdx + rcx], 0
	inc	rax
	mov	qword ptr [rip + xt_simd_n], rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB26_50
# %bb.49:
	mov	dword ptr [rip + xt_rt_spin], 0
	jmp	.LBB26_50
.LBB26_16:
	xor	esi, esi
.LBB26_50:
	mov	rax, rsi
	add	rsp, 72
	pop	rbx
	pop	rbp
	pop	rdi
	pop	rsi
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
                                        # -- End function
	.def	_xtc_alloc_pages;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_alloc_pages                # -- Begin function _xtc_alloc_pages
	.p2align	4, 0x90
_xtc_alloc_pages:                       # @_xtc_alloc_pages
# %bb.0:
	mov	edx, 1
	xor	r8d, r8d
	xor	r9d, r9d
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_alloc_line;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_alloc_line                 # -- Begin function _xtc_alloc_line
	.p2align	4, 0x90
_xtc_alloc_line:                        # @_xtc_alloc_line
# %bb.0:
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 48
	mov	rdi, rdx
	mov	rsi, rcx
	test	rdx, rdx
	je	.LBB28_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	rdi
	cmp	rax, rsi
	jae	.LBB28_3
# %bb.2:
	mov	dword ptr [rsp + 44], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_size_check.msg]
	lea	r9, [rsp + 44]
	mov	rcx, rax
	mov	r8d, 38
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
.LBB28_3:
	mov	rbx, rdi
	imul	rbx, rsi
	call	GetProcessHeap
	add	rbx, 120
	mov	rcx, rax
	mov	edx, 8
	mov	r8, rbx
	call	HeapAlloc
	test	rax, rax
	je	.LBB28_4
# %bb.5:
	lea	rcx, [rax + 8]
	add	rax, 119
	and	rax, -64
	movabs	rdx, 5776887619
	mov	qword ptr [rax - 8], rdx
	mov	qword ptr [rax - 40], rdi
	mov	qword ptr [rax - 32], rsi
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax - 24], xmm0
	mov	qword ptr [rax - 48], rcx
	jmp	.LBB28_6
.LBB28_4:
	xor	eax, eax
.LBB28_6:
	add	rsp, 48
	pop	rbx
	pop	rdi
	pop	rsi
	ret
                                        # -- End function
	.def	_xtc_new_simd_u8;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_u8                # -- Begin function _xtc_new_simd_u8
	.p2align	4, 0x90
_xtc_new_simd_u8:                       # @_xtc_new_simd_u8
# %bb.0:
	mov	edx, 1
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_i8;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_i8                # -- Begin function _xtc_new_simd_i8
	.p2align	4, 0x90
_xtc_new_simd_i8:                       # @_xtc_new_simd_i8
# %bb.0:
	mov	edx, 1
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_bool;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_bool              # -- Begin function _xtc_new_simd_bool
	.p2align	4, 0x90
_xtc_new_simd_bool:                     # @_xtc_new_simd_bool
# %bb.0:
	mov	edx, 1
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_u16;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_u16               # -- Begin function _xtc_new_simd_u16
	.p2align	4, 0x90
_xtc_new_simd_u16:                      # @_xtc_new_simd_u16
# %bb.0:
	mov	edx, 2
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_i16;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_i16               # -- Begin function _xtc_new_simd_i16
	.p2align	4, 0x90
_xtc_new_simd_i16:                      # @_xtc_new_simd_i16
# %bb.0:
	mov	edx, 2
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_u32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_u32               # -- Begin function _xtc_new_simd_u32
	.p2align	4, 0x90
_xtc_new_simd_u32:                      # @_xtc_new_simd_u32
# %bb.0:
	mov	edx, 4
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_i32               # -- Begin function _xtc_new_simd_i32
	.p2align	4, 0x90
_xtc_new_simd_i32:                      # @_xtc_new_simd_i32
# %bb.0:
	mov	edx, 4
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_float;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_float             # -- Begin function _xtc_new_simd_float
	.p2align	4, 0x90
_xtc_new_simd_float:                    # @_xtc_new_simd_float
# %bb.0:
	mov	edx, 4
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_u64;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_u64               # -- Begin function _xtc_new_simd_u64
	.p2align	4, 0x90
_xtc_new_simd_u64:                      # @_xtc_new_simd_u64
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_i64;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_i64               # -- Begin function _xtc_new_simd_i64
	.p2align	4, 0x90
_xtc_new_simd_i64:                      # @_xtc_new_simd_i64
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_double;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_double            # -- Begin function _xtc_new_simd_double
	.p2align	4, 0x90
_xtc_new_simd_double:                   # @_xtc_new_simd_double
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_pointer;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_pointer           # -- Begin function _xtc_new_simd_pointer
	.p2align	4, 0x90
_xtc_new_simd_pointer:                  # @_xtc_new_simd_pointer
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_simd_string;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_simd_string            # -- Begin function _xtc_new_simd_string
	.p2align	4, 0x90
_xtc_new_simd_string:                   # @_xtc_new_simd_string
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
                                        # -- End function
	.def	_xtc_new_u8;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_u8                     # -- Begin function _xtc_new_u8
	.p2align	4, 0x90
_xtc_new_u8:                            # @_xtc_new_u8
# %bb.0:
	mov	edx, 1
	cmp	rcx, 65536
	jb	.LBB42_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB42_1:
	cmp	rcx, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_i8;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_i8                     # -- Begin function _xtc_new_i8
	.p2align	4, 0x90
_xtc_new_i8:                            # @_xtc_new_i8
# %bb.0:
	mov	edx, 1
	cmp	rcx, 65536
	jb	.LBB43_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB43_1:
	cmp	rcx, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_u16;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_u16                    # -- Begin function _xtc_new_u16
	.p2align	4, 0x90
_xtc_new_u16:                           # @_xtc_new_u16
# %bb.0:
	lea	rax, [rcx + rcx]
	mov	edx, 2
	cmp	rax, 65536
	jb	.LBB44_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB44_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_i16;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_i16                    # -- Begin function _xtc_new_i16
	.p2align	4, 0x90
_xtc_new_i16:                           # @_xtc_new_i16
# %bb.0:
	lea	rax, [rcx + rcx]
	mov	edx, 2
	cmp	rax, 65536
	jb	.LBB45_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB45_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_u32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_u32                    # -- Begin function _xtc_new_u32
	.p2align	4, 0x90
_xtc_new_u32:                           # @_xtc_new_u32
# %bb.0:
	lea	rax, [4*rcx]
	mov	edx, 4
	cmp	rax, 65536
	jb	.LBB46_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB46_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_i32                    # -- Begin function _xtc_new_i32
	.p2align	4, 0x90
_xtc_new_i32:                           # @_xtc_new_i32
# %bb.0:
	lea	rax, [4*rcx]
	mov	edx, 4
	cmp	rax, 65536
	jb	.LBB47_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB47_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_pointer;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_pointer                # -- Begin function _xtc_new_pointer
	.p2align	4, 0x90
_xtc_new_pointer:                       # @_xtc_new_pointer
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_u64;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_u64                    # -- Begin function _xtc_new_u64
	.p2align	4, 0x90
_xtc_new_u64:                           # @_xtc_new_u64
# %bb.0:
	lea	rax, [8*rcx]
	mov	edx, 8
	cmp	rax, 65536
	jb	.LBB49_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB49_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_i64;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_i64                    # -- Begin function _xtc_new_i64
	.p2align	4, 0x90
_xtc_new_i64:                           # @_xtc_new_i64
# %bb.0:
	lea	rax, [8*rcx]
	mov	edx, 8
	cmp	rax, 65536
	jb	.LBB50_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB50_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_bool;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_bool                   # -- Begin function _xtc_new_bool
	.p2align	4, 0x90
_xtc_new_bool:                          # @_xtc_new_bool
# %bb.0:
	mov	edx, 1
	cmp	rcx, 65536
	jb	.LBB51_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB51_1:
	cmp	rcx, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_float;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_float                  # -- Begin function _xtc_new_float
	.p2align	4, 0x90
_xtc_new_float:                         # @_xtc_new_float
# %bb.0:
	lea	rax, [4*rcx]
	mov	edx, 4
	cmp	rax, 65536
	jb	.LBB52_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB52_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_double;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_double                 # -- Begin function _xtc_new_double
	.p2align	4, 0x90
_xtc_new_double:                        # @_xtc_new_double
# %bb.0:
	lea	rax, [8*rcx]
	mov	edx, 8
	cmp	rax, 65536
	jb	.LBB53_1
# %bb.3:
	xor	r8d, r8d
	mov	r9d, 1
	jmp	xt_alloc_aligned                # TAILCALL
.LBB53_1:
	cmp	rax, 1024
	jae	_xtc_alloc_line                 # TAILCALL
# %bb.2:
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_new_string;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_new_string                 # -- Begin function _xtc_new_string
	.p2align	4, 0x90
_xtc_new_string:                        # @_xtc_new_string
# %bb.0:
	mov	edx, 8
	xor	r8d, r8d
	jmp	_xtc_alloc                      # TAILCALL
                                        # -- End function
	.def	_xtc_count;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_count                      # -- Begin function _xtc_count
	.p2align	4, 0x90
_xtc_count:                             # @_xtc_count
# %bb.0:
	mov	eax, dword ptr [rcx - 32]
	ret
                                        # -- End function
	.def	_xtc_block_note;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_block_note                 # -- Begin function _xtc_block_note
	.p2align	4, 0x90
_xtc_block_note:                        # @_xtc_block_note
# %bb.0:
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 40
	mov	rsi, qword ptr [rip + xt_btab]
	test	rsi, rsi
	jne	.LBB56_6
# %bb.1:
	mov	r14, rcx
	call	GetProcessHeap
	mov	r8d, 524296
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	mov	rdi, rax
	lea	rsi, [rax + 8]
	test	rax, rax
	cmove	rsi, rax
	je	.LBB56_2
# %bb.3:
	xor	eax, eax
	lock		cmpxchg	qword ptr [rip + xt_btab], rsi
	je	.LBB56_5
# %bb.4:
	mov	rbx, rax
	call	GetProcessHeap
	add	rsi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rsi
	call	HeapFree
	mov	rsi, rbx
	jmp	.LBB56_5
.LBB56_2:
	xor	esi, esi
.LBB56_5:
	mov	rcx, r14
	test	rdi, rdi
	je	.LBB56_10
.LBB56_6:
	mov	rdx, qword ptr [rcx - 40]
	imul	rdx, qword ptr [rcx - 32]
	mov	rax, rcx
	shr	rax, 16
	xor	r8d, r8d
	sub	rdx, 1
	cmovae	r8, rdx
	movabs	rdx, -7046029254386353131
	add	r8, rcx
	shr	r8, 16
	sub	r8, rax
	setb	r9b
	cmp	r8, 4096
	setb	r10b
	imul	rax, rdx
	mov	r11, rax
	shr	r11, 48
	mov	r11, qword ptr [rsi + 8*r11]
	cmp	r11, rcx
	je	.LBB56_10
# %bb.7:
	and	r10b, r9b
	jne	.LBB56_10
# %bb.8:
	cmp	r8, 4095
	mov	r9d, 4095
	cmovb	r9, r8
	not	r9
	.p2align	4, 0x90
.LBB56_9:                               # =>This Inner Loop Header: Depth=1
	mov	r8, rax
	shr	r8, 48
	mov	qword ptr [rsi + 8*r8], rcx
	add	rax, rdx
	inc	r9
	jne	.LBB56_9
.LBB56_10:
	add	rsp, 40
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	ret
                                        # -- End function
	.def	_xtc_block_find;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_block_find                 # -- Begin function _xtc_block_find
	.p2align	4, 0x90
_xtc_block_find:                        # @_xtc_block_find
# %bb.0:
	mov	rax, qword ptr [rip + xt_btab]
	test	rax, rax
	je	.LBB57_4
# %bb.1:
	mov	rdx, rcx
	shr	rdx, 16
	movabs	r8, -7046029254386353131
	imul	r8, rdx
	shr	r8, 48
	mov	rdx, qword ptr [rax + 8*r8]
	lea	rax, [rdx - 1]
	cmp	rax, rcx
	jae	.LBB57_4
# %bb.2:
	sub	rcx, rdx
	mov	r8, qword ptr [rdx - 40]
	imul	r8, qword ptr [rdx - 32]
	xor	eax, eax
	cmp	rcx, r8
	cmovbe	rax, rdx
	ret
.LBB57_4:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xtc_arena_init;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_arena_init                 # -- Begin function _xtc_arena_init
	.p2align	4, 0x90
_xtc_arena_init:                        # @_xtc_arena_init
# %bb.0:
	sub	rsp, 40
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB58_3
	.p2align	4, 0x90
.LBB58_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB58_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB58_3
.LBB58_2:                               #   Parent Loop BB58_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB58_2
	jmp	.LBB58_1
.LBB58_3:
	call	xt_arena_reserve
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB58_5
# %bb.4:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB58_5:
	add	rsp, 40
	ret
                                        # -- End function
	.def	xt_arena_reserve;
	.scl	3;
	.type	32;
	.endef
	.p2align	4, 0x90                         # -- Begin function xt_arena_reserve
xt_arena_reserve:                       # @xt_arena_reserve
# %bb.0:
	push	r15
	push	r14
	push	r12
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 88
	mov	ebx, 1
	cmp	qword ptr [rip + xt_arena], 0
	jne	.LBB59_28
# %bb.1:
	lea	rcx, [rip + .L.str]
	lea	rdx, [rip + xt_env.buf]
	mov	r8d, 32
	call	GetEnvironmentVariableA
	add	eax, -32
	cmp	eax, -31
	jb	.LBB59_7
# %bb.3:
	movzx	eax, byte ptr [rip + xt_env.buf]
	lea	ecx, [rax - 48]
	cmp	cl, 9
	ja	.LBB59_7
# %bb.4:
	lea	rcx, [rip + xt_env.buf+1]
	xor	r15d, r15d
	.p2align	4, 0x90
.LBB59_5:                               # =>This Inner Loop Header: Depth=1
	lea	rdx, [r15 + 4*r15]
	add	al, -48
	movzx	eax, al
	lea	r15, [rax + 2*rdx]
	movzx	eax, byte ptr [rcx]
	lea	edx, [rax - 48]
	inc	rcx
	cmp	dl, 10
	jb	.LBB59_5
# %bb.6:
	add	r15, 4095
	and	r15, -4096
	jmp	.LBB59_8
.LBB59_7:
	xor	r15d, r15d
.LBB59_8:
	lea	rax, [r15 - 1]
	cmp	rax, 1610612735
	mov	edi, 1610612736
	cmovb	rdi, r15
	mov	ebx, 268435456
	mov	ecx, 268435456
	mov	rdx, rdi
	mov	r8d, 8192
	mov	r9d, 1
	call	VirtualAlloc
	xor	r14d, r14d
	cmp	rax, 1
	sbb	r14, r14
	or	r14, rax
	cmp	r14, -1
	je	.LBB59_11
# %bb.9:
	cmp	r14, 268435456
	je	.LBB59_25
# %bb.10:
	mov	rcx, r14
	xor	edx, edx
	mov	r8d, 32768
	call	VirtualFree
.LBB59_11:
	xor	esi, esi
	lea	rdi, [rsp + 32]
	mov	r12d, 1879048192
	xor	r14d, r14d
	jmp	.LBB59_14
	.p2align	4, 0x90
.LBB59_12:                              #   in Loop: Header=BB59_14 Depth=1
	add	rax, rcx
	mov	cl, 1
	mov	rbx, rax
.LBB59_13:                              #   in Loop: Header=BB59_14 Depth=1
	test	cl, cl
	je	.LBB59_21
.LBB59_14:                              # =>This Inner Loop Header: Depth=1
	cmp	rbx, 1879048191
	ja	.LBB59_21
# %bb.15:                               #   in Loop: Header=BB59_14 Depth=1
	mov	r8d, 48
	mov	rcx, rbx
	mov	rdx, rdi
	call	VirtualQuery
	test	rax, rax
	je	.LBB59_20
# %bb.16:                               #   in Loop: Header=BB59_14 Depth=1
	mov	rax, qword ptr [rsp + 56]
	test	rax, rax
	setne	cl
	je	.LBB59_13
# %bb.17:                               #   in Loop: Header=BB59_14 Depth=1
	mov	rcx, qword ptr [rsp + 32]
	cmp	dword ptr [rsp + 64], 65536
	jne	.LBB59_12
# %bb.18:                               #   in Loop: Header=BB59_14 Depth=1
	cmp	rcx, 268435457
	mov	edx, 268435456
	cmovae	rdx, rcx
	lea	r8, [rax + rcx]
	cmp	r8, 1879048192
	cmovae	r8, r12
	add	rdx, 65535
	and	rdx, -65536
	and	r8d, 2147418112
	sub	r8, rdx
	jbe	.LBB59_12
# %bb.19:                               #   in Loop: Header=BB59_14 Depth=1
	cmp	r8, r14
	cmova	rsi, rdx
	cmova	r14, r8
	jmp	.LBB59_12
	.p2align	4, 0x90
.LBB59_20:                              #   in Loop: Header=BB59_14 Depth=1
	xor	ecx, ecx
	jmp	.LBB59_13
.LBB59_21:
	xor	ebx, ebx
	cmp	r14, 16777216
	jb	.LBB59_28
# %bb.22:
	cmp	r15, r14
	mov	rdi, r14
	cmovb	rdi, r15
	test	r15, r15
	cmove	rdi, r14
	mov	rcx, rsi
	mov	rdx, rdi
	mov	r8d, 8192
	mov	r9d, 1
	call	VirtualAlloc
	xor	ebx, ebx
	cmp	rax, 1
	mov	r14d, 0
	sbb	r14, r14
	or	r14, rax
	cmp	r14, rsi
	je	.LBB59_25
# %bb.23:
	cmp	r14, -1
	je	.LBB59_28
# %bb.24:
	xor	ebx, ebx
	jmp	.LBB59_26
.LBB59_25:
	mov	rdx, rdi
	shr	rdx, 10
	and	rdx, -4
	xor	ebx, ebx
	xor	ecx, ecx
	mov	r8d, 12288
	mov	r9d, 4
	call	VirtualAlloc
	lea	rcx, [rax + 1]
	cmp	rcx, 1
	ja	.LBB59_27
.LBB59_26:
	mov	rcx, r14
	xor	edx, edx
	mov	r8d, 32768
	call	VirtualFree
	jmp	.LBB59_28
.LBB59_27:
	mov	qword ptr [rip + xt_aspan], rdi
	mov	qword ptr [rip + xt_amap], rax
	mov	qword ptr [rip + xt_arena], r14
	mov	ebx, 1
.LBB59_28:
	mov	eax, ebx
	add	rsp, 88
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r12
	pop	r14
	pop	r15
	ret
                                        # -- End function
	.def	_xtc_alloc_classarray;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_alloc_classarray           # -- Begin function _xtc_alloc_classarray
	.p2align	4, 0x90
_xtc_alloc_classarray:                  # @_xtc_alloc_classarray
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rsi
	push	rdi
	push	rbp
	push	rbx
	sub	rsp, 72
	mov	rbx, r8
	mov	r15, rdx
	mov	r12, rcx
	test	rdx, rdx
	je	.LBB60_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r15
	cmp	rax, r12
	jae	.LBB60_3
# %bb.2:
	mov	dword ptr [rsp + 68], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_size_check.msg]
	lea	r9, [rsp + 68]
	mov	rcx, rax
	mov	r8d, 38
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
.LBB60_3:
	mov	rax, r15
	imul	rax, r12
	cmp	rax, 17
	mov	esi, 16
	cmovae	rsi, rax
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB60_6
	.p2align	4, 0x90
.LBB60_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB60_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB60_6
.LBB60_5:                               #   Parent Loop BB60_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB60_5
	jmp	.LBB60_4
.LBB60_6:
	call	xt_arena_reserve
	test	eax, eax
	je	.LBB60_21
# %bb.7:
	lea	rax, [rsi + 40]
	cmp	rax, 2048
	ja	.LBB60_22
# %bb.8:
	xor	ecx, ecx
	cmp	rax, 17
	jb	.LBB60_11
# %bb.9:
	xor	ecx, ecx
	mov	edx, 16
	.p2align	4, 0x90
.LBB60_10:                              # =>This Inner Loop Header: Depth=1
	add	rdx, rdx
	inc	ecx
	cmp	rdx, rax
	jb	.LBB60_10
.LBB60_11:
	mov	r14d, 16
	shl	r14, cl
	movsxd	r13, ecx
	lea	rbp, [rip + xt_afree]
	cmp	qword ptr [rbp + 8*r13], 0
	jne	.LBB60_58
# %bb.12:
	mov	qword ptr [rsp + 40], r12       # 8-byte Spill
	mov	qword ptr [rsp + 48], r15       # 8-byte Spill
	mov	qword ptr [rsp + 56], rbx       # 8-byte Spill
	mov	r12, qword ptr [rip + xt_aruns]
	test	r12, r12
	sete	sil
	je	.LBB60_43
# %bb.13:
	lea	rbx, [rip + xt_aruns]
	xor	esi, esi
                                        # implicit-def: $r15
	.p2align	4, 0x90
.LBB60_14:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [r12 + 8]
	test	rdi, rdi
	je	.LBB60_19
# %bb.15:                               #   in Loop: Header=BB60_14 Depth=1
	cmp	rdi, 1
	jne	.LBB60_17
# %bb.16:                               #   in Loop: Header=BB60_14 Depth=1
	mov	rax, qword ptr [r12]
	jmp	.LBB60_18
	.p2align	4, 0x90
.LBB60_17:                              #   in Loop: Header=BB60_14 Depth=1
	lea	rax, [r12 + 4096]
	lea	rcx, [rdi - 1]
	mov	qword ptr [r12 + 4104], rcx
	mov	rcx, qword ptr [r12]
	mov	qword ptr [r12 + 4096], rcx
.LBB60_18:                              #   in Loop: Header=BB60_14 Depth=1
	mov	qword ptr [rbx], rax
	mov	r8d, 4096
	mov	rcx, r12
	xor	edx, edx
	call	memset
	mov	r15, r12
.LBB60_19:                              #   in Loop: Header=BB60_14 Depth=1
	test	rdi, rdi
	jne	.LBB60_44
# %bb.20:                               #   in Loop: Header=BB60_14 Depth=1
	mov	rbx, qword ptr [rbx]
	mov	r12, qword ptr [rbx]
	test	r12, r12
	sete	sil
	jne	.LBB60_14
	jmp	.LBB60_44
.LBB60_22:
	mov	qword ptr [rsp + 40], r12       # 8-byte Spill
	mov	qword ptr [rsp + 48], r15       # 8-byte Spill
	mov	qword ptr [rsp + 56], rbx       # 8-byte Spill
	add	rsi, 4135
	mov	r13, rsi
	shr	r13, 12
	mov	r15, qword ptr [rip + xt_aruns]
	test	r15, r15
	sete	bpl
	je	.LBB60_33
# %bb.23:
	mov	r12, rsi
	and	r12, -4096
	cmp	r12, 1
	mov	r14, r12
	adc	r14, 0
	lea	rbx, [rip + xt_aruns]
	xor	ebp, ebp
                                        # implicit-def: $rax
	.p2align	4, 0x90
.LBB60_24:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [r15 + 8]
	mov	rcx, rdi
	sub	rcx, r13
	jb	.LBB60_31
# %bb.25:                               #   in Loop: Header=BB60_24 Depth=1
	jbe	.LBB60_27
# %bb.26:                               #   in Loop: Header=BB60_24 Depth=1
	lea	rax, [r15 + r12]
	mov	qword ptr [r15 + r12 + 8], rcx
	mov	rcx, qword ptr [r15]
	mov	qword ptr [r15 + r12], rcx
	jmp	.LBB60_28
	.p2align	4, 0x90
.LBB60_27:                              #   in Loop: Header=BB60_24 Depth=1
	mov	rax, qword ptr [r15]
.LBB60_28:                              #   in Loop: Header=BB60_24 Depth=1
	mov	qword ptr [rbx], rax
	cmp	rsi, 4096
	jb	.LBB60_30
# %bb.29:                               #   in Loop: Header=BB60_24 Depth=1
	mov	rcx, r15
	xor	edx, edx
	mov	r8, r14
	call	memset
.LBB60_30:                              #   in Loop: Header=BB60_24 Depth=1
	mov	rax, r15
.LBB60_31:                              #   in Loop: Header=BB60_24 Depth=1
	cmp	rdi, r13
	jae	.LBB60_34
# %bb.32:                               #   in Loop: Header=BB60_24 Depth=1
	mov	rbx, qword ptr [rbx]
	mov	r15, qword ptr [rbx]
	test	r15, r15
	sete	bpl
	jne	.LBB60_24
	jmp	.LBB60_34
.LBB60_33:
                                        # implicit-def: $rax
.LBB60_34:
	test	bpl, 1
	mov	rbx, qword ptr [rsp + 56]       # 8-byte Reload
	mov	r15, qword ptr [rsp + 48]       # 8-byte Reload
	mov	r12, qword ptr [rsp + 40]       # 8-byte Reload
	je	.LBB60_39
# %bb.35:
	mov	rcx, qword ptr [rip + xt_atop]
	lea	rax, [rcx + r13]
	mov	rdx, qword ptr [rip + xt_aspan]
	shr	rdx, 12
	cmp	rax, rdx
	ja	.LBB60_36
# %bb.37:
	shl	rcx, 12
	add	rcx, qword ptr [rip + xt_arena]
	mov	rdx, rsi
	and	rdx, -4096
	mov	rdi, rcx
	mov	r8d, 4096
	mov	r9d, 4
	call	VirtualAlloc
	test	rax, rax
	je	.LBB60_36
# %bb.38:
	add	qword ptr [rip + xt_atop], r13
	mov	rax, rdi
.LBB60_39:
	test	rax, rax
	je	.LBB60_21
.LBB60_40:
	cmp	rsi, 4096
	jb	.LBB60_61
# %bb.41:
	mov	rdx, rax
	sub	rdx, qword ptr [rip + xt_arena]
	lea	rcx, [rdx + 4095]
	test	rdx, rdx
	cmovns	rcx, rdx
	sar	rcx, 12
	lea	edx, [rcx + 1]
	shl	rcx, 2
	add	rcx, qword ptr [rip + xt_amap]
	xor	r8d, r8d
	.p2align	4, 0x90
.LBB60_42:                              # =>This Inner Loop Header: Depth=1
	mov	dword ptr [rcx + 4*r8], edx
	inc	r8
	cmp	r13, r8
	jne	.LBB60_42
	jmp	.LBB60_61
.LBB60_36:
	xor	eax, eax
	test	rax, rax
	jne	.LBB60_40
.LBB60_21:
	xor	eax, eax
	jmp	.LBB60_61
.LBB60_43:
                                        # implicit-def: $r15
.LBB60_44:
	test	sil, 1
	mov	rbx, qword ptr [rsp + 56]       # 8-byte Reload
	mov	r12, qword ptr [rsp + 40]       # 8-byte Reload
	je	.LBB60_52
# %bb.45:
	mov	r15, qword ptr [rip + xt_atop]
	lea	rax, [r15 + 1]
	mov	rcx, qword ptr [rip + xt_aspan]
	shr	rcx, 12
	cmp	rax, rcx
	ja	.LBB60_51
# %bb.49:
	shl	r15, 12
	add	r15, qword ptr [rip + xt_arena]
	mov	edx, 4096
	mov	rcx, r15
	mov	r8d, 4096
	mov	r9d, 4
	call	VirtualAlloc
	test	rax, rax
	je	.LBB60_51
# %bb.50:
	inc	qword ptr [rip + xt_atop]
	jmp	.LBB60_52
.LBB60_51:
	xor	r15d, r15d
.LBB60_52:
	test	r15, r15
	je	.LBB60_56
# %bb.53:
	mov	eax, r14d
	or	eax, -2147483648
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rdx, r15
	sub	rdx, qword ptr [rip + xt_arena]
	lea	r8, [rdx + 4095]
	test	rdx, rdx
	cmovns	r8, rdx
	sar	r8, 12
	mov	dword ptr [rcx + 4*r8], eax
	mov	rax, r15
	sub	rax, r14
	mov	ecx, 4096
	.p2align	4, 0x90
.LBB60_54:                              # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax + rcx]
	mov	r8, qword ptr [rbp + 8*r13]
	mov	qword ptr [rax + rcx], r8
	mov	qword ptr [rbp + 8*r13], rdx
	sub	rcx, r14
	jne	.LBB60_54
# %bb.55:
	xor	esi, esi
	jmp	.LBB60_57
.LBB60_56:
	mov	esi, 2
.LBB60_57:
	test	r15, r15
	mov	r15, qword ptr [rsp + 48]       # 8-byte Reload
	je	.LBB60_65
.LBB60_58:
	mov	rax, qword ptr [rbp + 8*r13]
	mov	rcx, qword ptr [rax]
	mov	qword ptr [rbp + 8*r13], rcx
	xor	esi, esi
	cmp	r13d, 59
	ja	.LBB60_60
# %bb.59:
	cmp	r14, 1
	adc	r14, 0
	xor	esi, esi
	mov	rcx, rax
	xor	edx, edx
	mov	r8, r14
	mov	rdi, rax
	call	memset
	mov	rax, rdi
.LBB60_60:
	test	sil, 1
	jne	.LBB60_66
.LBB60_61:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB60_63
# %bb.62:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB60_63:
	test	rax, rax
	je	.LBB60_67
.LBB60_64:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], r15
	mov	qword ptr [rax + 8], r12
	mov	qword ptr [rax + 16], rbx
	mov	qword ptr [rax + 24], 0
	add	rax, 40
	jmp	.LBB60_68
.LBB60_65:
	xor	eax, eax
	test	sil, 1
	je	.LBB60_61
.LBB60_66:
                                        # implicit-def: $rax
	test	rax, rax
	jne	.LBB60_64
.LBB60_67:
	mov	rcx, r12
	mov	rdx, r15
	mov	r8, rbx
	call	_xtc_alloc
.LBB60_68:
	add	rsp, 72
	pop	rbx
	pop	rbp
	pop	rdi
	pop	rsi
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
                                        # -- End function
	.def	_xtc_classarray_block;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_classarray_block           # -- Begin function _xtc_classarray_block
	.p2align	4, 0x90
_xtc_classarray_block:                  # @_xtc_classarray_block
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB61_3
# %bb.1:
	cmp	rax, rcx
	ja	.LBB61_3
# %bb.4:
	mov	rdx, qword ptr [rip + xt_aspan]
	add	rdx, rax
	cmp	rdx, rcx
	jbe	.LBB61_3
# %bb.5:
	mov	rdx, rcx
	sub	rdx, rax
	mov	r8, qword ptr [rip + xt_amap]
	mov	r9, rdx
	shr	r9, 12
	mov	r8d, dword ptr [r8 + 4*r9]
	test	r8, r8
	je	.LBB61_3
# %bb.6:
	test	r8d, r8d
	js	.LBB61_10
# %bb.7:
	dec	r8d
	shl	r8, 12
	add	r8, rax
	mov	rcx, r8
	jmp	.LBB61_11
.LBB61_3:
	xor	ecx, ecx
.LBB61_11:
	lea	rax, [rcx + 40]
	test	rcx, rcx
	cmove	rax, rcx
	ret
.LBB61_10:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rcx
	sub	rax, rdx
	xor	edx, edx
	div	r8
	sub	rcx, rdx
	jmp	.LBB61_11
                                        # -- End function
	.def	_xtc_ca_elem_check;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_ca_elem_check              # -- Begin function _xtc_ca_elem_check
	.p2align	4, 0x90
_xtc_ca_elem_check:                     # @_xtc_ca_elem_check
# %bb.0:
	sub	rsp, 56
	test	rcx, rcx
	je	.LBB62_12
# %bb.1:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB62_10
# %bb.2:
	cmp	rax, rcx
	ja	.LBB62_10
# %bb.5:
	mov	rdx, qword ptr [rip + xt_aspan]
	add	rdx, rax
	cmp	rdx, rcx
	jbe	.LBB62_10
# %bb.6:
	mov	rdx, rcx
	sub	rdx, rax
	mov	r8, qword ptr [rip + xt_amap]
	mov	r9, rdx
	shr	r9, 12
	mov	r8d, dword ptr [r8 + 4*r9]
	test	r8, r8
	je	.LBB62_10
# %bb.7:
	test	r8d, r8d
	js	.LBB62_13
# %bb.8:
	dec	r8d
	shl	r8, 12
	add	r8, rax
	mov	rcx, r8
	test	rcx, rcx
	jne	.LBB62_12
	jmp	.LBB62_11
.LBB62_10:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB62_11
.LBB62_12:
	add	rsp, 56
	ret
.LBB62_13:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rcx
	sub	rax, rdx
	xor	edx, edx
	div	r8
	sub	rcx, rdx
	test	rcx, rcx
	jne	.LBB62_12
.LBB62_11:
	mov	dword ptr [rsp + 52], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + _xtc_ca_elem_check.msg]
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	r8d, 109
	call	WriteFile
	mov	ecx, 134
	call	_xt_exit
	add	rsp, 56
	ret
                                        # -- End function
	.def	_xtc_retain_tagged;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_retain_tagged              # -- Begin function _xtc_retain_tagged
	.p2align	4, 0x90
_xtc_retain_tagged:                     # @_xtc_retain_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB63_9
# %bb.1:
	cmp	rax, rcx
	ja	.LBB63_9
# %bb.4:
	mov	rdx, qword ptr [rip + xt_aspan]
	add	rdx, rax
	cmp	rdx, rcx
	jbe	.LBB63_9
# %bb.5:
	mov	rdx, rcx
	sub	rdx, rax
	mov	r8, qword ptr [rip + xt_amap]
	mov	r9, rdx
	shr	r9, 12
	mov	r8d, dword ptr [r8 + 4*r9]
	test	r8, r8
	je	.LBB63_9
# %bb.6:
	test	r8d, r8d
	js	.LBB63_12
# %bb.7:
	dec	r8d
	shl	r8, 12
	add	r8, rax
	test	r8, r8
	jne	.LBB63_10
.LBB63_13:
	mov	eax, 256
                                        # implicit-def: $rdx
	jmp	.LBB63_14
	.p2align	4, 0x90
.LBB63_16:                              #   in Loop: Header=BB63_14 Depth=1
	mov	rdx, rcx
	cmp	r8d, -1073741825
	jbe	.LBB63_18
.LBB63_17:                              #   in Loop: Header=BB63_14 Depth=1
	dec	eax
	je	.LBB63_19
.LBB63_14:                              # =>This Inner Loop Header: Depth=1
	mov	r8d, dword ptr [rcx - 4]
	cmp	r8d, -1073741824
	jb	.LBB63_16
# %bb.15:                               #   in Loop: Header=BB63_14 Depth=1
	mov	r9d, dword ptr [rcx - 8]
	sub	rcx, r9
	cmp	r8d, -1073741825
	ja	.LBB63_17
.LBB63_18:
	mov	rcx, rdx
.LBB63_19:
	mov	eax, dword ptr [rcx - 4]
	test	eax, eax
	je	.LBB63_22
# %bb.20:
	add	rcx, -4
	jmp	.LBB63_21
.LBB63_9:
	xor	r8d, r8d
	test	r8, r8
	je	.LBB63_13
.LBB63_10:
	mov	eax, dword ptr [r8 + 36]
	test	eax, eax
	je	.LBB63_22
# %bb.11:
	add	r8, 36
	mov	rcx, r8
.LBB63_21:
	lock		inc	dword ptr [rcx]
.LBB63_22:
	ret
.LBB63_12:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rcx
	sub	rax, rdx
	xor	edx, edx
	div	r8
	mov	r8, rcx
	sub	r8, rdx
	test	r8, r8
	jne	.LBB63_10
	jmp	.LBB63_13
                                        # -- End function
	.def	_xtc_retain_fwd;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_retain_fwd                 # -- Begin function _xtc_retain_fwd
	.p2align	4, 0x90
_xtc_retain_fwd:                        # @_xtc_retain_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rdx
	.p2align	4, 0x90
.LBB64_2:                               # =>This Inner Loop Header: Depth=1
	mov	r8d, dword ptr [rcx - 4]
	cmp	r8d, -1073741824
	jb	.LBB64_3
# %bb.4:                                #   in Loop: Header=BB64_2 Depth=1
	mov	r9d, dword ptr [rcx - 8]
	sub	rcx, r9
	cmp	r8d, -1073741825
	ja	.LBB64_1
	jmp	.LBB64_6
	.p2align	4, 0x90
.LBB64_3:                               #   in Loop: Header=BB64_2 Depth=1
	mov	rdx, rcx
	cmp	r8d, -1073741825
	jbe	.LBB64_6
.LBB64_1:                               #   in Loop: Header=BB64_2 Depth=1
	dec	eax
	jne	.LBB64_2
	jmp	.LBB64_7
.LBB64_6:
	mov	rcx, rdx
.LBB64_7:
	mov	eax, dword ptr [rcx - 4]
	test	eax, eax
	je	.LBB64_9
# %bb.8:
	lock		inc	dword ptr [rcx - 4]
.LBB64_9:
	ret
                                        # -- End function
	.def	_xtc_release_tagged;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_release_tagged             # -- Begin function _xtc_release_tagged
	.p2align	4, 0x90
_xtc_release_tagged:                    # @_xtc_release_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB65_3
# %bb.1:
	cmp	rax, rcx
	ja	.LBB65_3
# %bb.4:
	mov	rdx, qword ptr [rip + xt_aspan]
	add	rdx, rax
	cmp	rdx, rcx
	jbe	.LBB65_3
# %bb.5:
	mov	rdx, rcx
	sub	rdx, rax
	mov	r8, qword ptr [rip + xt_amap]
	mov	r9, rdx
	shr	r9, 12
	mov	r8d, dword ptr [r8 + 4*r9]
	test	r8, r8
	je	.LBB65_3
# %bb.6:
	test	r8d, r8d
	js	.LBB65_10
# %bb.7:
	dec	r8d
	shl	r8, 12
	add	r8, rax
	jmp	.LBB65_11
.LBB65_3:
	xor	r8d, r8d
.LBB65_11:
	lea	rax, [r8 + 40]
	test	r8, r8
	cmove	rax, r8
	je	.LBB65_15
# %bb.12:
	mov	ecx, dword ptr [rax - 4]
	test	ecx, ecx
	je	.LBB65_24
# %bb.13:
	lea	rcx, [rax - 4]
	lock		dec	dword ptr [rcx]
	jne	.LBB65_24
# %bb.14:
	mov	rcx, rax
	jmp	_xtc_dealloc                    # TAILCALL
.LBB65_15:
	mov	eax, 256
                                        # implicit-def: $rdx
	jmp	.LBB65_16
	.p2align	4, 0x90
.LBB65_18:                              #   in Loop: Header=BB65_16 Depth=1
	mov	rdx, rcx
	cmp	r8d, -1073741825
	jbe	.LBB65_20
.LBB65_19:                              #   in Loop: Header=BB65_16 Depth=1
	dec	eax
	je	.LBB65_21
.LBB65_16:                              # =>This Inner Loop Header: Depth=1
	mov	r8d, dword ptr [rcx - 4]
	cmp	r8d, -1073741824
	jb	.LBB65_18
# %bb.17:                               #   in Loop: Header=BB65_16 Depth=1
	mov	r9d, dword ptr [rcx - 8]
	sub	rcx, r9
	cmp	r8d, -1073741825
	ja	.LBB65_19
.LBB65_20:
	mov	rcx, rdx
.LBB65_21:
	mov	eax, dword ptr [rcx - 4]
	test	eax, eax
	je	.LBB65_24
# %bb.22:
	lea	rax, [rcx - 4]
	lock		dec	dword ptr [rax]
	jne	.LBB65_24
# %bb.23:
	jmp	_xtc_dealloc                    # TAILCALL
.LBB65_24:
	ret
.LBB65_10:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rcx
	sub	rax, rdx
	xor	edx, edx
	div	r8
	mov	r8, rcx
	sub	r8, rdx
	jmp	.LBB65_11
                                        # -- End function
	.def	_xtc_release_fwd;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_release_fwd                # -- Begin function _xtc_release_fwd
	.p2align	4, 0x90
_xtc_release_fwd:                       # @_xtc_release_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rdx
	.p2align	4, 0x90
.LBB66_2:                               # =>This Inner Loop Header: Depth=1
	mov	r8d, dword ptr [rcx - 4]
	cmp	r8d, -1073741824
	jb	.LBB66_3
# %bb.4:                                #   in Loop: Header=BB66_2 Depth=1
	mov	r9d, dword ptr [rcx - 8]
	sub	rcx, r9
	cmp	r8d, -1073741825
	ja	.LBB66_1
	jmp	.LBB66_6
	.p2align	4, 0x90
.LBB66_3:                               #   in Loop: Header=BB66_2 Depth=1
	mov	rdx, rcx
	cmp	r8d, -1073741825
	jbe	.LBB66_6
.LBB66_1:                               #   in Loop: Header=BB66_2 Depth=1
	dec	eax
	jne	.LBB66_2
	jmp	.LBB66_7
.LBB66_6:
	mov	rcx, rdx
.LBB66_7:
	mov	eax, dword ptr [rcx - 4]
	test	eax, eax
	je	.LBB66_9
# %bb.8:
	lea	rax, [rcx - 4]
	lock		dec	dword ptr [rax]
	je	_xtc_dealloc                    # TAILCALL
.LBB66_9:
	ret
                                        # -- End function
	.def	_xtc_dealloc;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_dealloc                    # -- Begin function _xtc_dealloc
	.p2align	4, 0x90
_xtc_dealloc:                           # @_xtc_dealloc
# %bb.0:
	push	r15
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 32
	mov	rsi, rcx
	mov	eax, dword ptr [rcx - 8]
	mov	ecx, eax
	and	ecx, -2
	cmp	ecx, 1481920334
	jne	.LBB67_6
# %bb.1:
	cmp	eax, 1481920335
	jne	.LBB67_3
# %bb.2:
	mov	rcx, rsi
	call	_xtc_weak_zero_for
.LBB67_3:
	mov	rax, qword ptr [rsi]
	mov	rax, qword ptr [rax + 24]
	test	rax, rax
	je	.LBB67_5
# %bb.4:
	mov	dword ptr [rsi - 4], -2147483648
	mov	rcx, rsi
	call	rax
.LBB67_5:
	call	GetProcessHeap
	add	rsi, -16
	jmp	.LBB67_65
.LBB67_6:
	mov	rcx, rsi
	call	_xtc_weak_zero_for
	mov	rcx, qword ptr [rip + xt_btab]
	test	rcx, rcx
	je	.LBB67_10
# %bb.7:
	mov	r8, qword ptr [rsi - 40]
	imul	r8, qword ptr [rsi - 32]
	mov	rdx, rsi
	shr	rdx, 16
	xor	eax, eax
	sub	r8, 1
	cmovae	rax, r8
	add	rax, rsi
	shr	rax, 16
	sub	rax, rdx
	setb	r8b
	cmp	rax, 4096
	setb	r9b
	test	r8b, r9b
	jne	.LBB67_10
# %bb.8:
	cmp	rax, 4095
	mov	r8d, 4095
	cmovb	r8, rax
	movabs	r9, -7046029254386353131
	not	r8
	imul	rdx, r9
	xor	r10d, r10d
	.p2align	4, 0x90
.LBB67_9:                               # =>This Inner Loop Header: Depth=1
	mov	r11, rdx
	shr	r11, 48
	mov	rax, rsi
	lock		cmpxchg	qword ptr [rcx + 8*r11], r10
	add	rdx, r9
	inc	r8
	jne	.LBB67_9
.LBB67_10:
	mov	rbx, qword ptr [rsi - 24]
	cmp	dword ptr [rsi - 8], 1481920323
	jne	.LBB67_18
# %bb.11:
	test	rbx, rbx
	je	.LBB67_13
# %bb.12:
	mov	rcx, rsi
	call	rbx
.LBB67_13:
	mov	rax, rsi
	shl	rax, 50
	jne	.LBB67_57
# %bb.14:
	mov	rcx, rsi
	call	_xtc_simd_unwatch
	cmp	qword ptr [rip + _xtc_simd_free_hook], 0
	movabs	rdi, 2305843009213693950
	je	.LBB67_42
# %bb.15:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB67_30
	.p2align	4, 0x90
.LBB67_16:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB67_17 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB67_30
.LBB67_17:                              #   Parent Loop BB67_16 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB67_17
	jmp	.LBB67_16
.LBB67_18:
	test	rbx, rbx
	je	.LBB67_22
# %bb.19:
	mov	r14, qword ptr [rsi - 40]
	mov	r15, qword ptr [rsi - 32]
	mov	dword ptr [rsi - 4], -2147483648
	test	r15, r15
	je	.LBB67_22
# %bb.20:
	mov	rdi, rsi
	.p2align	4, 0x90
.LBB67_21:                              # =>This Inner Loop Header: Depth=1
	mov	rcx, rdi
	call	rbx
	add	rdi, r14
	dec	r15
	jne	.LBB67_21
.LBB67_22:
	lea	rdi, [rsi - 40]
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB67_25
# %bb.23:
	cmp	rax, rdi
	ja	.LBB67_25
# %bb.26:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB67_25
# %bb.27:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	ecx, dword ptr [rcx + 4*r8]
	test	rcx, rcx
	je	.LBB67_25
# %bb.28:
	test	ecx, ecx
	js	.LBB67_62
# %bb.29:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	cmp	rcx, rdi
	jne	.LBB67_64
	jmp	.LBB67_66
.LBB67_25:
	xor	ecx, ecx
	cmp	rcx, rdi
	je	.LBB67_66
.LBB67_64:
	call	GetProcessHeap
	add	rsi, -48
	jmp	.LBB67_65
.LBB67_30:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB67_34
# %bb.31:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	.p2align	4, 0x90
.LBB67_32:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rdi
	cmp	qword ptr [rdx + 8*r8], rsi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB67_32
	jmp	.LBB67_35
.LBB67_34:
	xor	eax, eax
.LBB67_35:
	mov	rdx, -1
	test	rax, rax
	je	.LBB67_38
# %bb.36:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	mov	rax, qword ptr [rcx + rax - 8]
	sub	rax, rsi
	jbe	.LBB67_38
# %bb.37:
	mov	rdx, rax
.LBB67_38:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB67_40
# %bb.39:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB67_40:
	test	rdx, rdx
	jle	.LBB67_42
# %bb.41:
	mov	rcx, rsi
                                        # kill: def $edx killed $edx killed $rdx
	call	qword ptr [rip + _xtc_simd_free_hook]
.LBB67_42:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB67_45
	.p2align	4, 0x90
.LBB67_43:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB67_44 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB67_45
.LBB67_44:                              #   Parent Loop BB67_43 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB67_44
	jmp	.LBB67_43
.LBB67_45:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB67_49
# %bb.46:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	mov	r8, rax
	.p2align	4, 0x90
.LBB67_47:                              # =>This Inner Loop Header: Depth=1
	lea	r9, [r8 + rcx]
	mov	r10, r9
	shr	r10
	and	r9, rdi
	cmp	qword ptr [rdx + 8*r9], rsi
	lea	r9, [r10 + 1]
	cmova	r8, r10
	cmovbe	rcx, r9
	cmp	rcx, r8
	jb	.LBB67_47
# %bb.48:
	test	rcx, rcx
	jne	.LBB67_50
	jmp	.LBB67_55
.LBB67_49:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB67_55
.LBB67_50:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	r9, rcx
	shl	r9, 4
	cmp	qword ptr [rdx + r9 - 16], rsi
	jne	.LBB67_55
# %bb.51:
	cmp	rcx, rax
	jae	.LBB67_54
# %bb.52:
	mov	r8, qword ptr [rip + xt_simd_flag]
	add	rdx, r9
	.p2align	4, 0x90
.LBB67_53:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdx]
	movups	xmmword ptr [rdx - 16], xmm0
	movzx	r9d, byte ptr [r8 + rcx]
	mov	byte ptr [r8 + rcx - 1], r9b
	inc	rcx
	add	rdx, 16
	cmp	rax, rcx
	jne	.LBB67_53
.LBB67_54:
	dec	rax
	mov	qword ptr [rip + xt_simd_n], rax
.LBB67_55:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB67_57
# %bb.56:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB67_57:
	mov	rdi, qword ptr [rsi - 48]
	test	dil, 1
	jne	.LBB67_60
# %bb.58:
	mov	rsi, qword ptr [rsi - 48]
	test	rsi, rsi
	je	.LBB67_85
# %bb.59:
	call	GetProcessHeap
	add	rsi, -8
.LBB67_65:
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rsi
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	pop	r15
	jmp	HeapFree                        # TAILCALL
.LBB67_60:
	and	rdi, -2
	mov	rsi, qword ptr [rdi + 8]
	mov	rcx, qword ptr [rdi + 16]
	call	UnmapViewOfFile
	mov	rcx, rdi
	call	UnmapViewOfFile
	mov	rcx, rsi
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	pop	r15
	jmp	CloseHandle                     # TAILCALL
.LBB67_62:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	mov	rcx, rdi
	sub	rcx, rdx
	cmp	rcx, rdi
	jne	.LBB67_64
.LBB67_66:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB67_69
	.p2align	4, 0x90
.LBB67_67:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB67_68 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB67_69
.LBB67_68:                              #   Parent Loop BB67_67 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB67_68
	jmp	.LBB67_67
.LBB67_69:
	mov	r8, rdi
	sub	r8, qword ptr [rip + xt_arena]
	shr	r8, 12
	mov	rcx, qword ptr [rip + xt_amap]
	mov	eax, dword ptr [rcx + 4*r8]
	test	eax, eax
	js	.LBB67_78
# %bb.70:
	lea	rcx, [rcx + 4*r8]
	mov	rdx, qword ptr [rip + xt_atop]
	lea	r9, [r8 + 1]
	mov	ebx, 1
	cmp	r9, rdx
	jae	.LBB67_75
# %bb.71:
	sub	rdx, r8
	.p2align	4, 0x90
.LBB67_72:                              # =>This Inner Loop Header: Depth=1
	cmp	dword ptr [rcx + 4*rbx], eax
	jne	.LBB67_75
# %bb.73:                               #   in Loop: Header=BB67_72 Depth=1
	inc	rbx
	cmp	rdx, rbx
	jne	.LBB67_72
# %bb.74:
	mov	rbx, rdx
.LBB67_75:
	test	rbx, rbx
	je	.LBB67_77
# %bb.76:
	lea	r8, [4*rbx]
	xor	edx, edx
	call	memset
.LBB67_77:
	mov	qword ptr [rsi - 32], rbx
	lea	rax, [rip + xt_aruns]
	jmp	.LBB67_83
.LBB67_78:
	and	eax, 2147483647
	cmp	eax, 17
	jb	.LBB67_81
# %bb.79:
	mov	edx, 16
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB67_80:                              # =>This Inner Loop Header: Depth=1
	add	rdx, rdx
	inc	rcx
	cmp	rdx, rax
	jb	.LBB67_80
	jmp	.LBB67_82
.LBB67_81:
	xor	ecx, ecx
.LBB67_82:
	lea	rax, [rip + xt_afree]
	lea	rax, [rax + 8*rcx]
.LBB67_83:
	mov	rcx, qword ptr [rax]
	mov	qword ptr [rdi], rcx
	mov	qword ptr [rax], rdi
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB67_85
# %bb.84:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB67_85:
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	pop	r15
	ret
                                        # -- End function
	.def	_xtc_retain_tagged_regs;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_retain_tagged_regs         # -- Begin function _xtc_retain_tagged_regs
	.p2align	4, 0x90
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
	sub	rsp, 32
	mov	rcx, rax
	call	_xtc_retain_tagged
	add	rsp, 32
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
                                        # -- End function
	.def	_xtc_weak_zero_for;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_weak_zero_for              # -- Begin function _xtc_weak_zero_for
	.p2align	4, 0x90
_xtc_weak_zero_for:                     # @_xtc_weak_zero_for
# %bb.0:
	push	rsi
	test	rcx, rcx
	je	.LBB69_27
# %bb.1:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB69_4
	.p2align	4, 0x90
.LBB69_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB69_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB69_4
.LBB69_3:                               #   Parent Loop BB69_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB69_3
	jmp	.LBB69_2
.LBB69_4:
	mov	edx, dword ptr [rcx - 8]
	mov	al, 1
	cmp	edx, 1481920322
	je	.LBB69_14
# %bb.5:
	cmp	edx, 1481920335
	jne	.LBB69_19
# %bb.6:
	mov	rdx, qword ptr [rip + xt_wtab_cap]
	test	rdx, rdx
	je	.LBB69_16
# %bb.7:
	mov	r8, rcx
	shr	r8, 3
	mov	r9, rcx
	shr	r9, 20
	xor	r9, r8
	mov	r10d, 3982152891
	imul	r10, r9
	mov	r8, r10
	shr	r8, 11
	xor	r8, r10
	dec	rdx
	and	r8, rdx
	mov	r10, qword ptr [rip + xt_wtab]
                                        # implicit-def: $r9
	jmp	.LBB69_10
	.p2align	4, 0x90
.LBB69_8:                               #   in Loop: Header=BB69_10 Depth=1
	add	rsi, r10
	xor	r11d, r11d
	mov	r9, rsi
.LBB69_9:                               #   in Loop: Header=BB69_10 Depth=1
	test	r11b, r11b
	je	.LBB69_17
.LBB69_10:                              # =>This Inner Loop Header: Depth=1
	mov	rsi, r8
	shl	rsi, 4
	mov	r11, qword ptr [r10 + rsi]
	cmp	r11, rcx
	je	.LBB69_8
# %bb.11:                               #   in Loop: Header=BB69_10 Depth=1
	test	r11, r11
	je	.LBB69_13
# %bb.12:                               #   in Loop: Header=BB69_10 Depth=1
	inc	r8
	and	r8, rdx
	mov	r11b, 1
	jmp	.LBB69_9
	.p2align	4, 0x90
.LBB69_13:                              #   in Loop: Header=BB69_10 Depth=1
	xor	r9d, r9d
	xor	r11d, r11d
	jmp	.LBB69_9
.LBB69_14:
	add	rcx, -16
	test	rcx, rcx
	jne	.LBB69_20
	jmp	.LBB69_25
.LBB69_16:
	xor	r9d, r9d
.LBB69_17:
	test	r9, r9
	je	.LBB69_19
# %bb.18:
	mov	rcx, qword ptr [r9 + 8]
	mov	qword ptr [r9], 1
	mov	qword ptr [r9 + 8], 0
	dec	qword ptr [rip + xt_wtab_n]
	xor	eax, eax
	test	rcx, rcx
	jne	.LBB69_20
	jmp	.LBB69_25
.LBB69_19:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB69_25
.LBB69_20:
	mov	rdx, qword ptr [rcx]
	test	rdx, rdx
	je	.LBB69_23
# %bb.21:
	xorps	xmm0, xmm0
	.p2align	4, 0x90
.LBB69_22:                              # =>This Inner Loop Header: Depth=1
	mov	r8, qword ptr [rdx - 8]
	movups	xmmword ptr [rdx - 16], xmm0
	mov	qword ptr [rdx], 0
	mov	rdx, r8
	test	r8, r8
	jne	.LBB69_22
.LBB69_23:
	mov	qword ptr [rcx], 0
	test	al, al
	jne	.LBB69_25
# %bb.24:
	mov	rax, qword ptr [rip + xt_wcell_free]
	mov	qword ptr [rcx], rax
	mov	qword ptr [rip + xt_wcell_free], rcx
.LBB69_25:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB69_27
# %bb.26:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB69_27:
	pop	rsi
	ret
                                        # -- End function
	.def	_xtc_weak_unregister;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_weak_unregister            # -- Begin function _xtc_weak_unregister
	.p2align	4, 0x90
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
	mov	rax, qword ptr [rcx - 16]
	test	rax, rax
	je	.LBB70_8
# %bb.4:
	lea	rdx, [rcx - 16]
	cmp	qword ptr [rax], rcx
	jne	.LBB70_7
# %bb.5:
	mov	rcx, qword ptr [rcx - 8]
	mov	qword ptr [rax], rcx
	test	rcx, rcx
	je	.LBB70_7
# %bb.6:
	mov	qword ptr [rcx - 16], rax
.LBB70_7:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rdx], xmm0
.LBB70_8:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB70_10
# %bb.9:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB70_10:
	ret
                                        # -- End function
	.def	_xtc_fwd_init;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_fwd_init                   # -- Begin function _xtc_fwd_init
	.p2align	4, 0x90
_xtc_fwd_init:                          # @_xtc_fwd_init
# %bb.0:
	mov	eax, ecx
	sub	eax, edx
	mov	dword ptr [rcx - 8], eax
	mov	dword ptr [rcx - 4], -1073692672
	ret
                                        # -- End function
	.def	_xtc_fwd_init_n;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_fwd_init_n                 # -- Begin function _xtc_fwd_init_n
	.p2align	4, 0x90
_xtc_fwd_init_n:                        # @_xtc_fwd_init_n
# %bb.0:
	test	rdx, rdx
	je	.LBB72_3
# %bb.1:
	mov	eax, ecx
	sub	eax, r9d
	xor	r9d, r9d
	.p2align	4, 0x90
.LBB72_2:                               # =>This Inner Loop Header: Depth=1
	lea	r10d, [rax + r9]
	mov	dword ptr [rcx + r9 - 8], r10d
	mov	dword ptr [rcx + r9 - 4], -1073692672
	add	r9, r8
	dec	rdx
	jne	.LBB72_2
.LBB72_3:
	ret
                                        # -- End function
	.def	_xtc_weak_register;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_weak_register              # -- Begin function _xtc_weak_register
	.p2align	4, 0x90
_xtc_weak_register:                     # @_xtc_weak_register
# %bb.0:
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 32
	test	rdx, rdx
	je	.LBB73_4
# %bb.1:
	mov	r8, qword ptr [rip + xt_arena]
	test	r8, r8
	je	.LBB73_5
# %bb.2:
	cmp	r8, rdx
	ja	.LBB73_5
# %bb.6:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, r8
	cmp	rax, rdx
	jbe	.LBB73_5
# %bb.7:
	mov	r10, rdx
	sub	r10, r8
	mov	rax, qword ptr [rip + xt_amap]
	mov	r9, r10
	shr	r9, 12
	mov	r9d, dword ptr [rax + 4*r9]
	test	r9, r9
	je	.LBB73_5
# %bb.8:
	test	r9d, r9d
	js	.LBB73_12
# %bb.9:
	dec	r9d
	shl	r9, 12
	add	r9, r8
	test	r9, r9
	jne	.LBB73_13
	jmp	.LBB73_37
.LBB73_5:
	xor	r9d, r9d
	test	r9, r9
	je	.LBB73_37
.LBB73_13:
	test	r8, r8
	je	.LBB73_16
# %bb.14:
	cmp	r8, rdx
	ja	.LBB73_16
# %bb.17:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, r8
	cmp	rax, rdx
	jbe	.LBB73_16
# %bb.18:
	mov	r10, rdx
	sub	r10, r8
	mov	rax, qword ptr [rip + xt_amap]
	mov	r9, r10
	shr	r9, 12
	mov	r9d, dword ptr [rax + 4*r9]
	test	r9, r9
	je	.LBB73_16
# %bb.19:
	test	r9d, r9d
	js	.LBB73_23
# %bb.20:
	dec	r9d
	shl	r9, 12
	add	r9, r8
	jmp	.LBB73_24
.LBB73_4:
	xor	edx, edx
	jmp	.LBB73_37
.LBB73_16:
	xor	r9d, r9d
.LBB73_24:
	add	r9, 40
	cmp	r9, rdx
	je	.LBB73_37
# %bb.25:
	test	r8, r8
	je	.LBB73_28
# %bb.26:
	cmp	r8, rdx
	ja	.LBB73_28
# %bb.29:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, r8
	cmp	rax, rdx
	jbe	.LBB73_28
# %bb.30:
	mov	r10, rdx
	sub	r10, r8
	mov	rax, qword ptr [rip + xt_amap]
	mov	r9, r10
	shr	r9, 12
	mov	r9d, dword ptr [rax + 4*r9]
	test	r9, r9
	je	.LBB73_28
# %bb.31:
	test	r9d, r9d
	js	.LBB73_35
# %bb.32:
	dec	r9d
	shl	r9, 12
	add	r9, r8
	jmp	.LBB73_36
.LBB73_28:
	xor	r9d, r9d
.LBB73_36:
	lea	rdx, [r9 + 40]
	test	r9, r9
	cmove	rdx, r9
.LBB73_37:
	cmp	rdx, 65536
	jb	.LBB73_44
# %bb.38:
	cmp	dword ptr [rdx - 4], -1073741824
	jb	.LBB73_44
# %bb.39:
	mov	eax, 256
                                        # implicit-def: $r8
	jmp	.LBB73_40
	.p2align	4, 0x90
.LBB73_42:                              #   in Loop: Header=BB73_40 Depth=1
	mov	r8, rdx
	cmp	r9d, -1073741825
	jbe	.LBB73_47
.LBB73_43:                              #   in Loop: Header=BB73_40 Depth=1
	dec	eax
	je	.LBB73_44
.LBB73_40:                              # =>This Inner Loop Header: Depth=1
	mov	r9d, dword ptr [rdx - 4]
	cmp	r9d, -1073741824
	jb	.LBB73_42
# %bb.41:                               #   in Loop: Header=BB73_40 Depth=1
	mov	r10d, dword ptr [rdx - 8]
	sub	rdx, r10
	cmp	r9d, -1073741825
	ja	.LBB73_43
.LBB73_47:
	mov	rdx, r8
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
	mov	rax, qword ptr [rcx - 16]
	test	rax, rax
	je	.LBB73_53
# %bb.49:
	lea	r8, [rcx - 16]
	cmp	qword ptr [rax], rcx
	jne	.LBB73_52
# %bb.50:
	mov	r9, qword ptr [rcx - 8]
	mov	qword ptr [rax], r9
	test	r9, r9
	je	.LBB73_52
# %bb.51:
	mov	qword ptr [r9 - 16], rax
.LBB73_52:
	xorps	xmm0, xmm0
	movups	xmmword ptr [r8], xmm0
.LBB73_53:
	test	rdx, rdx
	je	.LBB73_56
# %bb.54:
	mov	eax, dword ptr [rdx - 8]
	cmp	eax, 1481920322
	jne	.LBB73_57
# %bb.55:
	add	rdx, -16
	test	rdx, rdx
	jne	.LBB73_77
	jmp	.LBB73_80
.LBB73_57:
	mov	r8d, eax
	and	r8d, -2
	cmp	r8d, 1481920334
	jne	.LBB73_56
# %bb.58:
	cmp	eax, 1481920335
	jne	.LBB73_68
# %bb.59:
	mov	rax, qword ptr [rip + xt_wtab_cap]
	test	rax, rax
	je	.LBB73_71
# %bb.60:
	mov	r8, rdx
	shr	r8, 3
	mov	r9, rdx
	shr	r9, 20
	xor	r9, r8
	mov	r10d, 3982152891
	imul	r10, r9
	mov	r8, r10
	shr	r8, 11
	xor	r8, r10
	dec	rax
	and	r8, rax
	mov	r10, qword ptr [rip + xt_wtab]
                                        # implicit-def: $r9
	jmp	.LBB73_63
	.p2align	4, 0x90
.LBB73_61:                              #   in Loop: Header=BB73_63 Depth=1
	add	rsi, r10
	xor	r11d, r11d
	mov	r9, rsi
.LBB73_62:                              #   in Loop: Header=BB73_63 Depth=1
	test	r11b, r11b
	je	.LBB73_69
.LBB73_63:                              # =>This Inner Loop Header: Depth=1
	mov	rsi, r8
	shl	rsi, 4
	mov	r11, qword ptr [r10 + rsi]
	cmp	r11, rdx
	je	.LBB73_61
# %bb.64:                               #   in Loop: Header=BB73_63 Depth=1
	test	r11, r11
	je	.LBB73_66
# %bb.65:                               #   in Loop: Header=BB73_63 Depth=1
	inc	r8
	and	r8, rax
	mov	r11b, 1
	jmp	.LBB73_62
	.p2align	4, 0x90
.LBB73_66:                              #   in Loop: Header=BB73_63 Depth=1
	xor	r9d, r9d
	xor	r11d, r11d
	jmp	.LBB73_62
.LBB73_56:
	xor	edx, edx
	test	rdx, rdx
	je	.LBB73_80
.LBB73_77:
	mov	rax, qword ptr [rdx]
	mov	qword ptr [rcx - 16], rdx
	mov	qword ptr [rcx - 8], rax
	test	rax, rax
	je	.LBB73_79
# %bb.78:
	lea	r8, [rcx - 8]
	mov	qword ptr [rax - 16], r8
.LBB73_79:
	mov	qword ptr [rdx], rcx
.LBB73_80:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB73_82
# %bb.81:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB73_82:
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	ret
.LBB73_68:
	xor	r9d, r9d
.LBB73_69:
	test	r9, r9
	je	.LBB73_72
.LBB73_70:
	mov	rdx, qword ptr [r9 + 8]
	test	rdx, rdx
	jne	.LBB73_77
	jmp	.LBB73_80
.LBB73_71:
	xor	r9d, r9d
	test	r9, r9
	jne	.LBB73_70
.LBB73_72:
	mov	rdi, rcx
	cmp	qword ptr [rip + xt_wcell_free], 0
	jne	.LBB73_76
# %bb.73:
	mov	rsi, rdx
	call	GetProcessHeap
	mov	r8d, 4104
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rcx, [rax + 8]
	test	rax, rax
	cmove	rcx, rax
	lea	rax, [rcx + 8]
	mov	edx, 511
	.p2align	4, 0x90
.LBB73_74:                              # =>This Inner Loop Header: Depth=1
	mov	qword ptr [rax - 8], rax
	add	rax, 8
	dec	rdx
	jne	.LBB73_74
# %bb.75:
	mov	qword ptr [rcx + 4088], 0
	mov	qword ptr [rip + xt_wcell_free], rcx
	mov	rdx, rsi
.LBB73_76:
	mov	rsi, qword ptr [rip + xt_wcell_free]
	mov	rax, qword ptr [rsi]
	mov	qword ptr [rip + xt_wcell_free], rax
	mov	qword ptr [rsi], 0
	mov	rcx, rdx
	mov	rbx, rdx
	mov	rdx, rsi
	call	xt_wtab_put
	mov	rdx, rsi
	mov	dword ptr [rbx - 8], 1481920335
	mov	rcx, rdi
	test	rdx, rdx
	jne	.LBB73_77
	jmp	.LBB73_80
.LBB73_12:
	and	r9d, 2147483647
	and	r10, -4096
	add	r10, r8
	mov	rax, rdx
	sub	rax, r10
	mov	r10, rdx
	xor	edx, edx
	div	r9
	mov	rax, rdx
	mov	rdx, r10
	mov	r9, r10
	sub	r9, rax
	test	r9, r9
	jne	.LBB73_13
	jmp	.LBB73_37
.LBB73_23:
	and	r9d, 2147483647
	and	r10, -4096
	add	r10, r8
	mov	rax, rdx
	sub	rax, r10
	mov	r10, rdx
	xor	edx, edx
	div	r9
	mov	rax, rdx
	mov	rdx, r10
	mov	r9, r10
	sub	r9, rax
	jmp	.LBB73_24
.LBB73_35:
	and	r9d, 2147483647
	and	r10, -4096
	add	r10, r8
	mov	rax, rdx
	sub	rax, r10
	mov	r8, rdx
	xor	edx, edx
	div	r9
	sub	r8, rdx
	mov	r9, r8
	jmp	.LBB73_36
                                        # -- End function
	.def	_xtc_weak_load;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_weak_load                  # -- Begin function _xtc_weak_load
	.p2align	4, 0x90
_xtc_weak_load:                         # @_xtc_weak_load
# %bb.0:
	mov	rax, qword ptr [rcx]
	ret
                                        # -- End function
	.def	srandom;
	.scl	2;
	.type	32;
	.endef
	.globl	srandom                         # -- Begin function srandom
	.p2align	4, 0x90
srandom:                                # @srandom
# %bb.0:
                                        # kill: def $ecx killed $ecx def $rcx
	cmp	ecx, 1
	adc	ecx, 0
	mov	qword ptr [rip + xt_rand_state], rcx
	ret
                                        # -- End function
	.def	random;
	.scl	2;
	.type	32;
	.endef
	.globl	random                          # -- Begin function random
	.p2align	4, 0x90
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
                                        # kill: def $eax killed $eax killed $rax
	ret
                                        # -- End function
	.def	_xt_srand;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_srand                       # -- Begin function _xt_srand
	.p2align	4, 0x90
_xt_srand:                              # @_xt_srand
# %bb.0:
                                        # kill: def $ecx killed $ecx def $rcx
	cmp	ecx, 1
	adc	ecx, 0
	mov	qword ptr [rip + xt_rand_state], rcx
	ret
                                        # -- End function
	.def	_xt_rand_u32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_rand_u32                    # -- Begin function _xt_rand_u32
	.p2align	4, 0x90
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
                                        # -- End function
	.def	_xt_rand_f;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	2, 0x0                          # -- Begin function _xt_rand_f
.LCPI79_0:
	.long	0x30000000                      # float 4.65661287E-10
.LCPI79_1:
	.long	0x3f000000                      # float 0.5
	.text
	.globl	_xt_rand_f
	.p2align	4, 0x90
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
                                        # -- End function
	.def	_xt_rand_d;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function _xt_rand_d
.LCPI80_0:
	.quad	0x3e00000000000000              # double 4.6566128730773926E-10
.LCPI80_1:
	.quad	0x3fe0000000000000              # double 0.5
	.text
	.globl	_xt_rand_d
	.p2align	4, 0x90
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
                                        # -- End function
	.def	_xt_clk_reset;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xt_clk_reset
.LCPI81_0:
	.long	1127219200                      # 0x43300000
	.long	1160773632                      # 0x45300000
	.long	0                               # 0x0
	.long	0                               # 0x0
.LCPI81_1:
	.quad	0x4330000000000000              # double 4503599627370496
	.quad	0x4530000000000000              # double 1.9342813113834067E+25
.LCPI81_2:
	.quad	0x3e7ad7f29abcaf48              # double 9.9999999999999995E-8
	.text
	.globl	_xt_clk_reset
	.p2align	4, 0x90
_xt_clk_reset:                          # @_xt_clk_reset
# %bb.0:
	sub	rsp, 40
	mov	qword ptr [rsp + 32], 0
	lea	rcx, [rsp + 32]
	call	GetSystemTimeAsFileTime
	movsd	xmm0, qword ptr [rsp + 32]      # xmm0 = mem[0],zero
	unpcklps	xmm0, xmmword ptr [rip + .LCPI81_0] # xmm0 = xmm0[0],mem[0],xmm0[1],mem[1]
	subpd	xmm0, xmmword ptr [rip + .LCPI81_1]
	movapd	xmm1, xmm0
	unpckhpd	xmm1, xmm0                      # xmm1 = xmm1[1],xmm0[1]
	addsd	xmm1, xmm0
	mulsd	xmm1, qword ptr [rip + .LCPI81_2]
	movsd	qword ptr [rip + xt_clk_origin], xmm1
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xt_clk_ticks;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xt_clk_ticks
.LCPI82_0:
	.long	1127219200                      # 0x43300000
	.long	1160773632                      # 0x45300000
	.long	0                               # 0x0
	.long	0                               # 0x0
.LCPI82_1:
	.quad	0x4330000000000000              # double 4503599627370496
	.quad	0x4530000000000000              # double 1.9342813113834067E+25
.LCPI82_2:
	.quad	0x3e7ad7f29abcaf48              # double 9.9999999999999995E-8
.LCPI82_3:
	.quad	0x412e848000000000              # double 1.0E+6
	.text
	.globl	_xt_clk_ticks
	.p2align	4, 0x90
_xt_clk_ticks:                          # @_xt_clk_ticks
# %bb.0:
	sub	rsp, 40
	mov	qword ptr [rsp + 32], 0
	lea	rcx, [rsp + 32]
	call	GetSystemTimeAsFileTime
	movsd	xmm0, qword ptr [rsp + 32]      # xmm0 = mem[0],zero
	unpcklps	xmm0, xmmword ptr [rip + .LCPI82_0] # xmm0 = xmm0[0],mem[0],xmm0[1],mem[1]
	subpd	xmm0, xmmword ptr [rip + .LCPI82_1]
	movapd	xmm1, xmm0
	unpckhpd	xmm1, xmm0                      # xmm1 = xmm1[1],xmm0[1]
	addsd	xmm1, xmm0
	mulsd	xmm1, qword ptr [rip + .LCPI82_2]
	subsd	xmm1, qword ptr [rip + xt_clk_origin]
	mulsd	xmm1, qword ptr [rip + .LCPI82_3]
	cvttsd2si	rax, xmm1
                                        # kill: def $eax killed $eax killed $rax
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xt_clk_delay;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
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
_xt_clk_delay:                          # @_xt_clk_delay
# %bb.0:
	mov	eax, ecx
	cvtsi2sd	xmm0, rax
	divsd	xmm0, qword ptr [rip + .LCPI83_0]
	mulsd	xmm0, qword ptr [rip + .LCPI83_1]
	cvttsd2si	rcx, xmm0
	mov	rdx, rcx
	sar	rdx, 63
	subsd	xmm0, qword ptr [rip + .LCPI83_2]
	cvttsd2si	rax, xmm0
	and	rax, rdx
	or	rax, rcx
	movabs	rcx, 4835703278458516699
	mul	rcx
	mov	rcx, rdx
	shr	rcx, 18
                                        # kill: def $ecx killed $ecx killed $rcx
	jmp	Sleep                           # TAILCALL
                                        # -- End function
	.def	_xtc_bank;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_bank                       # -- Begin function _xtc_bank
	.p2align	4, 0x90
_xtc_bank:                              # @_xtc_bank
# %bb.0:
	push	rsi
	sub	rsp, 32
	cmp	cl, 1
	jbe	.LBB84_2
# %bb.1:
	xor	eax, eax
	jmp	.LBB84_5
.LBB84_2:
	movzx	eax, cl
	shl	eax, 11
	lea	rcx, [rip + xt_bank_regions]
	add	rcx, rax
	movzx	eax, dl
	lea	rsi, [rcx + 8*rax]
	cmp	qword ptr [rcx + 8*rax], 0
	jne	.LBB84_4
# %bb.3:
	call	GetProcessHeap
	mov	r8d, 12296
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rcx, [rax + 8]
	test	rax, rax
	cmove	rcx, rax
	mov	qword ptr [rsi], rcx
.LBB84_4:
	mov	rax, qword ptr [rsi]
.LBB84_5:
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_threads_multi;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_threads_multi               # -- Begin function _xt_threads_multi
	.p2align	4, 0x90
_xt_threads_multi:                      # @_xt_threads_multi
# %bb.0:
	mov	eax, dword ptr [rip + _xt_threads_active]
	ret
                                        # -- End function
	.def	_xt_alloc_lock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_alloc_lock                  # -- Begin function _xt_alloc_lock
	.p2align	4, 0x90
_xt_alloc_lock:                         # @_xt_alloc_lock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB86_3
	.p2align	4, 0x90
.LBB86_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB86_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB86_3
.LBB86_2:                               #   Parent Loop BB86_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB86_2
	jmp	.LBB86_1
.LBB86_3:
	ret
                                        # -- End function
	.def	_xt_alloc_unlock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_alloc_unlock                # -- Begin function _xt_alloc_unlock
	.p2align	4, 0x90
_xt_alloc_unlock:                       # @_xt_alloc_unlock
# %bb.0:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB87_2
# %bb.1:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB87_2:
	ret
                                        # -- End function
	.def	_xt_thread_create;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_create               # -- Begin function _xt_thread_create
	.p2align	4, 0x90
_xt_thread_create:                      # @_xt_thread_create
# %bb.0:
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 48
	test	rcx, rcx
	je	.LBB88_4
# %bb.1:
	mov	rdi, rdx
	mov	rbx, rcx
	mov	dword ptr [rip + _xt_threads_active], 1
	call	GetProcessHeap
	mov	r8d, 24
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rsi, [rax + 8]
	test	rax, rax
	cmove	rsi, rax
	je	.LBB88_4
# %bb.2:
	mov	qword ptr [rsi], rbx
	mov	qword ptr [rsi + 8], rdi
	mov	qword ptr [rsp + 40], 0
	mov	dword ptr [rsp + 32], 0
	lea	r8, [rip + xt_thread_entry]
	xor	ecx, ecx
	xor	edx, edx
	mov	r9, rsi
	call	CreateThread
	test	rax, rax
	jne	.LBB88_5
# %bb.3:
	call	GetProcessHeap
	add	rsi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rsi
	call	HeapFree
.LBB88_4:
	xor	eax, eax
.LBB88_5:
	add	rsp, 48
	pop	rbx
	pop	rdi
	pop	rsi
	ret
                                        # -- End function
	.def	xt_thread_entry;
	.scl	3;
	.type	32;
	.endef
	.p2align	4, 0x90                         # -- Begin function xt_thread_entry
xt_thread_entry:                        # @xt_thread_entry
# %bb.0:
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 32
	mov	rdi, rcx
	mov	rbx, qword ptr [rcx]
	mov	rsi, qword ptr [rcx + 8]
	call	GetProcessHeap
	add	rdi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rdi
	call	HeapFree
	test	rbx, rbx
	je	.LBB89_2
# %bb.1:
	mov	rcx, rsi
	call	rbx
.LBB89_2:
	xor	eax, eax
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_thread_join;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_join                 # -- Begin function _xt_thread_join
	.p2align	4, 0x90
_xt_thread_join:                        # @_xt_thread_join
# %bb.0:
	push	rsi
	sub	rsp, 32
	test	rcx, rcx
	je	.LBB90_1
# %bb.2:
	mov	rsi, rcx
	mov	edx, -1
	call	WaitForSingleObject
	mov	rcx, rsi
	call	CloseHandle
	xor	eax, eax
	jmp	.LBB90_3
.LBB90_1:
	mov	eax, -1
.LBB90_3:
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_thread_detach;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_detach               # -- Begin function _xt_thread_detach
	.p2align	4, 0x90
_xt_thread_detach:                      # @_xt_thread_detach
# %bb.0:
	test	rcx, rcx
	jne	CloseHandle                     # TAILCALL
# %bb.1:
	ret
                                        # -- End function
	.def	_xt_thread_yield;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_yield                # -- Begin function _xt_thread_yield
	.p2align	4, 0x90
_xt_thread_yield:                       # @_xt_thread_yield
# %bb.0:
	jmp	SwitchToThread                  # TAILCALL
                                        # -- End function
	.def	_xt_thread_sleep_ms;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_sleep_ms             # -- Begin function _xt_thread_sleep_ms
	.p2align	4, 0x90
_xt_thread_sleep_ms:                    # @_xt_thread_sleep_ms
# %bb.0:
	jmp	Sleep                           # TAILCALL
                                        # -- End function
	.def	_xt_thread_self_id;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_self_id              # -- Begin function _xt_thread_self_id
	.p2align	4, 0x90
_xt_thread_self_id:                     # @_xt_thread_self_id
# %bb.0:
	jmp	GetCurrentThreadId              # TAILCALL
                                        # -- End function
	.def	_xt_thread_cpu_count;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_cpu_count            # -- Begin function _xt_thread_cpu_count
	.p2align	4, 0x90
_xt_thread_cpu_count:                   # @_xt_thread_cpu_count
# %bb.0:
	sub	rsp, 104
	xorps	xmm0, xmm0
	movaps	xmmword ptr [rsp + 80], xmm0
	movaps	xmmword ptr [rsp + 64], xmm0
	movaps	xmmword ptr [rsp + 48], xmm0
	movaps	xmmword ptr [rsp + 32], xmm0
	lea	rcx, [rsp + 32]
	call	GetSystemInfo
	mov	eax, dword ptr [rsp + 64]
	cmp	eax, 1
	adc	eax, 0
	add	rsp, 104
	ret
                                        # -- End function
	.def	_xt_mutex_new;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_mutex_new                   # -- Begin function _xt_mutex_new
	.p2align	4, 0x90
_xt_mutex_new:                          # @_xt_mutex_new
# %bb.0:
	push	rsi
	sub	rsp, 32
	call	GetProcessHeap
	mov	r8d, 16
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rsi, [rax + 8]
	test	rax, rax
	cmove	rsi, rax
	je	.LBB96_2
# %bb.1:
	mov	rcx, rsi
	call	InitializeSRWLock
.LBB96_2:
	mov	rax, rsi
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_mutex_free;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_mutex_free                  # -- Begin function _xt_mutex_free
	.p2align	4, 0x90
_xt_mutex_free:                         # @_xt_mutex_free
# %bb.0:
	push	rsi
	sub	rsp, 32
	test	rcx, rcx
	je	.LBB97_1
# %bb.2:
	mov	rsi, rcx
	call	GetProcessHeap
	add	rsi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rsi
	add	rsp, 32
	pop	rsi
	jmp	HeapFree                        # TAILCALL
.LBB97_1:
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_mutex_lock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_mutex_lock                  # -- Begin function _xt_mutex_lock
	.p2align	4, 0x90
_xt_mutex_lock:                         # @_xt_mutex_lock
# %bb.0:
	test	rcx, rcx
	jne	AcquireSRWLockExclusive         # TAILCALL
# %bb.1:
	ret
                                        # -- End function
	.def	_xt_mutex_unlock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_mutex_unlock                # -- Begin function _xt_mutex_unlock
	.p2align	4, 0x90
_xt_mutex_unlock:                       # @_xt_mutex_unlock
# %bb.0:
	test	rcx, rcx
	jne	ReleaseSRWLockExclusive         # TAILCALL
# %bb.1:
	ret
                                        # -- End function
	.def	_xt_mutex_trylock;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_mutex_trylock               # -- Begin function _xt_mutex_trylock
	.p2align	4, 0x90
_xt_mutex_trylock:                      # @_xt_mutex_trylock
# %bb.0:
	sub	rsp, 40
	test	rcx, rcx
	je	.LBB100_1
# %bb.2:
	call	TryAcquireSRWLockExclusive
	mov	ecx, eax
	xor	eax, eax
	test	cl, cl
	setne	al
	add	rsp, 40
	ret
.LBB100_1:
	xor	eax, eax
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xt_cond_new;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_cond_new                    # -- Begin function _xt_cond_new
	.p2align	4, 0x90
_xt_cond_new:                           # @_xt_cond_new
# %bb.0:
	push	rsi
	sub	rsp, 32
	call	GetProcessHeap
	mov	r8d, 16
	mov	rcx, rax
	mov	edx, 8
	call	HeapAlloc
	lea	rsi, [rax + 8]
	test	rax, rax
	cmove	rsi, rax
	je	.LBB101_2
# %bb.1:
	mov	rcx, rsi
	call	InitializeConditionVariable
.LBB101_2:
	mov	rax, rsi
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_cond_free;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_cond_free                   # -- Begin function _xt_cond_free
	.p2align	4, 0x90
_xt_cond_free:                          # @_xt_cond_free
# %bb.0:
	push	rsi
	sub	rsp, 32
	test	rcx, rcx
	je	.LBB102_1
# %bb.2:
	mov	rsi, rcx
	call	GetProcessHeap
	add	rsi, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rsi
	add	rsp, 32
	pop	rsi
	jmp	HeapFree                        # TAILCALL
.LBB102_1:
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_cond_wait;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_cond_wait                   # -- Begin function _xt_cond_wait
	.p2align	4, 0x90
_xt_cond_wait:                          # @_xt_cond_wait
# %bb.0:
	test	rcx, rcx
	sete	al
	test	rdx, rdx
	sete	r8b
	or	r8b, al
	jne	.LBB103_1
# %bb.2:
	mov	r8d, -1
	xor	r9d, r9d
	jmp	SleepConditionVariableSRW       # TAILCALL
.LBB103_1:
	ret
                                        # -- End function
	.def	_xt_cond_signal;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_cond_signal                 # -- Begin function _xt_cond_signal
	.p2align	4, 0x90
_xt_cond_signal:                        # @_xt_cond_signal
# %bb.0:
	test	rcx, rcx
	jne	WakeConditionVariable           # TAILCALL
# %bb.1:
	ret
                                        # -- End function
	.def	_xt_cond_broadcast;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_cond_broadcast              # -- Begin function _xt_cond_broadcast
	.p2align	4, 0x90
_xt_cond_broadcast:                     # @_xt_cond_broadcast
# %bb.0:
	test	rcx, rcx
	jne	WakeAllConditionVariable        # TAILCALL
# %bb.1:
	ret
                                        # -- End function
	.def	_xt_sem_new;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_sem_new                     # -- Begin function _xt_sem_new
	.p2align	4, 0x90
_xt_sem_new:                            # @_xt_sem_new
# %bb.0:
	mov	edx, ecx
	xor	eax, eax
	test	ecx, ecx
	cmovle	edx, eax
	xor	ecx, ecx
	mov	r8d, 2147483647
	xor	r9d, r9d
	jmp	CreateSemaphoreA                # TAILCALL
                                        # -- End function
	.def	_xt_sem_free;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_sem_free                    # -- Begin function _xt_sem_free
	.p2align	4, 0x90
_xt_sem_free:                           # @_xt_sem_free
# %bb.0:
	test	rcx, rcx
	jne	CloseHandle                     # TAILCALL
# %bb.1:
	ret
                                        # -- End function
	.def	_xt_sem_wait;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_sem_wait                    # -- Begin function _xt_sem_wait
	.p2align	4, 0x90
_xt_sem_wait:                           # @_xt_sem_wait
# %bb.0:
	test	rcx, rcx
	je	.LBB108_1
# %bb.2:
	mov	edx, -1
	jmp	WaitForSingleObject             # TAILCALL
.LBB108_1:
	ret
                                        # -- End function
	.def	_xt_sem_post;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_sem_post                    # -- Begin function _xt_sem_post
	.p2align	4, 0x90
_xt_sem_post:                           # @_xt_sem_post
# %bb.0:
	test	rcx, rcx
	je	.LBB109_1
# %bb.2:
	mov	edx, 1
	xor	r8d, r8d
	jmp	ReleaseSemaphore                # TAILCALL
.LBB109_1:
	ret
                                        # -- End function
	.def	_xt_sem_trywait;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_sem_trywait                 # -- Begin function _xt_sem_trywait
	.p2align	4, 0x90
_xt_sem_trywait:                        # @_xt_sem_trywait
# %bb.0:
	sub	rsp, 40
	test	rcx, rcx
	je	.LBB110_1
# %bb.2:
	xor	edx, edx
	call	WaitForSingleObject
	mov	ecx, eax
	xor	eax, eax
	test	ecx, ecx
	sete	al
	add	rsp, 40
	ret
.LBB110_1:
	xor	eax, eax
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xt_tls_new;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_tls_new                     # -- Begin function _xt_tls_new
	.p2align	4, 0x90
_xt_tls_new:                            # @_xt_tls_new
# %bb.0:
	jmp	TlsAlloc                        # TAILCALL
                                        # -- End function
	.def	_xt_tls_set;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_tls_set                     # -- Begin function _xt_tls_set
	.p2align	4, 0x90
_xt_tls_set:                            # @_xt_tls_set
# %bb.0:
	jmp	TlsSetValue                     # TAILCALL
                                        # -- End function
	.def	_xt_tls_get;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_tls_get                     # -- Begin function _xt_tls_get
	.p2align	4, 0x90
_xt_tls_get:                            # @_xt_tls_get
# %bb.0:
	jmp	TlsGetValue                     # TAILCALL
                                        # -- End function
	.def	_xtc_warm_busy;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_warm_busy                  # -- Begin function _xtc_warm_busy
	.p2align	4, 0x90
_xtc_warm_busy:                         # @_xtc_warm_busy
# %bb.0:
	xchg	dword ptr [rip + xt_warm_busy], ecx
	ret
                                        # -- End function
	.def	_xtc_on_exit_drain;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_on_exit_drain              # -- Begin function _xtc_on_exit_drain
	.p2align	4, 0x90
_xtc_on_exit_drain:                     # @_xtc_on_exit_drain
# %bb.0:
	mov	qword ptr [rip + xt_exit_drain_recv], rdx
	mov	qword ptr [rip + xt_exit_drain_code], rcx
	ret
                                        # -- End function
	.def	_xtc_exit_wait;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_exit_wait                  # -- Begin function _xtc_exit_wait
	.p2align	4, 0x90
_xtc_exit_wait:                         # @_xtc_exit_wait
# %bb.0:
	push	rsi
	sub	rsp, 32
	mov	rax, qword ptr [rip + xt_exit_drain_code]
	test	rax, rax
	je	.LBB116_2
# %bb.1:
	mov	qword ptr [rip + xt_exit_drain_code], 0
	mov	rcx, qword ptr [rip + xt_exit_drain_recv]
	call	rax
.LBB116_2:
	mov	esi, 5000
	.p2align	4, 0x90
.LBB116_3:                              # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rip + xt_warm_busy]
	test	eax, eax
	je	.LBB116_5
# %bb.4:                                #   in Loop: Header=BB116_3 Depth=1
	mov	ecx, 1
	call	Sleep
	dec	esi
	jne	.LBB116_3
.LBB116_5:
	add	rsp, 32
	pop	rsi
	ret
                                        # -- End function
	.def	_xt_atomic_load_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_load_i32             # -- Begin function _xt_atomic_load_i32
	.p2align	4, 0x90
_xt_atomic_load_i32:                    # @_xt_atomic_load_i32
# %bb.0:
	test	rcx, rcx
	je	.LBB117_1
# %bb.2:
	mov	eax, dword ptr [rcx]
	ret
.LBB117_1:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xt_atomic_store_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_store_i32            # -- Begin function _xt_atomic_store_i32
	.p2align	4, 0x90
_xt_atomic_store_i32:                   # @_xt_atomic_store_i32
# %bb.0:
	test	rcx, rcx
	je	.LBB118_2
# %bb.1:
	xchg	dword ptr [rcx], edx
.LBB118_2:
	ret
                                        # -- End function
	.def	_xt_atomic_add_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_add_i32              # -- Begin function _xt_atomic_add_i32
	.p2align	4, 0x90
_xt_atomic_add_i32:                     # @_xt_atomic_add_i32
# %bb.0:
	test	rcx, rcx
	je	.LBB119_1
# %bb.2:
	mov	eax, edx
	lock		xadd	dword ptr [rcx], eax
	add	eax, edx
	ret
.LBB119_1:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xt_atomic_xchg_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_xchg_i32             # -- Begin function _xt_atomic_xchg_i32
	.p2align	4, 0x90
_xt_atomic_xchg_i32:                    # @_xt_atomic_xchg_i32
# %bb.0:
	test	rcx, rcx
	je	.LBB120_1
# %bb.2:
	mov	eax, edx
	xchg	dword ptr [rcx], eax
	ret
.LBB120_1:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xt_atomic_cas_i32;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_cas_i32              # -- Begin function _xt_atomic_cas_i32
	.p2align	4, 0x90
_xt_atomic_cas_i32:                     # @_xt_atomic_cas_i32
# %bb.0:
	test	rcx, rcx
	je	.LBB121_1
# %bb.2:
	mov	eax, edx
	lock		cmpxchg	dword ptr [rcx], r8d
	mov	eax, 0
	sete	al
	ret
.LBB121_1:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xt_atomic_load_ptr;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_load_ptr             # -- Begin function _xt_atomic_load_ptr
	.p2align	4, 0x90
_xt_atomic_load_ptr:                    # @_xt_atomic_load_ptr
# %bb.0:
	test	rcx, rcx
	je	.LBB122_1
# %bb.2:
	mov	rax, qword ptr [rcx]
	ret
.LBB122_1:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xt_atomic_store_ptr;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_store_ptr            # -- Begin function _xt_atomic_store_ptr
	.p2align	4, 0x90
_xt_atomic_store_ptr:                   # @_xt_atomic_store_ptr
# %bb.0:
	test	rcx, rcx
	je	.LBB123_2
# %bb.1:
	xchg	qword ptr [rcx], rdx
.LBB123_2:
	ret
                                        # -- End function
	.def	_xt_atomic_cas_ptr;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_atomic_cas_ptr              # -- Begin function _xt_atomic_cas_ptr
	.p2align	4, 0x90
_xt_atomic_cas_ptr:                     # @_xt_atomic_cas_ptr
# %bb.0:
	test	rcx, rcx
	je	.LBB124_1
# %bb.2:
	mov	rax, rdx
	lock		cmpxchg	qword ptr [rcx], r8
	mov	eax, 0
	sete	al
	ret
.LBB124_1:
	xor	eax, eax
	ret
                                        # -- End function
	.def	_xt_simd_select;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_simd_select                 # -- Begin function _xt_simd_select
	.p2align	4, 0x90
_xt_simd_select:                        # @_xt_simd_select
# %bb.0:
	push	rsi
	push	rdi
	push	rbp
	push	rbx
	sub	rsp, 56
	mov	edi, edx
	mov	rsi, rcx
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	xor	ebp, ebp
	not	ecx
	test	ecx, 402657280
	jne	.LBB125_4
# %bb.1:
	xor	ebp, ebp
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	1
	.byte	208

	#NO_APP
	mov	r8d, eax
	not	r8d
	test	r8b, 6
	jne	.LBB125_4
# %bb.2:
	xor	ebp, ebp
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
	and	r8d, 224
	xor	ebp, ebp
	or	r8d, ebx
	sete	bpl
	inc	ebp
.LBB125_4:
	lea	rcx, [rip + .L.str.1]
	lea	rbx, [rip + xt_env.buf]
	mov	rdx, rbx
	mov	r8d, 32
	call	GetEnvironmentVariableA
	add	eax, -32
	xor	ecx, ecx
	cmp	eax, -31
	cmovae	rcx, rbx
	jae	.LBB125_5
.LBB125_28:
	mov	r9d, ebp
	jmp	.LBB125_29
.LBB125_5:
	movzx	eax, byte ptr [rcx]
	test	al, al
	je	.LBB125_6
# %bb.7:
	lea	r9, [rcx + 1]
	lea	rdx, [rip + .L.str.2]
	mov	r8d, eax
	.p2align	4, 0x90
.LBB125_8:                              # =>This Inner Loop Header: Depth=1
	cmp	r8b, byte ptr [rdx]
	jne	.LBB125_10
# %bb.9:                                #   in Loop: Header=BB125_8 Depth=1
	inc	rdx
	movzx	r8d, byte ptr [r9]
	inc	r9
	test	r8b, r8b
	jne	.LBB125_8
	jmp	.LBB125_10
.LBB125_6:
	lea	rdx, [rip + .L.str.2]
	mov	r8d, eax
.LBB125_10:
	xor	r9d, r9d
	cmp	r8b, byte ptr [rdx]
	cmovne	r9d, ebp
	je	.LBB125_29
# %bb.11:
	test	al, al
	je	.LBB125_12
# %bb.13:
	lea	r9, [rcx + 1]
	lea	rdx, [rip + .L.str.3]
	mov	r8d, eax
	.p2align	4, 0x90
.LBB125_14:                             # =>This Inner Loop Header: Depth=1
	cmp	r8b, byte ptr [rdx]
	jne	.LBB125_16
# %bb.15:                               #   in Loop: Header=BB125_14 Depth=1
	inc	rdx
	movzx	r8d, byte ptr [r9]
	inc	r9
	test	r8b, r8b
	jne	.LBB125_14
.LBB125_16:
	cmp	r8b, byte ptr [rdx]
	jne	.LBB125_19
.LBB125_17:
	mov	r9d, 1
	test	ebp, ebp
	je	.LBB125_18
.LBB125_29:
	test	r9d, r9d
	mov	eax, 1
	cmovle	eax, r9d
	mov	dword ptr [rip + _xt_simd_level], eax
	test	edi, edi
	je	.LBB125_32
# %bb.30:
	mov	ecx, edi
	mov	eax, eax
	inc	rax
	lea	rcx, [rcx + 2*rcx]
	xor	edx, edx
	.p2align	4, 0x90
.LBB125_31:                             # =>This Inner Loop Header: Depth=1
	mov	r8d, edx
	mov	r8, qword ptr [rsi + 8*r8]
	lea	r9d, [rax + rdx]
	mov	r9, qword ptr [rsi + 8*r9]
	mov	qword ptr [r8], r9
	add	rdx, 3
	cmp	rcx, rdx
	jne	.LBB125_31
.LBB125_32:
	add	rsp, 56
	pop	rbx
	pop	rbp
	pop	rdi
	pop	rsi
	ret
.LBB125_12:
	lea	rdx, [rip + .L.str.3]
	mov	r8d, eax
	cmp	r8b, byte ptr [rdx]
	je	.LBB125_17
.LBB125_19:
	test	al, al
	je	.LBB125_20
# %bb.21:
	inc	rcx
	lea	rdx, [rip + .L.str.4]
	.p2align	4, 0x90
.LBB125_22:                             # =>This Inner Loop Header: Depth=1
	cmp	al, byte ptr [rdx]
	jne	.LBB125_24
# %bb.23:                               #   in Loop: Header=BB125_22 Depth=1
	inc	rdx
	movzx	eax, byte ptr [rcx]
	inc	rcx
	test	al, al
	jne	.LBB125_22
	jmp	.LBB125_24
.LBB125_18:
	mov	dword ptr [rsp + 48], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_simd_pick.msg]
	lea	r9, [rsp + 48]
	mov	rcx, rax
	mov	r8d, 66
	jmp	.LBB125_27
.LBB125_20:
	lea	rdx, [rip + .L.str.4]
.LBB125_24:
	cmp	ebp, 1
	ja	.LBB125_28
# %bb.25:
	cmp	al, byte ptr [rdx]
	jne	.LBB125_28
# %bb.26:
	mov	dword ptr [rsp + 52], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_simd_pick.msg.5]
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	r8d, 82
.LBB125_27:
	call	WriteFile
	jmp	.LBB125_28
                                        # -- End function
	.def	_xt_simd_select4;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_simd_select4                # -- Begin function _xt_simd_select4
	.p2align	4, 0x90
_xt_simd_select4:                       # @_xt_simd_select4
# %bb.0:
	push	rsi
	push	rdi
	push	rbp
	push	rbx
	sub	rsp, 56
	mov	edi, edx
	mov	rsi, rcx
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	xor	ebp, ebp
	not	ecx
	test	ecx, 402657280
	jne	.LBB126_4
# %bb.1:
	xor	ebp, ebp
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	1
	.byte	208

	#NO_APP
	mov	r8d, eax
	not	r8d
	test	r8b, 6
	jne	.LBB126_4
# %bb.2:
	xor	ebp, ebp
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB126_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	r8d, 224
	xor	ebp, ebp
	or	r8d, ebx
	sete	bpl
	inc	ebp
.LBB126_4:
	lea	rcx, [rip + .L.str.1]
	lea	rbx, [rip + xt_env.buf]
	mov	rdx, rbx
	mov	r8d, 32
	call	GetEnvironmentVariableA
	add	eax, -32
	xor	ecx, ecx
	cmp	eax, -31
	cmovae	rcx, rbx
	jae	.LBB126_5
.LBB126_28:
	mov	r8d, ebp
	jmp	.LBB126_29
.LBB126_5:
	movzx	eax, byte ptr [rcx]
	test	al, al
	je	.LBB126_6
# %bb.7:
	lea	r8, [rcx + 1]
	lea	rdx, [rip + .L.str.2]
	mov	r9d, eax
	.p2align	4, 0x90
.LBB126_8:                              # =>This Inner Loop Header: Depth=1
	cmp	r9b, byte ptr [rdx]
	jne	.LBB126_10
# %bb.9:                                #   in Loop: Header=BB126_8 Depth=1
	inc	rdx
	movzx	r9d, byte ptr [r8]
	inc	r8
	test	r9b, r9b
	jne	.LBB126_8
	jmp	.LBB126_10
.LBB126_6:
	lea	rdx, [rip + .L.str.2]
	mov	r9d, eax
.LBB126_10:
	xor	r8d, r8d
	cmp	r9b, byte ptr [rdx]
	cmovne	r8d, ebp
	je	.LBB126_29
# %bb.11:
	test	al, al
	je	.LBB126_12
# %bb.13:
	lea	r9, [rcx + 1]
	lea	rdx, [rip + .L.str.3]
	mov	r8d, eax
	.p2align	4, 0x90
.LBB126_14:                             # =>This Inner Loop Header: Depth=1
	cmp	r8b, byte ptr [rdx]
	jne	.LBB126_16
# %bb.15:                               #   in Loop: Header=BB126_14 Depth=1
	inc	rdx
	movzx	r8d, byte ptr [r9]
	inc	r9
	test	r8b, r8b
	jne	.LBB126_14
.LBB126_16:
	cmp	r8b, byte ptr [rdx]
	jne	.LBB126_19
.LBB126_17:
	mov	r8d, 1
	test	ebp, ebp
	je	.LBB126_18
.LBB126_29:
	mov	dword ptr [rip + _xt_simd_level], r8d
	test	edi, edi
	je	.LBB126_32
# %bb.30:
	mov	eax, edi
	mov	ecx, r8d
	inc	rcx
	shl	rax, 2
	xor	edx, edx
	.p2align	4, 0x90
.LBB126_31:                             # =>This Inner Loop Header: Depth=1
	mov	r8d, edx
	mov	r8, qword ptr [rsi + 8*r8]
	lea	r9d, [rcx + rdx]
	mov	r9, qword ptr [rsi + 8*r9]
	mov	qword ptr [r8], r9
	add	rdx, 4
	cmp	rax, rdx
	jne	.LBB126_31
.LBB126_32:
	add	rsp, 56
	pop	rbx
	pop	rbp
	pop	rdi
	pop	rsi
	ret
.LBB126_12:
	lea	rdx, [rip + .L.str.3]
	mov	r8d, eax
	cmp	r8b, byte ptr [rdx]
	je	.LBB126_17
.LBB126_19:
	test	al, al
	je	.LBB126_20
# %bb.21:
	inc	rcx
	lea	rdx, [rip + .L.str.4]
	.p2align	4, 0x90
.LBB126_22:                             # =>This Inner Loop Header: Depth=1
	cmp	al, byte ptr [rdx]
	jne	.LBB126_24
# %bb.23:                               #   in Loop: Header=BB126_22 Depth=1
	inc	rdx
	movzx	eax, byte ptr [rcx]
	inc	rcx
	test	al, al
	jne	.LBB126_22
	jmp	.LBB126_24
.LBB126_18:
	mov	dword ptr [rsp + 48], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_simd_pick.msg]
	lea	r9, [rsp + 48]
	mov	rcx, rax
	mov	r8d, 66
	jmp	.LBB126_27
.LBB126_20:
	lea	rdx, [rip + .L.str.4]
.LBB126_24:
	cmp	ebp, 1
	ja	.LBB126_28
# %bb.25:
	cmp	al, byte ptr [rdx]
	jne	.LBB126_28
# %bb.26:
	mov	dword ptr [rsp + 52], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + xt_simd_pick.msg.5]
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	r8d, 82
.LBB126_27:
	call	WriteFile
	jmp	.LBB126_28
                                        # -- End function
	.def	_xtc_sinit_run;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_sinit_run                  # -- Begin function _xtc_sinit_run
	.p2align	4, 0x90
_xtc_sinit_run:                         # @_xtc_sinit_run
# %bb.0:
	push	r15
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 32
	test	rcx, rcx
	je	.LBB127_35
# %bb.1:
	mov	rbx, r8
	mov	rdi, rdx
	mov	rsi, rcx
	lea	r14, [rip + xt_sinit_flag]
	lea	r15, [rip + xt_sinit_owner]
	jmp	.LBB127_2
	.p2align	4, 0x90
.LBB127_14:                             #   in Loop: Header=BB127_2 Depth=1
	call	SwitchToThread
	xor	eax, eax
.LBB127_21:                             #   in Loop: Header=BB127_2 Depth=1
	test	eax, eax
	jne	.LBB127_22
.LBB127_2:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB127_3 Depth 2
                                        #       Child Loop BB127_4 Depth 3
                                        #     Child Loop BB127_9 Depth 2
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB127_5
	.p2align	4, 0x90
.LBB127_3:                              #   Parent Loop BB127_2 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB127_4 Depth 3
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB127_5
.LBB127_4:                              #   Parent Loop BB127_2 Depth=1
                                        #     Parent Loop BB127_3 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB127_4
	jmp	.LBB127_3
	.p2align	4, 0x90
.LBB127_5:                              #   in Loop: Header=BB127_2 Depth=1
	movzx	eax, byte ptr [rsi]
	test	eax, eax
	je	.LBB127_15
# %bb.6:                                #   in Loop: Header=BB127_2 Depth=1
	cmp	eax, 2
	jne	.LBB127_7
.LBB127_18:                             #   in Loop: Header=BB127_2 Depth=1
	mov	eax, 1
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB127_20
	jmp	.LBB127_21
	.p2align	4, 0x90
.LBB127_15:                             #   in Loop: Header=BB127_2 Depth=1
	mov	byte ptr [rsi], 1
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	cmp	rax, 31
	jg	.LBB127_17
# %bb.16:                               #   in Loop: Header=BB127_2 Depth=1
	mov	qword ptr [r14 + 8*rax], rsi
	call	GetCurrentThreadId
	movsxd	rcx, dword ptr [rip + xt_sinit_n]
	mov	dword ptr [r15 + 4*rcx], eax
	lea	eax, [rcx + 1]
	mov	dword ptr [rip + xt_sinit_n], eax
.LBB127_17:                             #   in Loop: Header=BB127_2 Depth=1
	mov	eax, 2
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB127_21
.LBB127_20:                             #   in Loop: Header=BB127_2 Depth=1
	mov	dword ptr [rip + xt_rt_spin], 0
	jmp	.LBB127_21
	.p2align	4, 0x90
.LBB127_7:                              #   in Loop: Header=BB127_2 Depth=1
	call	GetCurrentThreadId
	movsxd	rcx, dword ptr [rip + xt_sinit_n]
	test	rcx, rcx
	jle	.LBB127_12
# %bb.8:                                #   in Loop: Header=BB127_2 Depth=1
	shl	rcx, 3
	xor	edx, edx
	mov	r8, r15
	jmp	.LBB127_9
	.p2align	4, 0x90
.LBB127_11:                             #   in Loop: Header=BB127_9 Depth=2
	add	r8, 4
	add	rdx, 8
	cmp	rcx, rdx
	je	.LBB127_12
.LBB127_9:                              #   Parent Loop BB127_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	cmp	qword ptr [rdx + r14], rsi
	jne	.LBB127_11
# %bb.10:                               #   in Loop: Header=BB127_9 Depth=2
	cmp	dword ptr [r8], eax
	jne	.LBB127_11
	jmp	.LBB127_18
	.p2align	4, 0x90
.LBB127_12:                             #   in Loop: Header=BB127_2 Depth=1
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB127_14
# %bb.13:                               #   in Loop: Header=BB127_2 Depth=1
	mov	dword ptr [rip + xt_rt_spin], 0
	jmp	.LBB127_14
.LBB127_22:
	cmp	eax, 1
	je	.LBB127_35
# %bb.23:
	test	rdi, rdi
	je	.LBB127_25
# %bb.24:
	mov	rcx, rbx
	call	rdi
.LBB127_25:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB127_28
	.p2align	4, 0x90
.LBB127_26:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB127_27 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB127_28
.LBB127_27:                             #   Parent Loop BB127_26 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB127_27
	jmp	.LBB127_26
.LBB127_28:
	mov	byte ptr [rsi], 2
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	test	rax, rax
	jle	.LBB127_33
# %bb.29:
	lea	rdx, [4*rax]
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB127_31:                             # =>This Inner Loop Header: Depth=1
	cmp	qword ptr [r14], rsi
	je	.LBB127_32
# %bb.30:                               #   in Loop: Header=BB127_31 Depth=1
	add	rcx, 4
	add	r14, 8
	cmp	rdx, rcx
	jne	.LBB127_31
.LBB127_33:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB127_35
.LBB127_34:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB127_35:
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	pop	r15
	ret
.LBB127_32:
	lea	edx, [rax - 1]
	mov	dword ptr [rip + xt_sinit_n], edx
	lea	rdx, [rip + xt_sinit_flag]
	mov	rdx, qword ptr [rdx + 8*rax - 8]
	mov	qword ptr [r14], rdx
	lea	rdx, [rip + xt_sinit_owner]
	mov	eax, dword ptr [rdx + 4*rax - 4]
	mov	dword ptr [rcx + rdx], eax
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB127_34
	jmp	.LBB127_35
                                        # -- End function
	.def	_xt_thread_exiting;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_thread_exiting              # -- Begin function _xt_thread_exiting
	.p2align	4, 0x90
_xt_thread_exiting:                     # @_xt_thread_exiting
# %bb.0:
	ret
                                        # -- End function
	.def	_xt_div_zero;
	.scl	2;
	.type	32;
	.endef
	.globl	_xt_div_zero                    # -- Begin function _xt_div_zero
	.p2align	4, 0x90
_xt_div_zero:                           # @_xt_div_zero
# %bb.0:
	push	rsi
	push	rdi
	sub	rsp, 56
	mov	rsi, rcx
	mov	rax, qword ptr [rip + xt_dz_hook_code]
	test	rax, rax
	je	.LBB129_2
# %bb.1:
	mov	rcx, qword ptr [rip + xt_dz_hook_recv]
	mov	rdx, rsi
	call	rax
.LBB129_2:
	call	GetCurrentThreadId
	mov	ecx, eax
	inc	ecx
	xor	eax, eax
	lock		cmpxchg	dword ptr [rip + _xt_div_zero.owner], ecx
	sete	dl
	cmp	eax, ecx
	sete	al
	or	al, dl
	je	.LBB129_3
# %bb.4:
	test	dl, dl
	je	.LBB129_7
# %bb.5:
	mov	rax, qword ptr [rip + xt_exit_drain_code]
	test	rax, rax
	je	.LBB129_7
# %bb.6:
	mov	qword ptr [rip + xt_exit_drain_code], 0
	mov	rcx, qword ptr [rip + xt_exit_drain_recv]
	call	rax
.LBB129_7:
	xor	edi, edi
	.p2align	4, 0x90
.LBB129_8:                              # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rsi + rdi], 0
	lea	rdi, [rdi + 1]
	jne	.LBB129_8
# %bb.9:
	dec	edi
	mov	dword ptr [rsp + 44], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + _xt_div_zero.head]
	lea	r9, [rsp + 44]
	mov	rcx, rax
	mov	r8d, 5
	call	WriteFile
	mov	dword ptr [rsp + 48], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	r9, [rsp + 48]
	mov	rcx, rax
	mov	rdx, rsi
	mov	r8d, edi
	call	WriteFile
	mov	dword ptr [rsp + 52], 0
	mov	ecx, -12
	call	GetStdHandle
	mov	qword ptr [rsp + 32], 0
	lea	rdx, [rip + _xt_div_zero.tail]
	lea	r9, [rsp + 52]
	mov	rcx, rax
	mov	r8d, 27
	call	WriteFile
	mov	ecx, 70
	call	_xt_exit
	add	rsp, 56
	pop	rdi
	pop	rsi
	ret
	.p2align	4, 0x90
.LBB129_3:                              # =>This Inner Loop Header: Depth=1
	mov	ecx, 100
	call	Sleep
	jmp	.LBB129_3
                                        # -- End function
	.def	_xtc_simd_set_free_hook;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_set_free_hook         # -- Begin function _xtc_simd_set_free_hook
	.p2align	4, 0x90
_xtc_simd_set_free_hook:                # @_xtc_simd_set_free_hook
# %bb.0:
	mov	qword ptr [rip + _xtc_simd_free_hook], rcx
	ret
                                        # -- End function
	.def	_xtc_simd_unregister;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_simd_unregister            # -- Begin function _xtc_simd_unregister
	.p2align	4, 0x90
_xtc_simd_unregister:                   # @_xtc_simd_unregister
# %bb.0:
	push	rsi
	push	rdi
	sub	rsp, 40
	test	rcx, rcx
	je	.LBB131_31
# %bb.1:
	mov	rsi, rcx
	call	_xtc_simd_unwatch
	cmp	qword ptr [rip + _xtc_simd_free_hook], 0
	movabs	rdi, 2305843009213693950
	je	.LBB131_16
# %bb.2:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB131_5
	.p2align	4, 0x90
.LBB131_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB131_4 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB131_5
.LBB131_4:                              #   Parent Loop BB131_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB131_4
	jmp	.LBB131_3
.LBB131_5:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB131_6
# %bb.7:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	.p2align	4, 0x90
.LBB131_8:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rdi
	cmp	qword ptr [rdx + 8*r8], rsi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB131_8
	jmp	.LBB131_9
.LBB131_6:
	xor	eax, eax
.LBB131_9:
	mov	rdx, -1
	test	rax, rax
	je	.LBB131_12
# %bb.10:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	mov	rax, qword ptr [rcx + rax - 8]
	sub	rax, rsi
	jbe	.LBB131_12
# %bb.11:
	mov	rdx, rax
.LBB131_12:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB131_14
# %bb.13:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB131_14:
	test	rdx, rdx
	jle	.LBB131_16
# %bb.15:
	mov	rcx, rsi
                                        # kill: def $edx killed $edx killed $rdx
	call	qword ptr [rip + _xtc_simd_free_hook]
.LBB131_16:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB131_19
	.p2align	4, 0x90
.LBB131_17:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB131_18 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB131_19
.LBB131_18:                             #   Parent Loop BB131_17 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB131_18
	jmp	.LBB131_17
.LBB131_19:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB131_20
# %bb.21:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	mov	r8, rax
	.p2align	4, 0x90
.LBB131_22:                             # =>This Inner Loop Header: Depth=1
	lea	r9, [r8 + rcx]
	mov	r10, r9
	shr	r10
	and	r9, rdi
	cmp	qword ptr [rdx + 8*r9], rsi
	lea	r9, [r10 + 1]
	cmova	r8, r10
	cmovbe	rcx, r9
	cmp	rcx, r8
	jb	.LBB131_22
# %bb.23:
	test	rcx, rcx
	jne	.LBB131_24
	jmp	.LBB131_29
.LBB131_20:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB131_29
.LBB131_24:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	mov	r9, rcx
	shl	r9, 4
	cmp	qword ptr [rdx + r9 - 16], rsi
	jne	.LBB131_29
# %bb.25:
	cmp	rcx, rax
	jae	.LBB131_28
# %bb.26:
	mov	r8, qword ptr [rip + xt_simd_flag]
	add	rdx, r9
	.p2align	4, 0x90
.LBB131_27:                             # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdx]
	movups	xmmword ptr [rdx - 16], xmm0
	movzx	r9d, byte ptr [r8 + rcx]
	mov	byte ptr [r8 + rcx - 1], r9b
	inc	rcx
	add	rdx, 16
	cmp	rax, rcx
	jne	.LBB131_27
.LBB131_28:
	dec	rax
	mov	qword ptr [rip + xt_simd_n], rax
.LBB131_29:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB131_31
# %bb.30:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB131_31:
	add	rsp, 40
	pop	rdi
	pop	rsi
	ret
                                        # -- End function
	.def	_xtc_on_div_zero;
	.scl	2;
	.type	32;
	.endef
	.globl	_xtc_on_div_zero                # -- Begin function _xtc_on_div_zero
	.p2align	4, 0x90
_xtc_on_div_zero:                       # @_xtc_on_div_zero
# %bb.0:
	mov	qword ptr [rip + xt_dz_hook_recv], rdx
	mov	qword ptr [rip + xt_dz_hook_code], rcx
	ret
                                        # -- End function
	.def	xt_simd_veh;
	.scl	3;
	.type	32;
	.endef
	.p2align	4, 0x90                         # -- Begin function xt_simd_veh
xt_simd_veh:                            # @xt_simd_veh
# %bb.0:
	push	rsi
	push	rdi
	sub	rsp, 40
	mov	rcx, qword ptr [rcx]
	xor	esi, esi
	cmp	dword ptr [rcx], -1073741819
	jne	.LBB133_25
# %bb.1:
	mov	rax, qword ptr [rcx + 32]
	cmp	rax, 1
	ja	.LBB133_25
# %bb.2:
	mov	rcx, qword ptr [rcx + 40]
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB133_5
	.p2align	4, 0x90
.LBB133_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB133_4 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_rt_spin], edx
	test	edx, edx
	je	.LBB133_5
.LBB133_4:                              #   Parent Loop BB133_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_rt_spin]
	test	edx, edx
	jne	.LBB133_4
	jmp	.LBB133_3
.LBB133_5:
	mov	rdx, qword ptr [rip + xt_simd_n]
	xor	esi, esi
	test	rdx, rdx
	je	.LBB133_6
# %bb.7:
	mov	r9, qword ptr [rip + xt_simd_tab]
	xor	r8d, r8d
	movabs	r10, 2305843009213693950
	.p2align	4, 0x90
.LBB133_8:                              # =>This Inner Loop Header: Depth=1
	lea	r11, [rdx + r8]
	mov	rdi, r11
	shr	rdi
	and	r11, r10
	cmp	qword ptr [r9 + 8*r11], rcx
	lea	r11, [rdi + 1]
	cmova	rdx, rdi
	cmovbe	r8, r11
	cmp	r8, rdx
	jb	.LBB133_8
# %bb.9:
	test	r8, r8
	jne	.LBB133_10
	jmp	.LBB133_17
.LBB133_6:
	xor	r8d, r8d
	test	r8, r8
	je	.LBB133_17
.LBB133_10:
	mov	r9, qword ptr [rip + xt_simd_tab]
	lea	r10, [2*r8 - 2]
	cmp	qword ptr [r9 + 8*r10 + 8], rcx
	jbe	.LBB133_11
# %bb.12:
	lea	rcx, [r8 - 1]
	mov	r11, qword ptr [rip + xt_simd_flag]
	movzx	edi, byte ptr [r11 + rcx]
	test	dil, 2
	jne	.LBB133_13
# %bb.14:
	xor	edx, edx
	mov	esi, 1
	cmp	rax, 1
	jne	.LBB133_18
# %bb.15:
	mov	eax, edi
	and	eax, 1
	je	.LBB133_18
# %bb.16:
	lea	rax, [2*r8 - 1]
	and	dil, -4
	mov	byte ptr [r11 + rcx], dil
	mov	rcx, qword ptr [r9 + 8*r10]
	mov	rdx, qword ptr [r9 + 8*rax]
	sub	rdx, rcx
	add	rdx, 16383
	and	rdx, -16384
	mov	dword ptr [rsp + 36], 0
	lea	r9, [rsp + 36]
	mov	r8d, 4
	call	VirtualProtect
.LBB133_17:
	xor	edx, edx
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB133_19
	jmp	.LBB133_20
.LBB133_11:
	xor	edx, edx
	xor	esi, esi
.LBB133_18:
	cmp	dword ptr [rip + _xt_threads_active], 0
	je	.LBB133_20
.LBB133_19:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB133_20:
	test	rdx, rdx
	je	.LBB133_24
# %bb.21:
	mov	rax, qword ptr [rip + xt_simd_hook_code]
	test	rax, rax
	je	.LBB133_23
# %bb.22:
	mov	rcx, qword ptr [rip + xt_simd_hook_recv]
	xor	r8d, r8d
	call	rax
	test	eax, eax
	jne	.LBB133_24
.LBB133_23:
	xor	esi, esi
.LBB133_24:
	neg	esi
.LBB133_25:
	mov	eax, esi
	add	rsp, 40
	pop	rdi
	pop	rsi
	ret
.LBB133_13:
	mov	rdx, qword ptr [r9 + 8*r10]
	mov	esi, 1
	cmp	dword ptr [rip + _xt_threads_active], 0
	jne	.LBB133_19
	jmp	.LBB133_20
                                        # -- End function
	.def	xt_wtab_put;
	.scl	3;
	.type	32;
	.endef
	.p2align	4, 0x90                         # -- Begin function xt_wtab_put
xt_wtab_put:                            # @xt_wtab_put
# %bb.0:
	push	r15
	push	r14
	push	rsi
	push	rdi
	push	rbx
	sub	rsp, 32
	mov	rsi, rdx
	mov	rdi, rcx
	mov	rax, qword ptr [rip + xt_wtab_used]
	lea	rax, [2*rax + 2]
	mov	r15, qword ptr [rip + xt_wtab_cap]
	cmp	rax, r15
	jbe	.LBB134_10
# %bb.1:
	mov	rbx, qword ptr [rip + xt_wtab]
	lea	rcx, [r15 + r15]
	test	r15, r15
	mov	eax, 64
	cmovne	rax, rcx
	mov	rcx, qword ptr [rip + xt_wtab_n]
	add	rcx, rcx
	.p2align	4, 0x90
.LBB134_2:                              # =>This Inner Loop Header: Depth=1
	mov	r14, rax
	add	rax, rax
	cmp	rcx, r14
	jae	.LBB134_2
# %bb.3:
	mov	qword ptr [rip + xt_wtab_cap], r14
	shl	r14, 4
	call	GetProcessHeap
	or	r14, 8
	mov	rcx, rax
	mov	edx, 8
	mov	r8, r14
	call	HeapAlloc
	lea	rcx, [rax + 8]
	test	rax, rax
	cmove	rcx, rax
	mov	qword ptr [rip + xt_wtab], rcx
	mov	qword ptr [rip + xt_wtab_n], 0
	mov	qword ptr [rip + xt_wtab_used], 0
	test	r15, r15
	je	.LBB134_8
# %bb.4:
	lea	r14, [rbx + 8]
	jmp	.LBB134_5
	.p2align	4, 0x90
.LBB134_7:                              #   in Loop: Header=BB134_5 Depth=1
	add	r14, 16
	dec	r15
	je	.LBB134_8
.LBB134_5:                              # =>This Inner Loop Header: Depth=1
	mov	rcx, qword ptr [r14 - 8]
	cmp	rcx, 2
	jb	.LBB134_7
# %bb.6:                                #   in Loop: Header=BB134_5 Depth=1
	mov	rdx, qword ptr [r14]
	call	xt_wtab_put
	jmp	.LBB134_7
.LBB134_8:
	test	rbx, rbx
	je	.LBB134_10
# %bb.9:
	call	GetProcessHeap
	add	rbx, -8
	mov	rcx, rax
	xor	edx, edx
	mov	r8, rbx
	call	HeapFree
.LBB134_10:
	mov	rax, rdi
	shr	rax, 3
	mov	rcx, rdi
	shr	rcx, 20
	xor	rcx, rax
	mov	eax, 3982152891
	imul	rax, rcx
	mov	rcx, rax
	shr	rcx, 11
	xor	rcx, rax
	mov	r8, qword ptr [rip + xt_wtab_cap]
	dec	r8
	mov	rax, qword ptr [rip + xt_wtab]
	.p2align	4, 0x90
.LBB134_11:                             # =>This Inner Loop Header: Depth=1
	and	rcx, r8
	mov	rdx, rcx
	shl	rdx, 4
	mov	r9, qword ptr [rax + rdx]
	inc	rcx
	cmp	r9, 1
	ja	.LBB134_11
# %bb.12:
	lea	rcx, [rax + rdx]
	test	r9, r9
	jne	.LBB134_14
# %bb.13:
	inc	qword ptr [rip + xt_wtab_used]
.LBB134_14:
	mov	qword ptr [rcx], rdi
	mov	qword ptr [rax + rdx + 8], rsi
	inc	qword ptr [rip + xt_wtab_n]
	add	rsp, 32
	pop	rbx
	pop	rdi
	pop	rsi
	pop	r14
	pop	r15
	ret
                                        # -- End function
	.bss
	.globl	__xt_stack_guard                # @__xt_stack_guard
	.p2align	3, 0x0
__xt_stack_guard:
	.quad	0                               # 0x0

	.section	.rdata,"dr"
	.p2align	4, 0x0                          # @__xt_stack_fail.msg
__xt_stack_fail.msg:
	.asciz	"xcc: stack smashing detected (a local array was written past its end)\n"

	.bss
	.globl	_xtc_simd_free_hook             # @_xtc_simd_free_hook
	.p2align	3, 0x0
_xtc_simd_free_hook:
	.quad	0

	.lcomm	xt_simd_tab,8,8                 # @xt_simd_tab
	.lcomm	xt_simd_hook_recv,8,8           # @xt_simd_hook_recv
	.lcomm	xt_simd_hook_code,8,8           # @xt_simd_hook_code
	.lcomm	xt_simd_flag,8,8                # @xt_simd_flag
	.lcomm	xt_twin_off,4,4                 # @xt_twin_off
	.lcomm	xt_btab,8,8                     # @xt_btab
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # @_xtc_ca_elem_check.msg
_xtc_ca_elem_check.msg:
	.asciz	"xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n"

	.lcomm	xt_wtab_n,8,8                   # @xt_wtab_n
	.data
	.p2align	3, 0x0                          # @xt_rand_state
xt_rand_state:
	.quad	1                               # 0x1

	.lcomm	xt_clk_origin,8,8               # @xt_clk_origin
	.lcomm	xt_bank_regions,6144,16         # @xt_bank_regions
	.bss
	.globl	_xt_threads_active              # @_xt_threads_active
	.p2align	2, 0x0
_xt_threads_active:
	.long	0                               # 0x0

	.lcomm	xt_rt_spin,4,4                  # @xt_rt_spin
	.lcomm	xt_alloc_spin,4,4               # @xt_alloc_spin
	.lcomm	xt_warm_busy,4,4                # @xt_warm_busy
	.lcomm	xt_exit_drain_recv,8,8          # @xt_exit_drain_recv
	.lcomm	xt_exit_drain_code,8,8          # @xt_exit_drain_code
	.data
	.globl	_xt_simd_level                  # @_xt_simd_level
	.p2align	2, 0x0
_xt_simd_level:
	.long	4294967295                      # 0xffffffff

	.lcomm	xt_sinit_n,4,4                  # @xt_sinit_n
	.lcomm	xt_sinit_flag,256,16            # @xt_sinit_flag
	.lcomm	xt_sinit_owner,128,16           # @xt_sinit_owner
	.lcomm	xt_dz_hook_code,8,8             # @xt_dz_hook_code
	.lcomm	xt_dz_hook_recv,8,8             # @xt_dz_hook_recv
	.lcomm	_xt_div_zero.owner,4,4          # @_xt_div_zero.owner
	.section	.rdata,"dr"
_xt_div_zero.head:                      # @_xt_div_zero.head
	.asciz	"xcc: "

	.p2align	4, 0x0                          # @_xt_div_zero.tail
_xt_div_zero.tail:
	.asciz	": integer division by zero\n"

	.p2align	4, 0x0                          # @xt_size_check.msg
xt_size_check.msg:
	.asciz	"xcc: an allocation overflows its size\n"

	.lcomm	xt_simd_n,8,8                   # @xt_simd_n
	.lcomm	xt_simd_cap,8,8                 # @xt_simd_cap
	.lcomm	xt_simd_installed,1,4           # @xt_simd_installed
	.lcomm	xt_arena,8,8                    # @xt_arena
	.lcomm	xt_aspan,8,8                    # @xt_aspan
	.lcomm	xt_amap,8,8                     # @xt_amap
.L.str:                                 # @.str
	.asciz	"XC_CLASS_ARENA_LIMIT"

	.lcomm	xt_env.buf,32,16                # @xt_env.buf
	.lcomm	xt_afree,64,16                  # @xt_afree
	.lcomm	xt_aruns,8,8                    # @xt_aruns
	.lcomm	xt_atop,8,8                     # @xt_atop
	.lcomm	xt_wcell_free,8,8               # @xt_wcell_free
	.lcomm	xt_wtab_used,8,8                # @xt_wtab_used
	.lcomm	xt_wtab_cap,8,8                 # @xt_wtab_cap
	.lcomm	xt_wtab,8,8                     # @xt_wtab
.L.str.1:                               # @.str.1
	.asciz	"XC_SIMD"

.L.str.2:                               # @.str.2
	.asciz	"base"

.L.str.3:                               # @.str.3
	.asciz	"avx2"

	.p2align	4, 0x0                          # @xt_simd_pick.msg
xt_simd_pick.msg:
	.asciz	"xc: XC_SIMD=avx2, but this machine has no usable AVX2; using base\n"

.L.str.4:                               # @.str.4
	.asciz	"avx512"

	.p2align	4, 0x0                          # @xt_simd_pick.msg.5
xt_simd_pick.msg.5:
	.asciz	"xc: XC_SIMD=avx512, but this machine has no usable AVX-512; using the best it has\n"

	.section	.drectve,"yni"
	.ascii	" -exclude-symbols:__xt_stack_guard"
	.addrsig
	.addrsig_sym _xt_stack_guard_init
	.addrsig_sym xt_thread_entry
	.addrsig_sym xt_simd_veh
	.addrsig_sym __xt_stack_fail.msg
	.addrsig_sym xt_btab
	.addrsig_sym _xtc_ca_elem_check.msg
	.addrsig_sym xt_rt_spin
	.addrsig_sym xt_alloc_spin
	.addrsig_sym _xt_div_zero.owner
	.addrsig_sym _xt_div_zero.head
	.addrsig_sym _xt_div_zero.tail
	.addrsig_sym xt_size_check.msg
	.addrsig_sym xt_env.buf
	.addrsig_sym xt_simd_pick.msg
	.addrsig_sym xt_simd_pick.msg.5
