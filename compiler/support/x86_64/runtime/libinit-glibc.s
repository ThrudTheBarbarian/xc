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
# libinit-glibc.s — runs a glibc shared library's load-time constructors when
# the loader initialises it. The drivers link it into a library whose module
# has a constructor table (__xt_ctors_start .. __xt_ctors_end), as
# dllmain-win64.s on win64, and as an arm64 Linux library's init array runs
# its table.
#
# Under glibc, malloc and thread-local storage are ready before the loader
# initialises any library, so a library's constructors need nothing the
# program's start-up code sets up, and the library imports nothing that only
# a program defines: it runs the same way when the program's own link named
# it, when it is loaded later (a plugin, Plugin.load), and when a program
# that xcc did not build loads it. The loader initialises a library after the
# libraries it needs, so the tables run in dependency order, before the
# program's own constructors and main. (A musl library hands its table to the
# program instead, libinit-linux.s: musl's malloc needs what _start stores.)
#
# The writer points DT_INIT_ARRAY at __xt_init_array_start ..
# __xt_init_array_end. The loader calls the entry with argc, argv and envp;
# they are not used.
	.text
__xt_lib_run:
	push	rbx			# entered with rsp%16 == 8; two pushes and
	push	r12			#   eight bytes leave it 16-aligned
	sub	rsp, 8
	lea	rbx, [rip + __xt_ctors_start]
	lea	r12, [rip + __xt_ctors_end]
.Lrun:
	cmp	rbx, r12
	jae	.Ldone
	call	qword ptr [rbx]
	add	rbx, 8
	jmp	.Lrun
.Ldone:
	add	rsp, 8
	pop	r12
	pop	rbx
	ret

	.data
	.p2align	3, 0x0
__xt_init_array_start:
	.quad	__xt_lib_run
__xt_init_array_end:
