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

// Files.xc — whole-file I/O on the host.
// =================================================================
//
// Any host with the `_xt_file_*` primitives — arm64 and x86-64 both have
// them. `FILE.xc` in the platform directories
// covers CONSOLE streams — stdout, and a stdin stubbed to EOF — because that is
// all a corpus fixture needs. A compiler written in xtc needs to open the file
// it was asked to compile, which is a different job (private:docs/Design/self-hosting.md
// M4).
//
// It is layered on the host C runtime (support/<arch>/runtime/, e.g. arm64's
// libxt.c or x86-64's sys-linux.s), the same
// way Time and Math already are: the primitives are plain C functions with
// standardized `_xt_` names, and because libxt is linked as a static archive a
// program that never touches a file pulls none of it in.
//
// Files are integer HANDLES rather than host pointers, so nothing here has to
// name a 64-bit FILE*. Eight may be open at once — a compiler driver's budget,
// not a server's.
//
// The class is `Files`, not `File`, because macOS filesystems are
// case-insensitive: a `File.xc` beside the existing `FILE.xc` is the SAME FILE
// here and two different ones on Linux, which is the kind of difference that
// only shows up on someone else's machine.
//
// Usage:
//   String* src = Files.readText(String.withCString("prog.xc"));
//   if (src == 0) { ... }              // missing / unreadable — NOT empty
//
// Not portable to the other targets yet: xt6502 has no filesystem, and x86_64 /
// win64 have no libxt.c of their own. When they get one this class moves to a
// shared layer rather than being copied.

#import "Foundation.xc"
// A system call given an array a GPU run kept on its device (#15, its pages
// no-access until the host touches them) fails with EFAULT instead of
// faulting into the par runtime, which would bring it back. So a buffer is
// read once at each end, through the C library, before it is handed to one:
// a read faults like any other host access and brings the array back first.
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
pointer memchr(pointer s, i32 c, u64 n);
#endif

// Host primitives — standardised `_xt_` names, provided per host; see
// support/arm64/runtime/libxt.c and support/x86_64/runtime/sys-linux.s.
i32 _xt_file_open(u8* path, u8* mode);
i32 _xt_file_read(i32 handle, u8* buf, u32 n);
i32 _xt_file_write(i32 handle, u8* buf, u32 n);
void _xt_file_close(i32 handle);
i32 _xt_file_size(u8* path);
i32 _xt_mkdir(u8* path);
i32 _xt_file_exists(u8* path);
i32 _xt_file_exists_exact(u8* path);
i32 _xt_file_chmod_exec(u8* path);

#if ARCH_wasm32
// wasm32 (#1808): opening, a path's size, whether it exists and mkdir go to
// the host's _xt_hf_ calls. In a browser's worker run loop, files are the
// Origin Private File System's, which opens only by waiting: there the
// _wait forms suspend (JSPI), when the host says the program may wait here
// (main's own frame, not already waiting); elsewhere (node, the file-system
// worker, a page's thread, a callback) the plain forms answer at once.
i32 _xt_hf_can_wait(void);
i32 _xt_hf_open(u8* path, u8* mode);
i32 _xt_hf_size(u8* path);
i32 _xt_hf_exists(u8* path);
i32 _xt_hf_exists_exact(u8* path);
i32 _xt_hf_mkdir(u8* path);
i32 _xt_hf_open_wait(u8* path, u8* mode);
i32 _xt_hf_size_wait(u8* path);
i32 _xt_hf_exists_wait(u8* path);
i32 _xt_hf_mkdir_wait(u8* path);

i32 _xt_file_open(u8* path, u8* mode)
    {
    if (_xt_hf_can_wait() != 0)
        return _xt_hf_open_wait(path, mode);
    return _xt_hf_open(path, mode);
    }

i32 _xt_file_size(u8* path)
    {
    if (_xt_hf_can_wait() != 0)
        return _xt_hf_size_wait(path);
    return _xt_hf_size(path);
    }

i32 _xt_file_exists(u8* path)
    {
    if (_xt_hf_can_wait() != 0)
        return _xt_hf_exists_wait(path);
    return _xt_hf_exists(path);
    }

// OPFS's names are exact: there, the same question as exists.
i32 _xt_file_exists_exact(u8* path)
    {
    if (_xt_hf_can_wait() != 0)
        return _xt_hf_exists_wait(path);
    return _xt_hf_exists_exact(path);
    }

i32 _xt_mkdir(u8* path)
    {
    if (_xt_hf_can_wait() != 0)
        return _xt_hf_mkdir_wait(path);
    return _xt_hf_mkdir(path);
    }
#endif

