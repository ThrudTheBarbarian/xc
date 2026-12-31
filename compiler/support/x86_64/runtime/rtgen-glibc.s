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

# rtgen-glibc.s — GENERATED from src/xtc/support-src/rt-freestanding.c by the
# glibc recipe at the top of that file (Apple clang version 17.0.0), for
# `xcc -A x86_64 -dynamic`. No hand-applied pieces: regenerate and keep this header.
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
	.globl	_sys_read                       # -- Begin function _sys_read
	.p2align	4, 0x90
	.type	_sys_read,@function
_sys_read:                              # @_sys_read
# %bb.0:
	push	rax
                                        # kill: def $edi killed $edi killed $rdi
	call	read@PLT
	test	rax, rax
	js	.LBB0_1
# %bb.2:
	pop	rcx
	ret
.LBB0_1:
	call	__errno_location@PLT
	movsxd	rax, dword ptr [rax]
	neg	rax
	pop	rcx
	ret
.Lfunc_end0:
	.size	_sys_read, .Lfunc_end0-_sys_read
                                        # -- End function
	.globl	_sys_open                       # -- Begin function _sys_open
	.p2align	4, 0x90
	.type	_sys_open,@function
_sys_open:                              # @_sys_open
# %bb.0:
	push	rax
                                        # kill: def $esi killed $esi killed $rsi
                                        # kill: def $edx killed $edx killed $rdx
	xor	eax, eax
	call	open@PLT
	test	eax, eax
	js	.LBB1_2
# %bb.1:
	cdqe
	pop	rcx
	ret
.LBB1_2:
	call	__errno_location@PLT
	movsxd	rax, dword ptr [rax]
	neg	rax
	pop	rcx
	ret
.Lfunc_end1:
	.size	_sys_open, .Lfunc_end1-_sys_open
                                        # -- End function
	.globl	_sys_close                      # -- Begin function _sys_close
	.p2align	4, 0x90
	.type	_sys_close,@function
_sys_close:                             # @_sys_close
# %bb.0:
	push	rax
                                        # kill: def $edi killed $edi killed $rdi
	call	close@PLT
	test	eax, eax
	js	.LBB2_2
# %bb.1:
	cdqe
	pop	rcx
	ret
.LBB2_2:
	call	__errno_location@PLT
	movsxd	rax, dword ptr [rax]
	neg	rax
	pop	rcx
	ret
.Lfunc_end2:
	.size	_sys_close, .Lfunc_end2-_sys_close
                                        # -- End function
	.globl	_sys_lseek                      # -- Begin function _sys_lseek
	.p2align	4, 0x90
	.type	_sys_lseek,@function
_sys_lseek:                             # @_sys_lseek
# %bb.0:
	push	rax
                                        # kill: def $edi killed $edi killed $rdi
                                        # kill: def $edx killed $edx killed $rdx
	call	lseek@PLT
	test	rax, rax
	js	.LBB3_1
# %bb.2:
	pop	rcx
	ret
.LBB3_1:
	call	__errno_location@PLT
	movsxd	rax, dword ptr [rax]
	neg	rax
	pop	rcx
	ret
.Lfunc_end3:
	.size	_sys_lseek, .Lfunc_end3-_sys_lseek
                                        # -- End function
	.globl	_sys_mkdir                      # -- Begin function _sys_mkdir
	.p2align	4, 0x90
	.type	_sys_mkdir,@function
_sys_mkdir:                             # @_sys_mkdir
# %bb.0:
	push	rax
                                        # kill: def $esi killed $esi killed $rsi
	call	mkdir@PLT
	test	eax, eax
	js	.LBB4_2
# %bb.1:
	cdqe
	pop	rcx
	ret
.LBB4_2:
	call	__errno_location@PLT
	movsxd	rax, dword ptr [rax]
	neg	rax
	pop	rcx
	ret
.Lfunc_end4:
	.size	_sys_mkdir, .Lfunc_end4-_sys_mkdir
                                        # -- End function
	.globl	_sys_chmod                      # -- Begin function _sys_chmod
	.p2align	4, 0x90
	.type	_sys_chmod,@function
_sys_chmod:                             # @_sys_chmod
# %bb.0:
	push	rax
                                        # kill: def $esi killed $esi killed $rsi
	call	chmod@PLT
	test	eax, eax
	js	.LBB5_2
# %bb.1:
	cdqe
	pop	rcx
	ret
.LBB5_2:
	call	__errno_location@PLT
	movsxd	rax, dword ptr [rax]
	neg	rax
	pop	rcx
	ret
.Lfunc_end5:
	.size	_sys_chmod, .Lfunc_end5-_sys_chmod
                                        # -- End function
	.globl	_sys_exit                       # -- Begin function _sys_exit
	.p2align	4, 0x90
	.type	_sys_exit,@function
_sys_exit:                              # @_sys_exit
# %bb.0:
	push	rbx
	mov	rbx, rdi
	call	_xtc_exit_wait@PLT
	mov	edi, ebx
	call	exit@PLT
.Lfunc_end6:
	.size	_sys_exit, .Lfunc_end6-_sys_exit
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
	je	.LBB7_2
# %bb.1:
	mov	qword ptr [rip + xt_exit_drain_code], 0
	mov	rdi, qword ptr [rip + xt_exit_drain_recv]
	call	rax
.LBB7_2:
	mov	ebp, 5000
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB7_3:                                # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rip + xt_warm_busy]
	test	eax, eax
	je	.LBB7_5
# %bb.4:                                #   in Loop: Header=BB7_3 Depth=1
	mov	qword ptr [rsp], 0
	mov	qword ptr [rsp + 8], 1000000
	mov	rdi, rbx
	xor	esi, esi
	call	nanosleep@PLT
	dec	ebp
	jne	.LBB7_3
.LBB7_5:
	add	rsp, 24
	pop	rbx
	pop	rbp
	ret
.Lfunc_end7:
	.size	_xtc_exit_wait, .Lfunc_end7-_xtc_exit_wait
                                        # -- End function
	.globl	_xt_getenv                      # -- Begin function _xt_getenv
	.p2align	4, 0x90
	.type	_xt_getenv,@function
_xt_getenv:                             # @_xt_getenv
# %bb.0:
	test	rdi, rdi
	je	.LBB8_1
# %bb.2:
	push	rax
	call	getenv@PLT
	add	rsp, 8
	jmp	.LBB8_3
.LBB8_1:
	xor	eax, eax
.LBB8_3:
	test	rax, rax
	lea	rcx, [rip + xt_empty]
	cmovne	rcx, rax
	mov	rax, rcx
	ret
.Lfunc_end8:
	.size	_xt_getenv, .Lfunc_end8-_xt_getenv
                                        # -- End function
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
	jb	.LBB9_3
# %bb.1:
	mov	edi, 1
	call	calloc@PLT
	test	rax, rax
	je	.LBB9_15
# %bb.2:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB9_16
.LBB9_3:
	mov	rbx, rdi
	add	rdi, 23
	mov	r14, rdi
	shr	r14, 4
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB9_6
	.p2align	4, 0x90
.LBB9_4:                                # =>This Loop Header: Depth=1
                                        #     Child Loop BB9_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB9_6
.LBB9_5:                                #   Parent Loop BB9_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB9_5
	jmp	.LBB9_4
.LBB9_6:
	lea	rdx, [rip + xt_cache]
	mov	rax, qword ptr [rdx + 8*r14 - 8]
	test	rax, rax
	je	.LBB9_10
# %bb.7:
	mov	rsi, qword ptr [rax]
	lea	rdi, [rip + xt_cache_n]
	dec	dword ptr [rdi + 4*r14 - 4]
	mov	qword ptr [rdx + 8*r14 - 8], rsi
	cmp	dword ptr [rcx], 0
	je	.LBB9_13
# %bb.8:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB9_13
.LBB9_10:
	and	rdi, -16
	cmp	dword ptr [rcx], 0
	je	.LBB9_12
# %bb.11:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB9_12:
	call	malloc@PLT
	test	rax, rax
	je	.LBB9_15
.LBB9_13:
	dec	r14
	mov	qword ptr [rax], r14
	add	rax, 8
	test	rbx, rbx
	je	.LBB9_16
# %bb.14:
	mov	rdi, rax
	xor	esi, esi
	mov	rdx, rbx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	memset@PLT                      # TAILCALL
.LBB9_15:
	xor	eax, eax
.LBB9_16:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end9:
	.size	_xt_calloc, .Lfunc_end9-_xt_calloc
                                        # -- End function
	.globl	_xt_alloc_lock                  # -- Begin function _xt_alloc_lock
	.p2align	4, 0x90
	.type	_xt_alloc_lock,@function
_xt_alloc_lock:                         # @_xt_alloc_lock
# %bb.0:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB10_3
	.p2align	4, 0x90
.LBB10_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB10_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_alloc_spin], eax
	test	eax, eax
	je	.LBB10_3
.LBB10_2:                               #   Parent Loop BB10_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_alloc_spin]
	test	eax, eax
	jne	.LBB10_2
	jmp	.LBB10_1
.LBB10_3:
	ret
.Lfunc_end10:
	.size	_xt_alloc_lock, .Lfunc_end10-_xt_alloc_lock
                                        # -- End function
	.globl	_xt_alloc_unlock                # -- Begin function _xt_alloc_unlock
	.p2align	4, 0x90
	.type	_xt_alloc_unlock,@function
_xt_alloc_unlock:                       # @_xt_alloc_unlock
# %bb.0:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB11_2
# %bb.1:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB11_2:
	ret
.Lfunc_end11:
	.size	_xt_alloc_unlock, .Lfunc_end11-_xt_alloc_unlock
                                        # -- End function
	.globl	_xt_free                        # -- Begin function _xt_free
	.p2align	4, 0x90
	.type	_xt_free,@function
_xt_free:                               # @_xt_free
# %bb.0:
	test	rdi, rdi
	je	.LBB12_10
# %bb.1:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	free@PLT                        # TAILCALL
# %bb.2:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB12_5
	.p2align	4, 0x90
.LBB12_3:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB12_4 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB12_5
.LBB12_4:                               #   Parent Loop BB12_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB12_4
	jmp	.LBB12_3
.LBB12_5:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rax]
	cmp	esi, 64
	jb	.LBB12_8
# %bb.6:
	cmp	dword ptr [rcx], 0
	je	free@PLT                        # TAILCALL
# %bb.7:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	free@PLT                        # TAILCALL
.LBB12_8:
	lea	r8, [rip + xt_cache]
	mov	r9, qword ptr [r8 + 8*rax]
	mov	qword ptr [rdi], r9
	mov	qword ptr [r8 + 8*rax], rdi
	inc	esi
	mov	dword ptr [rdx + 4*rax], esi
	cmp	dword ptr [rcx], 0
	je	.LBB12_10
# %bb.9:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB12_10:
	ret
.Lfunc_end12:
	.size	_xt_free, .Lfunc_end12-_xt_free
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xt_fmt_f
.LCPI13_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI13_1:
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
	jbe	.LBB13_1
# %bb.2:
	lea	rsi, [rdi + 1]
	mov	byte ptr [rdi], 45
	xorpd	xmm0, xmmword ptr [rip + .LCPI13_0]
	jmp	.LBB13_3
.LBB13_1:
	mov	rsi, rdi
.LBB13_3:
	cvttsd2si	rdx, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rdx
	xor	r10d, r10d
	movabs	r11, -3689348814741910323
	.p2align	4, 0x90
.LBB13_4:                               # =>This Inner Loop Header: Depth=1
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
	jb	.LBB13_6
# %bb.5:                                #   in Loop: Header=BB13_4 Depth=1
	cmp	r10, 23
	mov	r10, rax
	jb	.LBB13_4
	.p2align	4, 0x90
.LBB13_6:                               # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax - 1]
	mov	r8d, edx
	movzx	r8d, byte ptr [rsp + r8 - 32]
	mov	byte ptr [rsi], r8b
	inc	rsi
	cmp	rax, 1
	mov	rax, rdx
	jg	.LBB13_6
# %bb.7:
	test	ecx, ecx
	jle	.LBB13_11
# %bb.8:
	subsd	xmm0, xmm1
	mov	byte ptr [rsi], 46
	neg	r9d
	mov	eax, 1
	movsd	xmm1, qword ptr [rip + .LCPI13_1] # xmm1 = [1.0E+1,0.0E+0]
	mov	ecx, 9
	xor	edx, edx
	.p2align	4, 0x90
.LBB13_9:                               # =>This Inner Loop Header: Depth=1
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
	jne	.LBB13_9
# %bb.10:
	add	rsi, rax
.LBB13_11:
	mov	byte ptr [rsi], 0
	sub	esi, edi
	mov	eax, esi
	pop	rbx
	ret
.Lfunc_end13:
	.size	_xt_fmt_f, .Lfunc_end13-_xt_fmt_f
                                        # -- End function
	.globl	_xt_stack_guard_init            # -- Begin function _xt_stack_guard_init
	.p2align	4, 0x90
	.type	_xt_stack_guard_init,@function
_xt_stack_guard_init:                   # @_xt_stack_guard_init
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	qword ptr [rsp], 0
	mov	r14, rsp
	mov	esi, 8
	mov	rdi, r14
	xor	edx, edx
	call	getrandom@PLT
	cmp	rax, 8
	jne	.LBB14_1
# %bb.2:
	cmp	qword ptr [rsp], 0
	je	.LBB14_3
.LBB14_9:
	cmp	qword ptr [rsp], 0
	je	.LBB14_10
.LBB14_11:
	mov	rax, -256
	and	rax, qword ptr [rsp]
	movabs	rcx, 6364786164175470592
	cmovne	rcx, rax
	mov	qword ptr [rip + __xt_stack_guard], rcx
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.LBB14_1:
	mov	qword ptr [rsp], 0
	cmp	qword ptr [rsp], 0
	jne	.LBB14_9
.LBB14_3:
	xor	esi, esi
	mov	eax, 1
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	ecx, 1073741824
	je	.LBB14_8
# %bb.4:
	mov	ecx, 10
                                        # implicit-def: $rsi
	.p2align	4, 0x90
.LBB14_5:                               # =>This Inner Loop Header: Depth=1
	#APP

	.byte	72
	.byte	15
	.byte	199
	.byte	240

	#NO_APP
	test	rax, rax
	cmovne	rsi, rax
	jne	.LBB14_8
# %bb.6:                                #   in Loop: Header=BB14_5 Depth=1
	dec	ecx
	jne	.LBB14_5
# %bb.7:
	xor	esi, esi
.LBB14_8:
	mov	qword ptr [rsp], rsi
	cmp	qword ptr [rsp], 0
	jne	.LBB14_11
.LBB14_10:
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
	mov	rax, r14
	shl	rax, 17
	shr	r14, 13
	xor	r14, rax
	xor	r14, rcx
	movabs	rax, -4417276706812531889
	imul	rax, qword ptr [rip + _xt_stack_guard_init@GOTPCREL]
	xor	rax, r14
	mov	rcx, rax
	shr	rcx, 31
	xor	rcx, rax
	movabs	rax, -7723592293110705685
	imul	rax, rcx
	mov	rcx, rax
	shr	rcx, 29
	xor	rcx, rax
	mov	qword ptr [rsp], rcx
	jmp	.LBB14_11
.Lfunc_end14:
	.size	_xt_stack_guard_init, .Lfunc_end14-_xt_stack_guard_init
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
.Lfunc_end15:
	.size	__xt_stack_fail, .Lfunc_end15-__xt_stack_fail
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
	je	.LBB16_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r15
	cmp	rax, r14
	jae	.LBB16_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB16_3:
	mov	rax, r15
	imul	rax, r14
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB16_4
# %bb.5:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], r15
	mov	qword ptr [rax + 8], r14
	mov	qword ptr [rax + 16], rbx
	mov	qword ptr [rax + 24], 0
	add	rax, 40
	jmp	.LBB16_6
.LBB16_4:
	xor	eax, eax
.LBB16_6:
	pop	rbx
	pop	r14
	pop	r15
	ret
.Lfunc_end16:
	.size	_xtc_alloc, .Lfunc_end16-_xtc_alloc
                                        # -- End function
	.globl	_xtc_dealloc_get                # -- Begin function _xtc_dealloc_get
	.p2align	4, 0x90
	.type	_xtc_dealloc_get,@function
_xtc_dealloc_get:                       # @_xtc_dealloc_get
# %bb.0:
	mov	rax, qword ptr [rdi - 24]
	ret
.Lfunc_end17:
	.size	_xtc_dealloc_get, .Lfunc_end17-_xtc_dealloc_get
                                        # -- End function
	.globl	_xtc_dealloc_set                # -- Begin function _xtc_dealloc_set
	.p2align	4, 0x90
	.type	_xtc_dealloc_set,@function
_xtc_dealloc_set:                       # @_xtc_dealloc_set
# %bb.0:
	mov	qword ptr [rdi - 24], rsi
	ret
.Lfunc_end18:
	.size	_xtc_dealloc_set, .Lfunc_end18-_xtc_dealloc_set
                                        # -- End function
	.globl	_xtc_alloc_usable               # -- Begin function _xtc_alloc_usable
	.p2align	4, 0x90
	.type	_xtc_alloc_usable,@function
_xtc_alloc_usable:                      # @_xtc_alloc_usable
# %bb.0:
	mov	rax, qword ptr [rdi - 40]
	imul	rax, qword ptr [rdi - 32]
	ret
.Lfunc_end19:
	.size	_xtc_alloc_usable, .Lfunc_end19-_xtc_alloc_usable
                                        # -- End function
	.globl	_xtc_alloc_object               # -- Begin function _xtc_alloc_object
	.p2align	4, 0x90
	.type	_xtc_alloc_object,@function
_xtc_alloc_object:                      # @_xtc_alloc_object
# %bb.0:
	push	rbx
	cmp	rdi, -1048576
	jb	.LBB20_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	rbx, rdi
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
	mov	rdi, rbx
.LBB20_2:
	add	rdi, 8
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB20_3
# %bb.4:
	movabs	rcx, 5776887630
	mov	qword ptr [rax], rcx
	add	rax, 8
	pop	rbx
	ret
.LBB20_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end20:
	.size	_xtc_alloc_object, .Lfunc_end20-_xtc_alloc_object
                                        # -- End function
	.globl	_xtc_simd_register              # -- Begin function _xtc_simd_register
	.p2align	4, 0x90
	.type	_xtc_simd_register,@function
_xtc_simd_register:                     # @_xtc_simd_register
# %bb.0:
	test	rdi, rdi
	je	.LBB21_76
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
	je	.LBB21_75
# %bb.2:
	mov	r14, rdi
	mov	eax, r14d
	or	eax, ebx
	and	eax, 4095
	jne	.LBB21_75
# %bb.3:
	mov	r12, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r12], 0
	je	.LBB21_6
	.p2align	4, 0x90
.LBB21_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB21_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB21_6
.LBB21_5:                               #   Parent Loop BB21_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB21_5
	jmp	.LBB21_4
.LBB21_6:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB21_66
# %bb.7:
	lea	rcx, [rax + rax]
	test	rax, rax
	mov	r12d, 64
	cmovne	r12, rcx
	mov	rdi, r12
	shl	rdi, 4
	call	_xt_calloc@PLT
	mov	r13, rax
	mov	rdi, r12
	call	_xt_calloc@PLT
	mov	r15, rax
	test	r13, r13
	setne	al
	test	r15, r15
	setne	bpl
	and	bpl, al
	cmp	bpl, 1
	jne	.LBB21_17
# %bb.8:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB21_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	.p2align	4, 0x90
.LBB21_10:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	qword ptr [r13 + 8*rsi], rdi
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB21_10
.LBB21_11:
	test	rax, rax
	je	.LBB21_14
# %bb.12:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB21_13:                              # =>This Inner Loop Header: Depth=1
	movzx	esi, byte ptr [rcx + rdx]
	mov	byte ptr [r15 + rdx], sil
	inc	rdx
	cmp	rax, rdx
	jne	.LBB21_13
.LBB21_14:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	test	rdi, rdi
	je	.LBB21_36
# %bb.15:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB21_16
# %bb.20:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	jne	.LBB21_22
	jmp	.LBB21_23
	.p2align	4, 0x90
.LBB21_21:                              #   Parent Loop BB21_22 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB21_21
.LBB21_22:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB21_21 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB21_21
.LBB21_23:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB21_34
# %bb.24:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB21_16
# %bb.25:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB21_16:
	call	free@PLT
.LBB21_36:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	test	rdi, rdi
	je	.LBB21_60
# %bb.37:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB21_38
# %bb.39:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	jne	.LBB21_41
	jmp	.LBB21_42
	.p2align	4, 0x90
.LBB21_40:                              #   Parent Loop BB21_41 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB21_40
.LBB21_41:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB21_40 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB21_40
.LBB21_42:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB21_58
# %bb.43:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB21_38
# %bb.44:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB21_38:
	call	free@PLT
.LBB21_60:
	mov	qword ptr [rip + xt_simd_tab], r13
	mov	qword ptr [rip + xt_simd_flag], r15
	mov	qword ptr [rip + xt_simd_cap], r12
	mov	r12, qword ptr [rip + _xt_threads_active@GOTPCREL]
	jmp	.LBB21_65
.LBB21_17:
	test	r13, r13
	mov	r12, qword ptr [rip + _xt_threads_active@GOTPCREL]
	je	.LBB21_48
# %bb.18:
	mov	rdi, r13
	add	rdi, -8
	mov	rax, qword ptr [r13 - 8]
	cmp	rax, 64
	jae	.LBB21_19
# %bb.27:
	cmp	dword ptr [r12], 0
	jne	.LBB21_29
	jmp	.LBB21_30
	.p2align	4, 0x90
.LBB21_28:                              #   Parent Loop BB21_29 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB21_28
.LBB21_29:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB21_28 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB21_28
.LBB21_30:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB21_46
# %bb.31:
	cmp	dword ptr [r12], 0
	je	.LBB21_19
# %bb.32:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB21_19:
	call	free@PLT
.LBB21_48:
	test	r15, r15
	je	.LBB21_63
# %bb.49:
	mov	rdi, r15
	add	rdi, -8
	mov	rax, qword ptr [r15 - 8]
	cmp	rax, 64
	jae	.LBB21_50
# %bb.51:
	cmp	dword ptr [r12], 0
	jne	.LBB21_53
	jmp	.LBB21_54
	.p2align	4, 0x90
.LBB21_52:                              #   Parent Loop BB21_53 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB21_52
.LBB21_53:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB21_52 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB21_52
.LBB21_54:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB21_61
# %bb.55:
	cmp	dword ptr [r12], 0
	je	.LBB21_50
# %bb.56:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB21_50:
	call	free@PLT
.LBB21_63:
	cmp	dword ptr [r12], 0
	je	.LBB21_65
# %bb.64:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB21_65:
	test	bpl, bpl
	je	.LBB21_75
.LBB21_66:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB21_70
# %bb.67:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	mov	rdi, rax
	.p2align	4, 0x90
.LBB21_68:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], r14
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rcx, r8
	cmp	rcx, rdi
	jb	.LBB21_68
# %bb.69:
	cmp	rax, rcx
	ja	.LBB21_71
	jmp	.LBB21_73
.LBB21_70:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB21_73
.LBB21_71:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	rdi, rax
	shl	rdi, 4
	add	rdi, qword ptr [rip + xt_simd_tab]
	mov	rsi, rax
	.p2align	4, 0x90
.LBB21_72:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdi - 16]
	movups	xmmword ptr [rdi], xmm0
	add	rdi, -16
	movzx	r8d, byte ptr [rdx + rsi - 1]
	mov	byte ptr [rdx + rsi], r8b
	dec	rsi
	cmp	rsi, rcx
	ja	.LBB21_72
.LBB21_73:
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
	cmp	dword ptr [r12], 0
	je	.LBB21_75
# %bb.74:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB21_75:
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
.LBB21_76:
	ret
.LBB21_34:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB21_36
# %bb.35:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB21_36
.LBB21_58:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB21_60
# %bb.59:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB21_60
.LBB21_46:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [r12], 0
	je	.LBB21_48
# %bb.47:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB21_48
.LBB21_61:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [r12], 0
	je	.LBB21_63
# %bb.62:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB21_63
.Lfunc_end21:
	.size	_xtc_simd_register, .Lfunc_end21-_xtc_simd_register
                                        # -- End function
	.globl	_xtc_simd_base                  # -- Begin function _xtc_simd_base
	.p2align	4, 0x90
	.type	_xtc_simd_base,@function
