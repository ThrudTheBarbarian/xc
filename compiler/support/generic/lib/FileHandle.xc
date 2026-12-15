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

// FileHandle.xc — an open file, read and written at offsets:
//
//     FileHandle* f = FileHandle.open(path, FILE_READ | FILE_WRITE | FILE_CREATE);
//     f.writeAt((u64)0, bytes, n);
//     f.sync();                        // on the disk when this returns
//     i64 got = f.readAt((u64)4096, buf, (u32)512);
//     f.close();
//
// There is no shared cursor: every read and write names its offset (pread
// and pwrite), so several readers can use one handle. Each handle owns its
// descriptor, so as many can be open as the operating system allows. sync()
// returns once the data and the size are on the disk itself: F_FULLFSYNC on
// Apple's systems (whose fsync stops at the drive's cache), fsync elsewhere,
// FlushFileBuffers on Windows. The path operations a store needs are on
// Directory: move (an atomic rename that replaces the target), sync (makes a
// rename or a create in a directory durable), list and remove; a directory
// is made with Files.createDirectory.
#import "Foundation.xc"

// The hosted targets: arm64 (macOS, iOS, Linux, Android), x86_64, win64, and
// wasm32: in a browser, the Origin Private File System, from a worker (the
// worker run loop through JSPI, or, in a browser without JSPI, through the
// file-system worker the loader starts; on the page's own thread, which
// cannot block, open fails with FILE_ERR_ACCESS), and under node, files
// under the working directory. On wasm32 one writer
// holds a file at a time, across the browser's tabs too (FILE_ERR_BUSY for
// another), two handles on one path in one program share it, and sync() is
// OPFS's flush. The Atari ST, xt6502 and arm9 targets have none.
#if ARCH_6502 || ARCH_m68k || OS_xtos
#error "FileHandle: arm64, x86_64, win64 and wasm32 only"
#endif

#define FILE_READ 1
#define FILE_WRITE 2
#define FILE_CREATE 4
#define FILE_EXCLUSIVE 8
#define FILE_TRUNCATE 16

// error(): why the last call failed, the same on every target (lastError()
// is the operating system's own number, which differs between them).
#define FILE_ERR_NONE 0
#define FILE_ERR_NOT_FOUND 1
#define FILE_ERR_EXISTS 2
#define FILE_ERR_BUSY 3
#define FILE_ERR_NO_SPACE 4
#define FILE_ERR_ACCESS 5
#define FILE_ERR_INVALID 6
#define FILE_ERR_OTHER 7

