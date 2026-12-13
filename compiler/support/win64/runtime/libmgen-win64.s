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
	.text
	.def	@feat.00;
	.scl	3;
	.type	0;
	.endef
	.globl	@feat.00
.set @feat.00, 0
	.intel_syntax noprefix
	.file	"libm-linux.c"
	.def	sqrt;
	.scl	2;
	.type	32;
	.endef
	.globl	sqrt                            # -- Begin function sqrt
	.p2align	4, 0x90
sqrt:                                   # @sqrt
# %bb.0:
	#APP

	sqrtsd	xmm0, xmm0

	#NO_APP
	ret
                                        # -- End function
	.def	sqrtf;
	.scl	2;
	.type	32;
	.endef
	.globl	sqrtf                           # -- Begin function sqrtf
	.p2align	4, 0x90
sqrtf:                                  # @sqrtf
# %bb.0:
	#APP

	sqrtss	xmm0, xmm0

	#NO_APP
	ret
                                        # -- End function
	.def	sin;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function sin
.LCPI2_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI2_1:
	.quad	0x3e2ffffffffdb73d              # double 3.7252902984E-9
.LCPI2_2:
	.quad	0xbda8fae9be8838d4              # double -1.1359647557788195E-11
.LCPI2_3:
	.quad	0x3e21ee9ebdb4b1c4              # double 2.0875723212981748E-9
.LCPI2_4:
	.quad	0xbe927e4f809c52ad              # double -2.7557314351390663E-7
.LCPI2_5:
	.quad	0x3efa01a019cb1590              # double 2.4801587289476729E-5
.LCPI2_6:
	.quad	0xbf56c16c16c15177              # double -0.001388888888887411
.LCPI2_7:
	.quad	0x3fa555555555554c              # double 0.041666666666666602
.LCPI2_8:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI2_9:
	.quad	0x3ff0000000000000              # double 1
	.zero	8
.LCPI2_10:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI2_11:
	.quad	0x3de5d93a5acfd57c              # double 1.5896909952115501E-10
.LCPI2_12:
	.quad	0xbe5ae5e68a2b9ceb              # double -2.5050760253406863E-8
.LCPI2_13:
	.quad	0x3ec71de357b1fe7d              # double 2.7557313707070068E-6
.LCPI2_14:
	.quad	0xbf2a01a019c161d5              # double -1.9841269829857949E-4
.LCPI2_15:
	.quad	0x3f8111111110f8a6              # double 0.0083333333333224895
.LCPI2_16:
	.quad	0xbfc5555555555549              # double -0.16666666666666632
	.text
	.globl	sin
	.p2align	4, 0x90
sin:                                    # @sin
# %bb.0:
	sub	rsp, 72
	movapd	xmmword ptr [rsp + 48], xmm6    # 16-byte Spill
	movapd	xmm1, xmm0
	ucomisd	xmm0, xmm0
	subsd	xmm0, xmm0
	jp	.LBB2_12
# %bb.1:
	xorpd	xmm2, xmm2
	ucomisd	xmm0, xmm2
	jne	.LBB2_12
	jp	.LBB2_12
# %bb.2:
	movapd	xmm0, xmmword ptr [rip + .LCPI2_0] # xmm0 = [NaN,NaN]
	andpd	xmm0, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI2_1] # xmm2 = [3.7252902984E-9,0.0E+0]
	ucomisd	xmm2, xmm0
	jbe	.LBB2_4
# %bb.3:
	movapd	xmm0, xmm1
	jmp	.LBB2_12
.LBB2_4:
	lea	rdx, [rsp + 40]
	lea	r8, [rsp + 32]
	movapd	xmm0, xmm1
	call	remPio2
	movsd	xmm0, qword ptr [rsp + 40]      # xmm0 = mem[0],zero
	movsd	xmm1, qword ptr [rsp + 32]      # xmm1 = mem[0],zero
	movapd	xmm2, xmm0
	mulsd	xmm2, xmm0
	cmp	eax, 1
	jg	.LBB2_9
# %bb.5:
	test	eax, eax
	jne	.LBB2_7
# %bb.6:
	movsd	xmm3, qword ptr [rip + .LCPI2_11] # xmm3 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_12]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_13]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_14]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_15]
	movapd	xmm4, xmmword ptr [rip + .LCPI2_10] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm2
	mulsd	xmm4, xmm0
	mulsd	xmm3, xmm4
	movsd	xmm5, qword ptr [rip + .LCPI2_8] # xmm5 = [5.0E-1,0.0E+0]
	mulsd	xmm5, xmm1
	addsd	xmm5, xmm3
	mulsd	xmm5, xmm2
	subsd	xmm5, xmm1
	mulsd	xmm4, qword ptr [rip + .LCPI2_16]
	addsd	xmm4, xmm5
	subsd	xmm0, xmm4
	jmp	.LBB2_12
.LBB2_9:
	cmp	eax, 2
	jne	.LBB2_10
# %bb.8:
	movsd	xmm3, qword ptr [rip + .LCPI2_11] # xmm3 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_12]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_13]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_14]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_15]
	movapd	xmm4, xmmword ptr [rip + .LCPI2_10] # xmm4 = [-0.0E+0,-0.0E+0]
	movapd	xmm5, xmm2
	xorpd	xmm5, xmm4
	mulsd	xmm5, xmm0
	mulsd	xmm3, xmm5
	movsd	xmm6, qword ptr [rip + .LCPI2_8] # xmm6 = [5.0E-1,0.0E+0]
	mulsd	xmm6, xmm1
	addsd	xmm6, xmm3
	mulsd	xmm6, xmm2
	mulsd	xmm5, qword ptr [rip + .LCPI2_16]
	subsd	xmm6, xmm1
	addsd	xmm5, xmm6
	subsd	xmm0, xmm5
	xorpd	xmm0, xmm4
	jmp	.LBB2_12
.LBB2_7:
	movsd	xmm3, qword ptr [rip + .LCPI2_2] # xmm3 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_3]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_4]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_5]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_6]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_7]
	mulsd	xmm3, xmm2
	movsd	xmm0, qword ptr [rip + .LCPI2_8] # xmm0 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI2_9] # xmm4 = [1.0E+0,0.0E+0]
	movapd	xmm5, xmm4
	subsd	xmm5, xmm0
	subsd	xmm4, xmm5
	subsd	xmm4, xmm0
	mulsd	xmm3, xmm2
	subsd	xmm3, xmm1
	addsd	xmm3, xmm4
	addsd	xmm3, xmm5
	jmp	.LBB2_11
.LBB2_10:
	movsd	xmm3, qword ptr [rip + .LCPI2_2] # xmm3 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_3]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_4]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_5]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_6]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI2_7]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm2
	movsd	xmm0, qword ptr [rip + .LCPI2_8] # xmm0 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI2_9] # xmm4 = [1.0E+0,0.0E+0]
	movapd	xmm5, xmm4
	subsd	xmm5, xmm0
	subsd	xmm4, xmm5
	subsd	xmm4, xmm0
	mulsd	xmm3, xmm2
	subsd	xmm3, xmm1
	addsd	xmm3, xmm4
	addsd	xmm3, xmm5
	xorpd	xmm3, xmmword ptr [rip + .LCPI2_10]
.LBB2_11:
	movapd	xmm0, xmm3
.LBB2_12:
	movaps	xmm6, xmmword ptr [rsp + 48]    # 16-byte Reload
	add	rsp, 72
	ret
                                        # -- End function
	.def	remPio2;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function remPio2
.LCPI3_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI3_1:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI3_2:
	.quad	0x3df0000000000000              # double 2.3283064365386963E-10
.LCPI3_3:
	.quad	0x3bf0000000000000              # double 5.4210108624275222E-20
.LCPI3_4:
	.quad	0x38a0000000000000              # double 6.018531076210112E-36
.LCPI3_5:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI3_6:
	.quad	0x41a0000002000000              # double 134217729
.LCPI3_7:
	.quad	0x3ff921fb58000000              # double 1.5707963407039642
.LCPI3_8:
	.quad	0xbe4dde9740000000              # double -1.3909067675399456E-8
.LCPI3_9:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
	.text
	.p2align	4, 0x90
remPio2:                                # @remPio2
# %bb.0:
	push	r15
	push	r14
	push	r13
	push	r12
	push	rsi
	push	rdi
	push	rbp
	push	rbx
	sub	rsp, 184
	movapd	xmmword ptr [rsp + 160], xmm9   # 16-byte Spill
	movapd	xmmword ptr [rsp + 144], xmm8   # 16-byte Spill
	movapd	xmmword ptr [rsp + 128], xmm7   # 16-byte Spill
	movaps	xmmword ptr [rsp + 112], xmm6   # 16-byte Spill
	movapd	xmm6, xmm0
	movapd	xmm0, xmmword ptr [rip + .LCPI3_0] # xmm0 = [-0.0E+0,-0.0E+0]
	xorpd	xmm0, xmm6
	maxsd	xmm0, xmm6
	movsd	xmm1, qword ptr [rip + .LCPI3_1] # xmm1 = [7.8539816339744828E-1,0.0E+0]
	ucomisd	xmm1, xmm0
	jae	.LBB3_1
# %bb.10:
	mov	qword ptr [rsp + 32], rdx       # 8-byte Spill
	mov	qword ptr [rsp + 40], r8        # 8-byte Spill
	movabs	rax, 4503599627370495
	movq	rdi, xmm0
	mov	rbp, rdi
	shr	rbp, 52
	and	ebp, 2047
	and	rdi, rax
	cmp	ebp, 1078
	mov	ebx, 1077
	cmovge	ebx, ebp
	lea	r14d, [rbx - 1077]
	mov	r15d, r14d
	shr	r15d, 6
	and	r14d, 63
	mov	r12d, r14d
	xor	r12d, 63
	inc	r15d
	mov	esi, 2
	.p2align	4, 0x90
.LBB3_11:                               # =>This Inner Loop Header: Depth=1
	lea	ecx, [r15 - 1]
	call	twoOverPi
	mov	r13, rax
	mov	ecx, r15d
	call	twoOverPi
	mov	ecx, r14d
	shl	r13, cl
	mov	ecx, r12d
	shr	rax, cl
	shr	rax
	or	rax, r13
	mov	qword ptr [rsp + 8*rsi + 80], rax
	inc	r15d
	add	rsi, -1
	jb	.LBB3_11
# %bb.2:
	movabs	rax, 4503599627370495
	lea	rcx, [rax + rdi]
	inc	rcx
	mov	rax, rcx
	mul	qword ptr [rsp + 80]
	mov	r8, rdx
	mov	r9, rax
	mov	rax, rcx
	mul	qword ptr [rsp + 88]
	mov	r10, rdx
	mov	r11, rax
	mov	rax, rcx
	mul	qword ptr [rsp + 96]
	mov	qword ptr [rsp + 48], r9
	add	r11, r8
	mov	qword ptr [rsp + 56], r11
	adc	rax, r10
	adc	rdx, 0
	mov	qword ptr [rsp + 64], rax
	mov	qword ptr [rsp + 72], rdx
	sub	ebx, ebp
	lea	ecx, [rbx + 190]
	mov	eax, ecx
	sar	eax, 6
	and	ecx, 63
	cdqe
	mov	rdx, qword ptr [rsp + 8*rax + 48]
	shr	rdx, cl
	cmp	eax, 2
	jg	.LBB3_4
# %bb.3:
	mov	rax, qword ptr [rsp + 8*rax + 56]
	not	cl
                                        # kill: def $cl killed $cl killed $ecx
	shl	rax, cl
	add	rax, rax
	or	rdx, rax
.LBB3_4:
	lea	ecx, [rbx + 126]
	mov	eax, ecx
	sar	eax, 6
	and	ecx, 63
	movsxd	r8, eax
	mov	rax, qword ptr [rsp + 8*r8 + 48]
	shr	rax, cl
	cmp	r8d, 2
	jg	.LBB3_6
# %bb.5:
	mov	r8, qword ptr [rsp + 8*r8 + 56]
	not	cl
                                        # kill: def $cl killed $cl killed $ecx
	shl	r8, cl
	add	r8, r8
	or	rax, r8
.LBB3_6:
	add	ebx, 62
	mov	ecx, ebx
	sar	ecx, 6
	and	ebx, 63
	movsxd	r9, ecx
	mov	r8, qword ptr [rsp + 8*r9 + 48]
	mov	ecx, ebx
	shr	r8, cl
	cmp	r9d, 2
	jg	.LBB3_8
# %bb.7:
	mov	r9, qword ptr [rsp + 8*r9 + 56]
	not	bl
	mov	ecx, ebx
	shl	r9, cl
	add	r9, r9
	or	r8, r9
.LBB3_8:
	test	rax, rax
	js	.LBB3_12
# %bb.9:
	mov	rcx, rax
	jmp	.LBB3_13
.LBB3_1:
	movsd	qword ptr [rdx], xmm6
	mov	qword ptr [r8], 0
	xor	eax, eax
	jmp	.LBB3_18
.LBB3_12:
	inc	edx
	mov	r9, rax
	not	r9
	mov	r10, r8
	neg	r10
	mov	rcx, rax
	neg	rcx
	test	r8, r8
	cmovne	rcx, r9
	mov	r8, r10
.LBB3_13:
	mov	r9, rcx
	shr	r9, 32
	cvtsi2sd	xmm1, r9
	mulsd	xmm1, qword ptr [rip + .LCPI3_2]
	shr	r8, 11
	mov	ecx, ecx
	cvtsi2sd	xmm0, rcx
	mulsd	xmm0, qword ptr [rip + .LCPI3_3]
	cvtsi2sd	xmm3, r8
	mulsd	xmm3, qword ptr [rip + .LCPI3_4]
	movapd	xmm2, xmm1
	addsd	xmm2, xmm0
	subsd	xmm1, xmm2
	addsd	xmm1, xmm0
	addsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI3_5] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movapd	xmm0, xmm2
	mulsd	xmm0, xmm3
	movsd	xmm4, qword ptr [rip + .LCPI3_6] # xmm4 = [1.34217729E+8,0.0E+0]
	mulsd	xmm4, xmm2
	movapd	xmm5, xmm4
	subsd	xmm5, xmm2
	subsd	xmm4, xmm5
	movapd	xmm5, xmm2
	subsd	xmm5, xmm4
	movsd	xmm7, qword ptr [rip + .LCPI3_7] # xmm7 = [1.5707963407039642E+0,0.0E+0]
	movapd	xmm8, xmm4
	mulsd	xmm8, xmm7
	subsd	xmm8, xmm0
	movsd	xmm9, qword ptr [rip + .LCPI3_8] # xmm9 = [-1.3909067675399456E-8,0.0E+0]
	mulsd	xmm4, xmm9
	addsd	xmm4, xmm8
	mulsd	xmm7, xmm5
	addsd	xmm7, xmm4
	mulsd	xmm5, xmm9
	addsd	xmm5, xmm7
	mulsd	xmm1, xmm3
	mulsd	xmm2, qword ptr [rip + .LCPI3_9]
	addsd	xmm2, xmm1
	addsd	xmm2, xmm5
	movapd	xmm1, xmm0
	addsd	xmm1, xmm2
	subsd	xmm0, xmm1
	addsd	xmm0, xmm2
	movapd	xmm2, xmmword ptr [rip + .LCPI3_0] # xmm2 = [-0.0E+0,-0.0E+0]
	test	rax, rax
	jns	.LBB3_15
# %bb.14:
	xorpd	xmm1, xmm2
	xorpd	xmm0, xmm2
.LBB3_15:
	mov	rcx, qword ptr [rsp + 40]       # 8-byte Reload
	mov	eax, edx
	neg	eax
	xorpd	xmm3, xmm3
	ucomisd	xmm3, xmm6
	cmovbe	eax, edx
	jbe	.LBB3_17
# %bb.16:
	xorpd	xmm1, xmm2
	xorpd	xmm0, xmm2
.LBB3_17:
	mov	rdx, qword ptr [rsp + 32]       # 8-byte Reload
	and	eax, 3
	movsd	qword ptr [rdx], xmm1
	movsd	qword ptr [rcx], xmm0
.LBB3_18:
	movaps	xmm6, xmmword ptr [rsp + 112]   # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 128]   # 16-byte Reload
	movaps	xmm8, xmmword ptr [rsp + 144]   # 16-byte Reload
	movaps	xmm9, xmmword ptr [rsp + 160]   # 16-byte Reload
	add	rsp, 184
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
	.def	cos;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function cos
.LCPI4_0:
	.quad	0x3de5d93a5acfd57c              # double 1.5896909952115501E-10
.LCPI4_1:
	.quad	0xbe5ae5e68a2b9ceb              # double -2.5050760253406863E-8
.LCPI4_2:
	.quad	0x3ec71de357b1fe7d              # double 2.7557313707070068E-6
.LCPI4_3:
	.quad	0xbf2a01a019c161d5              # double -1.9841269829857949E-4
.LCPI4_4:
	.quad	0x3f8111111110f8a6              # double 0.0083333333333224895
	.zero	8
.LCPI4_5:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI4_6:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI4_7:
	.quad	0xbfc5555555555549              # double -0.16666666666666632
.LCPI4_8:
	.quad	0xbda8fae9be8838d4              # double -1.1359647557788195E-11
.LCPI4_9:
	.quad	0x3e21ee9ebdb4b1c4              # double 2.0875723212981748E-9
.LCPI4_10:
	.quad	0xbe927e4f809c52ad              # double -2.7557314351390663E-7
.LCPI4_11:
	.quad	0x3efa01a019cb1590              # double 2.4801587289476729E-5
.LCPI4_12:
	.quad	0xbf56c16c16c15177              # double -0.001388888888887411
.LCPI4_13:
	.quad	0x3fa555555555554c              # double 0.041666666666666602
.LCPI4_14:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	cos
	.p2align	4, 0x90
cos:                                    # @cos
# %bb.0:
	sub	rsp, 72
	movapd	xmmword ptr [rsp + 48], xmm6    # 16-byte Spill
	movapd	xmm1, xmm0
	ucomisd	xmm0, xmm0
	subsd	xmm0, xmm0
	jp	.LBB4_10
# %bb.1:
	xorpd	xmm2, xmm2
	ucomisd	xmm0, xmm2
	jne	.LBB4_10
	jp	.LBB4_10
# %bb.2:
	lea	rdx, [rsp + 40]
	lea	r8, [rsp + 32]
	movapd	xmm0, xmm1
	call	remPio2
	movsd	xmm1, qword ptr [rsp + 40]      # xmm1 = mem[0],zero
	movsd	xmm2, qword ptr [rsp + 32]      # xmm2 = mem[0],zero
	movapd	xmm3, xmm1
	mulsd	xmm3, xmm1
	cmp	eax, 1
	jg	.LBB4_7
# %bb.3:
	test	eax, eax
	jne	.LBB4_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI4_8] # xmm0 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_9]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_10]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_11]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_12]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_13]
	mulsd	xmm0, xmm3
	movsd	xmm4, qword ptr [rip + .LCPI4_6] # xmm4 = [5.0E-1,0.0E+0]
	mulsd	xmm4, xmm3
	movsd	xmm5, qword ptr [rip + .LCPI4_14] # xmm5 = [1.0E+0,0.0E+0]
	movapd	xmm6, xmm5
	subsd	xmm6, xmm4
	subsd	xmm5, xmm6
	subsd	xmm5, xmm4
	mulsd	xmm2, xmm1
	mulsd	xmm0, xmm3
	subsd	xmm0, xmm2
	addsd	xmm0, xmm5
	addsd	xmm0, xmm6
	jmp	.LBB4_10