_xtc_simd_base:                         # @_xtc_simd_base
# %bb.0:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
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
	je	.LBB22_9
# %bb.4:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	r8, 2305843009213693950
	.p2align	4, 0x90
.LBB22_5:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rdx + rax]
	mov	r10, r9
	shr	r10
	and	r9, r8
	cmp	qword ptr [rsi + 8*r9], rdi
	lea	r9, [r10 + 1]
	cmova	rdx, r10
	cmovbe	rax, r9
	cmp	rax, rdx
	jb	.LBB22_5
# %bb.6:
	test	rax, rax
	jne	.LBB22_7
	jmp	.LBB22_10
.LBB22_9:
	xor	eax, eax
	test	rax, rax
	je	.LBB22_10
.LBB22_7:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	shl	rax, 4
	cmp	qword ptr [rdx + rax - 8], rdi
	jbe	.LBB22_10
# %bb.8:
	mov	rax, qword ptr [rdx + rax - 16]
	cmp	dword ptr [rcx], 0
	jne	.LBB22_11
	jmp	.LBB22_12
.LBB22_10:
	xor	eax, eax
	cmp	dword ptr [rcx], 0
	je	.LBB22_12
.LBB22_11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB22_12:
	ret
.Lfunc_end22:
	.size	_xtc_simd_base, .Lfunc_end22-_xtc_simd_base
                                        # -- End function
	.globl	_xt_rt_lock                     # -- Begin function _xt_rt_lock
	.p2align	4, 0x90
	.type	_xt_rt_lock,@function
_xt_rt_lock:                            # @_xt_rt_lock
# %bb.0:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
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
	ret
.Lfunc_end23:
	.size	_xt_rt_lock, .Lfunc_end23-_xt_rt_lock
                                        # -- End function
	.globl	_xt_rt_unlock                   # -- Begin function _xt_rt_unlock
	.p2align	4, 0x90
	.type	_xt_rt_unlock,@function
_xt_rt_unlock:                          # @_xt_rt_unlock
# %bb.0:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB24_2
# %bb.1:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB24_2:
	ret
.Lfunc_end24:
	.size	_xt_rt_unlock, .Lfunc_end24-_xt_rt_unlock
                                        # -- End function
	.globl	_xtc_simd_span                  # -- Begin function _xtc_simd_span
	.p2align	4, 0x90
	.type	_xtc_simd_span,@function
_xtc_simd_span:                         # @_xtc_simd_span
# %bb.0:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB25_3
	.p2align	4, 0x90
.LBB25_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB25_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB25_3
.LBB25_2:                               #   Parent Loop BB25_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB25_2
	jmp	.LBB25_1
.LBB25_3:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB25_4
# %bb.5:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	movabs	r8, 2305843009213693950
	.p2align	4, 0x90
.LBB25_6:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rax + rdx]
	mov	r10, r9
	shr	r10
	and	r9, r8
	cmp	qword ptr [rsi + 8*r9], rdi
	lea	r9, [r10 + 1]
	cmova	rax, r10
	cmovbe	rdx, r9
	cmp	rdx, rax
	jb	.LBB25_6
	jmp	.LBB25_7
.LBB25_4:
	xor	edx, edx
.LBB25_7:
	mov	rax, -1
	test	rdx, rdx
	je	.LBB25_10
# %bb.8:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	shl	rdx, 4
	mov	rdx, qword ptr [rsi + rdx - 8]
	sub	rdx, rdi
	jbe	.LBB25_10
# %bb.9:
	mov	rax, rdx
.LBB25_10:
	cmp	dword ptr [rcx], 0
	je	.LBB25_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB25_12:
	ret
.Lfunc_end25:
	.size	_xtc_simd_span, .Lfunc_end25-_xtc_simd_span
                                        # -- End function
	.globl	_xtc_simd_on_fetch              # -- Begin function _xtc_simd_on_fetch
	.p2align	4, 0x90
	.type	_xtc_simd_on_fetch,@function
_xtc_simd_on_fetch:                     # @_xtc_simd_on_fetch
# %bb.0:
	mov	qword ptr [rip + xt_simd_hook_recv], rsi
	mov	qword ptr [rip + xt_simd_hook_code], rdi
	ret
.Lfunc_end26:
	.size	_xtc_simd_on_fetch, .Lfunc_end26-_xtc_simd_on_fetch
                                        # -- End function
	.globl	_xtc_simd_watch                 # -- Begin function _xtc_simd_watch
	.p2align	4, 0x90
	.type	_xtc_simd_watch,@function
_xtc_simd_watch:                        # @_xtc_simd_watch
# %bb.0:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	sub	rsp, 40
	xor	ebx, ebx
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB27_18
# %bb.1:
	mov	r15, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r15], 0
	je	.LBB27_4
	.p2align	4, 0x90
.LBB27_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB27_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB27_4
.LBB27_3:                               #   Parent Loop BB27_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB27_3
	jmp	.LBB27_2
.LBB27_4:
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	ebx, ebx
	test	rax, rax
	je	.LBB27_5
# %bb.6:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r12d, r12d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB27_7:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r12]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r12, rsi
	cmp	r12, rax
	jb	.LBB27_7
# %bb.8:
	test	r12, r12
	jne	.LBB27_9
	jmp	.LBB27_16
.LBB27_5:
	xor	r12d, r12d
	test	r12, r12
	je	.LBB27_16
.LBB27_9:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r12
	mov	r13, r12
	shl	r13, 4
	cmp	qword ptr [rax + r13], rdi
	jne	.LBB27_16
# %bb.10:
	mov	rax, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rax + r12], 2
	jne	.LBB27_16
# %bb.11:
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB27_14
# %bb.12:
	test	byte ptr [rip + xt_simd_installed], 1
	jne	.LBB27_14
# %bb.13:
	lea	rax, [rip + xt_simd_fault]
	mov	qword ptr [rsp + 8], rax
	mov	qword ptr [rsp + 16], 1140850692
	mov	rax, qword ptr [rip + xt_sigrestore@GOTPCREL]
	mov	qword ptr [rsp + 24], rax
	mov	qword ptr [rsp + 32], 0
	lea	rcx, [rip + xt_simd_old]
	lea	r14, [rsp + 8]
	mov	rbp, rdi
	mov	edi, 13
	mov	esi, 11
	mov	r8d, 8
	mov	rdx, r14
	xor	eax, eax
	call	syscall@PLT
	lea	rcx, [rip + xt_simd_old+32]
	mov	edi, 13
	mov	esi, 7
	mov	r8d, 8
	mov	rdx, r14
	xor	eax, eax
	call	syscall@PLT
	mov	rdi, rbp
	mov	byte ptr [rip + xt_simd_installed], 1
.LBB27_14:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rsi, qword ptr [rax + r13 + 8]
	sub	rsi, qword ptr [rax + r13]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 1
	call	mprotect@PLT
	test	eax, eax
	jne	.LBB27_16
# %bb.15:
	mov	rax, qword ptr [rip + xt_simd_flag]
	or	byte ptr [rax + r12], 1
	mov	ebx, 1
.LBB27_16:
	cmp	dword ptr [r15], 0
	je	.LBB27_18
# %bb.17:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB27_18:
	mov	eax, ebx
	add	rsp, 40
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end27:
	.size	_xtc_simd_watch, .Lfunc_end27-_xtc_simd_watch
                                        # -- End function
	.globl	_xtc_simd_park                  # -- Begin function _xtc_simd_park
	.p2align	4, 0x90
	.type	_xtc_simd_park,@function
_xtc_simd_park:                         # @_xtc_simd_park
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	sub	rsp, 32
	xor	ebx, ebx
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB28_17
# %bb.1:
	mov	r14, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r14], 0
	je	.LBB28_4
	.p2align	4, 0x90
.LBB28_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB28_3 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB28_4
.LBB28_3:                               #   Parent Loop BB28_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB28_3
	jmp	.LBB28_2
.LBB28_4:
	mov	rax, qword ptr [rip + xt_simd_n]
	xor	ebx, ebx
	test	rax, rax
	je	.LBB28_5
# %bb.6:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r15d, r15d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB28_7:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r15]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r15, rsi
	cmp	r15, rax
	jb	.LBB28_7
# %bb.8:
	test	r15, r15
	jne	.LBB28_9
	jmp	.LBB28_15
.LBB28_5:
	xor	r15d, r15d
	test	r15, r15
	je	.LBB28_15
.LBB28_9:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r15
	mov	r12, r15
	shl	r12, 4
	cmp	qword ptr [rax + r12], rdi
	jne	.LBB28_15
# %bb.10:
	cmp	dword ptr [rip + xt_plain_plugin], 0
	jne	.LBB28_13
# %bb.11:
	test	byte ptr [rip + xt_simd_installed], 1
	jne	.LBB28_13
# %bb.12:
	lea	rax, [rip + xt_simd_fault]
	mov	qword ptr [rsp], rax
	mov	qword ptr [rsp + 8], 1140850692
	mov	rax, qword ptr [rip + xt_sigrestore@GOTPCREL]
	mov	qword ptr [rsp + 16], rax
	mov	qword ptr [rsp + 24], 0
	lea	rcx, [rip + xt_simd_old]
	mov	rbx, rsp
	mov	r13, rdi
	mov	edi, 13
	mov	esi, 11
	mov	r8d, 8
	mov	rdx, rbx
	xor	eax, eax
	call	syscall@PLT
	lea	rcx, [rip + xt_simd_old+32]
	mov	edi, 13
	mov	esi, 7
	mov	r8d, 8
	mov	rdx, rbx
	xor	eax, eax
	call	syscall@PLT
	mov	rdi, r13
	mov	byte ptr [rip + xt_simd_installed], 1
.LBB28_13:
	mov	rax, qword ptr [rip + xt_simd_tab]
	mov	rsi, qword ptr [rax + r12 + 8]
	sub	rsi, qword ptr [rax + r12]
	add	rsi, 16383
	and	rsi, -16384
	xor	ebx, ebx
	xor	edx, edx
	call	mprotect@PLT
	test	eax, eax
	jne	.LBB28_15
# %bb.14:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	ecx, byte ptr [rax + r15]
	and	cl, -4
	or	cl, 2
	mov	byte ptr [rax + r15], cl
	mov	ebx, 1
.LBB28_15:
	cmp	dword ptr [r14], 0
	je	.LBB28_17
# %bb.16:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB28_17:
	mov	eax, ebx
	add	rsp, 32
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.Lfunc_end28:
	.size	_xtc_simd_park, .Lfunc_end28-_xtc_simd_park
                                        # -- End function
	.globl	_xtc_simd_unpark                # -- Begin function _xtc_simd_unpark
	.p2align	4, 0x90
	.type	_xtc_simd_unpark,@function
_xtc_simd_unpark:                       # @_xtc_simd_unpark
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	rbx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rbx], 0
	je	.LBB29_3
	.p2align	4, 0x90
.LBB29_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB29_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB29_3
.LBB29_2:                               #   Parent Loop BB29_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB29_2
	jmp	.LBB29_1
.LBB29_3:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB29_4
# %bb.5:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	xor	r14d, r14d
	movabs	rdx, 2305843009213693950
	.p2align	4, 0x90
.LBB29_6:                               # =>This Inner Loop Header: Depth=1
	lea	rsi, [rax + r14]
	mov	r8, rsi
	shr	r8
	and	rsi, rdx
	cmp	qword ptr [rcx + 8*rsi], rdi
	lea	rsi, [r8 + 1]
	cmova	rax, r8
	cmovbe	r14, rsi
	cmp	r14, rax
	jb	.LBB29_6
# %bb.7:
	test	r14, r14
	jne	.LBB29_8
	jmp	.LBB29_11
.LBB29_4:
	xor	r14d, r14d
	test	r14, r14
	je	.LBB29_11
.LBB29_8:
	mov	rax, qword ptr [rip + xt_simd_tab]
	dec	r14
	mov	rcx, r14
	shl	rcx, 4
	cmp	qword ptr [rax + rcx], rdi
	jne	.LBB29_11
# %bb.9:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	test	byte ptr [rdx + r14], 2
	je	.LBB29_11
# %bb.10:
	mov	rsi, qword ptr [rax + rcx + 8]
	sub	rsi, qword ptr [rax + rcx]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	mprotect@PLT
	mov	rax, qword ptr [rip + xt_simd_flag]
	and	byte ptr [rax + r14], -3
.LBB29_11:
	cmp	dword ptr [rbx], 0
	je	.LBB29_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB29_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end29:
	.size	_xtc_simd_unpark, .Lfunc_end29-_xtc_simd_unpark
                                        # -- End function
	.globl	_xtc_simd_unwatch               # -- Begin function _xtc_simd_unwatch
	.p2align	4, 0x90
	.type	_xtc_simd_unwatch,@function
_xtc_simd_unwatch:                      # @_xtc_simd_unwatch
# %bb.0:
	push	rbx
	mov	rbx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rbx], 0
	je	.LBB30_3
	.p2align	4, 0x90
.LBB30_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB30_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB30_3
.LBB30_2:                               #   Parent Loop BB30_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB30_2
	jmp	.LBB30_1
.LBB30_3:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB30_4
# %bb.5:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	eax, eax
	movabs	rsi, 2305843009213693950
	.p2align	4, 0x90
.LBB30_6:                               # =>This Inner Loop Header: Depth=1
	lea	r8, [rcx + rax]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rdi
	lea	r8, [r9 + 1]
	cmova	rcx, r9
	cmovbe	rax, r8
	cmp	rax, rcx
	jb	.LBB30_6
# %bb.7:
	test	rax, rax
	jne	.LBB30_8
	jmp	.LBB30_11
.LBB30_4:
	xor	eax, eax
	test	rax, rax
	je	.LBB30_11
.LBB30_8:
	mov	rcx, qword ptr [rip + xt_simd_tab]
	dec	rax
	mov	rdx, rax
	shl	rdx, 4
	cmp	qword ptr [rcx + rdx], rdi
	jne	.LBB30_11
# %bb.9:
	mov	rsi, qword ptr [rip + xt_simd_flag]
	movzx	r8d, byte ptr [rsi + rax]
	test	r8b, 1
	je	.LBB30_11
# %bb.10:
	and	r8b, -2
	mov	byte ptr [rsi + rax], r8b
	mov	rsi, qword ptr [rcx + rdx + 8]
	sub	rsi, qword ptr [rcx + rdx]
	add	rsi, 16383
	and	rsi, -16384
	mov	edx, 3
	call	mprotect@PLT
.LBB30_11:
	cmp	dword ptr [rbx], 0
	je	.LBB30_13
# %bb.12:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB30_13:
	pop	rbx
	ret
.Lfunc_end30:
	.size	_xtc_simd_unwatch, .Lfunc_end30-_xtc_simd_unwatch
                                        # -- End function
	.globl	_xtc_simd_dirty                 # -- Begin function _xtc_simd_dirty
	.p2align	4, 0x90
	.type	_xtc_simd_dirty,@function
_xtc_simd_dirty:                        # @_xtc_simd_dirty
# %bb.0:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB31_3
	.p2align	4, 0x90
.LBB31_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB31_2 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB31_3
.LBB31_2:                               #   Parent Loop BB31_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB31_2
	jmp	.LBB31_1
.LBB31_3:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB31_4
# %bb.5:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	movabs	r8, 2305843009213693950
	.p2align	4, 0x90
.LBB31_6:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rax + rdx]
	mov	r10, r9
	shr	r10
	and	r9, r8
	cmp	qword ptr [rsi + 8*r9], rdi
	lea	r9, [r10 + 1]
	cmova	rax, r10
	cmovbe	rdx, r9
	cmp	rdx, rax
	jb	.LBB31_6
	jmp	.LBB31_7
.LBB31_4:
	xor	edx, edx
.LBB31_7:
	mov	eax, 1
	test	rdx, rdx
	je	.LBB31_10
# %bb.8:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	dec	rdx
	mov	r8, rdx
	shl	r8, 4
	cmp	qword ptr [rsi + r8], rdi
	jne	.LBB31_10
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_flag]
	movzx	eax, byte ptr [rax + rdx]
	not	eax
	and	eax, 1
.LBB31_10:
	cmp	dword ptr [rcx], 0
	je	.LBB31_12
# %bb.11:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB31_12:
	ret
.Lfunc_end31:
	.size	_xtc_simd_dirty, .Lfunc_end31-_xtc_simd_dirty
                                        # -- End function
	.globl	_xtc_alloc_aligned              # -- Begin function _xtc_alloc_aligned
	.p2align	4, 0x90
	.type	_xtc_alloc_aligned,@function
_xtc_alloc_aligned:                     # @_xtc_alloc_aligned
# %bb.0:
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end32:
	.size	_xtc_alloc_aligned, .Lfunc_end32-_xtc_alloc_aligned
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
	je	.LBB33_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r12
	cmp	rax, r15
	jae	.LBB33_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB33_3:
	mov	r13, r12
	imul	r13, r15
	cmp	r13, 17
	mov	edi, 16
	cmovae	rdi, r13
	add	rdi, 16383
	and	rdi, -16384
	add	rdi, 16432
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB33_18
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
	mov	r15, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r15], 0
	je	.LBB33_7
	.p2align	4, 0x90
.LBB33_5:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB33_6 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB33_7
.LBB33_6:                               #   Parent Loop BB33_5 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB33_6
	jmp	.LBB33_5
.LBB33_7:
	mov	rax, qword ptr [rip + xt_simd_cap]
	cmp	qword ptr [rip + xt_simd_n], rax
	jne	.LBB33_68
# %bb.8:
	lea	rcx, [rax + rax]
	test	rax, rax
	mov	r15d, 64
	cmovne	r15, rcx
	mov	rdi, r15
	shl	rdi, 4
	call	_xt_calloc@PLT
	mov	r12, rax
	mov	rdi, r15
	call	_xt_calloc@PLT
	mov	r14, rax
	test	r12, r12
	setne	al
	test	r14, r14
	setne	bpl
	and	bpl, al
	cmp	bpl, 1
	jne	.LBB33_19
# %bb.9:
	mov	rax, qword ptr [rip + xt_simd_n]
	mov	rcx, rax
	add	rcx, rax
	je	.LBB33_12
# %bb.10:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	esi, esi
	.p2align	4, 0x90
.LBB33_11:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [rdx + 8*rsi]
	mov	qword ptr [r12 + 8*rsi], rdi
	inc	rsi
	cmp	rcx, rsi
	jne	.LBB33_11
.LBB33_12:
	test	rax, rax
	je	.LBB33_15
# %bb.13:
	mov	rcx, qword ptr [rip + xt_simd_flag]
	xor	edx, edx
	.p2align	4, 0x90
.LBB33_14:                              # =>This Inner Loop Header: Depth=1
	movzx	esi, byte ptr [rcx + rdx]
	mov	byte ptr [r14 + rdx], sil
	inc	rdx
	cmp	rax, rdx
	jne	.LBB33_14
.LBB33_15:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	test	rdi, rdi
	je	.LBB33_38
# %bb.16:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB33_17
# %bb.22:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	jne	.LBB33_24
	jmp	.LBB33_25
	.p2align	4, 0x90
.LBB33_23:                              #   Parent Loop BB33_24 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB33_23
.LBB33_24:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB33_23 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB33_23
.LBB33_25:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB33_36
# %bb.26:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB33_17
# %bb.27:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB33_17:
	call	free@PLT
.LBB33_38:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	test	rdi, rdi
	je	.LBB33_62
# %bb.39:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB33_40
# %bb.41:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	jne	.LBB33_43
	jmp	.LBB33_44
	.p2align	4, 0x90
.LBB33_42:                              #   Parent Loop BB33_43 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB33_42
.LBB33_43:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB33_42 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB33_42
.LBB33_44:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB33_60
# %bb.45:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB33_40
# %bb.46:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB33_40:
	call	free@PLT
.LBB33_62:
	mov	qword ptr [rip + xt_simd_tab], r12
	mov	qword ptr [rip + xt_simd_flag], r14
	mov	qword ptr [rip + xt_simd_cap], r15
	mov	r15, qword ptr [rip + _xt_threads_active@GOTPCREL]
	jmp	.LBB33_67
.LBB33_18:
	xor	ebx, ebx
	jmp	.LBB33_77
.LBB33_19:
	test	r12, r12
	mov	r15, qword ptr [rip + _xt_threads_active@GOTPCREL]
	je	.LBB33_50
# %bb.20:
	mov	rdi, r12
	add	rdi, -8
	mov	rax, qword ptr [r12 - 8]
	cmp	rax, 64
	jae	.LBB33_21
# %bb.29:
	cmp	dword ptr [r15], 0
	jne	.LBB33_31
	jmp	.LBB33_32
	.p2align	4, 0x90
.LBB33_30:                              #   Parent Loop BB33_31 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB33_30
.LBB33_31:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB33_30 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB33_30
.LBB33_32:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB33_48
# %bb.33:
	cmp	dword ptr [r15], 0
	je	.LBB33_21
# %bb.34:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB33_21:
	call	free@PLT
.LBB33_50:
	test	r14, r14
	je	.LBB33_65
# %bb.51:
	mov	rdi, r14
	add	rdi, -8
	mov	rax, qword ptr [r14 - 8]
	cmp	rax, 64
	jae	.LBB33_52
# %bb.53:
	cmp	dword ptr [r15], 0
	jne	.LBB33_55
	jmp	.LBB33_56
	.p2align	4, 0x90
.LBB33_54:                              #   Parent Loop BB33_55 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB33_54
.LBB33_55:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB33_54 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	jne	.LBB33_54
.LBB33_56:
	lea	rcx, [rip + xt_cache_n]
	mov	edx, dword ptr [rcx + 4*rax]
	cmp	edx, 64
	jb	.LBB33_63
# %bb.57:
	cmp	dword ptr [r15], 0
	je	.LBB33_52
# %bb.58:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB33_52:
	call	free@PLT
.LBB33_65:
	cmp	dword ptr [r15], 0
	je	.LBB33_67
# %bb.66:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB33_67:
	test	bpl, bpl
	je	.LBB33_77
.LBB33_68:
	mov	rax, qword ptr [rip + xt_simd_n]
	test	rax, rax
	je	.LBB33_72
# %bb.69:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rsi, 2305843009213693950
	mov	rdi, rax
	.p2align	4, 0x90
.LBB33_70:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rsi
	cmp	qword ptr [rdx + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rcx, r8
	cmp	rcx, rdi
	jb	.LBB33_70
# %bb.71:
	cmp	rax, rcx
	ja	.LBB33_73
	jmp	.LBB33_75
.LBB33_72:
	xor	ecx, ecx
	cmp	rax, rcx
	jbe	.LBB33_75
.LBB33_73:
	mov	rdx, qword ptr [rip + xt_simd_flag]
	mov	rdi, rax
	shl	rdi, 4
	add	rdi, qword ptr [rip + xt_simd_tab]
	mov	rsi, rax
	.p2align	4, 0x90
.LBB33_74:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rdi - 16]
	movups	xmmword ptr [rdi], xmm0
	add	rdi, -16
	movzx	r8d, byte ptr [rdx + rsi - 1]
	mov	byte ptr [rdx + rsi], r8b
	dec	rsi
	cmp	rsi, rcx
	ja	.LBB33_74
.LBB33_75:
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
	cmp	dword ptr [r15], 0
	je	.LBB33_77
# %bb.76:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB33_77:
	mov	rax, rbx
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.LBB33_36:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB33_38
# %bb.37:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB33_38
.LBB33_60:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB33_62
# %bb.61:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB33_62
.LBB33_48:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [r15], 0
	je	.LBB33_50
# %bb.49:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB33_50
.LBB33_63:
	lea	rsi, [rip + xt_cache]
	mov	r8, qword ptr [rsi + 8*rax]
	mov	qword ptr [rdi], r8
	mov	qword ptr [rsi + 8*rax], rdi
	inc	edx
	mov	dword ptr [rcx + 4*rax], edx
	cmp	dword ptr [r15], 0
	je	.LBB33_65
# %bb.64:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB33_65
.Lfunc_end33:
	.size	xt_alloc_aligned, .Lfunc_end33-xt_alloc_aligned
                                        # -- End function
	.globl	_xtc_alloc_pages                # -- Begin function _xtc_alloc_pages
	.p2align	4, 0x90
	.type	_xtc_alloc_pages,@function