#if OS_windows
u8* CreateFileA(u8* path, u32 access, u32 share, u8* security, u32 disposition, u32 flags, u8* tmpl);
i32 ReadFile(u8* h, u8* buf, u32 n, u32* got, u8* overlapped);
i32 WriteFile(u8* h, u8* buf, u32 n, u32* put, u8* overlapped);
i32 GetFileSizeEx(u8* h, i64* size);
i32 SetFilePointerEx(u8* h, i64 to, i64* now, u32 method);
i32 SetEndOfFile(u8* h);
i32 FlushFileBuffers(u8* h);
i32 CloseHandle(u8* h);
u32 GetLastError(void);
#define _FH_HAVE 1
#elif ARCH_wasm32
// The loader's file layer (imports.xcfs): a handle >= 1, or a FILE_ERR_
// number negated; offsets and lengths as f64, exact to 2^53.
#package xcfs
extern i32 _xcfs_open(u8* path, u32 mode);
extern i32 _xcfs_read(i32 h, u8* buf, u32 n, f64 offset);
extern i32 _xcfs_write(i32 h, u8* buf, u32 n, f64 offset);
extern f64 _xcfs_size(i32 h);
extern i32 _xcfs_truncate(i32 h, f64 length);
extern i32 _xcfs_sync(i32 h);
extern void _xcfs_close(i32 h);
#define _FH_WASM 1
#elif ARCH_arm64 || ARCH_x86_64
// open and fcntl are variadic in C (and on Darwin arm64 a variadic argument
// goes on the stack, so they must be declared so).
i32 open(u8* path, i32 flags, ...);
i32 fcntl(i32 fd, i32 cmd, ...);
i64 pread(i32 fd, u8* buf, u64 n, i64 offset);
i64 pwrite(i32 fd, u8* buf, u64 n, i64 offset);
i64 lseek(i32 fd, i64 offset, i32 whence);
i32 ftruncate(i32 fd, i64 length);
i32 fsync(i32 fd);
i32 close(i32 fd);
#if OS_macos || OS_ios
i32* __error(void);
#define _FH_ERRNO (*__error())
#define _FH_O_CREAT 0x200
#define _FH_O_TRUNC 0x400
#define _FH_O_EXCL 0x800
#define _FH_O_CLOEXEC 0x1000000
#define _FH_F_FULLFSYNC 51
#elif OS_android
i32* __errno(void);
#define _FH_ERRNO (*__errno())
#define _FH_O_CREAT 0x40
#define _FH_O_TRUNC 0x200
#define _FH_O_EXCL 0x80
#define _FH_O_CLOEXEC 0x80000
#else
i32* __errno_location(void);
#define _FH_ERRNO (*__errno_location())
#define _FH_O_CREAT 0x40
#define _FH_O_TRUNC 0x200
#define _FH_O_EXCL 0x80
#define _FH_O_CLOEXEC 0x80000
#endif
#define _FH_EINTR 4
#define _FH_HAVE 1
// Outside the class, whose open and close methods would take the names.
i32 _fh_openFd(u8* path, i32 flags)
    {
    return open(path, flags, (i32)$1A4);                    // 0644
    }
void _fh_closeFd(i32 fd)
    {
    close(fd);
    }
#endif

// The error of the last FileHandle.open that failed (FileHandle.openError).
i32 _fhOpenErr;