.LBB4_7:
	cmp	eax, 2
	jne	.LBB4_8
# %bb.6:
	movsd	xmm0, qword ptr [rip + .LCPI4_8] # xmm0 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_9]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_10]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_11]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_12]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_13]
	mulsd	xmm0, xmm3
	movsd	xmm4, qword ptr [rip + .LCPI4_6] # xmm4 = [5.0E-1,0.0E+0]
	mulsd	xmm4, xmm3
	movsd	xmm5, qword ptr [rip + .LCPI4_14] # xmm5 = [1.0E+0,0.0E+0]
	movapd	xmm6, xmm5
	subsd	xmm6, xmm4
	subsd	xmm5, xmm6
	subsd	xmm5, xmm4
	mulsd	xmm2, xmm1
	mulsd	xmm0, xmm3
	subsd	xmm0, xmm2
	addsd	xmm0, xmm5
	addsd	xmm0, xmm6
	xorpd	xmm0, xmmword ptr [rip + .LCPI4_5]
	jmp	.LBB4_10
.LBB4_5:
	movsd	xmm0, qword ptr [rip + .LCPI4_0] # xmm0 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_1]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_2]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_3]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_4]
	movapd	xmm4, xmmword ptr [rip + .LCPI4_5] # xmm4 = [-0.0E+0,-0.0E+0]
	movapd	xmm5, xmm3
	xorpd	xmm5, xmm4
	mulsd	xmm5, xmm1
	mulsd	xmm0, xmm5
	movsd	xmm6, qword ptr [rip + .LCPI4_6] # xmm6 = [5.0E-1,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm0
	mulsd	xmm6, xmm3
	subsd	xmm6, xmm2
	mulsd	xmm5, qword ptr [rip + .LCPI4_7]
	addsd	xmm5, xmm6
	subsd	xmm1, xmm5
	xorpd	xmm1, xmm4
	jmp	.LBB4_9
.LBB4_8:
	movsd	xmm0, qword ptr [rip + .LCPI4_0] # xmm0 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_1]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_2]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_3]
	mulsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI4_4]
	movapd	xmm4, xmmword ptr [rip + .LCPI4_5] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm3
	mulsd	xmm4, xmm1
	mulsd	xmm0, xmm4
	movsd	xmm5, qword ptr [rip + .LCPI4_6] # xmm5 = [5.0E-1,0.0E+0]
	mulsd	xmm5, xmm2
	addsd	xmm5, xmm0
	mulsd	xmm5, xmm3
	mulsd	xmm4, qword ptr [rip + .LCPI4_7]
	subsd	xmm5, xmm2
	addsd	xmm4, xmm5
	subsd	xmm1, xmm4
.LBB4_9:
	movapd	xmm0, xmm1
.LBB4_10:
	movaps	xmm6, xmmword ptr [rsp + 48]    # 16-byte Reload
	add	rsp, 72
	ret
                                        # -- End function
	.def	tan;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function tan
.LCPI5_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI5_1:
	.quad	0x3e2ffffffffdb73d              # double 3.7252902984E-9
.LCPI5_2:
	.quad	0x3de5d93a5acfd57c              # double 1.5896909952115501E-10
.LCPI5_3:
	.quad	0xbe5ae5e68a2b9ceb              # double -2.5050760253406863E-8
.LCPI5_4:
	.quad	0x3ec71de357b1fe7d              # double 2.7557313707070068E-6
.LCPI5_5:
	.quad	0xbf2a01a019c161d5              # double -1.9841269829857949E-4
.LCPI5_6:
	.quad	0x3f8111111110f8a6              # double 0.0083333333333224895
.LCPI5_7:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI5_8:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI5_9:
	.quad	0xbfc5555555555549              # double -0.16666666666666632
.LCPI5_10:
	.quad	0xbda8fae9be8838d4              # double -1.1359647557788195E-11
.LCPI5_11:
	.quad	0x3e21ee9ebdb4b1c4              # double 2.0875723212981748E-9
.LCPI5_12:
	.quad	0xbe927e4f809c52ad              # double -2.7557314351390663E-7
.LCPI5_13:
	.quad	0x3efa01a019cb1590              # double 2.4801587289476729E-5
.LCPI5_14:
	.quad	0xbf56c16c16c15177              # double -0.001388888888887411
.LCPI5_15:
	.quad	0x3fa555555555554c              # double 0.041666666666666602
.LCPI5_16:
	.quad	0x3ff0000000000000              # double 1
.LCPI5_17:
	.quad	0x41a0000002000000              # double 134217729
	.text
	.globl	tan
	.p2align	4, 0x90
tan:                                    # @tan
# %bb.0:
	sub	rsp, 136
	movapd	xmmword ptr [rsp + 112], xmm10  # 16-byte Spill
	movapd	xmmword ptr [rsp + 96], xmm9    # 16-byte Spill
	movapd	xmmword ptr [rsp + 80], xmm8    # 16-byte Spill
	movapd	xmmword ptr [rsp + 64], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp + 48], xmm6    # 16-byte Spill
	movapd	xmm1, xmm0
	ucomisd	xmm0, xmm0
	subsd	xmm0, xmm0
	jp	.LBB5_8
# %bb.1:
	xorpd	xmm2, xmm2
	ucomisd	xmm0, xmm2
	jne	.LBB5_8
	jp	.LBB5_8
# %bb.2:
	movapd	xmm0, xmmword ptr [rip + .LCPI5_0] # xmm0 = [NaN,NaN]
	andpd	xmm0, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI5_1] # xmm2 = [3.7252902984E-9,0.0E+0]
	ucomisd	xmm2, xmm0
	jbe	.LBB5_4
# %bb.3:
	movapd	xmm0, xmm1
	jmp	.LBB5_8
.LBB5_4:
	lea	rdx, [rsp + 40]
	lea	r8, [rsp + 32]
	movapd	xmm0, xmm1
	call	remPio2
	movsd	xmm2, qword ptr [rsp + 40]      # xmm2 = mem[0],zero
	movapd	xmm0, xmm2
	mulsd	xmm0, xmm2
	movsd	xmm1, qword ptr [rip + .LCPI5_2] # xmm1 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI5_3]
	movsd	xmm3, qword ptr [rsp + 32]      # xmm3 = mem[0],zero
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI5_4]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI5_5]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI5_6]
	movapd	xmm4, xmmword ptr [rip + .LCPI5_7] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm0
	mulsd	xmm4, xmm2
	mulsd	xmm1, xmm4
	movsd	xmm5, qword ptr [rip + .LCPI5_8] # xmm5 = [5.0E-1,0.0E+0]
	movapd	xmm6, xmm3
	mulsd	xmm6, xmm5
	addsd	xmm6, xmm1
	mulsd	xmm6, xmm0
	subsd	xmm6, xmm3
	mulsd	xmm4, qword ptr [rip + .LCPI5_9]
	addsd	xmm4, xmm6
	movapd	xmm1, xmm2
	movsd	xmm6, qword ptr [rip + .LCPI5_10] # xmm6 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm6, xmm0
	addsd	xmm6, qword ptr [rip + .LCPI5_11]
	mulsd	xmm6, xmm0
	addsd	xmm6, qword ptr [rip + .LCPI5_12]
	mulsd	xmm3, xmm2
	mulsd	xmm6, xmm0
	addsd	xmm6, qword ptr [rip + .LCPI5_13]
	subsd	xmm2, xmm4
	mulsd	xmm6, xmm0
	addsd	xmm6, qword ptr [rip + .LCPI5_14]
	subsd	xmm1, xmm2
	mulsd	xmm6, xmm0
	addsd	xmm6, qword ptr [rip + .LCPI5_15]
	subsd	xmm1, xmm4
	mulsd	xmm6, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm7, qword ptr [rip + .LCPI5_16] # xmm7 = [1.0E+0,0.0E+0]
	movapd	xmm4, xmm7
	subsd	xmm4, xmm5
	subsd	xmm7, xmm4
	subsd	xmm7, xmm5
	mulsd	xmm6, xmm0
	subsd	xmm6, xmm3
	addsd	xmm6, xmm7
	movapd	xmm5, xmm4
	addsd	xmm5, xmm6
	subsd	xmm4, xmm5
	addsd	xmm4, xmm6
	test	al, 1
	jne	.LBB5_6
# %bb.5:
	movapd	xmm0, xmm2
	movapd	xmm3, xmm1
	movapd	xmm2, xmm5
	movapd	xmm1, xmm4
	jmp	.LBB5_7
.LBB5_6:
	movapd	xmm0, xmmword ptr [rip + .LCPI5_7] # xmm0 = [-0.0E+0,-0.0E+0]
	xorpd	xmm5, xmm0
	xorpd	xmm4, xmm0
	movapd	xmm0, xmm5
	movapd	xmm3, xmm4
.LBB5_7:
	movapd	xmm4, xmm0
	divsd	xmm4, xmm2
	movapd	xmm5, xmm2
	mulsd	xmm5, xmm4
	movsd	xmm6, qword ptr [rip + .LCPI5_17] # xmm6 = [1.34217729E+8,0.0E+0]
	movapd	xmm7, xmm4
	mulsd	xmm7, xmm6
	movapd	xmm8, xmm7
	subsd	xmm8, xmm4
	subsd	xmm7, xmm8
	movapd	xmm8, xmm4
	subsd	xmm8, xmm7
	mulsd	xmm6, xmm2
	movapd	xmm9, xmm6
	subsd	xmm9, xmm2
	subsd	xmm6, xmm9
	movapd	xmm9, xmm2
	subsd	xmm9, xmm6
	movapd	xmm10, xmm7
	mulsd	xmm10, xmm6
	subsd	xmm10, xmm5
	mulsd	xmm7, xmm9
	addsd	xmm7, xmm10
	mulsd	xmm6, xmm8
	addsd	xmm6, xmm7
	mulsd	xmm9, xmm8
	addsd	xmm9, xmm6
	subsd	xmm0, xmm5
	subsd	xmm0, xmm9
	addsd	xmm0, xmm3
	mulsd	xmm1, xmm4
	subsd	xmm0, xmm1
	divsd	xmm0, xmm2
	addsd	xmm0, xmm4
.LBB5_8:
	movaps	xmm6, xmmword ptr [rsp + 48]    # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 64]    # 16-byte Reload
	movaps	xmm8, xmmword ptr [rsp + 80]    # 16-byte Reload
	movaps	xmm9, xmmword ptr [rsp + 96]    # 16-byte Reload
	movaps	xmm10, xmmword ptr [rsp + 112]  # 16-byte Reload
	add	rsp, 136
	ret
                                        # -- End function
	.def	atan;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function atan
.LCPI6_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI6_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI6_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI6_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI6_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI6_5:
	.quad	0xbff0000000000000              # double -1
.LCPI6_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI6_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI6_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI6_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI6_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI6_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI6_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI6_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI6_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI6_15:
	.quad	0x4000000000000000              # double 2
.LCPI6_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI6_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI6_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI6_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI6_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI6_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI6_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI6_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI6_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI6_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI6_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI6_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI6_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI6_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	atan
	.p2align	4, 0x90
atan:                                   # @atan
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomisd	xmm0, xmm0
	jp	.LBB6_14
# %bb.1:
	movapd	xmm2, xmmword ptr [rip + .LCPI6_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm0
	maxsd	xmm2, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI6_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB6_3
# %bb.2:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI6_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB6_10
	jmp	.LBB6_14
.LBB6_3:
	movsd	xmm1, qword ptr [rip + .LCPI6_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB6_5
# %bb.4:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI6_5]
	movsd	xmm3, qword ptr [rip + .LCPI6_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI6_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI6_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB6_10
.LBB6_5:
	movsd	xmm1, qword ptr [rip + .LCPI6_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB6_7
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI6_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI6_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI6_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI6_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB6_10
.LBB6_7:
	movsd	xmm1, qword ptr [rip + .LCPI6_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB6_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI6_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI6_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI6_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI6_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI6_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB6_10
.LBB6_9:
	movsd	xmm1, qword ptr [rip + .LCPI6_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI6_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI6_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB6_10:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI6_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI6_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI6_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI6_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI6_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI6_24]
	movsd	xmm6, qword ptr [rip + .LCPI6_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI6_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI6_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI6_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI6_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB6_12
# %bb.11:
	subsd	xmm1, xmm6
	jmp	.LBB6_13
.LBB6_12:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB6_13:
	movapd	xmm2, xmmword ptr [rip + .LCPI6_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm1
	xorpd	xmm3, xmm3
	cmpltsd	xmm0, xmm3
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
.LBB6_14:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
                                        # -- End function
	.def	log;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function log
.LCPI7_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI7_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI7_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI7_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI7_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI7_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI7_6:
	.quad	0xbff0000000000000              # double -1
.LCPI7_7:
	.quad	0x4000000000000000              # double 2
.LCPI7_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI7_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI7_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI7_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI7_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI7_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI7_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI7_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI7_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	log
	.p2align	4, 0x90
log:                                    # @log
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomisd	xmm0, xmm0
	jp	.LBB7_9
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB7_3
# %bb.2:
	movsd	xmm0, qword ptr [rip + .LCPI7_0] # xmm0 = [NaN,0.0E+0]
	jmp	.LBB7_9
.LBB7_3:
	ucomisd	xmm0, xmm1
	jne	.LBB7_5
	jp	.LBB7_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI7_1] # xmm0 = [-Inf,0.0E+0]
	jmp	.LBB7_9
.LBB7_5:
	ucomisd	xmm0, qword ptr [rip + .LCPI7_2]
	ja	.LBB7_9
# %bb.6:
	movq	rcx, xmm0
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	r8, 4503599627370495
	lea	r9, [r8 + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI7_3]
	movq	r10, xmm0
	mov	rax, r10
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, r9
	cmovb	rcx, r10
	cmovae	eax, edx
	and	rcx, r8
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm2, rdx
	xor	ecx, ecx
	ucomisd	xmm2, qword ptr [rip + .LCPI7_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI7_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB7_8
# %bb.7:
	mulsd	xmm2, xmm1
.LBB7_8:
	addsd	xmm2, qword ptr [rip + .LCPI7_6]
	movsd	xmm0, qword ptr [rip + .LCPI7_7] # xmm0 = [2.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	movapd	xmm3, xmm2
	divsd	xmm3, xmm0
	movapd	xmm0, xmm3
	mulsd	xmm0, xmm3
	movapd	xmm5, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI7_8] # xmm4 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI7_9]
	add	eax, ecx
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI7_10]
	movsd	xmm6, qword ptr [rip + .LCPI7_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI7_12]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI7_13]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI7_14]
	mulsd	xmm4, xmm5
	mulsd	xmm6, xmm0
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, eax
	addsd	xmm6, xmm4
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI7_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm0
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	subsd	xmm1, xmm2
	mulsd	xmm0, qword ptr [rip + .LCPI7_16]
	subsd	xmm0, xmm1
.LBB7_9:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
                                        # -- End function
	.def	exp;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function exp
.LCPI8_0:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI8_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI8_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI8_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI8_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI8_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI8_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI8_7:
	.quad	0xbff0000000000000              # double -1
.LCPI8_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI8_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI8_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI8_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI8_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI8_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI8_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI8_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI8_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI8_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI8_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI8_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI8_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI8_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	exp
	.p2align	4, 0x90
exp:                                    # @exp
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB8_10
# %bb.1:
	ucomisd	xmm0, qword ptr [rip + .LCPI8_1]
	jbe	.LBB8_3
# %bb.2:
	movsd	xmm0, qword ptr [rip + .LCPI8_0] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB8_3:
	xorpd	xmm1, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI8_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm0
	ja	.LBB8_9
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI8_3] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI8_4]
	movsd	xmm2, qword ptr [rip + .LCPI8_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB8_8
# %bb.5:
	ucomisd	xmm1, xmm1
	jp	.LBB8_8
# %bb.6:
	ucomisd	xmm1, qword ptr [rip + .LCPI8_6]
	jae	.LBB8_8
# %bb.7:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI8_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB8_8:
	movsd	xmm2, qword ptr [rip + .LCPI8_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI8_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI8_10] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_11]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_12]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_13]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_4]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI8_21] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	addsd	xmm0, xmm3
	cvttsd2si	rax, xmm1
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm2, rcx
	mulsd	xmm2, xmm0
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm2
.LBB8_9:
	movapd	xmm0, xmm1
.LBB8_10:
	ret
                                        # -- End function
	.def	pow;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function pow
.LCPI9_0:
	.quad	0x3ff0000000000000              # double 1
.LCPI9_1:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI9_2:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI9_3:
	.quad	0xbff0000000000000              # double -1
.LCPI9_4:
	.quad	0x7ff8000000000000              # double NaN
	.zero	8
.LCPI9_5:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI9_6:
	.quad	0xffefffffffffffff              # double -1.7976931348623157E+308
.LCPI9_7:
	.quad	0xc350000000000000              # double -18014398509481984
.LCPI9_8:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI9_9:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI9_10:
	.quad	0x4000000000000000              # double 2
.LCPI9_11:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI9_12:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI9_13:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI9_14:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI9_15:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI9_16:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI9_17:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI9_18:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI9_19:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
.LCPI9_20:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI9_21:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI9_22:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI9_23:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI9_24:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI9_25:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI9_26:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI9_27:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI9_28:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI9_29:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI9_30:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI9_31:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI9_32:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI9_33:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI9_34:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI9_35:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI9_36:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI9_37:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI9_38:
	.quad	0x4350000000000000              # double 18014398509481984
	.text
	.globl	pow
	.p2align	4, 0x90
pow:                                    # @pow
# %bb.0:
	sub	rsp, 72
	movapd	xmmword ptr [rsp + 48], xmm9    # 16-byte Spill
	movapd	xmmword ptr [rsp + 32], xmm8    # 16-byte Spill
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	xorpd	xmm2, xmm2
	ucomisd	xmm1, xmm2
	jne	.LBB9_3
	jp	.LBB9_3
# %bb.1:
	movsd	xmm2, qword ptr [rip + .LCPI9_0] # xmm2 = [1.0E+0,0.0E+0]
.LBB9_2:
	movapd	xmm0, xmm2
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	movaps	xmm8, xmmword ptr [rsp + 32]    # 16-byte Reload
	movaps	xmm9, xmmword ptr [rsp + 48]    # 16-byte Reload
	add	rsp, 72
	ret
.LBB9_3:
	ucomisd	xmm0, xmm2
	jne	.LBB9_6
	jp	.LBB9_6
# %bb.4:
	ucomisd	xmm1, xmm2
	ja	.LBB9_2
	jmp	.LBB9_5
.LBB9_6:
	ucomisd	xmm0, xmm2
	jbe	.LBB9_14
# %bb.7:
	ucomisd	xmm0, qword ptr [rip + .LCPI9_37]
	ja	.LBB9_11
# %bb.8:
	movq	rcx, xmm0
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	r8, 4503599627370495
	lea	r9, [r8 + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI9_38]
	movq	r10, xmm0
	mov	rax, r10
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, r9
	cmovb	rcx, r10
	cmovae	eax, edx
	and	rcx, r8
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm3, rdx
	xor	ecx, ecx
	ucomisd	xmm3, qword ptr [rip + .LCPI9_8]
	seta	cl
	movsd	xmm2, qword ptr [rip + .LCPI9_9] # xmm2 = [5.0E-1,0.0E+0]
	jbe	.LBB9_10
# %bb.9:
	mulsd	xmm3, xmm2