_xtc_alloc_pages:                       # @_xtc_alloc_pages
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end34:
	.size	_xtc_alloc_pages, .Lfunc_end34-_xtc_alloc_pages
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
	je	.LBB35_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	r14
	cmp	rax, rbx
	jae	.LBB35_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB35_3:
	mov	rdi, r14
	imul	rdi, rbx
	add	rdi, 112
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB35_4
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
	jmp	.LBB35_6
.LBB35_4:
	xor	eax, eax
.LBB35_6:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end35:
	.size	_xtc_alloc_line, .Lfunc_end35-_xtc_alloc_line
                                        # -- End function
	.globl	_xtc_new_simd_u8                # -- Begin function _xtc_new_simd_u8
	.p2align	4, 0x90
	.type	_xtc_new_simd_u8,@function
_xtc_new_simd_u8:                       # @_xtc_new_simd_u8
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end36:
	.size	_xtc_new_simd_u8, .Lfunc_end36-_xtc_new_simd_u8
                                        # -- End function
	.globl	_xtc_new_simd_i8                # -- Begin function _xtc_new_simd_i8
	.p2align	4, 0x90
	.type	_xtc_new_simd_i8,@function
_xtc_new_simd_i8:                       # @_xtc_new_simd_i8
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end37:
	.size	_xtc_new_simd_i8, .Lfunc_end37-_xtc_new_simd_i8
                                        # -- End function
	.globl	_xtc_new_simd_bool              # -- Begin function _xtc_new_simd_bool
	.p2align	4, 0x90
	.type	_xtc_new_simd_bool,@function
_xtc_new_simd_bool:                     # @_xtc_new_simd_bool
# %bb.0:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end38:
	.size	_xtc_new_simd_bool, .Lfunc_end38-_xtc_new_simd_bool
                                        # -- End function
	.globl	_xtc_new_simd_u16               # -- Begin function _xtc_new_simd_u16
	.p2align	4, 0x90
	.type	_xtc_new_simd_u16,@function
_xtc_new_simd_u16:                      # @_xtc_new_simd_u16
# %bb.0:
	mov	esi, 2
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end39:
	.size	_xtc_new_simd_u16, .Lfunc_end39-_xtc_new_simd_u16
                                        # -- End function
	.globl	_xtc_new_simd_i16               # -- Begin function _xtc_new_simd_i16
	.p2align	4, 0x90
	.type	_xtc_new_simd_i16,@function
_xtc_new_simd_i16:                      # @_xtc_new_simd_i16
# %bb.0:
	mov	esi, 2
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end40:
	.size	_xtc_new_simd_i16, .Lfunc_end40-_xtc_new_simd_i16
                                        # -- End function
	.globl	_xtc_new_simd_u32               # -- Begin function _xtc_new_simd_u32
	.p2align	4, 0x90
	.type	_xtc_new_simd_u32,@function
_xtc_new_simd_u32:                      # @_xtc_new_simd_u32
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end41:
	.size	_xtc_new_simd_u32, .Lfunc_end41-_xtc_new_simd_u32
                                        # -- End function
	.globl	_xtc_new_simd_i32               # -- Begin function _xtc_new_simd_i32
	.p2align	4, 0x90
	.type	_xtc_new_simd_i32,@function
_xtc_new_simd_i32:                      # @_xtc_new_simd_i32
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end42:
	.size	_xtc_new_simd_i32, .Lfunc_end42-_xtc_new_simd_i32
                                        # -- End function
	.globl	_xtc_new_simd_float             # -- Begin function _xtc_new_simd_float
	.p2align	4, 0x90
	.type	_xtc_new_simd_float,@function
_xtc_new_simd_float:                    # @_xtc_new_simd_float
# %bb.0:
	mov	esi, 4
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end43:
	.size	_xtc_new_simd_float, .Lfunc_end43-_xtc_new_simd_float
                                        # -- End function
	.globl	_xtc_new_simd_u64               # -- Begin function _xtc_new_simd_u64
	.p2align	4, 0x90
	.type	_xtc_new_simd_u64,@function
_xtc_new_simd_u64:                      # @_xtc_new_simd_u64
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end44:
	.size	_xtc_new_simd_u64, .Lfunc_end44-_xtc_new_simd_u64
                                        # -- End function
	.globl	_xtc_new_simd_i64               # -- Begin function _xtc_new_simd_i64
	.p2align	4, 0x90
	.type	_xtc_new_simd_i64,@function
_xtc_new_simd_i64:                      # @_xtc_new_simd_i64
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end45:
	.size	_xtc_new_simd_i64, .Lfunc_end45-_xtc_new_simd_i64
                                        # -- End function
	.globl	_xtc_new_simd_double            # -- Begin function _xtc_new_simd_double
	.p2align	4, 0x90
	.type	_xtc_new_simd_double,@function
_xtc_new_simd_double:                   # @_xtc_new_simd_double
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end46:
	.size	_xtc_new_simd_double, .Lfunc_end46-_xtc_new_simd_double
                                        # -- End function
	.globl	_xtc_new_simd_pointer           # -- Begin function _xtc_new_simd_pointer
	.p2align	4, 0x90
	.type	_xtc_new_simd_pointer,@function
_xtc_new_simd_pointer:                  # @_xtc_new_simd_pointer
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end47:
	.size	_xtc_new_simd_pointer, .Lfunc_end47-_xtc_new_simd_pointer
                                        # -- End function
	.globl	_xtc_new_simd_string            # -- Begin function _xtc_new_simd_string
	.p2align	4, 0x90
	.type	_xtc_new_simd_string,@function
_xtc_new_simd_string:                   # @_xtc_new_simd_string
# %bb.0:
	mov	esi, 8
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.Lfunc_end48:
	.size	_xtc_new_simd_string, .Lfunc_end48-_xtc_new_simd_string
                                        # -- End function
	.globl	_xtc_new_u8                     # -- Begin function _xtc_new_u8
	.p2align	4, 0x90
	.type	_xtc_new_u8,@function
_xtc_new_u8:                            # @_xtc_new_u8
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB49_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB49_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB49_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB49_8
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
.LBB49_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB49_8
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
.LBB49_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end49:
	.size	_xtc_new_u8, .Lfunc_end49-_xtc_new_u8
                                        # -- End function
	.globl	_xtc_new_i8                     # -- Begin function _xtc_new_i8
	.p2align	4, 0x90
	.type	_xtc_new_i8,@function
_xtc_new_i8:                            # @_xtc_new_i8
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
	call	_xt_calloc@PLT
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
	call	_xt_calloc@PLT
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
	.size	_xtc_new_i8, .Lfunc_end50-_xtc_new_i8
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
	jb	.LBB51_2
# %bb.1:
	mov	esi, 2
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB51_2:
	movabs	rax, 9223372036854251520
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
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB51_12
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
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB51_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 2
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
	.size	_xtc_new_u16, .Lfunc_end51-_xtc_new_u16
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
	jb	.LBB52_2
# %bb.1:
	mov	esi, 2
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB52_2:
	movabs	rax, 9223372036854251520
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
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB52_12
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
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB52_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 2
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
	.size	_xtc_new_i16, .Lfunc_end52-_xtc_new_i16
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
	jb	.LBB53_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB53_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB53_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB53_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB53_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB53_12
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
	jmp	.LBB53_13
.LBB53_7:
	cmp	rdi, rax
	jb	.LBB53_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB53_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB53_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB53_13
.LBB53_12:
	xor	eax, eax
.LBB53_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end53:
	.size	_xtc_new_u32, .Lfunc_end53-_xtc_new_u32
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
	jb	.LBB54_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB54_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB54_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB54_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB54_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB54_12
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
	jmp	.LBB54_13
.LBB54_7:
	cmp	rdi, rax
	jb	.LBB54_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB54_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB54_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB54_13
.LBB54_12:
	xor	eax, eax
.LBB54_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end54:
	.size	_xtc_new_i32, .Lfunc_end54-_xtc_new_i32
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
	jb	.LBB55_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB55_2:
	lea	rax, [8*rbx]
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB55_3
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
.LBB55_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end55:
	.size	_xtc_new_pointer, .Lfunc_end55-_xtc_new_pointer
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
	jb	.LBB56_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB56_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB56_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB56_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB56_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB56_12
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
	jmp	.LBB56_13
.LBB56_7:
	cmp	rdi, rax
	jb	.LBB56_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB56_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB56_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB56_13
.LBB56_12:
	xor	eax, eax
.LBB56_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end56:
	.size	_xtc_new_u64, .Lfunc_end56-_xtc_new_u64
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
	jb	.LBB57_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB57_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB57_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB57_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB57_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB57_12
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
	jmp	.LBB57_13
.LBB57_7:
	cmp	rdi, rax
	jb	.LBB57_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB57_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB57_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB57_13
.LBB57_12:
	xor	eax, eax
.LBB57_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end57:
	.size	_xtc_new_i64, .Lfunc_end57-_xtc_new_i64
                                        # -- End function
	.globl	_xtc_new_bool                   # -- Begin function _xtc_new_bool
	.p2align	4, 0x90
	.type	_xtc_new_bool,@function
_xtc_new_bool:                          # @_xtc_new_bool
# %bb.0:
	cmp	rdi, 65536
	jb	.LBB58_2
# %bb.1:
	mov	esi, 1
	xor	edx, edx
	jmp	xt_alloc_aligned                # TAILCALL
.LBB58_2:
	push	rbx
	cmp	rdi, 1024
	jb	.LBB58_5
# %bb.3:
	mov	rbx, rdi
	add	rdi, 112
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB58_8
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
.LBB58_5:
	cmp	rdi, 17
	mov	eax, 16
	mov	rbx, rdi
	cmovae	rax, rdi
	add	rax, 40
	mov	rdi, rax
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB58_8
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
.LBB58_8:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end58:
	.size	_xtc_new_bool, .Lfunc_end58-_xtc_new_bool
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
	jb	.LBB59_2
# %bb.1:
	mov	esi, 4
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB59_2:
	movabs	rax, 4611686018427125760
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB59_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB59_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB59_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB59_12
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
	jmp	.LBB59_13
.LBB59_7:
	cmp	rdi, rax
	jb	.LBB59_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB59_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB59_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 4
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB59_13
.LBB59_12:
	xor	eax, eax
.LBB59_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end59:
	.size	_xtc_new_float, .Lfunc_end59-_xtc_new_float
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
	jb	.LBB60_2
# %bb.1:
	mov	esi, 8
	xor	edx, edx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	xt_alloc_aligned                # TAILCALL
.LBB60_2:
	movabs	rax, 2305843009213562880
	mov	r14, rdi
	cmp	rbx, 1024
	jb	.LBB60_7
# %bb.3:
	cmp	rdi, rax
	jb	.LBB60_5
# %bb.4:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB60_5:
	add	rbx, 112
	mov	rdi, rbx
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB60_12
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
	jmp	.LBB60_13
.LBB60_7:
	cmp	rdi, rax
	jb	.LBB60_9
# %bb.8:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB60_9:
	cmp	rbx, 17
	mov	edi, 16
	cmovae	rdi, rbx
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB60_12
# %bb.10:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], 8
	mov	qword ptr [rax + 8], r14
	xorps	xmm0, xmm0
	movups	xmmword ptr [rax + 16], xmm0
	add	rax, 40
	jmp	.LBB60_13
.LBB60_12:
	xor	eax, eax
.LBB60_13:
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end60:
	.size	_xtc_new_double, .Lfunc_end60-_xtc_new_double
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
	jb	.LBB61_2
# %bb.1:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB61_2:
	lea	rax, [8*rbx]
	cmp	rax, 17
	mov	edi, 16
	cmovae	rdi, rax
	add	rdi, 40
	call	_xt_calloc@PLT
	test	rax, rax
	je	.LBB61_3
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
.LBB61_3:
	xor	eax, eax
	pop	rbx
	ret
.Lfunc_end61:
	.size	_xtc_new_string, .Lfunc_end61-_xtc_new_string
                                        # -- End function
	.globl	_xtc_count                      # -- Begin function _xtc_count
	.p2align	4, 0x90
	.type	_xtc_count,@function
_xtc_count:                             # @_xtc_count
# %bb.0:
	mov	eax, dword ptr [rdi - 32]
	ret
.Lfunc_end62:
	.size	_xtc_count, .Lfunc_end62-_xtc_count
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
	jne	.LBB63_19
# %bb.1:
	mov	edi, 1
	mov	esi, 524296
	call	calloc@PLT
	test	rax, rax
	je	.LBB63_2
# %bb.3:
	mov	r14, rax
	mov	qword ptr [rax], 64
	add	r14, 8
	jmp	.LBB63_4
.LBB63_2:
	xor	r14d, r14d
.LBB63_4:
	xor	ecx, ecx
	test	r14, r14
	je	.LBB63_18
# %bb.5:
	xor	eax, eax
	lock		cmpxchg	qword ptr [rip + xt_btab], r14
	cmove	rax, rcx
	mov	rcx, r14
	je	.LBB63_18
# %bb.6:
	lea	rdi, [r14 - 8]
	mov	rcx, qword ptr [r14 - 8]
	cmp	rcx, 64
	jb	.LBB63_8
# %bb.7:
	mov	r15, rax
	jmp	.LBB63_14
.LBB63_8:
	mov	rdx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rdx], 0
	je	.LBB63_11
	.p2align	4, 0x90
.LBB63_9:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB63_10 Depth 2
	mov	esi, 1
	xchg	dword ptr [rip + xt_alloc_spin], esi
	test	esi, esi
	je	.LBB63_11
.LBB63_10:                              #   Parent Loop BB63_9 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	esi, dword ptr [rip + xt_alloc_spin]
	test	esi, esi
	jne	.LBB63_10
	jmp	.LBB63_9
.LBB63_11:
	lea	rsi, [rip + xt_cache_n]
	mov	r8d, dword ptr [rsi + 4*rcx]
	cmp	r8d, 64
	jb	.LBB63_15
# %bb.12:
	mov	r15, rax
	cmp	dword ptr [rdx], 0
	je	.LBB63_14
# %bb.13:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB63_14:
	call	free@PLT
	mov	rcx, r15
.LBB63_18:
	test	r14, r14
	je	.LBB63_23
.LBB63_19:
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
	je	.LBB63_23
# %bb.20:
	and	r8b, dil
	jne	.LBB63_23
# %bb.21:
	cmp	rsi, 4095
	mov	edi, 4095
	cmovb	rdi, rsi
	not	rdi
	.p2align	4, 0x90
.LBB63_22:                              # =>This Inner Loop Header: Depth=1
	mov	rsi, rax
	shr	rsi, 48
	mov	qword ptr [rcx + 8*rsi], rbx
	add	rax, rdx
	inc	rdi
	jne	.LBB63_22
.LBB63_23:
	pop	rbx
	pop	r14
	pop	r15
	ret
.LBB63_15:
	lea	r9, [rip + xt_cache]
	mov	r10, qword ptr [r9 + 8*rcx]
	mov	qword ptr [rdi], r10
	mov	qword ptr [r9 + 8*rcx], rdi
	inc	r8d
	mov	dword ptr [rsi + 4*rcx], r8d
	cmp	dword ptr [rdx], 0
	je	.LBB63_17
# %bb.16:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB63_17:
	mov	rcx, rax
	test	r14, r14
	jne	.LBB63_19
	jmp	.LBB63_23
.Lfunc_end63:
	.size	_xtc_block_note, .Lfunc_end63-_xtc_block_note
                                        # -- End function
	.globl	_xtc_block_find                 # -- Begin function _xtc_block_find
	.p2align	4, 0x90
	.type	_xtc_block_find,@function
_xtc_block_find:                        # @_xtc_block_find
# %bb.0:
	mov	rax, qword ptr [rip + xt_btab]
	test	rax, rax
	je	.LBB64_1
# %bb.3:
	mov	rcx, rdi
	shr	rcx, 16
	movabs	rdx, -7046029254386353131
	imul	rdx, rcx
	shr	rdx, 48
	mov	rcx, qword ptr [rax + 8*rdx]
	lea	rax, [rcx - 1]
	cmp	rax, rdi
	jae	.LBB64_1
# %bb.4:
	sub	rdi, rcx
	mov	rdx, qword ptr [rcx - 40]
	imul	rdx, qword ptr [rcx - 32]
	xor	eax, eax
	cmp	rdi, rdx
	cmovbe	rax, rcx
	ret
.LBB64_1:
	xor	eax, eax
	ret
.Lfunc_end64:
	.size	_xtc_block_find, .Lfunc_end64-_xtc_block_find
                                        # -- End function
	.globl	_xtc_arena_init                 # -- Begin function _xtc_arena_init
	.p2align	4, 0x90
	.type	_xtc_arena_init,@function
_xtc_arena_init:                        # @_xtc_arena_init
# %bb.0:
	push	rbx
	mov	rbx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rbx], 0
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
	call	xt_arena_reserve
	cmp	dword ptr [rbx], 0
	je	.LBB65_5
# %bb.4:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB65_5:
	pop	rbx
	ret
.Lfunc_end65:
	.size	_xtc_arena_init, .Lfunc_end65-_xtc_arena_init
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
	jne	.LBB66_31
# %bb.1:
	lea	rdi, [rip + .L.str.2]
	call	getenv@PLT
	test	rax, rax
	je	.LBB66_7
# %bb.2:
	movzx	ecx, byte ptr [rax]
	lea	edx, [rcx - 48]
	cmp	dl, 9
	ja	.LBB66_7
# %bb.3:
	inc	rax
	xor	ebx, ebx
	.p2align	4, 0x90
.LBB66_4:                               # =>This Inner Loop Header: Depth=1
	lea	rdx, [rbx + 4*rbx]
	add	cl, -48
	movzx	ecx, cl
	lea	rbx, [rcx + 2*rdx]
	movzx	ecx, byte ptr [rax]
	lea	edx, [rcx - 48]
	inc	rax
	cmp	dl, 10
	jb	.LBB66_4
# %bb.5:
	add	rbx, 4095
	and	rbx, -4096
	jmp	.LBB66_8
.LBB66_7:
	xor	ebx, ebx
.LBB66_8:
	mov	r15d, 1610612736
	mov	edi, 268435456
	mov	esi, 1610612736
	xor	edx, edx
	mov	ecx, 1064994
	mov	r8d, -1
	xor	r9d, r9d
	call	mmap@PLT
	mov	r13, rax
	cmp	rax, 268435456
	je	.LBB66_23
# %bb.9:
	cmp	r13, -1
	je	.LBB66_11
# %bb.10:
	mov	esi, 1610612736
	mov	rdi, r13
	call	munmap@PLT
.LBB66_11:
	mov	r13d, 268435456
	xor	r14d, r14d
	xor	r15d, r15d
	mov	qword ptr [rsp], 0              # 8-byte Folded Spill
	xor	r12d, r12d
	jmp	.LBB66_14
	.p2align	4, 0x90
.LBB66_12:                              #   in Loop: Header=BB66_14 Depth=1
	mov	esi, 16777216
	mov	rdi, r13
	call	munmap@PLT
	test	r15, r15
	cmove	r14, r13
	add	r15, 16777216
	cmp	r15, r12
	cmova	r12, r15
	mov	rax, qword ptr [rsp]            # 8-byte Reload
	cmova	rax, r14
	mov	qword ptr [rsp], rax            # 8-byte Spill
.LBB66_13:                              #   in Loop: Header=BB66_14 Depth=1
	lea	rax, [r13 + 16777216]
	cmp	r13, 1862270976
	mov	r13, rax
	jae	.LBB66_18
.LBB66_14:                              # =>This Inner Loop Header: Depth=1
	mov	esi, 16777216
	mov	rdi, r13
	xor	edx, edx
	mov	ecx, 1064994
	mov	r8d, -1
	xor	r9d, r9d
	call	mmap@PLT
	mov	rbp, rax
	cmp	rax, r13
	sete	al
	cmp	rbp, -1
	sete	cl
	or	cl, al
	jne	.LBB66_16
# %bb.15:                               #   in Loop: Header=BB66_14 Depth=1
	mov	esi, 16777216
	mov	rdi, rbp
	call	munmap@PLT
.LBB66_16:                              #   in Loop: Header=BB66_14 Depth=1
	cmp	rbp, r13
	je	.LBB66_12
# %bb.17:                               #   in Loop: Header=BB66_14 Depth=1
	xor	r15d, r15d
	jmp	.LBB66_13
.LBB66_18:
	mov	r14b, 1
	mov	r13d, 268435456
	test	r12, r12
	mov	r15d, 1610612736
	je	.LBB66_24
# %bb.19:
	mov	r15, qword ptr [rsp]            # 8-byte Reload
	mov	rdi, r15
	mov	rsi, r12
	xor	edx, edx
	mov	ecx, 1064994
	mov	r8d, -1
	xor	r9d, r9d
	call	mmap@PLT
	mov	rbp, rax
	cmp	rax, r15
	sete	al
	cmp	rbp, -1
	sete	cl
	or	cl, al
	jne	.LBB66_21
# %bb.20:
	mov	rdi, rbp
	mov	rsi, r12
	call	munmap@PLT
.LBB66_21:
	mov	rax, qword ptr [rsp]            # 8-byte Reload
	cmp	rbp, rax
	mov	r15d, 1610612736
	jne	.LBB66_24
# %bb.22:
	xor	r14d, r14d
	mov	r13, rax
	mov	r15, r12
	jmp	.LBB66_24
.LBB66_23:
	xor	r14d, r14d
.LBB66_24:
	test	r14b, r14b
	mov	r14d, 0
	jne	.LBB66_31
# %bb.25:
	test	rbx, rbx
	je	.LBB66_28
# %bb.26:
	mov	rsi, r15
	sub	rsi, rbx
	jbe	.LBB66_28
# %bb.27:
	lea	rdi, [rbx + r13]
	call	munmap@PLT
	mov	r15, rbx
.LBB66_28:
	mov	rsi, r15
	shr	rsi, 10
	and	rsi, -4
	xor	r14d, r14d
	xor	edi, edi
	mov	edx, 3
	mov	ecx, 34
	mov	r8d, -1
	xor	r9d, r9d
	call	mmap@PLT
	cmp	rax, -1
	je	.LBB66_30
# %bb.29:
	mov	qword ptr [rip + xt_aspan], r15
	mov	qword ptr [rip + xt_amap], rax
	mov	qword ptr [rip + xt_arena], r13
	mov	r14d, 1
	jmp	.LBB66_31
.LBB66_30:
	mov	rdi, r13
	mov	rsi, r15
	call	munmap@PLT
.LBB66_31:
	mov	eax, r14d
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end66:
	.size	xt_arena_reserve, .Lfunc_end66-xt_arena_reserve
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
	je	.LBB67_3
# %bb.1:
	mov	rax, -1048577
	xor	edx, edx
	div	rbp
	cmp	rax, r12
	jae	.LBB67_3
# %bb.2:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB67_3:
	mov	rax, rbp
	imul	rax, r12
	cmp	rax, 17
	mov	ecx, 16
	cmovae	rcx, rax
	mov	r13, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r13], 0
	je	.LBB67_6
	.p2align	4, 0x90
.LBB67_4:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB67_5 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB67_6
.LBB67_5:                               #   Parent Loop BB67_4 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB67_5
	jmp	.LBB67_4
.LBB67_6:
	mov	rbx, rcx
	lea	r14, [rcx + 40]
	call	xt_arena_reserve
	test	eax, eax
	je	.LBB67_21
# %bb.7:
	cmp	r14, 2048
	mov	qword ptr [rsp + 8], r14        # 8-byte Spill
	ja	.LBB67_22
# %bb.8:
	xor	ecx, ecx
	cmp	r14, 17
	jb	.LBB67_11
# %bb.9:
	xor	ecx, ecx
	mov	eax, 16
	.p2align	4, 0x90
.LBB67_10:                              # =>This Inner Loop Header: Depth=1
	add	rax, rax
	inc	ecx
	cmp	rax, r14
	jb	.LBB67_10
.LBB67_11:
	mov	r13d, 16
	shl	r13, cl
	movsxd	r14, ecx
	lea	rdx, [rip + xt_afree]
	cmp	qword ptr [rdx + 8*r14], 0
	jne	.LBB67_60