class Files
    {
    u8 _unused; // no instances: every entry point is static

    void init(void)
        {
        _unused = (u8)0;
        }

    // ── Whole-file reads ─────────────────────────────────────────
    // The whole file as a String, or NULL when it cannot be read. An empty file
    // yields an EMPTY STRING, not null — "missing" and "empty" are different
    // answers and a caller usually cares which one it got.
    static String* readText(String* path)
        {
        if (path == 0)
            return (String*)0;
        Data* d = Files.readData(path);
        if (d == (Data*)0)
            return (String*)0;
        // withBytes copies and adds the NUL that a byte count does not imply —
        // the file's own bytes may contain one.
        return String.withBytes(d.bytes(), d.length());
        }

    static Data* readData(String* path)
        {
        if (path == 0)
            return (Data*)0;
        i32 h = _xt_file_open(path.cString(), (u8*)"rb");
        if (h < (i32)0)
            return (Data*)0;

        // Read to END OF FILE, not to the size the file reports: /proc and /sys
        // files (and pipes) report no size at all (-1) or 0 and still have
        // content, and this returned null or empty for them (/proc/cpuinfo, for
        // -mnative). The size is only the first guess; a regular file is still
        // one read. Only a file that cannot be OPENED is unreadable.
        //
        // The bytes are read straight into the Data returned, so its buffer is
        // the only copy: stored into a `secret:` variable it is wiped when
        // freed, and no other copy is left in freed memory (#2154). A buffer
        // outgrown is wiped before it goes; on a read error the bytes read so
        // far are wiped and the Data freed.
        i32 size = _xt_file_size(path.cString());
        u32 cap = size > (i32)0 ? (u32)size + (u32)1 : (u32)4096;
        Data* d = Data.withLength(cap);
        u32 len = (u32)0;
        while (true)
            {
            if (len == cap)
                {
                u32 ncap = cap * (u32)2;
                Data* nd = Data.withLength(ncap);
                u8* from = d.bytes();
                u8* to = nd.bytes();
                for (u32 i = (u32)0; i < len; i = i + (u32)1)
                    to[i] = from[i];
                Memory.wipe((pointer)from, (u64)len);
                d = nd;
                cap = ncap;
                }
            u8* at = d.bytes();
            i32 got = _xt_file_read(h, &at[len], cap - len);
            if (got < (i32)0)
                {
                _xt_file_close(h);
                Memory.wipe((pointer)d.bytes(), (u64)len);
                return (Data*)0;
                }
            if (got == (i32)0)
                break;
            len = len + (u32)got;
            }
        _xt_file_close(h);
        d.setLength(len);   // truncates: the bytes stay as read
        return d;
        }

    // ── Whole-file writes ────────────────────────────────────────
    // True only when EVERY byte was written: a short write is a failure, not a
    // partial success for whoever reads the file next to discover.
    static bool writeText(String* path, String* text)
        {
        if (path == 0 || text == 0)
            return false;
        i32 h = _xt_file_open(path.cString(), (u8*)"wb");
        if (h < (i32)0)
            return false;
        u32 n = text.byteLength();
        i32 put = (n > (u32)0) ? _xt_file_write(h, text.cString(), n) : (i32)0;
        _xt_file_close(h);
        return put == (i32)n;
        }

    // Mark the file executable (0755). A linker that cannot do this leaves an
    // output nobody can run.
    static bool setExecutable(String* path)
        {
        return _xt_file_chmod_exec(path.cString()) != (i32)0;
        }

    static bool writeData(String* path, Data* data)
        {
        if (path == 0 || data == 0)
            return false;
        i32 h = _xt_file_open(path.cString(), (u8*)"wb");
        if (h < (i32)0)
            return false;
        u32 n = data.length();
        u8* p = data.bytes();
        // Data over an array a GPU run kept on its device: back first (#15).
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (n > (u32)0)
            {
            memchr((pointer)p, (i32)0, (u64)1);
            memchr((pointer)(p + (n - (u32)1)), (i32)0, (u64)1);
            }
#endif
        i32 put = (n > (u32)0) ? _xt_file_write(h, data.bytes(), n) : (i32)0;
        _xt_file_close(h);
        return put == (i32)n;
        }

    static bool appendText(String* path, String* text)
        {
        if (path == 0 || text == 0)
            return false;
        i32 h = _xt_file_open(path.cString(), (u8*)"ab");
        if (h < (i32)0)
            return false;
        u32 n = text.byteLength();
        i32 put = (n > (u32)0) ? _xt_file_write(h, text.cString(), n) : (i32)0;
        _xt_file_close(h);
        return put == (i32)n;
        }

    // ── Queries ──────────────────────────────────────────────────
    // Create a directory, tolerating one that is already there. The caller that
    // needs this is a compiler writing a cache under $HOME on a machine that has
    // never run it — so "already exists" is success, not a clash.
    //
    // The answer is whether the directory is there afterwards: the hosts'
    // _xt_mkdir do not agree on what they return (1 for done on arm64, 0 on
    // x86-64 Linux and win64), and the call's own result read as the answer
    // turned it upside down on the latter (#719).
    static bool createDirectory(String* path)
        {
        if (path == 0 || path.byteLength() == (u32)0)
            return false;
        _xt_mkdir(path.cString());
        return exists(path);
        }

    static bool exists(String* path)
        {
        if (path == 0)
            return false;
        return _xt_file_exists(path.cString()) != (i32)0;
        }

    // Does this path exist with EXACTLY this spelling?
    //
    // `exists` asks the filesystem, and macOS filesystems are case-preserving
    // but case-INSENSITIVE: exists("Sort.xc") is true when the file is really
    // named sort.xc. Anything resolving a name the user typed — an #import, a
    // library lookup — has to ask this instead, or it silently opens a
    // different file than the one that was named.
    static bool existsExact(String* path)
        {
        if (path == 0)
            return false;
        return _xt_file_exists_exact(path.cString()) != (i32)0;
        }

    // Bytes, or -1 when the file cannot be opened.
    static i32 size(String* path)
        {
        if (path == 0)
            return (i32)-1;
        return _xt_file_size(path.cString());
        }
    }