.LBB9_10:
	add	eax, ecx
	addsd	xmm3, qword ptr [rip + .LCPI9_3]
	mulsd	xmm2, xmm3
	mulsd	xmm2, xmm3
	movsd	xmm0, qword ptr [rip + .LCPI9_10] # xmm0 = [2.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	movapd	xmm4, xmm3
	divsd	xmm4, xmm0
	movapd	xmm0, xmm4
	mulsd	xmm0, xmm4
	movapd	xmm5, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm6, qword ptr [rip + .LCPI9_11] # xmm6 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI9_12]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI9_13]
	mulsd	xmm6, xmm5
	movsd	xmm7, qword ptr [rip + .LCPI9_14] # xmm7 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm7, xmm5
	addsd	xmm7, qword ptr [rip + .LCPI9_15]
	mulsd	xmm7, xmm5
	addsd	xmm7, qword ptr [rip + .LCPI9_16]
	mulsd	xmm7, xmm5
	addsd	xmm7, qword ptr [rip + .LCPI9_17]
	mulsd	xmm7, xmm0
	addsd	xmm7, xmm6
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, eax
	addsd	xmm7, xmm2
	movsd	xmm5, qword ptr [rip + .LCPI9_18] # xmm5 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm5, xmm0
	mulsd	xmm7, xmm4
	addsd	xmm7, xmm5
	subsd	xmm2, xmm7
	subsd	xmm2, xmm3
	mulsd	xmm0, qword ptr [rip + .LCPI9_19]
	subsd	xmm0, xmm2
.LBB9_11:
	mulsd	xmm0, xmm1
	ucomisd	xmm0, xmm0
	jp	.LBB9_42
# %bb.12:
	ucomisd	xmm0, qword ptr [rip + .LCPI9_21]
	jbe	.LBB9_20
.LBB9_5:
	movsd	xmm2, qword ptr [rip + .LCPI9_20] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB9_2
.LBB9_14:
	movsd	xmm4, qword ptr [rip + .LCPI9_1] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm1
	movapd	xmm3, xmm1
	jae	.LBB9_18
# %bb.15:
	ucomisd	xmm1, xmm1
	movapd	xmm3, xmm1
	jp	.LBB9_18
# %bb.16:
	ucomisd	xmm1, qword ptr [rip + .LCPI9_2]
	movapd	xmm3, xmm1
	jae	.LBB9_18
# %bb.17:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm5, qword ptr [rip + .LCPI9_3] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm2
	movapd	xmm3, xmm1
	cmpltsd	xmm3, xmm2
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm2
	orpd	xmm3, xmm5
.LBB9_18:
	ucomisd	xmm3, xmm1
	jne	.LBB9_19
	jnp	.LBB9_26
.LBB9_19:
	movsd	xmm2, qword ptr [rip + .LCPI9_4] # xmm2 = [NaN,0.0E+0]
	jmp	.LBB9_2
.LBB9_20:
	xorpd	xmm2, xmm2
	movsd	xmm1, qword ptr [rip + .LCPI9_22] # xmm1 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm1, xmm0
	ja	.LBB9_2
# %bb.21:
	movsd	xmm1, qword ptr [rip + .LCPI9_23] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI9_9]
	movsd	xmm2, qword ptr [rip + .LCPI9_1] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB9_25
# %bb.22:
	ucomisd	xmm1, xmm1
	jp	.LBB9_25
# %bb.23:
	ucomisd	xmm1, qword ptr [rip + .LCPI9_2]
	jae	.LBB9_25
# %bb.24:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI9_3] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB9_25:
	movsd	xmm2, qword ptr [rip + .LCPI9_24] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI9_25] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI9_26] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_27]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_28]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_29]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_30]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_31]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_32]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_33]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_34]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_35]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_36]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI9_9]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI9_0] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	addsd	xmm0, xmm3
	cvttsd2si	rax, xmm1
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm1, rcx
	mulsd	xmm1, xmm0
	shl	rax, 52
	add	rax, rdx
	movq	xmm2, rax
	mulsd	xmm2, xmm1
	jmp	.LBB9_2
.LBB9_26:
	movapd	xmm5, xmmword ptr [rip + .LCPI9_5] # xmm5 = [-0.0E+0,-0.0E+0]
	xorpd	xmm5, xmm0
	ucomisd	xmm0, xmm0
	jp	.LBB9_31
# %bb.27:
	movsd	xmm2, qword ptr [rip + .LCPI9_6] # xmm2 = [-1.7976931348623157E+308,0.0E+0]
	ucomisd	xmm2, xmm0
	ja	.LBB9_31
# %bb.28:
	movq	rcx, xmm5
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	r8, 4503599627370495
	lea	r9, [r8 + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI9_7]
	movq	r10, xmm0
	mov	rax, r10
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, r9
	cmovb	rcx, r10
	cmovae	eax, edx
	and	rcx, r8
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm2, rdx
	xor	ecx, ecx
	ucomisd	xmm2, qword ptr [rip + .LCPI9_8]
	seta	cl
	movsd	xmm0, qword ptr [rip + .LCPI9_9] # xmm0 = [5.0E-1,0.0E+0]
	jbe	.LBB9_30
# %bb.29:
	mulsd	xmm2, xmm0
.LBB9_30:
	add	eax, ecx
	addsd	xmm2, qword ptr [rip + .LCPI9_3]
	mulsd	xmm0, xmm2
	mulsd	xmm0, xmm2
	movsd	xmm5, qword ptr [rip + .LCPI9_10] # xmm5 = [2.0E+0,0.0E+0]
	addsd	xmm5, xmm2
	movapd	xmm6, xmm2
	divsd	xmm6, xmm5
	movapd	xmm5, xmm6
	mulsd	xmm5, xmm6
	movapd	xmm7, xmm5
	mulsd	xmm7, xmm5
	movsd	xmm8, qword ptr [rip + .LCPI9_11] # xmm8 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm8, xmm7
	addsd	xmm8, qword ptr [rip + .LCPI9_12]
	mulsd	xmm8, xmm7
	addsd	xmm8, qword ptr [rip + .LCPI9_13]
	mulsd	xmm8, xmm7
	movsd	xmm9, qword ptr [rip + .LCPI9_14] # xmm9 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm9, xmm7
	addsd	xmm9, qword ptr [rip + .LCPI9_15]
	mulsd	xmm9, xmm7
	addsd	xmm9, qword ptr [rip + .LCPI9_16]
	mulsd	xmm9, xmm7
	addsd	xmm9, qword ptr [rip + .LCPI9_17]
	mulsd	xmm9, xmm5
	addsd	xmm9, xmm8
	xorps	xmm5, xmm5
	cvtsi2sd	xmm5, eax
	addsd	xmm9, xmm0
	movsd	xmm7, qword ptr [rip + .LCPI9_18] # xmm7 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm7, xmm5
	mulsd	xmm9, xmm6
	addsd	xmm9, xmm7
	subsd	xmm0, xmm9
	subsd	xmm0, xmm2
	mulsd	xmm5, qword ptr [rip + .LCPI9_19]
	subsd	xmm5, xmm0
.LBB9_31:
	mulsd	xmm5, xmm1
	ucomisd	xmm5, xmm5
	jp	.LBB9_43
# %bb.32:
	ucomisd	xmm5, qword ptr [rip + .LCPI9_21]
	jbe	.LBB9_34
# %bb.33:
	movsd	xmm2, qword ptr [rip + .LCPI9_20] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB9_40
.LBB9_34:
	xorpd	xmm2, xmm2
	movsd	xmm0, qword ptr [rip + .LCPI9_22] # xmm0 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm0, xmm5
	ja	.LBB9_40
# %bb.35:
	movsd	xmm0, qword ptr [rip + .LCPI9_23] # xmm0 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm0, xmm5
	addsd	xmm0, qword ptr [rip + .LCPI9_9]
	ucomisd	xmm4, xmm0
	jae	.LBB9_39
# %bb.36:
	ucomisd	xmm0, xmm0
	jp	.LBB9_39
# %bb.37:
	ucomisd	xmm0, qword ptr [rip + .LCPI9_2]
	jae	.LBB9_39
# %bb.38:
	cvttsd2si	rax, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	movsd	xmm2, qword ptr [rip + .LCPI9_3] # xmm2 = [-1.0E+0,0.0E+0]
	addsd	xmm2, xmm1
	cmpltsd	xmm0, xmm1
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
.LBB9_39:
	movsd	xmm1, qword ptr [rip + .LCPI9_24] # xmm1 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm5, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI9_25] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI9_26] # xmm1 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_27]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_28]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_29]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_30]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_31]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_32]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_33]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_34]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_35]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_36]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI9_9]
	mulsd	xmm1, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI9_0] # xmm4 = [1.0E+0,0.0E+0]
	addsd	xmm1, xmm4
	mulsd	xmm1, xmm2
	addsd	xmm1, xmm4
	cvttsd2si	rax, xmm0
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm0, rcx
	mulsd	xmm0, xmm1
	shl	rax, 52
	add	rax, rdx
	movq	xmm2, rax
	mulsd	xmm2, xmm0
.LBB9_40:
	cvttsd2si	rax, xmm3
	test	al, 1
	je	.LBB9_2
# %bb.41:
	xorpd	xmm2, xmmword ptr [rip + .LCPI9_5]
	jmp	.LBB9_2
.LBB9_42:
	movapd	xmm2, xmm0
	jmp	.LBB9_2
.LBB9_43:
	movapd	xmm2, xmm5
	jmp	.LBB9_40
                                        # -- End function
	.def	sinf;
	.scl	2;
	.type	32;
	.endef
	.globl	sinf                            # -- Begin function sinf
	.p2align	4, 0x90
sinf:                                   # @sinf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	sin
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	cosf;
	.scl	2;
	.type	32;
	.endef
	.globl	cosf                            # -- Begin function cosf
	.p2align	4, 0x90
cosf:                                   # @cosf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	cos
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	tanf;
	.scl	2;
	.type	32;
	.endef
	.globl	tanf                            # -- Begin function tanf
	.p2align	4, 0x90
tanf:                                   # @tanf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	tan
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	atanf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function atanf
.LCPI13_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI13_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI13_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI13_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI13_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI13_5:
	.quad	0xbff0000000000000              # double -1
.LCPI13_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI13_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI13_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI13_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI13_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI13_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI13_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI13_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI13_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI13_15:
	.quad	0x4000000000000000              # double 2
.LCPI13_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI13_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI13_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI13_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI13_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI13_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI13_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI13_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI13_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI13_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI13_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI13_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI13_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI13_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	atanf
	.p2align	4, 0x90
atanf:                                  # @atanf
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomiss	xmm0, xmm0
	jp	.LBB13_18
# %bb.1:
	cvtss2sd	xmm2, xmm0
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB13_3
# %bb.2:
	xorps	xmm2, xmmword ptr [rip + .LCPI13_0]