# %bb.12:
	mov	qword ptr [rsp + 24], rbp       # 8-byte Spill
	mov	qword ptr [rsp + 32], r12       # 8-byte Spill
	mov	qword ptr [rsp + 40], r15       # 8-byte Spill
	mov	rbp, qword ptr [rip + xt_aruns]
	test	rbp, rbp
	sete	r12b
	je	.LBB67_43
# %bb.13:
	lea	rbx, [rip + xt_aruns]
	xor	r12d, r12d
                                        # implicit-def: $rdi
	.p2align	4, 0x90
.LBB67_14:                              # =>This Inner Loop Header: Depth=1
	mov	r15, qword ptr [rbp + 8]
	test	r15, r15
	je	.LBB67_19
# %bb.15:                               #   in Loop: Header=BB67_14 Depth=1
	cmp	r15, 1
	jne	.LBB67_17
# %bb.16:                               #   in Loop: Header=BB67_14 Depth=1
	mov	rax, qword ptr [rbp]
	jmp	.LBB67_18
	.p2align	4, 0x90
.LBB67_17:                              #   in Loop: Header=BB67_14 Depth=1
	lea	rax, [rbp + 4096]
	lea	rcx, [r15 - 1]
	mov	qword ptr [rbp + 4104], rcx
	mov	rcx, qword ptr [rbp]
	mov	qword ptr [rbp + 4096], rcx
.LBB67_18:                              #   in Loop: Header=BB67_14 Depth=1
	mov	qword ptr [rbx], rax
	mov	edx, 4096
	mov	rdi, rbp
	xor	esi, esi
	call	memset@PLT
	mov	rdi, rbp
.LBB67_19:                              #   in Loop: Header=BB67_14 Depth=1
	test	r15, r15
	jne	.LBB67_44
# %bb.20:                               #   in Loop: Header=BB67_14 Depth=1
	mov	rbx, qword ptr [rbx]
	mov	rbp, qword ptr [rbx]
	test	rbp, rbp
	sete	r12b
	jne	.LBB67_14
	jmp	.LBB67_44
.LBB67_21:
	xor	eax, eax
	jmp	.LBB67_64
.LBB67_22:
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
	je	.LBB67_33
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
.LBB67_24:                              # =>This Inner Loop Header: Depth=1
	mov	r12, qword ptr [rbp + 8]
	mov	rcx, r12
	sub	rcx, r14
	jb	.LBB67_31
# %bb.25:                               #   in Loop: Header=BB67_24 Depth=1
	jbe	.LBB67_27
# %bb.26:                               #   in Loop: Header=BB67_24 Depth=1
	lea	rax, [rbx + rbp]
	mov	qword ptr [rbp + rbx + 8], rcx
	mov	rcx, qword ptr [rbp]
	mov	qword ptr [rbp + rbx], rcx
	jmp	.LBB67_28
	.p2align	4, 0x90
.LBB67_27:                              #   in Loop: Header=BB67_24 Depth=1
	mov	rax, qword ptr [rbp]
.LBB67_28:                              #   in Loop: Header=BB67_24 Depth=1
	mov	qword ptr [r13], rax
	cmp	rsi, 4096
	jb	.LBB67_30
# %bb.29:                               #   in Loop: Header=BB67_24 Depth=1
	mov	rdi, rbp
	xor	esi, esi
	mov	rdx, qword ptr [rsp + 48]       # 8-byte Reload
	call	memset@PLT
	mov	rsi, qword ptr [rsp + 16]       # 8-byte Reload
.LBB67_30:                              #   in Loop: Header=BB67_24 Depth=1
	mov	rax, rbp
.LBB67_31:                              #   in Loop: Header=BB67_24 Depth=1
	cmp	r12, r14
	jae	.LBB67_34
# %bb.32:                               #   in Loop: Header=BB67_24 Depth=1
	mov	r13, qword ptr [r13]
	mov	rbp, qword ptr [r13]
	test	rbp, rbp
	sete	r15b
	jne	.LBB67_24
	jmp	.LBB67_34
.LBB67_33:
                                        # implicit-def: $rax
.LBB67_34:
	test	r15b, 1
	mov	r15, qword ptr [rsp + 40]       # 8-byte Reload
	mov	r12, qword ptr [rsp + 32]       # 8-byte Reload
	mov	rbp, qword ptr [rsp + 24]       # 8-byte Reload
	mov	r13, qword ptr [rip + _xt_threads_active@GOTPCREL]
	je	.LBB67_37
# %bb.35:
	mov	rdi, qword ptr [rip + xt_atop]
	lea	rax, [rdi + r14]
	mov	rcx, qword ptr [rip + xt_aspan]
	shr	rcx, 12
	cmp	rax, rcx
	jbe	.LBB67_41
# %bb.36:
	xor	eax, eax
.LBB67_37:
	test	rax, rax
	je	.LBB67_49
.LBB67_38:
	cmp	rsi, 4096
	jb	.LBB67_50
# %bb.39:
	mov	rcx, rax
	sub	rcx, qword ptr [rip + xt_arena]
	shr	rcx, 12
	lea	edx, [rcx + 1]
	shl	rcx, 2
	add	rcx, qword ptr [rip + xt_amap]
	xor	esi, esi
	.p2align	4, 0x90
.LBB67_40:                              # =>This Inner Loop Header: Depth=1
	mov	dword ptr [rcx + 4*rsi], edx
	inc	rsi
	cmp	r14, rsi
	jne	.LBB67_40
	jmp	.LBB67_50
.LBB67_41:
	shl	rdi, 12
	add	rdi, qword ptr [rip + xt_arena]
	and	rsi, -4096
	mov	rbx, rdi
	mov	edx, 3
	call	mprotect@PLT
	test	eax, eax
	je	.LBB67_47
# %bb.42:
	xor	eax, eax
	jmp	.LBB67_48
.LBB67_43:
                                        # implicit-def: $rdi
.LBB67_44:
	test	r12b, 1
	mov	r15, qword ptr [rsp + 40]       # 8-byte Reload
	mov	r12, qword ptr [rsp + 32]       # 8-byte Reload
	mov	rbp, qword ptr [rsp + 24]       # 8-byte Reload
	lea	rbx, [rip + xt_afree]
	je	.LBB67_54
# %bb.45:
	mov	rdx, qword ptr [rip + xt_atop]
	lea	rax, [rdx + 1]
	mov	rcx, qword ptr [rip + xt_aspan]
	shr	rcx, 12
	cmp	rax, rcx
	ja	.LBB67_46
# %bb.51:
	shl	rdx, 12
	add	rdx, qword ptr [rip + xt_arena]
	mov	esi, 4096
	mov	rdi, rdx
	mov	qword ptr [rsp + 16], rdx       # 8-byte Spill
	mov	edx, 3
	call	mprotect@PLT
	test	eax, eax
	je	.LBB67_53
.LBB67_46:
	xor	edi, edi
.LBB67_54:
	test	rdi, rdi
	je	.LBB67_58
.LBB67_55:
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
.LBB67_56:                              # =>This Inner Loop Header: Depth=1
	lea	rdx, [rax + rcx]
	mov	rsi, qword ptr [rbx + 8*r14]
	mov	qword ptr [rax + rcx], rsi
	mov	qword ptr [rbx + 8*r14], rdx
	sub	rcx, r13
	jne	.LBB67_56
# %bb.57:
	xor	ebx, ebx
	jmp	.LBB67_59
.LBB67_47:
	add	qword ptr [rip + xt_atop], r14
	mov	rax, rbx
.LBB67_48:
	mov	rsi, qword ptr [rsp + 16]       # 8-byte Reload
	test	rax, rax
	jne	.LBB67_38
.LBB67_49:
	xor	eax, eax
.LBB67_50:
	mov	r14, qword ptr [rsp + 8]        # 8-byte Reload
	jmp	.LBB67_64
.LBB67_53:
	inc	qword ptr [rip + xt_atop]
	mov	rdi, qword ptr [rsp + 16]       # 8-byte Reload
	test	rdi, rdi
	jne	.LBB67_55
.LBB67_58:
	mov	ebx, 2
.LBB67_59:
	test	rdi, rdi
	lea	rdx, [rip + xt_afree]
	je	.LBB67_62
.LBB67_60:
	mov	rax, qword ptr [rdx + 8*r14]
	mov	rcx, qword ptr [rax]
	mov	qword ptr [rdx + 8*r14], rcx
	xor	ebx, ebx
	cmp	r14d, 59
	ja	.LBB67_63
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
	jmp	.LBB67_63
.LBB67_62:
	xor	eax, eax
.LBB67_63:
	mov	r14, qword ptr [rsp + 8]        # 8-byte Reload
	test	bl, 1
	mov	r13, qword ptr [rip + _xt_threads_active@GOTPCREL]
	jne	.LBB67_72
.LBB67_64:
	cmp	dword ptr [r13], 0
	je	.LBB67_66
# %bb.65:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB67_66:
	test	rax, rax
	jne	.LBB67_73
.LBB67_67:
	test	rbp, rbp
	je	.LBB67_70
# %bb.68:
	mov	rax, -1048577
	xor	edx, edx
	div	rbp
	cmp	rax, r12
	jae	.LBB67_70
# %bb.69:
	lea	rsi, [rip + xt_size_check.msg]
	mov	edx, 38
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	call	_xt_exit@PLT
.LBB67_70:
	mov	rdi, r14
	call	_xt_calloc@PLT
	test	rax, rax
	jne	.LBB67_73
# %bb.71:
	xor	eax, eax
	jmp	.LBB67_74
.LBB67_72:
                                        # implicit-def: $rax
	test	rax, rax
	je	.LBB67_67
.LBB67_73:
	movabs	rcx, 5776887618
	mov	qword ptr [rax + 32], rcx
	mov	qword ptr [rax], rbp
	mov	qword ptr [rax + 8], r12
	mov	qword ptr [rax + 16], r15
	mov	qword ptr [rax + 24], 0
	add	rax, 40
.LBB67_74:
	add	rsp, 56
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end67:
	.size	_xtc_alloc_classarray, .Lfunc_end67-_xtc_alloc_classarray
                                        # -- End function
	.globl	_xtc_classarray_block           # -- Begin function _xtc_classarray_block
	.p2align	4, 0x90
	.type	_xtc_classarray_block,@function
_xtc_classarray_block:                  # @_xtc_classarray_block
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB68_1
# %bb.3:
	cmp	rax, rdi
	ja	.LBB68_1
# %bb.4:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB68_1
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB68_1
# %bb.6:
	test	ecx, ecx
	js	.LBB68_7
# %bb.8:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	mov	rdi, rcx
	jmp	.LBB68_2
.LBB68_1:
	xor	edi, edi
.LBB68_2:
	lea	rax, [rdi + 40]
	test	rdi, rdi
	cmove	rax, rdi
	ret
.LBB68_7:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	sub	rdi, rdx
	jmp	.LBB68_2
.Lfunc_end68:
	.size	_xtc_classarray_block, .Lfunc_end68-_xtc_classarray_block
                                        # -- End function
	.globl	_xtc_ca_elem_check              # -- Begin function _xtc_ca_elem_check
	.p2align	4, 0x90
	.type	_xtc_ca_elem_check,@function
_xtc_ca_elem_check:                     # @_xtc_ca_elem_check
# %bb.0:
	test	rdi, rdi
	je	.LBB69_11
# %bb.1:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB69_10
# %bb.2:
	cmp	rax, rdi
	ja	.LBB69_10
# %bb.5:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB69_10
# %bb.6:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB69_10
# %bb.7:
	test	ecx, ecx
	js	.LBB69_12
# %bb.8:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	mov	rdi, rcx
	test	rdi, rdi
	jne	.LBB69_11
.LBB69_13:
	push	rax
	lea	rsi, [rip + _xtc_ca_elem_check.msg]
	mov	edx, 109
	mov	edi, 2
	call	write@PLT
	mov	edi, 134
	pop	rax
	jmp	_xt_exit@PLT                    # TAILCALL
.LBB69_10:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB69_13
.LBB69_11:
	ret
.LBB69_12:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	sub	rdi, rdx
	test	rdi, rdi
	jne	.LBB69_11
	jmp	.LBB69_13
.Lfunc_end69:
	.size	_xtc_ca_elem_check, .Lfunc_end69-_xtc_ca_elem_check
                                        # -- End function
	.globl	_xtc_retain_tagged              # -- Begin function _xtc_retain_tagged
	.p2align	4, 0x90
	.type	_xtc_retain_tagged,@function
_xtc_retain_tagged:                     # @_xtc_retain_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB70_9
# %bb.1:
	cmp	rax, rdi
	ja	.LBB70_9
# %bb.4:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB70_9
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB70_9
# %bb.6:
	test	ecx, ecx
	js	.LBB70_12
# %bb.7:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	test	rcx, rcx
	jne	.LBB70_10
.LBB70_13:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB70_14
	.p2align	4, 0x90
.LBB70_16:                              #   in Loop: Header=BB70_14 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB70_18
.LBB70_17:                              #   in Loop: Header=BB70_14 Depth=1
	dec	eax
	je	.LBB70_19
.LBB70_14:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB70_16
# %bb.15:                               #   in Loop: Header=BB70_14 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB70_17
.LBB70_18:
	mov	rdi, rcx
.LBB70_19:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB70_22
# %bb.20:
	add	rdi, -4
	jmp	.LBB70_21
.LBB70_9:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB70_13
.LBB70_10:
	mov	eax, dword ptr [rcx + 36]
	test	eax, eax
	je	.LBB70_22
# %bb.11:
	add	rcx, 36
	mov	rdi, rcx
.LBB70_21:
	lock		inc	dword ptr [rdi]
.LBB70_22:
	ret
.LBB70_12:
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
	jne	.LBB70_10
	jmp	.LBB70_13
.Lfunc_end70:
	.size	_xtc_retain_tagged, .Lfunc_end70-_xtc_retain_tagged
                                        # -- End function
	.globl	_xtc_retain_fwd                 # -- Begin function _xtc_retain_fwd
	.p2align	4, 0x90
	.type	_xtc_retain_fwd,@function
_xtc_retain_fwd:                        # @_xtc_retain_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rcx
	.p2align	4, 0x90
.LBB71_2:                               # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB71_3
# %bb.4:                                #   in Loop: Header=BB71_2 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB71_1
	jmp	.LBB71_6
	.p2align	4, 0x90
.LBB71_3:                               #   in Loop: Header=BB71_2 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB71_6
.LBB71_1:                               #   in Loop: Header=BB71_2 Depth=1
	dec	eax
	jne	.LBB71_2
	jmp	.LBB71_7
.LBB71_6:
	mov	rdi, rcx
.LBB71_7:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB71_9
# %bb.8:
	lock		inc	dword ptr [rdi - 4]
.LBB71_9:
	ret
.Lfunc_end71:
	.size	_xtc_retain_fwd, .Lfunc_end71-_xtc_retain_fwd
                                        # -- End function
	.globl	_xtc_release_tagged             # -- Begin function _xtc_release_tagged
	.p2align	4, 0x90
	.type	_xtc_release_tagged,@function
_xtc_release_tagged:                    # @_xtc_release_tagged
# %bb.0:
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB72_3
# %bb.1:
	cmp	rax, rdi
	ja	.LBB72_3
# %bb.4:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, rdi
	jbe	.LBB72_3
# %bb.5:
	mov	rdx, rdi
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB72_3
# %bb.6:
	test	ecx, ecx
	js	.LBB72_10
# %bb.7:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	jmp	.LBB72_11
.LBB72_3:
	xor	ecx, ecx
.LBB72_11:
	lea	rax, [rcx + 40]
	test	rcx, rcx
	cmove	rax, rcx
	je	.LBB72_15
# %bb.12:
	mov	ecx, dword ptr [rax - 4]
	test	ecx, ecx
	je	.LBB72_24
# %bb.13:
	lea	rcx, [rax - 4]
	lock		dec	dword ptr [rcx]
	jne	.LBB72_24
# %bb.14:
	mov	rdi, rax
	jmp	_xtc_dealloc@PLT                # TAILCALL
.LBB72_15:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB72_16
	.p2align	4, 0x90
.LBB72_18:                              #   in Loop: Header=BB72_16 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB72_20
.LBB72_19:                              #   in Loop: Header=BB72_16 Depth=1
	dec	eax
	je	.LBB72_21
.LBB72_16:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB72_18
# %bb.17:                               #   in Loop: Header=BB72_16 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB72_19
.LBB72_20:
	mov	rdi, rcx
.LBB72_21:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB72_24
# %bb.22:
	lea	rax, [rdi - 4]
	lock		dec	dword ptr [rax]
	jne	.LBB72_24
# %bb.23:
	jmp	_xtc_dealloc@PLT                # TAILCALL
.LBB72_24:
	ret
.LBB72_10:
	and	ecx, 2147483647
	and	rdx, -4096
	add	rdx, rax
	mov	rax, rdi
	sub	rax, rdx
	xor	edx, edx
	div	rcx
	mov	rcx, rdi
	sub	rcx, rdx
	jmp	.LBB72_11
.Lfunc_end72:
	.size	_xtc_release_tagged, .Lfunc_end72-_xtc_release_tagged
                                        # -- End function
	.globl	_xtc_release_fwd                # -- Begin function _xtc_release_fwd
	.p2align	4, 0x90
	.type	_xtc_release_fwd,@function
_xtc_release_fwd:                       # @_xtc_release_fwd
# %bb.0:
	mov	eax, 256
                                        # implicit-def: $rcx
	.p2align	4, 0x90
.LBB73_2:                               # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rdi - 4]
	cmp	edx, -1073741824
	jb	.LBB73_3
# %bb.4:                                #   in Loop: Header=BB73_2 Depth=1
	mov	esi, dword ptr [rdi - 8]
	sub	rdi, rsi
	cmp	edx, -1073741825
	ja	.LBB73_1
	jmp	.LBB73_6
	.p2align	4, 0x90
.LBB73_3:                               #   in Loop: Header=BB73_2 Depth=1
	mov	rcx, rdi
	cmp	edx, -1073741825
	jbe	.LBB73_6
.LBB73_1:                               #   in Loop: Header=BB73_2 Depth=1
	dec	eax
	jne	.LBB73_2
	jmp	.LBB73_7
.LBB73_6:
	mov	rdi, rcx
.LBB73_7:
	mov	eax, dword ptr [rdi - 4]
	test	eax, eax
	je	.LBB73_9
# %bb.8:
	lea	rax, [rdi - 4]
	lock		dec	dword ptr [rax]
	je	_xtc_dealloc@PLT                # TAILCALL
.LBB73_9:
	ret
.Lfunc_end73:
	.size	_xtc_release_fwd, .Lfunc_end73-_xtc_release_fwd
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
	jne	.LBB74_10
# %bb.1:
	cmp	eax, 1481920335
	jne	.LBB74_3
# %bb.2:
	mov	rdi, rbx
	call	_xtc_weak_zero_for@PLT
.LBB74_3:
	mov	rax, qword ptr [rbx]
	mov	rax, qword ptr [rax + 24]
	test	rax, rax
	je	.LBB74_5
# %bb.4:
	mov	dword ptr [rbx - 4], -2147483648
	mov	rdi, rbx
	call	rax
.LBB74_5:
	mov	rdi, rbx
	call	xt_cf_keep@PLT
	test	eax, eax
	jne	.LBB74_102
# %bb.6:
	mov	rax, qword ptr [rbx - 16]
	add	rbx, -16
	cmp	rax, 64
	jae	.LBB74_93
# %bb.7:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB74_32
	.p2align	4, 0x90
.LBB74_8:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB74_9 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB74_32
.LBB74_9:                               #   Parent Loop BB74_8 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB74_9
	jmp	.LBB74_8
.LBB74_10:
	mov	rdi, rbx
	call	_xtc_weak_zero_for@PLT
	mov	rcx, qword ptr [rip + xt_btab]
	test	rcx, rcx
	je	.LBB74_14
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
	jne	.LBB74_14
# %bb.12:
	cmp	rax, 4095
	mov	esi, 4095
	cmovb	rsi, rax
	movabs	rdi, -7046029254386353131
	not	rsi
	imul	rdx, rdi
	xor	r8d, r8d
	.p2align	4, 0x90
.LBB74_13:                              # =>This Inner Loop Header: Depth=1
	mov	r9, rdx
	shr	r9, 48
	mov	rax, rbx
	lock		cmpxchg	qword ptr [rcx + 8*r9], r8
	add	rdx, rdi
	inc	rsi
	jne	.LBB74_13
.LBB74_14:
	mov	r15, qword ptr [rbx - 24]
	cmp	dword ptr [rbx - 8], 1481920323
	jne	.LBB74_22
# %bb.15:
	test	r15, r15
	je	.LBB74_17
# %bb.16:
	mov	rdi, rbx
	call	r15
.LBB74_17:
	mov	rax, rbx
	shl	rax, 50
	jne	.LBB74_62
# %bb.18:
	mov	rdi, rbx
	call	_xtc_simd_unwatch@PLT
	mov	rax, qword ptr [rip + _xtc_simd_free_hook@GOTPCREL]
	cmp	qword ptr [rax], 0
	movabs	r14, 2305843009213693950
	je	.LBB74_47
# %bb.19:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB74_36
	.p2align	4, 0x90
.LBB74_20:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB74_21 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_rt_spin], edx
	test	edx, edx
	je	.LBB74_36
.LBB74_21:                              #   Parent Loop BB74_20 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_rt_spin]
	test	edx, edx
	jne	.LBB74_21
	jmp	.LBB74_20
.LBB74_22:
	test	r15, r15
	je	.LBB74_26
# %bb.23:
	mov	r12, qword ptr [rbx - 40]
	mov	r13, qword ptr [rbx - 32]
	mov	dword ptr [rbx - 4], -2147483648
	test	r13, r13
	je	.LBB74_26
# %bb.24:
	mov	r14, rbx
	.p2align	4, 0x90
.LBB74_25:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, r14
	call	r15
	add	r14, r12
	dec	r13
	jne	.LBB74_25
.LBB74_26:
	lea	r14, [rbx - 40]
	mov	rax, qword ptr [rip + xt_arena]
	test	rax, rax
	je	.LBB74_71
# %bb.27:
	cmp	rax, r14
	ja	.LBB74_71
# %bb.28:
	mov	rcx, qword ptr [rip + xt_aspan]
	add	rcx, rax
	cmp	rcx, r14
	jbe	.LBB74_71
# %bb.29:
	mov	rdx, r14
	sub	rdx, rax
	mov	rcx, qword ptr [rip + xt_amap]
	mov	rsi, rdx
	shr	rsi, 12
	mov	ecx, dword ptr [rcx + 4*rsi]
	test	rcx, rcx
	je	.LBB74_71
# %bb.30:
	test	ecx, ecx
	js	.LBB74_72
# %bb.31:
	dec	ecx
	shl	rcx, 12
	add	rcx, rax
	cmp	rcx, r14
	jne	.LBB74_74
	jmp	.LBB74_78
.LBB74_71:
	xor	ecx, ecx
	cmp	rcx, r14
	je	.LBB74_78
.LBB74_74:
	mov	rax, qword ptr [rbx - 48]
	add	rbx, -48
	cmp	rax, 64
	jae	.LBB74_93
# %bb.75:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB74_32
	.p2align	4, 0x90
.LBB74_76:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB74_77 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB74_32
.LBB74_77:                              #   Parent Loop BB74_76 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB74_77
	jmp	.LBB74_76
.LBB74_32:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rax]
	cmp	esi, 64
	jb	.LBB74_33
# %bb.91:
	cmp	dword ptr [rcx], 0
	je	.LBB74_93
# %bb.92:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB74_93:
	mov	rdi, rbx
	jmp	.LBB74_94
.LBB74_33:
	lea	rdi, [rip + xt_cache]
	mov	r8, qword ptr [rdi + 8*rax]
	mov	qword ptr [rbx], r8
	mov	qword ptr [rdi + 8*rax], rbx
	jmp	.LBB74_34
.LBB74_36:
	mov	rsi, qword ptr [rip + xt_simd_n]
	test	rsi, rsi
	je	.LBB74_39
