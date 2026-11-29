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

// rtmain-arm9.c — the SOURCE of support/arm9/runtime/rtmain-arm9.s: the
// program entry. The loader calls main(argc, argv); it records the arguments
// and calls the program's xtc entry, renamed xt_main by the driver. Linked into
// a program only, never a library (which has no entry, and cannot import
// xt_main: the loader loads a program's libraries before the program).
// Compiled with rt-arm9.c's flags.

extern int xt_main(void);
void _xt_capture_args(int, char**);
int main(int argc, char** argv)
    {
    _xt_capture_args(argc, argv);
    return xt_main();
    }