class FileHandle
    {
#if OS_windows
    u8* _h;
#else
    i32 _fd;
#endif
    bool _open;
    i32 _err;

    void init(void)
        {
#if OS_windows
        _h = (u8*)0;
#else
        _fd = (i32)-1;
#endif
        _open = false;
        _err = (i32)0;
        }

    // The file at path, opened as mode says (FILE_READ, FILE_WRITE, or both;
    // FILE_CREATE makes a missing file, with FILE_EXCLUSIVE only a missing
    // one; FILE_TRUNCATE empties it). 0 when it cannot be opened.
    static FileHandle* open(String* path, u32 mode)
        {
        FileHandle* f = new FileHandle();
        if (!f._openPath(path, mode))
            {
            _fhOpenErr = f._err;
            return (FileHandle*)0;
            }
        _fhOpenErr = (i32)0;
        return f;
        }

    bool _openPath(String* path, u32 mode)
        {
        bool rd = (mode & (u32)FILE_READ) != (u32)0;
        bool wr = (mode & (u32)FILE_WRITE) != (u32)0;
        bool cr = (mode & (u32)FILE_CREATE) != (u32)0;
        bool ex = (mode & (u32)FILE_EXCLUSIVE) != (u32)0;
        bool tr = (mode & (u32)FILE_TRUNCATE) != (u32)0;
        if (!rd && !wr)
            rd = true;
#if OS_windows
        u32 access = (rd ? (u32)$80000000 : (u32)0) | (wr ? (u32)$40000000 : (u32)0);
        // Shared for reading, writing and deleting, so another handle on
        // the file, and a rename over it, still work.
        u32 share = (u32)7;
        u32 disp = (u32)3;                                   // OPEN_EXISTING
        if (cr && ex)
            disp = (u32)1;                                   // CREATE_NEW
        else if (cr && tr)
            disp = (u32)2;                                   // CREATE_ALWAYS
        else if (cr)
            disp = (u32)4;                                   // OPEN_ALWAYS
        else if (tr)
            disp = (u32)5;                                   // TRUNCATE_EXISTING
        u8* h = CreateFileA(path.cString(), access, share, (u8*)0, disp, (u32)$80, (u8*)0);
        if (h == (u8*)-1)
            {
            _err = (i32)GetLastError();
            return false;
            }
        _h = h;
        _open = true;
        return true;
#elif _FH_HAVE
        i32 flags = rd && wr ? (i32)2 : (wr ? (i32)1 : (i32)0);
        if (cr)
            flags = flags | (i32)_FH_O_CREAT;
        if (cr && ex)
            flags = flags | (i32)_FH_O_EXCL;
        if (tr)
            flags = flags | (i32)_FH_O_TRUNC;
        flags = flags | (i32)_FH_O_CLOEXEC;
        i32 fd = _fh_openFd(path.cString(), flags);
        if (fd < (i32)0)
            {
            _err = _FH_ERRNO;
            return false;
            }
        _fd = fd;
        _open = true;
        return true;
#elif _FH_WASM
        u32 m = mode;
        if (!rd && !wr)
            m = m | (u32)FILE_READ;
        i32 h = _xcfs_open(path.cString(), m);
        if (h < (i32)0)
            {
            _err = (i32)0 - h;
            return false;
            }
        _fd = h;
        _open = true;
        return true;
#else
        return false;
#endif
        }

    bool isOpen(void)
        {
        return _open;
        }

    // The operating system's error number for the last call that failed
    // (errno, or GetLastError on Windows; on wasm32 the FILE_ERR_ number
    // itself); 0 when none has.
    i32 lastError(void)
        {
        return _err;
        }

    // Why the last call failed, as one of the FILE_ERR_ codes, the same on
    // every target. FileHandle.open's failures are FileHandle.openError().
    u32 error(void)
        {
        return FileHandle.portableError(_err);
        }

    // The error of the last FileHandle.open that returned 0.
    static u32 openError(void)
        {
        return FileHandle.portableError(_fhOpenErr);
        }

    // An operating system error number as a FILE_ERR_ code.
    static u32 portableError(i32 e)
        {
        if (e == (i32)0)
            return (u32)FILE_ERR_NONE;
#if _FH_WASM
        // the file layer answers FILE_ERR_ numbers already
        if (e > (i32)0 && e <= (i32)FILE_ERR_OTHER)
            return (u32)e;
#elif OS_windows
        if (e == (i32)2 || e == (i32)3)                      // FILE_NOT_FOUND, PATH_NOT_FOUND
            return (u32)FILE_ERR_NOT_FOUND;
        if (e == (i32)80 || e == (i32)183)                   // FILE_EXISTS, ALREADY_EXISTS
            return (u32)FILE_ERR_EXISTS;
        if (e == (i32)32 || e == (i32)33)                    // SHARING_ / LOCK_VIOLATION
            return (u32)FILE_ERR_BUSY;
        if (e == (i32)39 || e == (i32)112)                   // HANDLE_DISK_FULL, DISK_FULL
            return (u32)FILE_ERR_NO_SPACE;
        if (e == (i32)5)                                     // ACCESS_DENIED
            return (u32)FILE_ERR_ACCESS;
        if (e == (i32)87 || e == (i32)123 || e == (i32)6)    // INVALID_PARAMETER, _NAME, _HANDLE
            return (u32)FILE_ERR_INVALID;
#else
        // errno: these numbers are the same on Darwin, Linux and Android.
        if (e == (i32)2 || e == (i32)20)                     // ENOENT, ENOTDIR
            return (u32)FILE_ERR_NOT_FOUND;
        if (e == (i32)17)                                    // EEXIST
            return (u32)FILE_ERR_EXISTS;
        if (e == (i32)16 || e == (i32)26)                    // EBUSY, ETXTBSY
            return (u32)FILE_ERR_BUSY;
        if (e == (i32)28 || e == (i32)122 || e == (i32)69)   // ENOSPC, EDQUOT (Linux, Darwin)
            return (u32)FILE_ERR_NO_SPACE;
        if (e == (i32)13 || e == (i32)1 || e == (i32)30)     // EACCES, EPERM, EROFS
            return (u32)FILE_ERR_ACCESS;
        if (e == (i32)22 || e == (i32)21 || e == (i32)9)     // EINVAL, EISDIR, EBADF
            return (u32)FILE_ERR_INVALID;
#endif
        return (u32)FILE_ERR_OTHER;
        }

    // Up to n bytes from offset into buf: the count read, 0 at the end of
    // the file, -1 on an error.
    i64 readAt(u64 offset, u8* buf, u32 n)
        {
        if (!_open)
            return (i64)-1;
#if OS_windows
        u8 ov[32];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            ov[i] = (u8)0;
        *(u32*)&ov[16] = (u32)(offset & (u64)$FFFFFFFF);
        *(u32*)&ov[20] = (u32)(offset >> (u64)32);
        u32 got = (u32)0;
        if (ReadFile(_h, buf, n, &got, &ov[0]) == (i32)0)
            {
            u32 e = GetLastError();
            if (e == (u32)38)                                // ERROR_HANDLE_EOF
                return (i64)0;
            _err = (i32)e;
            return (i64)-1;
            }
        return (i64)got;
#elif _FH_HAVE
        while (true)
            {
            i64 got = pread(_fd, buf, (u64)n, (i64)offset);
            if (got >= (i64)0)
                return got;
            _err = _FH_ERRNO;
            if (_err != (i32)_FH_EINTR)
                return (i64)-1;
            }
        return (i64)-1;
#elif _FH_WASM
        i32 got = _xcfs_read(_fd, buf, n, (f64)offset);
        if (got < (i32)0)
            {
            _err = (i32)0 - got;
            return (i64)-1;
            }
        return (i64)got;
#else
        return (i64)-1;
#endif
        }

    // All n bytes of buf at offset (the file grows to take them): n, or -1
    // on an error. A short write is carried on until all of it is written.
    i64 writeAt(u64 offset, u8* buf, u32 n)
        {
        if (!_open)
            return (i64)-1;
        u32 done = (u32)0;
        while (done < n)
            {
#if OS_windows
            u8 ov[32];
            for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
                ov[i] = (u8)0;
            u64 at = offset + (u64)done;
            *(u32*)&ov[16] = (u32)(at & (u64)$FFFFFFFF);
            *(u32*)&ov[20] = (u32)(at >> (u64)32);
            u32 put = (u32)0;
            if (WriteFile(_h, &buf[done], n - done, &put, &ov[0]) == (i32)0)
                {
                _err = (i32)GetLastError();
                return (i64)-1;
                }
            if (put == (u32)0)
                return (i64)-1;
            done = done + put;
#elif _FH_HAVE
            i64 put = pwrite(_fd, &buf[done], (u64)(n - done), (i64)(offset + (u64)done));
            if (put < (i64)0)
                {
                _err = _FH_ERRNO;
                if (_err == (i32)_FH_EINTR)
                    continue;
                return (i64)-1;
                }
            if (put == (i64)0)
                return (i64)-1;
            done = done + (u32)put;
#elif _FH_WASM
            i32 put = _xcfs_write(_fd, &buf[done], n - done, (f64)(offset + (u64)done));
            if (put <= (i32)0)
                {
                _err = put < (i32)0 ? (i32)0 - put : (i32)FILE_ERR_OTHER;
                return (i64)-1;
                }
            done = done + (u32)put;
#else
            return (i64)-1;
#endif
            }
        return (i64)n;
        }

    // Up to n bytes from offset, as a Data (shorter at the end of the file;
    // empty past it); 0 on an error.
    Data* readDataAt(u64 offset, u32 n)
        {
        u8* buf = new u8[n > (u32)0 ? n : (u32)1];
        u32 have = (u32)0;
        while (have < n)
            {
            i64 got = readAt(offset + (u64)have, &buf[have], n - have);
            if (got < (i64)0)
                {
                delete buf;
                return (Data*)0;
                }
            if (got == (i64)0)
                break;
            have = have + (u32)got;
            }
        Data* d = Data.withBytes(buf, have);
        delete buf;
        return d;
        }

    bool writeDataAt(u64 offset, Data* data)
        {
        if (data == (Data*)0)
            return false;
        u32 n = data.length();
        if (n == (u32)0)
            return true;
        return writeAt(offset, data.bytes(), n) == (i64)n;
        }

    // The file's length in bytes, -1 on an error.
    i64 length(void)
        {
        if (!_open)
            return (i64)-1;
#if OS_windows
        i64 size = (i64)0;
        if (GetFileSizeEx(_h, &size) == (i32)0)
            {
            _err = (i32)GetLastError();
            return (i64)-1;
            }
        return size;
#elif _FH_HAVE
        // The end, by lseek: reads and writes never use the cursor it moves.
        i64 end = lseek(_fd, (i64)0, (i32)2);                // SEEK_END
        if (end < (i64)0)
            _err = _FH_ERRNO;
        return end;
#elif _FH_WASM
        f64 sz = _xcfs_size(_fd);
        if (sz < (f64)0)
            {
            _err = (i32)((f64)0 - sz);
            return (i64)-1;
            }
        return (i64)sz;
#else
        return (i64)-1;
#endif
        }

    // The file cut to length bytes, or extended with zeros to it.
    bool truncate(u64 length)
        {
        if (!_open)
            return false;
#if OS_windows
        if (SetFilePointerEx(_h, (i64)length, (i64*)0, (u32)0) == (i32)0 || SetEndOfFile(_h) == (i32)0)
            {
            _err = (i32)GetLastError();
            return false;
            }
        return true;
#elif _FH_HAVE
        while (ftruncate(_fd, (i64)length) != (i32)0)
            {
            _err = _FH_ERRNO;
            if (_err != (i32)_FH_EINTR)
                return false;
            }
        return true;
#elif _FH_WASM
        i32 r = _xcfs_truncate(_fd, (f64)length);
        if (r < (i32)0)
            {
            _err = (i32)0 - r;
            return false;
            }
        return true;
#else
        return false;
#endif
        }

    // Returns once what was written, and the file's size, are on the disk.
    bool sync(void)
        {
        if (!_open)
            return false;
#if OS_windows
        if (FlushFileBuffers(_h) == (i32)0)
            {
            _err = (i32)GetLastError();
            return false;
            }
        return true;
#elif OS_macos || OS_ios
        // Darwin's fsync reaches the drive but not past its cache; F_FULLFSYNC
        // asks the drive to write that too. A file system without it (some
        // network ones) falls back to fsync.
        if (fcntl(_fd, (i32)_FH_F_FULLFSYNC, (i32)0) == (i32)0)
            return true;
        if (fsync(_fd) == (i32)0)
            return true;
        _err = _FH_ERRNO;
        return false;
#elif _FH_HAVE
        while (fsync(_fd) != (i32)0)
            {
            _err = _FH_ERRNO;
            if (_err != (i32)_FH_EINTR)
                return false;
            }
        return true;
#elif _FH_WASM
        i32 r = _xcfs_sync(_fd);
        if (r < (i32)0)
            {
            _err = (i32)0 - r;
            return false;
            }
        return true;
#else
        return false;
#endif
        }

    // Closes the file; closing it again does nothing.
    void close(void)
        {
        if (!_open)
            return;
        _open = false;
#if OS_windows
        CloseHandle(_h);
        _h = (u8*)0;
#elif _FH_HAVE
        _fh_closeFd(_fd);
        _fd = (i32)-1;
#elif _FH_WASM
        _xcfs_close(_fd);
        _fd = (i32)-1;
#endif
        }

    void dealloc(void)
        {
        close();
        }
    }
