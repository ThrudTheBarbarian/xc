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
# crt-win64.s — process entry for a self-hosted x86-64 Windows binary produced by
# xtcln-win64 + XTPEWriter.
#
# Windows hands control here with no arguments in registers: argc/argv are not on
# the stack the way the Linux kernel leaves them, they come from
# GetCommandLineA, parsed once by the runtime (rt-files.c) and handed to main
# as argc/argv (bug 143 — main used to be called with whatever the registers
# held, which read as garbage argc).
#
# Two calling-convention obligations that have no Linux counterpart:
#   * 32 bytes of SHADOW SPACE must be reserved above the return address for any
#     call — the callee may spill its first four register arguments there.
#   * rsp must be 16-aligned at the point of a `call`, i.e. 8 mod 16 on entry to
#     the callee. Windows enters at an aligned rsp, so `sub rsp, 40` (32 shadow +
#     8) restores that after the implicit push of the return address.
	.text

	.globl	_start
_start:
	sub	rsp, 40
	# The stack canary's guard word, before any code with a canary runs.
	call	_xt_stack_guard_init
	# The class-array arena (#636), reserved before anything else allocates:
	# it must lie below 0x70000000, where the loader's heaps may also land.
	call	_xtc_arena_init
	# Load-time constructors: the program's table between __xt_ctors_start
	# and __xt_ctors_end in .data, walked before main. The link appends each
	# object's .CRT$XCU entries to it, after the program's own, in link order.
	# rbx and rsi are callee-saved under the Microsoft ABI.
	lea	rbx, [rip + __xt_ctors_start]
	lea	rsi, [rip + __xt_ctors_end]
.Lctors:
	cmp	rbx, rsi
	jae	.Lctors_done
	call	qword ptr [rbx]
	add	rbx, 8
	jmp	.Lctors
.Lctors_done:
	# argc/argv (bug 143): the runtime parses GetCommandLineA once; rdi is
	# callee-saved under the Microsoft ABI, so it carries argc across the
	# second call. main(int argc, char **argv) takes them in ecx and rdx.
	call	_xt_argc
	mov	edi, eax
	call	_xt_argv_table
	mov	rdx, rax
	mov	ecx, edi
	call	main
	# Before exit runs the atexit handlers, wait for a GPU opening on another
	# thread (#1283, #1376). rdi is callee-saved: it carries main's status.
	mov	edi, eax
	call	_xtc_exit_wait
	# main's return value is the exit status, arg0 in ecx under the Microsoft
	# ABI. ucrt's exit, not kernel32's ExitProcess (#151): it runs what
	# atexit registered (C handlers, C++ static destructors) and flushes the
	# C library's streams, then ends the process.
	mov	ecx, edi
	call	exit
	hlt				# unreachable; faults loudly if exit returns

# atexit for C code in a program (#151). ucrtbase exports no atexit: mingw
# and MSVC define it in their start-up objects, which an xcc link does not
# take. In a program it registers with the process's table through ucrt's
# _crt_atexit, which takes and returns the same as atexit; exit runs that
# table. A DLL's link has no crt-win64.s, so no atexit.
	.globl	atexit
atexit:
	jmp	_crt_atexit
