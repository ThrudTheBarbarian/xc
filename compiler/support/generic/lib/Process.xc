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

// Process.xc — the command line, and the exit status.
// =================================================================
//
// Any host with the `_xt_` process primitives, alongside Files.xc, and for the
// same reason: a
// compiler written in xtc has to see the arguments it was invoked with and to
// fail with a non-zero status (private:docs/Design/self-hosting.md M4).
//
// An xtc `main` takes no parameters, so argc/argv are captured on the C side by
// a constructor — Darwin and glibc both pass (argc, argv, envp) to constructors,
// which is what makes this work without changing the generated entry point.

#import "Foundation.xc"

// Host primitives — standardised `_xt_` names, provided per host; see
// support/arm64/runtime/libxt.c and support/x86_64/runtime/sys-linux.s.
i32 _xt_argc(void);
u8* _xt_argv(i32 index);
void _xt_exit(i32 code);
#if OS_windows
// The runtime's wait for a GPU opening on another thread (#1376): on Windows
// _exit ends the process through the DLLs' detach, which can hang while the
// warm-up thread is inside the driver.
void _xtc_exit_wait(void);
#endif

// Starting another program (Process.run): POSIX spawn where there is one.
#if OS_macos || OS_linux
i32 posix_spawnp(i32* pid, u8* file, pointer actions, pointer attrs, pointer argv, pointer envp);
i32 waitpid(i32 pid, i32* status, i32 options);
i32 fcntl(i32 fd, i32 cmd, ...);
#if OS_darwin
pointer* _NSGetEnviron(void);
#else
// __environ, not environ: a static musl program's start-up stores the
// environment in __environ (crt-linux.s), and a use of environ pulled
// in musl's own, never set, so the program started had none. glibc exports
// both.
extern pointer __environ;
#endif
#define _PROCESS_CAN_SPAWN 1
#endif

class Process
    {
    u8 _unused; // no instances: every entry point is static

    void init(void)
        {
        _unused = (u8)0;
        }

    // Every argument INCLUDING argv[0], as Strings.
    static Array* arguments(void)
        {
        i32 n = _xt_argc();
        u32 count = (n > (i32)0) ? (u32)n : (u32)0;
        Array* out = Array.withCapacity(count);
        for (u32 i = (u32)0; i < count; i = i + (u32)1)
            out.add((Object*)String.withCString(_xt_argv((i32)i)));
        return out;
        }

    static u32 argumentCount(void)
        {
        i32 n = _xt_argc();
        return (n > (i32)0) ? (u32)n : (u32)0;
        }

    // The i'th argument, or an EMPTY String when there is none — a caller that
    // forgot to check the count gets "" rather than a null dereference.
    static String* argument(u32 i)
        {
        return String.withCString(_xt_argv((i32)i));
        }

    // Run another program and wait for it to finish. `path` is looked up on
    // PATH when it has no '/'; `args` are its arguments (Strings), not
    // counting its own name. Its exit status, or 128 + the signal that ended
    // it, or -1 when it could not be started. The child inherits this
    // process's environment, standard input, output and error.
    //
    // macOS and Linux. Elsewhere (iOS, Windows, the web and the small
    // targets) it starts nothing and returns -1.
    static i32 run(String* path, Array* args)
        {
#if _PROCESS_CAN_SPAWN
        u32 n = args == (Array*)0 ? (u32)0 : args.count();
        pointer* argv = new pointer[n + (u32)2];
        Array* keep = new Array();          // the Strings whose bytes argv points at
        keep.add((Object*)path);
        argv[0] = (pointer)path.cString();
        for (u32 i = (u32)0; i < n; i++)
            {
            String* a = (String*)args.get(i);
            keep.add((Object*)a);
            argv[i + (u32)1] = (pointer)a.cString();
            }
        argv[n + (u32)1] = (pointer)0;
#if OS_darwin
        pointer envp = *_NSGetEnviron();
#else
        pointer envp = __environ;
#endif
        i32 pid = (i32)0;
        i32 rc = posix_spawnp(&pid, path.cString(), (pointer)0, (pointer)0, (pointer)argv, envp);
        delete argv;
        if (rc != (i32)0)
            return (i32)-1;
        i32 status = (i32)0;
        while (waitpid(pid, &status, (i32)0) < (i32)0)
            {
            }
        i32 sig = status & (i32)$7F;
        if (sig != (i32)0)
            return (i32)128 + sig;
        return (status >> (i32)8) & (i32)$FF;
#else
        return (i32)-1;
#endif
        }

    // Start another program without waiting for it, handing it one open
    // descriptor `inheritFd` (kept open across the exec; the caller closes
    // its own copy). Returns its pid, or -1 when it could not be started.
    // macOS and Linux only; elsewhere -1.
    static i32 spawn(String* path, Array* args, i32 inheritFd)
        {
#if _PROCESS_CAN_SPAWN
        u32 n = args == (Array*)0 ? (u32)0 : args.count();
        pointer* argv = new pointer[n + (u32)2];
        Array* keep = new Array();          // the Strings whose bytes argv points at
        keep.add((Object*)path);
        argv[0] = (pointer)path.cString();
        for (u32 i = (u32)0; i < n; i++)
            {
            String* a = (String*)args.get(i);
            keep.add((Object*)a);
            argv[i + (u32)1] = (pointer)a.cString();
            }
        argv[n + (u32)1] = (pointer)0;
#if OS_darwin
        pointer envp = *_NSGetEnviron();
#else
        pointer envp = __environ;
#endif
        if (inheritFd >= (i32)0)
            fcntl(inheritFd, (i32)2, (i32)0);                               // F_SETFD, clear FD_CLOEXEC
        i32 pid = (i32)0;
        i32 rc = posix_spawnp(&pid, path.cString(), (pointer)0, (pointer)0, (pointer)argv, envp);
        if (inheritFd >= (i32)0)
            fcntl(inheritFd, (i32)2, (i32)1);
        delete argv;
        if (rc != (i32)0)
            return (i32)-1;
        return pid;
#else
        return (i32)-1;
#endif
        }

    // Terminate now with this status. Nothing after it runs, including ARC
    // releases and defer blocks — it is `_exit`, not a return from main.
    static void exit(i32 code)
        {
#if OS_windows
        _xtc_exit_wait();
#endif
        _xt_exit(code);
        }
    }