.LBB13_3:
	movsd	xmm4, qword ptr [rip + .LCPI13_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB13_5
# %bb.4:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI13_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB13_12
	jmp	.LBB13_18
.LBB13_5:
	movsd	xmm1, qword ptr [rip + .LCPI13_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB13_7
# %bb.6:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI13_5]
	movsd	xmm3, qword ptr [rip + .LCPI13_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI13_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI13_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB13_12
.LBB13_7:
	movsd	xmm1, qword ptr [rip + .LCPI13_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB13_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI13_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI13_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI13_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI13_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB13_12
.LBB13_9:
	movsd	xmm1, qword ptr [rip + .LCPI13_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB13_11
# %bb.10:
	movsd	xmm1, qword ptr [rip + .LCPI13_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI13_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI13_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI13_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI13_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB13_12
.LBB13_11:
	movsd	xmm1, qword ptr [rip + .LCPI13_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI13_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI13_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB13_12:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI13_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI13_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI13_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI13_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI13_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI13_24]
	movsd	xmm6, qword ptr [rip + .LCPI13_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI13_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI13_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI13_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI13_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB13_14
# %bb.13:
	subsd	xmm1, xmm6
	jmp	.LBB13_15
.LBB13_14:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB13_15:
	xorpd	xmm2, xmm2
	ucomiss	xmm2, xmm0
	jbe	.LBB13_17
# %bb.16:
	xorpd	xmm1, xmmword ptr [rip + .LCPI13_0]
.LBB13_17:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB13_18:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
                                        # -- End function
	.def	logf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function logf
.LCPI14_0:
	.long	0x7fc00000                      # float NaN
.LCPI14_1:
	.long	0xff800000                      # float -Inf
.LCPI14_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI14_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI14_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI14_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI14_6:
	.quad	0xbff0000000000000              # double -1
.LCPI14_7:
	.quad	0x4000000000000000              # double 2
.LCPI14_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI14_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI14_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI14_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI14_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI14_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI14_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI14_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI14_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	logf
	.p2align	4, 0x90
logf:                                   # @logf
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomiss	xmm0, xmm0
	jp	.LBB14_9
# %bb.1:
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB14_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI14_0] # xmm0 = [NaN,0.0E+0,0.0E+0,0.0E+0]
	jmp	.LBB14_9
.LBB14_3:
	ucomiss	xmm0, xmm1
	jne	.LBB14_5
	jp	.LBB14_5
# %bb.4:
	movss	xmm0, dword ptr [rip + .LCPI14_1] # xmm0 = [-Inf,0.0E+0,0.0E+0,0.0E+0]
	jmp	.LBB14_9
.LBB14_5:
	xorps	xmm1, xmm1
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI14_2]
	ja	.LBB14_9
# %bb.6:
	movq	rcx, xmm1
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	r8, 4503599627370495
	lea	r9, [r8 + 1]
	mulsd	xmm1, qword ptr [rip + .LCPI14_3]
	movq	r10, xmm1
	mov	rax, r10
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, r9
	cmovb	rcx, r10
	cmovae	eax, edx
	and	rcx, r8
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm0, rdx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI14_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI14_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB14_8
# %bb.7:
	mulsd	xmm0, xmm1
.LBB14_8:
	add	eax, ecx
	addsd	xmm0, qword ptr [rip + .LCPI14_6]
	movsd	xmm3, qword ptr [rip + .LCPI14_7] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm0
	movapd	xmm2, xmm0
	divsd	xmm2, xmm3
	movapd	xmm3, xmm2
	mulsd	xmm3, xmm2
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	movsd	xmm5, qword ptr [rip + .LCPI14_8] # xmm5 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI14_9]
	mulsd	xmm1, xmm0
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI14_10]
	movsd	xmm6, qword ptr [rip + .LCPI14_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI14_12]
	mulsd	xmm1, xmm0
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI14_13]
	mulsd	xmm5, xmm4
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI14_14]
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm5
	xorps	xmm3, xmm3
	cvtsi2sd	xmm3, eax
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI14_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	mulsd	xmm3, qword ptr [rip + .LCPI14_16]
	subsd	xmm1, xmm0
	subsd	xmm3, xmm1
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm3
.LBB14_9:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
                                        # -- End function
	.def	expf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function expf
.LCPI15_0:
	.long	0x7f800000                      # float +Inf
	.zero	4
.LCPI15_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI15_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI15_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI15_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI15_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI15_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI15_7:
	.quad	0xbff0000000000000              # double -1
.LCPI15_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI15_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI15_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI15_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI15_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI15_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI15_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI15_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI15_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI15_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI15_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI15_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI15_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI15_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	expf
	.p2align	4, 0x90
expf:                                   # @expf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB15_9
# %bb.1:
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI15_1]
	jbe	.LBB15_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI15_0] # xmm0 = [+Inf,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB15_3:
	xorps	xmm0, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI15_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm1
	ja	.LBB15_9
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI15_3] # xmm0 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, qword ptr [rip + .LCPI15_4]
	movsd	xmm2, qword ptr [rip + .LCPI15_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm0
	jae	.LBB15_8
# %bb.5:
	ucomisd	xmm0, xmm0
	jp	.LBB15_8
# %bb.6:
	ucomisd	xmm0, qword ptr [rip + .LCPI15_6]
	jae	.LBB15_8
# %bb.7:
	cvttsd2si	rax, xmm0
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI15_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm0, xmm2
	andpd	xmm3, xmm0
	andnpd	xmm0, xmm2
	orpd	xmm0, xmm3
.LBB15_8:
	movsd	xmm2, qword ptr [rip + .LCPI15_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm1, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI15_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm1
	movsd	xmm1, qword ptr [rip + .LCPI15_10] # xmm1 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_11]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_12]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_13]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_14]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_15]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_20]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI15_4]
	mulsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI15_21] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm1, xmm3
	mulsd	xmm1, xmm2
	addsd	xmm1, xmm3
	cvttsd2si	rax, xmm0
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm0, rcx
	mulsd	xmm0, xmm1
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm0
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB15_9:
	ret
                                        # -- End function
	.def	powf;
	.scl	2;
	.type	32;
	.endef
	.globl	powf                            # -- Begin function powf
	.p2align	4, 0x90
powf:                                   # @powf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	pow
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_sqrtf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_sqrtf                       # -- Begin function _xm_sqrtf
	.p2align	4, 0x90
_xm_sqrtf:                              # @_xm_sqrtf
# %bb.0:
	#APP

	sqrtss	xmm0, xmm0

	#NO_APP
	ret
                                        # -- End function
	.def	_xm_sqrt;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_sqrt                        # -- Begin function _xm_sqrt
	.p2align	4, 0x90
_xm_sqrt:                               # @_xm_sqrt
# %bb.0:
	#APP

	sqrtsd	xmm0, xmm0

	#NO_APP
	ret
                                        # -- End function
	.def	_xm_sinf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_sinf                        # -- Begin function _xm_sinf
	.p2align	4, 0x90
_xm_sinf:                               # @_xm_sinf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	sin
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_sin;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_sin                         # -- Begin function _xm_sin
	.p2align	4, 0x90
_xm_sin:                                # @_xm_sin
# %bb.0:
	jmp	sin                             # TAILCALL
                                        # -- End function
	.def	_xm_cosf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_cosf                        # -- Begin function _xm_cosf
	.p2align	4, 0x90
_xm_cosf:                               # @_xm_cosf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	cos
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_cos;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_cos                         # -- Begin function _xm_cos
	.p2align	4, 0x90
_xm_cos:                                # @_xm_cos
# %bb.0:
	jmp	cos                             # TAILCALL
                                        # -- End function
	.def	_xm_tanf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_tanf                        # -- Begin function _xm_tanf
	.p2align	4, 0x90
_xm_tanf:                               # @_xm_tanf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	tan
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_tan;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_tan                         # -- Begin function _xm_tan
	.p2align	4, 0x90
_xm_tan:                                # @_xm_tan
# %bb.0:
	jmp	tan                             # TAILCALL
                                        # -- End function
	.def	_xm_atanf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_atanf
.LCPI25_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI25_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI25_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI25_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI25_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI25_5:
	.quad	0xbff0000000000000              # double -1
.LCPI25_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI25_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI25_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI25_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI25_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI25_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI25_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI25_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI25_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI25_15:
	.quad	0x4000000000000000              # double 2
.LCPI25_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI25_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI25_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI25_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI25_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI25_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI25_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI25_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI25_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI25_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI25_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI25_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI25_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI25_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	_xm_atanf
	.p2align	4, 0x90
_xm_atanf:                              # @_xm_atanf
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomiss	xmm0, xmm0
	jp	.LBB25_18
# %bb.1:
	cvtss2sd	xmm2, xmm0
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB25_3
# %bb.2:
	xorps	xmm2, xmmword ptr [rip + .LCPI25_0]
.LBB25_3:
	movsd	xmm4, qword ptr [rip + .LCPI25_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB25_5
# %bb.4:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI25_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB25_12
	jmp	.LBB25_18
.LBB25_5:
	movsd	xmm1, qword ptr [rip + .LCPI25_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB25_7
# %bb.6:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI25_5]
	movsd	xmm3, qword ptr [rip + .LCPI25_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI25_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB25_12
.LBB25_7:
	movsd	xmm1, qword ptr [rip + .LCPI25_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB25_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI25_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI25_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI25_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB25_12
.LBB25_9:
	movsd	xmm1, qword ptr [rip + .LCPI25_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB25_11
# %bb.10:
	movsd	xmm1, qword ptr [rip + .LCPI25_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI25_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI25_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI25_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB25_12
.LBB25_11:
	movsd	xmm1, qword ptr [rip + .LCPI25_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI25_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB25_12:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI25_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI25_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI25_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI25_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI25_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI25_24]
	movsd	xmm6, qword ptr [rip + .LCPI25_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI25_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI25_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI25_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI25_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB25_14
# %bb.13:
	subsd	xmm1, xmm6
	jmp	.LBB25_15
.LBB25_14:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB25_15:
	xorpd	xmm2, xmm2
	ucomiss	xmm2, xmm0
	jbe	.LBB25_17
# %bb.16:
	xorpd	xmm1, xmmword ptr [rip + .LCPI25_0]
.LBB25_17:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB25_18:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_atan;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_atan
.LCPI26_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI26_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI26_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI26_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI26_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI26_5:
	.quad	0xbff0000000000000              # double -1
.LCPI26_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI26_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI26_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI26_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI26_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI26_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI26_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI26_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI26_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI26_15:
	.quad	0x4000000000000000              # double 2
.LCPI26_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI26_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI26_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI26_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI26_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI26_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI26_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI26_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI26_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI26_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI26_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI26_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI26_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI26_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	_xm_atan
	.p2align	4, 0x90
_xm_atan:                               # @_xm_atan
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomisd	xmm0, xmm0
	jp	.LBB26_14
# %bb.1:
	movapd	xmm2, xmmword ptr [rip + .LCPI26_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm0
	maxsd	xmm2, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI26_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB26_3
# %bb.2:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI26_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB26_10
	jmp	.LBB26_14
.LBB26_3:
	movsd	xmm1, qword ptr [rip + .LCPI26_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB26_5
# %bb.4:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI26_5]
	movsd	xmm3, qword ptr [rip + .LCPI26_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI26_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI26_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB26_10
.LBB26_5:
	movsd	xmm1, qword ptr [rip + .LCPI26_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB26_7
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI26_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI26_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI26_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI26_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB26_10
.LBB26_7:
	movsd	xmm1, qword ptr [rip + .LCPI26_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB26_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI26_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI26_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI26_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI26_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI26_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB26_10
.LBB26_9:
	movsd	xmm1, qword ptr [rip + .LCPI26_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI26_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI26_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB26_10:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI26_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI26_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI26_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI26_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI26_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI26_24]
	movsd	xmm6, qword ptr [rip + .LCPI26_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI26_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI26_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI26_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI26_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB26_12
# %bb.11:
	subsd	xmm1, xmm6
	jmp	.LBB26_13
.LBB26_12:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB26_13:
	movapd	xmm2, xmmword ptr [rip + .LCPI26_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm1
	xorpd	xmm3, xmm3
	cmpltsd	xmm0, xmm3
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
.LBB26_14:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_lnf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function _xm_lnf
.LCPI27_0:
	.long	0x7fc00000                      # float NaN
.LCPI27_1:
	.long	0xff800000                      # float -Inf
.LCPI27_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI27_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI27_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI27_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI27_6:
	.quad	0xbff0000000000000              # double -1
.LCPI27_7:
	.quad	0x4000000000000000              # double 2
.LCPI27_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI27_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI27_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI27_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI27_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI27_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI27_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI27_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI27_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	_xm_lnf
	.p2align	4, 0x90
_xm_lnf:                                # @_xm_lnf
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomiss	xmm0, xmm0
	jp	.LBB27_9
# %bb.1:
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB27_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI27_0] # xmm0 = [NaN,0.0E+0,0.0E+0,0.0E+0]
	jmp	.LBB27_9
.LBB27_3:
	ucomiss	xmm0, xmm1
	jne	.LBB27_5
	jp	.LBB27_5
# %bb.4:
	movss	xmm0, dword ptr [rip + .LCPI27_1] # xmm0 = [-Inf,0.0E+0,0.0E+0,0.0E+0]
	jmp	.LBB27_9
.LBB27_5:
	xorps	xmm1, xmm1
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI27_2]
	ja	.LBB27_9
# %bb.6:
	movq	rcx, xmm1
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	r8, 4503599627370495
	lea	r9, [r8 + 1]
	mulsd	xmm1, qword ptr [rip + .LCPI27_3]
	movq	r10, xmm1
	mov	rax, r10
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, r9
	cmovb	rcx, r10
	cmovae	eax, edx
	and	rcx, r8
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm0, rdx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI27_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI27_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB27_8
# %bb.7:
	mulsd	xmm0, xmm1
.LBB27_8:
	add	eax, ecx
	addsd	xmm0, qword ptr [rip + .LCPI27_6]
	movsd	xmm3, qword ptr [rip + .LCPI27_7] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm0
	movapd	xmm2, xmm0
	divsd	xmm2, xmm3
	movapd	xmm3, xmm2
	mulsd	xmm3, xmm2
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	movsd	xmm5, qword ptr [rip + .LCPI27_8] # xmm5 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI27_9]
	mulsd	xmm1, xmm0
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI27_10]
	movsd	xmm6, qword ptr [rip + .LCPI27_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI27_12]
	mulsd	xmm1, xmm0
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI27_13]
	mulsd	xmm5, xmm4
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI27_14]
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm5
	xorps	xmm3, xmm3
	cvtsi2sd	xmm3, eax
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI27_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	mulsd	xmm3, qword ptr [rip + .LCPI27_16]
	subsd	xmm1, xmm0
	subsd	xmm3, xmm1
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm3
.LBB27_9:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
                                        # -- End function
	.def	_xm_ln;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function _xm_ln
.LCPI28_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI28_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI28_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI28_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI28_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI28_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI28_6:
	.quad	0xbff0000000000000              # double -1
.LCPI28_7:
	.quad	0x4000000000000000              # double 2
.LCPI28_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI28_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI28_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI28_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI28_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI28_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI28_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI28_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI28_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	_xm_ln
	.p2align	4, 0x90
_xm_ln:                                 # @_xm_ln
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomisd	xmm0, xmm0
	jp	.LBB28_9
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB28_3
# %bb.2:
	movsd	xmm0, qword ptr [rip + .LCPI28_0] # xmm0 = [NaN,0.0E+0]
	jmp	.LBB28_9
.LBB28_3:
	ucomisd	xmm0, xmm1
	jne	.LBB28_5
	jp	.LBB28_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI28_1] # xmm0 = [-Inf,0.0E+0]
	jmp	.LBB28_9
.LBB28_5:
	ucomisd	xmm0, qword ptr [rip + .LCPI28_2]
	ja	.LBB28_9
# %bb.6:
	movq	rcx, xmm0
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	r8, 4503599627370495
	lea	r9, [r8 + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI28_3]
	movq	r10, xmm0
	mov	rax, r10
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, r9
	cmovb	rcx, r10
	cmovae	eax, edx
	and	rcx, r8
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm2, rdx
	xor	ecx, ecx
	ucomisd	xmm2, qword ptr [rip + .LCPI28_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI28_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB28_8
# %bb.7:
	mulsd	xmm2, xmm1
.LBB28_8:
	addsd	xmm2, qword ptr [rip + .LCPI28_6]
	movsd	xmm0, qword ptr [rip + .LCPI28_7] # xmm0 = [2.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	movapd	xmm3, xmm2
	divsd	xmm3, xmm0
	movapd	xmm0, xmm3
	mulsd	xmm0, xmm3
	movapd	xmm5, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI28_8] # xmm4 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI28_9]
	add	eax, ecx
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI28_10]
	movsd	xmm6, qword ptr [rip + .LCPI28_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI28_12]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI28_13]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI28_14]
	mulsd	xmm4, xmm5
	mulsd	xmm6, xmm0
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, eax
	addsd	xmm6, xmm4
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI28_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm0
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	subsd	xmm1, xmm2
	mulsd	xmm0, qword ptr [rip + .LCPI28_16]
	subsd	xmm0, xmm1
.LBB28_9:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
                                        # -- End function
	.def	_xm_expf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function _xm_expf
.LCPI29_0:
	.long	0x7f800000                      # float +Inf
	.zero	4
.LCPI29_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI29_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI29_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI29_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI29_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI29_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI29_7:
	.quad	0xbff0000000000000              # double -1
.LCPI29_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI29_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI29_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI29_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI29_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI29_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI29_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI29_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI29_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI29_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI29_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI29_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI29_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI29_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_expf
	.p2align	4, 0x90
_xm_expf:                               # @_xm_expf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB29_9
# %bb.1:
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI29_1]
	jbe	.LBB29_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI29_0] # xmm0 = [+Inf,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB29_3:
	xorps	xmm0, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI29_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm1
	ja	.LBB29_9
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI29_3] # xmm0 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, qword ptr [rip + .LCPI29_4]
	movsd	xmm2, qword ptr [rip + .LCPI29_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm0
	jae	.LBB29_8
# %bb.5:
	ucomisd	xmm0, xmm0
	jp	.LBB29_8
# %bb.6:
	ucomisd	xmm0, qword ptr [rip + .LCPI29_6]
	jae	.LBB29_8
# %bb.7:
	cvttsd2si	rax, xmm0
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI29_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm0, xmm2
	andpd	xmm3, xmm0
	andnpd	xmm0, xmm2
	orpd	xmm0, xmm3
.LBB29_8:
	movsd	xmm2, qword ptr [rip + .LCPI29_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm1, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI29_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm1
	movsd	xmm1, qword ptr [rip + .LCPI29_10] # xmm1 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_11]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_12]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_13]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_14]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_15]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_20]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI29_4]
	mulsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI29_21] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm1, xmm3
	mulsd	xmm1, xmm2
	addsd	xmm1, xmm3
	cvttsd2si	rax, xmm0
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm0, rcx
	mulsd	xmm0, xmm1
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm0
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB29_9:
	ret
                                        # -- End function
	.def	_xm_exp;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function _xm_exp
.LCPI30_0:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI30_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI30_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI30_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI30_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI30_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI30_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI30_7:
	.quad	0xbff0000000000000              # double -1
.LCPI30_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI30_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI30_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI30_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI30_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI30_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI30_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI30_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI30_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI30_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI30_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI30_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI30_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI30_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_exp
	.p2align	4, 0x90
_xm_exp:                                # @_xm_exp
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB30_10
# %bb.1:
	ucomisd	xmm0, qword ptr [rip + .LCPI30_1]
	jbe	.LBB30_3
# %bb.2:
	movsd	xmm0, qword ptr [rip + .LCPI30_0] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB30_3:
	xorpd	xmm1, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI30_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm0
	ja	.LBB30_9
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI30_3] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI30_4]
	movsd	xmm2, qword ptr [rip + .LCPI30_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB30_8
# %bb.5:
	ucomisd	xmm1, xmm1
	jp	.LBB30_8
# %bb.6:
	ucomisd	xmm1, qword ptr [rip + .LCPI30_6]
	jae	.LBB30_8
# %bb.7:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI30_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB30_8:
	movsd	xmm2, qword ptr [rip + .LCPI30_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI30_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI30_10] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_11]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_12]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_13]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI30_4]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI30_21] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	addsd	xmm0, xmm3
	cvttsd2si	rax, xmm1
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm2, rcx
	mulsd	xmm2, xmm0
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm2
.LBB30_9:
	movapd	xmm0, xmm1
.LBB30_10:
	ret
                                        # -- End function
	.def	_xm_powf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_powf                        # -- Begin function _xm_powf
	.p2align	4, 0x90
_xm_powf:                               # @_xm_powf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	pow
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_pow;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_pow                         # -- Begin function _xm_pow
	.p2align	4, 0x90
_xm_pow:                                # @_xm_pow
# %bb.0:
	jmp	pow                             # TAILCALL
                                        # -- End function
	.def	_xm_asinf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_asinf                       # -- Begin function _xm_asinf
	.p2align	4, 0x90
_xm_asinf:                              # @_xm_asinf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_asin
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_asin;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_asin                        # -- Begin function _xm_asin
	.p2align	4, 0x90
_xm_asin:                               # @_xm_asin
# %bb.0:
	jmp	m_asin                          # TAILCALL
                                        # -- End function
	.def	m_asin;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_asin
.LCPI35_0:
	.quad	0xbff0000000000000              # double -1
.LCPI35_1:
	.quad	0x7ff8000000000000              # double NaN
.LCPI35_2:
	.quad	0x3ff0000000000000              # double 1
	.zero	8
.LCPI35_3:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI35_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI35_5:
	.quad	0x3f023de10dfdf709              # double 3.4793310759602117E-5
.LCPI35_6:
	.quad	0x3f49efe07501b288              # double 7.9153499428981453E-4
.LCPI35_7:
	.quad	0xbfa48228b5688f3b              # double -0.040055534500679411
.LCPI35_8:
	.quad	0x3fc9c1550e884455              # double 0.20121253213486293
.LCPI35_9:
	.quad	0xbfd4d61203eb6f7d              # double -0.32556581862240092
.LCPI35_10:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI35_11:
	.quad	0x3fb3b8c5b12e9282              # double 0.077038150555901935
.LCPI35_12:
	.quad	0xbfe6066c1b8d0159              # double -0.68828397160545329
.LCPI35_13:
	.quad	0x40002ae59c598ac8              # double 2.0209457602335057
.LCPI35_14:
	.quad	0xc0033a271c8a2d4b              # double -2.4033949117344142
.LCPI35_15:
	.quad	0x3fef333333333333              # double 0.97499999999999997
.LCPI35_16:
	.quad	0xbc91a62633145c07              # double -6.123233995736766E-17
.LCPI35_17:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI35_18:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI35_19:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI35_20:
	.quad	0x8000000000000000              # double -0
.LCPI35_21:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
	.text
	.p2align	4, 0x90
m_asin:                                 # @m_asin
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	movsd	xmm1, qword ptr [rip + .LCPI35_0] # xmm1 = [-1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI35_1] # xmm1 = [NaN,0.0E+0]
	ja	.LBB35_11
# %bb.1:
	ucomisd	xmm0, xmm0
	jp	.LBB35_11
# %bb.2:
	ucomisd	xmm0, qword ptr [rip + .LCPI35_2]
	ja	.LBB35_11
# %bb.3:
	movapd	xmm4, xmmword ptr [rip + .LCPI35_3] # xmm4 = [NaN,NaN]
	andpd	xmm4, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI35_4] # xmm1 = [5.0E-1,0.0E+0]
	ucomisd	xmm1, xmm4
	jbe	.LBB35_6
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI35_21] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm4
	ja	.LBB35_10
# %bb.5:
	movapd	xmm2, xmm0
	mulsd	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI35_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_6]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_7]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_8]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_9]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_10]
	movsd	xmm3, qword ptr [rip + .LCPI35_11] # xmm3 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI35_12]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI35_13]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI35_14]
	mulsd	xmm1, xmm2
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI35_2]
	divsd	xmm1, xmm3
	mulsd	xmm1, xmm0
	addsd	xmm1, xmm0
	jmp	.LBB35_11
.LBB35_6:
	movsd	xmm5, qword ptr [rip + .LCPI35_2] # xmm5 = [1.0E+0,0.0E+0]
	movapd	xmm2, xmm5
	subsd	xmm2, xmm4
	mulsd	xmm2, qword ptr [rip + .LCPI35_4]
	movsd	xmm1, qword ptr [rip + .LCPI35_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_6]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_7]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_8]
	#APP

	sqrtsd	xmm3, xmm2

	#NO_APP
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_9]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI35_10]
	mulsd	xmm1, xmm2
	movsd	xmm6, qword ptr [rip + .LCPI35_11] # xmm6 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI35_12]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI35_13]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI35_14]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm5
	divsd	xmm1, xmm6
	ucomisd	xmm4, qword ptr [rip + .LCPI35_15]
	jae	.LBB35_7
# %bb.8:
	movq	rax, xmm3
	movabs	rcx, -4294967296
	and	rcx, rax
	movq	xmm4, rcx
	movdqa	xmm5, xmm4
	mulsd	xmm5, xmm4
	subsd	xmm2, xmm5
	movdqa	xmm5, xmm3
	addsd	xmm5, xmm4
	divsd	xmm2, xmm5
	addsd	xmm3, xmm3
	addsd	xmm2, xmm2
	movsd	xmm5, qword ptr [rip + .LCPI35_18] # xmm5 = [6.123233995736766E-17,0.0E+0]
	subsd	xmm5, xmm2
	mulsd	xmm3, xmm1
	subsd	xmm3, xmm5
	addsd	xmm4, xmm4
	movsd	xmm1, qword ptr [rip + .LCPI35_19] # xmm1 = [7.8539816339744828E-1,0.0E+0]
	movapd	xmm2, xmm1
	subsd	xmm2, xmm4
	subsd	xmm2, xmm3
	addsd	xmm2, xmm1
	jmp	.LBB35_9
.LBB35_7:
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm3
	addsd	xmm1, xmm1
	addsd	xmm1, qword ptr [rip + .LCPI35_16]
	movsd	xmm2, qword ptr [rip + .LCPI35_17] # xmm2 = [1.5707963267948966E+0,0.0E+0]
	subsd	xmm2, xmm1
.LBB35_9:
	andpd	xmm2, xmmword ptr [rip + .LCPI35_3]
	movsd	xmm1, qword ptr [rip + .LCPI35_20] # xmm1 = [-0.0E+0,0.0E+0]
	andpd	xmm0, xmm1
	orpd	xmm0, xmm2
.LBB35_10:
	movapd	xmm1, xmm0
.LBB35_11:
	movapd	xmm0, xmm1
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
                                        # -- End function
	.def	_xm_acosf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_acosf                       # -- Begin function _xm_acosf
	.p2align	4, 0x90
_xm_acosf:                              # @_xm_acosf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_acos
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_acos;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_acos                        # -- Begin function _xm_acos
	.p2align	4, 0x90
_xm_acos:                               # @_xm_acos
# %bb.0:
	jmp	m_acos                          # TAILCALL
                                        # -- End function
	.def	m_acos;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_acos
.LCPI38_0:
	.quad	0xbff0000000000000              # double -1
.LCPI38_1:
	.quad	0x7ff8000000000000              # double NaN
.LCPI38_2:
	.quad	0x3ff0000000000000              # double 1
	.zero	8
.LCPI38_3:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI38_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI38_5:
	.quad	0x3f023de10dfdf709              # double 3.4793310759602117E-5
.LCPI38_6:
	.quad	0x3f49efe07501b288              # double 7.9153499428981453E-4
.LCPI38_7:
	.quad	0xbfa48228b5688f3b              # double -0.040055534500679411
.LCPI38_8:
	.quad	0x3fc9c1550e884455              # double 0.20121253213486293
.LCPI38_9:
	.quad	0xbfd4d61203eb6f7d              # double -0.32556581862240092
.LCPI38_10:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI38_11:
	.quad	0x3fb3b8c5b12e9282              # double 0.077038150555901935
.LCPI38_12:
	.quad	0xbfe6066c1b8d0159              # double -0.68828397160545329
.LCPI38_13:
	.quad	0x40002ae59c598ac8              # double 2.0209457602335057
.LCPI38_14:
	.quad	0xc0033a271c8a2d4b              # double -2.4033949117344142