# %bb.37:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	.p2align	4, 0x90
.LBB74_38:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rsi + rdx]
	mov	r9, r8
	shr	r9
	and	r8, r14
	cmp	qword ptr [rdi + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rsi, r9
	cmovbe	rdx, r8
	cmp	rdx, rsi
	jb	.LBB74_38
	jmp	.LBB74_40
.LBB74_39:
	xor	edx, edx
.LBB74_40:
	mov	rsi, -1
	test	rdx, rdx
	je	.LBB74_43
# %bb.41:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	shl	rdx, 4
	mov	rdx, qword ptr [rdi + rdx - 8]
	sub	rdx, rbx
	jbe	.LBB74_43
# %bb.42:
	mov	rsi, rdx
.LBB74_43:
	cmp	dword ptr [rcx], 0
	je	.LBB74_45
# %bb.44:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB74_45:
	test	rsi, rsi
	jle	.LBB74_47
# %bb.46:
	mov	rdi, rbx
	call	qword ptr [rax]
.LBB74_47:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB74_50
	.p2align	4, 0x90
.LBB74_48:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB74_49 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB74_50
.LBB74_49:                              #   Parent Loop BB74_48 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB74_49
	jmp	.LBB74_48
.LBB74_50:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB74_54
# %bb.51:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	mov	rdi, rcx
	.p2align	4, 0x90
.LBB74_52:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rdx]
	mov	r9, r8
	shr	r9
	and	r8, r14
	cmp	qword ptr [rsi + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rdx, r8
	cmp	rdx, rdi
	jb	.LBB74_52
# %bb.53:
	test	rdx, rdx
	jne	.LBB74_55
	jmp	.LBB74_60
.LBB74_54:
	xor	edx, edx
	test	rdx, rdx
	je	.LBB74_60
.LBB74_55:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	mov	r8, rdx
	shl	r8, 4
	cmp	qword ptr [rsi + r8 - 16], rbx
	jne	.LBB74_60
# %bb.56:
	cmp	rdx, rcx
	jae	.LBB74_59
# %bb.57:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	add	rsi, r8
	.p2align	4, 0x90
.LBB74_58:                              # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rsi]
	movups	xmmword ptr [rsi - 16], xmm0
	movzx	r8d, byte ptr [rdi + rdx]
	mov	byte ptr [rdi + rdx - 1], r8b
	inc	rdx
	add	rsi, 16
	cmp	rcx, rdx
	jne	.LBB74_58
.LBB74_59:
	dec	rcx
	mov	qword ptr [rip + xt_simd_n], rcx
.LBB74_60:
	cmp	dword ptr [rax], 0
	je	.LBB74_62
# %bb.61:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB74_62:
	mov	rdi, qword ptr [rbx - 48]
	test	rdi, rdi
	je	.LBB74_102
# %bb.63:
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB74_94
# %bb.64:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB74_67
	.p2align	4, 0x90
.LBB74_65:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB74_66 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB74_67
.LBB74_66:                              #   Parent Loop BB74_65 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB74_66
	jmp	.LBB74_65
.LBB74_67:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rax]
	cmp	esi, 64
	jb	.LBB74_70
# %bb.68:
	cmp	dword ptr [rcx], 0
	je	.LBB74_94
# %bb.69:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB74_94:
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	jmp	free@PLT                        # TAILCALL
.LBB74_70:
	lea	r8, [rip + xt_cache]
	mov	r9, qword ptr [r8 + 8*rax]
	mov	qword ptr [rdi], r9
	mov	qword ptr [r8 + 8*rax], rdi
.LBB74_34:
	inc	esi
	mov	dword ptr [rdx + 4*rax], esi
	cmp	dword ptr [rcx], 0
	je	.LBB74_102
# %bb.35:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB74_102
.LBB74_72:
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
	jne	.LBB74_74
.LBB74_78:
	mov	r15, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r15], 0
	je	.LBB74_81
	.p2align	4, 0x90
.LBB74_79:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB74_80 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB74_81
.LBB74_80:                              #   Parent Loop BB74_79 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB74_80
	jmp	.LBB74_79
.LBB74_81:
	mov	rdx, r14
	sub	rdx, qword ptr [rip + xt_arena]
	shr	rdx, 12
	mov	rcx, qword ptr [rip + xt_amap]
	mov	eax, dword ptr [rcx + 4*rdx]
	test	eax, eax
	js	.LBB74_95
# %bb.82:
	lea	rdi, [rcx + 4*rdx]
	mov	rcx, qword ptr [rip + xt_atop]
	lea	rsi, [rdx + 1]
	mov	r12d, 1
	cmp	rsi, rcx
	jae	.LBB74_87
# %bb.83:
	sub	rcx, rdx
	.p2align	4, 0x90
.LBB74_84:                              # =>This Inner Loop Header: Depth=1
	cmp	dword ptr [rdi + 4*r12], eax
	jne	.LBB74_87
# %bb.85:                               #   in Loop: Header=BB74_84 Depth=1
	inc	r12
	cmp	rcx, r12
	jne	.LBB74_84
# %bb.86:
	mov	r12, rcx
.LBB74_87:
	test	r12, r12
	je	.LBB74_89
# %bb.88:
	lea	rdx, [4*r12]
	xor	esi, esi
	call	memset@PLT
.LBB74_89:
	mov	qword ptr [rbx - 32], r12
	lea	rax, [rip + xt_aruns]
	jmp	.LBB74_100
.LBB74_95:
	and	eax, 2147483647
	cmp	eax, 17
	jb	.LBB74_98
# %bb.96:
	mov	edx, 16
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB74_97:                              # =>This Inner Loop Header: Depth=1
	add	rdx, rdx
	inc	rcx
	cmp	rdx, rax
	jb	.LBB74_97
	jmp	.LBB74_99
.LBB74_98:
	xor	ecx, ecx
.LBB74_99:
	lea	rax, [rip + xt_afree]
	lea	rax, [rax + 8*rcx]
.LBB74_100:
	mov	rcx, qword ptr [rax]
	mov	qword ptr [r14], rcx
	mov	qword ptr [rax], r14
	cmp	dword ptr [r15], 0
	je	.LBB74_102
# %bb.101:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB74_102:
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.Lfunc_end74:
	.size	_xtc_dealloc, .Lfunc_end74-_xtc_dealloc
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
.Lfunc_end75:
	.size	_xtc_retain_tagged_regs, .Lfunc_end75-_xtc_retain_tagged_regs
                                        # -- End function
	.globl	_xtc_weak_zero_for              # -- Begin function _xtc_weak_zero_for
	.p2align	4, 0x90
	.type	_xtc_weak_zero_for,@function
_xtc_weak_zero_for:                     # @_xtc_weak_zero_for
# %bb.0:
	test	rdi, rdi
	je	.LBB76_27
# %bb.1:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB76_4
	.p2align	4, 0x90
.LBB76_2:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB76_3 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB76_4
.LBB76_3:                               #   Parent Loop BB76_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB76_3
	jmp	.LBB76_2
.LBB76_4:
	mov	edx, dword ptr [rdi - 8]
	mov	cl, 1
	cmp	edx, 1481920322
	je	.LBB76_14
# %bb.5:
	cmp	edx, 1481920335
	jne	.LBB76_19
# %bb.6:
	mov	rdx, qword ptr [rip + xt_wtab_cap]
	test	rdx, rdx
	je	.LBB76_16
# %bb.7:
	mov	rsi, rdi
	shr	rsi, 3
	mov	r8, rdi
	shr	r8, 20
	xor	r8, rsi
	mov	r9d, 3982152891
	imul	r9, r8
	mov	rsi, r9
	shr	rsi, 11
	xor	rsi, r9
	dec	rdx
	and	rsi, rdx
	mov	r9, qword ptr [rip + xt_wtab]
                                        # implicit-def: $r8
	jmp	.LBB76_10
	.p2align	4, 0x90
.LBB76_8:                               #   in Loop: Header=BB76_10 Depth=1
	add	r11, r9
	xor	r10d, r10d
	mov	r8, r11
.LBB76_9:                               #   in Loop: Header=BB76_10 Depth=1
	test	r10b, r10b
	je	.LBB76_17
.LBB76_10:                              # =>This Inner Loop Header: Depth=1
	mov	r11, rsi
	shl	r11, 4
	mov	r10, qword ptr [r9 + r11]
	cmp	r10, rdi
	je	.LBB76_8
# %bb.11:                               #   in Loop: Header=BB76_10 Depth=1
	test	r10, r10
	je	.LBB76_13
# %bb.12:                               #   in Loop: Header=BB76_10 Depth=1
	inc	rsi
	and	rsi, rdx
	mov	r10b, 1
	jmp	.LBB76_9
	.p2align	4, 0x90
.LBB76_13:                              #   in Loop: Header=BB76_10 Depth=1
	xor	r8d, r8d
	xor	r10d, r10d
	jmp	.LBB76_9
.LBB76_14:
	add	rdi, -16
	test	rdi, rdi
	jne	.LBB76_20
	jmp	.LBB76_25
.LBB76_16:
	xor	r8d, r8d
.LBB76_17:
	test	r8, r8
	je	.LBB76_19
# %bb.18:
	mov	rdi, qword ptr [r8 + 8]
	mov	qword ptr [r8], 1
	mov	qword ptr [r8 + 8], 0
	dec	qword ptr [rip + xt_wtab_n]
	xor	ecx, ecx
	test	rdi, rdi
	jne	.LBB76_20
	jmp	.LBB76_25
.LBB76_19:
	xor	edi, edi
	test	rdi, rdi
	je	.LBB76_25
.LBB76_20:
	mov	rdx, qword ptr [rdi]
	test	rdx, rdx
	je	.LBB76_23
# %bb.21:
	xorps	xmm0, xmm0
	.p2align	4, 0x90
.LBB76_22:                              # =>This Inner Loop Header: Depth=1
	mov	rsi, qword ptr [rdx - 8]
	movups	xmmword ptr [rdx - 16], xmm0
	mov	qword ptr [rdx], 0
	mov	rdx, rsi
	test	rsi, rsi
	jne	.LBB76_22
.LBB76_23:
	mov	qword ptr [rdi], 0
	test	cl, cl
	jne	.LBB76_25
# %bb.24:
	mov	rcx, qword ptr [rip + xt_wcell_free]
	mov	qword ptr [rdi], rcx
	mov	qword ptr [rip + xt_wcell_free], rdi
.LBB76_25:
	cmp	dword ptr [rax], 0
	je	.LBB76_27
# %bb.26:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB76_27:
	ret
.Lfunc_end76:
	.size	_xtc_weak_zero_for, .Lfunc_end76-_xtc_weak_zero_for
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function xt_cf_keep
.LCPI77_0:
	.zero	16
	.text
	.globl	xt_cf_keep
	.p2align	4, 0x90
	.type	xt_cf_keep,@function
xt_cf_keep:                             # @xt_cf_keep
# %bb.0:
	xor	ecx, ecx
	cmp	byte ptr [rip + xt_cf_on], 1
	jne	.LBB77_37
# %bb.1:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	sub	rsp, 64
	mov	rax, qword ptr [rdi - 16]
	cmp	rax, 63
	ja	.LBB77_3
# %bb.2:
	shl	rax, 4
	or	rax, 8
	jmp	.LBB77_4
.LBB77_3:
	lea	rax, [rdi - 16]
	mov	rbx, rdi
	mov	rdi, rax
	call	malloc_usable_size@PLT
	mov	rdi, rbx
	add	rax, -8
.LBB77_4:
	xor	ecx, ecx
	mov	rdx, rax
	sub	rdx, 8
	mov	ebx, 0
	cmovae	rbx, rdx
	mov	rdx, qword ptr [rip + xt_cf_cap]
	shr	rdx, 2
	cmp	rbx, rdx
	ja	.LBB77_36
# %bb.5:
	lea	r15, [rdi - 8]
	cmp	rax, 9
	jb	.LBB77_7
# %bb.6:
	mov	esi, 165
	mov	rdx, rbx
	call	memset@PLT
.LBB77_7:
	mov	dword ptr [r15], 1481920324
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	je	.LBB77_10
# %bb.8:
	mov	r14, rsp
	.p2align	4, 0x90
.LBB77_9:                               # =>This Inner Loop Header: Depth=1
	xorps	xmm0, xmm0
	movaps	xmmword ptr [rsp], xmm0
	mov	rdi, r14
	xor	esi, esi
	call	nanosleep@PLT
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	jne	.LBB77_9
.LBB77_10:
	mov	eax, dword ptr [rip + xt_cf_at]
	lea	ecx, [rax + 1]
	mov	dword ptr [rip + xt_cf_at], ecx
	movzx	edi, ax
	mov	ecx, edi
	lea	rdx, [rip + xt_cf_blk]
	mov	rcx, qword ptr [rdx + 8*rcx]
	test	rcx, rcx
	je	.LBB77_12
# %bb.11:
	mov	qword ptr [rsp], rcx
	lea	rcx, [rip + xt_cf_len]
	mov	rcx, qword ptr [rcx + 8*rdi]
	sub	qword ptr [rip + xt_cf_held], rcx
	mov	ecx, 1
	jmp	.LBB77_13
.LBB77_12:
	xor	ecx, ecx
.LBB77_13:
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
	jbe	.LBB77_20
# %bb.14:
	mov	r8d, 1
	.p2align	4, 0x90
.LBB77_15:                              # =>This Inner Loop Header: Depth=1
	lea	r9d, [rax + r8]
	movzx	r9d, r9w
	mov	r10, qword ptr [rdx + 8*r9]
	test	r10, r10
	je	.LBB77_17
# %bb.16:                               #   in Loop: Header=BB77_15 Depth=1
	movsxd	r11, ecx
	inc	ecx
	mov	qword ptr [rsp + 8*r11], r10
	shl	r9d, 3
	sub	rbx, qword ptr [r9 + rsi]
	mov	qword ptr [rip + xt_cf_held], rbx
	mov	qword ptr [r9 + rdx], 0
.LBB77_17:                              #   in Loop: Header=BB77_15 Depth=1
	cmp	rbx, rdi
	jbe	.LBB77_20
# %bb.18:                               #   in Loop: Header=BB77_15 Depth=1
	cmp	ecx, 7
	jg	.LBB77_20
# %bb.19:                               #   in Loop: Header=BB77_15 Depth=1
	lea	r9d, [r8 + 1]
	cmp	r8d, 65535
	mov	r8d, r9d
	jb	.LBB77_15
.LBB77_20:
	mov	dword ptr [rip + xt_cf_lk], 0
	test	ecx, ecx
	jle	.LBB77_35
# %bb.21:
	mov	ebx, ecx
	xor	r14d, r14d
	mov	r15, qword ptr [rip + _xt_threads_active@GOTPCREL]
	lea	r12, [rip + xt_cache_n]
	lea	r13, [rip + xt_cache]
	jmp	.LBB77_24
	.p2align	4, 0x90
.LBB77_22:                              #   in Loop: Header=BB77_24 Depth=1
	call	free@PLT
.LBB77_23:                              #   in Loop: Header=BB77_24 Depth=1
	inc	r14
	cmp	r14, rbx
	je	.LBB77_35
.LBB77_24:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB77_27 Depth 2
                                        #       Child Loop BB77_28 Depth 3
	mov	rdi, qword ptr [rsp + 8*r14]
	test	rdi, rdi
	je	.LBB77_23
# %bb.25:                               #   in Loop: Header=BB77_24 Depth=1
	mov	rax, qword ptr [rdi - 8]
	add	rdi, -8
	cmp	rax, 64
	jae	.LBB77_22
# %bb.26:                               #   in Loop: Header=BB77_24 Depth=1
	cmp	dword ptr [r15], 0
	je	.LBB77_29
	.p2align	4, 0x90
.LBB77_27:                              #   Parent Loop BB77_24 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB77_28 Depth 3
	mov	ecx, 1
	xchg	dword ptr [rip + xt_alloc_spin], ecx
	test	ecx, ecx
	je	.LBB77_29
.LBB77_28:                              #   Parent Loop BB77_24 Depth=1
                                        #     Parent Loop BB77_27 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	ecx, dword ptr [rip + xt_alloc_spin]
	test	ecx, ecx
	jne	.LBB77_28
	jmp	.LBB77_27
	.p2align	4, 0x90
.LBB77_29:                              #   in Loop: Header=BB77_24 Depth=1
	mov	ecx, dword ptr [r12 + 4*rax]
	cmp	ecx, 64
	jb	.LBB77_33
# %bb.30:                               #   in Loop: Header=BB77_24 Depth=1
	cmp	dword ptr [r15], 0
	je	.LBB77_22
# %bb.31:                               #   in Loop: Header=BB77_24 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB77_22
.LBB77_33:                              #   in Loop: Header=BB77_24 Depth=1
	mov	rdx, qword ptr [r13 + 8*rax]
	mov	qword ptr [rdi], rdx
	mov	qword ptr [r13 + 8*rax], rdi
	inc	ecx
	mov	dword ptr [r12 + 4*rax], ecx
	cmp	dword ptr [r15], 0
	je	.LBB77_23
# %bb.34:                               #   in Loop: Header=BB77_24 Depth=1
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB77_23
.LBB77_35:
	mov	ecx, 1
.LBB77_36:
	add	rsp, 64
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
.LBB77_37:
	mov	eax, ecx
	ret
.Lfunc_end77:
	.size	xt_cf_keep, .Lfunc_end77-xt_cf_keep
                                        # -- End function
	.globl	_xtc_weak_unregister            # -- Begin function _xtc_weak_unregister
	.p2align	4, 0x90
	.type	_xtc_weak_unregister,@function
_xtc_weak_unregister:                   # @_xtc_weak_unregister
# %bb.0:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB78_3
	.p2align	4, 0x90
.LBB78_1:                               # =>This Loop Header: Depth=1
                                        #     Child Loop BB78_2 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB78_3
.LBB78_2:                               #   Parent Loop BB78_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB78_2
	jmp	.LBB78_1
.LBB78_3:
	mov	rcx, qword ptr [rdi - 16]
	test	rcx, rcx
	je	.LBB78_8
# %bb.4:
	lea	rdx, [rdi - 16]
	cmp	qword ptr [rcx], rdi
	jne	.LBB78_7
# %bb.5:
	mov	rsi, qword ptr [rdi - 8]
	mov	qword ptr [rcx], rsi
	test	rsi, rsi
	je	.LBB78_7
# %bb.6:
	mov	qword ptr [rsi - 16], rcx
.LBB78_7:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rdx], xmm0
.LBB78_8:
	cmp	dword ptr [rax], 0
	je	.LBB78_10
# %bb.9:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB78_10:
	ret
.Lfunc_end78:
	.size	_xtc_weak_unregister, .Lfunc_end78-_xtc_weak_unregister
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
.Lfunc_end79:
	.size	_xtc_fwd_init, .Lfunc_end79-_xtc_fwd_init
                                        # -- End function
	.globl	_xtc_fwd_init_n                 # -- Begin function _xtc_fwd_init_n
	.p2align	4, 0x90
	.type	_xtc_fwd_init_n,@function
_xtc_fwd_init_n:                        # @_xtc_fwd_init_n
# %bb.0:
	test	rsi, rsi
	je	.LBB80_3
# %bb.1:
	mov	eax, edi
	sub	eax, ecx
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB80_2:                               # =>This Inner Loop Header: Depth=1
	lea	r8d, [rax + rcx]
	mov	dword ptr [rdi + rcx - 8], r8d
	mov	dword ptr [rdi + rcx - 4], -1073692672
	add	rcx, rdx
	dec	rsi
	jne	.LBB80_2
.LBB80_3:
	ret
.Lfunc_end80:
	.size	_xtc_fwd_init_n, .Lfunc_end80-_xtc_fwd_init_n
                                        # -- End function
	.globl	_xtc_weak_register              # -- Begin function _xtc_weak_register
	.p2align	4, 0x90
	.type	_xtc_weak_register,@function
_xtc_weak_register:                     # @_xtc_weak_register
# %bb.0:
	push	r15
	push	r14
	push	r12
	push	rbx
	push	rax
	test	rsi, rsi
	je	.LBB81_4
# %bb.1:
	mov	rcx, qword ptr [rip + xt_arena]
	test	rcx, rcx
	je	.LBB81_5
# %bb.2:
	cmp	rcx, rsi
	ja	.LBB81_5
# %bb.6:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, rcx
	cmp	rax, rsi
	jbe	.LBB81_5
# %bb.7:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB81_5
# %bb.8:
	test	r8d, r8d
	js	.LBB81_12
# %bb.9:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	test	r8, r8
	jne	.LBB81_13
	jmp	.LBB81_37
.LBB81_5:
	xor	r8d, r8d
	test	r8, r8
	je	.LBB81_37
.LBB81_13:
	test	rcx, rcx
	je	.LBB81_16
# %bb.14:
	cmp	rcx, rsi
	ja	.LBB81_16
# %bb.17:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, rcx
	cmp	rax, rsi
	jbe	.LBB81_16
# %bb.18:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB81_16
# %bb.19:
	test	r8d, r8d
	js	.LBB81_23
# %bb.20:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	jmp	.LBB81_24
.LBB81_4:
	xor	esi, esi
	jmp	.LBB81_37
.LBB81_16:
	xor	r8d, r8d
.LBB81_24:
	add	r8, 40
	cmp	r8, rsi
	je	.LBB81_37
# %bb.25:
	test	rcx, rcx
	je	.LBB81_28
# %bb.26:
	cmp	rcx, rsi
	ja	.LBB81_28
# %bb.29:
	mov	rax, qword ptr [rip + xt_aspan]
	add	rax, rcx
	cmp	rax, rsi
	jbe	.LBB81_28
# %bb.30:
	mov	rdx, rsi
	sub	rdx, rcx
	mov	rax, qword ptr [rip + xt_amap]
	mov	r8, rdx
	shr	r8, 12
	mov	r8d, dword ptr [rax + 4*r8]
	test	r8, r8
	je	.LBB81_28
# %bb.31:
	test	r8d, r8d
	js	.LBB81_35
# %bb.32:
	dec	r8d
	shl	r8, 12
	add	r8, rcx
	jmp	.LBB81_36
.LBB81_28:
	xor	r8d, r8d
.LBB81_36:
	lea	rsi, [r8 + 40]
	test	r8, r8
	cmove	rsi, r8
.LBB81_37:
	cmp	rsi, 65536
	jb	.LBB81_45
# %bb.38:
	cmp	dword ptr [rsi - 4], -1073741824
	jb	.LBB81_45
# %bb.39:
	mov	eax, 256
                                        # implicit-def: $rcx
	jmp	.LBB81_40
	.p2align	4, 0x90
.LBB81_42:                              #   in Loop: Header=BB81_40 Depth=1
	mov	rcx, rsi
	cmp	edx, -1073741825
	jbe	.LBB81_44
.LBB81_43:                              #   in Loop: Header=BB81_40 Depth=1
	dec	eax
	je	.LBB81_45
.LBB81_40:                              # =>This Inner Loop Header: Depth=1
	mov	edx, dword ptr [rsi - 4]
	cmp	edx, -1073741824
	jb	.LBB81_42
# %bb.41:                               #   in Loop: Header=BB81_40 Depth=1
	mov	r8d, dword ptr [rsi - 8]
	sub	rsi, r8
	cmp	edx, -1073741825
	ja	.LBB81_43
.LBB81_44:
	mov	rsi, rcx
.LBB81_45:
	mov	r14, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r14], 0
	je	.LBB81_48
	.p2align	4, 0x90
.LBB81_46:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB81_47 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB81_48
.LBB81_47:                              #   Parent Loop BB81_46 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB81_47
	jmp	.LBB81_46
.LBB81_48:
	mov	rax, qword ptr [rdi - 16]
	test	rax, rax
	je	.LBB81_53
# %bb.49:
	lea	rcx, [rdi - 16]
	cmp	qword ptr [rax], rdi
	jne	.LBB81_52
# %bb.50:
	mov	rdx, qword ptr [rdi - 8]
	mov	qword ptr [rax], rdx
	test	rdx, rdx
	je	.LBB81_52
# %bb.51:
	mov	qword ptr [rdx - 16], rax
.LBB81_52:
	xorps	xmm0, xmm0
	movups	xmmword ptr [rcx], xmm0
.LBB81_53:
	test	rsi, rsi
	je	.LBB81_56
# %bb.54:
	mov	eax, dword ptr [rsi - 8]
	cmp	eax, 1481920322
	jne	.LBB81_57
# %bb.55:
	add	rsi, -16
	test	rsi, rsi
	jne	.LBB81_80
	jmp	.LBB81_83
.LBB81_57:
	mov	ecx, eax
	and	ecx, -2
	cmp	ecx, 1481920334
	jne	.LBB81_56
# %bb.58:
	cmp	eax, 1481920335
	jne	.LBB81_68
