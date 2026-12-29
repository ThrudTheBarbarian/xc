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

	.intel_syntax noprefix
# dllmain-win64.s — the entry point of a DLL built by `xcc -A win64 --emit-lib`.
# It takes the place crt-win64.s has in a program: a DLL has no main, and the
# loader calls this with (hinstDLL, reason, reserved) in rcx, edx and r8.
#
# On DLL_PROCESS_ATTACH (reason 1) it runs the library's load-time
# constructors, the table the back end lays between __xt_ctors_start and
# __xt_ctors_end. Unlike an ELF library it can run them here rather than hand
# them to the program: the runtime needs nothing the program sets up (the heap
# is kernel32's process heap), and the loader initialises a DLL after the DLLs
# it imports, so the constructors run in dependency order, before the
# program's own. Every other reason is a no-op. The return value is TRUE:
# returning FALSE from an attach would make the load fail.
#
# Before them, it binds the library's uses of the standard-library state it
# shares to one copy (#1696): see _xt_std_bind below.
#
# The labels are not .globl, so the DLL does not export them.
	.text
_xt_dll_main:
	cmp	edx, 1
	jne	.Ldll_ret
	push	rbx
	push	rsi
	sub	rsp, 40			# 32 shadow + 8: rsp is 16-aligned at each call
	call	_xt_std_bind		# rcx: this DLL
	lea	rbx, [rip + __xt_ctors_start]
	lea	rsi, [rip + __xt_ctors_end]
.Ldll_ctors:
	cmp	rbx, rsi
	jae	.Ldll_done
	call	qword ptr [rbx]
	add	rbx, 8
	jmp	.Ldll_ctors
.Ldll_done:
	add	rsp, 40
	pop	rsi
	pop	rbx
.Ldll_ret:
	mov	eax, 1
	ret

# _xt_std_bind(rcx = this DLL): two libraries built independently that carry
# the same standard-library file would each keep a copy of its state (class
# tables, statics, initialisation guards). DLL imports each name one DLL, so
# the loader merges nothing; instead the library reaches that state through
# words of its own, listed in __xcc_sh_tab (a count, then for each: the
# word's address, the symbol's name, an addend), which start out naming its
# own copy. Here each word is pointed at the copy the program uses: the DLL
# its import tables take the name from (none to do when that is this DLL).
# For a name the program does not import, the first DLL in its import order
# that exports it, before this DLL; a library the program does not import (a
# plugin) looks at all of them. The DLL bound to
# is pinned, so it is never unloaded under its users. Only GetModuleHandle
# and GetProcAddress run: the loader lock is held, and every DLL the program
# imports is mapped before any entry point runs.
_xt_std_bind:
	push	rbx
	push	rbp
	push	rsi
	push	rdi
	push	r12
	push	r13
	push	r14
	push	r15
	sub	rsp, 56			# 8 pushes + return address + 56: 16-aligned at each call
	mov	r12, rcx		# this DLL
	lea	r13, [rip + __xcc_sh_tab]
	mov	r14, qword ptr [r13]	# the entries
	test	r14, r14
	jz	.Lsb_out
	xor	ecx, ecx
	call	GetModuleHandleA	# the program
	test	rax, rax
	jz	.Lsb_out
	mov	rbp, rax
	mov	eax, dword ptr [rbp + 60]	# e_lfanew
	add	rax, rbp
	mov	eax, dword ptr [rax + 144]	# its import directory (PE32+), an RVA
	test	eax, eax
	jz	.Lsb_out
	add	rax, rbp
	mov	qword ptr [rsp + 32], rax	# the first import descriptor
	add	r13, 8
.Lsb_entry:
	test	r14, r14
	jz	.Lsb_out
	mov	rbx, qword ptr [rsp + 32]
# First the DLL the program imports the name from, read from each import
# descriptor's name table (the ILT, which the loader leaves as it is).
.Lsb_imp:
	mov	eax, dword ptr [rbx + 12]	# the DLL's name, an RVA; 0 ends the table
	test	eax, eax
	jz	.Lsb_order
	mov	eax, dword ptr [rbx]	# its name table, an RVA
	test	eax, eax
	jz	.Lsb_impnext
	lea	rsi, [rbp + rax]
.Lsb_ilt:
	mov	rax, qword ptr [rsi]
	test	rax, rax
	jz	.Lsb_impnext		# the end of this DLL's names
	js	.Lsb_iltnext		# by ordinal: not one of ours
	lea	rdi, [rbp + rax]
	add	rdi, 2			# past the hint
	mov	rdx, qword ptr [r13 + 8]	# the symbol's name
.Lsb_cmp:
	movzx	eax, byte ptr [rdi]
	movzx	ecx, byte ptr [rdx]
	cmp	eax, ecx
	jne	.Lsb_iltnext
	test	eax, eax
	jz	.Lsb_imported
	add	rdi, 1
	add	rdx, 1
	jmp	.Lsb_cmp
.Lsb_iltnext:
	add	rsi, 8
	jmp	.Lsb_ilt
.Lsb_impnext:
	add	rbx, 20
	jmp	.Lsb_imp
.Lsb_imported:
	mov	eax, dword ptr [rbx + 12]
	lea	rcx, [rbp + rax]
	call	GetModuleHandleA
	test	rax, rax
	jz	.Lsb_next
	cmp	rax, r12
	je	.Lsb_next		# from this DLL: its own copy is the one
	mov	rcx, rax
	mov	rdx, qword ptr [r13 + 8]
	call	GetProcAddress
	test	rax, rax
	jnz	.Lsb_bind
	jmp	.Lsb_next
# A name the program does not import: the first DLL in its import order
# that exports it, before this one.
.Lsb_order:
	mov	rbx, qword ptr [rsp + 32]
.Lsb_dll:
	mov	eax, dword ptr [rbx + 12]
	test	eax, eax
	jz	.Lsb_next
	lea	rcx, [rbp + rax]
	call	GetModuleHandleA
	cmp	rax, r12
	je	.Lsb_next		# this DLL: only those before it count
	test	rax, rax
	jz	.Lsb_skip
	mov	rcx, rax
	mov	rdx, qword ptr [r13 + 8]
	call	GetProcAddress
	test	rax, rax
	jnz	.Lsb_bind
.Lsb_skip:
	add	rbx, 20
	jmp	.Lsb_dll
.Lsb_bind:
	mov	rsi, rax
	mov	rdi, qword ptr [r13]	# the word
	add	rax, qword ptr [r13 + 16]
	mov	qword ptr [rdi], rax
	mov	ecx, 5			# GET_MODULE_HANDLE_EX_FLAG_PIN | _FROM_ADDRESS
	mov	rdx, rsi
	lea	r8, [rsp + 40]
	call	GetModuleHandleExW
.Lsb_next:
	add	r13, 24
	dec	r14
	jmp	.Lsb_entry
.Lsb_out:
	add	rsp, 56
	pop	r15
	pop	r14
	pop	r13
	pop	r12
	pop	rdi
	pop	rsi
	pop	rbp
	pop	rbx
	ret
