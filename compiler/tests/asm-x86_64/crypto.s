# crypto.s — the SSSE3 byte shuffle, the AES-NI rounds, the carry-less
# multiply and the whole-register byte shifts of the Crypto framework's
# kernels (#1794), with the other forms those kernels use. Low and high
# registers in each field, register and memory sources. For asx86-diff
# between our two assemblers; the bytes agree with llvm-mc's.
	.intel_syntax noprefix
	.text
	.globl crypto
crypto:
	pshufb	xmm6, xmm7
	pshufb	xmm0, xmm2
	pshufb	xmm10, xmmword ptr [r9+16]
	pshufb	xmm3, xmm15
	aesenc	xmm0, xmm4
	aesenc	xmm9, xmm12
	aesenc	xmm2, xmmword ptr [r10-208]
	aesenclast	xmm3, xmm4
	aesenclast	xmm1, xmmword ptr [rax]
	aesenclast	xmm14, xmm1
	pclmulqdq	xmm3, xmm1, 0
	pclmulqdq	xmm4, xmm1, 17
	pclmulqdq	xmm11, xmm9, 16
	pclmulqdq	xmm0, xmmword ptr [rdx+32], 1
	pclmulqdq	xmm5, xmm13, 1
	pslldq	xmm0, 8
	psrldq	xmm5, 8
	pslldq	xmm13, 4
	psrldq	xmm9, 12
	movdqu	xmm4, xmmword ptr [r10-16]
	movdqu	xmmword ptr [r11+48], xmm3
	movdqu	xmmword ptr [rsp+8], xmm6
	movdqu	xmm7, xmmword ptr [rsp+24]
	movdqa	xmm3, xmm0
	movq	xmm7, r10
	movabs	r10, 0x0C0D0E0F08090A0B
	punpcklqdq	xmm7, xmm5
	pshufd	xmm5, xmm5, 21
	paddd	xmm6, xmm5
	psrld	xmm5, 31
	pslld	xmm7, 25
	neg	ecx
