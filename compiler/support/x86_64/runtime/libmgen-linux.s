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
	.intel_syntax noprefix
	.file	"libm-linux.c"
	.globl	sqrt                            # -- Begin function sqrt
	.p2align	4, 0x90
	.type	sqrt,@function
sqrt:                                   # @sqrt
# %bb.0:
	#APP

	sqrtsd	xmm0, xmm0

	#NO_APP
	ret
.Lfunc_end0:
	.size	sqrt, .Lfunc_end0-sqrt
                                        # -- End function
	.globl	sqrtf                           # -- Begin function sqrtf
	.p2align	4, 0x90
	.type	sqrtf,@function
sqrtf:                                  # @sqrtf
# %bb.0:
	#APP

	sqrtss	xmm0, xmm0

	#NO_APP
	ret
.Lfunc_end1:
	.size	sqrtf, .Lfunc_end1-sqrtf
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function sin
.LCPI2_0:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI2_1:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI2_3:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI2_4:
	.quad	0xbff0000000000000              # double -1
.LCPI2_5:
	.quad	0xbff921fb54442d18              # double -1.5707963267948966
.LCPI2_6:
	.quad	0xbda8fae9be8838d4              # double -1.1359647557788195E-11
.LCPI2_7:
	.quad	0x3e21ee9ebdb4b1c4              # double 2.0875723212981748E-9
.LCPI2_8:
	.quad	0xbe927e4f809c52ad              # double -2.7557314351390663E-7
.LCPI2_9:
	.quad	0x3efa01a019cb1590              # double 2.4801587289476729E-5
.LCPI2_10:
	.quad	0xbf56c16c16c15177              # double -0.001388888888887411
.LCPI2_11:
	.quad	0x3fa555555555554c              # double 0.041666666666666602
.LCPI2_12:
	.quad	0xbfe0000000000000              # double -0.5
.LCPI2_13:
	.quad	0x3ff0000000000000              # double 1
.LCPI2_15:
	.quad	0x3de5d93a5acfd57c              # double 1.5896909952115501E-10
.LCPI2_16:
	.quad	0xbe5ae5e68a2b9ceb              # double -2.5050760253406863E-8
.LCPI2_17:
	.quad	0x3ec71de357b1fe7d              # double 2.7557313707070068E-6
.LCPI2_18:
	.quad	0xbf2a01a019c161d5              # double -1.9841269829857949E-4
.LCPI2_19:
	.quad	0x3f8111111110f8a6              # double 0.0083333333333224895
.LCPI2_20:
	.quad	0xbfc5555555555549              # double -0.16666666666666632
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI2_2:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI2_14:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.text
	.globl	sin
	.p2align	4, 0x90
	.type	sin,@function
sin:                                    # @sin
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB2_9
# %bb.1:
	movapd	xmm1, xmm0
	divsd	xmm1, qword ptr [rip + .LCPI2_0]
	addsd	xmm1, qword ptr [rip + .LCPI2_1]
	movapd	xmm2, xmmword ptr [rip + .LCPI2_2] # xmm2 = [NaN,NaN]
	andpd	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI2_3]
	jae	.LBB2_3
# %bb.2:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI2_4] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB2_3:
	cvttsd2si	rax, xmm1
	mulsd	xmm1, qword ptr [rip + .LCPI2_5]
	addsd	xmm0, xmm1
	and	eax, 3
	movapd	xmm2, xmm0
	mulsd	xmm2, xmm0
	cmp	rax, 1
	jg	.LBB2_7
# %bb.4:
	test	rax, rax
	jne	.LBB2_5
# %bb.10:
	movsd	xmm1, qword ptr [rip + .LCPI2_15] # xmm1 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_19]
	movapd	xmm3, xmm0
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_20]
	mulsd	xmm3, xmm2
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm0
	movapd	xmm0, xmm1
	ret
.LBB2_7:
	cmp	eax, 2
	jne	.LBB2_8
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI2_15] # xmm1 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_17]
	movapd	xmm3, xmm0
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_18]
	mulsd	xmm3, xmm2
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI2_20]
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm0
	xorpd	xmm1, xmmword ptr [rip + .LCPI2_14]
	movapd	xmm0, xmm1
	ret
.LBB2_5:
	movsd	xmm0, qword ptr [rip + .LCPI2_6] # xmm0 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_7]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_8]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_9]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_10]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_11]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_12]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_13]
	ret
.LBB2_8:
	movsd	xmm0, qword ptr [rip + .LCPI2_6] # xmm0 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_7]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_8]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_9]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_10]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_11]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_12]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI2_13]
	xorpd	xmm0, xmmword ptr [rip + .LCPI2_14]
.LBB2_9:
	ret
.Lfunc_end2:
	.size	sin, .Lfunc_end2-sin
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function cos
.LCPI3_0:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI3_1:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI3_3:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI3_4:
	.quad	0xbff0000000000000              # double -1
.LCPI3_5:
	.quad	0xbff921fb54442d18              # double -1.5707963267948966
.LCPI3_6:
	.quad	0x3de5d93a5acfd57c              # double 1.5896909952115501E-10
.LCPI3_7:
	.quad	0xbe5ae5e68a2b9ceb              # double -2.5050760253406863E-8
.LCPI3_8:
	.quad	0x3ec71de357b1fe7d              # double 2.7557313707070068E-6
.LCPI3_9:
	.quad	0xbf2a01a019c161d5              # double -1.9841269829857949E-4
.LCPI3_10:
	.quad	0x3f8111111110f8a6              # double 0.0083333333333224895
.LCPI3_11:
	.quad	0xbfc5555555555549              # double -0.16666666666666632
.LCPI3_12:
	.quad	0xbda8fae9be8838d4              # double -1.1359647557788195E-11
.LCPI3_13:
	.quad	0x3e21ee9ebdb4b1c4              # double 2.0875723212981748E-9
.LCPI3_14:
	.quad	0xbe927e4f809c52ad              # double -2.7557314351390663E-7
.LCPI3_15:
	.quad	0x3efa01a019cb1590              # double 2.4801587289476729E-5
.LCPI3_16:
	.quad	0xbf56c16c16c15177              # double -0.001388888888887411
.LCPI3_17:
	.quad	0x3fa555555555554c              # double 0.041666666666666602
.LCPI3_18:
	.quad	0xbfe0000000000000              # double -0.5
.LCPI3_19:
	.quad	0x3ff0000000000000              # double 1
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI3_2:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI3_20:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.text
	.globl	cos
	.p2align	4, 0x90
	.type	cos,@function
cos:                                    # @cos
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB3_10
# %bb.1:
	movapd	xmm1, xmm0
	divsd	xmm1, qword ptr [rip + .LCPI3_0]
	addsd	xmm1, qword ptr [rip + .LCPI3_1]
	movapd	xmm2, xmmword ptr [rip + .LCPI3_2] # xmm2 = [NaN,NaN]
	andpd	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI3_3]
	jae	.LBB3_3
# %bb.2:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI3_4] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB3_3:
	cvttsd2si	rax, xmm1
	mulsd	xmm1, qword ptr [rip + .LCPI3_5]
	addsd	xmm0, xmm1
	and	eax, 3
	movapd	xmm2, xmm0
	mulsd	xmm2, xmm0
	cmp	rax, 1
	jg	.LBB3_7
# %bb.4:
	test	rax, rax
	jne	.LBB3_5
# %bb.11:
	movsd	xmm0, qword ptr [rip + .LCPI3_12] # xmm0 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_13]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_19]
	ret
.LBB3_7:
	cmp	eax, 2
	jne	.LBB3_8
# %bb.6:
	movsd	xmm0, qword ptr [rip + .LCPI3_12] # xmm0 = [-1.1359647557788195E-11,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_13]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI3_19]
	xorpd	xmm0, xmmword ptr [rip + .LCPI3_20]
	ret
.LBB3_5:
	movsd	xmm1, qword ptr [rip + .LCPI3_6] # xmm1 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_7]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_8]
	movapd	xmm3, xmm0
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_9]
	mulsd	xmm3, xmm2
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_10]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_11]
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm0
	xorpd	xmm1, xmmword ptr [rip + .LCPI3_20]
	jmp	.LBB3_9
.LBB3_8:
	movsd	xmm1, qword ptr [rip + .LCPI3_6] # xmm1 = [1.5896909952115501E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_7]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_8]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_9]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_10]
	movapd	xmm3, xmm0
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI3_11]
	mulsd	xmm3, xmm2
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm0
.LBB3_9:
	movapd	xmm0, xmm1
.LBB3_10:
	ret
.Lfunc_end3:
	.size	cos, .Lfunc_end3-cos
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function tan
.LCPI4_0:
	.quad	0x7ff0000000000000              # double +Inf
	.text
	.globl	tan
	.p2align	4, 0x90
	.type	tan,@function
tan:                                    # @tan
# %bb.0:
	push	rax
	movsd	qword ptr [rsp], xmm0           # 8-byte Spill
	call	cos
	movapd	xmm1, xmm0
	xorpd	xmm0, xmm0
	ucomisd	xmm1, xmm0
	jne	.LBB4_2
	jp	.LBB4_2
# %bb.1:
	movsd	xmm0, qword ptr [rip + .LCPI4_0] # xmm0 = [+Inf,0.0E+0]
	pop	rax
	ret
.LBB4_2:
	movsd	xmm0, qword ptr [rsp]           # 8-byte Reload
                                        # xmm0 = mem[0],zero
	movsd	qword ptr [rsp], xmm1           # 8-byte Spill
	call	sin
	divsd	xmm0, qword ptr [rsp]           # 8-byte Folded Reload
	pop	rax
	ret
.Lfunc_end4:
	.size	tan, .Lfunc_end4-tan
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function atan
.LCPI5_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI5_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI5_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI5_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI5_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI5_5:
	.quad	0xbff0000000000000              # double -1
.LCPI5_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI5_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI5_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI5_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI5_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI5_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI5_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI5_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI5_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI5_15:
	.quad	0x4000000000000000              # double 2
.LCPI5_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI5_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI5_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI5_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI5_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI5_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI5_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI5_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI5_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI5_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI5_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI5_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI5_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI5_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	atan
	.p2align	4, 0x90
	.type	atan,@function
atan:                                   # @atan
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB5_14
# %bb.1:
	movapd	xmm2, xmmword ptr [rip + .LCPI5_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm0
	maxsd	xmm2, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI5_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB5_3
# %bb.2:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI5_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB5_10
.LBB5_14:
	ret
.LBB5_3:
	movsd	xmm1, qword ptr [rip + .LCPI5_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB5_5
# %bb.4:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI5_5]
	movsd	xmm3, qword ptr [rip + .LCPI5_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI5_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI5_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB5_10
.LBB5_5:
	movsd	xmm1, qword ptr [rip + .LCPI5_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB5_7
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI5_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI5_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI5_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI5_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB5_10
.LBB5_7:
	movsd	xmm1, qword ptr [rip + .LCPI5_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB5_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI5_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI5_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI5_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI5_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI5_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB5_10
.LBB5_9:
	movsd	xmm1, qword ptr [rip + .LCPI5_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI5_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI5_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB5_10:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI5_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI5_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI5_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI5_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI5_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI5_24]
	movsd	xmm6, qword ptr [rip + .LCPI5_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI5_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI5_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI5_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI5_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB5_12
# %bb.11:
	subsd	xmm1, xmm6
	jmp	.LBB5_13
.LBB5_12:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB5_13:
	movapd	xmm2, xmmword ptr [rip + .LCPI5_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm1
	xorpd	xmm3, xmm3
	cmpltsd	xmm0, xmm3
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
	ret
.Lfunc_end5:
	.size	atan, .Lfunc_end5-atan
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function log
.LCPI6_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI6_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI6_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI6_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI6_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI6_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI6_6:
	.quad	0xbff0000000000000              # double -1
.LCPI6_7:
	.quad	0x4000000000000000              # double 2
.LCPI6_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI6_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI6_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI6_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI6_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI6_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI6_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI6_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI6_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	log
	.p2align	4, 0x90
	.type	log,@function
log:                                    # @log
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB6_9
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB6_3
# %bb.2:
	movsd	xmm0, qword ptr [rip + .LCPI6_0] # xmm0 = [NaN,0.0E+0]
	ret
.LBB6_3:
	ucomisd	xmm0, xmm1
	jne	.LBB6_5
	jp	.LBB6_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI6_1] # xmm0 = [-Inf,0.0E+0]
	ret
.LBB6_5:
	ucomisd	xmm0, qword ptr [rip + .LCPI6_2]
	ja	.LBB6_9
# %bb.6:
	movq	rcx, xmm0
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	rsi, 4503599627370495
	lea	rdi, [rsi + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI6_3]
	movq	r8, xmm0
	mov	rax, r8
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, rdi
	cmovb	rcx, r8
	cmovae	eax, edx
	and	rcx, rsi
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm2, rdx
	xor	ecx, ecx
	ucomisd	xmm2, qword ptr [rip + .LCPI6_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI6_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB6_8
# %bb.7:
	mulsd	xmm2, xmm1
.LBB6_8:
	addsd	xmm2, qword ptr [rip + .LCPI6_6]
	movsd	xmm0, qword ptr [rip + .LCPI6_7] # xmm0 = [2.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	movapd	xmm3, xmm2
	divsd	xmm3, xmm0
	movapd	xmm0, xmm3
	mulsd	xmm0, xmm3
	movapd	xmm5, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI6_8] # xmm4 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI6_9]
	add	eax, ecx
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI6_10]
	movsd	xmm6, qword ptr [rip + .LCPI6_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI6_12]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI6_13]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI6_14]
	mulsd	xmm4, xmm5
	mulsd	xmm6, xmm0
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, eax
	addsd	xmm6, xmm4
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI6_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm0
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	subsd	xmm1, xmm2
	mulsd	xmm0, qword ptr [rip + .LCPI6_16]
	subsd	xmm0, xmm1
.LBB6_9:
	ret
.Lfunc_end6:
	.size	log, .Lfunc_end6-log
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function exp
.LCPI7_0:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI7_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI7_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI7_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI7_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI7_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI7_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI7_7:
	.quad	0xbff0000000000000              # double -1
.LCPI7_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI7_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI7_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI7_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI7_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI7_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI7_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI7_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI7_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI7_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI7_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI7_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI7_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI7_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	exp
	.p2align	4, 0x90
	.type	exp,@function
exp:                                    # @exp
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB7_1
# %bb.3:
	ucomisd	xmm0, qword ptr [rip + .LCPI7_1]
	jbe	.LBB7_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI7_0] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB7_5:
	xorps	xmm1, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI7_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm0
	jbe	.LBB7_6
# %bb.2:
	movaps	xmm0, xmm1
	ret
.LBB7_6:
	movsd	xmm1, qword ptr [rip + .LCPI7_3] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI7_4]
	movsd	xmm2, qword ptr [rip + .LCPI7_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB7_10
# %bb.7:
	ucomisd	xmm1, xmm1
	jp	.LBB7_10
# %bb.8:
	ucomisd	xmm1, qword ptr [rip + .LCPI7_6]
	jae	.LBB7_10
# %bb.9:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI7_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB7_10:
	movsd	xmm2, qword ptr [rip + .LCPI7_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI7_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI7_10] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_11]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_12]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_13]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI7_4]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI7_21] # xmm3 = [1.0E+0,0.0E+0]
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
	movapd	xmm0, xmm1
	ret
.LBB7_1:
	movapd	xmm1, xmm0
	movapd	xmm0, xmm1
	ret
.Lfunc_end7:
	.size	exp, .Lfunc_end7-exp
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function pow
.LCPI8_0:
	.quad	0x3ff0000000000000              # double 1
.LCPI8_1:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI8_2:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI8_3:
	.quad	0xbff0000000000000              # double -1
.LCPI8_4:
	.quad	0x7ff8000000000000              # double NaN
.LCPI8_6:
	.quad	0xffefffffffffffff              # double -1.7976931348623157E+308
.LCPI8_7:
	.quad	0xc350000000000000              # double -18014398509481984
.LCPI8_8:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI8_9:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI8_10:
	.quad	0x4000000000000000              # double 2
.LCPI8_11:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI8_12:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI8_13:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI8_14:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI8_15:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI8_16:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI8_17:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI8_18:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI8_19:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
.LCPI8_20:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI8_21:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI8_22:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI8_23:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI8_24:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI8_25:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI8_26:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI8_27:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI8_28:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI8_29:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI8_30:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI8_31:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI8_32:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI8_33:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI8_34:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI8_35:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI8_36:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI8_37:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI8_38:
	.quad	0x4350000000000000              # double 18014398509481984
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI8_5:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.text
	.globl	pow
	.p2align	4, 0x90
	.type	pow,@function
pow:                                    # @pow
# %bb.0:
	xorpd	xmm2, xmm2
	ucomisd	xmm1, xmm2
	jne	.LBB8_2
	jp	.LBB8_2
# %bb.1:
	movsd	xmm0, qword ptr [rip + .LCPI8_0] # xmm0 = [1.0E+0,0.0E+0]
	ret
.LBB8_2:
	ucomisd	xmm0, xmm2
	jne	.LBB8_5
	jp	.LBB8_5
# %bb.3:
	ucomisd	xmm1, xmm2
	jbe	.LBB8_13
.LBB8_4:
	movapd	xmm0, xmm2
	ret
.LBB8_5:
	ucomisd	xmm0, xmm2
	jbe	.LBB8_14
# %bb.6:
	ucomisd	xmm0, qword ptr [rip + .LCPI8_37]
	ja	.LBB8_10
# %bb.7:
	movq	rcx, xmm0
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	rsi, 4503599627370495
	lea	rdi, [rsi + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI8_38]
	movq	r8, xmm0
	mov	rax, r8
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, rdi
	cmovb	rcx, r8
	cmovae	eax, edx
	and	rcx, rsi
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm3, rdx
	xor	ecx, ecx
	ucomisd	xmm3, qword ptr [rip + .LCPI8_8]
	seta	cl
	movsd	xmm2, qword ptr [rip + .LCPI8_9] # xmm2 = [5.0E-1,0.0E+0]
	jbe	.LBB8_9