.LCPI38_15:
	.quad	0xbc91a62633145c07              # double -6.123233995736766E-17
.LCPI38_16:
	.quad	0x400921fb54442d18              # double 3.1415926535897931
.LCPI38_17:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI38_18:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
	.text
	.p2align	4, 0x90
m_acos:                                 # @m_acos
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	movsd	xmm1, qword ptr [rip + .LCPI38_0] # xmm1 = [-1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI38_1] # xmm1 = [NaN,0.0E+0]
	ja	.LBB38_9
# %bb.1:
	ucomisd	xmm0, xmm0
	jp	.LBB38_9
# %bb.2:
	ucomisd	xmm0, qword ptr [rip + .LCPI38_2]
	ja	.LBB38_9
# %bb.3:
	movapd	xmm1, xmmword ptr [rip + .LCPI38_3] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI38_4] # xmm2 = [5.0E-1,0.0E+0]
	ucomisd	xmm2, xmm1
	jbe	.LBB38_5
# %bb.4:
	movapd	xmm1, xmm0
	mulsd	xmm1, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI38_5] # xmm2 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI38_6]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI38_7]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI38_8]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI38_9]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI38_10]
	movsd	xmm3, qword ptr [rip + .LCPI38_11] # xmm3 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI38_12]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI38_13]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI38_14]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI38_2]
	mulsd	xmm2, xmm1
	divsd	xmm2, xmm3
	mulsd	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI38_17] # xmm1 = [6.123233995736766E-17,0.0E+0]
	subsd	xmm1, xmm2
	subsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI38_18]
	jmp	.LBB38_9
.LBB38_5:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB38_7
# %bb.6:
	movsd	xmm2, qword ptr [rip + .LCPI38_2] # xmm2 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	mulsd	xmm0, qword ptr [rip + .LCPI38_4]
	movsd	xmm1, qword ptr [rip + .LCPI38_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI38_6]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI38_7]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI38_8]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI38_9]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI38_10]
	movsd	xmm3, qword ptr [rip + .LCPI38_11] # xmm3 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm3, xmm0
	addsd	xmm3, qword ptr [rip + .LCPI38_12]
	mulsd	xmm3, xmm0
	addsd	xmm3, qword ptr [rip + .LCPI38_13]
	#APP

	sqrtsd	xmm4, xmm0

	#NO_APP
	mulsd	xmm3, xmm0
	addsd	xmm3, qword ptr [rip + .LCPI38_14]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm0
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	mulsd	xmm1, xmm4
	addsd	xmm1, qword ptr [rip + .LCPI38_15]
	addsd	xmm1, xmm4
	addsd	xmm1, xmm1
	movsd	xmm0, qword ptr [rip + .LCPI38_16] # xmm0 = [3.1415926535897931E+0,0.0E+0]
	subsd	xmm0, xmm1
	jmp	.LBB38_10
.LBB38_7:
	ucomisd	xmm0, qword ptr [rip + .LCPI38_2]
	jne	.LBB38_8
	jnp	.LBB38_9
.LBB38_8:
	movsd	xmm2, qword ptr [rip + .LCPI38_2] # xmm2 = [1.0E+0,0.0E+0]
	movapd	xmm3, xmm2
	subsd	xmm3, xmm0
	mulsd	xmm3, qword ptr [rip + .LCPI38_4]
	#APP

	sqrtsd	xmm0, xmm3

	#NO_APP
	movq	rax, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI38_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI38_6]
	movabs	rcx, -4294967296
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI38_7]
	and	rcx, rax
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI38_8]
	movq	xmm4, rcx
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI38_9]
	movdqa	xmm5, xmm4
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI38_10]
	movsd	xmm6, qword ptr [rip + .LCPI38_11] # xmm6 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm6, xmm3
	addsd	xmm6, qword ptr [rip + .LCPI38_12]
	mulsd	xmm5, xmm4
	mulsd	xmm6, xmm3
	addsd	xmm6, qword ptr [rip + .LCPI38_13]
	mulsd	xmm1, xmm3
	mulsd	xmm6, xmm3
	addsd	xmm6, qword ptr [rip + .LCPI38_14]
	mulsd	xmm6, xmm3
	subsd	xmm3, xmm5
	addsd	xmm6, xmm2
	divsd	xmm1, xmm6
	mulsd	xmm1, xmm0
	addsd	xmm0, xmm4
	divsd	xmm3, xmm0
	addsd	xmm1, xmm3
	addsd	xmm1, xmm4
	addsd	xmm1, xmm1
.LBB38_9:
	movapd	xmm0, xmm1
.LBB38_10:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
                                        # -- End function
	.def	_xm_atan2f;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_atan2f                      # -- Begin function _xm_atan2f
	.p2align	4, 0x90
_xm_atan2f:                             # @_xm_atan2f
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	m_atan2
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_atan2;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_atan2                       # -- Begin function _xm_atan2
	.p2align	4, 0x90
_xm_atan2:                              # @_xm_atan2
# %bb.0:
	jmp	m_atan2                         # TAILCALL
                                        # -- End function
	.def	m_atan2;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_atan2
.LCPI41_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI41_1:
	.quad	0xbff0000000000000              # double -1
.LCPI41_2:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI41_3:
	.quad	0x03b8f2b061aea072              # double 1.0000000000000001E-290
.LCPI41_4:
	.quad	0x7e37e43c8800759c              # double 1.0000000000000001E+300
.LCPI41_5:
	.quad	0x01a56e1fc2f8f359              # double 1.0E-300
.LCPI41_6:
	.quad	0x41a0000002000000              # double 134217729
.LCPI41_7:
	.quad	0x3ff0000000000000              # double 1
.LCPI41_8:
	.quad	0x400921fb54442d18              # double 3.1415926535897931
.LCPI41_9:
	.quad	0x3ca1a62633145c07              # double 1.2246467991473532E-16
	.text
	.p2align	4, 0x90
m_atan2:                                # @m_atan2
# %bb.0:
	push	rsi
	sub	rsp, 112
	movapd	xmmword ptr [rsp + 96], xmm10   # 16-byte Spill
	movapd	xmmword ptr [rsp + 80], xmm9    # 16-byte Spill
	movapd	xmmword ptr [rsp + 64], xmm8    # 16-byte Spill
	movdqa	xmmword ptr [rsp + 48], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp + 32], xmm6    # 16-byte Spill
	ucomisd	xmm1, xmm0
	jp	.LBB41_1
# %bb.2:
	xorpd	xmm2, xmm2
	ucomisd	xmm0, xmm2
	jne	.LBB41_7
	jp	.LBB41_7
# %bb.3:
	ucomisd	xmm2, xmm1
	ja	.LBB41_6
# %bb.4:
	ucomisd	xmm1, xmm2
	jne	.LBB41_24
	jp	.LBB41_24
# %bb.5:
	movsd	xmm3, qword ptr [rip + .LCPI41_7] # xmm3 = [1.0E+0,0.0E+0]
	divsd	xmm3, xmm1
	ucomisd	xmm2, xmm3
	jbe	.LBB41_24
.LBB41_6:
	movq	xmm1, qword ptr [rip + .LCPI41_8] # xmm1 = [3.1415926535897931E+0,0.0E+0]
	por	xmm0, xmm1
	jmp	.LBB41_24
.LBB41_7:
	movabs	rsi, -9223372036854775808
	ucomisd	xmm1, xmm2
	jne	.LBB41_9
	jp	.LBB41_9
# %bb.8:
	movq	rax, xmm0
	and	rax, rsi
	movabs	rcx, 4609753056924675352
	or	rcx, rax
	movq	xmm0, rcx
.LBB41_24:
	movaps	xmm6, xmmword ptr [rsp + 32]    # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 48]    # 16-byte Reload
	movaps	xmm8, xmmword ptr [rsp + 64]    # 16-byte Reload
	movaps	xmm9, xmmword ptr [rsp + 80]    # 16-byte Reload
	movaps	xmm10, xmmword ptr [rsp + 96]   # 16-byte Reload
	add	rsp, 112
	pop	rsi
	ret
.LBB41_9:
	movq	rdx, xmm1
	movabs	rax, 9223372036854775807
	and	rdx, rax
	movabs	rcx, 9218868437227405312
	cmp	rdx, rcx
	jne	.LBB41_12
# %bb.10:
	movq	rdx, xmm0
	mov	r8, rdx
	and	r8, rax
	cmp	r8, rcx
	je	.LBB41_11
# %bb.14:
	and	rdx, rsi
	xorpd	xmm0, xmm0
	ucomisd	xmm1, xmm0
	jbe	.LBB41_16
# %bb.15:
	movq	xmm0, rdx
	jmp	.LBB41_24
.LBB41_11:
	movsd	xmm2, qword ptr [rip + .LCPI41_1] # xmm2 = [-1.0E+0,0.0E+0]
	andpd	xmm1, xmm2
	andpd	xmm0, xmm2
.LBB41_12:
	movq	rdx, xmm0
	and	rax, rdx
	cmp	rax, rcx
	je	.LBB41_13
# %bb.17:
	movapd	xmm2, xmmword ptr [rip + .LCPI41_2] # xmm2 = [NaN,NaN]
	movdqa	xmm7, xmm0
	andpd	xmm0, xmm2
	movapd	xmm8, xmm1
	andpd	xmm2, xmm1
	movapd	xmm6, xmm0
	divsd	xmm6, xmm2
	ucomisd	xmm2, qword ptr [rip + .LCPI41_3]
	jbe	.LBB41_22
# %bb.18:
	movsd	xmm1, qword ptr [rip + .LCPI41_4] # xmm1 = [1.0000000000000001E+300,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB41_22
# %bb.19:
	ucomisd	xmm6, qword ptr [rip + .LCPI41_5]
	jbe	.LBB41_22
# %bb.20:
	ucomisd	xmm1, xmm6
	jbe	.LBB41_22
# %bb.21:
	movapd	xmm1, xmm2
	mulsd	xmm1, xmm6
	movsd	xmm3, qword ptr [rip + .LCPI41_6] # xmm3 = [1.34217729E+8,0.0E+0]
	movapd	xmm4, xmm6
	mulsd	xmm4, xmm3
	movapd	xmm5, xmm4
	subsd	xmm5, xmm6
	subsd	xmm4, xmm5
	movapd	xmm5, xmm6
	subsd	xmm5, xmm4
	mulsd	xmm3, xmm2
	movapd	xmm9, xmm3
	subsd	xmm9, xmm2
	subsd	xmm3, xmm9
	movapd	xmm9, xmm2
	subsd	xmm9, xmm3
	movapd	xmm10, xmm4
	mulsd	xmm10, xmm3
	subsd	xmm10, xmm1
	mulsd	xmm4, xmm9
	addsd	xmm4, xmm10
	mulsd	xmm3, xmm5
	addsd	xmm3, xmm4
	mulsd	xmm9, xmm5
	addsd	xmm9, xmm3
	subsd	xmm0, xmm1
	subsd	xmm0, xmm9
	divsd	xmm0, xmm2
	movapd	xmm9, xmm0
	movapd	xmm0, xmm6
	call	atan
	movapd	xmm1, xmm0
	movapd	xmm0, xmm9
	mulsd	xmm6, xmm6
	addsd	xmm6, qword ptr [rip + .LCPI41_7]
	divsd	xmm0, xmm6
	addsd	xmm0, xmm1
	jmp	.LBB41_23
.LBB41_13:
	and	rdx, rsi
	movabs	rax, 4609753056924675352
	or	rax, rdx
	movq	xmm0, rax
	jmp	.LBB41_24
.LBB41_22:
	movapd	xmm0, xmm6
	call	atan
.LBB41_23:
	movsd	xmm1, qword ptr [rip + .LCPI41_8] # xmm1 = [3.1415926535897931E+0,0.0E+0]
	subsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI41_9]
	xorpd	xmm2, xmm2
	cmpltsd	xmm8, xmm2
	andpd	xmm1, xmm8
	andnpd	xmm8, xmm0
	orpd	xmm8, xmm1
	andpd	xmm8, xmmword ptr [rip + .LCPI41_2]
	movq	xmm1, rsi
	movdqa	xmm0, xmm7
	pand	xmm0, xmm1
	por	xmm0, xmm8
	jmp	.LBB41_24
.LBB41_16:
	movabs	rax, 4614256656552045848
	or	rdx, rax
	movq	xmm0, rdx
	jmp	.LBB41_24
.LBB41_1:
	movq	xmm0, qword ptr [rip + .LCPI41_0] # xmm0 = [NaN,0.0E+0]
	jmp	.LBB41_24
                                        # -- End function
	.def	_xm_sinhf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_sinhf                       # -- Begin function _xm_sinhf
	.p2align	4, 0x90
_xm_sinhf:                              # @_xm_sinhf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_sinh
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_sinh;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_sinh                        # -- Begin function _xm_sinh
	.p2align	4, 0x90
_xm_sinh:                               # @_xm_sinh
# %bb.0:
	jmp	m_sinh                          # TAILCALL
                                        # -- End function
	.def	m_sinh;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_sinh
.LCPI44_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI44_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI44_2:
	.quad	0x4036000000000000              # double 22
.LCPI44_3:
	.quad	0x4086280000000000              # double 709
.LCPI44_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI44_5:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI44_6:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI44_7:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI44_8:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI44_9:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI44_10:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI44_11:
	.quad	0xbff0000000000000              # double -1
.LCPI44_12:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI44_13:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI44_14:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI44_15:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI44_16:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI44_17:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI44_18:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI44_19:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI44_20:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI44_21:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI44_22:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI44_23:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI44_24:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI44_25:
	.quad	0x3bd71b8ef6dcf572              # double 1.9572941063391263E-20
.LCPI44_26:
	.quad	0x3c62f49b46814157              # double 8.2206352466243295E-18
.LCPI44_27:
	.quad	0x3ce952c77030ad4a              # double 2.8114572543455206E-15
.LCPI44_28:
	.quad	0x3d6ae7f3e733b81f              # double 7.6471637318198164E-13
.LCPI44_29:
	.quad	0x8000000000000000              # double -0
	.text
	.p2align	4, 0x90
m_sinh:                                 # @m_sinh
# %bb.0:
	movq	rax, xmm0
	movabs	rcx, 9223372036854775807
	and	rcx, rax
	lea	rax, [rcx - 1]
	movabs	rdx, 4503599627370494
	cmp	rax, rdx
	seta	al
	movabs	rdx, -4503599627370496
	add	rdx, rcx
	shr	rdx, 53
	cmp	edx, 1023
	setae	cl
	test	al, cl
	jne	.LBB44_30
# %bb.1:
	movdqa	xmm2, xmmword ptr [rip + .LCPI44_0] # xmm2 = [NaN,NaN]
	pand	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI44_1] # xmm1 = [1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB44_3
# %bb.2:
	movdqa	xmm1, xmm0
	mulsd	xmm1, xmm0
	movsd	xmm3, qword ptr [rip + .LCPI44_25] # xmm3 = [1.9572941063391263E-20,0.0E+0]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_26]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_27]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_28]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_14]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_16]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_18]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_20]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_22]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI44_24]
	mulsd	xmm1, xmm2
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm2
	jmp	.LBB44_29
.LBB44_3:
	movsd	xmm3, qword ptr [rip + .LCPI44_2] # xmm3 = [2.2E+1,0.0E+0]
	ucomisd	xmm3, xmm2
	jbe	.LBB44_12
# %bb.4:
	ucomisd	xmm2, qword ptr [rip + .LCPI44_6]
	jbe	.LBB44_6
# %bb.5:
	movsd	xmm2, qword ptr [rip + .LCPI44_5] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB44_11
.LBB44_12:
	movsd	xmm3, qword ptr [rip + .LCPI44_3] # xmm3 = [7.09E+2,0.0E+0]
	ucomisd	xmm3, xmm2
	jbe	.LBB44_20
# %bb.13:
	ucomisd	xmm2, qword ptr [rip + .LCPI44_6]
	jbe	.LBB44_15
# %bb.14:
	movsd	xmm1, qword ptr [rip + .LCPI44_5] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB44_29
.LBB44_6:
	movsd	xmm3, qword ptr [rip + .LCPI44_8] # xmm3 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI44_4]
	movsd	xmm4, qword ptr [rip + .LCPI44_9] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm3
	jae	.LBB44_10
# %bb.7:
	ucomisd	xmm3, xmm3
	jp	.LBB44_10
# %bb.8:
	ucomisd	xmm3, qword ptr [rip + .LCPI44_10]
	jae	.LBB44_10
# %bb.9:
	cvttsd2si	rax, xmm3
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI44_11] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm3, xmm4
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm4
	orpd	xmm3, xmm5
.LBB44_10:
	movsd	xmm5, qword ptr [rip + .LCPI44_12] # xmm5 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm5, xmm3
	addsd	xmm5, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI44_13] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm4, xmm5
	movsd	xmm2, qword ptr [rip + .LCPI44_14] # xmm2 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_15]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_16]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_17]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_18]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_19]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_20]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_21]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_22]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_23]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_24]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_4]
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm1
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm1
	cvttsd2si	rax, xmm3
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm1, rcx
	mulsd	xmm1, xmm2
	shl	rax, 52
	add	rax, rdx
	movq	xmm2, rax
	mulsd	xmm2, xmm1
.LBB44_11:
	movsd	xmm1, qword ptr [rip + .LCPI44_11] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	addsd	xmm1, xmm2
	mulsd	xmm1, qword ptr [rip + .LCPI44_4]
	jmp	.LBB44_29
.LBB44_20:
	movsd	xmm3, qword ptr [rip + .LCPI44_4] # xmm3 = [5.0E-1,0.0E+0]
	mulsd	xmm3, xmm2
	ucomisd	xmm3, qword ptr [rip + .LCPI44_6]
	jbe	.LBB44_22
# %bb.21:
	movsd	xmm2, qword ptr [rip + .LCPI44_5] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB44_28
.LBB44_15:
	movsd	xmm3, qword ptr [rip + .LCPI44_8] # xmm3 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI44_4]
	movsd	xmm4, qword ptr [rip + .LCPI44_9] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm3
	jae	.LBB44_19
# %bb.16:
	ucomisd	xmm3, xmm3
	jp	.LBB44_19
# %bb.17:
	ucomisd	xmm3, qword ptr [rip + .LCPI44_10]
	jae	.LBB44_19
# %bb.18:
	cvttsd2si	rax, xmm3
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI44_11] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm3, xmm4
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm4
	orpd	xmm3, xmm5
.LBB44_19:
	movsd	xmm5, qword ptr [rip + .LCPI44_12] # xmm5 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm5, xmm3
	addsd	xmm5, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI44_13] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm4, xmm5
	movsd	xmm2, qword ptr [rip + .LCPI44_14] # xmm2 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_15]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_16]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_17]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_18]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_19]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_20]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_21]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_22]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_23]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI44_24]
	mulsd	xmm2, xmm4
	movsd	xmm5, qword ptr [rip + .LCPI44_4] # xmm5 = [5.0E-1,0.0E+0]
	addsd	xmm2, xmm5
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm1
	mulsd	xmm2, xmm4
	cvttsd2si	rax, xmm3
	addsd	xmm2, xmm1
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm3, rcx
	mulsd	xmm3, xmm2
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm3
	mulsd	xmm1, xmm5
	jmp	.LBB44_29
.LBB44_22:
	xorpd	xmm2, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI44_7] # xmm4 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm4, xmm3
	ja	.LBB44_28