# %bb.59:
	mov	rax, qword ptr [rip + xt_wtab_cap]
	test	rax, rax
	je	.LBB81_71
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
	jmp	.LBB81_63
	.p2align	4, 0x90
.LBB81_61:                              #   in Loop: Header=BB81_63 Depth=1
	add	r10, r8
	xor	r9d, r9d
	mov	rdx, r10
.LBB81_62:                              #   in Loop: Header=BB81_63 Depth=1
	test	r9b, r9b
	je	.LBB81_69
.LBB81_63:                              # =>This Inner Loop Header: Depth=1
	mov	r10, rcx
	shl	r10, 4
	mov	r9, qword ptr [r8 + r10]
	cmp	r9, rsi
	je	.LBB81_61
# %bb.64:                               #   in Loop: Header=BB81_63 Depth=1
	test	r9, r9
	je	.LBB81_66
# %bb.65:                               #   in Loop: Header=BB81_63 Depth=1
	inc	rcx
	and	rcx, rax
	mov	r9b, 1
	jmp	.LBB81_62
	.p2align	4, 0x90
.LBB81_66:                              #   in Loop: Header=BB81_63 Depth=1
	xor	edx, edx
	xor	r9d, r9d
	jmp	.LBB81_62
.LBB81_56:
	xor	esi, esi
	test	rsi, rsi
	je	.LBB81_83
.LBB81_80:
	mov	rax, qword ptr [rsi]
	mov	qword ptr [rdi - 16], rsi
	mov	qword ptr [rdi - 8], rax
	test	rax, rax
	je	.LBB81_82
# %bb.81:
	lea	rcx, [rdi - 8]
	mov	qword ptr [rax - 16], rcx
.LBB81_82:
	mov	qword ptr [rsi], rdi
.LBB81_83:
	cmp	dword ptr [r14], 0
	je	.LBB81_85
# %bb.84:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB81_85:
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
	ret
.LBB81_68:
	xor	edx, edx
.LBB81_69:
	test	rdx, rdx
	je	.LBB81_72
.LBB81_70:
	mov	rsi, qword ptr [rdx + 8]
	test	rsi, rsi
	jne	.LBB81_80
	jmp	.LBB81_83
.LBB81_71:
	xor	edx, edx
	test	rdx, rdx
	jne	.LBB81_70
.LBB81_72:
	mov	r15, rdi
	cmp	qword ptr [rip + xt_wcell_free], 0
	jne	.LBB81_79
# %bb.73:
	mov	rbx, rsi
	mov	edi, 1
	mov	esi, 4104
	call	calloc@PLT
	test	rax, rax
	je	.LBB81_75
# %bb.74:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB81_76
.LBB81_12:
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
	jne	.LBB81_13
	jmp	.LBB81_37
.LBB81_23:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	mov	r8, rsi
	sub	r8, rdx
	jmp	.LBB81_24
.LBB81_35:
	and	r8d, 2147483647
	and	rdx, -4096
	add	rdx, rcx
	mov	rax, rsi
	sub	rax, rdx
	xor	edx, edx
	div	r8
	sub	rsi, rdx
	mov	r8, rsi
	jmp	.LBB81_36
.LBB81_75:
	xor	eax, eax
.LBB81_76:
	lea	rcx, [rax + 8]
	mov	edx, 511
	mov	rsi, rbx
	.p2align	4, 0x90
.LBB81_77:                              # =>This Inner Loop Header: Depth=1
	mov	qword ptr [rcx - 8], rcx
	add	rcx, 8
	dec	rdx
	jne	.LBB81_77
# %bb.78:
	mov	qword ptr [rax + 4088], 0
	mov	qword ptr [rip + xt_wcell_free], rax
.LBB81_79:
	mov	rbx, qword ptr [rip + xt_wcell_free]
	mov	rax, qword ptr [rbx]
	mov	qword ptr [rip + xt_wcell_free], rax
	mov	qword ptr [rbx], 0
	mov	rdi, rsi
	mov	r12, rsi
	mov	rsi, rbx
	call	xt_wtab_put
	mov	rsi, rbx
	mov	dword ptr [r12 - 8], 1481920335
	mov	rdi, r15
	test	rsi, rsi
	jne	.LBB81_80
	jmp	.LBB81_83
.Lfunc_end81:
	.size	_xtc_weak_register, .Lfunc_end81-_xtc_weak_register
                                        # -- End function
	.globl	_xtc_weak_load                  # -- Begin function _xtc_weak_load
	.p2align	4, 0x90
	.type	_xtc_weak_load,@function
_xtc_weak_load:                         # @_xtc_weak_load
# %bb.0:
	mov	rax, qword ptr [rdi]
	ret
.Lfunc_end82:
	.size	_xtc_weak_load, .Lfunc_end82-_xtc_weak_load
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
.Lfunc_end83:
	.size	srandom, .Lfunc_end83-srandom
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
.Lfunc_end84:
	.size	random, .Lfunc_end84-random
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
.Lfunc_end85:
	.size	_xt_srand, .Lfunc_end85-_xt_srand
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
.Lfunc_end86:
	.size	_xt_rand_u32, .Lfunc_end86-_xt_rand_u32
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function _xt_rand_f
.LCPI87_0:
	.long	0x30000000                      # float 4.65661287E-10
.LCPI87_1:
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
	mulss	xmm0, dword ptr [rip + .LCPI87_0]
	movss	xmm1, dword ptr [rip + .LCPI87_1] # xmm1 = [5.0E-1,0.0E+0,0.0E+0,0.0E+0]
	mulss	xmm0, xmm1
	addss	xmm0, xmm1
	ret
.Lfunc_end87:
	.size	_xt_rand_f, .Lfunc_end87-_xt_rand_f
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_rand_d
.LCPI88_0:
	.quad	0x3e00000000000000              # double 4.6566128730773926E-10
.LCPI88_1:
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
	mulsd	xmm0, qword ptr [rip + .LCPI88_0]
	movsd	xmm1, qword ptr [rip + .LCPI88_1] # xmm1 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, xmm1
	ret
.Lfunc_end88:
	.size	_xt_rand_d, .Lfunc_end88-_xt_rand_d
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_reset
.LCPI89_0:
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
	call	clock_gettime@PLT
	cvtsi2sd	xmm0, qword ptr [rsp]
	cvtsi2sd	xmm1, qword ptr [rsp + 8]
	mulsd	xmm1, qword ptr [rip + .LCPI89_0]
	addsd	xmm1, xmm0
	movsd	qword ptr [rip + xt_clk_origin], xmm1
	add	rsp, 24
	ret
.Lfunc_end89:
	.size	_xt_clk_reset, .Lfunc_end89-_xt_clk_reset
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_ticks
.LCPI90_0:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI90_1:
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
	call	clock_gettime@PLT
	cvtsi2sd	xmm0, qword ptr [rsp]
	cvtsi2sd	xmm1, qword ptr [rsp + 8]
	mulsd	xmm1, qword ptr [rip + .LCPI90_0]
	addsd	xmm1, xmm0
	subsd	xmm1, qword ptr [rip + xt_clk_origin]
	mulsd	xmm1, qword ptr [rip + .LCPI90_1]
	cvttsd2si	rax, xmm1
                                        # kill: def $eax killed $eax killed $rax
	add	rsp, 24
	ret
.Lfunc_end90:
	.size	_xt_clk_ticks, .Lfunc_end90-_xt_clk_ticks
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xt_clk_delay
.LCPI91_0:
	.quad	0x404e000000000000              # double 60
.LCPI91_1:
	.quad	0x41cdcd6500000000              # double 1.0E+9
.LCPI91_2:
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
	divsd	xmm0, qword ptr [rip + .LCPI91_0]
	mulsd	xmm0, qword ptr [rip + .LCPI91_1]
	cvttsd2si	rax, xmm0
	mov	rcx, rax
	sar	rcx, 63
	subsd	xmm0, qword ptr [rip + .LCPI91_2]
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
	call	nanosleep@PLT
	add	rsp, 24
	ret
.Lfunc_end91:
	.size	_xt_clk_delay, .Lfunc_end91-_xt_clk_delay
                                        # -- End function
	.globl	_xtc_bank                       # -- Begin function _xtc_bank
	.p2align	4, 0x90
	.type	_xtc_bank,@function
_xtc_bank:                              # @_xtc_bank
# %bb.0:
	cmp	dil, 1
	jbe	.LBB92_2
# %bb.1:
	xor	eax, eax
	ret
.LBB92_2:
	push	rbx
	movzx	eax, dil
	shl	eax, 11
	lea	rcx, [rip + xt_bank_regions]
	add	rcx, rax
	movzx	eax, sil
	lea	rbx, [rcx + 8*rax]
	cmp	qword ptr [rcx + 8*rax], 0
	jne	.LBB92_7
# %bb.3:
	mov	edi, 1
	mov	esi, 12296
	call	calloc@PLT
	test	rax, rax
	je	.LBB92_4
# %bb.5:
	mov	qword ptr [rax], 64
	add	rax, 8
	jmp	.LBB92_6
.LBB92_4:
	xor	eax, eax
.LBB92_6:
	mov	qword ptr [rbx], rax
.LBB92_7:
	mov	rax, qword ptr [rbx]
	pop	rbx
	ret
.Lfunc_end92:
	.size	_xtc_bank, .Lfunc_end92-_xtc_bank
                                        # -- End function
	.globl	_xt_threads_multi               # -- Begin function _xt_threads_multi
	.p2align	4, 0x90
	.type	_xt_threads_multi,@function
_xt_threads_multi:                      # @_xt_threads_multi
# %bb.0:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	mov	eax, dword ptr [rax]
	ret
.Lfunc_end93:
	.size	_xt_threads_multi, .Lfunc_end93-_xt_threads_multi
                                        # -- End function
	.globl	_xt_thread_create               # -- Begin function _xt_thread_create
	.p2align	4, 0x90
	.type	_xt_thread_create,@function
_xt_thread_create:                      # @_xt_thread_create
# %bb.0:
	push	r15
	push	r14
	push	r12
	push	rbx
	push	rax
	test	rdi, rdi
	je	.LBB94_4
# %bb.1:
	mov	r15, rsi
	mov	r12, rdi
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	mov	dword ptr [rax], 1
	mov	edi, 16
	call	malloc@PLT
	mov	r14, rax
	mov	edi, 8
	call	malloc@PLT
	mov	rbx, rax
	test	r14, r14
	sete	al
	test	rbx, rbx
	sete	cl
	or	cl, al
	jne	.LBB94_3
# %bb.2:
	mov	qword ptr [r14], r12
	mov	qword ptr [r14 + 8], r15
	lea	rdx, [rip + xt_gthread_entry]
	mov	rdi, rbx
	xor	esi, esi
	mov	rcx, r14
	call	pthread_create@PLT
	test	eax, eax
	je	.LBB94_5
.LBB94_3:
	mov	rdi, r14
	call	free@PLT
	mov	rdi, rbx
	call	free@PLT
.LBB94_4:
	xor	ebx, ebx
.LBB94_5:
	mov	rax, rbx
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
	ret
.Lfunc_end94:
	.size	_xt_thread_create, .Lfunc_end94-_xt_thread_create
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_gthread_entry
	.type	xt_gthread_entry,@function
xt_gthread_entry:                       # @xt_gthread_entry
# %bb.0:
	push	r14
	push	rbx
	push	rax
	mov	r14, qword ptr [rdi]
	mov	rbx, qword ptr [rdi + 8]
	call	free@PLT
	test	r14, r14
	je	.LBB95_2
# %bb.1:
	mov	rdi, rbx
	call	r14
.LBB95_2:
	xor	eax, eax
	add	rsp, 8
	pop	rbx
	pop	r14
	ret
.Lfunc_end95:
	.size	xt_gthread_entry, .Lfunc_end95-xt_gthread_entry
                                        # -- End function
	.globl	_xt_thread_join                 # -- Begin function _xt_thread_join
	.p2align	4, 0x90
	.type	_xt_thread_join,@function
_xt_thread_join:                        # @_xt_thread_join
# %bb.0:
	test	rdi, rdi
	je	.LBB96_1
# %bb.2:
	push	rbp
	push	rbx
	push	rax
	mov	qword ptr [rsp], 0
	mov	rax, qword ptr [rdi]
	mov	rsi, rsp
	mov	rbx, rdi
	mov	rdi, rax
	call	pthread_join@PLT
	mov	ebp, eax
	mov	rdi, rbx
	call	free@PLT
	xor	eax, eax
	neg	ebp
	sbb	eax, eax
	add	rsp, 8
	pop	rbx
	pop	rbp
	ret
.LBB96_1:
	mov	eax, -1
	ret
.Lfunc_end96:
	.size	_xt_thread_join, .Lfunc_end96-_xt_thread_join
                                        # -- End function
	.globl	_xt_thread_detach               # -- Begin function _xt_thread_detach
	.p2align	4, 0x90
	.type	_xt_thread_detach,@function
_xt_thread_detach:                      # @_xt_thread_detach
# %bb.0:
	test	rdi, rdi
	je	.LBB97_1
# %bb.2:
	push	rbx
	mov	rax, qword ptr [rdi]
	mov	rbx, rdi
	mov	rdi, rax
	call	pthread_detach@PLT
	mov	rdi, rbx
	pop	rbx
	jmp	free@PLT                        # TAILCALL
.LBB97_1:
	ret
.Lfunc_end97:
	.size	_xt_thread_detach, .Lfunc_end97-_xt_thread_detach
                                        # -- End function
	.globl	_xt_thread_yield                # -- Begin function _xt_thread_yield
	.p2align	4, 0x90
	.type	_xt_thread_yield,@function
_xt_thread_yield:                       # @_xt_thread_yield
# %bb.0:
	jmp	sched_yield@PLT                 # TAILCALL
.Lfunc_end98:
	.size	_xt_thread_yield, .Lfunc_end98-_xt_thread_yield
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
	call	nanosleep@PLT
	add	rsp, 24
	ret
.Lfunc_end99:
	.size	_xt_thread_sleep_ms, .Lfunc_end99-_xt_thread_sleep_ms
                                        # -- End function
	.globl	_xt_thread_self_id              # -- Begin function _xt_thread_self_id
	.p2align	4, 0x90
	.type	_xt_thread_self_id,@function
_xt_thread_self_id:                     # @_xt_thread_self_id
# %bb.0:
	push	rax
	call	pthread_self@PLT
	mov	rcx, rax
	shr	rcx, 4
	shr	rax, 32
	xor	eax, ecx
                                        # kill: def $eax killed $eax killed $rax
	pop	rcx
	ret
.Lfunc_end100:
	.size	_xt_thread_self_id, .Lfunc_end100-_xt_thread_self_id
                                        # -- End function
	.globl	_xt_thread_cpu_count            # -- Begin function _xt_thread_cpu_count
	.p2align	4, 0x90
	.type	_xt_thread_cpu_count,@function
_xt_thread_cpu_count:                   # @_xt_thread_cpu_count
# %bb.0:
	push	rax
	mov	edi, 84
	call	sysconf@PLT
	test	rax, rax
	mov	ecx, 1
	cmovle	eax, ecx
                                        # kill: def $eax killed $eax killed $rax
	pop	rcx
	ret
.Lfunc_end101:
	.size	_xt_thread_cpu_count, .Lfunc_end101-_xt_thread_cpu_count
                                        # -- End function
	.globl	_xt_mutex_new                   # -- Begin function _xt_mutex_new
	.p2align	4, 0x90
	.type	_xt_mutex_new,@function
_xt_mutex_new:                          # @_xt_mutex_new
# %bb.0:
	push	rbx
	mov	edi, 40
	call	malloc@PLT
	test	rax, rax
	je	.LBB102_4
# %bb.1:
	mov	rbx, rax
	mov	rdi, rax
	xor	esi, esi
	call	pthread_mutex_init@PLT
	test	eax, eax
	je	.LBB102_2
# %bb.3:
	mov	rdi, rbx
	call	free@PLT
	xor	eax, eax
.LBB102_4:
	pop	rbx
	ret
.LBB102_2:
	mov	rax, rbx
	pop	rbx
	ret
.Lfunc_end102:
	.size	_xt_mutex_new, .Lfunc_end102-_xt_mutex_new
                                        # -- End function
	.globl	_xt_mutex_free                  # -- Begin function _xt_mutex_free
	.p2align	4, 0x90
	.type	_xt_mutex_free,@function
_xt_mutex_free:                         # @_xt_mutex_free
# %bb.0:
	test	rdi, rdi
	je	.LBB103_1
# %bb.2:
	push	rbx
	mov	rbx, rdi
	call	pthread_mutex_destroy@PLT
	mov	rdi, rbx
	pop	rbx
	jmp	free@PLT                        # TAILCALL
.LBB103_1:
	ret
.Lfunc_end103:
	.size	_xt_mutex_free, .Lfunc_end103-_xt_mutex_free
                                        # -- End function
	.globl	_xt_mutex_lock                  # -- Begin function _xt_mutex_lock
	.p2align	4, 0x90
	.type	_xt_mutex_lock,@function
_xt_mutex_lock:                         # @_xt_mutex_lock
# %bb.0:
	test	rdi, rdi
	jne	pthread_mutex_lock@PLT          # TAILCALL
# %bb.1:
	ret
.Lfunc_end104:
	.size	_xt_mutex_lock, .Lfunc_end104-_xt_mutex_lock
                                        # -- End function
	.globl	_xt_mutex_unlock                # -- Begin function _xt_mutex_unlock
	.p2align	4, 0x90
	.type	_xt_mutex_unlock,@function
_xt_mutex_unlock:                       # @_xt_mutex_unlock
# %bb.0:
	test	rdi, rdi
	jne	pthread_mutex_unlock@PLT        # TAILCALL
# %bb.1:
	ret
.Lfunc_end105:
	.size	_xt_mutex_unlock, .Lfunc_end105-_xt_mutex_unlock
                                        # -- End function
	.globl	_xt_mutex_trylock               # -- Begin function _xt_mutex_trylock
	.p2align	4, 0x90
	.type	_xt_mutex_trylock,@function
_xt_mutex_trylock:                      # @_xt_mutex_trylock
# %bb.0:
	test	rdi, rdi
	je	.LBB106_1
# %bb.2:
	push	rax
	call	pthread_mutex_trylock@PLT
	mov	ecx, eax
	xor	eax, eax
	test	ecx, ecx
	sete	al
	add	rsp, 8
	ret
.LBB106_1:
	xor	eax, eax
	ret
.Lfunc_end106:
	.size	_xt_mutex_trylock, .Lfunc_end106-_xt_mutex_trylock
                                        # -- End function
	.globl	_xt_cond_new                    # -- Begin function _xt_cond_new
	.p2align	4, 0x90
	.type	_xt_cond_new,@function
_xt_cond_new:                           # @_xt_cond_new
# %bb.0:
	push	rbx
	mov	edi, 48
	call	malloc@PLT
	test	rax, rax
	je	.LBB107_4
# %bb.1:
	mov	rbx, rax
	mov	rdi, rax
	xor	esi, esi
	call	pthread_cond_init@PLT
	test	eax, eax
	je	.LBB107_2
# %bb.3:
	mov	rdi, rbx
	call	free@PLT
	xor	eax, eax
.LBB107_4:
	pop	rbx
	ret
.LBB107_2:
	mov	rax, rbx
	pop	rbx
	ret
.Lfunc_end107:
	.size	_xt_cond_new, .Lfunc_end107-_xt_cond_new
                                        # -- End function
	.globl	_xt_cond_free                   # -- Begin function _xt_cond_free
	.p2align	4, 0x90
	.type	_xt_cond_free,@function
_xt_cond_free:                          # @_xt_cond_free
# %bb.0:
	test	rdi, rdi
	je	.LBB108_1
# %bb.2:
	push	rbx
	mov	rbx, rdi
	call	pthread_cond_destroy@PLT
	mov	rdi, rbx
	pop	rbx
	jmp	free@PLT                        # TAILCALL
.LBB108_1:
	ret
.Lfunc_end108:
	.size	_xt_cond_free, .Lfunc_end108-_xt_cond_free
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
	je	pthread_cond_wait@PLT           # TAILCALL
# %bb.1:
	ret
.Lfunc_end109:
	.size	_xt_cond_wait, .Lfunc_end109-_xt_cond_wait
                                        # -- End function
	.globl	_xt_cond_signal                 # -- Begin function _xt_cond_signal
	.p2align	4, 0x90
	.type	_xt_cond_signal,@function
_xt_cond_signal:                        # @_xt_cond_signal
# %bb.0:
	test	rdi, rdi
	jne	pthread_cond_signal@PLT         # TAILCALL
# %bb.1:
	ret
.Lfunc_end110:
	.size	_xt_cond_signal, .Lfunc_end110-_xt_cond_signal
                                        # -- End function
	.globl	_xt_cond_broadcast              # -- Begin function _xt_cond_broadcast
	.p2align	4, 0x90
	.type	_xt_cond_broadcast,@function
_xt_cond_broadcast:                     # @_xt_cond_broadcast
# %bb.0:
	test	rdi, rdi
	jne	pthread_cond_broadcast@PLT      # TAILCALL
# %bb.1:
	ret
.Lfunc_end111:
	.size	_xt_cond_broadcast, .Lfunc_end111-_xt_cond_broadcast
                                        # -- End function
	.globl	_xt_sem_new                     # -- Begin function _xt_sem_new
	.p2align	4, 0x90
	.type	_xt_sem_new,@function
_xt_sem_new:                            # @_xt_sem_new
# %bb.0:
	push	rbp
	push	r14
	push	rbx
	mov	ebp, edi
	mov	edi, 96
	call	malloc@PLT
	xor	ebx, ebx
	test	rax, rax
	je	.LBB112_2
# %bb.1:
	mov	rdi, rax
	xor	esi, esi
	mov	r14, rax
	call	pthread_mutex_init@PLT
	mov	rdi, r14
	add	rdi, 40
	xor	esi, esi
	call	pthread_cond_init@PLT
	test	ebp, ebp
	cmovg	ebx, ebp
	mov	dword ptr [r14 + 88], ebx
	mov	rbx, r14
.LBB112_2:
	mov	rax, rbx
	pop	rbx
	pop	r14
	pop	rbp
	ret
.Lfunc_end112:
	.size	_xt_sem_new, .Lfunc_end112-_xt_sem_new
                                        # -- End function
	.globl	_xt_sem_free                    # -- Begin function _xt_sem_free
	.p2align	4, 0x90
	.type	_xt_sem_free,@function
_xt_sem_free:                           # @_xt_sem_free
# %bb.0:
	test	rdi, rdi
	je	.LBB113_1
# %bb.2:
	push	rbx
	lea	rax, [rdi + 40]
	mov	rbx, rdi
	mov	rdi, rax
	call	pthread_cond_destroy@PLT
	mov	rdi, rbx
	call	pthread_mutex_destroy@PLT
	mov	rdi, rbx
	pop	rbx
	jmp	free@PLT                        # TAILCALL
.LBB113_1:
	ret
.Lfunc_end113:
	.size	_xt_sem_free, .Lfunc_end113-_xt_sem_free
                                        # -- End function
	.globl	_xt_sem_wait                    # -- Begin function _xt_sem_wait
	.p2align	4, 0x90
	.type	_xt_sem_wait,@function
_xt_sem_wait:                           # @_xt_sem_wait
# %bb.0:
	test	rdi, rdi
	je	.LBB114_5
# %bb.1:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	call	pthread_mutex_lock@PLT
	mov	eax, dword ptr [rbx + 88]
	test	eax, eax
	jg	.LBB114_4
# %bb.2:
	lea	r14, [rbx + 40]
	.p2align	4, 0x90
.LBB114_3:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, r14
	mov	rsi, rbx
	call	pthread_cond_wait@PLT
	mov	eax, dword ptr [rbx + 88]
	test	eax, eax
	jle	.LBB114_3
.LBB114_4:
	dec	eax
	mov	dword ptr [rbx + 88], eax
	mov	rdi, rbx
	add	rsp, 8
	pop	rbx
	pop	r14
	jmp	pthread_mutex_unlock@PLT        # TAILCALL
.LBB114_5:
	ret
.Lfunc_end114:
	.size	_xt_sem_wait, .Lfunc_end114-_xt_sem_wait
                                        # -- End function
	.globl	_xt_sem_trywait                 # -- Begin function _xt_sem_trywait
	.p2align	4, 0x90
	.type	_xt_sem_trywait,@function
