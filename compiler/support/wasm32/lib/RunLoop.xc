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

// RunLoop.xc — the wasm32 form: timers on the page's (or Node's) own event
// loop, through the `browser` package. Shadows the generic file, with the
// same surface, so code that schedules work needs no #if:
//
//     RunLoop* main = RunLoop.main();
//     main.post(block void(void) { … });                           // soon, in order
//     main.after((u32)500, block void(void) { … });                // once, in 500 ms
//     Timer* t = main.every((u32)1000, block void(void) { … });    // until t.cancel()
//     main.run();                                                  // returns at once here
//
// A page's thread cannot block, so nothing waits: after, every and post hand
// the block to the host's setTimeout / setInterval, and it runs from the
// host's event loop once the code running now returns (main, or another
// callback), as Url.fetch's and WebSocket's deliveries do. So run() and
// runPending() return at once, and stop() cancels every timer and posted
// block still waiting, which lets Node exit. The clock is MonotonicClock.xc's
// (performance.now()).

#import "Foundation.xc"
#import "Map.xc"
#import "Number.xc"
#import "MonotonicClock.xc"

#package browser
extern void _b_timer_start(u32 token, u32 ms, u32 repeat);
extern void _b_timer_cancel(u32 token);
// The loader's entry point (#1811): the answers that came while main was
// waiting on the GPU or a file, run now; how many. Called only when
// _b_entry_waiting says some wait, from where they may run.
extern u32 _b_entry_waiting(void);
extern u32 _b_entry_point(void);

// Microseconds on the monotonic clock, as the native file has it.
i64 _runloop_now_us(void)
    {
    return MonotonicClock.monotonicNanos() / (i64)1000;
    }

// The timers the host holds, by token, until they finish or are cancelled.
Map* _runloop_timers = (Map*)0;
u32 _runloop_next = (u32)1;

// A scheduled block. `cancel` stops it; a one-shot timer that has fired is
// finished and cancelling it does nothing.
class Timer
    {
    block _fire void(void);
    u32 _token;
    bool _repeat;
    bool _cancelled;
    bool _done;

    void cancel(void)
        {
        if (_cancelled || _done)
            return;
        _cancelled = true;
        _b_timer_cancel(_token);
        _runloop_timers.remove((Hashable*)Number.with(_token));
        }

    bool isCancelled(void)
        {
        return _cancelled;
        }
    }

// Created on first use and never released.
RunLoop* _runloop_main = (RunLoop*)0;

class RunLoop
    {
    void init(void)
        {
        if (_runloop_timers == (Map*)0)
            _runloop_timers = new Map();
        }

    // The page's run loop. There is one: the host's.
    static RunLoop* main(void)
        {
        if (_runloop_main == (RunLoop*)0)
            _runloop_main = new RunLoop();
        return _runloop_main;
        }

    // Queue `work` to run from the host's event loop, after what runs now,
    // in the order posted.
    void post(block work void(void))
        {
        _schedule((u32)0, false, work);
        }

    // The native loop's hook for a UI toolkit's own loop. The host's event
    // loop is the only one here, so there is nothing to wake.
    void setWakeHook(block hook void(void), bool hasHook)
        {
        return;
        }

    // Run `work` once, `ms` milliseconds from now.
    Timer* after(u32 ms, block work void(void))
        {
        return _schedule(ms, false, work);
        }

    // Run `work` every `ms` milliseconds, starting `ms` from now, until the
    // timer is cancelled.
    Timer* every(u32 ms, block work void(void))
        {
        return _schedule(ms, true, work);
        }

    // Returns at once: the host's event loop runs the blocks once the code
    // running now returns.
    void run(void)
        {
        return;
        }

    // Nothing is queued on this side to run; the host runs each block. Where
    // main runs under JSPI (it uses the GPU or waits on files), the answers
    // that came while it waited are held until it reaches a point like this
    // one (or the end of a par block), and run here (#1811): a main that
    // never returns calls this to take them. Answers how many ran.
    u32 runPending(void)
        {
        if (_b_entry_waiting() == (u32)0)
            return (u32)0;
        return _b_entry_point();
        }

    // Cancel every timer and posted block still waiting.
    void stop(void)
        {
        Array* ts = _runloop_timers.allValues();
        for (u32 i = (u32)0; i < ts.count(); i = i + (u32)1)
            ((Timer*)ts.get(i)).cancel();
        }

    Timer* _schedule(u32 ms, bool repeat, block work void(void))
        {
        Timer* t = new Timer();
        t._fire = work;
        t._token = _runloop_next;
        t._repeat = repeat;
        _runloop_next = _runloop_next + (u32)1;
        _runloop_timers.set((Hashable*)Number.with(t._token), (Object*)t);
        _b_timer_start(t._token, ms, repeat ? (u32)1 : (u32)0);
        return t;
        }
    }

// The host's timer fired (the loader's `browser` package). A one-shot timer
// is finished before its block runs, so the block may schedule again.
extern void _xt_timer_fire(u32 token)
    {
    Timer* t = _runloop_timers == (Map*)0 ? (Timer*)0 : (Timer*)_runloop_timers.get((Hashable*)Number.with(token));
    if (t == (Timer*)0 || t._cancelled)
        return;
    if (!t._repeat)
        {
        t._done = true;
        _runloop_timers.remove((Hashable*)Number.with(token));
        }
    block f void(void) = t._fire;
    f();
    }