# %bb.23:
	movsd	xmm2, qword ptr [rip + .LCPI44_8] # xmm2 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm2, xmm3
	addsd	xmm2, qword ptr [rip + .LCPI44_4]
	movsd	xmm4, qword ptr [rip + .LCPI44_9] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm2
	jae	.LBB44_27
# %bb.24:
	ucomisd	xmm2, xmm2
	jp	.LBB44_27
# %bb.25:
	ucomisd	xmm2, qword ptr [rip + .LCPI44_10]
	jae	.LBB44_27
# %bb.26:
	cvttsd2si	rax, xmm2
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI44_11] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm2, xmm4
	andpd	xmm5, xmm2
	andnpd	xmm2, xmm4
	orpd	xmm2, xmm5
.LBB44_27:
	movsd	xmm4, qword ptr [rip + .LCPI44_12] # xmm4 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm3, xmm4
	movsd	xmm4, qword ptr [rip + .LCPI44_13] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI44_14] # xmm3 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_15]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_16]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_17]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_18]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_19]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_20]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_21]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_22]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_23]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_24]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI44_4]
	mulsd	xmm3, xmm4
	addsd	xmm3, xmm1
	mulsd	xmm3, xmm4
	addsd	xmm3, xmm1
	cvttsd2si	rax, xmm2
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm1, rcx
	mulsd	xmm1, xmm3
	shl	rax, 52
	add	rax, rdx
	movq	xmm2, rax
	mulsd	xmm2, xmm1
.LBB44_28:
	movsd	xmm1, qword ptr [rip + .LCPI44_4] # xmm1 = [5.0E-1,0.0E+0]
	mulsd	xmm1, xmm2
	mulsd	xmm1, xmm2
.LBB44_29:
	andpd	xmm1, xmmword ptr [rip + .LCPI44_0]
	movsd	xmm2, qword ptr [rip + .LCPI44_29] # xmm2 = [-0.0E+0,0.0E+0]
	andpd	xmm0, xmm2
	orpd	xmm0, xmm1
.LBB44_30:
	ret
                                        # -- End function
	.def	_xm_coshf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_coshf                       # -- Begin function _xm_coshf
	.p2align	4, 0x90
_xm_coshf:                              # @_xm_coshf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_cosh
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_cosh;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_cosh                        # -- Begin function _xm_cosh
	.p2align	4, 0x90
_xm_cosh:                               # @_xm_cosh
# %bb.0:
	jmp	m_cosh                          # TAILCALL
                                        # -- End function
	.def	m_cosh;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_cosh
.LCPI47_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI47_1:
	.quad	0x4036000000000000              # double 22
.LCPI47_2:
	.quad	0x4086280000000000              # double 709
.LCPI47_3:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI47_4:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI47_5:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI47_6:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI47_7:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI47_8:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI47_9:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI47_10:
	.quad	0xbff0000000000000              # double -1
.LCPI47_11:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI47_12:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI47_13:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI47_14:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI47_15:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI47_16:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI47_17:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI47_18:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI47_19:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI47_20:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI47_21:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI47_22:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI47_23:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI47_24:
	.quad	0x3ff0000000000000              # double 1
	.text
	.p2align	4, 0x90
m_cosh:                                 # @m_cosh
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB47_28
# %bb.1:
	movq	rax, xmm0
	andpd	xmm0, xmmword ptr [rip + .LCPI47_0]
	movabs	rcx, 9223372036854775807
	and	rcx, rax
	movabs	rax, 9218868437227405312
	cmp	rcx, rax
	je	.LBB47_28
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI47_1] # xmm1 = [2.2E+1,0.0E+0]
	ucomisd	xmm1, xmm0
	jbe	.LBB47_11
# %bb.3:
	ucomisd	xmm0, qword ptr [rip + .LCPI47_5]
	jbe	.LBB47_5
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI47_4] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB47_10
.LBB47_11:
	movsd	xmm1, qword ptr [rip + .LCPI47_2] # xmm1 = [7.09E+2,0.0E+0]
	ucomisd	xmm1, xmm0
	jbe	.LBB47_19
# %bb.12:
	ucomisd	xmm0, qword ptr [rip + .LCPI47_5]
	jbe	.LBB47_14
# %bb.13:
	movsd	xmm0, qword ptr [rip + .LCPI47_4] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB47_5:
	movsd	xmm1, qword ptr [rip + .LCPI47_7] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI47_3]
	movsd	xmm2, qword ptr [rip + .LCPI47_8] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB47_9
# %bb.6:
	ucomisd	xmm1, xmm1
	jp	.LBB47_9
# %bb.7:
	ucomisd	xmm1, qword ptr [rip + .LCPI47_9]
	jae	.LBB47_9
# %bb.8:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI47_10] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB47_9:
	movsd	xmm2, qword ptr [rip + .LCPI47_11] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI47_12] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI47_13] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_21]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_22]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_23]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_3]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI47_24] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	addsd	xmm0, xmm3
	cvttsd2si	rax, xmm1
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm2, rcx
	mulsd	xmm2, xmm0
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm2
.LBB47_10:
	movsd	xmm0, qword ptr [rip + .LCPI47_24] # xmm0 = [1.0E+0,0.0E+0]
	divsd	xmm0, xmm1
	addsd	xmm0, xmm1
	mulsd	xmm0, qword ptr [rip + .LCPI47_3]
	ret
.LBB47_19:
	mulsd	xmm0, qword ptr [rip + .LCPI47_3]
	ucomisd	xmm0, qword ptr [rip + .LCPI47_5]
	jbe	.LBB47_21
# %bb.20:
	movsd	xmm1, qword ptr [rip + .LCPI47_4] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB47_27
.LBB47_14:
	movsd	xmm1, qword ptr [rip + .LCPI47_7] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI47_3]
	movsd	xmm2, qword ptr [rip + .LCPI47_8] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB47_18
# %bb.15:
	ucomisd	xmm1, xmm1
	jp	.LBB47_18
# %bb.16:
	ucomisd	xmm1, qword ptr [rip + .LCPI47_9]
	jae	.LBB47_18
# %bb.17:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI47_10] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB47_18:
	movsd	xmm2, qword ptr [rip + .LCPI47_11] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI47_12] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI47_13] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_21]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_22]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_23]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI47_3] # xmm3 = [5.0E-1,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI47_24] # xmm4 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm4
	mulsd	xmm0, xmm2
	cvttsd2si	rax, xmm1
	addsd	xmm0, xmm4
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm1, rcx
	mulsd	xmm1, xmm0
	shl	rax, 52
	add	rax, rdx
	movq	xmm0, rax
	mulsd	xmm0, xmm1
	mulsd	xmm0, xmm3
	ret
.LBB47_21:
	xorpd	xmm1, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI47_6] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm0
	ja	.LBB47_27
# %bb.22:
	movsd	xmm1, qword ptr [rip + .LCPI47_7] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI47_3]
	movsd	xmm2, qword ptr [rip + .LCPI47_8] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB47_26
# %bb.23:
	ucomisd	xmm1, xmm1
	jp	.LBB47_26
# %bb.24:
	ucomisd	xmm1, qword ptr [rip + .LCPI47_9]
	jae	.LBB47_26
# %bb.25:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI47_10] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB47_26:
	movsd	xmm2, qword ptr [rip + .LCPI47_11] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI47_12] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI47_13] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_21]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_22]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_23]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI47_3]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI47_24] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	addsd	xmm0, xmm3
	cvttsd2si	rax, xmm1
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm2, rcx
	mulsd	xmm2, xmm0
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm2
.LBB47_27:
	movsd	xmm0, qword ptr [rip + .LCPI47_3] # xmm0 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm1
	mulsd	xmm0, xmm1
.LBB47_28:
	ret
                                        # -- End function
	.def	_xm_tanhf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_tanhf                       # -- Begin function _xm_tanhf
	.p2align	4, 0x90
_xm_tanhf:                              # @_xm_tanhf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_tanh
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_tanh;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_tanh                        # -- Begin function _xm_tanh
	.p2align	4, 0x90
_xm_tanh:                               # @_xm_tanh
# %bb.0:
	jmp	m_tanh                          # TAILCALL
                                        # -- End function
	.def	m_tanh;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_tanh
.LCPI50_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI50_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI50_2:
	.quad	0x4036000000000000              # double 22
.LCPI50_3:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI50_4:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI50_5:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI50_6:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI50_7:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI50_8:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI50_9:
	.quad	0xbff0000000000000              # double -1
.LCPI50_10:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI50_11:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI50_12:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI50_13:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI50_14:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI50_15:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI50_16:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI50_17:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI50_18:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI50_19:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI50_20:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI50_21:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI50_22:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI50_23:
	.quad	0x3b90ce396db7f853              # double 8.8967913924505741E-22
.LCPI50_24:
	.quad	0x3bd71b8ef6dcf572              # double 1.9572941063391263E-20
.LCPI50_25:
	.quad	0x3c1e542ba4020225              # double 4.1103176233121648E-19
.LCPI50_26:
	.quad	0x3c62f49b46814157              # double 8.2206352466243295E-18
.LCPI50_27:
	.quad	0x3ca6827863b97d97              # double 1.5619206968586225E-16
.LCPI50_28:
	.quad	0x3ce952c77030ad4a              # double 2.8114572543455206E-15
.LCPI50_29:
	.quad	0x3d2ae7f3e733b81f              # double 4.7794773323873853E-14
.LCPI50_30:
	.quad	0x3d6ae7f3e733b81f              # double 7.6471637318198164E-13
.LCPI50_31:
	.quad	0x3da93974a8c07c9d              # double 1.1470745597729725E-11
.LCPI50_32:
	.quad	0x4000000000000000              # double 2
.LCPI50_33:
	.quad	0x41a0000002000000              # double 134217729
.LCPI50_34:
	.quad	0x8000000000000000              # double -0
	.text
	.p2align	4, 0x90
m_tanh:                                 # @m_tanh
# %bb.0:
	sub	rsp, 88
	movapd	xmmword ptr [rsp + 64], xmm10   # 16-byte Spill
	movapd	xmmword ptr [rsp + 48], xmm9    # 16-byte Spill
	movapd	xmmword ptr [rsp + 32], xmm8    # 16-byte Spill
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	xorpd	xmm1, xmm1
	ucomisd	xmm0, xmm1
	je	.LBB50_14
# %bb.1:
	movapd	xmm2, xmmword ptr [rip + .LCPI50_0] # xmm2 = [NaN,NaN]
	andpd	xmm2, xmm0
	ucomisd	xmm2, qword ptr [rip + .LCPI50_2]
	jbe	.LBB50_3
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI50_1] # xmm1 = [1.0E+0,0.0E+0]
	jmp	.LBB50_13
.LBB50_3:
	addsd	xmm2, xmm2
	movsd	xmm1, qword ptr [rip + .LCPI50_1] # xmm1 = [1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB50_5
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI50_23] # xmm1 = [8.8967913924505741E-22,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_24]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_25]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_26]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_27]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_28]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_29]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_30]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_31]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_12]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_13]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_14]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_15]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_20]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_21]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_22]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI50_6]
	mulsd	xmm1, xmm2
	mulsd	xmm1, xmm2
	addsd	xmm1, xmm2
	jmp	.LBB50_12
.LBB50_5:
	ucomisd	xmm2, qword ptr [rip + .LCPI50_4]
	jbe	.LBB50_7
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI50_3] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB50_12
.LBB50_7:
	movsd	xmm3, qword ptr [rip + .LCPI50_5] # xmm3 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI50_6]
	movsd	xmm4, qword ptr [rip + .LCPI50_7] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm3
	jae	.LBB50_11
# %bb.8:
	ucomisd	xmm3, xmm3
	jp	.LBB50_11
# %bb.9:
	ucomisd	xmm3, qword ptr [rip + .LCPI50_8]
	jae	.LBB50_11
# %bb.10:
	cvttsd2si	rax, xmm3
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI50_9] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm3, xmm4
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm4
	orpd	xmm3, xmm5
.LBB50_11:
	movsd	xmm4, qword ptr [rip + .LCPI50_10] # xmm4 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm2, xmm4
	movsd	xmm4, qword ptr [rip + .LCPI50_11] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm4, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI50_12] # xmm2 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_13]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_14]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_15]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_16]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_17]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_18]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_19]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_20]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_21]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_22]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI50_6]
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm1
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm1
	cvttsd2si	rax, xmm3
	mov	rcx, rax
	shr	rcx, 63
	add	rcx, rax
	sar	rcx
	sub	eax, ecx
	shl	rcx, 52
	movabs	rdx, 4607182418800017408
	add	rcx, rdx
	movq	xmm3, rcx
	mulsd	xmm3, xmm2
	shl	rax, 52
	add	rax, rdx
	movq	xmm1, rax
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI50_9]
.LBB50_12:
	movsd	xmm3, qword ptr [rip + .LCPI50_32] # xmm3 = [2.0E+0,0.0E+0]
	movapd	xmm2, xmm1
	addsd	xmm2, xmm3
	movapd	xmm4, xmm1
	subsd	xmm4, xmm2
	addsd	xmm4, xmm3
	movapd	xmm5, xmm3
	subsd	xmm5, xmm2
	addsd	xmm5, xmm1
	cmpltsd	xmm3, xmm1
	andpd	xmm4, xmm3
	andnpd	xmm3, xmm5
	orpd	xmm3, xmm4
	movapd	xmm4, xmm1
	divsd	xmm4, xmm2
	movapd	xmm5, xmm2
	mulsd	xmm5, xmm4
	movsd	xmm6, qword ptr [rip + .LCPI50_33] # xmm6 = [1.34217729E+8,0.0E+0]
	movapd	xmm7, xmm4
	mulsd	xmm7, xmm6
	movapd	xmm8, xmm7
	subsd	xmm8, xmm4
	subsd	xmm7, xmm8
	movapd	xmm8, xmm4
	subsd	xmm8, xmm7
	mulsd	xmm6, xmm2
	movapd	xmm9, xmm6
	subsd	xmm9, xmm2
	subsd	xmm6, xmm9
	movapd	xmm9, xmm2
	subsd	xmm9, xmm6
	movapd	xmm10, xmm7
	mulsd	xmm10, xmm6
	subsd	xmm10, xmm5
	mulsd	xmm7, xmm9
	addsd	xmm7, xmm10
	mulsd	xmm6, xmm8
	addsd	xmm6, xmm7
	mulsd	xmm9, xmm8
	addsd	xmm9, xmm6
	subsd	xmm1, xmm5
	subsd	xmm1, xmm9
	mulsd	xmm3, xmm4
	subsd	xmm1, xmm3
	divsd	xmm1, xmm2
	addsd	xmm1, xmm4
.LBB50_13:
	andpd	xmm1, xmmword ptr [rip + .LCPI50_0]
	movsd	xmm2, qword ptr [rip + .LCPI50_34] # xmm2 = [-0.0E+0,0.0E+0]
	andpd	xmm0, xmm2
	orpd	xmm0, xmm1
.LBB50_14:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	movaps	xmm8, xmmword ptr [rsp + 32]    # 16-byte Reload
	movaps	xmm9, xmmword ptr [rsp + 48]    # 16-byte Reload
	movaps	xmm10, xmmword ptr [rsp + 64]   # 16-byte Reload
	add	rsp, 88
	ret
                                        # -- End function
	.def	_xm_log10f;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_log10f                      # -- Begin function _xm_log10f
	.p2align	4, 0x90
_xm_log10f:                             # @_xm_log10f
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_log10
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_log10;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_log10                       # -- Begin function _xm_log10
	.p2align	4, 0x90
_xm_log10:                              # @_xm_log10
# %bb.0:
	jmp	m_log10                         # TAILCALL
                                        # -- End function
	.def	m_log10;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function m_log10
.LCPI53_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI53_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI53_2:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI53_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI53_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI53_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI53_6:
	.quad	0xbff0000000000000              # double -1
.LCPI53_7:
	.quad	0x4000000000000000              # double 2
.LCPI53_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI53_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI53_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI53_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI53_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI53_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI53_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI53_15:
	.quad	0xffffffff00000000              # double NaN
.LCPI53_16:
	.quad	0x3fd34413509f6000              # double 0.30102999566361177
.LCPI53_17:
	.quad	0x3fdbcb7b15200000              # double 0.43429448187816888
.LCPI53_18:
	.quad	0x3dbb9438ca9aadd5              # double 2.5082946711645275E-11
.LCPI53_19:
	.quad	0x3d59fef311f12b36              # double 3.6942390771589308E-13
	.text
	.p2align	4, 0x90
m_log10:                                # @m_log10
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomisd	xmm0, xmm0
	jp	.LBB53_8
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB53_4
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI53_0] # xmm1 = [NaN,0.0E+0]
	jmp	.LBB53_3
.LBB53_4:
	ucomisd	xmm0, xmm1
	jne	.LBB53_6
	jp	.LBB53_6
# %bb.5:
	movsd	xmm1, qword ptr [rip + .LCPI53_1] # xmm1 = [-Inf,0.0E+0]
.LBB53_3:
	xor	eax, eax
	test	al, al
	je	.LBB53_15
.LBB53_9:
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	je	.LBB53_11
# %bb.10:
	add	rax, -1023
	jmp	.LBB53_12
.LBB53_11:
	mulsd	xmm0, qword ptr [rip + .LCPI53_3]
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	add	rax, -1077
.LBB53_12:
	movabs	rdx, 4503599627370495
	and	rdx, rcx
	movabs	rcx, 4607182418800017408
	or	rcx, rdx
	movq	xmm0, rcx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI53_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI53_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB53_14
# %bb.13:
	mulsd	xmm0, xmm1
.LBB53_14:
	add	eax, ecx
	addsd	xmm0, qword ptr [rip + .LCPI53_6]
	movsd	xmm2, qword ptr [rip + .LCPI53_7] # xmm2 = [2.0E+0,0.0E+0]
	addsd	xmm2, xmm0
	movapd	xmm3, xmm0
	divsd	xmm3, xmm2
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	movapd	xmm5, xmm4
	mulsd	xmm5, xmm4
	movsd	xmm6, qword ptr [rip + .LCPI53_8] # xmm6 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI53_9]
	mulsd	xmm1, xmm0
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI53_10]
	movsd	xmm2, qword ptr [rip + .LCPI53_11] # xmm2 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm2, xmm5
	addsd	xmm2, qword ptr [rip + .LCPI53_12]
	mulsd	xmm1, xmm0
	mulsd	xmm2, xmm5
	addsd	xmm2, qword ptr [rip + .LCPI53_13]
	mulsd	xmm6, xmm5
	mulsd	xmm2, xmm5
	addsd	xmm2, qword ptr [rip + .LCPI53_14]
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm6
	movapd	xmm5, xmm0
	subsd	xmm5, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI53_15] # xmm4 = [NaN,0.0E+0]
	andpd	xmm4, xmm5
	subsd	xmm0, xmm4
	subsd	xmm0, xmm1
	addsd	xmm2, xmm1
	mulsd	xmm2, xmm3
	xorps	xmm3, xmm3
	cvtsi2sd	xmm3, eax
	addsd	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI53_16] # xmm1 = [3.0102999566361177E-1,0.0E+0]
	mulsd	xmm1, xmm3
	movsd	xmm0, qword ptr [rip + .LCPI53_17] # xmm0 = [4.3429448187816888E-1,0.0E+0]
	movapd	xmm5, xmm2
	addsd	xmm5, xmm4
	mulsd	xmm5, qword ptr [rip + .LCPI53_18]
	mulsd	xmm4, xmm0
	mulsd	xmm3, qword ptr [rip + .LCPI53_19]
	addsd	xmm3, xmm5
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm3
	movapd	xmm0, xmm1
	addsd	xmm0, xmm4
	subsd	xmm1, xmm0
	addsd	xmm1, xmm4
	addsd	xmm1, xmm2
	addsd	xmm1, xmm0