_xt_sem_trywait:                        # @_xt_sem_trywait
# %bb.0:
	push	rbp
	push	rbx
	push	rax
	test	rdi, rdi
	je	.LBB115_1
# %bb.2:
	mov	rbx, rdi
	call	pthread_mutex_lock@PLT
	mov	eax, dword ptr [rbx + 88]
	test	eax, eax
	jle	.LBB115_3
# %bb.4:
	dec	eax
	mov	dword ptr [rbx + 88], eax
	mov	ebp, 1
	jmp	.LBB115_5
.LBB115_1:
	xor	ebp, ebp
	jmp	.LBB115_6
.LBB115_3:
	xor	ebp, ebp
.LBB115_5:
	mov	rdi, rbx
	call	pthread_mutex_unlock@PLT
.LBB115_6:
	mov	eax, ebp
	add	rsp, 8
	pop	rbx
	pop	rbp
	ret
.Lfunc_end115:
	.size	_xt_sem_trywait, .Lfunc_end115-_xt_sem_trywait
                                        # -- End function
	.globl	_xt_sem_post                    # -- Begin function _xt_sem_post
	.p2align	4, 0x90
	.type	_xt_sem_post,@function
_xt_sem_post:                           # @_xt_sem_post
# %bb.0:
	test	rdi, rdi
	je	.LBB116_1
# %bb.2:
	push	rbx
	mov	rbx, rdi
	call	pthread_mutex_lock@PLT
	inc	dword ptr [rbx + 88]
	lea	rdi, [rbx + 40]
	call	pthread_cond_signal@PLT
	mov	rdi, rbx
	pop	rbx
	jmp	pthread_mutex_unlock@PLT        # TAILCALL
.LBB116_1:
	ret
.Lfunc_end116:
	.size	_xt_sem_post, .Lfunc_end116-_xt_sem_post
                                        # -- End function
	.globl	_xt_tls_new                     # -- Begin function _xt_tls_new
	.p2align	4, 0x90
	.type	_xt_tls_new,@function
_xt_tls_new:                            # @_xt_tls_new
# %bb.0:
	push	rbx
	sub	rsp, 16
	xor	ebx, ebx
	lea	rdi, [rsp + 12]
	xor	esi, esi
	call	pthread_key_create@PLT
	neg	eax
	sbb	ebx, ebx
	or	ebx, dword ptr [rsp + 12]
	mov	eax, ebx
	add	rsp, 16
	pop	rbx
	ret
.Lfunc_end117:
	.size	_xt_tls_new, .Lfunc_end117-_xt_tls_new
                                        # -- End function
	.globl	_xt_tls_set                     # -- Begin function _xt_tls_set
	.p2align	4, 0x90
	.type	_xt_tls_set,@function
_xt_tls_set:                            # @_xt_tls_set
# %bb.0:
	cmp	edi, -1
	jne	pthread_setspecific@PLT         # TAILCALL
# %bb.1:
	ret
.Lfunc_end118:
	.size	_xt_tls_set, .Lfunc_end118-_xt_tls_set
                                        # -- End function
	.globl	_xt_tls_get                     # -- Begin function _xt_tls_get
	.p2align	4, 0x90
	.type	_xt_tls_get,@function
_xt_tls_get:                            # @_xt_tls_get
# %bb.0:
	cmp	edi, -1
	jne	pthread_getspecific@PLT         # TAILCALL
# %bb.1:
	xor	eax, eax
	ret
.Lfunc_end119:
	.size	_xt_tls_get, .Lfunc_end119-_xt_tls_get
                                        # -- End function
	.globl	_xtc_warm_busy                  # -- Begin function _xtc_warm_busy
	.p2align	4, 0x90
	.type	_xtc_warm_busy,@function
_xtc_warm_busy:                         # @_xtc_warm_busy
# %bb.0:
	xchg	dword ptr [rip + xt_warm_busy], edi
	ret
.Lfunc_end120:
	.size	_xtc_warm_busy, .Lfunc_end120-_xtc_warm_busy
                                        # -- End function
	.globl	_xtc_on_exit_drain              # -- Begin function _xtc_on_exit_drain
	.p2align	4, 0x90
	.type	_xtc_on_exit_drain,@function
_xtc_on_exit_drain:                     # @_xtc_on_exit_drain
# %bb.0:
	mov	qword ptr [rip + xt_exit_drain_recv], rsi
	mov	qword ptr [rip + xt_exit_drain_code], rdi
	ret
.Lfunc_end121:
	.size	_xtc_on_exit_drain, .Lfunc_end121-_xtc_on_exit_drain
                                        # -- End function
	.globl	_xt_atomic_load_i32             # -- Begin function _xt_atomic_load_i32
	.p2align	4, 0x90
	.type	_xt_atomic_load_i32,@function
_xt_atomic_load_i32:                    # @_xt_atomic_load_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB122_1
# %bb.2:
	mov	eax, dword ptr [rdi]
	ret
.LBB122_1:
	xor	eax, eax
	ret
.Lfunc_end122:
	.size	_xt_atomic_load_i32, .Lfunc_end122-_xt_atomic_load_i32
                                        # -- End function
	.globl	_xt_atomic_store_i32            # -- Begin function _xt_atomic_store_i32
	.p2align	4, 0x90
	.type	_xt_atomic_store_i32,@function
_xt_atomic_store_i32:                   # @_xt_atomic_store_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB123_2
# %bb.1:
	xchg	dword ptr [rdi], esi
.LBB123_2:
	ret
.Lfunc_end123:
	.size	_xt_atomic_store_i32, .Lfunc_end123-_xt_atomic_store_i32
                                        # -- End function
	.globl	_xt_atomic_add_i32              # -- Begin function _xt_atomic_add_i32
	.p2align	4, 0x90
	.type	_xt_atomic_add_i32,@function
_xt_atomic_add_i32:                     # @_xt_atomic_add_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB124_1
# %bb.2:
	mov	eax, esi
	lock		xadd	dword ptr [rdi], eax
	add	eax, esi
	ret
.LBB124_1:
	xor	eax, eax
	ret
.Lfunc_end124:
	.size	_xt_atomic_add_i32, .Lfunc_end124-_xt_atomic_add_i32
                                        # -- End function
	.globl	_xt_atomic_xchg_i32             # -- Begin function _xt_atomic_xchg_i32
	.p2align	4, 0x90
	.type	_xt_atomic_xchg_i32,@function
_xt_atomic_xchg_i32:                    # @_xt_atomic_xchg_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB125_1
# %bb.2:
	mov	eax, esi
	xchg	dword ptr [rdi], eax
	ret
.LBB125_1:
	xor	eax, eax
	ret
.Lfunc_end125:
	.size	_xt_atomic_xchg_i32, .Lfunc_end125-_xt_atomic_xchg_i32
                                        # -- End function
	.globl	_xt_atomic_cas_i32              # -- Begin function _xt_atomic_cas_i32
	.p2align	4, 0x90
	.type	_xt_atomic_cas_i32,@function
_xt_atomic_cas_i32:                     # @_xt_atomic_cas_i32
# %bb.0:
	test	rdi, rdi
	je	.LBB126_1
# %bb.2:
	mov	eax, esi
	lock		cmpxchg	dword ptr [rdi], edx
	mov	eax, 0
	sete	al
	ret
.LBB126_1:
	xor	eax, eax
	ret
.Lfunc_end126:
	.size	_xt_atomic_cas_i32, .Lfunc_end126-_xt_atomic_cas_i32
                                        # -- End function
	.globl	_xt_atomic_load_ptr             # -- Begin function _xt_atomic_load_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_load_ptr,@function
_xt_atomic_load_ptr:                    # @_xt_atomic_load_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB127_1
# %bb.2:
	mov	rax, qword ptr [rdi]
	ret
.LBB127_1:
	xor	eax, eax
	ret
.Lfunc_end127:
	.size	_xt_atomic_load_ptr, .Lfunc_end127-_xt_atomic_load_ptr
                                        # -- End function
	.globl	_xt_atomic_store_ptr            # -- Begin function _xt_atomic_store_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_store_ptr,@function
_xt_atomic_store_ptr:                   # @_xt_atomic_store_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB128_2
# %bb.1:
	xchg	qword ptr [rdi], rsi
.LBB128_2:
	ret
.Lfunc_end128:
	.size	_xt_atomic_store_ptr, .Lfunc_end128-_xt_atomic_store_ptr
                                        # -- End function
	.globl	_xt_atomic_cas_ptr              # -- Begin function _xt_atomic_cas_ptr
	.p2align	4, 0x90
	.type	_xt_atomic_cas_ptr,@function
_xt_atomic_cas_ptr:                     # @_xt_atomic_cas_ptr
# %bb.0:
	test	rdi, rdi
	je	.LBB129_1
# %bb.2:
	mov	rax, rsi
	lock		cmpxchg	qword ptr [rdi], rdx
	mov	eax, 0
	sete	al
	ret
.LBB129_1:
	xor	eax, eax
	ret
.Lfunc_end129:
	.size	_xt_atomic_cas_ptr, .Lfunc_end129-_xt_atomic_cas_ptr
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
	jne	.LBB130_4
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
	jne	.LBB130_4
# %bb.2:
	xor	r15d, r15d
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB130_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	esi, 224
	xor	r15d, r15d
	or	esi, ebx
	sete	r15b
	inc	r15d
.LBB130_4:
	lea	rdi, [rip + .L.str.3]
	call	getenv@PLT
	test	rax, rax
	je	.LBB130_28
# %bb.5:
	movzx	ecx, byte ptr [rax]
	test	cl, cl
	je	.LBB130_6
# %bb.7:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.4]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB130_8:                              # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB130_10
# %bb.9:                                #   in Loop: Header=BB130_8 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB130_8
	jmp	.LBB130_10
.LBB130_6:
	lea	rdx, [rip + .L.str.4]
	mov	esi, ecx
.LBB130_10:
	xor	edi, edi
	cmp	sil, byte ptr [rdx]
	cmovne	edi, r15d
	je	.LBB130_29
# %bb.11:
	test	cl, cl
	je	.LBB130_12
# %bb.13:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB130_14:                             # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB130_16
# %bb.15:                               #   in Loop: Header=BB130_14 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB130_14
.LBB130_16:
	cmp	sil, byte ptr [rdx]
	jne	.LBB130_19
.LBB130_17:
	mov	edi, 1
	test	r15d, r15d
	jne	.LBB130_29
# %bb.18:
	lea	rsi, [rip + xt_simd_pick.msg]
	mov	edx, 66
	jmp	.LBB130_27
.LBB130_12:
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	cmp	sil, byte ptr [rdx]
	je	.LBB130_17
.LBB130_19:
	test	cl, cl
	je	.LBB130_20
# %bb.21:
	inc	rax
	lea	rdx, [rip + .L.str.6]
	.p2align	4, 0x90
.LBB130_22:                             # =>This Inner Loop Header: Depth=1
	cmp	cl, byte ptr [rdx]
	jne	.LBB130_24
# %bb.23:                               #   in Loop: Header=BB130_22 Depth=1
	inc	rdx
	movzx	ecx, byte ptr [rax]
	inc	rax
	test	cl, cl
	jne	.LBB130_22
	jmp	.LBB130_24
.LBB130_20:
	lea	rdx, [rip + .L.str.6]
.LBB130_24:
	cmp	r15d, 1
	ja	.LBB130_28
# %bb.25:
	cmp	cl, byte ptr [rdx]
	jne	.LBB130_28
# %bb.26:
	lea	rsi, [rip + xt_simd_pick.msg.7]
	mov	edx, 82
.LBB130_27:
	mov	edi, 2
	call	write@PLT
.LBB130_28:
	mov	edi, r15d
.LBB130_29:
	test	edi, edi
	mov	eax, 1
	cmovle	eax, edi
	mov	rcx, qword ptr [rip + _xt_simd_level@GOTPCREL]
	mov	dword ptr [rcx], eax
	test	ebp, ebp
	je	.LBB130_32
# %bb.30:
	mov	ecx, ebp
	mov	eax, eax
	inc	rax
	lea	rcx, [rcx + 2*rcx]
	xor	edx, edx
	.p2align	4, 0x90
.LBB130_31:                             # =>This Inner Loop Header: Depth=1
	mov	esi, edx
	mov	rsi, qword ptr [r14 + 8*rsi]
	lea	edi, [rax + rdx]
	mov	rdi, qword ptr [r14 + 8*rdi]
	mov	qword ptr [rsi], rdi
	add	rdx, 3
	cmp	rcx, rdx
	jne	.LBB130_31
.LBB130_32:
	add	rsp, 8
	pop	rbx
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end130:
	.size	_xt_simd_select, .Lfunc_end130-_xt_simd_select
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
	jne	.LBB131_4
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
	jne	.LBB131_4
# %bb.2:
	xor	r15d, r15d
	mov	eax, 7
	xor	ecx, ecx
	#APP

	.byte	15
	.byte	162

	#NO_APP
	test	bl, 32
	je	.LBB131_4
# %bb.3:
	not	ebx
	and	ebx, -1073545216
	and	esi, 224
	xor	r15d, r15d
	or	esi, ebx
	sete	r15b
	inc	r15d
.LBB131_4:
	lea	rdi, [rip + .L.str.3]
	call	getenv@PLT
	test	rax, rax
	je	.LBB131_28
# %bb.5:
	movzx	ecx, byte ptr [rax]
	test	cl, cl
	je	.LBB131_6
# %bb.7:
	lea	rsi, [rax + 1]
	lea	rdx, [rip + .L.str.4]
	mov	edi, ecx
	.p2align	4, 0x90
.LBB131_8:                              # =>This Inner Loop Header: Depth=1
	cmp	dil, byte ptr [rdx]
	jne	.LBB131_10
# %bb.9:                                #   in Loop: Header=BB131_8 Depth=1
	inc	rdx
	movzx	edi, byte ptr [rsi]
	inc	rsi
	test	dil, dil
	jne	.LBB131_8
	jmp	.LBB131_10
.LBB131_6:
	lea	rdx, [rip + .L.str.4]
	mov	edi, ecx
.LBB131_10:
	xor	esi, esi
	cmp	dil, byte ptr [rdx]
	cmovne	esi, r15d
	je	.LBB131_29
# %bb.11:
	test	cl, cl
	je	.LBB131_12
# %bb.13:
	lea	rdi, [rax + 1]
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	.p2align	4, 0x90
.LBB131_14:                             # =>This Inner Loop Header: Depth=1
	cmp	sil, byte ptr [rdx]
	jne	.LBB131_16
# %bb.15:                               #   in Loop: Header=BB131_14 Depth=1
	inc	rdx
	movzx	esi, byte ptr [rdi]
	inc	rdi
	test	sil, sil
	jne	.LBB131_14
.LBB131_16:
	cmp	sil, byte ptr [rdx]
	jne	.LBB131_19
.LBB131_17:
	mov	esi, 1
	test	r15d, r15d
	jne	.LBB131_29
# %bb.18:
	lea	rsi, [rip + xt_simd_pick.msg]
	mov	edx, 66
	jmp	.LBB131_27
.LBB131_12:
	lea	rdx, [rip + .L.str.5]
	mov	esi, ecx
	cmp	sil, byte ptr [rdx]
	je	.LBB131_17
.LBB131_19:
	test	cl, cl
	je	.LBB131_20
# %bb.21:
	inc	rax
	lea	rdx, [rip + .L.str.6]
	.p2align	4, 0x90
.LBB131_22:                             # =>This Inner Loop Header: Depth=1
	cmp	cl, byte ptr [rdx]
	jne	.LBB131_24
# %bb.23:                               #   in Loop: Header=BB131_22 Depth=1
	inc	rdx
	movzx	ecx, byte ptr [rax]
	inc	rax
	test	cl, cl
	jne	.LBB131_22
	jmp	.LBB131_24
.LBB131_20:
	lea	rdx, [rip + .L.str.6]
.LBB131_24:
	cmp	r15d, 1
	ja	.LBB131_28
# %bb.25:
	cmp	cl, byte ptr [rdx]
	jne	.LBB131_28
# %bb.26:
	lea	rsi, [rip + xt_simd_pick.msg.7]
	mov	edx, 82
.LBB131_27:
	mov	edi, 2
	call	write@PLT
.LBB131_28:
	mov	esi, r15d
.LBB131_29:
	mov	rax, qword ptr [rip + _xt_simd_level@GOTPCREL]
	mov	dword ptr [rax], esi
	test	ebp, ebp
	je	.LBB131_32
# %bb.30:
	mov	eax, ebp
	mov	ecx, esi
	inc	rcx
	shl	rax, 2
	xor	edx, edx
	.p2align	4, 0x90
.LBB131_31:                             # =>This Inner Loop Header: Depth=1
	mov	esi, edx
	mov	rsi, qword ptr [r14 + 8*rsi]
	lea	edi, [rcx + rdx]
	mov	rdi, qword ptr [r14 + 8*rdi]
	mov	qword ptr [rsi], rdi
	add	rdx, 4
	cmp	rax, rdx
	jne	.LBB131_31
.LBB131_32:
	add	rsp, 8
	pop	rbx
	pop	r14
	pop	r15
	pop	rbp
	ret
.Lfunc_end131:
	.size	_xt_simd_select4, .Lfunc_end131-_xt_simd_select4
                                        # -- End function
	.globl	_xtc_sinit_run                  # -- Begin function _xtc_sinit_run
	.p2align	4, 0x90
	.type	_xtc_sinit_run,@function
_xtc_sinit_run:                         # @_xtc_sinit_run
# %bb.0:
	test	rdi, rdi
	je	.LBB132_36
# %bb.1:
	push	rbp
	push	r15
	push	r14
	push	r13
	push	r12
	push	rbx
	push	rax
	mov	r15, rdx
	mov	r14, rsi
	mov	rbx, rdi
	mov	r12, qword ptr [rip + _xt_threads_active@GOTPCREL]
	lea	r13, [rip + xt_sinit_flag]
	lea	rbp, [rip + xt_sinit_owner]
	jmp	.LBB132_2
	.p2align	4, 0x90
.LBB132_14:                             #   in Loop: Header=BB132_2 Depth=1
	call	sched_yield@PLT
	xor	eax, eax
.LBB132_21:                             #   in Loop: Header=BB132_2 Depth=1
	test	eax, eax
	jne	.LBB132_22
.LBB132_2:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB132_3 Depth 2
                                        #       Child Loop BB132_4 Depth 3
                                        #     Child Loop BB132_9 Depth 2
	cmp	dword ptr [r12], 0
	je	.LBB132_5
	.p2align	4, 0x90
.LBB132_3:                              #   Parent Loop BB132_2 Depth=1
                                        # =>  This Loop Header: Depth=2
                                        #       Child Loop BB132_4 Depth 3
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB132_5
.LBB132_4:                              #   Parent Loop BB132_2 Depth=1
                                        #     Parent Loop BB132_3 Depth=2
                                        # =>    This Inner Loop Header: Depth=3
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB132_4
	jmp	.LBB132_3
	.p2align	4, 0x90
.LBB132_5:                              #   in Loop: Header=BB132_2 Depth=1
	movzx	eax, byte ptr [rbx]
	test	eax, eax
	je	.LBB132_15
# %bb.6:                                #   in Loop: Header=BB132_2 Depth=1
	cmp	eax, 2
	jne	.LBB132_7
.LBB132_18:                             #   in Loop: Header=BB132_2 Depth=1
	mov	eax, 1
	cmp	dword ptr [r12], 0
	jne	.LBB132_20
	jmp	.LBB132_21
	.p2align	4, 0x90
.LBB132_15:                             #   in Loop: Header=BB132_2 Depth=1
	mov	byte ptr [rbx], 1
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	cmp	rax, 31
	jg	.LBB132_17
# %bb.16:                               #   in Loop: Header=BB132_2 Depth=1
	mov	qword ptr [r13 + 8*rax], rbx
	call	pthread_self@PLT
	mov	rcx, rax
	shr	rcx, 4
	shr	rax, 32
	xor	ecx, eax
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	mov	dword ptr [rbp + 4*rax], ecx
	inc	eax
	mov	dword ptr [rip + xt_sinit_n], eax
.LBB132_17:                             #   in Loop: Header=BB132_2 Depth=1
	mov	eax, 2
	cmp	dword ptr [r12], 0
	je	.LBB132_21
.LBB132_20:                             #   in Loop: Header=BB132_2 Depth=1
	mov	dword ptr [rip + xt_rt_spin], 0
	jmp	.LBB132_21
	.p2align	4, 0x90
.LBB132_7:                              #   in Loop: Header=BB132_2 Depth=1
	call	pthread_self@PLT
	movsxd	rcx, dword ptr [rip + xt_sinit_n]
	test	rcx, rcx
	jle	.LBB132_12
# %bb.8:                                #   in Loop: Header=BB132_2 Depth=1
	mov	rdx, rax
	shr	rdx, 4
	shr	rax, 32
	xor	edx, eax
	shl	rcx, 3
	xor	eax, eax
	mov	rsi, rbp
	jmp	.LBB132_9
	.p2align	4, 0x90
.LBB132_11:                             #   in Loop: Header=BB132_9 Depth=2
	add	rsi, 4
	add	rax, 8
	cmp	rcx, rax
	je	.LBB132_12
.LBB132_9:                              #   Parent Loop BB132_2 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	cmp	qword ptr [rax + r13], rbx
	jne	.LBB132_11
# %bb.10:                               #   in Loop: Header=BB132_9 Depth=2
	cmp	dword ptr [rsi], edx
	jne	.LBB132_11
	jmp	.LBB132_18
	.p2align	4, 0x90
.LBB132_12:                             #   in Loop: Header=BB132_2 Depth=1
	cmp	dword ptr [r12], 0
	je	.LBB132_14
# %bb.13:                               #   in Loop: Header=BB132_2 Depth=1
	mov	dword ptr [rip + xt_rt_spin], 0
	jmp	.LBB132_14
.LBB132_22:
	cmp	eax, 1
	je	.LBB132_35
# %bb.23:
	test	r14, r14
	je	.LBB132_25
# %bb.24:
	mov	rdi, r15
	call	r14
.LBB132_25:
	cmp	dword ptr [r12], 0
	je	.LBB132_28
	.p2align	4, 0x90
.LBB132_26:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB132_27 Depth 2
	mov	eax, 1
	xchg	dword ptr [rip + xt_rt_spin], eax
	test	eax, eax
	je	.LBB132_28
.LBB132_27:                             #   Parent Loop BB132_26 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	eax, dword ptr [rip + xt_rt_spin]
	test	eax, eax
	jne	.LBB132_27
	jmp	.LBB132_26
.LBB132_28:
	mov	byte ptr [rbx], 2
	movsxd	rax, dword ptr [rip + xt_sinit_n]
	test	rax, rax
	jle	.LBB132_33
# %bb.29:
	lea	rdx, [4*rax]
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB132_31:                             # =>This Inner Loop Header: Depth=1
	cmp	qword ptr [r13], rbx
	je	.LBB132_32
# %bb.30:                               #   in Loop: Header=BB132_31 Depth=1
	add	rcx, 4
	add	r13, 8
	cmp	rdx, rcx
	jne	.LBB132_31
.LBB132_33:
	cmp	dword ptr [r12], 0
	je	.LBB132_35
.LBB132_34:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB132_35:
	add	rsp, 8
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	pop	rbp
.LBB132_36:
	ret
.LBB132_32:
	lea	edx, [rax - 1]
	mov	dword ptr [rip + xt_sinit_n], edx
	lea	rdx, [rip + xt_sinit_flag]
	mov	rdx, qword ptr [rdx + 8*rax - 8]
	mov	qword ptr [r13], rdx
	lea	rdx, [rip + xt_sinit_owner]
	mov	eax, dword ptr [rdx + 4*rax - 4]
	mov	dword ptr [rcx + rdx], eax
	cmp	dword ptr [r12], 0
	jne	.LBB132_34
	jmp	.LBB132_35
.Lfunc_end132:
	.size	_xtc_sinit_run, .Lfunc_end132-_xtc_sinit_run
                                        # -- End function
	.globl	_xt_thread_exiting              # -- Begin function _xt_thread_exiting
	.p2align	4, 0x90
	.type	_xt_thread_exiting,@function
_xt_thread_exiting:                     # @_xt_thread_exiting
# %bb.0:
	ret