# %bb.8:
	mulsd	xmm3, xmm2
.LBB8_9:
	add	eax, ecx
	addsd	xmm3, qword ptr [rip + .LCPI8_3]
	mulsd	xmm2, xmm3
	mulsd	xmm2, xmm3
	movsd	xmm0, qword ptr [rip + .LCPI8_10] # xmm0 = [2.0E+0,0.0E+0]
	addsd	xmm0, xmm3
	movapd	xmm4, xmm3
	divsd	xmm4, xmm0
	movapd	xmm0, xmm4
	mulsd	xmm0, xmm4
	movapd	xmm5, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm6, qword ptr [rip + .LCPI8_11] # xmm6 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI8_12]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI8_13]
	mulsd	xmm6, xmm5
	movsd	xmm7, qword ptr [rip + .LCPI8_14] # xmm7 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm7, xmm5
	addsd	xmm7, qword ptr [rip + .LCPI8_15]
	mulsd	xmm7, xmm5
	addsd	xmm7, qword ptr [rip + .LCPI8_16]
	mulsd	xmm7, xmm5
	addsd	xmm7, qword ptr [rip + .LCPI8_17]
	mulsd	xmm7, xmm0
	addsd	xmm7, xmm6
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, eax
	addsd	xmm7, xmm2
	movsd	xmm5, qword ptr [rip + .LCPI8_18] # xmm5 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm5, xmm0
	mulsd	xmm7, xmm4
	addsd	xmm7, xmm5
	subsd	xmm2, xmm7
	subsd	xmm2, xmm3
	mulsd	xmm0, qword ptr [rip + .LCPI8_19]
	subsd	xmm0, xmm2
.LBB8_10:
	mulsd	xmm0, xmm1
	ucomisd	xmm0, xmm0
	jp	.LBB8_42
# %bb.11:
	ucomisd	xmm0, qword ptr [rip + .LCPI8_21]
	jbe	.LBB8_20
.LBB8_13:
	movsd	xmm0, qword ptr [rip + .LCPI8_20] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB8_14:
	movsd	xmm4, qword ptr [rip + .LCPI8_1] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm1
	movapd	xmm3, xmm1
	jae	.LBB8_18
# %bb.15:
	ucomisd	xmm1, xmm1
	movapd	xmm3, xmm1
	jp	.LBB8_18
# %bb.16:
	ucomisd	xmm1, qword ptr [rip + .LCPI8_2]
	movapd	xmm3, xmm1
	jae	.LBB8_18
# %bb.17:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm5, qword ptr [rip + .LCPI8_3] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm2
	movapd	xmm3, xmm1
	cmpltsd	xmm3, xmm2
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm2
	orpd	xmm3, xmm5
.LBB8_18:
	ucomisd	xmm3, xmm1
	jne	.LBB8_19
	jnp	.LBB8_26
.LBB8_19:
	movsd	xmm0, qword ptr [rip + .LCPI8_4] # xmm0 = [NaN,0.0E+0]
	ret
.LBB8_20:
	xorpd	xmm2, xmm2
	movsd	xmm1, qword ptr [rip + .LCPI8_22] # xmm1 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm1, xmm0
	ja	.LBB8_4
# %bb.21:
	movsd	xmm1, qword ptr [rip + .LCPI8_23] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI8_9]
	movsd	xmm2, qword ptr [rip + .LCPI8_1] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB8_25
# %bb.22:
	ucomisd	xmm1, xmm1
	jp	.LBB8_25
# %bb.23:
	ucomisd	xmm1, qword ptr [rip + .LCPI8_2]
	jae	.LBB8_25
# %bb.24:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI8_3] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB8_25:
	movsd	xmm2, qword ptr [rip + .LCPI8_24] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI8_25] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI8_26] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_27]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_28]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_29]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_30]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_31]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_32]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_33]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_34]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_35]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_36]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI8_9]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI8_0] # xmm3 = [1.0E+0,0.0E+0]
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
	movapd	xmm0, xmm2
	ret
.LBB8_26:
	movapd	xmm5, xmmword ptr [rip + .LCPI8_5] # xmm5 = [-0.0E+0,-0.0E+0]
	xorpd	xmm5, xmm0
	ucomisd	xmm0, xmm0
	jp	.LBB8_31
# %bb.27:
	movsd	xmm2, qword ptr [rip + .LCPI8_6] # xmm2 = [-1.7976931348623157E+308,0.0E+0]
	ucomisd	xmm2, xmm0
	ja	.LBB8_31
# %bb.28:
	movq	rcx, xmm5
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	rsi, 4503599627370495
	lea	rdi, [rsi + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI8_7]
	movq	r8, xmm0
	mov	rax, r8
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, rdi
	cmovb	rcx, r8
	cmovae	eax, edx
	and	rcx, rsi
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm2, rdx
	xor	ecx, ecx
	ucomisd	xmm2, qword ptr [rip + .LCPI8_8]
	seta	cl
	movsd	xmm0, qword ptr [rip + .LCPI8_9] # xmm0 = [5.0E-1,0.0E+0]
	jbe	.LBB8_30
# %bb.29:
	mulsd	xmm2, xmm0
.LBB8_30:
	add	eax, ecx
	addsd	xmm2, qword ptr [rip + .LCPI8_3]
	mulsd	xmm0, xmm2
	mulsd	xmm0, xmm2
	movsd	xmm5, qword ptr [rip + .LCPI8_10] # xmm5 = [2.0E+0,0.0E+0]
	addsd	xmm5, xmm2
	movapd	xmm6, xmm2
	divsd	xmm6, xmm5
	movapd	xmm5, xmm6
	mulsd	xmm5, xmm6
	movapd	xmm7, xmm5
	mulsd	xmm7, xmm5
	movsd	xmm8, qword ptr [rip + .LCPI8_11] # xmm8 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm8, xmm7
	addsd	xmm8, qword ptr [rip + .LCPI8_12]
	mulsd	xmm8, xmm7
	addsd	xmm8, qword ptr [rip + .LCPI8_13]
	mulsd	xmm8, xmm7
	movsd	xmm9, qword ptr [rip + .LCPI8_14] # xmm9 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm9, xmm7
	addsd	xmm9, qword ptr [rip + .LCPI8_15]
	mulsd	xmm9, xmm7
	addsd	xmm9, qword ptr [rip + .LCPI8_16]
	mulsd	xmm9, xmm7
	addsd	xmm9, qword ptr [rip + .LCPI8_17]
	mulsd	xmm9, xmm5
	addsd	xmm9, xmm8
	xorps	xmm5, xmm5
	cvtsi2sd	xmm5, eax
	addsd	xmm9, xmm0
	movsd	xmm7, qword ptr [rip + .LCPI8_18] # xmm7 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm7, xmm5
	mulsd	xmm9, xmm6
	addsd	xmm9, xmm7
	subsd	xmm0, xmm9
	subsd	xmm0, xmm2
	mulsd	xmm5, qword ptr [rip + .LCPI8_19]
	subsd	xmm5, xmm0
.LBB8_31:
	mulsd	xmm5, xmm1
	ucomisd	xmm5, xmm5
	jp	.LBB8_43
# %bb.32:
	ucomisd	xmm5, qword ptr [rip + .LCPI8_21]
	jbe	.LBB8_34
# %bb.33:
	movsd	xmm2, qword ptr [rip + .LCPI8_20] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB8_40
.LBB8_34:
	xorpd	xmm2, xmm2
	movsd	xmm0, qword ptr [rip + .LCPI8_22] # xmm0 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm0, xmm5
	ja	.LBB8_40
# %bb.35:
	movsd	xmm0, qword ptr [rip + .LCPI8_23] # xmm0 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm0, xmm5
	addsd	xmm0, qword ptr [rip + .LCPI8_9]
	ucomisd	xmm4, xmm0
	jae	.LBB8_39
# %bb.36:
	ucomisd	xmm0, xmm0
	jp	.LBB8_39
# %bb.37:
	ucomisd	xmm0, qword ptr [rip + .LCPI8_2]
	jae	.LBB8_39
# %bb.38:
	cvttsd2si	rax, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	movsd	xmm2, qword ptr [rip + .LCPI8_3] # xmm2 = [-1.0E+0,0.0E+0]
	addsd	xmm2, xmm1
	cmpltsd	xmm0, xmm1
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
.LBB8_39:
	movsd	xmm1, qword ptr [rip + .LCPI8_24] # xmm1 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm5, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI8_25] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI8_26] # xmm1 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_27]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_28]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_29]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_30]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_31]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_32]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_33]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_34]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_35]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_36]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI8_9]
	mulsd	xmm1, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI8_0] # xmm4 = [1.0E+0,0.0E+0]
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
.LBB8_40:
	cvttsd2si	rax, xmm3
	test	al, 1
	je	.LBB8_4
# %bb.41:
	xorpd	xmm2, xmmword ptr [rip + .LCPI8_5]
	movapd	xmm0, xmm2
.LBB8_42:
	ret
.LBB8_43:
	movapd	xmm2, xmm5
	jmp	.LBB8_40
.Lfunc_end8:
	.size	pow, .Lfunc_end8-pow
                                        # -- End function
	.globl	sinf                            # -- Begin function sinf
	.p2align	4, 0x90
	.type	sinf,@function
sinf:                                   # @sinf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	sin
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end9:
	.size	sinf, .Lfunc_end9-sinf
                                        # -- End function
	.globl	cosf                            # -- Begin function cosf
	.p2align	4, 0x90
	.type	cosf,@function
cosf:                                   # @cosf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	cos
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end10:
	.size	cosf, .Lfunc_end10-cosf
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function tanf
.LCPI11_0:
	.long	0x7f800000                      # float +Inf
	.text
	.globl	tanf
	.p2align	4, 0x90
	.type	tanf,@function
tanf:                                   # @tanf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	movsd	qword ptr [rsp], xmm0           # 8-byte Spill
	call	cos
	movaps	xmm1, xmm0
	xorps	xmm0, xmm0
	ucomisd	xmm1, xmm0
	jne	.LBB11_2
	jp	.LBB11_2
# %bb.1:
	movss	xmm0, dword ptr [rip + .LCPI11_0] # xmm0 = [+Inf,0.0E+0,0.0E+0,0.0E+0]
	pop	rax
	ret
.LBB11_2:
	movsd	xmm0, qword ptr [rsp]           # 8-byte Reload
                                        # xmm0 = mem[0],zero
	movsd	qword ptr [rsp], xmm1           # 8-byte Spill
	call	sin
	divsd	xmm0, qword ptr [rsp]           # 8-byte Folded Reload
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end11:
	.size	tanf, .Lfunc_end11-tanf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function atanf
.LCPI12_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI12_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI12_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI12_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI12_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI12_5:
	.quad	0xbff0000000000000              # double -1
.LCPI12_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI12_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI12_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI12_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI12_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI12_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI12_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI12_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI12_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI12_15:
	.quad	0x4000000000000000              # double 2
.LCPI12_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI12_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI12_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI12_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI12_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI12_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI12_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI12_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI12_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI12_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI12_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI12_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI12_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI12_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	atanf
	.p2align	4, 0x90
	.type	atanf,@function
atanf:                                  # @atanf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB12_18
# %bb.1:
	cvtss2sd	xmm2, xmm0
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB12_3
# %bb.2:
	xorps	xmm2, xmmword ptr [rip + .LCPI12_0]