.LBB53_15:
	movapd	xmm0, xmm1
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
.LBB53_6:
	ucomisd	xmm0, qword ptr [rip + .LCPI53_2]
	jae	.LBB53_8
# %bb.7:
	mov	al, 1
                                        # implicit-def: $xmm1
	test	al, al
	jne	.LBB53_9
	jmp	.LBB53_15
.LBB53_8:
	xor	eax, eax
	movapd	xmm1, xmm0
	test	al, al
	je	.LBB53_15
	jmp	.LBB53_9
                                        # -- End function
	.def	_xm_log2f;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_log2f                       # -- Begin function _xm_log2f
	.p2align	4, 0x90
_xm_log2f:                              # @_xm_log2f
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	call	m_log2
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_log2;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_log2                        # -- Begin function _xm_log2
	.p2align	4, 0x90
_xm_log2:                               # @_xm_log2
# %bb.0:
	jmp	m_log2                          # TAILCALL
                                        # -- End function
	.def	m_log2;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	3, 0x0                          # -- Begin function m_log2
.LCPI56_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI56_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI56_2:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI56_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI56_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI56_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI56_6:
	.quad	0xbff0000000000000              # double -1
.LCPI56_7:
	.quad	0x4000000000000000              # double 2
.LCPI56_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI56_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI56_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI56_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI56_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI56_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI56_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI56_15:
	.quad	0xffffffff00000000              # double NaN
.LCPI56_16:
	.quad	0x3ff7154765200000              # double 1.4426950407214463
.LCPI56_17:
	.quad	0x3de705fc2eefa200              # double 1.6751713164886512E-10
	.text
	.p2align	4, 0x90
m_log2:                                 # @m_log2
# %bb.0:
	sub	rsp, 24
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	ucomisd	xmm0, xmm0
	jp	.LBB56_8
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB56_4
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI56_0] # xmm1 = [NaN,0.0E+0]
	jmp	.LBB56_3
.LBB56_4:
	ucomisd	xmm0, xmm1
	jne	.LBB56_6
	jp	.LBB56_6
# %bb.5:
	movsd	xmm1, qword ptr [rip + .LCPI56_1] # xmm1 = [-Inf,0.0E+0]
.LBB56_3:
	xor	eax, eax
	test	al, al
	je	.LBB56_15
.LBB56_9:
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	je	.LBB56_11
# %bb.10:
	add	rax, -1023
	jmp	.LBB56_12
.LBB56_11:
	mulsd	xmm0, qword ptr [rip + .LCPI56_3]
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	add	rax, -1077
.LBB56_12:
	movabs	rdx, 4503599627370495
	and	rdx, rcx
	movabs	rcx, 4607182418800017408
	or	rcx, rdx
	movq	xmm0, rcx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI56_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI56_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB56_14
# %bb.13:
	mulsd	xmm0, xmm1
.LBB56_14:
	addsd	xmm0, qword ptr [rip + .LCPI56_6]
	movsd	xmm3, qword ptr [rip + .LCPI56_7] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm0
	movapd	xmm2, xmm0
	divsd	xmm2, xmm3
	movapd	xmm4, xmm2
	mulsd	xmm4, xmm2
	movapd	xmm5, xmm4
	mulsd	xmm5, xmm4
	movsd	xmm6, qword ptr [rip + .LCPI56_8] # xmm6 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI56_9]
	add	eax, ecx
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI56_10]
	movsd	xmm3, qword ptr [rip + .LCPI56_11] # xmm3 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm3, xmm5
	addsd	xmm3, qword ptr [rip + .LCPI56_12]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm5
	addsd	xmm3, qword ptr [rip + .LCPI56_13]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm5
	addsd	xmm3, qword ptr [rip + .LCPI56_14]
	mulsd	xmm6, xmm5
	mulsd	xmm3, xmm4
	addsd	xmm3, xmm6
	movapd	xmm4, xmm0
	subsd	xmm4, xmm1
	movsd	xmm5, qword ptr [rip + .LCPI56_15] # xmm5 = [NaN,0.0E+0]
	andpd	xmm5, xmm4
	subsd	xmm0, xmm5
	subsd	xmm0, xmm1
	addsd	xmm3, xmm1
	mulsd	xmm3, xmm2
	addsd	xmm3, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, eax
	movsd	xmm0, qword ptr [rip + .LCPI56_16] # xmm0 = [1.4426950407214463E+0,0.0E+0]
	movapd	xmm2, xmm3
	addsd	xmm2, xmm5
	mulsd	xmm5, xmm0
	mulsd	xmm2, qword ptr [rip + .LCPI56_17]
	mulsd	xmm3, xmm0
	addsd	xmm2, xmm3
	movapd	xmm0, xmm5
	addsd	xmm0, xmm1
	subsd	xmm1, xmm0
	addsd	xmm1, xmm5
	addsd	xmm1, xmm2
	addsd	xmm1, xmm0
.LBB56_15:
	movapd	xmm0, xmm1
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	add	rsp, 24
	ret
.LBB56_6:
	ucomisd	xmm0, qword ptr [rip + .LCPI56_2]
	jae	.LBB56_8
# %bb.7:
	mov	al, 1
                                        # implicit-def: $xmm1
	test	al, al
	jne	.LBB56_9
	jmp	.LBB56_15
.LBB56_8:
	xor	eax, eax
	movapd	xmm1, xmm0
	test	al, al
	je	.LBB56_15
	jmp	.LBB56_9
                                        # -- End function
	.def	_xm_hypotf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_hypotf                      # -- Begin function _xm_hypotf
	.p2align	4, 0x90
_xm_hypotf:                             # @_xm_hypotf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	m_hypot
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_hypot;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_hypot                       # -- Begin function _xm_hypot
	.p2align	4, 0x90
_xm_hypot:                              # @_xm_hypot
# %bb.0:
	jmp	m_hypot                         # TAILCALL
                                        # -- End function
	.def	m_hypot;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_hypot
.LCPI59_0:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI59_1:
	.quad	0x7ff8000000000000              # double NaN
.LCPI59_2:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI59_3:
	.quad	0x3c90000000000000              # double 5.5511151231257827E-17
.LCPI59_4:
	.quad	0x5f30000000000000              # double 3.2733906078961419E+150
.LCPI59_5:
	.quad	0x3ff0000000000000              # double 1
.LCPI59_6:
	.quad	0x20b0000000000000              # double 3.0549363634996047E-151
.LCPI59_7:
	.quad	0x6570000000000000              # double 4.149515568880993E+180
.LCPI59_8:
	.quad	0x1a70000000000000              # double 2.4099198651028841E-181
.LCPI59_9:
	.quad	0x41a0000002000000              # double 134217729
	.text
	.p2align	4, 0x90
m_hypot:                                # @m_hypot
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	movq	rax, xmm1
	movq	rcx, xmm0
	movabs	rdx, 9223372036854775807
	and	rcx, rdx
	movabs	r8, 9218868437227405312
	cmp	rcx, r8
	setne	cl
	and	rax, rdx
	cmp	rax, r8
	setne	al
	and	al, cl
	cmp	al, 1
	jne	.LBB59_1
# %bb.2:
	ucomisd	xmm0, xmm1
	jp	.LBB59_3
# %bb.4:
	movapd	xmm2, xmmword ptr [rip + .LCPI59_2] # xmm2 = [NaN,NaN]
	andpd	xmm0, xmm2
	andpd	xmm1, xmm2
	movapd	xmm2, xmm0
	minsd	xmm2, xmm1
	maxsd	xmm1, xmm0
	xorpd	xmm0, xmm0
	ucomisd	xmm2, xmm0
	jne	.LBB59_5
	jnp	.LBB59_12
.LBB59_5:
	movsd	xmm0, qword ptr [rip + .LCPI59_3] # xmm0 = [5.5511151231257827E-17,0.0E+0]
	mulsd	xmm0, xmm1
	ucomisd	xmm0, xmm2
	ja	.LBB59_12
# %bb.6:
	ucomisd	xmm1, qword ptr [rip + .LCPI59_4]
	jbe	.LBB59_8
# %bb.7:
	movsd	xmm0, qword ptr [rip + .LCPI59_8] # xmm0 = [2.4099198651028841E-181,0.0E+0]
	mulsd	xmm1, xmm0
	mulsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI59_7] # xmm0 = [4.149515568880993E+180,0.0E+0]
	jmp	.LBB59_11
.LBB59_1:
	movsd	xmm1, qword ptr [rip + .LCPI59_0] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB59_12
.LBB59_8:
	movsd	xmm0, qword ptr [rip + .LCPI59_6] # xmm0 = [3.0549363634996047E-151,0.0E+0]
	ucomisd	xmm0, xmm1
	jbe	.LBB59_9
# %bb.10:
	movsd	xmm0, qword ptr [rip + .LCPI59_7] # xmm0 = [4.149515568880993E+180,0.0E+0]
	mulsd	xmm1, xmm0
	mulsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI59_8] # xmm0 = [2.4099198651028841E-181,0.0E+0]
	jmp	.LBB59_11
.LBB59_9:
	movsd	xmm0, qword ptr [rip + .LCPI59_5] # xmm0 = [1.0E+0,0.0E+0]
.LBB59_11:
	movapd	xmm3, xmm1
	mulsd	xmm3, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI59_9] # xmm4 = [1.34217729E+8,0.0E+0]
	movapd	xmm5, xmm1
	mulsd	xmm5, xmm4
	movapd	xmm6, xmm5
	subsd	xmm6, xmm1
	subsd	xmm5, xmm6
	subsd	xmm1, xmm5
	movapd	xmm6, xmm5
	mulsd	xmm6, xmm5
	subsd	xmm6, xmm3
	mulsd	xmm5, xmm1
	addsd	xmm6, xmm5
	addsd	xmm6, xmm5
	mulsd	xmm1, xmm1
	addsd	xmm1, xmm6
	movapd	xmm6, xmm2
	mulsd	xmm6, xmm2
	movapd	xmm5, xmm2
	mulsd	xmm5, xmm4
	movapd	xmm7, xmm5
	subsd	xmm7, xmm2
	subsd	xmm5, xmm7
	subsd	xmm2, xmm5
	movapd	xmm7, xmm5
	mulsd	xmm7, xmm5
	subsd	xmm7, xmm6
	mulsd	xmm5, xmm2
	addsd	xmm7, xmm5
	addsd	xmm7, xmm5
	mulsd	xmm2, xmm2
	addsd	xmm2, xmm7
	movapd	xmm5, xmm6
	addsd	xmm5, xmm3
	subsd	xmm3, xmm5
	addsd	xmm3, xmm6
	addsd	xmm3, xmm1
	addsd	xmm3, xmm2
	#APP

	sqrtsd	xmm1, xmm5

	#NO_APP
	movapd	xmm2, xmm1
	mulsd	xmm2, xmm1
	mulsd	xmm4, xmm1
	movapd	xmm6, xmm4
	subsd	xmm6, xmm1
	subsd	xmm4, xmm6
	movapd	xmm6, xmm1
	subsd	xmm6, xmm4
	movapd	xmm7, xmm4
	mulsd	xmm7, xmm4
	subsd	xmm7, xmm2
	mulsd	xmm4, xmm6
	addsd	xmm7, xmm4
	addsd	xmm7, xmm4
	mulsd	xmm6, xmm6
	addsd	xmm6, xmm7
	subsd	xmm5, xmm2
	subsd	xmm5, xmm6
	addsd	xmm5, xmm3
	movapd	xmm2, xmm1
	addsd	xmm2, xmm1
	divsd	xmm5, xmm2
	addsd	xmm5, xmm1
	mulsd	xmm5, xmm0
	movapd	xmm1, xmm5
.LBB59_12:
	movapd	xmm0, xmm1
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
.LBB59_3:
	movsd	xmm1, qword ptr [rip + .LCPI59_1] # xmm1 = [NaN,0.0E+0]
	jmp	.LBB59_12
                                        # -- End function
	.def	_xm_cbrtf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_cbrtf
.LCPI60_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI60_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI60_2:
	.quad	0x2d60000000000000              # double 3.9272747722381812E-90
.LCPI60_3:
	.quad	0x5280000000000000              # double 2.5462949704181076E+89
.LCPI60_4:
	.quad	0x39c0000000000000              # double 1.5777218104420236E-30
.LCPI60_5:
	.quad	0x4620000000000000              # double 6.338253001141147E+29
	.zero	8
.LCPI60_6:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI60_7:
	.quad	0xc008000000000000              # double -3
.LCPI60_8:
	.quad	0x4008000000000000              # double 3
.LCPI60_9:
	.quad	0x8000000000000000              # double -0
	.text
	.globl	_xm_cbrtf
	.p2align	4, 0x90
_xm_cbrtf:                              # @_xm_cbrtf
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	cvtss2sd	xmm1, xmm0
	movq	rax, xmm1
	movabs	rcx, 9223372036854775807
	and	rcx, rax
	movabs	rax, -4503599627370496
	add	rax, rcx
	shr	rax, 53
	cmp	eax, 1022
	ja	.LBB60_8
# %bb.1:
	movaps	xmm0, xmmword ptr [rip + .LCPI60_0] # xmm0 = [NaN,NaN]
	andps	xmm0, xmm1
	movsd	xmm3, qword ptr [rip + .LCPI60_2] # xmm3 = [3.9272747722381812E-90,0.0E+0]
	movsd	xmm2, qword ptr [rip + .LCPI60_1] # xmm2 = [1.0E+0,0.0E+0]
	ucomisd	xmm3, xmm0
	jbe	.LBB60_2
# %bb.9:
	movsd	xmm4, qword ptr [rip + .LCPI60_3] # xmm4 = [2.5462949704181076E+89,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI60_4] # xmm5 = [1.5777218104420236E-30,0.0E+0]
	.p2align	4, 0x90
.LBB60_10:                              # =>This Inner Loop Header: Depth=1
	mulsd	xmm0, xmm4
	mulsd	xmm2, xmm5
	ucomisd	xmm3, xmm0
	ja	.LBB60_10
.LBB60_2:
	ucomisd	xmm0, qword ptr [rip + .LCPI60_3]
	jbe	.LBB60_5
# %bb.3:
	movsd	xmm4, qword ptr [rip + .LCPI60_5] # xmm4 = [6.338253001141147E+29,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI60_3] # xmm5 = [2.5462949704181076E+89,0.0E+0]
	.p2align	4, 0x90
.LBB60_4:                               # =>This Inner Loop Header: Depth=1
	mulsd	xmm0, xmm3
	mulsd	xmm2, xmm4
	ucomisd	xmm0, xmm5
	ja	.LBB60_4
.LBB60_5:
	movq	rax, xmm0
	shr	rax, 52
	and	eax, 2047
	add	rax, -1025
	movabs	rcx, 6148914691236517206
	imul	rcx
	mov	rax, rdx
	shr	rax, 63
	add	eax, edx
	shl	rax, 52
	movabs	rcx, 4611686018427387904
	add	rcx, rax
	movq	xmm3, rcx
	movapd	xmm4, xmmword ptr [rip + .LCPI60_6] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm0
	mov	eax, 10
	movsd	xmm5, qword ptr [rip + .LCPI60_7] # xmm5 = [-3.0E+0,0.0E+0]
	.p2align	4, 0x90
.LBB60_6:                               # =>This Inner Loop Header: Depth=1
	movdqa	xmm6, xmm3
	mulsd	xmm3, xmm3
	mulsd	xmm3, xmm6
	addsd	xmm3, xmm4
	movapd	xmm7, xmm6
	mulsd	xmm7, xmm5
	mulsd	xmm7, xmm6
	divsd	xmm3, xmm7
	addsd	xmm3, xmm6
	dec	eax
	jne	.LBB60_6
# %bb.7:
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	divsd	xmm0, xmm4
	subsd	xmm0, xmm3
	divsd	xmm0, qword ptr [rip + .LCPI60_8]
	addsd	xmm0, xmm3
	mulsd	xmm2, xmm0
	andpd	xmm2, xmmword ptr [rip + .LCPI60_0]
	movsd	xmm0, qword ptr [rip + .LCPI60_9] # xmm0 = [-0.0E+0,0.0E+0]
	andps	xmm1, xmm0
	orpd	xmm1, xmm2
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB60_8:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_cbrt;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_cbrt
.LCPI61_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI61_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI61_2:
	.quad	0x2d60000000000000              # double 3.9272747722381812E-90
.LCPI61_3:
	.quad	0x5280000000000000              # double 2.5462949704181076E+89
.LCPI61_4:
	.quad	0x39c0000000000000              # double 1.5777218104420236E-30
.LCPI61_5:
	.quad	0x4620000000000000              # double 6.338253001141147E+29
	.zero	8
.LCPI61_6:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
.LCPI61_7:
	.quad	0xc008000000000000              # double -3
.LCPI61_8:
	.quad	0x4008000000000000              # double 3
.LCPI61_9:
	.quad	0x8000000000000000              # double -0
	.text
	.globl	_xm_cbrt
	.p2align	4, 0x90
_xm_cbrt:                               # @_xm_cbrt
# %bb.0:
	sub	rsp, 40
	movapd	xmmword ptr [rsp + 16], xmm7    # 16-byte Spill
	movapd	xmmword ptr [rsp], xmm6         # 16-byte Spill
	movq	rax, xmm0
	movabs	rcx, 9223372036854775807
	and	rcx, rax
	lea	rax, [rcx - 1]
	movabs	rdx, 4503599627370494
	cmp	rax, rdx
	seta	al
	movabs	rdx, -4503599627370496
	add	rdx, rcx
	shr	rdx, 53
	cmp	edx, 1023
	setae	cl
	test	al, cl
	jne	.LBB61_8
# %bb.1:
	movdqa	xmm1, xmmword ptr [rip + .LCPI61_0] # xmm1 = [NaN,NaN]
	pand	xmm1, xmm0
	movsd	xmm3, qword ptr [rip + .LCPI61_2] # xmm3 = [3.9272747722381812E-90,0.0E+0]
	movsd	xmm2, qword ptr [rip + .LCPI61_1] # xmm2 = [1.0E+0,0.0E+0]
	ucomisd	xmm3, xmm1
	jbe	.LBB61_2
# %bb.9:
	movsd	xmm4, qword ptr [rip + .LCPI61_3] # xmm4 = [2.5462949704181076E+89,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI61_4] # xmm5 = [1.5777218104420236E-30,0.0E+0]
	.p2align	4, 0x90
.LBB61_10:                              # =>This Inner Loop Header: Depth=1
	mulsd	xmm1, xmm4
	mulsd	xmm2, xmm5
	ucomisd	xmm3, xmm1
	ja	.LBB61_10
.LBB61_2:
	ucomisd	xmm1, qword ptr [rip + .LCPI61_3]
	jbe	.LBB61_5
# %bb.3:
	movsd	xmm4, qword ptr [rip + .LCPI61_5] # xmm4 = [6.338253001141147E+29,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI61_3] # xmm5 = [2.5462949704181076E+89,0.0E+0]
	.p2align	4, 0x90
.LBB61_4:                               # =>This Inner Loop Header: Depth=1
	mulsd	xmm1, xmm3
	mulsd	xmm2, xmm4
	ucomisd	xmm1, xmm5
	ja	.LBB61_4
