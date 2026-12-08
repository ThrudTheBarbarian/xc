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

// MonotonicClock.xc — the host's monotonic clock.
//
//     i64 t0 = MonotonicClock.monotonicNanos();
//     … work …
//     i64 took = MonotonicClock.monotonicNanos() - t0;     // nanoseconds
//
// Nanoseconds from an origin the host chooses (usually its boot); only the
// difference between two readings means anything. Changing the wall clock
// does not move it. RunLoop's timers run on it. The wall clock (Date) is
// #1050's.
//
// Sources: clock_gettime(CLOCK_MONOTONIC) on Linux, Android, macOS and iOS;
// QueryPerformanceCounter on Windows; performance.now() on wasm32, through
// the loader's clock_gettime.

#if ARCH_6502 || ARCH_m68k || OS_xtos
#error "MonotonicClock: no monotonic clock on this target (arm64, x86_64, win64, android or wasm32)"
#endif

#if OS_windows
i32 QueryPerformanceCounter(i64* count);
i32 QueryPerformanceFrequency(i64* perSecond);
#else
struct _ClockTimespec { i64 sec; i64 nsec; }
i32 clock_gettime(i32 clock, pointer ts);
#endif

class MonotonicClock
    {
    // Nanoseconds on the host's monotonic clock.
    static i64 monotonicNanos(void)
        {
#if OS_windows
        // The performance counter: GetTickCount64 moves in 15.6 ms steps.
        i64 c = (i64)0;
        i64 f = (i64)1;
        QueryPerformanceCounter(&c);
        QueryPerformanceFrequency(&f);
        return (c / f) * (i64)1000000000 + (c % f) * (i64)1000000000 / f;
#else
        _ClockTimespec ts;
#if ARCH_x86_64 || OS_linux || OS_android
        clock_gettime((i32)1, (pointer)&ts);     // CLOCK_MONOTONIC on Linux
#else
        clock_gettime((i32)6, (pointer)&ts);     // CLOCK_MONOTONIC on Darwin (the wasm32 loader takes any)
#endif
        return ts.sec * (i64)1000000000 + ts.nsec;
#endif
        }
    }