.LBB12_3:
	movsd	xmm4, qword ptr [rip + .LCPI12_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB12_5
# %bb.4:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI12_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB12_12
.LBB12_18:
	ret
.LBB12_5:
	movsd	xmm1, qword ptr [rip + .LCPI12_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB12_7
# %bb.6:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI12_5]
	movsd	xmm3, qword ptr [rip + .LCPI12_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI12_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI12_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB12_12
.LBB12_7:
	movsd	xmm1, qword ptr [rip + .LCPI12_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB12_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI12_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI12_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI12_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI12_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB12_12
.LBB12_9:
	movsd	xmm1, qword ptr [rip + .LCPI12_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB12_11
# %bb.10:
	movsd	xmm1, qword ptr [rip + .LCPI12_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI12_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI12_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI12_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI12_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB12_12
.LBB12_11:
	movsd	xmm1, qword ptr [rip + .LCPI12_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI12_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI12_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB12_12:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI12_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI12_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI12_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI12_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI12_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI12_24]
	movsd	xmm6, qword ptr [rip + .LCPI12_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI12_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI12_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI12_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI12_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB12_14
# %bb.13:
	subsd	xmm1, xmm6
	jmp	.LBB12_15
.LBB12_14:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB12_15:
	xorpd	xmm2, xmm2
	ucomiss	xmm2, xmm0
	jbe	.LBB12_17
# %bb.16:
	xorpd	xmm1, xmmword ptr [rip + .LCPI12_0]
.LBB12_17:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
.Lfunc_end12:
	.size	atanf, .Lfunc_end12-atanf
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function logf
.LCPI13_0:
	.long	0x7fc00000                      # float NaN
.LCPI13_1:
	.long	0xff800000                      # float -Inf
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI13_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI13_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI13_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI13_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI13_6:
	.quad	0xbff0000000000000              # double -1
.LCPI13_7:
	.quad	0x4000000000000000              # double 2
.LCPI13_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI13_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI13_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI13_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI13_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI13_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI13_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI13_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI13_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	logf
	.p2align	4, 0x90
	.type	logf,@function
logf:                                   # @logf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB13_9
# %bb.1:
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB13_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI13_0] # xmm0 = [NaN,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB13_3:
	ucomiss	xmm0, xmm1
	jne	.LBB13_5
	jp	.LBB13_5
# %bb.4:
	movss	xmm0, dword ptr [rip + .LCPI13_1] # xmm0 = [-Inf,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB13_5:
	xorps	xmm1, xmm1
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI13_2]
	ja	.LBB13_9
# %bb.6:
	movq	rcx, xmm1
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	rsi, 4503599627370495
	lea	rdi, [rsi + 1]
	mulsd	xmm1, qword ptr [rip + .LCPI13_3]
	movq	r8, xmm1
	mov	rax, r8
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, rdi
	cmovb	rcx, r8
	cmovae	eax, edx
	and	rcx, rsi
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm0, rdx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI13_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI13_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB13_8
# %bb.7:
	mulsd	xmm0, xmm1
.LBB13_8:
	add	eax, ecx
	addsd	xmm0, qword ptr [rip + .LCPI13_6]
	movsd	xmm3, qword ptr [rip + .LCPI13_7] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm0
	movapd	xmm2, xmm0
	divsd	xmm2, xmm3
	movapd	xmm3, xmm2
	mulsd	xmm3, xmm2
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	movsd	xmm5, qword ptr [rip + .LCPI13_8] # xmm5 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI13_9]
	mulsd	xmm1, xmm0
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI13_10]
	movsd	xmm6, qword ptr [rip + .LCPI13_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI13_12]
	mulsd	xmm1, xmm0
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI13_13]
	mulsd	xmm5, xmm4
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI13_14]
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm5
	xorps	xmm3, xmm3
	cvtsi2sd	xmm3, eax
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI13_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	mulsd	xmm3, qword ptr [rip + .LCPI13_16]
	subsd	xmm1, xmm0
	subsd	xmm3, xmm1
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm3
.LBB13_9:
	ret
.Lfunc_end13:
	.size	logf, .Lfunc_end13-logf
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function expf
.LCPI14_0:
	.long	0x7f800000                      # float +Inf
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI14_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI14_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI14_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI14_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI14_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI14_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI14_7:
	.quad	0xbff0000000000000              # double -1
.LCPI14_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI14_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI14_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI14_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI14_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI14_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI14_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI14_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI14_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI14_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI14_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI14_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI14_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI14_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	expf
	.p2align	4, 0x90
	.type	expf,@function
expf:                                   # @expf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB14_9
# %bb.1:
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI14_1]
	jbe	.LBB14_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI14_0] # xmm0 = [+Inf,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB14_3:
	xorps	xmm0, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI14_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm1
	ja	.LBB14_9
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI14_3] # xmm0 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, qword ptr [rip + .LCPI14_4]
	movsd	xmm2, qword ptr [rip + .LCPI14_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm0
	jae	.LBB14_8
# %bb.5:
	ucomisd	xmm0, xmm0
	jp	.LBB14_8
# %bb.6:
	ucomisd	xmm0, qword ptr [rip + .LCPI14_6]
	jae	.LBB14_8
# %bb.7:
	cvttsd2si	rax, xmm0
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI14_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm0, xmm2
	andpd	xmm3, xmm0
	andnpd	xmm0, xmm2
	orpd	xmm0, xmm3
.LBB14_8:
	movsd	xmm2, qword ptr [rip + .LCPI14_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm1, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI14_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm1
	movsd	xmm1, qword ptr [rip + .LCPI14_10] # xmm1 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_11]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_12]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_13]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_14]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_15]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_20]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI14_4]
	mulsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI14_21] # xmm3 = [1.0E+0,0.0E+0]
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
.LBB14_9:
	ret
.Lfunc_end14:
	.size	expf, .Lfunc_end14-expf
                                        # -- End function
	.globl	powf                            # -- Begin function powf
	.p2align	4, 0x90
	.type	powf,@function
powf:                                   # @powf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	pow
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end15:
	.size	powf, .Lfunc_end15-powf
                                        # -- End function
	.globl	_xm_sqrtf                       # -- Begin function _xm_sqrtf
	.p2align	4, 0x90
	.type	_xm_sqrtf,@function
_xm_sqrtf:                              # @_xm_sqrtf
# %bb.0:
	#APP

	sqrtss	xmm0, xmm0

	#NO_APP
	ret
.Lfunc_end16:
	.size	_xm_sqrtf, .Lfunc_end16-_xm_sqrtf
                                        # -- End function
	.globl	_xm_sqrt                        # -- Begin function _xm_sqrt
	.p2align	4, 0x90
	.type	_xm_sqrt,@function
_xm_sqrt:                               # @_xm_sqrt
# %bb.0:
	#APP

	sqrtsd	xmm0, xmm0

	#NO_APP
	ret
.Lfunc_end17:
	.size	_xm_sqrt, .Lfunc_end17-_xm_sqrt
                                        # -- End function
	.globl	_xm_sinf                        # -- Begin function _xm_sinf
	.p2align	4, 0x90
	.type	_xm_sinf,@function
_xm_sinf:                               # @_xm_sinf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	sin
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end18:
	.size	_xm_sinf, .Lfunc_end18-_xm_sinf
                                        # -- End function
	.globl	_xm_sin                         # -- Begin function _xm_sin
	.p2align	4, 0x90
	.type	_xm_sin,@function
_xm_sin:                                # @_xm_sin
# %bb.0:
	jmp	sin                             # TAILCALL
.Lfunc_end19:
	.size	_xm_sin, .Lfunc_end19-_xm_sin
                                        # -- End function
	.globl	_xm_cosf                        # -- Begin function _xm_cosf
	.p2align	4, 0x90
	.type	_xm_cosf,@function
_xm_cosf:                               # @_xm_cosf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	cos
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end20:
	.size	_xm_cosf, .Lfunc_end20-_xm_cosf
                                        # -- End function
	.globl	_xm_cos                         # -- Begin function _xm_cos
	.p2align	4, 0x90
	.type	_xm_cos,@function
_xm_cos:                                # @_xm_cos
# %bb.0:
	jmp	cos                             # TAILCALL
.Lfunc_end21:
	.size	_xm_cos, .Lfunc_end21-_xm_cos
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function _xm_tanf
.LCPI22_0:
	.long	0x7f800000                      # float +Inf
	.text
	.globl	_xm_tanf
	.p2align	4, 0x90
	.type	_xm_tanf,@function
_xm_tanf:                               # @_xm_tanf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	movsd	qword ptr [rsp], xmm0           # 8-byte Spill
	call	cos
	movaps	xmm1, xmm0
	xorps	xmm0, xmm0
	ucomisd	xmm1, xmm0
	jne	.LBB22_2
	jp	.LBB22_2
# %bb.1:
	movss	xmm0, dword ptr [rip + .LCPI22_0] # xmm0 = [+Inf,0.0E+0,0.0E+0,0.0E+0]
	pop	rax
	ret
.LBB22_2:
	movsd	xmm0, qword ptr [rsp]           # 8-byte Reload
                                        # xmm0 = mem[0],zero
	movsd	qword ptr [rsp], xmm1           # 8-byte Spill
	call	sin
	divsd	xmm0, qword ptr [rsp]           # 8-byte Folded Reload
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end22:
	.size	_xm_tanf, .Lfunc_end22-_xm_tanf
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xm_tan
.LCPI23_0:
	.quad	0x7ff0000000000000              # double +Inf
	.text
	.globl	_xm_tan
	.p2align	4, 0x90
	.type	_xm_tan,@function
_xm_tan:                                # @_xm_tan
# %bb.0:
	push	rax
	movsd	qword ptr [rsp], xmm0           # 8-byte Spill
	call	cos
	movapd	xmm1, xmm0
	xorpd	xmm0, xmm0
	ucomisd	xmm1, xmm0
	jne	.LBB23_2
	jp	.LBB23_2
# %bb.1:
	movsd	xmm0, qword ptr [rip + .LCPI23_0] # xmm0 = [+Inf,0.0E+0]
	pop	rax
	ret
.LBB23_2:
	movsd	xmm0, qword ptr [rsp]           # 8-byte Reload
                                        # xmm0 = mem[0],zero
	movsd	qword ptr [rsp], xmm1           # 8-byte Spill
	call	sin
	divsd	xmm0, qword ptr [rsp]           # 8-byte Folded Reload
	pop	rax
	ret
.Lfunc_end23:
	.size	_xm_tan, .Lfunc_end23-_xm_tan
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_atanf
.LCPI24_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI24_1:
	.quad	0x3fdc000000000000              # double 0.4375
.LCPI24_2:
	.quad	0x3fe6000000000000              # double 0.6875
.LCPI24_3:
	.quad	0x3ff3000000000000              # double 1.1875
.LCPI24_4:
	.quad	0x4003800000000000              # double 2.4375
.LCPI24_5:
	.quad	0xbff0000000000000              # double -1
.LCPI24_6:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI24_7:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI24_8:
	.quad	0xbff8000000000000              # double -1.5
.LCPI24_9:
	.quad	0x3ff8000000000000              # double 1.5
.LCPI24_10:
	.quad	0x3ff0000000000000              # double 1
.LCPI24_11:
	.quad	0x3fef730bd281f69b              # double 0.98279372324732905
.LCPI24_12:
	.quad	0x3c7007887af0cbbd              # double 1.3903311031230998E-17
.LCPI24_13:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI24_14:
	.quad	0x3c81a62633145c07              # double 3.061616997868383E-17
.LCPI24_15:
	.quad	0x4000000000000000              # double 2
.LCPI24_16:
	.quad	0x3fddac670561bb4f              # double 0.46364760900080609
.LCPI24_17:
	.quad	0x3c7a2b7f222f65e2              # double 2.2698777452961687E-17
.LCPI24_18:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
.LCPI24_19:
	.quad	0x3f90ad3ae322da11              # double 0.016285820115365782
.LCPI24_20:
	.quad	0x3fa97b4b24760deb              # double 0.049768779946159324
.LCPI24_21:
	.quad	0x3fb10d66a0d03d51              # double 0.066610731373875312
.LCPI24_22:
	.quad	0x3fb745cdc54c206e              # double 0.090908871334365065
.LCPI24_23:
	.quad	0x3fc24924920083ff              # double 0.14285714272503466
.LCPI24_24:
	.quad	0x3fd555555555550d              # double 0.33333333333332932
.LCPI24_25:
	.quad	0xbfa2b4442c6a6c2f              # double -0.036531572744216916
.LCPI24_26:
	.quad	0xbfadde2d52defd9a              # double -0.058335701337905735
.LCPI24_27:
	.quad	0xbfb3b0f2af749a6d              # double -0.0769187620504483
.LCPI24_28:
	.quad	0xbfbc71c6fe231671              # double -0.11111110405462356
.LCPI24_29:
	.quad	0xbfc999999998ebc4              # double -0.19999999999876483
	.text
	.globl	_xm_atanf
	.p2align	4, 0x90
	.type	_xm_atanf,@function
_xm_atanf:                              # @_xm_atanf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB24_18
# %bb.1:
	cvtss2sd	xmm2, xmm0
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB24_3
# %bb.2:
	xorps	xmm2, xmmword ptr [rip + .LCPI24_0]
.LBB24_3:
	movsd	xmm4, qword ptr [rip + .LCPI24_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB24_5
# %bb.4:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI24_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB24_12
.LBB24_18:
	ret
.LBB24_5:
	movsd	xmm1, qword ptr [rip + .LCPI24_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB24_7
# %bb.6:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI24_5]
	movsd	xmm3, qword ptr [rip + .LCPI24_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI24_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI24_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB24_12
.LBB24_7:
	movsd	xmm1, qword ptr [rip + .LCPI24_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB24_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI24_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI24_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI24_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI24_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB24_12
.LBB24_9:
	movsd	xmm1, qword ptr [rip + .LCPI24_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB24_11
# %bb.10:
	movsd	xmm1, qword ptr [rip + .LCPI24_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI24_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI24_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI24_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI24_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB24_12
.LBB24_11:
	movsd	xmm1, qword ptr [rip + .LCPI24_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI24_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI24_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB24_12:
	ucomisd	xmm4, xmm2
	movapd	xmm7, xmm1
	mulsd	xmm7, xmm1
	movapd	xmm2, xmm7
	mulsd	xmm2, xmm7
	movsd	xmm4, qword ptr [rip + .LCPI24_19] # xmm4 = [1.6285820115365782E-2,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI24_20]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI24_21]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI24_22]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI24_23]
	mulsd	xmm4, xmm2
	addsd	xmm4, qword ptr [rip + .LCPI24_24]
	movsd	xmm6, qword ptr [rip + .LCPI24_25] # xmm6 = [-3.6531572744216916E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI24_26]
	mulsd	xmm4, xmm7
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI24_27]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI24_28]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI24_29]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	mulsd	xmm6, xmm1
	jbe	.LBB24_14
# %bb.13:
	subsd	xmm1, xmm6
	jmp	.LBB24_15
.LBB24_14:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB24_15:
	xorpd	xmm2, xmm2
	ucomiss	xmm2, xmm0
	jbe	.LBB24_17
# %bb.16:
	xorpd	xmm1, xmmword ptr [rip + .LCPI24_0]
.LBB24_17:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
.Lfunc_end24:
	.size	_xm_atanf, .Lfunc_end24-_xm_atanf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_atan
.LCPI25_0:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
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
	.globl	_xm_atan
	.p2align	4, 0x90
	.type	_xm_atan,@function
_xm_atan:                               # @_xm_atan
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB25_14
# %bb.1:
	movapd	xmm2, xmmword ptr [rip + .LCPI25_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm0
	maxsd	xmm2, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI25_1] # xmm4 = [4.375E-1,0.0E+0]
	ucomisd	xmm4, xmm2
	jbe	.LBB25_3
# %bb.2:
	xorpd	xmm5, xmm5
	movsd	xmm1, qword ptr [rip + .LCPI25_18] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm2
	xorpd	xmm3, xmm3
	movapd	xmm1, xmm2
	jbe	.LBB25_10
.LBB25_14:
	ret
.LBB25_3:
	movsd	xmm1, qword ptr [rip + .LCPI25_2] # xmm1 = [6.875E-1,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB25_5
# %bb.4:
	movapd	xmm1, xmm2
	addsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI25_5]
	movsd	xmm3, qword ptr [rip + .LCPI25_15] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI25_16] # xmm3 = [4.6364760900080609E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_17] # xmm5 = [2.2698777452961687E-17,0.0E+0]
	jmp	.LBB25_10
.LBB25_5:
	movsd	xmm1, qword ptr [rip + .LCPI25_3] # xmm1 = [1.1875E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB25_7
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI25_5] # xmm1 = [-1.0E+0,0.0E+0]
	addsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI25_10] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI25_13] # xmm3 = [7.8539816339744828E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_14] # xmm5 = [3.061616997868383E-17,0.0E+0]
	jmp	.LBB25_10
.LBB25_7:
	movsd	xmm1, qword ptr [rip + .LCPI25_4] # xmm1 = [2.4375E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB25_9
# %bb.8:
	movsd	xmm1, qword ptr [rip + .LCPI25_8] # xmm1 = [-1.5E+0,0.0E+0]
	movsd	xmm3, qword ptr [rip + .LCPI25_9] # xmm3 = [1.5E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI25_10]
	addsd	xmm1, xmm2
	divsd	xmm1, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI25_11] # xmm3 = [9.8279372324732905E-1,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_12] # xmm5 = [1.3903311031230998E-17,0.0E+0]
	jmp	.LBB25_10
.LBB25_9:
	movsd	xmm1, qword ptr [rip + .LCPI25_5] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI25_6] # xmm3 = [1.5707963267948966E+0,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI25_7] # xmm5 = [6.123233995736766E-17,0.0E+0]
.LBB25_10:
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
	jbe	.LBB25_12
# %bb.11:
	subsd	xmm1, xmm6
	jmp	.LBB25_13
.LBB25_12:
	subsd	xmm6, xmm5
	subsd	xmm1, xmm6
	addsd	xmm1, xmm3
.LBB25_13:
	movapd	xmm2, xmmword ptr [rip + .LCPI25_0] # xmm2 = [-0.0E+0,-0.0E+0]
	xorpd	xmm2, xmm1
	xorpd	xmm3, xmm3
	cmpltsd	xmm0, xmm3
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
	ret
.Lfunc_end25:
	.size	_xm_atan, .Lfunc_end25-_xm_atan
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function _xm_lnf
.LCPI26_0:
	.long	0x7fc00000                      # float NaN
.LCPI26_1:
	.long	0xff800000                      # float -Inf
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI26_2:
	.quad	0x7fefffffffffffff              # double 1.7976931348623157E+308
.LCPI26_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI26_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI26_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI26_6:
	.quad	0xbff0000000000000              # double -1
.LCPI26_7:
	.quad	0x4000000000000000              # double 2
.LCPI26_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI26_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI26_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI26_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI26_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI26_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI26_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI26_15:
	.quad	0x3dea39ef35793c76              # double 1.9082149292705877E-10
.LCPI26_16:
	.quad	0x3fe62e42fee00000              # double 0.69314718036912382
	.text
	.globl	_xm_lnf
	.p2align	4, 0x90
	.type	_xm_lnf,@function
_xm_lnf:                                # @_xm_lnf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB26_9
# %bb.1:
	xorps	xmm1, xmm1
	ucomiss	xmm1, xmm0
	jbe	.LBB26_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI26_0] # xmm0 = [NaN,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB26_3:
	ucomiss	xmm0, xmm1
	jne	.LBB26_5
	jp	.LBB26_5
# %bb.4:
	movss	xmm0, dword ptr [rip + .LCPI26_1] # xmm0 = [-Inf,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB26_5:
	xorps	xmm1, xmm1
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI26_2]
	ja	.LBB26_9
# %bb.6:
	movq	rcx, xmm1
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	rsi, 4503599627370495
	lea	rdi, [rsi + 1]
	mulsd	xmm1, qword ptr [rip + .LCPI26_3]
	movq	r8, xmm1
	mov	rax, r8
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, rdi
	cmovb	rcx, r8
	cmovae	eax, edx
	and	rcx, rsi
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm0, rdx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI26_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI26_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB26_8
# %bb.7:
	mulsd	xmm0, xmm1
.LBB26_8:
	add	eax, ecx
	addsd	xmm0, qword ptr [rip + .LCPI26_6]
	movsd	xmm3, qword ptr [rip + .LCPI26_7] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm0
	movapd	xmm2, xmm0
	divsd	xmm2, xmm3
	movapd	xmm3, xmm2
	mulsd	xmm3, xmm2
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	movsd	xmm5, qword ptr [rip + .LCPI26_8] # xmm5 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI26_9]
	mulsd	xmm1, xmm0
	mulsd	xmm5, xmm4
	addsd	xmm5, qword ptr [rip + .LCPI26_10]
	movsd	xmm6, qword ptr [rip + .LCPI26_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI26_12]
	mulsd	xmm1, xmm0
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI26_13]
	mulsd	xmm5, xmm4
	mulsd	xmm6, xmm4
	addsd	xmm6, qword ptr [rip + .LCPI26_14]
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm5
	xorps	xmm3, xmm3
	cvtsi2sd	xmm3, eax
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI26_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	mulsd	xmm3, qword ptr [rip + .LCPI26_16]
	subsd	xmm1, xmm0
	subsd	xmm3, xmm1
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm3
.LBB26_9:
	ret
.Lfunc_end26:
	.size	_xm_lnf, .Lfunc_end26-_xm_lnf
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xm_ln
.LCPI27_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI27_1:
	.quad	0xfff0000000000000              # double -Inf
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
	.globl	_xm_ln
	.p2align	4, 0x90
	.type	_xm_ln,@function
_xm_ln:                                 # @_xm_ln
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB27_9
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB27_3
# %bb.2:
	movsd	xmm0, qword ptr [rip + .LCPI27_0] # xmm0 = [NaN,0.0E+0]
	ret
.LBB27_3:
	ucomisd	xmm0, xmm1
	jne	.LBB27_5
	jp	.LBB27_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI27_1] # xmm0 = [-Inf,0.0E+0]
	ret
.LBB27_5:
	ucomisd	xmm0, qword ptr [rip + .LCPI27_2]
	ja	.LBB27_9
# %bb.6:
	movq	rcx, xmm0
	mov	rdx, rcx
	shr	rdx, 52
	add	edx, -1023
	movabs	rsi, 4503599627370495
	lea	rdi, [rsi + 1]
	mulsd	xmm0, qword ptr [rip + .LCPI27_3]
	movq	r8, xmm0
	mov	rax, r8
	shr	rax, 52
	add	eax, -1077
	cmp	rcx, rdi
	cmovb	rcx, r8
	cmovae	eax, edx
	and	rcx, rsi
	movabs	rdx, 4607182418800017408
	or	rdx, rcx
	movq	xmm2, rdx
	xor	ecx, ecx
	ucomisd	xmm2, qword ptr [rip + .LCPI27_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI27_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB27_8
# %bb.7:
	mulsd	xmm2, xmm1
.LBB27_8:
	addsd	xmm2, qword ptr [rip + .LCPI27_6]
	movsd	xmm0, qword ptr [rip + .LCPI27_7] # xmm0 = [2.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	movapd	xmm3, xmm2
	divsd	xmm3, xmm0
	movapd	xmm0, xmm3
	mulsd	xmm0, xmm3
	movapd	xmm5, xmm0
	mulsd	xmm5, xmm0
	movsd	xmm4, qword ptr [rip + .LCPI27_8] # xmm4 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI27_9]
	add	eax, ecx
	mulsd	xmm4, xmm5
	addsd	xmm4, qword ptr [rip + .LCPI27_10]
	movsd	xmm6, qword ptr [rip + .LCPI27_11] # xmm6 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI27_12]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI27_13]
	mulsd	xmm1, xmm2
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI27_14]
	mulsd	xmm4, xmm5
	mulsd	xmm6, xmm0
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, eax
	addsd	xmm6, xmm4
	addsd	xmm6, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI27_15] # xmm4 = [1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm0
	mulsd	xmm6, xmm3
	addsd	xmm6, xmm4
	subsd	xmm1, xmm6
	subsd	xmm1, xmm2
	mulsd	xmm0, qword ptr [rip + .LCPI27_16]
	subsd	xmm0, xmm1
.LBB27_9:
	ret