.LBB61_5:
	movq	rax, xmm1
	shr	rax, 52
	and	eax, 2047
	add	rax, -1025
	movabs	rcx, 6148914691236517206
	imul	rcx
	mov	rax, rdx
	shr	rax, 63
	add	eax, edx
	shl	rax, 52
	movabs	rcx, 4611686018427387904
	add	rcx, rax
	movq	xmm3, rcx
	movapd	xmm4, xmmword ptr [rip + .LCPI61_6] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm1
	mov	eax, 10
	movsd	xmm5, qword ptr [rip + .LCPI61_7] # xmm5 = [-3.0E+0,0.0E+0]
	.p2align	4, 0x90
.LBB61_6:                               # =>This Inner Loop Header: Depth=1
	movdqa	xmm6, xmm3
	mulsd	xmm3, xmm3
	mulsd	xmm3, xmm6
	addsd	xmm3, xmm4
	movapd	xmm7, xmm6
	mulsd	xmm7, xmm5
	mulsd	xmm7, xmm6
	divsd	xmm3, xmm7
	addsd	xmm3, xmm6
	dec	eax
	jne	.LBB61_6
# %bb.7:
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	divsd	xmm1, xmm4
	subsd	xmm1, xmm3
	divsd	xmm1, qword ptr [rip + .LCPI61_8]
	addsd	xmm1, xmm3
	mulsd	xmm2, xmm1
	andpd	xmm2, xmmword ptr [rip + .LCPI61_0]
	movq	xmm1, qword ptr [rip + .LCPI61_9] # xmm1 = [-0.0E+0,0.0E+0]
	pand	xmm0, xmm1
	por	xmm0, xmm2
.LBB61_8:
	movaps	xmm6, xmmword ptr [rsp]         # 16-byte Reload
	movaps	xmm7, xmmword ptr [rsp + 16]    # 16-byte Reload
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_floorf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_floorf
.LCPI62_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI62_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI62_2:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_floorf
	.p2align	4, 0x90
_xm_floorf:                             # @_xm_floorf
# %bb.0:
	cvtss2sd	xmm1, xmm0
	ucomiss	xmm0, xmm0
	movaps	xmm2, xmm1
	jp	.LBB62_5
# %bb.1:
	movaps	xmm2, xmmword ptr [rip + .LCPI62_0] # xmm2 = [NaN,NaN]
	andps	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI62_1]
	movaps	xmm2, xmm1
	jae	.LBB62_5
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB62_3
# %bb.4:
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	jmp	.LBB62_5
.LBB62_3:
	xorps	xmm2, xmm2
	mulsd	xmm2, xmm1
.LBB62_5:
	movsd	xmm0, qword ptr [rip + .LCPI62_2] # xmm0 = [-1.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm0, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm0
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
                                        # -- End function
	.def	_xm_floor;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_floor
.LCPI63_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI63_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI63_2:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_floor
	.p2align	4, 0x90
_xm_floor:                              # @_xm_floor
# %bb.0:
	ucomisd	xmm0, xmm0
	movapd	xmm1, xmm0
	jp	.LBB63_5
# %bb.1:
	movapd	xmm1, xmmword ptr [rip + .LCPI63_0] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI63_1]
	movapd	xmm1, xmm0
	jae	.LBB63_5
# %bb.2:
	cvttsd2si	rax, xmm0
	test	rax, rax
	je	.LBB63_3
# %bb.4:
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	jmp	.LBB63_5
.LBB63_3:
	xorpd	xmm1, xmm1
	mulsd	xmm1, xmm0
.LBB63_5:
	movsd	xmm2, qword ptr [rip + .LCPI63_2] # xmm2 = [-1.0E+0,0.0E+0]
	addsd	xmm2, xmm1
	cmpltsd	xmm0, xmm1
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
	ret
                                        # -- End function
	.def	_xm_ceilf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_ceilf
.LCPI64_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI64_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI64_2:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_ceilf
	.p2align	4, 0x90
_xm_ceilf:                              # @_xm_ceilf
# %bb.0:
	cvtss2sd	xmm1, xmm0
	ucomiss	xmm0, xmm0
	movaps	xmm2, xmm1
	jp	.LBB64_5
# %bb.1:
	movaps	xmm2, xmmword ptr [rip + .LCPI64_0] # xmm2 = [NaN,NaN]
	andps	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI64_1]
	movaps	xmm2, xmm1
	jae	.LBB64_5
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB64_3
# %bb.4:
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	jmp	.LBB64_5
.LBB64_3:
	xorps	xmm2, xmm2
	mulsd	xmm2, xmm1
.LBB64_5:
	movsd	xmm0, qword ptr [rip + .LCPI64_2] # xmm0 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	movapd	xmm3, xmm2
	cmpltsd	xmm3, xmm1
	andpd	xmm0, xmm3
	andnpd	xmm3, xmm2
	orpd	xmm3, xmm0
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm3
	ret
                                        # -- End function
	.def	_xm_ceil;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_ceil
.LCPI65_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI65_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI65_2:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_ceil
	.p2align	4, 0x90
_xm_ceil:                               # @_xm_ceil
# %bb.0:
	ucomisd	xmm0, xmm0
	movapd	xmm2, xmm0
	jp	.LBB65_5
# %bb.1:
	movapd	xmm1, xmmword ptr [rip + .LCPI65_0] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI65_1]
	movapd	xmm2, xmm0
	jae	.LBB65_5
# %bb.2:
	cvttsd2si	rax, xmm0
	test	rax, rax
	je	.LBB65_3
# %bb.4:
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	jmp	.LBB65_5
.LBB65_3:
	xorpd	xmm2, xmm2
	mulsd	xmm2, xmm0
.LBB65_5:
	movsd	xmm3, qword ptr [rip + .LCPI65_2] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	movapd	xmm1, xmm2
	cmpltsd	xmm1, xmm0
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
	movapd	xmm0, xmm1
	ret
                                        # -- End function
	.def	_xm_roundf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_roundf
.LCPI66_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI66_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI66_2:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI66_3:
	.quad	0x3ff0000000000000              # double 1
.LCPI66_4:
	.quad	0xbfe0000000000000              # double -0.5
.LCPI66_5:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_roundf
	.p2align	4, 0x90
_xm_roundf:                             # @_xm_roundf
# %bb.0:
	cvtss2sd	xmm2, xmm0
	ucomiss	xmm0, xmm0
	movaps	xmm1, xmm2
	jp	.LBB66_5
# %bb.1:
	movaps	xmm1, xmmword ptr [rip + .LCPI66_0] # xmm1 = [NaN,NaN]
	andps	xmm1, xmm2
	ucomisd	xmm1, qword ptr [rip + .LCPI66_1]
	movaps	xmm1, xmm2
	jae	.LBB66_5
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB66_3
# %bb.4:
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	jmp	.LBB66_5
.LBB66_3:
	xorps	xmm1, xmm1
	mulsd	xmm1, xmm2
.LBB66_5:
	subsd	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI66_2]
	jae	.LBB66_6
# %bb.7:
	movsd	xmm0, qword ptr [rip + .LCPI66_4] # xmm0 = [-5.0E-1,0.0E+0]
	ucomisd	xmm0, xmm2
	jb	.LBB66_9
# %bb.8:
	addsd	xmm1, qword ptr [rip + .LCPI66_5]
.LBB66_9:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
.LBB66_6:
	addsd	xmm1, qword ptr [rip + .LCPI66_3]
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
                                        # -- End function
	.def	_xm_round;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_round
.LCPI67_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI67_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI67_2:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI67_3:
	.quad	0x3ff0000000000000              # double 1
.LCPI67_4:
	.quad	0xbfe0000000000000              # double -0.5
.LCPI67_5:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_round
	.p2align	4, 0x90
_xm_round:                              # @_xm_round
# %bb.0:
	movapd	xmm1, xmm0
	ucomisd	xmm0, xmm0
	jp	.LBB67_5
# %bb.1:
	movapd	xmm0, xmmword ptr [rip + .LCPI67_0] # xmm0 = [NaN,NaN]
	andpd	xmm0, xmm1
	ucomisd	xmm0, qword ptr [rip + .LCPI67_1]
	movapd	xmm0, xmm1
	jae	.LBB67_5
# %bb.2:
	cvttsd2si	rax, xmm1
	test	rax, rax
	je	.LBB67_3
# %bb.4:
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, rax
	jmp	.LBB67_5
.LBB67_3:
	xorpd	xmm0, xmm0
	mulsd	xmm0, xmm1
.LBB67_5:
	subsd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI67_2]
	jae	.LBB67_6
# %bb.7:
	movsd	xmm2, qword ptr [rip + .LCPI67_4] # xmm2 = [-5.0E-1,0.0E+0]
	ucomisd	xmm2, xmm1
	jb	.LBB67_9
# %bb.8:
	addsd	xmm0, qword ptr [rip + .LCPI67_5]
.LBB67_9:
	ret
.LBB67_6:
	addsd	xmm0, qword ptr [rip + .LCPI67_3]
	ret
                                        # -- End function
	.def	_xm_truncf;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_truncf
.LCPI68_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI68_1:
	.quad	0x4330000000000000              # double 4503599627370496
	.text
	.globl	_xm_truncf
	.p2align	4, 0x90
_xm_truncf:                             # @_xm_truncf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB68_6
# %bb.1:
	cvtss2sd	xmm1, xmm0
	movaps	xmm2, xmmword ptr [rip + .LCPI68_0] # xmm2 = [NaN,NaN]
	andps	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI68_1]
	jae	.LBB68_6
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB68_3
# %bb.4:
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	jmp	.LBB68_5
.LBB68_3:
	xorps	xmm0, xmm0
	mulsd	xmm1, xmm0
.LBB68_5:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB68_6:
	ret
                                        # -- End function
	.def	_xm_trunc;
	.scl	2;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function _xm_trunc
.LCPI69_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI69_1:
	.quad	0x4330000000000000              # double 4503599627370496
	.text
	.globl	_xm_trunc
	.p2align	4, 0x90
_xm_trunc:                              # @_xm_trunc
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB69_5
# %bb.1:
	movapd	xmm1, xmmword ptr [rip + .LCPI69_0] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI69_1]
	jae	.LBB69_5
# %bb.2:
	cvttsd2si	rax, xmm0
	test	rax, rax
	je	.LBB69_3
# %bb.4:
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, rax
.LBB69_5:
	ret
.LBB69_3:
	xorpd	xmm1, xmm1
	mulsd	xmm0, xmm1
	ret
                                        # -- End function
	.def	_xm_fmodf;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_fmodf                       # -- Begin function _xm_fmodf
	.p2align	4, 0x90
_xm_fmodf:                              # @_xm_fmodf
# %bb.0:
	sub	rsp, 40
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	m_fmod
	cvtsd2ss	xmm0, xmm0
	add	rsp, 40
	ret
                                        # -- End function
	.def	_xm_fmod;
	.scl	2;
	.type	32;
	.endef
	.globl	_xm_fmod                        # -- Begin function _xm_fmod
	.p2align	4, 0x90
_xm_fmod:                               # @_xm_fmod
# %bb.0:
	jmp	m_fmod                          # TAILCALL
                                        # -- End function
	.def	m_fmod;
	.scl	3;
	.type	32;
	.endef
	.section	.rdata,"dr"
	.p2align	4, 0x0                          # -- Begin function m_fmod
.LCPI72_0:
	.quad	0x7ff8000000000000              # double NaN
	.zero	8
.LCPI72_1:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI72_2:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.text
	.p2align	4, 0x90
m_fmod:                                 # @m_fmod
# %bb.0:
	push	rsi
	push	rdi
	movq	xmm2, qword ptr [rip + .LCPI72_0] # xmm2 = [NaN,0.0E+0]
	ucomisd	xmm0, xmm1
	jp	.LBB72_31
# %bb.1:
	movq	rdx, xmm0
	movabs	rax, 9223372036854775807
	and	rdx, rax
	movabs	rcx, 9218868437227405312
	cmp	rdx, rcx
	je	.LBB72_31
# %bb.2:
	xorpd	xmm3, xmm3
	ucomisd	xmm1, xmm3
	jne	.LBB72_3
	jnp	.LBB72_31
.LBB72_3:
	movq	rdx, xmm1
	and	rdx, rax
	cmp	rdx, rcx
	sete	al
	ucomisd	xmm0, xmm3
	setnp	cl
	sete	dl
	and	dl, cl
	or	dl, al
	jne	.LBB72_4
# %bb.5:
	movdqa	xmm2, xmmword ptr [rip + .LCPI72_1] # xmm2 = [NaN,NaN]
	pand	xmm1, xmmword ptr [rip + .LCPI72_1]
	pand	xmm2, xmm0
	movabs	r8, 4503599627370496
	movabs	rcx, 2251799813685248
	movq	r10, xmm2
	lea	rax, [r8 - 1]
	mov	rdx, r10
	and	rdx, rax
	shr	r10, 52
	jne	.LBB72_8
# %bb.6:
	mov	r10d, 1
	.p2align	4, 0x90
.LBB72_7:                               # =>This Inner Loop Header: Depth=1
	lea	r9, [rdx + rdx]
	dec	r10
	cmp	rdx, rcx
	mov	rdx, r9
	jb	.LBB72_7
	jmp	.LBB72_9
.LBB72_8:
	or	rdx, r8
	mov	r9, rdx
.LBB72_9:
	movq	rdx, xmm1
	mov	rsi, rdx
	and	rsi, rax
	cmp	rdx, r8
	jae	.LBB72_14
# %bb.10:
	mov	edx, 1
	.p2align	4, 0x90
.LBB72_11:                              # =>This Inner Loop Header: Depth=1
	lea	r11, [rsi + rsi]
	dec	rdx
	cmp	rsi, rcx
	mov	rsi, r11
	jb	.LBB72_11
# %bb.12:
	cmp	r10, rdx
	jl	.LBB72_4
	jmp	.LBB72_15
.LBB72_14:
	shr	rdx, 52
	or	rsi, r8
	mov	r11, rsi
	cmp	r10, rdx
	jl	.LBB72_4
.LBB72_15:
	jne	.LBB72_18
# %bb.16:
	cmp	r9, r11
	jae	.LBB72_18
.LBB72_4:
	movdqa	xmm2, xmm0
.LBB72_31:
	movdqa	xmm0, xmm2
	pop	rdi
	pop	rsi
	ret
.LBB72_18:
	cmp	r10, rdx
	jle	.LBB72_21
# %bb.19:
	xor	esi, esi
	.p2align	4, 0x90
.LBB72_20:                              # =>This Inner Loop Header: Depth=1
	cmp	r9, r11
	mov	rdi, r11
	cmovb	rdi, rsi
	sub	r9, rdi
	add	r9, r9
	dec	r10
	cmp	r10, rdx
	jg	.LBB72_20
.LBB72_21:
	xor	r10d, r10d
	cmp	r9, r11
	cmovae	r10, r11
	sub	r9, r10
	je	.LBB72_24
# %bb.22:
	cmp	r9, r8
	jae	.LBB72_25
	.p2align	4, 0x90
.LBB72_23:                              # =>This Inner Loop Header: Depth=1
	lea	r8, [r9 + r9]
	dec	rdx
	cmp	r9, rcx
	mov	r9, r8
	jb	.LBB72_23
	jmp	.LBB72_26
.LBB72_24:
	pxor	xmm1, xmm1
	mulsd	xmm0, xmm1
	movapd	xmm2, xmm0
	jmp	.LBB72_31
.LBB72_25:
	mov	r8, r9
.LBB72_26:
	test	rdx, rdx
	jle	.LBB72_28
# %bb.27:
	shl	rdx, 52
	and	r8, rax
	or	r8, rdx
	jmp	.LBB72_29
.LBB72_28:
	mov	cl, 1
	sub	cl, dl
	shr	r8, cl
.LBB72_29:
	pxor	xmm1, xmm1
	ucomisd	xmm1, xmm0
	movq	xmm2, r8
	jbe	.LBB72_31
# %bb.30:
	pxor	xmm2, xmmword ptr [rip + .LCPI72_2]
	jmp	.LBB72_31
                                        # -- End function
	.def	twoOverPi;
	.scl	3;
	.type	32;
	.endef
	.p2align	4, 0x90                         # -- Begin function twoOverPi
twoOverPi:                              # @twoOverPi
# %bb.0:
	cmp	ecx, 8
	jle	.LBB73_1
# %bb.16:
	cmp	ecx, 13
	jg	.LBB73_25
# %bb.17:
	cmp	ecx, 10
	jle	.LBB73_18
# %bb.21:
	cmp	ecx, 11
	je	.LBB73_39
# %bb.22:
	cmp	ecx, 12
	je	.LBB73_40
# %bb.23:
	cmp	ecx, 13
	jne	.LBB73_45
# %bb.24:
	movabs	rax, 7869616827067468215
	ret
.LBB73_1:
	cmp	ecx, 3
	jle	.LBB73_2
# %bb.8:
	cmp	ecx, 5
	jle	.LBB73_9
# %bb.12:
	cmp	ecx, 6
	je	.LBB73_36
# %bb.13:
	cmp	ecx, 7
	je	.LBB73_37
# %bb.14:
	cmp	ecx, 8
	jne	.LBB73_45
# %bb.15:
	movabs	rax, -1613291254968254911
	ret
.LBB73_25:
	cmp	ecx, 15
	jle	.LBB73_26
# %bb.29:
	cmp	ecx, 16
	je	.LBB73_42
# %bb.30:
	cmp	ecx, 17
	je	.LBB73_43
# %bb.31:
	cmp	ecx, 18
	jne	.LBB73_45
# %bb.32:
	movabs	rax, 6197850593633725355
	ret
.LBB73_2:
	cmp	ecx, 1
	jg	.LBB73_5
# %bb.3:
	test	ecx, ecx
	je	.LBB73_4
# %bb.44:
	cmp	ecx, 1
	jne	.LBB73_45
# %bb.33:
	movabs	rax, -277156292786332224
	ret
.LBB73_5:
	cmp	ecx, 2
	je	.LBB73_34
# %bb.6:
	cmp	ecx, 3
	jne	.LBB73_45
# %bb.7:
	movabs	rax, -121206125134887583
	ret
.LBB73_9:
	cmp	ecx, 4
	je	.LBB73_35
# %bb.10:
	cmp	ecx, 5
	jne	.LBB73_45
# %bb.11:
	movabs	rax, 452944820249399836
	ret
.LBB73_18:
	cmp	ecx, 9
	je	.LBB73_38
# %bb.19:
	cmp	ecx, 10
	jne	.LBB73_45
# %bb.20:
	movabs	rax, -7168499653074671557
	ret
.LBB73_26:
	cmp	ecx, 14
	je	.LBB73_41
# %bb.27:
	cmp	ecx, 15
	jne	.LBB73_45
# %bb.28:
	movabs	rax, 8441921394348257659
	ret
.LBB73_4:
	movabs	rax, -6703182060581546711
	ret
.LBB73_34:
	movabs	rax, -2638381946312093631
	ret
.LBB73_37:
	movabs	rax, -1692731182770600828
	ret
.LBB73_36:
	movabs	rax, -135693905287338178
	ret
.LBB73_40:
	movabs	rax, -1211730484530615009
	ret
.LBB73_43:
	movabs	rax, 7780917995555872008
	ret
.LBB73_35:
	movabs	rax, -5249950069107600672
	ret
.LBB73_39:
	movabs	rax, 2303758334597371919
	ret
.LBB73_42:
	movabs	rax, 4397547296490951402
	ret
.LBB73_38:
	movabs	rax, 4148332274289687028
	ret
.LBB73_41:
	movabs	rax, 5712322887342352941
	ret
.LBB73_45:
	xor	eax, eax
	ret
                                        # -- End function
	.addrsig
