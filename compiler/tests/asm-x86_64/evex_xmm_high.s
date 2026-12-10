# evex_xmm_high.s — xmm16-31 (#24): the scalar and 128-bit forms that name a
# register an AVX-512 function has beyond the first 16. Only EVEX encodes
# them, with L'L 0 and the disp8 scaled by the element's size (4 for ss, 8 for
# sd, 16 for a 128-bit move). Each register position takes a high register in
# turn, so R', V' and X all carry bit 4. For vocab-diff against the vendor
# assembler and asx86-diff between our two.
	.intel_syntax noprefix
	.text
	.globl evexxmmhigh
evexxmmhigh:
	vaddss	xmm17, xmm18, xmm19
	vaddss	xmm1, xmm2, xmm20
	vaddss	xmm20, xmm2, xmm3
	vaddss	xmm1, xmm20, xmm3
	vaddss	xmm17, xmm18, dword ptr [rax + 8]
	vaddss	xmm17, xmm18, dword ptr [rbx + 1024]
	vaddsd	xmm17, xmm18, xmm19
	vaddsd	xmm17, xmm18, qword ptr [rcx + 16]
	vsubss	xmm1, xmm2, xmm31
	vsubsd	xmm1, xmm2, xmm31
	vmulss	xmm1, xmm2, xmm16
	vmulsd	xmm1, xmm2, xmm16
	vdivss	xmm21, xmm22, xmm23
	vdivsd	xmm21, xmm22, xmm23
	vminss	xmm24, xmm25, xmm26
	vminsd	xmm24, xmm25, xmm26
	vmaxss	xmm27, xmm28, xmm29
	vmaxsd	xmm27, xmm28, xmm29
	vsqrtss	xmm16, xmm16, xmm17
	vsqrtsd	xmm16, xmm16, xmm17
	vfmadd231ss	xmm1, xmm2, xmm20
	vfmadd213ss	xmm1, xmm20, xmm3
	vfmadd132ss	xmm20, xmm2, xmm3
	vfmadd231sd	xmm1, xmm2, xmm20
	vfmadd213sd	xmm1, xmm20, xmm3
	vfmadd132sd	xmm20, xmm2, xmm3
	vfmadd231ss	xmm17, xmm18, dword ptr [r9 + 12]
	vfmsub231ss	xmm1, xmm2, xmm21
	vfmsub213ss	xmm1, xmm2, xmm21
	vfmsub132ss	xmm1, xmm2, xmm21
	vfmsub231sd	xmm1, xmm2, xmm21
	vfmsub213sd	xmm1, xmm2, xmm21
	vfmsub132sd	xmm1, xmm2, xmm21
	vfnmadd231ss	xmm1, xmm2, xmm22
	vfnmadd213ss	xmm1, xmm2, xmm22
	vfnmadd132ss	xmm1, xmm2, xmm22
	vfnmadd231sd	xmm1, xmm2, xmm22
	vfnmadd213sd	xmm1, xmm2, xmm22
	vfnmadd132sd	xmm1, xmm2, xmm22
	vfnmsub231ss	xmm1, xmm2, xmm23
	vfnmsub213ss	xmm1, xmm2, xmm23
	vfnmsub132ss	xmm1, xmm2, xmm23
	vfnmsub231sd	xmm1, xmm2, xmm23
	vfnmsub213sd	xmm1, xmm2, xmm23
	vfnmsub132sd	xmm1, xmm2, xmm23
	vmovss	xmm16, dword ptr [rbx + 12]
	vmovss	dword ptr [rbx + 12], xmm16
	vmovsd	xmm16, qword ptr [rbx + 24]
	vmovsd	qword ptr [rbx + 24], xmm16
	vmovaps	xmm1, xmm16
	vmovaps	xmm16, xmm1
	vmovaps	xmm16, xmmword ptr [rsp + 32]
	vmovaps	xmmword ptr [rsp + 32], xmm16
	vmovapd	xmm17, xmm2
	vucomiss	xmm0, xmm16
	vucomiss	xmm16, xmm0
	vucomisd	xmm0, xmm16
	vcomiss	xmm0, xmm16
	vcomisd	xmm0, xmm16
	vmovd	xmm16, eax
	vmovd	xmm31, r9d
	vxorps	xmm17, xmm17, xmm17
	vandps	xmm1, xmm2, xmm30
	ret