.Lfunc_end27:
	.size	_xm_ln, .Lfunc_end27-_xm_ln
                                        # -- End function
	.section	.rodata.cst4,"aM",@progbits,4
	.p2align	2, 0x0                          # -- Begin function _xm_expf
.LCPI28_0:
	.long	0x7f800000                      # float +Inf
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI28_1:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI28_2:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI28_3:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI28_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI28_5:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI28_6:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI28_7:
	.quad	0xbff0000000000000              # double -1
.LCPI28_8:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI28_9:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI28_10:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI28_11:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI28_12:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI28_13:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI28_14:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI28_15:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI28_16:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI28_17:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI28_18:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI28_19:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI28_20:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI28_21:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_expf
	.p2align	4, 0x90
	.type	_xm_expf,@function
_xm_expf:                               # @_xm_expf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB28_9
# %bb.1:
	cvtss2sd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI28_1]
	jbe	.LBB28_3
# %bb.2:
	movss	xmm0, dword ptr [rip + .LCPI28_0] # xmm0 = [+Inf,0.0E+0,0.0E+0,0.0E+0]
	ret
.LBB28_3:
	xorps	xmm0, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI28_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm1
	ja	.LBB28_9
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI28_3] # xmm0 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm0, xmm1
	addsd	xmm0, qword ptr [rip + .LCPI28_4]
	movsd	xmm2, qword ptr [rip + .LCPI28_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm0
	jae	.LBB28_8
# %bb.5:
	ucomisd	xmm0, xmm0
	jp	.LBB28_8
# %bb.6:
	ucomisd	xmm0, qword ptr [rip + .LCPI28_6]
	jae	.LBB28_8
# %bb.7:
	cvttsd2si	rax, xmm0
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI28_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm0, xmm2
	andpd	xmm3, xmm0
	andnpd	xmm0, xmm2
	orpd	xmm0, xmm3
.LBB28_8:
	movsd	xmm2, qword ptr [rip + .LCPI28_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm1, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI28_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm1
	movsd	xmm1, qword ptr [rip + .LCPI28_10] # xmm1 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_11]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_12]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_13]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_14]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_15]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_20]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI28_4]
	mulsd	xmm1, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI28_21] # xmm3 = [1.0E+0,0.0E+0]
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
.LBB28_9:
	ret
.Lfunc_end28:
	.size	_xm_expf, .Lfunc_end28-_xm_expf
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function _xm_exp
.LCPI29_0:
	.quad	0x7ff0000000000000              # double +Inf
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
	.globl	_xm_exp
	.p2align	4, 0x90
	.type	_xm_exp,@function
_xm_exp:                                # @_xm_exp
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB29_1
# %bb.3:
	ucomisd	xmm0, qword ptr [rip + .LCPI29_1]
	jbe	.LBB29_5
# %bb.4:
	movsd	xmm0, qword ptr [rip + .LCPI29_0] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB29_5:
	xorps	xmm1, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI29_2] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm0
	jbe	.LBB29_6
# %bb.2:
	movaps	xmm0, xmm1
	ret
.LBB29_6:
	movsd	xmm1, qword ptr [rip + .LCPI29_3] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI29_4]
	movsd	xmm2, qword ptr [rip + .LCPI29_5] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB29_10
# %bb.7:
	ucomisd	xmm1, xmm1
	jp	.LBB29_10
# %bb.8:
	ucomisd	xmm1, qword ptr [rip + .LCPI29_6]
	jae	.LBB29_10
# %bb.9:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI29_7] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB29_10:
	movsd	xmm2, qword ptr [rip + .LCPI29_8] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI29_9] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI29_10] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_11]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_12]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_13]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI29_4]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI29_21] # xmm3 = [1.0E+0,0.0E+0]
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
	movapd	xmm0, xmm1
	ret
.LBB29_1:
	movapd	xmm1, xmm0
	movapd	xmm0, xmm1
	ret
.Lfunc_end29:
	.size	_xm_exp, .Lfunc_end29-_xm_exp
                                        # -- End function
	.globl	_xm_powf                        # -- Begin function _xm_powf
	.p2align	4, 0x90
	.type	_xm_powf,@function
_xm_powf:                               # @_xm_powf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	pow
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end30:
	.size	_xm_powf, .Lfunc_end30-_xm_powf
                                        # -- End function
	.globl	_xm_pow                         # -- Begin function _xm_pow
	.p2align	4, 0x90
	.type	_xm_pow,@function
_xm_pow:                                # @_xm_pow
# %bb.0:
	jmp	pow                             # TAILCALL
.Lfunc_end31:
	.size	_xm_pow, .Lfunc_end31-_xm_pow
                                        # -- End function
	.globl	_xm_asinf                       # -- Begin function _xm_asinf
	.p2align	4, 0x90
	.type	_xm_asinf,@function
_xm_asinf:                              # @_xm_asinf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_asin
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end32:
	.size	_xm_asinf, .Lfunc_end32-_xm_asinf
                                        # -- End function
	.globl	_xm_asin                        # -- Begin function _xm_asin
	.p2align	4, 0x90
	.type	_xm_asin,@function
_xm_asin:                               # @_xm_asin
# %bb.0:
	jmp	m_asin                          # TAILCALL
.Lfunc_end33:
	.size	_xm_asin, .Lfunc_end33-_xm_asin
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_asin
.LCPI34_0:
	.quad	0xbff0000000000000              # double -1
.LCPI34_1:
	.quad	0x7ff8000000000000              # double NaN
.LCPI34_2:
	.quad	0x3ff0000000000000              # double 1
.LCPI34_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI34_5:
	.quad	0x3f023de10dfdf709              # double 3.4793310759602117E-5
.LCPI34_6:
	.quad	0x3f49efe07501b288              # double 7.9153499428981453E-4
.LCPI34_7:
	.quad	0xbfa48228b5688f3b              # double -0.040055534500679411
.LCPI34_8:
	.quad	0x3fc9c1550e884455              # double 0.20121253213486293
.LCPI34_9:
	.quad	0xbfd4d61203eb6f7d              # double -0.32556581862240092
.LCPI34_10:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI34_11:
	.quad	0x3fb3b8c5b12e9282              # double 0.077038150555901935
.LCPI34_12:
	.quad	0xbfe6066c1b8d0159              # double -0.68828397160545329
.LCPI34_13:
	.quad	0x40002ae59c598ac8              # double 2.0209457602335057
.LCPI34_14:
	.quad	0xc0033a271c8a2d4b              # double -2.4033949117344142
.LCPI34_15:
	.quad	0x3fef333333333333              # double 0.97499999999999997
.LCPI34_16:
	.quad	0xbc91a62633145c07              # double -6.123233995736766E-17
.LCPI34_17:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
.LCPI34_18:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI34_19:
	.quad	0x3fe921fb54442d18              # double 0.78539816339744828
.LCPI34_20:
	.quad	0x8000000000000000              # double -0
.LCPI34_21:
	.quad	0x3e112e0be826d695              # double 1.0000000000000001E-9
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI34_3:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.text
	.p2align	4, 0x90
	.type	m_asin,@function
m_asin:                                 # @m_asin
# %bb.0:
	movsd	xmm1, qword ptr [rip + .LCPI34_0] # xmm1 = [-1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI34_1] # xmm1 = [NaN,0.0E+0]
	ja	.LBB34_11
# %bb.1:
	ucomisd	xmm0, xmm0
	jp	.LBB34_11
# %bb.2:
	ucomisd	xmm0, qword ptr [rip + .LCPI34_2]
	ja	.LBB34_11
# %bb.3:
	movapd	xmm4, xmmword ptr [rip + .LCPI34_3] # xmm4 = [NaN,NaN]
	andpd	xmm4, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI34_4] # xmm1 = [5.0E-1,0.0E+0]
	ucomisd	xmm1, xmm4
	jbe	.LBB34_6
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI34_21] # xmm1 = [1.0000000000000001E-9,0.0E+0]
	ucomisd	xmm1, xmm4
	ja	.LBB34_10
# %bb.5:
	movapd	xmm2, xmm0
	mulsd	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI34_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_6]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_7]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_8]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_9]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_10]
	movsd	xmm3, qword ptr [rip + .LCPI34_11] # xmm3 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI34_12]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI34_13]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI34_14]
	mulsd	xmm1, xmm2
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI34_2]
	divsd	xmm1, xmm3
	mulsd	xmm1, xmm0
	addsd	xmm1, xmm0
	movapd	xmm0, xmm1
	ret
.LBB34_6:
	movsd	xmm5, qword ptr [rip + .LCPI34_2] # xmm5 = [1.0E+0,0.0E+0]
	movapd	xmm2, xmm5
	subsd	xmm2, xmm4
	mulsd	xmm2, qword ptr [rip + .LCPI34_4]
	movsd	xmm1, qword ptr [rip + .LCPI34_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_6]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_7]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_8]
	#APP

	sqrtsd	xmm3, xmm2

	#NO_APP
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_9]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI34_10]
	mulsd	xmm1, xmm2
	movsd	xmm6, qword ptr [rip + .LCPI34_11] # xmm6 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI34_12]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI34_13]
	mulsd	xmm6, xmm2
	addsd	xmm6, qword ptr [rip + .LCPI34_14]
	mulsd	xmm6, xmm2
	addsd	xmm6, xmm5
	divsd	xmm1, xmm6
	ucomisd	xmm4, qword ptr [rip + .LCPI34_15]
	jae	.LBB34_7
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
	movsd	xmm5, qword ptr [rip + .LCPI34_18] # xmm5 = [6.123233995736766E-17,0.0E+0]
	subsd	xmm5, xmm2
	mulsd	xmm3, xmm1
	subsd	xmm3, xmm5
	addsd	xmm4, xmm4
	movsd	xmm1, qword ptr [rip + .LCPI34_19] # xmm1 = [7.8539816339744828E-1,0.0E+0]
	movapd	xmm2, xmm1
	subsd	xmm2, xmm4
	subsd	xmm2, xmm3
	addsd	xmm2, xmm1
	jmp	.LBB34_9
.LBB34_7:
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm3
	addsd	xmm1, xmm1
	addsd	xmm1, qword ptr [rip + .LCPI34_16]
	movsd	xmm2, qword ptr [rip + .LCPI34_17] # xmm2 = [1.5707963267948966E+0,0.0E+0]
	subsd	xmm2, xmm1
.LBB34_9:
	andpd	xmm2, xmmword ptr [rip + .LCPI34_3]
	movsd	xmm1, qword ptr [rip + .LCPI34_20] # xmm1 = [-0.0E+0,0.0E+0]
	andpd	xmm0, xmm1
	orpd	xmm0, xmm2
.LBB34_10:
	movapd	xmm1, xmm0
.LBB34_11:
	movapd	xmm0, xmm1
	ret
.Lfunc_end34:
	.size	m_asin, .Lfunc_end34-m_asin
                                        # -- End function
	.globl	_xm_acosf                       # -- Begin function _xm_acosf
	.p2align	4, 0x90
	.type	_xm_acosf,@function
_xm_acosf:                              # @_xm_acosf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_acos
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end35:
	.size	_xm_acosf, .Lfunc_end35-_xm_acosf
                                        # -- End function
	.globl	_xm_acos                        # -- Begin function _xm_acos
	.p2align	4, 0x90
	.type	_xm_acos,@function
_xm_acos:                               # @_xm_acos
# %bb.0:
	jmp	m_acos                          # TAILCALL
.Lfunc_end36:
	.size	_xm_acos, .Lfunc_end36-_xm_acos
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_acos
.LCPI37_0:
	.quad	0xbff0000000000000              # double -1
.LCPI37_1:
	.quad	0x7ff8000000000000              # double NaN
.LCPI37_2:
	.quad	0x3ff0000000000000              # double 1
.LCPI37_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI37_5:
	.quad	0x3f023de10dfdf709              # double 3.4793310759602117E-5
.LCPI37_6:
	.quad	0x3f49efe07501b288              # double 7.9153499428981453E-4
.LCPI37_7:
	.quad	0xbfa48228b5688f3b              # double -0.040055534500679411
.LCPI37_8:
	.quad	0x3fc9c1550e884455              # double 0.20121253213486293
.LCPI37_9:
	.quad	0xbfd4d61203eb6f7d              # double -0.32556581862240092
.LCPI37_10:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI37_11:
	.quad	0x3fb3b8c5b12e9282              # double 0.077038150555901935
.LCPI37_12:
	.quad	0xbfe6066c1b8d0159              # double -0.68828397160545329
.LCPI37_13:
	.quad	0x40002ae59c598ac8              # double 2.0209457602335057
.LCPI37_14:
	.quad	0xc0033a271c8a2d4b              # double -2.4033949117344142
.LCPI37_15:
	.quad	0xbc91a62633145c07              # double -6.123233995736766E-17
.LCPI37_16:
	.quad	0x400921fb54442d18              # double 3.1415926535897931
.LCPI37_17:
	.quad	0x3c91a62633145c07              # double 6.123233995736766E-17
.LCPI37_18:
	.quad	0x3ff921fb54442d18              # double 1.5707963267948966
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI37_3:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.text
	.p2align	4, 0x90
	.type	m_acos,@function
m_acos:                                 # @m_acos
# %bb.0:
	movsd	xmm1, qword ptr [rip + .LCPI37_0] # xmm1 = [-1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI37_1] # xmm1 = [NaN,0.0E+0]
	ja	.LBB37_8
# %bb.1:
	ucomisd	xmm0, xmm0
	jp	.LBB37_8
# %bb.2:
	ucomisd	xmm0, qword ptr [rip + .LCPI37_2]
	ja	.LBB37_8
# %bb.3:
	movapd	xmm1, xmmword ptr [rip + .LCPI37_3] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI37_4] # xmm2 = [5.0E-1,0.0E+0]
	ucomisd	xmm2, xmm1
	jbe	.LBB37_5
# %bb.4:
	movapd	xmm1, xmm0
	mulsd	xmm1, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI37_5] # xmm2 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI37_6]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI37_7]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI37_8]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI37_9]
	mulsd	xmm2, xmm1
	addsd	xmm2, qword ptr [rip + .LCPI37_10]
	movsd	xmm3, qword ptr [rip + .LCPI37_11] # xmm3 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI37_12]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI37_13]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI37_14]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI37_2]
	mulsd	xmm2, xmm1
	divsd	xmm2, xmm3
	mulsd	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI37_17] # xmm1 = [6.123233995736766E-17,0.0E+0]
	subsd	xmm1, xmm2
	subsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI37_18]
	movapd	xmm0, xmm1
	ret
.LBB37_5:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB37_6
# %bb.9:
	movsd	xmm2, qword ptr [rip + .LCPI37_2] # xmm2 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	mulsd	xmm0, qword ptr [rip + .LCPI37_4]
	movsd	xmm1, qword ptr [rip + .LCPI37_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI37_6]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI37_7]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI37_8]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI37_9]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI37_10]
	movsd	xmm3, qword ptr [rip + .LCPI37_11] # xmm3 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm3, xmm0
	addsd	xmm3, qword ptr [rip + .LCPI37_12]
	mulsd	xmm3, xmm0
	addsd	xmm3, qword ptr [rip + .LCPI37_13]
	#APP

	sqrtsd	xmm4, xmm0

	#NO_APP
	mulsd	xmm3, xmm0
	addsd	xmm3, qword ptr [rip + .LCPI37_14]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm0
	addsd	xmm3, xmm2
	divsd	xmm1, xmm3
	mulsd	xmm1, xmm4
	addsd	xmm1, qword ptr [rip + .LCPI37_15]
	addsd	xmm1, xmm4
	addsd	xmm1, xmm1
	movsd	xmm0, qword ptr [rip + .LCPI37_16] # xmm0 = [3.1415926535897931E+0,0.0E+0]
	subsd	xmm0, xmm1
	ret
.LBB37_6:
	ucomisd	xmm0, qword ptr [rip + .LCPI37_2]
	jne	.LBB37_7
	jp	.LBB37_7
.LBB37_8:
	movapd	xmm0, xmm1
	ret
.LBB37_7:
	movsd	xmm2, qword ptr [rip + .LCPI37_2] # xmm2 = [1.0E+0,0.0E+0]
	movapd	xmm3, xmm2
	subsd	xmm3, xmm0
	mulsd	xmm3, qword ptr [rip + .LCPI37_4]
	#APP

	sqrtsd	xmm0, xmm3

	#NO_APP
	movq	rax, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI37_5] # xmm1 = [3.4793310759602117E-5,0.0E+0]
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI37_6]
	movabs	rcx, -4294967296
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI37_7]
	and	rcx, rax
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI37_8]
	movq	xmm4, rcx
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI37_9]
	movdqa	xmm5, xmm4
	mulsd	xmm1, xmm3
	addsd	xmm1, qword ptr [rip + .LCPI37_10]
	movsd	xmm6, qword ptr [rip + .LCPI37_11] # xmm6 = [7.7038150555901935E-2,0.0E+0]
	mulsd	xmm6, xmm3
	addsd	xmm6, qword ptr [rip + .LCPI37_12]
	mulsd	xmm5, xmm4
	mulsd	xmm6, xmm3
	addsd	xmm6, qword ptr [rip + .LCPI37_13]
	mulsd	xmm1, xmm3
	mulsd	xmm6, xmm3
	addsd	xmm6, qword ptr [rip + .LCPI37_14]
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
	movapd	xmm0, xmm1
	ret
.Lfunc_end37:
	.size	m_acos, .Lfunc_end37-m_acos
                                        # -- End function
	.globl	_xm_atan2f                      # -- Begin function _xm_atan2f
	.p2align	4, 0x90
	.type	_xm_atan2f,@function
_xm_atan2f:                             # @_xm_atan2f
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	m_atan2
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end38:
	.size	_xm_atan2f, .Lfunc_end38-_xm_atan2f
                                        # -- End function
	.globl	_xm_atan2                       # -- Begin function _xm_atan2
	.p2align	4, 0x90
	.type	_xm_atan2,@function
_xm_atan2:                              # @_xm_atan2
# %bb.0:
	jmp	m_atan2                         # TAILCALL
