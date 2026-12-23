# amx.s — the AMX tile instructions, the AVX-512 VNNI and BF16 dot products
# the byte-to-dword widening loads and the byte and
# word interleaves, for the int8 and bf16
# matrix-multiply kernels (#154). Every
# operand field takes a low and a high register (VEX.R/X/B, the tile in reg,
# r/m and vvvv). For vocab-diff against the vendor assembler and asx86-diff
# between our two.
	.intel_syntax noprefix
	.text
	.globl amx
amx:
	ldtilecfg	[rdi]
	ldtilecfg	[r8+64]
	sttilecfg	[rsp+8]
	tilerelease
	tilezero	tmm0
	tilezero	tmm7
	tileloadd	tmm1, [rsi+rax]
	tileloadd	tmm6, [r9+r10*1]
	tileloadd	tmm2, [rdi+rcx*1+64]
	tileloadd	tmm0, [rsp+rbx*1]
	tileloaddt1	tmm3, [rsi+rdx]
	tilestored	[rdi+rcx], tmm2
	tilestored	[r12+r13*1+128], tmm5
	tdpbssd	tmm0, tmm4, tmm6
	tdpbsud	tmm1, tmm5, tmm7
	tdpbusd	tmm2, tmm4, tmm7
	tdpbuud	tmm3, tmm5, tmm6
	tdpbf16ps	tmm0, tmm4, tmm6
	tdpbf16ps	tmm3, tmm5, tmm7
	vpdpbusd	zmm0, zmm1, zmm2
	vpdpbusd	zmm17, zmm25, zmmword ptr [rax+64]
	vpdpbusds	zmm0, zmm1, zmm2
	vpdpwssd	zmm8, zmm9, zmm30
	vdpbf16ps	zmm0, zmm1, zmm2
	vdpbf16ps	zmm20, zmm21, zmmword ptr [rdi+128]
	vcvtne2ps2bf16	zmm0, zmm1, zmm2
	vpmovsxbd	ymm1, qword ptr [rsi+rcx]
	vpmovzxbd	ymm9, qword ptr [r10+8]
	vpmovsxbd	ymm3, xmm4
	vpmovsxbd	zmm2, xmmword ptr [rsi+rax]
	vpmovzxbd	zmm17, xmmword ptr [r9+16]
	vpmovzxbd	zmm5, xmm6
	punpckhbw	xmm0, xmm1
	punpcklwd	xmm2, xmm9
	punpckhwd	xmm10, xmm3
	vpunpckhbw	xmm0, xmm1, xmm2
	vpunpcklwd	xmm4, xmm5, xmm6
	vpunpckhwd	xmm9, xmm10, xmm11
	rep movsb
	rep stosb
	ret