.Lfunc_end133:
	.size	_xt_thread_exiting, .Lfunc_end133-_xt_thread_exiting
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
	je	.LBB134_2
# %bb.1:
	mov	rdi, qword ptr [rip + xt_dz_hook_recv]
	mov	rsi, rbx
	call	rax
.LBB134_2:
	call	pthread_self@PLT
	mov	rdx, rax
	shr	rdx, 4
	shr	rax, 32
	xor	edx, eax
	inc	edx
	xor	eax, eax
	lock		cmpxchg	dword ptr [rip + _xt_div_zero.owner], edx
	sete	cl
	cmp	eax, edx
	sete	al
	or	al, cl
	je	.LBB134_3
# %bb.5:
	test	cl, cl
	je	.LBB134_8
# %bb.6:
	mov	rax, qword ptr [rip + xt_exit_drain_code]
	test	rax, rax
	je	.LBB134_8
# %bb.7:
	mov	qword ptr [rip + xt_exit_drain_code], 0
	mov	rdi, qword ptr [rip + xt_exit_drain_recv]
	call	rax
.LBB134_8:
	mov	r14, -1
	.p2align	4, 0x90
.LBB134_9:                              # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + r14 + 1], 0
	lea	r14, [r14 + 1]
	jne	.LBB134_9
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
.LBB134_3:
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB134_4:                              # =>This Inner Loop Header: Depth=1
	mov	qword ptr [rsp], 0
	mov	qword ptr [rsp + 8], 100000000
	mov	rdi, rbx
	xor	esi, esi
	call	nanosleep@PLT
	jmp	.LBB134_4
.Lfunc_end134:
	.size	_xt_div_zero, .Lfunc_end134-_xt_div_zero
                                        # -- End function
	.globl	_xtc_simd_set_free_hook         # -- Begin function _xtc_simd_set_free_hook
	.p2align	4, 0x90
	.type	_xtc_simd_set_free_hook,@function
_xtc_simd_set_free_hook:                # @_xtc_simd_set_free_hook
# %bb.0:
	mov	rax, qword ptr [rip + _xtc_simd_free_hook@GOTPCREL]
	mov	qword ptr [rax], rdi
	ret
.Lfunc_end135:
	.size	_xtc_simd_set_free_hook, .Lfunc_end135-_xtc_simd_set_free_hook
                                        # -- End function
	.globl	_xtc_simd_unregister            # -- Begin function _xtc_simd_unregister
	.p2align	4, 0x90
	.type	_xtc_simd_unregister,@function
_xtc_simd_unregister:                   # @_xtc_simd_unregister
# %bb.0:
	test	rdi, rdi
	je	.LBB136_31
# %bb.1:
	push	r14
	push	rbx
	push	rax
	mov	rbx, rdi
	call	_xtc_simd_unwatch@PLT
	mov	rax, qword ptr [rip + _xtc_simd_free_hook@GOTPCREL]
	cmp	qword ptr [rax], 0
	movabs	r14, 2305843009213693950
	je	.LBB136_16
# %bb.2:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB136_5
	.p2align	4, 0x90
.LBB136_3:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB136_4 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_rt_spin], edx
	test	edx, edx
	je	.LBB136_5
.LBB136_4:                              #   Parent Loop BB136_3 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_rt_spin]
	test	edx, edx
	jne	.LBB136_4
	jmp	.LBB136_3
.LBB136_5:
	mov	rsi, qword ptr [rip + xt_simd_n]
	test	rsi, rsi
	je	.LBB136_6
# %bb.7:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	.p2align	4, 0x90
.LBB136_8:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rsi + rdx]
	mov	r9, r8
	shr	r9
	and	r8, r14
	cmp	qword ptr [rdi + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rsi, r9
	cmovbe	rdx, r8
	cmp	rdx, rsi
	jb	.LBB136_8
	jmp	.LBB136_9
.LBB136_6:
	xor	edx, edx
.LBB136_9:
	mov	rsi, -1
	test	rdx, rdx
	je	.LBB136_12
# %bb.10:
	mov	rdi, qword ptr [rip + xt_simd_tab]
	shl	rdx, 4
	mov	rdx, qword ptr [rdi + rdx - 8]
	sub	rdx, rbx
	jbe	.LBB136_12
# %bb.11:
	mov	rsi, rdx
.LBB136_12:
	cmp	dword ptr [rcx], 0
	je	.LBB136_14
# %bb.13:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB136_14:
	test	rsi, rsi
	jle	.LBB136_16
# %bb.15:
	mov	rdi, rbx
	call	qword ptr [rax]
.LBB136_16:
	mov	rax, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rax], 0
	je	.LBB136_19
	.p2align	4, 0x90
.LBB136_17:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB136_18 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB136_19
.LBB136_18:                             #   Parent Loop BB136_17 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB136_18
	jmp	.LBB136_17
.LBB136_19:
	mov	rcx, qword ptr [rip + xt_simd_n]
	test	rcx, rcx
	je	.LBB136_20
# %bb.21:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	edx, edx
	mov	rdi, rcx
	.p2align	4, 0x90
.LBB136_22:                             # =>This Inner Loop Header: Depth=1
	lea	r8, [rdi + rdx]
	mov	r9, r8
	shr	r9
	and	r8, r14
	cmp	qword ptr [rsi + 8*r8], rbx
	lea	r8, [r9 + 1]
	cmova	rdi, r9
	cmovbe	rdx, r8
	cmp	rdx, rdi
	jb	.LBB136_22
# %bb.23:
	test	rdx, rdx
	jne	.LBB136_24
	jmp	.LBB136_29
.LBB136_20:
	xor	edx, edx
	test	rdx, rdx
	je	.LBB136_29
.LBB136_24:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	mov	r8, rdx
	shl	r8, 4
	cmp	qword ptr [rsi + r8 - 16], rbx
	jne	.LBB136_29
# %bb.25:
	cmp	rdx, rcx
	jae	.LBB136_28
# %bb.26:
	mov	rdi, qword ptr [rip + xt_simd_flag]
	add	rsi, r8
	.p2align	4, 0x90
.LBB136_27:                             # =>This Inner Loop Header: Depth=1
	movups	xmm0, xmmword ptr [rsi]
	movups	xmmword ptr [rsi - 16], xmm0
	movzx	r8d, byte ptr [rdi + rdx]
	mov	byte ptr [rdi + rdx - 1], r8b
	inc	rdx
	add	rsi, 16
	cmp	rcx, rdx
	jne	.LBB136_27
.LBB136_28:
	dec	rcx
	mov	qword ptr [rip + xt_simd_n], rcx
.LBB136_29:
	cmp	dword ptr [rax], 0
	lea	rsp, [rsp + 8]
	pop	rbx
	pop	r14
	je	.LBB136_31
# %bb.30:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB136_31:
	ret
.Lfunc_end136:
	.size	_xtc_simd_unregister, .Lfunc_end136-_xtc_simd_unregister
                                        # -- End function
	.globl	_xtc_on_div_zero                # -- Begin function _xtc_on_div_zero
	.p2align	4, 0x90
	.type	_xtc_on_div_zero,@function
_xtc_on_div_zero:                       # @_xtc_on_div_zero
# %bb.0:
	mov	qword ptr [rip + xt_dz_hook_recv], rsi
	mov	qword ptr [rip + xt_dz_hook_code], rdi
	ret
.Lfunc_end137:
	.size	_xtc_on_div_zero, .Lfunc_end137-_xtc_on_div_zero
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
	je	.LBB138_6
# %bb.1:
	movzx	esi, byte ptr [rax]
	add	sil, -48
	cmp	sil, 9
	ja	.LBB138_6
# %bb.2:
	inc	rax
	xor	ecx, ecx
	.p2align	4, 0x90
.LBB138_3:                              # =>This Inner Loop Header: Depth=1
	lea	rcx, [rcx + 4*rcx]
	movzx	edx, sil
	lea	rcx, [rdx + 2*rcx]
	movzx	esi, byte ptr [rax]
	add	sil, -48
	inc	rax
	cmp	sil, 10
	jb	.LBB138_3
# %bb.4:
	xor	edx, edx
	jmp	.LBB138_7
.LBB138_6:
	xor	ecx, ecx
.LBB138_7:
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
.Lfunc_end138:
	.size	_xtc_freed_check_on, .Lfunc_end138-_xtc_freed_check_on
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
	je	.LBB139_2
# %bb.1:
	cmp	r14, r15
	jne	.LBB139_10
.LBB139_2:
	lea	rsi, [rip + _xtc_freed_site.a]
	mov	edx, 5
	mov	edi, 2
	call	write@PLT
	xor	edx, edx
	test	rbx, rbx
	je	.LBB139_6
	.p2align	4, 0x90
.LBB139_4:                              # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + rdx], 0
	je	.LBB139_6
# %bb.5:                                #   in Loop: Header=BB139_4 Depth=1
	inc	rdx
	test	rbx, rbx
	jne	.LBB139_4
.LBB139_6:
	mov	edi, 2
	mov	rsi, rbx
	call	write@PLT
	lea	rsi, [rip + _xtc_freed_site.b]
	mov	edx, 32
	mov	edi, 2
	call	write@PLT
	cmp	r14, r15
	je	.LBB139_7
# %bb.8:
	lea	rsi, [rip + _xtc_freed_site.r]
	mov	edx, 17
	jmp	.LBB139_9
.LBB139_7:
	lea	rsi, [rip + _xtc_freed_site.n]
	mov	edx, 23
.LBB139_9:
	mov	edi, 2
	call	write@PLT
	mov	edi, 70
	call	_xt_exit@PLT
.LBB139_10:
	test	r14, r14
	je	.LBB139_14
# %bb.11:
	test	byte ptr [rip + xt_cf_on], 1
	je	.LBB139_14
# %bb.12:
	cmp	dword ptr [r14 - 8], 1481920324
	jne	.LBB139_14
# %bb.13:
	lea	rdx, [rip + .L.str.1]
	mov	rdi, r14
	mov	rsi, rbx
	call	_xtc_check_live@PLT
.LBB139_14:
	mov	qword ptr [rip + xt_cf_rel], rbx
	pop	rbx
	pop	r14
	pop	r15
	ret
.Lfunc_end139:
	.size	_xtc_freed_site, .Lfunc_end139-_xtc_freed_site
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xtc_check_live
.LCPI140_0:
	.zero	16
	.text
	.globl	_xtc_check_live
	.p2align	4, 0x90
	.type	_xtc_check_live,@function
_xtc_check_live:                        # @_xtc_check_live
# %bb.0:
	test	rdi, rdi
	je	.LBB140_22
# %bb.1:
	test	byte ptr [rip + xt_cf_on], 1
	je	.LBB140_22
# %bb.2:
	cmp	dword ptr [rdi - 8], 1481920324
	jne	.LBB140_22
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
	je	.LBB140_6
# %bb.4:
	mov	rbx, rsp
	.p2align	4, 0x90
.LBB140_5:                              # =>This Inner Loop Header: Depth=1
	xorps	xmm0, xmm0
	movaps	xmmword ptr [rsp], xmm0
	mov	rdi, rbx
	xor	esi, esi
	call	nanosleep@PLT
	mov	eax, 1
	xchg	dword ptr [rip + xt_cf_lk], eax
	test	eax, eax
	jne	.LBB140_5
.LBB140_6:
	add	r12, -8
	xor	ebx, ebx
	lea	rcx, [rip + xt_cf_blk]
	xor	eax, eax
	.p2align	4, 0x90
.LBB140_8:                              # =>This Inner Loop Header: Depth=1
	cmp	qword ptr [rax + rcx], r12
	je	.LBB140_9
# %bb.7:                                #   in Loop: Header=BB140_8 Depth=1
	add	rax, 8
	cmp	rax, 524288
	jne	.LBB140_8
	jmp	.LBB140_10
.LBB140_9:
	lea	rcx, [rip + xt_cf_where]
	mov	rbx, qword ptr [rax + rcx]
.LBB140_10:
	mov	dword ptr [rip + xt_cf_lk], 0
	lea	rsi, [rip + _xtc_check_live.a]
	mov	edx, 5
	mov	edi, 2
	call	write@PLT
	mov	rsi, r15
	xor	edx, edx
	test	r15, r15
	je	.LBB140_13
	.p2align	4, 0x90
.LBB140_11:                             # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rsi + rdx], 0
	je	.LBB140_13
# %bb.12:                               #   in Loop: Header=BB140_11 Depth=1
	inc	rdx
	test	rsi, rsi
	jne	.LBB140_11
.LBB140_13:
	mov	edi, 2
	call	write@PLT
	lea	rsi, [rip + _xtc_check_live.b]
	mov	edx, 17
	mov	edi, 2
	call	write@PLT
	mov	rsi, r14
	xor	edx, edx
	test	r14, r14
	je	.LBB140_16
	.p2align	4, 0x90
.LBB140_14:                             # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rsi + rdx], 0
	je	.LBB140_16
# %bb.15:                               #   in Loop: Header=BB140_14 Depth=1
	inc	rdx
	test	rsi, rsi
	jne	.LBB140_14
.LBB140_16:
	mov	edi, 2
	call	write@PLT
	test	rbx, rbx
	je	.LBB140_20
# %bb.17:
	lea	rsi, [rip + _xtc_check_live.c]
	mov	edx, 26
	mov	edi, 2
	call	write@PLT
	mov	rdx, -1
	.p2align	4, 0x90
.LBB140_18:                             # =>This Inner Loop Header: Depth=1
	cmp	byte ptr [rbx + rdx + 1], 0
	lea	rdx, [rdx + 1]
	jne	.LBB140_18
# %bb.19:
	mov	edi, 2
	mov	rsi, rbx
	call	write@PLT
	lea	rsi, [rip + _xtc_check_live.d]
	mov	edx, 2
	jmp	.LBB140_21
.LBB140_20:
	lea	rsi, [rip + _xtc_check_live.d+1]
	mov	edx, 1
.LBB140_21:
	mov	edi, 2
	call	write@PLT
	mov	edi, 70
	call	_xt_exit@PLT
	add	rsp, 24
	pop	rbx
	pop	r12
	pop	r14
	pop	r15
.LBB140_22:
	ret
.Lfunc_end140:
	.size	_xtc_check_live, .Lfunc_end140-_xtc_check_live
                                        # -- End function
	.globl	_xtc_set_plain_plugin           # -- Begin function _xtc_set_plain_plugin
	.p2align	4, 0x90
	.type	_xtc_set_plain_plugin,@function
_xtc_set_plain_plugin:                  # @_xtc_set_plain_plugin
# %bb.0:
	mov	dword ptr [rip + xt_plain_plugin], edi
	ret
.Lfunc_end141:
	.size	_xtc_set_plain_plugin, .Lfunc_end141-_xtc_set_plain_plugin
                                        # -- End function
	.p2align	4, 0x90                         # -- Begin function xt_simd_fault
	.type	xt_simd_fault,@function
xt_simd_fault:                          # @xt_simd_fault
# %bb.0:
	push	r15
	push	r14
	push	rbx
	mov	ebx, edi
	mov	rax, qword ptr [rsi + 16]
	mov	r14, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [r14], 0
	je	.LBB142_3
	.p2align	4, 0x90
.LBB142_1:                              # =>This Loop Header: Depth=1
                                        #     Child Loop BB142_2 Depth 2
	mov	ecx, 1
	xchg	dword ptr [rip + xt_rt_spin], ecx
	test	ecx, ecx
	je	.LBB142_3
.LBB142_2:                              #   Parent Loop BB142_1 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	ecx, dword ptr [rip + xt_rt_spin]
	test	ecx, ecx
	jne	.LBB142_2
	jmp	.LBB142_1
.LBB142_3:
	mov	rdx, qword ptr [rip + xt_simd_n]
	xor	r15d, r15d
	test	rdx, rdx
	je	.LBB142_4
# %bb.5:
	mov	rsi, qword ptr [rip + xt_simd_tab]
	xor	ecx, ecx
	movabs	rdi, 2305843009213693950
	.p2align	4, 0x90
.LBB142_6:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [rdx + rcx]
	mov	r9, r8
	shr	r9
	and	r8, rdi
	cmp	qword ptr [rsi + 8*r8], rax
	lea	r8, [r9 + 1]
	cmova	rdx, r9
	cmovbe	rcx, r8
	cmp	rcx, rdx
	jb	.LBB142_6
# %bb.7:
	test	rcx, rcx
	jne	.LBB142_8
	jmp	.LBB142_14
.LBB142_4:
	xor	ecx, ecx
	test	rcx, rcx
	je	.LBB142_14
.LBB142_8:
	mov	rdx, qword ptr [rip + xt_simd_tab]
	lea	rsi, [2*rcx - 2]
	cmp	qword ptr [rdx + 8*rsi + 8], rax
	jbe	.LBB142_9
# %bb.10:
	lea	rax, [rcx - 1]
	mov	rdi, qword ptr [rip + xt_simd_flag]
	movzx	r8d, byte ptr [rdi + rax]
	test	r8b, 2
	jne	.LBB142_11
# %bb.12:
	mov	r15d, 1
	test	r8b, 1
	je	.LBB142_14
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
	call	mprotect@PLT
.LBB142_14:
	xor	esi, esi
	cmp	dword ptr [r14], 0
	jne	.LBB142_16
	jmp	.LBB142_17
.LBB142_9:
	xor	esi, esi
	xor	r15d, r15d
	cmp	dword ptr [r14], 0
	je	.LBB142_17
.LBB142_16:
	mov	dword ptr [rip + xt_rt_spin], 0
.LBB142_17:
	test	rsi, rsi
	je	.LBB142_21
# %bb.18:
	mov	rax, qword ptr [rip + xt_simd_hook_code]
	test	rax, rax
	je	.LBB142_20
# %bb.19:
	mov	rdi, qword ptr [rip + xt_simd_hook_recv]
	xor	edx, edx
	call	rax
	test	eax, eax
	jne	.LBB142_21
.LBB142_20:
	xor	r15d, r15d
.LBB142_21:
	test	r15d, r15d
	je	.LBB142_23
# %bb.22:
	pop	rbx
	pop	r14
	pop	r15
	ret
.LBB142_23:
	movsxd	rsi, ebx
	xor	eax, eax
	cmp	esi, 11
	setne	al
	shl	eax, 5
	lea	rdx, [rip + xt_simd_old]
	add	rdx, rax
	mov	edi, 13
	mov	r8d, 8
	xor	ecx, ecx
	xor	eax, eax
	pop	rbx
	pop	r14
	pop	r15
	jmp	syscall@PLT                     # TAILCALL
.LBB142_11:
	mov	rsi, qword ptr [rdx + 8*rsi]
	mov	r15d, 1
	cmp	dword ptr [r14], 0
	jne	.LBB142_16
	jmp	.LBB142_17
.Lfunc_end142:
	.size	xt_simd_fault, .Lfunc_end142-xt_simd_fault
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
	jbe	.LBB143_19
# %bb.1:
	mov	r15, qword ptr [rip + xt_wtab]
	lea	rcx, [r12 + r12]
	test	r12, r12
	mov	eax, 64
	cmovne	rax, rcx
	mov	rcx, qword ptr [rip + xt_wtab_n]
	add	rcx, rcx
	.p2align	4, 0x90
.LBB143_2:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, rax
	add	rax, rax
	cmp	rcx, rdi
	jae	.LBB143_2
# %bb.3:
	mov	qword ptr [rip + xt_wtab_cap], rdi
	shl	rdi, 4
	call	_xt_calloc@PLT
	mov	qword ptr [rip + xt_wtab], rax
	mov	qword ptr [rip + xt_wtab_n], 0
	mov	qword ptr [rip + xt_wtab_used], 0
	test	r12, r12
	je	.LBB143_8
# %bb.4:
	lea	r13, [r15 + 8]
	jmp	.LBB143_5
	.p2align	4, 0x90
.LBB143_7:                              #   in Loop: Header=BB143_5 Depth=1
	add	r13, 16
	dec	r12
	je	.LBB143_8
.LBB143_5:                              # =>This Inner Loop Header: Depth=1
	mov	rdi, qword ptr [r13 - 8]
	cmp	rdi, 2
	jb	.LBB143_7
# %bb.6:                                #   in Loop: Header=BB143_5 Depth=1
	mov	rsi, qword ptr [r13]
	call	xt_wtab_put
	jmp	.LBB143_7
.LBB143_8:
	test	r15, r15
	je	.LBB143_19
# %bb.9:
	mov	rax, qword ptr [r15 - 8]
	add	r15, -8
	cmp	rax, 64
	jae	.LBB143_10
# %bb.11:
	mov	rcx, qword ptr [rip + _xt_threads_active@GOTPCREL]
	cmp	dword ptr [rcx], 0
	je	.LBB143_14
	.p2align	4, 0x90
.LBB143_12:                             # =>This Loop Header: Depth=1
                                        #     Child Loop BB143_13 Depth 2
	mov	edx, 1
	xchg	dword ptr [rip + xt_alloc_spin], edx
	test	edx, edx
	je	.LBB143_14
.LBB143_13:                             #   Parent Loop BB143_12 Depth=1
                                        # =>  This Inner Loop Header: Depth=2
	mov	edx, dword ptr [rip + xt_alloc_spin]
	test	edx, edx
	jne	.LBB143_13
	jmp	.LBB143_12
.LBB143_14:
	lea	rdx, [rip + xt_cache_n]
	mov	esi, dword ptr [rdx + 4*rax]
	cmp	esi, 64
	jb	.LBB143_17
# %bb.15:
	cmp	dword ptr [rcx], 0
	je	.LBB143_10
# %bb.16:
	mov	dword ptr [rip + xt_alloc_spin], 0
.LBB143_10:
	mov	rdi, r15
	call	free@PLT
.LBB143_19:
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
.LBB143_20:                             # =>This Inner Loop Header: Depth=1
	and	rcx, rsi
	mov	rdx, rcx
	shl	rdx, 4
	mov	rdi, qword ptr [rax + rdx]
	inc	rcx
	cmp	rdi, 1
	ja	.LBB143_20
# %bb.21:
	lea	rcx, [rax + rdx]
	test	rdi, rdi
	jne	.LBB143_23
# %bb.22:
	inc	qword ptr [rip + xt_wtab_used]
.LBB143_23:
	mov	qword ptr [rcx], r14
	mov	qword ptr [rax + rdx + 8], rbx
	inc	qword ptr [rip + xt_wtab_n]
	pop	rbx
	pop	r12
	pop	r13
	pop	r14
	pop	r15
	ret
.LBB143_17:
	lea	rdi, [rip + xt_cache]
	mov	r8, qword ptr [rdi + 8*rax]
	mov	qword ptr [r15], r8
	mov	qword ptr [rdi + 8*rax], r15
	inc	esi
	mov	dword ptr [rdx + 4*rax], esi
	cmp	dword ptr [rcx], 0
	je	.LBB143_19
# %bb.18:
	mov	dword ptr [rip + xt_alloc_spin], 0
	jmp	.LBB143_19
.Lfunc_end143:
	.size	xt_wtab_put, .Lfunc_end143-xt_wtab_put
                                        # -- End function
	.type	xt_empty,@object                # @xt_empty
	.section	.rodata,"a",@progbits
xt_empty:
	.zero	1
	.size	xt_empty, 1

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
	.data
	.globl	_xt_simd_level
	.p2align	2, 0x0
_xt_simd_level:
	.long	4294967295                      # 0xffffffff
	.size	_xt_simd_level, 4

	.type	xt_sinit_n,@object              # @xt_sinit_n
	.local	xt_sinit_n
	.comm	xt_sinit_n,4,4
	.type	xt_sinit_flag,@object           # @xt_sinit_flag
	.local	xt_sinit_flag
	.comm	xt_sinit_flag,256,16
	.type	xt_sinit_owner,@object          # @xt_sinit_owner
	.local	xt_sinit_owner
	.comm	xt_sinit_owner,128,16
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

	.type	xt_size_check.msg,@object       # @xt_size_check.msg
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
	.addrsig_sym xt_gthread_entry
	.addrsig_sym xt_simd_fault
	.addrsig_sym xt_sigrestore
	.addrsig_sym xt_empty
	.addrsig_sym __xt_stack_fail.msg
	.addrsig_sym xt_btab
	.addrsig_sym _xtc_ca_elem_check.msg
	.addrsig_sym xt_rt_spin
	.addrsig_sym xt_alloc_spin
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