.Lfunc_end39:
	.size	_xm_atan2, .Lfunc_end39-_xm_atan2
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_atan2
.LCPI40_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI40_1:
	.quad	0xbff0000000000000              # double -1
.LCPI40_3:
	.quad	0x03b8f2b061aea072              # double 1.0000000000000001E-290
.LCPI40_4:
	.quad	0x7e37e43c8800759c              # double 1.0000000000000001E+300
.LCPI40_5:
	.quad	0x01a56e1fc2f8f359              # double 1.0E-300
.LCPI40_6:
	.quad	0x41a0000002000000              # double 134217729
.LCPI40_7:
	.quad	0x3ff0000000000000              # double 1
.LCPI40_8:
	.quad	0x400921fb54442d18              # double 3.1415926535897931
.LCPI40_9:
	.quad	0x3ca1a62633145c07              # double 1.2246467991473532E-16
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI40_2:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.text
	.p2align	4, 0x90
	.type	m_atan2,@function
m_atan2:                                # @m_atan2
# %bb.0:
	push	rbx
	sub	rsp, 64
	ucomisd	xmm1, xmm0
	jp	.LBB40_1
# %bb.2:
	xorpd	xmm2, xmm2
	ucomisd	xmm0, xmm2
	jne	.LBB40_7
	jp	.LBB40_7
# %bb.3:
	ucomisd	xmm2, xmm1
	ja	.LBB40_6
# %bb.4:
	ucomisd	xmm1, xmm2
	jne	.LBB40_24
	jp	.LBB40_24
# %bb.5:
	movsd	xmm3, qword ptr [rip + .LCPI40_7] # xmm3 = [1.0E+0,0.0E+0]
	divsd	xmm3, xmm1
	ucomisd	xmm2, xmm3
	jbe	.LBB40_24
.LBB40_6:
	movq	xmm1, qword ptr [rip + .LCPI40_8] # xmm1 = [3.1415926535897931E+0,0.0E+0]
	por	xmm0, xmm1
	jmp	.LBB40_24
.LBB40_7:
	movabs	rbx, -9223372036854775808
	ucomisd	xmm1, xmm2
	jne	.LBB40_9
	jp	.LBB40_9
# %bb.8:
	movq	rax, xmm0
	and	rax, rbx
	movabs	rcx, 4609753056924675352
	or	rcx, rax
	movq	xmm0, rcx
.LBB40_24:
	add	rsp, 64
	pop	rbx
	ret
.LBB40_9:
	movq	rdx, xmm1
	movabs	rax, 9223372036854775807
	and	rdx, rax
	movabs	rcx, 9218868437227405312
	cmp	rdx, rcx
	jne	.LBB40_12
# %bb.10:
	movq	rdx, xmm0
	mov	rsi, rdx
	and	rsi, rax
	cmp	rsi, rcx
	je	.LBB40_11
# %bb.14:
	and	rdx, rbx
	xorpd	xmm0, xmm0
	ucomisd	xmm1, xmm0
	jbe	.LBB40_16
# %bb.15:
	movq	xmm0, rdx
	jmp	.LBB40_24
.LBB40_11:
	movsd	xmm2, qword ptr [rip + .LCPI40_1] # xmm2 = [-1.0E+0,0.0E+0]
	andpd	xmm1, xmm2
	andpd	xmm0, xmm2
.LBB40_12:
	movq	rdx, xmm0
	and	rax, rdx
	cmp	rax, rcx
	je	.LBB40_13
# %bb.17:
	movapd	xmm7, xmmword ptr [rip + .LCPI40_2] # xmm7 = [NaN,NaN]
	movaps	xmmword ptr [rsp + 48], xmm0    # 16-byte Spill
	movapd	xmm8, xmm0
	andpd	xmm8, xmm7
	movapd	xmmword ptr [rsp + 32], xmm1    # 16-byte Spill
	andpd	xmm7, xmm1
	movapd	xmm0, xmm8
	divsd	xmm0, xmm7
	ucomisd	xmm7, qword ptr [rip + .LCPI40_3]
	jbe	.LBB40_22
# %bb.18:
	movsd	xmm1, qword ptr [rip + .LCPI40_4] # xmm1 = [1.0000000000000001E+300,0.0E+0]
	ucomisd	xmm1, xmm7
	jbe	.LBB40_22
# %bb.19:
	ucomisd	xmm0, qword ptr [rip + .LCPI40_5]
	jbe	.LBB40_22
# %bb.20:
	ucomisd	xmm1, xmm0
	jbe	.LBB40_22
# %bb.21:
	movapd	xmm1, xmm7
	mulsd	xmm1, xmm0
	movsd	xmm2, qword ptr [rip + .LCPI40_6] # xmm2 = [1.34217729E+8,0.0E+0]
	movapd	xmm3, xmm0
	mulsd	xmm3, xmm2
	movapd	xmm4, xmm3
	subsd	xmm4, xmm0
	subsd	xmm3, xmm4
	movapd	xmm4, xmm0
	movapd	xmmword ptr [rsp], xmm0         # 16-byte Spill
	subsd	xmm4, xmm3
	mulsd	xmm2, xmm7
	movapd	xmm5, xmm2
	subsd	xmm5, xmm7
	subsd	xmm2, xmm5
	movapd	xmm5, xmm7
	subsd	xmm5, xmm2
	movapd	xmm6, xmm3
	mulsd	xmm6, xmm2
	subsd	xmm6, xmm1
	mulsd	xmm3, xmm5
	addsd	xmm3, xmm6
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm3
	mulsd	xmm5, xmm4
	addsd	xmm5, xmm2
	subsd	xmm8, xmm1
	subsd	xmm8, xmm5
	divsd	xmm8, xmm7
	movapd	xmmword ptr [rsp + 16], xmm8    # 16-byte Spill
	call	atan
	movapd	xmm3, xmmword ptr [rsp + 16]    # 16-byte Reload
	movapd	xmm1, xmmword ptr [rsp]         # 16-byte Reload
	mulsd	xmm1, xmm1
	addsd	xmm1, qword ptr [rip + .LCPI40_7]
	divsd	xmm3, xmm1
	addsd	xmm3, xmm0
	jmp	.LBB40_23
.LBB40_13:
	and	rdx, rbx
	movabs	rax, 4609753056924675352
	or	rax, rdx
	movq	xmm0, rax
	jmp	.LBB40_24
.LBB40_22:
	call	atan
	movapd	xmm3, xmm0
.LBB40_23:
	movsd	xmm0, qword ptr [rip + .LCPI40_8] # xmm0 = [3.1415926535897931E+0,0.0E+0]
	subsd	xmm0, xmm3
	addsd	xmm0, qword ptr [rip + .LCPI40_9]
	xorpd	xmm1, xmm1
	movapd	xmm2, xmmword ptr [rsp + 32]    # 16-byte Reload
	cmpltsd	xmm2, xmm1
	andpd	xmm0, xmm2
	andnpd	xmm2, xmm3
	orpd	xmm2, xmm0
	andpd	xmm2, xmmword ptr [rip + .LCPI40_2]
	movq	xmm1, rbx
	movdqa	xmm0, xmmword ptr [rsp + 48]    # 16-byte Reload
	pand	xmm0, xmm1
	por	xmm0, xmm2
	jmp	.LBB40_24
.LBB40_16:
	movabs	rax, 4614256656552045848
	or	rdx, rax
	movq	xmm0, rdx
	jmp	.LBB40_24
.LBB40_1:
	movq	xmm0, qword ptr [rip + .LCPI40_0] # xmm0 = [NaN,0.0E+0]
	jmp	.LBB40_24
.Lfunc_end40:
	.size	m_atan2, .Lfunc_end40-m_atan2
                                        # -- End function
	.globl	_xm_sinhf                       # -- Begin function _xm_sinhf
	.p2align	4, 0x90
	.type	_xm_sinhf,@function
_xm_sinhf:                              # @_xm_sinhf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_sinh
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end41:
	.size	_xm_sinhf, .Lfunc_end41-_xm_sinhf
                                        # -- End function
	.globl	_xm_sinh                        # -- Begin function _xm_sinh
	.p2align	4, 0x90
	.type	_xm_sinh,@function
_xm_sinh:                               # @_xm_sinh
# %bb.0:
	jmp	m_sinh                          # TAILCALL
.Lfunc_end42:
	.size	_xm_sinh, .Lfunc_end42-_xm_sinh
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function m_sinh
.LCPI43_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI43_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI43_2:
	.quad	0x4036000000000000              # double 22
.LCPI43_3:
	.quad	0x4086280000000000              # double 709
.LCPI43_4:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI43_5:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI43_6:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI43_7:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI43_8:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI43_9:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI43_10:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI43_11:
	.quad	0xbff0000000000000              # double -1
.LCPI43_12:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI43_13:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI43_14:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI43_15:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI43_16:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI43_17:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI43_18:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI43_19:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI43_20:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI43_21:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI43_22:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI43_23:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI43_24:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI43_25:
	.quad	0x3bd71b8ef6dcf572              # double 1.9572941063391263E-20
.LCPI43_26:
	.quad	0x3c62f49b46814157              # double 8.2206352466243295E-18
.LCPI43_27:
	.quad	0x3ce952c77030ad4a              # double 2.8114572543455206E-15
.LCPI43_28:
	.quad	0x3d6ae7f3e733b81f              # double 7.6471637318198164E-13
.LCPI43_29:
	.quad	0x8000000000000000              # double -0
	.text
	.p2align	4, 0x90
	.type	m_sinh,@function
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
	jne	.LBB43_30
# %bb.1:
	movdqa	xmm2, xmmword ptr [rip + .LCPI43_0] # xmm2 = [NaN,NaN]
	pand	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI43_1] # xmm1 = [1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB43_3
# %bb.2:
	movdqa	xmm1, xmm0
	mulsd	xmm1, xmm0
	movsd	xmm3, qword ptr [rip + .LCPI43_25] # xmm3 = [1.9572941063391263E-20,0.0E+0]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_26]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_27]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_28]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_14]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_16]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_18]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_20]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_22]
	mulsd	xmm3, xmm1
	addsd	xmm3, qword ptr [rip + .LCPI43_24]
	mulsd	xmm1, xmm2
	mulsd	xmm1, xmm3
	addsd	xmm1, xmm2
	jmp	.LBB43_29
.LBB43_3:
	movsd	xmm3, qword ptr [rip + .LCPI43_2] # xmm3 = [2.2E+1,0.0E+0]
	ucomisd	xmm3, xmm2
	jbe	.LBB43_12
# %bb.4:
	ucomisd	xmm2, qword ptr [rip + .LCPI43_6]
	jbe	.LBB43_6
# %bb.5:
	movsd	xmm2, qword ptr [rip + .LCPI43_5] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB43_11
.LBB43_12:
	movsd	xmm3, qword ptr [rip + .LCPI43_3] # xmm3 = [7.09E+2,0.0E+0]
	ucomisd	xmm3, xmm2
	jbe	.LBB43_20
# %bb.13:
	ucomisd	xmm2, qword ptr [rip + .LCPI43_6]
	jbe	.LBB43_15
# %bb.14:
	movsd	xmm1, qword ptr [rip + .LCPI43_5] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB43_29
.LBB43_6:
	movsd	xmm3, qword ptr [rip + .LCPI43_8] # xmm3 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI43_4]
	movsd	xmm4, qword ptr [rip + .LCPI43_9] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm3
	jae	.LBB43_10
# %bb.7:
	ucomisd	xmm3, xmm3
	jp	.LBB43_10
# %bb.8:
	ucomisd	xmm3, qword ptr [rip + .LCPI43_10]
	jae	.LBB43_10
# %bb.9:
	cvttsd2si	rax, xmm3
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI43_11] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm3, xmm4
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm4
	orpd	xmm3, xmm5
.LBB43_10:
	movsd	xmm5, qword ptr [rip + .LCPI43_12] # xmm5 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm5, xmm3
	addsd	xmm5, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI43_13] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm4, xmm5
	movsd	xmm2, qword ptr [rip + .LCPI43_14] # xmm2 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_15]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_16]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_17]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_18]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_19]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_20]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_21]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_22]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_23]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_24]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_4]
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
.LBB43_11:
	movsd	xmm1, qword ptr [rip + .LCPI43_11] # xmm1 = [-1.0E+0,0.0E+0]
	divsd	xmm1, xmm2
	addsd	xmm1, xmm2
	mulsd	xmm1, qword ptr [rip + .LCPI43_4]
	jmp	.LBB43_29
.LBB43_20:
	movsd	xmm3, qword ptr [rip + .LCPI43_4] # xmm3 = [5.0E-1,0.0E+0]
	mulsd	xmm3, xmm2
	ucomisd	xmm3, qword ptr [rip + .LCPI43_6]
	jbe	.LBB43_22
# %bb.21:
	movsd	xmm2, qword ptr [rip + .LCPI43_5] # xmm2 = [+Inf,0.0E+0]
	jmp	.LBB43_28
.LBB43_15:
	movsd	xmm3, qword ptr [rip + .LCPI43_8] # xmm3 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI43_4]
	movsd	xmm4, qword ptr [rip + .LCPI43_9] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm3
	jae	.LBB43_19
# %bb.16:
	ucomisd	xmm3, xmm3
	jp	.LBB43_19
# %bb.17:
	ucomisd	xmm3, qword ptr [rip + .LCPI43_10]
	jae	.LBB43_19
# %bb.18:
	cvttsd2si	rax, xmm3
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI43_11] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm3, xmm4
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm4
	orpd	xmm3, xmm5
.LBB43_19:
	movsd	xmm5, qword ptr [rip + .LCPI43_12] # xmm5 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm5, xmm3
	addsd	xmm5, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI43_13] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm4, xmm5
	movsd	xmm2, qword ptr [rip + .LCPI43_14] # xmm2 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_15]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_16]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_17]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_18]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_19]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_20]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_21]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_22]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_23]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI43_24]
	mulsd	xmm2, xmm4
	movsd	xmm5, qword ptr [rip + .LCPI43_4] # xmm5 = [5.0E-1,0.0E+0]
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
	jmp	.LBB43_29
.LBB43_22:
	xorpd	xmm2, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI43_7] # xmm4 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm4, xmm3
	ja	.LBB43_28
# %bb.23:
	movsd	xmm2, qword ptr [rip + .LCPI43_8] # xmm2 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm2, xmm3
	addsd	xmm2, qword ptr [rip + .LCPI43_4]
	movsd	xmm4, qword ptr [rip + .LCPI43_9] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm2
	jae	.LBB43_27
# %bb.24:
	ucomisd	xmm2, xmm2
	jp	.LBB43_27
# %bb.25:
	ucomisd	xmm2, qword ptr [rip + .LCPI43_10]
	jae	.LBB43_27
# %bb.26:
	cvttsd2si	rax, xmm2
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI43_11] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm2, xmm4
	andpd	xmm5, xmm2
	andnpd	xmm2, xmm4
	orpd	xmm2, xmm5
.LBB43_27:
	movsd	xmm4, qword ptr [rip + .LCPI43_12] # xmm4 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm3, xmm4
	movsd	xmm4, qword ptr [rip + .LCPI43_13] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm2
	addsd	xmm4, xmm3
	movsd	xmm3, qword ptr [rip + .LCPI43_14] # xmm3 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_15]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_16]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_17]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_18]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_19]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_20]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_21]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_22]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_23]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_24]
	mulsd	xmm3, xmm4
	addsd	xmm3, qword ptr [rip + .LCPI43_4]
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
.LBB43_28:
	movsd	xmm1, qword ptr [rip + .LCPI43_4] # xmm1 = [5.0E-1,0.0E+0]
	mulsd	xmm1, xmm2
	mulsd	xmm1, xmm2
.LBB43_29:
	andpd	xmm1, xmmword ptr [rip + .LCPI43_0]
	movsd	xmm2, qword ptr [rip + .LCPI43_29] # xmm2 = [-0.0E+0,0.0E+0]
	andpd	xmm0, xmm2
	orpd	xmm0, xmm1
.LBB43_30:
	ret
.Lfunc_end43:
	.size	m_sinh, .Lfunc_end43-m_sinh
                                        # -- End function
	.globl	_xm_coshf                       # -- Begin function _xm_coshf
	.p2align	4, 0x90
	.type	_xm_coshf,@function
_xm_coshf:                              # @_xm_coshf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_cosh
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end44:
	.size	_xm_coshf, .Lfunc_end44-_xm_coshf
                                        # -- End function
	.globl	_xm_cosh                        # -- Begin function _xm_cosh
	.p2align	4, 0x90
	.type	_xm_cosh,@function
_xm_cosh:                               # @_xm_cosh
# %bb.0:
	jmp	m_cosh                          # TAILCALL
.Lfunc_end45:
	.size	_xm_cosh, .Lfunc_end45-_xm_cosh
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function m_cosh
.LCPI46_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI46_1:
	.quad	0x4036000000000000              # double 22
.LCPI46_2:
	.quad	0x4086280000000000              # double 709
.LCPI46_3:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI46_4:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI46_5:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI46_6:
	.quad	0xc0874910d52d3052              # double -745.13321910194122
.LCPI46_7:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI46_8:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI46_9:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI46_10:
	.quad	0xbff0000000000000              # double -1
.LCPI46_11:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI46_12:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI46_13:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI46_14:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI46_15:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI46_16:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI46_17:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI46_18:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI46_19:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI46_20:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI46_21:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI46_22:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI46_23:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI46_24:
	.quad	0x3ff0000000000000              # double 1
	.text
	.p2align	4, 0x90
	.type	m_cosh,@function
m_cosh:                                 # @m_cosh
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB46_28
# %bb.1:
	movq	rax, xmm0
	andpd	xmm0, xmmword ptr [rip + .LCPI46_0]
	movabs	rcx, 9223372036854775807
	and	rcx, rax
	movabs	rax, 9218868437227405312
	cmp	rcx, rax
	je	.LBB46_28
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI46_1] # xmm1 = [2.2E+1,0.0E+0]
	ucomisd	xmm1, xmm0
	jbe	.LBB46_11
# %bb.3:
	ucomisd	xmm0, qword ptr [rip + .LCPI46_5]
	jbe	.LBB46_5
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI46_4] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB46_10
.LBB46_11:
	movsd	xmm1, qword ptr [rip + .LCPI46_2] # xmm1 = [7.09E+2,0.0E+0]
	ucomisd	xmm1, xmm0
	jbe	.LBB46_19
# %bb.12:
	ucomisd	xmm0, qword ptr [rip + .LCPI46_5]
	jbe	.LBB46_14
# %bb.13:
	movsd	xmm0, qword ptr [rip + .LCPI46_4] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB46_5:
	movsd	xmm1, qword ptr [rip + .LCPI46_7] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI46_3]
	movsd	xmm2, qword ptr [rip + .LCPI46_8] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB46_9
# %bb.6:
	ucomisd	xmm1, xmm1
	jp	.LBB46_9
# %bb.7:
	ucomisd	xmm1, qword ptr [rip + .LCPI46_9]
	jae	.LBB46_9
# %bb.8:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI46_10] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB46_9:
	movsd	xmm2, qword ptr [rip + .LCPI46_11] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI46_12] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI46_13] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_21]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_22]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_23]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_3]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI46_24] # xmm3 = [1.0E+0,0.0E+0]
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
.LBB46_10:
	movsd	xmm0, qword ptr [rip + .LCPI46_24] # xmm0 = [1.0E+0,0.0E+0]
	divsd	xmm0, xmm1
	addsd	xmm0, xmm1
	mulsd	xmm0, qword ptr [rip + .LCPI46_3]
	ret
.LBB46_19:
	mulsd	xmm0, qword ptr [rip + .LCPI46_3]
	ucomisd	xmm0, qword ptr [rip + .LCPI46_5]
	jbe	.LBB46_21
# %bb.20:
	movsd	xmm1, qword ptr [rip + .LCPI46_4] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB46_27
.LBB46_14:
	movsd	xmm1, qword ptr [rip + .LCPI46_7] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI46_3]
	movsd	xmm2, qword ptr [rip + .LCPI46_8] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB46_18
# %bb.15:
	ucomisd	xmm1, xmm1
	jp	.LBB46_18
# %bb.16:
	ucomisd	xmm1, qword ptr [rip + .LCPI46_9]
	jae	.LBB46_18
# %bb.17:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI46_10] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB46_18:
	movsd	xmm2, qword ptr [rip + .LCPI46_11] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI46_12] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI46_13] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_21]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_22]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_23]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI46_3] # xmm3 = [5.0E-1,0.0E+0]
	addsd	xmm0, xmm3
	mulsd	xmm0, xmm2
	movsd	xmm4, qword ptr [rip + .LCPI46_24] # xmm4 = [1.0E+0,0.0E+0]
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
.LBB46_21:
	xorpd	xmm1, xmm1
	movsd	xmm2, qword ptr [rip + .LCPI46_6] # xmm2 = [-7.4513321910194122E+2,0.0E+0]
	ucomisd	xmm2, xmm0
	ja	.LBB46_27
# %bb.22:
	movsd	xmm1, qword ptr [rip + .LCPI46_7] # xmm1 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm1, xmm0
	addsd	xmm1, qword ptr [rip + .LCPI46_3]
	movsd	xmm2, qword ptr [rip + .LCPI46_8] # xmm2 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm2, xmm1
	jae	.LBB46_26
# %bb.23:
	ucomisd	xmm1, xmm1
	jp	.LBB46_26
# %bb.24:
	ucomisd	xmm1, qword ptr [rip + .LCPI46_9]
	jae	.LBB46_26
# %bb.25:
	cvttsd2si	rax, xmm1
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	movsd	xmm3, qword ptr [rip + .LCPI46_10] # xmm3 = [-1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
.LBB46_26:
	movsd	xmm2, qword ptr [rip + .LCPI46_11] # xmm2 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm0, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI46_12] # xmm2 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm2, xmm1
	addsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI46_13] # xmm0 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_14]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_15]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_16]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_17]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_18]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_19]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_20]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_21]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_22]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_23]
	mulsd	xmm0, xmm2
	addsd	xmm0, qword ptr [rip + .LCPI46_3]
	mulsd	xmm0, xmm2
	movsd	xmm3, qword ptr [rip + .LCPI46_24] # xmm3 = [1.0E+0,0.0E+0]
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
.LBB46_27:
	movsd	xmm0, qword ptr [rip + .LCPI46_3] # xmm0 = [5.0E-1,0.0E+0]
	mulsd	xmm0, xmm1
	mulsd	xmm0, xmm1
.LBB46_28:
	ret
.Lfunc_end46:
	.size	m_cosh, .Lfunc_end46-m_cosh
                                        # -- End function
	.globl	_xm_tanhf                       # -- Begin function _xm_tanhf
	.p2align	4, 0x90
	.type	_xm_tanhf,@function
_xm_tanhf:                              # @_xm_tanhf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_tanh
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end47:
	.size	_xm_tanhf, .Lfunc_end47-_xm_tanhf
                                        # -- End function
	.globl	_xm_tanh                        # -- Begin function _xm_tanh
	.p2align	4, 0x90
	.type	_xm_tanh,@function
_xm_tanh:                               # @_xm_tanh
# %bb.0:
	jmp	m_tanh                          # TAILCALL
.Lfunc_end48:
	.size	_xm_tanh, .Lfunc_end48-_xm_tanh
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function m_tanh
.LCPI49_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI49_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI49_2:
	.quad	0x4036000000000000              # double 22
.LCPI49_3:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI49_4:
	.quad	0x40862e42fefa39ef              # double 709.78271289338397
.LCPI49_5:
	.quad	0x3ff71547652b82fe              # double 1.4426950408889634
.LCPI49_6:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI49_7:
	.quad	0xc330000000000000              # double -4503599627370496
.LCPI49_8:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI49_9:
	.quad	0xbff0000000000000              # double -1
.LCPI49_10:
	.quad	0xbfe62e42fee00000              # double -0.69314718036912382
.LCPI49_11:
	.quad	0xbdea39ef35793c76              # double -1.9082149292705877E-10
.LCPI49_12:
	.quad	0x3de6124613a86d09              # double 1.6059043836821613E-10
.LCPI49_13:
	.quad	0x3e21eed8eff8d898              # double 2.08767569878681E-9
.LCPI49_14:
	.quad	0x3e5ae64567f544e4              # double 2.505210838544172E-8
.LCPI49_15:
	.quad	0x3e927e4fb7789f5c              # double 2.7557319223985888E-7
.LCPI49_16:
	.quad	0x3ec71de3a556c734              # double 2.7557319223985893E-6
.LCPI49_17:
	.quad	0x3efa01a01a01a01a              # double 2.4801587301587302E-5
.LCPI49_18:
	.quad	0x3f2a01a01a01a01a              # double 1.9841269841269841E-4
.LCPI49_19:
	.quad	0x3f56c16c16c16c17              # double 0.0013888888888888889
.LCPI49_20:
	.quad	0x3f81111111111111              # double 0.0083333333333333332
.LCPI49_21:
	.quad	0x3fa5555555555555              # double 0.041666666666666664
.LCPI49_22:
	.quad	0x3fc5555555555555              # double 0.16666666666666666
.LCPI49_23:
	.quad	0x3b90ce396db7f853              # double 8.8967913924505741E-22
.LCPI49_24:
	.quad	0x3bd71b8ef6dcf572              # double 1.9572941063391263E-20
.LCPI49_25:
	.quad	0x3c1e542ba4020225              # double 4.1103176233121648E-19
.LCPI49_26:
	.quad	0x3c62f49b46814157              # double 8.2206352466243295E-18
.LCPI49_27:
	.quad	0x3ca6827863b97d97              # double 1.5619206968586225E-16
.LCPI49_28:
	.quad	0x3ce952c77030ad4a              # double 2.8114572543455206E-15
.LCPI49_29:
	.quad	0x3d2ae7f3e733b81f              # double 4.7794773323873853E-14
.LCPI49_30:
	.quad	0x3d6ae7f3e733b81f              # double 7.6471637318198164E-13
.LCPI49_31:
	.quad	0x3da93974a8c07c9d              # double 1.1470745597729725E-11
.LCPI49_32:
	.quad	0x4000000000000000              # double 2
.LCPI49_33:
	.quad	0x41a0000002000000              # double 134217729
.LCPI49_34:
	.quad	0x8000000000000000              # double -0
	.text
	.p2align	4, 0x90
	.type	m_tanh,@function
m_tanh:                                 # @m_tanh
# %bb.0:
	xorpd	xmm1, xmm1
	ucomisd	xmm0, xmm1
	je	.LBB49_14
# %bb.1:
	movapd	xmm2, xmmword ptr [rip + .LCPI49_0] # xmm2 = [NaN,NaN]
	andpd	xmm2, xmm0
	ucomisd	xmm2, qword ptr [rip + .LCPI49_2]
	jbe	.LBB49_3
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI49_1] # xmm1 = [1.0E+0,0.0E+0]
	jmp	.LBB49_13
.LBB49_3:
	addsd	xmm2, xmm2
	movsd	xmm1, qword ptr [rip + .LCPI49_1] # xmm1 = [1.0E+0,0.0E+0]
	ucomisd	xmm1, xmm2
	jbe	.LBB49_5
# %bb.4:
	movsd	xmm1, qword ptr [rip + .LCPI49_23] # xmm1 = [8.8967913924505741E-22,0.0E+0]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_24]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_25]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_26]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_27]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_28]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_29]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_30]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_31]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_12]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_13]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_14]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_15]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_16]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_17]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_18]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_19]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_20]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_21]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_22]
	mulsd	xmm1, xmm2
	addsd	xmm1, qword ptr [rip + .LCPI49_6]
	mulsd	xmm1, xmm2
	mulsd	xmm1, xmm2
	addsd	xmm1, xmm2
	jmp	.LBB49_12
.LBB49_5:
	ucomisd	xmm2, qword ptr [rip + .LCPI49_4]
	jbe	.LBB49_7
# %bb.6:
	movsd	xmm1, qword ptr [rip + .LCPI49_3] # xmm1 = [+Inf,0.0E+0]
	jmp	.LBB49_12
.LBB49_7:
	movsd	xmm3, qword ptr [rip + .LCPI49_5] # xmm3 = [1.4426950408889634E+0,0.0E+0]
	mulsd	xmm3, xmm2
	addsd	xmm3, qword ptr [rip + .LCPI49_6]
	movsd	xmm4, qword ptr [rip + .LCPI49_7] # xmm4 = [-4.503599627370496E+15,0.0E+0]
	ucomisd	xmm4, xmm3
	jae	.LBB49_11
# %bb.8:
	ucomisd	xmm3, xmm3
	jp	.LBB49_11
# %bb.9:
	ucomisd	xmm3, qword ptr [rip + .LCPI49_8]
	jae	.LBB49_11
# %bb.10:
	cvttsd2si	rax, xmm3
	xorps	xmm4, xmm4
	cvtsi2sd	xmm4, rax
	movsd	xmm5, qword ptr [rip + .LCPI49_9] # xmm5 = [-1.0E+0,0.0E+0]
	addsd	xmm5, xmm4
	cmpltsd	xmm3, xmm4
	andpd	xmm5, xmm3
	andnpd	xmm3, xmm4
	orpd	xmm3, xmm5
.LBB49_11:
	movsd	xmm4, qword ptr [rip + .LCPI49_10] # xmm4 = [-6.9314718036912382E-1,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm2, xmm4
	movsd	xmm4, qword ptr [rip + .LCPI49_11] # xmm4 = [-1.9082149292705877E-10,0.0E+0]
	mulsd	xmm4, xmm3
	addsd	xmm4, xmm2
	movsd	xmm2, qword ptr [rip + .LCPI49_12] # xmm2 = [1.6059043836821613E-10,0.0E+0]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_13]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_14]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_15]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_16]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_17]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_18]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_19]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_20]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_21]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_22]
	mulsd	xmm2, xmm4
	addsd	xmm2, qword ptr [rip + .LCPI49_6]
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
	addsd	xmm1, qword ptr [rip + .LCPI49_9]
.LBB49_12:
	movsd	xmm3, qword ptr [rip + .LCPI49_32] # xmm3 = [2.0E+0,0.0E+0]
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
	movsd	xmm6, qword ptr [rip + .LCPI49_33] # xmm6 = [1.34217729E+8,0.0E+0]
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
.LBB49_13:
	andpd	xmm1, xmmword ptr [rip + .LCPI49_0]
	movsd	xmm2, qword ptr [rip + .LCPI49_34] # xmm2 = [-0.0E+0,0.0E+0]
	andpd	xmm0, xmm2
	orpd	xmm0, xmm1
.LBB49_14:
	ret
.Lfunc_end49:
	.size	m_tanh, .Lfunc_end49-m_tanh
                                        # -- End function
	.globl	_xm_log10f                      # -- Begin function _xm_log10f
	.p2align	4, 0x90
	.type	_xm_log10f,@function
_xm_log10f:                             # @_xm_log10f
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_log10
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end50:
	.size	_xm_log10f, .Lfunc_end50-_xm_log10f
                                        # -- End function
	.globl	_xm_log10                       # -- Begin function _xm_log10
	.p2align	4, 0x90
	.type	_xm_log10,@function
_xm_log10:                              # @_xm_log10
# %bb.0:
	jmp	m_log10                         # TAILCALL
.Lfunc_end51:
	.size	_xm_log10, .Lfunc_end51-_xm_log10
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_log10
.LCPI52_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI52_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI52_2:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI52_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI52_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI52_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI52_6:
	.quad	0xbff0000000000000              # double -1
.LCPI52_7:
	.quad	0x4000000000000000              # double 2
.LCPI52_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI52_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI52_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI52_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI52_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI52_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI52_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI52_15:
	.quad	0xffffffff00000000              # double NaN
.LCPI52_16:
	.quad	0x3fd34413509f6000              # double 0.30102999566361177
.LCPI52_17:
	.quad	0x3fdbcb7b15200000              # double 0.43429448187816888
.LCPI52_18:
	.quad	0x3dbb9438ca9aadd5              # double 2.5082946711645275E-11
.LCPI52_19:
	.quad	0x3d59fef311f12b36              # double 3.6942390771589308E-13
	.text
	.p2align	4, 0x90
	.type	m_log10,@function
m_log10:                                # @m_log10
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB52_9
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB52_4
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI52_0] # xmm1 = [NaN,0.0E+0]
	jmp	.LBB52_3
.LBB52_4:
	ucomisd	xmm0, xmm1
	jne	.LBB52_6
	jp	.LBB52_6
# %bb.5:
	movsd	xmm1, qword ptr [rip + .LCPI52_1] # xmm1 = [-Inf,0.0E+0]
.LBB52_3:
	xor	eax, eax
	test	al, al
	je	.LBB52_8
.LBB52_10:
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	je	.LBB52_12
# %bb.11:
	add	rax, -1023
	jmp	.LBB52_13
.LBB52_12:
	mulsd	xmm0, qword ptr [rip + .LCPI52_3]
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	add	rax, -1077
.LBB52_13:
	movabs	rdx, 4503599627370495
	and	rdx, rcx
	movabs	rcx, 4607182418800017408
	or	rcx, rdx
	movq	xmm0, rcx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI52_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI52_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB52_15
# %bb.14:
	mulsd	xmm0, xmm1
.LBB52_15:
	add	eax, ecx
	addsd	xmm0, qword ptr [rip + .LCPI52_6]
	movsd	xmm2, qword ptr [rip + .LCPI52_7] # xmm2 = [2.0E+0,0.0E+0]
	addsd	xmm2, xmm0
	movapd	xmm3, xmm0
	divsd	xmm3, xmm2
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	movapd	xmm5, xmm4
	mulsd	xmm5, xmm4
	movsd	xmm6, qword ptr [rip + .LCPI52_8] # xmm6 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI52_9]
	mulsd	xmm1, xmm0
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI52_10]
	movsd	xmm2, qword ptr [rip + .LCPI52_11] # xmm2 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm2, xmm5
	addsd	xmm2, qword ptr [rip + .LCPI52_12]
	mulsd	xmm1, xmm0
	mulsd	xmm2, xmm5
	addsd	xmm2, qword ptr [rip + .LCPI52_13]
	mulsd	xmm6, xmm5
	mulsd	xmm2, xmm5
	addsd	xmm2, qword ptr [rip + .LCPI52_14]
	mulsd	xmm2, xmm4
	addsd	xmm2, xmm6
	movapd	xmm5, xmm0
	subsd	xmm5, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI52_15] # xmm4 = [NaN,0.0E+0]
	andpd	xmm4, xmm5
	subsd	xmm0, xmm4
	subsd	xmm0, xmm1
	addsd	xmm2, xmm1
	mulsd	xmm2, xmm3
	xorps	xmm3, xmm3
	cvtsi2sd	xmm3, eax
	addsd	xmm2, xmm0
	movsd	xmm1, qword ptr [rip + .LCPI52_16] # xmm1 = [3.0102999566361177E-1,0.0E+0]
	mulsd	xmm1, xmm3
	movsd	xmm0, qword ptr [rip + .LCPI52_17] # xmm0 = [4.3429448187816888E-1,0.0E+0]
	movapd	xmm5, xmm2
	addsd	xmm5, xmm4
	mulsd	xmm5, qword ptr [rip + .LCPI52_18]
	mulsd	xmm4, xmm0
	mulsd	xmm3, qword ptr [rip + .LCPI52_19]
	addsd	xmm3, xmm5
	mulsd	xmm2, xmm0
	addsd	xmm2, xmm3
	movapd	xmm0, xmm1
	addsd	xmm0, xmm4
	subsd	xmm1, xmm0
	addsd	xmm1, xmm4
	addsd	xmm1, xmm2
	addsd	xmm1, xmm0
	movapd	xmm0, xmm1
	ret
.LBB52_6:
	ucomisd	xmm0, qword ptr [rip + .LCPI52_2]
	jae	.LBB52_9
# %bb.7:
	mov	al, 1
                                        # implicit-def: $xmm1
	test	al, al
	jne	.LBB52_10
.LBB52_8:
	movapd	xmm0, xmm1
	ret
.LBB52_9:
	xor	eax, eax
	movapd	xmm1, xmm0
	test	al, al
	je	.LBB52_8
	jmp	.LBB52_10
.Lfunc_end52:
	.size	m_log10, .Lfunc_end52-m_log10
                                        # -- End function
	.globl	_xm_log2f                       # -- Begin function _xm_log2f
	.p2align	4, 0x90
	.type	_xm_log2f,@function
_xm_log2f:                              # @_xm_log2f
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	call	m_log2
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end53:
	.size	_xm_log2f, .Lfunc_end53-_xm_log2f
                                        # -- End function
	.globl	_xm_log2                        # -- Begin function _xm_log2
	.p2align	4, 0x90
	.type	_xm_log2,@function
_xm_log2:                               # @_xm_log2
# %bb.0:
	jmp	m_log2                          # TAILCALL
.Lfunc_end54:
	.size	_xm_log2, .Lfunc_end54-_xm_log2
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_log2
.LCPI55_0:
	.quad	0x7ff8000000000000              # double NaN
.LCPI55_1:
	.quad	0xfff0000000000000              # double -Inf
.LCPI55_2:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI55_3:
	.quad	0x4350000000000000              # double 18014398509481984
.LCPI55_4:
	.quad	0x3ff6a09e667f3bcd              # double 1.4142135623730951
.LCPI55_5:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI55_6:
	.quad	0xbff0000000000000              # double -1
.LCPI55_7:
	.quad	0x4000000000000000              # double 2
.LCPI55_8:
	.quad	0x3fc39a09d078c69f              # double 0.15313837699209373
.LCPI55_9:
	.quad	0x3fcc71c51d8e78af              # double 0.22222198432149784
.LCPI55_10:
	.quad	0x3fd999999997fa04              # double 0.39999999999409419
.LCPI55_11:
	.quad	0x3fc2f112df3e5244              # double 0.14798198605116586
.LCPI55_12:
	.quad	0x3fc7466496cb03de              # double 0.1818357216161805
.LCPI55_13:
	.quad	0x3fd2492494229359              # double 0.28571428743662391
.LCPI55_14:
	.quad	0x3fe5555555555593              # double 0.66666666666667351
.LCPI55_15:
	.quad	0xffffffff00000000              # double NaN
.LCPI55_16:
	.quad	0x3ff7154765200000              # double 1.4426950407214463
.LCPI55_17:
	.quad	0x3de705fc2eefa200              # double 1.6751713164886512E-10
	.text
	.p2align	4, 0x90
	.type	m_log2,@function
m_log2:                                 # @m_log2
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB55_9
# %bb.1:
	xorpd	xmm1, xmm1
	ucomisd	xmm1, xmm0
	jbe	.LBB55_4
# %bb.2:
	movsd	xmm1, qword ptr [rip + .LCPI55_0] # xmm1 = [NaN,0.0E+0]
	jmp	.LBB55_3
.LBB55_4:
	ucomisd	xmm0, xmm1
	jne	.LBB55_6
	jp	.LBB55_6
# %bb.5:
	movsd	xmm1, qword ptr [rip + .LCPI55_1] # xmm1 = [-Inf,0.0E+0]
.LBB55_3:
	xor	eax, eax
	test	al, al
	je	.LBB55_8
.LBB55_10:
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	je	.LBB55_12
# %bb.11:
	add	rax, -1023
	jmp	.LBB55_13
.LBB55_12:
	mulsd	xmm0, qword ptr [rip + .LCPI55_3]
	movq	rcx, xmm0
	mov	rax, rcx
	shr	rax, 52
	and	eax, 2047
	add	rax, -1077
.LBB55_13:
	movabs	rdx, 4503599627370495
	and	rdx, rcx
	movabs	rcx, 4607182418800017408
	or	rcx, rdx
	movq	xmm0, rcx
	xor	ecx, ecx
	ucomisd	xmm0, qword ptr [rip + .LCPI55_4]
	seta	cl
	movsd	xmm1, qword ptr [rip + .LCPI55_5] # xmm1 = [5.0E-1,0.0E+0]
	jbe	.LBB55_15
# %bb.14:
	mulsd	xmm0, xmm1
.LBB55_15:
	addsd	xmm0, qword ptr [rip + .LCPI55_6]
	movsd	xmm3, qword ptr [rip + .LCPI55_7] # xmm3 = [2.0E+0,0.0E+0]
	addsd	xmm3, xmm0
	movapd	xmm2, xmm0
	divsd	xmm2, xmm3
	movapd	xmm4, xmm2
	mulsd	xmm4, xmm2
	movapd	xmm5, xmm4
	mulsd	xmm5, xmm4
	movsd	xmm6, qword ptr [rip + .LCPI55_8] # xmm6 = [1.5313837699209373E-1,0.0E+0]
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI55_9]
	add	eax, ecx
	mulsd	xmm6, xmm5
	addsd	xmm6, qword ptr [rip + .LCPI55_10]
	movsd	xmm3, qword ptr [rip + .LCPI55_11] # xmm3 = [1.4798198605116586E-1,0.0E+0]
	mulsd	xmm3, xmm5
	addsd	xmm3, qword ptr [rip + .LCPI55_12]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm5
	addsd	xmm3, qword ptr [rip + .LCPI55_13]
	mulsd	xmm1, xmm0
	mulsd	xmm3, xmm5
	addsd	xmm3, qword ptr [rip + .LCPI55_14]
	mulsd	xmm6, xmm5
	mulsd	xmm3, xmm4
	addsd	xmm3, xmm6
	movapd	xmm4, xmm0
	subsd	xmm4, xmm1
	movsd	xmm5, qword ptr [rip + .LCPI55_15] # xmm5 = [NaN,0.0E+0]
	andpd	xmm5, xmm4
	subsd	xmm0, xmm5
	subsd	xmm0, xmm1
	addsd	xmm3, xmm1
	mulsd	xmm3, xmm2
	addsd	xmm3, xmm0
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, eax
	movsd	xmm0, qword ptr [rip + .LCPI55_16] # xmm0 = [1.4426950407214463E+0,0.0E+0]
	movapd	xmm2, xmm3
	addsd	xmm2, xmm5
	mulsd	xmm5, xmm0
	mulsd	xmm2, qword ptr [rip + .LCPI55_17]
	mulsd	xmm3, xmm0
	addsd	xmm2, xmm3
	movapd	xmm0, xmm5
	addsd	xmm0, xmm1
	subsd	xmm1, xmm0
	addsd	xmm1, xmm5
	addsd	xmm1, xmm2
	addsd	xmm1, xmm0
	movapd	xmm0, xmm1
	ret
.LBB55_6:
	ucomisd	xmm0, qword ptr [rip + .LCPI55_2]
	jae	.LBB55_9
# %bb.7:
	mov	al, 1
                                        # implicit-def: $xmm1
	test	al, al
	jne	.LBB55_10
.LBB55_8:
	movapd	xmm0, xmm1
	ret
.LBB55_9:
	xor	eax, eax
	movapd	xmm1, xmm0
	test	al, al
	je	.LBB55_8
	jmp	.LBB55_10
.Lfunc_end55:
	.size	m_log2, .Lfunc_end55-m_log2
                                        # -- End function
	.globl	_xm_hypotf                      # -- Begin function _xm_hypotf
	.p2align	4, 0x90
	.type	_xm_hypotf,@function
_xm_hypotf:                             # @_xm_hypotf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	m_hypot
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end56:
	.size	_xm_hypotf, .Lfunc_end56-_xm_hypotf
                                        # -- End function
	.globl	_xm_hypot                       # -- Begin function _xm_hypot
	.p2align	4, 0x90
	.type	_xm_hypot,@function
_xm_hypot:                              # @_xm_hypot
# %bb.0:
	jmp	m_hypot                         # TAILCALL
.Lfunc_end57:
	.size	_xm_hypot, .Lfunc_end57-_xm_hypot
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_hypot
.LCPI58_0:
	.quad	0x7ff0000000000000              # double +Inf
.LCPI58_1:
	.quad	0x7ff8000000000000              # double NaN
.LCPI58_3:
	.quad	0x3c90000000000000              # double 5.5511151231257827E-17
.LCPI58_4:
	.quad	0x5f30000000000000              # double 3.2733906078961419E+150
.LCPI58_5:
	.quad	0x3ff0000000000000              # double 1
.LCPI58_6:
	.quad	0x20b0000000000000              # double 3.0549363634996047E-151
.LCPI58_7:
	.quad	0x6570000000000000              # double 4.149515568880993E+180
.LCPI58_8:
	.quad	0x1a70000000000000              # double 2.4099198651028841E-181
.LCPI58_9:
	.quad	0x41a0000002000000              # double 134217729
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI58_2:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.text
	.p2align	4, 0x90
	.type	m_hypot,@function
m_hypot:                                # @m_hypot
# %bb.0:
	movq	rax, xmm1
	movq	rcx, xmm0
	movabs	rdx, 9223372036854775807
	and	rcx, rdx
	movabs	rsi, 9218868437227405312
	cmp	rcx, rsi
	setne	cl
	and	rax, rdx
	cmp	rax, rsi
	setne	al
	and	al, cl
	cmp	al, 1
	jne	.LBB58_1
# %bb.2:
	ucomisd	xmm0, xmm1
	jp	.LBB58_3
# %bb.4:
	movapd	xmm2, xmmword ptr [rip + .LCPI58_2] # xmm2 = [NaN,NaN]
	andpd	xmm0, xmm2
	andpd	xmm1, xmm2
	movapd	xmm2, xmm0
	minsd	xmm2, xmm1
	maxsd	xmm1, xmm0
	xorpd	xmm0, xmm0
	ucomisd	xmm2, xmm0
	jne	.LBB58_5
	jnp	.LBB58_12
.LBB58_5:
	movsd	xmm0, qword ptr [rip + .LCPI58_3] # xmm0 = [5.5511151231257827E-17,0.0E+0]
	mulsd	xmm0, xmm1
	ucomisd	xmm0, xmm2
	ja	.LBB58_12
# %bb.6:
	ucomisd	xmm1, qword ptr [rip + .LCPI58_4]
	jbe	.LBB58_8
# %bb.7:
	movsd	xmm0, qword ptr [rip + .LCPI58_8] # xmm0 = [2.4099198651028841E-181,0.0E+0]
	mulsd	xmm1, xmm0
	mulsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI58_7] # xmm0 = [4.149515568880993E+180,0.0E+0]
	jmp	.LBB58_11
.LBB58_1:
	movsd	xmm0, qword ptr [rip + .LCPI58_0] # xmm0 = [+Inf,0.0E+0]
	ret
.LBB58_8:
	movsd	xmm0, qword ptr [rip + .LCPI58_6] # xmm0 = [3.0549363634996047E-151,0.0E+0]
	ucomisd	xmm0, xmm1
	jbe	.LBB58_9
# %bb.10:
	movsd	xmm0, qword ptr [rip + .LCPI58_7] # xmm0 = [4.149515568880993E+180,0.0E+0]
	mulsd	xmm1, xmm0
	mulsd	xmm2, xmm0
	movsd	xmm0, qword ptr [rip + .LCPI58_8] # xmm0 = [2.4099198651028841E-181,0.0E+0]
	jmp	.LBB58_11
.LBB58_9:
	movsd	xmm0, qword ptr [rip + .LCPI58_5] # xmm0 = [1.0E+0,0.0E+0]
.LBB58_11:
	movapd	xmm3, xmm1
	mulsd	xmm3, xmm1
	movsd	xmm4, qword ptr [rip + .LCPI58_9] # xmm4 = [1.34217729E+8,0.0E+0]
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
.LBB58_12:
	movapd	xmm0, xmm1
	ret
.LBB58_3:
	movsd	xmm0, qword ptr [rip + .LCPI58_1] # xmm0 = [NaN,0.0E+0]
	ret
.Lfunc_end58:
	.size	m_hypot, .Lfunc_end58-m_hypot
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_cbrtf
.LCPI59_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI59_6:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI59_1:
	.quad	0x3ff0000000000000              # double 1
.LCPI59_2:
	.quad	0x2d60000000000000              # double 3.9272747722381812E-90
.LCPI59_3:
	.quad	0x5280000000000000              # double 2.5462949704181076E+89
.LCPI59_4:
	.quad	0x39c0000000000000              # double 1.5777218104420236E-30
.LCPI59_5:
	.quad	0x4620000000000000              # double 6.338253001141147E+29
.LCPI59_7:
	.quad	0xc008000000000000              # double -3
.LCPI59_8:
	.quad	0x4008000000000000              # double 3
.LCPI59_9:
	.quad	0x8000000000000000              # double -0
	.text
	.globl	_xm_cbrtf
	.p2align	4, 0x90
	.type	_xm_cbrtf,@function
_xm_cbrtf:                              # @_xm_cbrtf
# %bb.0:
	cvtss2sd	xmm1, xmm0
	movq	rax, xmm1
	movabs	rcx, 9223372036854775807
	and	rcx, rax
	movabs	rax, -4503599627370496
	add	rax, rcx
	shr	rax, 53
	cmp	eax, 1022
	ja	.LBB59_8
# %bb.1:
	movaps	xmm0, xmmword ptr [rip + .LCPI59_0] # xmm0 = [NaN,NaN]
	andps	xmm0, xmm1
	movsd	xmm3, qword ptr [rip + .LCPI59_2] # xmm3 = [3.9272747722381812E-90,0.0E+0]
	movsd	xmm2, qword ptr [rip + .LCPI59_1] # xmm2 = [1.0E+0,0.0E+0]
	ucomisd	xmm3, xmm0
	jbe	.LBB59_2
# %bb.9:
	movsd	xmm4, qword ptr [rip + .LCPI59_3] # xmm4 = [2.5462949704181076E+89,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI59_4] # xmm5 = [1.5777218104420236E-30,0.0E+0]
	.p2align	4, 0x90
.LBB59_10:                              # =>This Inner Loop Header: Depth=1
	mulsd	xmm0, xmm4
	mulsd	xmm2, xmm5
	ucomisd	xmm3, xmm0
	ja	.LBB59_10
.LBB59_2:
	ucomisd	xmm0, qword ptr [rip + .LCPI59_3]
	jbe	.LBB59_5
# %bb.3:
	movsd	xmm4, qword ptr [rip + .LCPI59_5] # xmm4 = [6.338253001141147E+29,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI59_3] # xmm5 = [2.5462949704181076E+89,0.0E+0]
	.p2align	4, 0x90
.LBB59_4:                               # =>This Inner Loop Header: Depth=1
	mulsd	xmm0, xmm3
	mulsd	xmm2, xmm4
	ucomisd	xmm0, xmm5
	ja	.LBB59_4
.LBB59_5:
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
	movapd	xmm4, xmmword ptr [rip + .LCPI59_6] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm0
	mov	eax, 10
	movsd	xmm5, qword ptr [rip + .LCPI59_7] # xmm5 = [-3.0E+0,0.0E+0]
	.p2align	4, 0x90
.LBB59_6:                               # =>This Inner Loop Header: Depth=1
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
	jne	.LBB59_6
# %bb.7:
	movapd	xmm4, xmm3
	mulsd	xmm4, xmm3
	divsd	xmm0, xmm4
	subsd	xmm0, xmm3
	divsd	xmm0, qword ptr [rip + .LCPI59_8]
	addsd	xmm0, xmm3
	mulsd	xmm2, xmm0
	andpd	xmm2, xmmword ptr [rip + .LCPI59_0]
	movsd	xmm0, qword ptr [rip + .LCPI59_9] # xmm0 = [-0.0E+0,0.0E+0]
	andps	xmm1, xmm0
	orpd	xmm1, xmm2
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB59_8:
	ret
.Lfunc_end59:
	.size	_xm_cbrtf, .Lfunc_end59-_xm_cbrtf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_cbrt
.LCPI60_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI60_6:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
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
.LCPI60_7:
	.quad	0xc008000000000000              # double -3
.LCPI60_8:
	.quad	0x4008000000000000              # double 3
.LCPI60_9:
	.quad	0x8000000000000000              # double -0
	.text
	.globl	_xm_cbrt
	.p2align	4, 0x90
	.type	_xm_cbrt,@function
_xm_cbrt:                               # @_xm_cbrt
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
	jne	.LBB60_8
# %bb.1:
	movdqa	xmm1, xmmword ptr [rip + .LCPI60_0] # xmm1 = [NaN,NaN]
	pand	xmm1, xmm0
	movsd	xmm3, qword ptr [rip + .LCPI60_2] # xmm3 = [3.9272747722381812E-90,0.0E+0]
	movsd	xmm2, qword ptr [rip + .LCPI60_1] # xmm2 = [1.0E+0,0.0E+0]
	ucomisd	xmm3, xmm1
	jbe	.LBB60_2
# %bb.9:
	movsd	xmm4, qword ptr [rip + .LCPI60_3] # xmm4 = [2.5462949704181076E+89,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI60_4] # xmm5 = [1.5777218104420236E-30,0.0E+0]
	.p2align	4, 0x90
.LBB60_10:                              # =>This Inner Loop Header: Depth=1
	mulsd	xmm1, xmm4
	mulsd	xmm2, xmm5
	ucomisd	xmm3, xmm1
	ja	.LBB60_10
.LBB60_2:
	ucomisd	xmm1, qword ptr [rip + .LCPI60_3]
	jbe	.LBB60_5
# %bb.3:
	movsd	xmm4, qword ptr [rip + .LCPI60_5] # xmm4 = [6.338253001141147E+29,0.0E+0]
	movsd	xmm5, qword ptr [rip + .LCPI60_3] # xmm5 = [2.5462949704181076E+89,0.0E+0]
	.p2align	4, 0x90
.LBB60_4:                               # =>This Inner Loop Header: Depth=1
	mulsd	xmm1, xmm3
	mulsd	xmm2, xmm4
	ucomisd	xmm1, xmm5
	ja	.LBB60_4
.LBB60_5:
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
	movapd	xmm4, xmmword ptr [rip + .LCPI60_6] # xmm4 = [-0.0E+0,-0.0E+0]
	xorpd	xmm4, xmm1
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
	divsd	xmm1, xmm4
	subsd	xmm1, xmm3
	divsd	xmm1, qword ptr [rip + .LCPI60_8]
	addsd	xmm1, xmm3
	mulsd	xmm2, xmm1
	andpd	xmm2, xmmword ptr [rip + .LCPI60_0]
	movq	xmm1, qword ptr [rip + .LCPI60_9] # xmm1 = [-0.0E+0,0.0E+0]
	pand	xmm0, xmm1
	por	xmm0, xmm2
.LBB60_8:
	ret
.Lfunc_end60:
	.size	_xm_cbrt, .Lfunc_end60-_xm_cbrt
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_floorf
.LCPI61_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI61_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI61_2:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_floorf
	.p2align	4, 0x90
	.type	_xm_floorf,@function
_xm_floorf:                             # @_xm_floorf
# %bb.0:
	cvtss2sd	xmm1, xmm0
	ucomiss	xmm0, xmm0
	movaps	xmm2, xmm1
	jp	.LBB61_5
# %bb.1:
	movaps	xmm2, xmmword ptr [rip + .LCPI61_0] # xmm2 = [NaN,NaN]
	andps	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI61_1]
	movaps	xmm2, xmm1
	jae	.LBB61_5
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB61_3
# %bb.4:
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	jmp	.LBB61_5
.LBB61_3:
	xorps	xmm2, xmm2
	mulsd	xmm2, xmm1
.LBB61_5:
	movsd	xmm0, qword ptr [rip + .LCPI61_2] # xmm0 = [-1.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	cmpltsd	xmm1, xmm2
	andpd	xmm0, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm0
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
.Lfunc_end61:
	.size	_xm_floorf, .Lfunc_end61-_xm_floorf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_floor
.LCPI62_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI62_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI62_2:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_floor
	.p2align	4, 0x90
	.type	_xm_floor,@function
_xm_floor:                              # @_xm_floor
# %bb.0:
	ucomisd	xmm0, xmm0
	movapd	xmm1, xmm0
	jp	.LBB62_5
# %bb.1:
	movapd	xmm1, xmmword ptr [rip + .LCPI62_0] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI62_1]
	movapd	xmm1, xmm0
	jae	.LBB62_5
# %bb.2:
	cvttsd2si	rax, xmm0
	test	rax, rax
	je	.LBB62_3
# %bb.4:
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	jmp	.LBB62_5
.LBB62_3:
	xorpd	xmm1, xmm1
	mulsd	xmm1, xmm0
.LBB62_5:
	movsd	xmm2, qword ptr [rip + .LCPI62_2] # xmm2 = [-1.0E+0,0.0E+0]
	addsd	xmm2, xmm1
	cmpltsd	xmm0, xmm1
	andpd	xmm2, xmm0
	andnpd	xmm0, xmm1
	orpd	xmm0, xmm2
	ret
.Lfunc_end62:
	.size	_xm_floor, .Lfunc_end62-_xm_floor
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_ceilf
.LCPI63_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI63_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI63_2:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_ceilf
	.p2align	4, 0x90
	.type	_xm_ceilf,@function
_xm_ceilf:                              # @_xm_ceilf
# %bb.0:
	cvtss2sd	xmm1, xmm0
	ucomiss	xmm0, xmm0
	movaps	xmm2, xmm1
	jp	.LBB63_5
# %bb.1:
	movaps	xmm2, xmmword ptr [rip + .LCPI63_0] # xmm2 = [NaN,NaN]
	andps	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI63_1]
	movaps	xmm2, xmm1
	jae	.LBB63_5
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB63_3
# %bb.4:
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	jmp	.LBB63_5
.LBB63_3:
	xorps	xmm2, xmm2
	mulsd	xmm2, xmm1
.LBB63_5:
	movsd	xmm0, qword ptr [rip + .LCPI63_2] # xmm0 = [1.0E+0,0.0E+0]
	addsd	xmm0, xmm2
	movapd	xmm3, xmm2
	cmpltsd	xmm3, xmm1
	andpd	xmm0, xmm3
	andnpd	xmm3, xmm2
	orpd	xmm3, xmm0
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm3
	ret
.Lfunc_end63:
	.size	_xm_ceilf, .Lfunc_end63-_xm_ceilf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_ceil
.LCPI64_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI64_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI64_2:
	.quad	0x3ff0000000000000              # double 1
	.text
	.globl	_xm_ceil
	.p2align	4, 0x90
	.type	_xm_ceil,@function
_xm_ceil:                               # @_xm_ceil
# %bb.0:
	ucomisd	xmm0, xmm0
	movapd	xmm2, xmm0
	jp	.LBB64_5
# %bb.1:
	movapd	xmm1, xmmword ptr [rip + .LCPI64_0] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI64_1]
	movapd	xmm2, xmm0
	jae	.LBB64_5
# %bb.2:
	cvttsd2si	rax, xmm0
	test	rax, rax
	je	.LBB64_3
# %bb.4:
	xorps	xmm2, xmm2
	cvtsi2sd	xmm2, rax
	jmp	.LBB64_5
.LBB64_3:
	xorpd	xmm2, xmm2
	mulsd	xmm2, xmm0
.LBB64_5:
	movsd	xmm3, qword ptr [rip + .LCPI64_2] # xmm3 = [1.0E+0,0.0E+0]
	addsd	xmm3, xmm2
	movapd	xmm1, xmm2
	cmpltsd	xmm1, xmm0
	andpd	xmm3, xmm1
	andnpd	xmm1, xmm2
	orpd	xmm1, xmm3
	movapd	xmm0, xmm1
	ret
.Lfunc_end64:
	.size	_xm_ceil, .Lfunc_end64-_xm_ceil
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_roundf
.LCPI65_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI65_1:
	.quad	0x4330000000000000              # double 4503599627370496
.LCPI65_2:
	.quad	0x3fe0000000000000              # double 0.5
.LCPI65_3:
	.quad	0x3ff0000000000000              # double 1
.LCPI65_4:
	.quad	0xbfe0000000000000              # double -0.5
.LCPI65_5:
	.quad	0xbff0000000000000              # double -1
	.text
	.globl	_xm_roundf
	.p2align	4, 0x90
	.type	_xm_roundf,@function
_xm_roundf:                             # @_xm_roundf
# %bb.0:
	cvtss2sd	xmm2, xmm0
	ucomiss	xmm0, xmm0
	movaps	xmm1, xmm2
	jp	.LBB65_5
# %bb.1:
	movaps	xmm1, xmmword ptr [rip + .LCPI65_0] # xmm1 = [NaN,NaN]
	andps	xmm1, xmm2
	ucomisd	xmm1, qword ptr [rip + .LCPI65_1]
	movaps	xmm1, xmm2
	jae	.LBB65_5
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB65_3
# %bb.4:
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	jmp	.LBB65_5
.LBB65_3:
	xorps	xmm1, xmm1
	mulsd	xmm1, xmm2
.LBB65_5:
	subsd	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI65_2]
	jae	.LBB65_6
# %bb.7:
	movsd	xmm0, qword ptr [rip + .LCPI65_4] # xmm0 = [-5.0E-1,0.0E+0]
	ucomisd	xmm0, xmm2
	jb	.LBB65_9
# %bb.8:
	addsd	xmm1, qword ptr [rip + .LCPI65_5]
.LBB65_9:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
.LBB65_6:
	addsd	xmm1, qword ptr [rip + .LCPI65_3]
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
	ret
.Lfunc_end65:
	.size	_xm_roundf, .Lfunc_end65-_xm_roundf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_round
.LCPI66_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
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
	.globl	_xm_round
	.p2align	4, 0x90
	.type	_xm_round,@function
_xm_round:                              # @_xm_round
# %bb.0:
	movapd	xmm1, xmm0
	ucomisd	xmm0, xmm0
	jp	.LBB66_5
# %bb.1:
	movapd	xmm0, xmmword ptr [rip + .LCPI66_0] # xmm0 = [NaN,NaN]
	andpd	xmm0, xmm1
	ucomisd	xmm0, qword ptr [rip + .LCPI66_1]
	movapd	xmm0, xmm1
	jae	.LBB66_5
# %bb.2:
	cvttsd2si	rax, xmm1
	test	rax, rax
	je	.LBB66_3
# %bb.4:
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, rax
	jmp	.LBB66_5
.LBB66_3:
	xorpd	xmm0, xmm0
	mulsd	xmm0, xmm1
.LBB66_5:
	subsd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI66_2]
	jae	.LBB66_6
# %bb.7:
	movsd	xmm2, qword ptr [rip + .LCPI66_4] # xmm2 = [-5.0E-1,0.0E+0]
	ucomisd	xmm2, xmm1
	jb	.LBB66_9
# %bb.8:
	addsd	xmm0, qword ptr [rip + .LCPI66_5]
.LBB66_9:
	ret
.LBB66_6:
	addsd	xmm0, qword ptr [rip + .LCPI66_3]
	ret
.Lfunc_end66:
	.size	_xm_round, .Lfunc_end66-_xm_round
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_truncf
.LCPI67_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI67_1:
	.quad	0x4330000000000000              # double 4503599627370496
	.text
	.globl	_xm_truncf
	.p2align	4, 0x90
	.type	_xm_truncf,@function
_xm_truncf:                             # @_xm_truncf
# %bb.0:
	ucomiss	xmm0, xmm0
	jp	.LBB67_6
# %bb.1:
	cvtss2sd	xmm1, xmm0
	movaps	xmm2, xmmword ptr [rip + .LCPI67_0] # xmm2 = [NaN,NaN]
	andps	xmm2, xmm1
	ucomisd	xmm2, qword ptr [rip + .LCPI67_1]
	jae	.LBB67_6
# %bb.2:
	cvttss2si	rax, xmm0
	test	rax, rax
	je	.LBB67_3
# %bb.4:
	xorps	xmm1, xmm1
	cvtsi2sd	xmm1, rax
	jmp	.LBB67_5
.LBB67_3:
	xorps	xmm0, xmm0
	mulsd	xmm1, xmm0
.LBB67_5:
	xorps	xmm0, xmm0
	cvtsd2ss	xmm0, xmm1
.LBB67_6:
	ret
.Lfunc_end67:
	.size	_xm_truncf, .Lfunc_end67-_xm_truncf
                                        # -- End function
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0                          # -- Begin function _xm_trunc
.LCPI68_0:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0
.LCPI68_1:
	.quad	0x4330000000000000              # double 4503599627370496
	.text
	.globl	_xm_trunc
	.p2align	4, 0x90
	.type	_xm_trunc,@function
_xm_trunc:                              # @_xm_trunc
# %bb.0:
	ucomisd	xmm0, xmm0
	jp	.LBB68_5
# %bb.1:
	movapd	xmm1, xmmword ptr [rip + .LCPI68_0] # xmm1 = [NaN,NaN]
	andpd	xmm1, xmm0
	ucomisd	xmm1, qword ptr [rip + .LCPI68_1]
	jae	.LBB68_5
# %bb.2:
	cvttsd2si	rax, xmm0
	test	rax, rax
	je	.LBB68_3
# %bb.4:
	xorps	xmm0, xmm0
	cvtsi2sd	xmm0, rax
.LBB68_5:
	ret
.LBB68_3:
	xorpd	xmm1, xmm1
	mulsd	xmm0, xmm1
	ret
.Lfunc_end68:
	.size	_xm_trunc, .Lfunc_end68-_xm_trunc
                                        # -- End function
	.globl	_xm_fmodf                       # -- Begin function _xm_fmodf
	.p2align	4, 0x90
	.type	_xm_fmodf,@function
_xm_fmodf:                              # @_xm_fmodf
# %bb.0:
	push	rax
	cvtss2sd	xmm0, xmm0
	cvtss2sd	xmm1, xmm1
	call	m_fmod
	cvtsd2ss	xmm0, xmm0
	pop	rax
	ret
.Lfunc_end69:
	.size	_xm_fmodf, .Lfunc_end69-_xm_fmodf
                                        # -- End function
	.globl	_xm_fmod                        # -- Begin function _xm_fmod
	.p2align	4, 0x90
	.type	_xm_fmod,@function
_xm_fmod:                               # @_xm_fmod
# %bb.0:
	jmp	m_fmod                          # TAILCALL
.Lfunc_end70:
	.size	_xm_fmod, .Lfunc_end70-_xm_fmod
                                        # -- End function
	.section	.rodata.cst8,"aM",@progbits,8
	.p2align	3, 0x0                          # -- Begin function m_fmod
.LCPI71_0:
	.quad	0x7ff8000000000000              # double NaN
	.section	.rodata.cst16,"aM",@progbits,16
	.p2align	4, 0x0
.LCPI71_1:
	.quad	0x7fffffffffffffff              # double NaN
	.quad	0x7fffffffffffffff              # double NaN
.LCPI71_2:
	.quad	0x8000000000000000              # double -0
	.quad	0x8000000000000000              # double -0
	.text
	.p2align	4, 0x90
	.type	m_fmod,@function
m_fmod:                                 # @m_fmod
# %bb.0:
	movq	xmm2, qword ptr [rip + .LCPI71_0] # xmm2 = [NaN,0.0E+0]
	ucomisd	xmm0, xmm1
	jp	.LBB71_29
# %bb.1:
	movq	rdx, xmm0
	movabs	rax, 9223372036854775807
	and	rdx, rax
	movabs	rcx, 9218868437227405312
	cmp	rdx, rcx
	je	.LBB71_29
# %bb.2:
	xorpd	xmm3, xmm3
	ucomisd	xmm1, xmm3
	jne	.LBB71_3
	jnp	.LBB71_29
.LBB71_3:
	movq	rdx, xmm1
	and	rdx, rax
	cmp	rdx, rcx
	sete	al
	ucomisd	xmm0, xmm3
	setnp	cl
	sete	dl
	and	dl, cl
	or	dl, al
	je	.LBB71_5
# %bb.4:
	ret
.LBB71_5:
	movdqa	xmm2, xmmword ptr [rip + .LCPI71_1] # xmm2 = [NaN,NaN]
	pand	xmm1, xmmword ptr [rip + .LCPI71_1]
	pand	xmm2, xmm0
	movabs	rsi, 4503599627370496
	movabs	rcx, 2251799813685248
	movq	r8, xmm2
	lea	rax, [rsi - 1]
	mov	rdx, r8
	and	rdx, rax
	shr	r8, 52
	jne	.LBB71_30
# %bb.6:
	mov	r8d, 1
	.p2align	4, 0x90
.LBB71_7:                               # =>This Inner Loop Header: Depth=1
	lea	rdi, [rdx + rdx]
	dec	r8
	cmp	rdx, rcx
	mov	rdx, rdi
	jb	.LBB71_7
	jmp	.LBB71_8
.LBB71_30:
	or	rdx, rsi
	mov	rdi, rdx
.LBB71_8:
	movq	rdx, xmm1
	mov	r10, rdx
	and	r10, rax
	cmp	rdx, rsi
	jae	.LBB71_31
# %bb.9:
	mov	edx, 1
	.p2align	4, 0x90
.LBB71_10:                              # =>This Inner Loop Header: Depth=1
	lea	r9, [r10 + r10]
	dec	rdx
	cmp	r10, rcx
	mov	r10, r9
	jb	.LBB71_10
# %bb.11:
	cmp	r8, rdx
	jge	.LBB71_13
.LBB71_12:
	ret
.LBB71_31:
	shr	rdx, 52
	or	r10, rsi
	mov	r9, r10
	cmp	r8, rdx
	jl	.LBB71_12
.LBB71_13:
	jne	.LBB71_16
# %bb.14:
	cmp	rdi, r9
	jae	.LBB71_16
# %bb.15:
	ret
.LBB71_16:
	cmp	r8, rdx
	jle	.LBB71_19
# %bb.17:
	xor	r10d, r10d
	.p2align	4, 0x90
.LBB71_18:                              # =>This Inner Loop Header: Depth=1
	cmp	rdi, r9
	mov	r11, r9
	cmovb	r11, r10
	sub	rdi, r11
	add	rdi, rdi
	dec	r8
	cmp	r8, rdx
	jg	.LBB71_18
.LBB71_19:
	xor	r8d, r8d
	cmp	rdi, r9
	cmovae	r8, r9
	sub	rdi, r8
	je	.LBB71_22
# %bb.20:
	cmp	rdi, rsi
	jae	.LBB71_21
	.p2align	4, 0x90
.LBB71_23:                              # =>This Inner Loop Header: Depth=1
	lea	rsi, [rdi + rdi]
	dec	rdx
	cmp	rdi, rcx
	mov	rdi, rsi
	jb	.LBB71_23
	jmp	.LBB71_24
.LBB71_22:
	pxor	xmm1, xmm1
	mulsd	xmm0, xmm1
	ret
.LBB71_21:
	mov	rsi, rdi
.LBB71_24:
	test	rdx, rdx
	jle	.LBB71_26
# %bb.25:
	shl	rdx, 52
	and	rsi, rax
	or	rsi, rdx
	jmp	.LBB71_27
.LBB71_26:
	mov	cl, 1
	sub	cl, dl
	shr	rsi, cl
.LBB71_27:
	pxor	xmm1, xmm1
	ucomisd	xmm1, xmm0
	movq	xmm2, rsi
	jbe	.LBB71_29
# %bb.28:
	pxor	xmm2, xmmword ptr [rip + .LCPI71_2]
.LBB71_29:
	movdqa	xmm0, xmm2
	ret
.Lfunc_end71:
	.size	m_fmod, .Lfunc_end71-m_fmod
                                        # -- End function
	.ident	"Apple clang version 17.0.0 (clang-1700.3.19.1)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
