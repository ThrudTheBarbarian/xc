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
// SharedBuffer.xc — a region of memory that goes from one process to another
// in an IPC message without being copied (private:docs/Design/ipc.md §10).
//
//     SharedBuffer* b = SharedBuffer.withLength(n);   // writable in the creator
//     u8* p = b.bytes();  u64 len = b.length();
//     worker.digest(b, block void(String* d, Error* e) { ... });
//     // b is now empty: bytes() is null, length() is 0
//
// Sending transfers: the sender's buffer is emptied, and the receiver's is
// read-only (writing to it faults). `copy()` gives a writable buffer with the
// same bytes, to keep or change. A SharedBuffer travels only in an IPC
// message: a plain `Coder.archive` of one gives an archive that does not
// decode.
//
// On macOS the receiver takes its own copy-on-write snapshot of each region
// before anything reads it, so a sender that kept another mapping cannot
// change what the receiver checked (ipc.md §10: lowering the region's
// maximum protection does not close that, an alias made first still writes).
// The snapshot costs a few microseconds whatever the size; pages are copied
// only if the sender writes to them later.
//
// On Linux a buffer is a memfd from the start. Sending seals it against
// shrinking, growing and writing (or seals a copy, when the sender kept a
// writable mapping that stops the seal) and passes the descriptor; the
// receiver maps it read-only only if those seals are on it, so nothing can
// change what it checked, and no copy is made.

#import "Foundation.xc"
#import "Coder.xc"

#if OS_macos
extern u32 mach_task_self_;
i32 mach_vm_allocate(u32 task, u64* addr, u64 size, i32 flags);
i32 mach_vm_deallocate(u32 task, u64 addr, u64 size);
i32 mach_vm_protect(u32 task, u64 addr, u64 size, i32 setMaximum, i32 prot);
i32 mach_vm_copy(u32 task, u64 src, u64 size, u64 dst);
i32 getpagesize(void);
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
i32 munmap(pointer addr, u64 len);
i32 shm_open(u8* name, i32 oflag, u32 mode);
i32 shm_unlink(u8* name);
i32 ftruncate(i32 fd, i64 length);
i32 fstat(i32 fd, pointer buf);
i32 close(i32 fd);
i32 getpid(void);
#elif OS_windows
pointer VirtualAlloc(pointer addr, u64 size, u32 type, u32 protect);
i32 VirtualFree(pointer addr, u64 size, u32 type);
i32 VirtualProtect(pointer addr, u64 size, u32 protect, u32* old);
pointer CreateFileMappingW(pointer file, pointer sa, u32 protect, u32 sizeHigh, u32 sizeLow, u16* name);
pointer MapViewOfFile(pointer section, u32 access, u32 offHigh, u32 offLow, u64 n);
i32 UnmapViewOfFile(pointer view);
u64 VirtualQuery(pointer addr, pointer info, u64 n);
i32 DuplicateHandle(pointer fromProcess, pointer h, pointer toProcess, pointer* out, u32 access, i32 inherit, u32 options);
i32 CloseHandle(pointer h);
pointer GetCurrentProcess(void);
pointer memcpy(pointer dst, pointer src, u64 n);
#elif ARCH_wasm32
// On the web a buffer is bytes in the program's own heap while it is held,
// and a buffer in the host's keeping (SharedArrayBuffer where cross-origin
// isolation allows, a transferable ArrayBuffer otherwise) while it travels
// in a message: IPCWeb.xc sends the host's buffer as a postMessage
// transferable, and bytes() copies it into the heap once. See IPCWeb.xc.
#package xcipc
extern i32 _x_shb_new(u32 n);
extern i32 _x_shb_put(i32 id, u8* p, u32 n);
extern i32 _x_shb_get(i32 id, u8* p, u32 n);
extern void _x_shb_free(i32 id);
#else
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
i32 munmap(pointer addr, u64 len);
i32 mprotect(pointer addr, u64 len, i32 prot);
i32 getpagesize(void);
#if OS_linux && !OS_android
#define _SHB_MEMFD 1
// memfd_create by number (319 on x86-64, 279 on arm64): not every C library
// a program links has the function.
i64 syscall(i64 number, ...);   // variadic, as C declares it
i32 fcntl(i32 fd, i32 cmd, ...);
i32 ftruncate(i32 fd, i64 length);
i64 lseek(i32 fd, i64 offset, i32 whence);
i32 close(i32 fd);
#if ARCH_x86_64
#define _SHB_SYS_MEMFD 319
#else
#define _SHB_SYS_MEMFD 279
#endif
#define _SHB_SEALS 14               // F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_WRITE
#endif
#if OS_android
#define _SHB_ASHMEM 1
// ASharedMemory (libandroid.so, API 26): a buffer is a shared-memory
// descriptor, passed between processes as a parcel file descriptor. Its
// protection can only be reduced, and only for later mappings: sending
// unmaps ours, and a copy goes when another mapping of the region is left.
i32 ASharedMemory_create(u8* name, u64 size);
u64 ASharedMemory_getSize(i32 fd);
i32 ASharedMemory_setProt(i32 fd, i32 prot);
i32 open(u8* path, i32 flags, ...);
i32 read(i32 fd, u8* buf, i32 len);
i32 close(i32 fd);
#endif
#if OS_ios
#define _SHB_DARWIN_SHM 1
// POSIX shared memory on iOS (IPCIos.xc): a buffer that travels to another
// process is a shared memory object, its descriptor sent with SCM_RIGHTS.
i32 fcntl(i32 fd, i32 cmd, ...);
i32 shm_open(u8* name, i32 oflag, u32 mode);
i32 shm_unlink(u8* name);
i32 ftruncate(i32 fd, i64 length);
i32 fstat(i32 fd, pointer buf);
i32 close(i32 fd);
i32 getpid(void);
#endif
#if _SHB_MEMFD || _SHB_ASHMEM || _SHB_DARWIN_SHM
#define _SHB_FD 1
#endif
#endif
pointer memcpy(pointer dst, pointer src, u64 n);

class SharedBuffer;

// The buffers a message being written carries, in the order its records
// name them: Coder's context while IPC archives a call or a reply.
class IPCOutbox
    {
    Array* buffers;

    void init(void)
        {
        buffers = new Array();
        }

    u32 add(SharedBuffer* b)
        {
        buffers.add((Object*)b);
        return buffers.count() - (u32)1;
        }
    }

// The buffers a message that arrived carries: each is taken once, by the
// record that names it; any left over go with the message.
class IPCInbox
    {
    Array* buffers;
    Data* _taken;

    static IPCInbox* with(Array* bs)
        {
        IPCInbox* i = new IPCInbox();
        i.buffers = bs != (Array*)0 ? bs : new Array();
        i._taken = Data.withLength(i.buffers.count());
        return i;
        }

    SharedBuffer* take(u32 at)
        {
        if (at >= buffers.count() || _taken.bytes()[at] != (u8)0)
            return (SharedBuffer*)0;
        _taken.bytes()[at] = (u8)1;
        return (SharedBuffer*)buffers.get(at);
        }
    }

class SharedBuffer <SecureCodable>
    {
    u8* _bytes;      // the region, page-aligned; null when empty
    u64 _length;     // the bytes the program asked for
    u64 _size;       // the region's size, whole pages
    bool _readOnly;  // a received buffer
    i32 _fd1;        // Linux: the memfd behind the region, + 1 (0: none)
    pointer _sec;    // Windows: the section behind the region (null: none)
#if ARCH_wasm32
    i32 _hid;        // the host's buffer (xcipc) when the bytes are there, not in the heap
#endif
    bool _secret;    // a secret (#1605): locked, kept out of dumps, wiped when let go
    bool _sealed;    // a read-only region that cannot be written (a sealed memfd): nothing to wipe
    bool _xpc;       // macOS: mapped from xpc_shmem, snapshotted or copied at decode

    // Registers the hook that finds a SharedBuffer stored into a secret:
    // home of another static type (Data.xc's _xtSecretMarkObject).
    void init(void)
        {
        _xtSecretMarkMore = &SharedBuffer._secretMarkObject;
        }

    // A writable buffer of `n` bytes, zero-filled; empty when the system
    // has no memory for it.
    static SharedBuffer* withLength(u64 n)
        {
        SharedBuffer* b = new SharedBuffer();
        if (n == (u64)0)
            return b;
#if ARCH_wasm32
        // The program's own heap; the host's buffer is made when it is sent
        // (_takeHandle).
        if (n > (u64)2147483647)
            return b;
        u8* hp = new u8[(u32)n];
        if (hp == (u8*)0)
            return b;
        b._bytes = hp;
        b._length = n;
        b._size = n;
        return b;
#else
        u64 size = SharedBuffer._pages(n);
#if _SHB_MEMFD
        i32 fd = SharedBuffer._memfd(size);
        if (fd >= (i32)0)
            {
            pointer m = mmap((pointer)0, size, (i32)3, (i32)1, fd, (i64)0);   // PROT_READ|PROT_WRITE, MAP_SHARED
            if ((i64)m != (i64)0 - (i64)1)
                {
                b._bytes = (u8*)m;
                b._length = n;
                b._size = size;
                b._fd1 = fd + (i32)1;
                return b;
                }
            close(fd);
            }
#endif
#if _SHB_ASHMEM
        i32 afd = ASharedMemory_create((u8*)"xc-shared", size);
        if (afd >= (i32)0)
            {
            pointer am = mmap((pointer)0, size, (i32)3, (i32)1, afd, (i64)0);   // PROT_READ|PROT_WRITE, MAP_SHARED
            if ((i64)am != (i64)0 - (i64)1)
                {
                b._bytes = (u8*)am;
                b._length = n;
                b._size = size;
                b._fd1 = afd + (i32)1;
                return b;
                }
            close(afd);
            }
#endif
#if OS_windows
        // A section of the paging file, so the region can go to another
        // process as a handle, uncopied (IPCWin.xc).
        pointer sec = CreateFileMappingW((pointer)(i64)-1, (pointer)0, (u32)4, (u32)(size >> (u64)32), (u32)size, (u16*)0);   // PAGE_READWRITE
        if (sec != (pointer)0)
            {
            pointer v = MapViewOfFile(sec, (u32)2, (u32)0, (u32)0, size);    // FILE_MAP_WRITE
            if (v != (pointer)0)
                {
                b._bytes = (u8*)v;
                b._length = n;
                b._size = size;
                b._sec = sec;
                return b;
                }
            CloseHandle(sec);
            }
#endif
        u8* p = SharedBuffer._map(size);
        if (p == (u8*)0)
            return b;
        b._bytes = p;
        b._length = n;
        b._size = size;
        return b;
#endif
        }

    // A writable secret buffer of `n` zeroed bytes (#1605): its pages are
    // locked in memory and, where the system allows it, left out of core
    // dumps, and it is wiped when it is let go.
    static SharedBuffer* _secretWithLength(u64 n)
        {
        SharedBuffer* b = new SharedBuffer();
        b._secret = true;
        if (n == (u64)0)
            return b;
        u64 size = SharedBuffer._pages(n);
        u8* p = SharedBuffer._map(size);
        if (p == (u8*)0)
            return b;
        b._bytes = p;
        b._length = n;
        b._size = size;
        Memory.lockSecret((pointer)p, size);
        return b;
        }

    // `secret:` (#1605): a SharedBuffer stored into a `secret:` variable or
    // field is marked here (also by encodeSecret). A writable buffer has its
    // pages locked where they are, before the program writes the plaintext
    // into it (they were zeroed by the kernel); a received read-only buffer
    // is locked as it stands, and a sealed region has nothing left to wipe.
    // Registered with Data.xc's _xtSecretMarkObject too, for a secret home
    // of another static type.
    static void _secretMark(SharedBuffer* b)
        {
        if (b == (SharedBuffer*)0)
            return;
        b._asSecret();
        }

    static void _secretMarkObject(Object* o)
        {
        SharedBuffer* b = (SharedBuffer* ?)o;
        if (b != (SharedBuffer*)0)
            SharedBuffer._secretMark(b);
        }

    // Whether b's region is secret storage (#1605). Static, so the class's
    // layout is unchanged.
    static bool _isSecret(SharedBuffer* b)
        {
        return b != (SharedBuffer*)0 && b._secret;
        }

    // The buffer itself, secret: a writable one is locked in place; a macOS
    // shared mapping (xpc_shmem) is copied straight into secret storage,
    // wiped as the last writable holder and dropped; any other received
    // read-only region is locked as it is (and wiped when it is let go,
    // unless it is sealed and cannot be written).
    void _asSecret(void)
        {
        if (_secret)
            return;
        _secret = true;
        if (_bytes == (u8*)0)
            return;
        if (_xpc)
            {
            SharedBuffer* s = SharedBuffer._secretWithLength(_length);
            if (s._bytes != (u8*)0 && _length != (u64)0)
                memcpy((pointer)s._bytes, (pointer)_bytes, _length);
            // The shared mapping is wiped through this process's own view,
            // when that view can write (it was read-only if the sender's
            // was); then dropped.
            if (SharedBuffer._protectWrite(_bytes, _size))
                Memory.wipe((pointer)_bytes, (u64)_length);
            SharedBuffer._unmap(_bytes, _size);
            _xpc = false;
            _bytes = s._bytes;
            _size = s._size;
            _length = s._length;
            s._bytes = (u8*)0;
            s._size = (u64)0;
            s._length = (u64)0;
            _fd1 = (i32)0;
            _sealed = false;
            _readOnly = true;
            SharedBuffer._protectRead(_bytes, _size);
            return;
            }
        Memory.lockSecret((pointer)_bytes, _size);
        }

    // The bytes; null for an empty buffer (one that was sent, or of length 0).
    // On the web a received buffer's bytes are copied into the program's heap
    // the first time they are asked for, and the heap's copy is what it reads.
    u8* bytes(void)
        {
#if ARCH_wasm32
        if (_bytes == (u8*)0 && _hid != (i32)0 && _length != (u64)0)
            {
            u8* p = new u8[(u32)_length];
            if (p != (u8*)0 && _x_shb_get(_hid, p, (u32)_length) == (i32)0)
                _bytes = p;
            else
                delete p;
            }
#endif
        return _bytes;
        }

    u64 length(void)
        {
        return _length;
        }

    // A received buffer: its bytes can be read and not written.
    bool isReadOnly(void)
        {
        return _readOnly;
        }

    // A writable buffer with the same bytes, which nobody else sees.
    SharedBuffer* copy(void)
        {
        if (_secret)
            {
            SharedBuffer* b = SharedBuffer._secretWithLength(_length);
            if (_length != (u64)0 && b._bytes != (u8*)0)
                memcpy((pointer)b._bytes, (pointer)_bytes, _length);
            return b;
            }
        SharedBuffer* b = SharedBuffer.withLength(_length);
#if ARCH_wasm32
        u8* src = bytes();
        if (_length != (u64)0 && src != (u8*)0 && b._bytes != (u8*)0)
            memcpy((pointer)b._bytes, (pointer)src, _length);
        return b;
#else
        if (_length != (u64)0 && b._bytes != (u8*)0)
            {
#if OS_macos
            mach_vm_copy(mach_task_self_, (u64)(pointer)_bytes, _size, (u64)(pointer)b._bytes);
#else
            memcpy((pointer)b._bytes, (pointer)_bytes, _length);
#endif
            }
        return b;
#endif
        }

    // The same as copy(): a writable private copy (ipc.md §10's name).
    SharedBuffer* mutableCopy(void)
        {
        return copy();
        }

    void dealloc(void)
        {
#if ARCH_wasm32
        if (_bytes != (u8*)0)
            delete _bytes;
        _bytes = (u8*)0;
        if (_hid != (i32)0)
            _x_shb_free(_hid);
        _hid = (i32)0;
        return;
#else
        if (_secret && _bytes != (u8*)0)
            {
            if (!_sealed)
                {
                // The last holder wipes: a region made read-only for the
                // receiver is writable again for the wipe.
                if (SharedBuffer._protectWrite(_bytes, _size))
                    Memory.wipe((pointer)_bytes, (u64)_length);
                }
            Memory.unlockSecret((pointer)_bytes, _size);
            }
#if OS_windows
        if (_sec != (pointer)0)
            {
            if (_bytes != (u8*)0)
                UnmapViewOfFile((pointer)_bytes);
            CloseHandle(_sec);
            _sec = (pointer)0;
            _bytes = (u8*)0;
            }
#endif
        if (_bytes != (u8*)0)
            SharedBuffer._unmap(_bytes, _size);
        _bytes = (u8*)0;
#if _SHB_FD
        if (_fd1 > (i32)0)
            close(_fd1 - (i32)1);
        _fd1 = (i32)0;
#endif
#endif
        }

    // ── Sending ─────────────────────────────────────────────────────────────

    // The record names the region by its index among the message's buffers
    // (IPCOutbox); the region itself goes beside the message.
    void encodeWithCoder(Coder* c)
        {
        IPCOutbox* box = (IPCOutbox* ?)c.context();
        u32 at = (u32)$FFFFFFFF;
        if (box != (IPCOutbox*)0)
            at = box.add(self);
        c.encodeU32(at, "desc");
        c.encodeU64(_length, "length");
        }

    void initWithCoder(Coder* c)
        {
        IPCInbox* box = (IPCInbox* ?)c.context();
        u32 at = c.decodeU32("desc");
        u64 len = c.decodeU64("length");
        if (box == (IPCInbox*)0 || at == (u32)$FFFFFFFF)
            {
            c._fail("a SharedBuffer", "desc", " travels only in an IPC message");
            return;
            }
        SharedBuffer* r = box.take(at);
        if (r == (SharedBuffer*)0)
            {
            c._fail("a SharedBuffer", "desc", " names no region of the message, or one already used");
            return;
            }
        if (len > r._size)
            {
            c._fail("a SharedBuffer", "length", " is longer than its region");
            return;
            }
#if _SHB_ASHMEM
        // An empty buffer travels as one page (ASharedMemory has no
        // zero-size region): no bytes to read, so the mapping goes.
        if (len == (u64)0 && r._bytes != (u8*)0)
            {
            SharedBuffer._unmap(r._bytes, r._size);
            r._bytes = (u8*)0;
            r._size = (u64)0;
            }
#endif
        bool sec = false;
#if !ARCH_6502
        sec = c.decodeBool("$secret");
#endif
#if OS_macos
        if (r._xpc)
            r._resolveXpc(sec);
#endif
#if !ARCH_6502
        if (sec)
            r._asSecret();
#endif
        _bytes = r._bytes;
        _size = r._size;
        _length = len;
        _readOnly = true;
        _fd1 = r._fd1;
        _secret = r._secret;
        _sealed = r._sealed;
        r._fd1 = (i32)0;
        _sec = r._sec;
        r._sec = (pointer)0;
#if ARCH_wasm32
        _hid = r._hid;
        r._hid = (i32)0;
#endif
        r._secret = false;
        r._sealed = false;
        r._bytes = (u8*)0;
        r._size = (u64)0;
        r._length = (u64)0;
        }

    // The buffer the receiver gets in this process (the in-process
    // transport): the region moves to it, read-only, and this one is empty.
    SharedBuffer* _moved(void)
        {
        SharedBuffer* r = new SharedBuffer();
        r._bytes = _bytes;
        r._size = _size;
        r._length = _length;
        r._readOnly = true;
        r._fd1 = _fd1;
        r._secret = _secret;
        r._sealed = _sealed;
        _fd1 = (i32)0;
        r._sec = _sec;
        _sec = (pointer)0;
#if ARCH_wasm32
        r._hid = _hid;
        _hid = (i32)0;
#endif
        _secret = false;            // r is the holder now: it wipes when let go
        _sealed = false;
        if (r._bytes != (u8*)0)
            SharedBuffer._protectRead(r._bytes, r._size);
        _bytes = (u8*)0;            // the region is r's now: not unmapped
        _length = (u64)0;
        _size = (u64)0;
        return r;
        }

    // A region another image handed over as its own (the plugin boundary of
    // plugin-abi.md §4): this image's now, read-only, as _moved leaves it.
    // Null when it is not a region (one with base null and a size, or a
    // length past its size: unmapped).
    static SharedBuffer* _fromRegion(u8* base, u64 size, u64 length)
        {
        if (length > size || (base == (u8*)0 && size != (u64)0))
            {
            if (base != (u8*)0)
                SharedBuffer._unmap(base, size);
            return (SharedBuffer*)0;
            }
        SharedBuffer* r = new SharedBuffer();
        r._bytes = base;
        r._size = size;
        r._length = length;
        r._readOnly = true;
        if (base != (u8*)0)
            SharedBuffer._protectRead(base, size);
        return r;
        }

    // The region handed to another image (the plugin boundary): the pages
    // with their size and length, and this buffer is empty after -- the
    // receiver owns them and protects them read-only (_fromRegion).
    u8* _takeRegion(u64* size, u64* length)
        {
        u8* p = _bytes;
        *size = _size;
        *length = _length;
        if (_secret && p != (u8*)0)
            Memory.unlockSecret((pointer)p, _size);      // the receiver locks its own view
        _bytes = (u8*)0;
        _size = (u64)0;
        _length = (u64)0;
        _secret = false;
        _sealed = false;
#if _SHB_FD
        if (_fd1 > (i32)0)
            close(_fd1 - (i32)1);
        _fd1 = (i32)0;
#endif
        return p;
        }

    // Sent: the region now belongs to the message.
    void _empty(void)
        {
#if ARCH_wasm32
        if (_bytes != (u8*)0)
            delete _bytes;
        _bytes = (u8*)0;
        _length = (u64)0;
        _size = (u64)0;
        _hid = (i32)0;              // the host's buffer, if one was taken, went with the message
        return;
#else
        if (_secret && _bytes != (u8*)0)
            Memory.unlockSecret((pointer)_bytes, _size);     // the receiver's view locks itself
#if OS_windows
        if (_sec != (pointer)0)
            {
            if (_bytes != (u8*)0)
                UnmapViewOfFile((pointer)_bytes);
            CloseHandle(_sec);
            _sec = (pointer)0;
            _bytes = (u8*)0;
            }
#endif
        if (_bytes != (u8*)0)
            SharedBuffer._unmap(_bytes, _size);
        _bytes = (u8*)0;
        _length = (u64)0;
        _size = (u64)0;
        _secret = false;
        _sealed = false;
#if _SHB_FD
        if (_fd1 > (i32)0)
            close(_fd1 - (i32)1);
        _fd1 = (i32)0;
#endif
#endif
        }

#if ARCH_wasm32
    // A buffer the transport received, as a host buffer (IPCWeb.xc): the
    // bytes stay there until bytes() copies them into the heap, and are
    // read-only to this program.
    static SharedBuffer* _fromHandle(i32 hid, u64 len)
        {
        SharedBuffer* r = new SharedBuffer();
        r._hid = hid;
        r._length = len;
        r._size = len;
        r._readOnly = true;
        return r;
        }

    // For sending: the host's buffer holding this buffer's bytes, which the
    // message takes, and this buffer emptied. A received buffer forwards the
    // host's buffer it holds; one made here is copied into a new host buffer.
    // 0 when no host buffer could be made.
    i32 _takeHandle(void)
        {
        i32 hid = _hid;
        if (hid == (i32)0)
            {
            hid = _x_shb_new((u32)_length);
            if (hid > (i32)0 && _length != (u64)0)
                {
                u8* src = bytes();
                if (src == (u8*)0 || _x_shb_put(hid, src, (u32)_length) != (i32)0)
                    {
                    _x_shb_free(hid);
                    hid = (i32)0;
                    }
                }
            }
        _empty();
        return hid;
        }
#endif

#if _SHB_MEMFD
    // A memfd of `size` bytes that can be sealed, close-on-exec; -1 when
    // the system has none.
    static i32 _memfd(u64 size)
        {
        i32 fd = (i32)syscall((i64)_SHB_SYS_MEMFD, (pointer)"xc-shared", (i64)3);   // MFD_CLOEXEC | MFD_ALLOW_SEALING
        if (fd < (i32)0)
            return (i32)-1;
        if (ftruncate(fd, (i64)size) != (i32)0)
            {
            close(fd);
            return (i32)-1;
            }
        return fd;
        }

    // A sealed memfd holding `len` bytes from `p`; -1 when none can be made.
    // A secret copy (`sec`) has its pages locked while it is written.
    static i32 _sealedCopy(u8* p, u64 len, bool sec)
        {
        u64 size = len == (u64)0 ? (u64)0 : SharedBuffer._pages(len);
        i32 fd = SharedBuffer._memfd(size);
        if (fd < (i32)0)
            return (i32)-1;
        if (size != (u64)0)
            {
            pointer m = mmap((pointer)0, size, (i32)3, (i32)1, fd, (i64)0);
            if ((i64)m == (i64)0 - (i64)1)
                {
                close(fd);
                return (i32)-1;
                }
            if (sec)
                Memory.lockSecret(m, size);
            memcpy(m, (pointer)p, len);
            if (sec)
                Memory.unlockSecret(m, size);
            munmap(m, size);
            }
        if (fcntl(fd, (i32)1033, (i32)_SHB_SEALS) != (i32)0)               // F_ADD_SEALS
            {
            close(fd);
            return (i32)-1;
            }
        return fd;
        }

    // For sending: a descriptor for a sealed memfd holding this buffer's
    // bytes, which the caller owns, and this buffer emptied. The buffer's own
    // memfd is sealed when nothing else here can write it; a writable
    // mapping the program kept stops the seal, and then a sealed copy goes.
    // -1 when no memfd can be made.
    i32 _takeFd(void)
        {
        i32 fd = (i32)-1;
        if (_fd1 > (i32)0 && _bytes != (u8*)0)
            {
            u8* p = _bytes;
            u64 size = _size;
            bool sec = _secret;
            i32 own = _fd1 - (i32)1;
            _fd1 = (i32)0;
            if (sec)
                Memory.unlockSecret((pointer)p, size);
            munmap((pointer)p, size);
            _bytes = (u8*)0;
            if (fcntl(own, (i32)1033, (i32)_SHB_SEALS) == (i32)0)          // F_ADD_SEALS
                fd = own;
            else
                {
                // Another writable mapping (an alias) is left: send a copy.
                pointer m = mmap((pointer)0, size, (i32)1, (i32)1, own, (i64)0);
                if ((i64)m != (i64)0 - (i64)1)
                    {
                    fd = SharedBuffer._sealedCopy((u8*)m, _length, sec);
                    munmap(m, size);
                    }
                close(own);
                }
            }
        else
            fd = SharedBuffer._sealedCopy(_bytes, _bytes == (u8*)0 ? (u64)0 : _length, _secret);
        _empty();
        return fd;
        }

    // A received memfd (this process owns `fd`): mapped read-only when it
    // is sealed against shrinking, growing and writing, so nothing can
    // change it; null, and the descriptor closed, when it is not. The
    // descriptor stays with the buffer, so sending it on passes the same
    // region to the next process without a copy.
    static SharedBuffer* _fromFd(i32 fd)
        {
        i32 seals = fcntl(fd, (i32)1034);                                   // F_GET_SEALS
        if (seals < (i32)0 || (seals & (i32)_SHB_SEALS) != (i32)_SHB_SEALS)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        i64 size = lseek(fd, (i64)0, (i32)2);                               // SEEK_END
        if (size < (i64)0)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        SharedBuffer* r = new SharedBuffer();
        r._readOnly = true;
        r._sealed = true;       // seals are on it: nothing can write it, nothing to wipe
        r._fd1 = fd + (i32)1;
        if (size > (i64)0)
            {
            pointer m = mmap((pointer)0, (u64)size, (i32)1, (i32)1, fd, (i64)0);   // PROT_READ, MAP_SHARED
            if ((i64)m == (i64)0 - (i64)1)
                {
                r._fd1 = (i32)0;
                close(fd);
                return (SharedBuffer*)0;
                }
            r._bytes = (u8*)m;
            r._size = (u64)size;
            r._length = (u64)size;
            }
        return r;
        }
#endif

#if _SHB_ASHMEM
    // A shared-memory region of `size` bytes; -1 when the system has none.
    static i32 _ashmem(u64 size)
        {
        return ASharedMemory_create((u8*)"xc-shared", size);
        }

    // A read-only-protected region holding `len` bytes from `p`; -1 when
    // none can be made. An empty buffer takes one page (the record's length
    // is 0, and the receiver drops the mapping). A secret copy has its pages
    // locked while it is written.
    static i32 _sealedCopy(u8* p, u64 len, bool sec)
        {
        u64 size = len == (u64)0 ? (u64)4096 : SharedBuffer._pages(len);
        i32 fd = SharedBuffer._ashmem(size);
        if (fd < (i32)0)
            return (i32)-1;
        pointer m = mmap((pointer)0, size, (i32)3, (i32)1, fd, (i64)0);
        if ((i64)m == (i64)0 - (i64)1)
            {
            close(fd);
            return (i32)-1;
            }
        if (sec)
            Memory.lockSecret(m, size);
        if (len != (u64)0)
            memcpy(m, (pointer)p, len);
        if (sec)
            Memory.unlockSecret(m, size);
        munmap(m, size);
        if (ASharedMemory_setProt(fd, (i32)1) != (i32)0)                 // PROT_READ only from now on
            {
            close(fd);
            return (i32)-1;
            }
        return fd;
        }

    // Whether a mapping of some SharedBuffer region is still in this process
    // after one buffer's own was unmapped: an alias the program kept (mremap
    // of the same pages), or another buffer's mapping. Existing mappings are
    // not changed by ASharedMemory_setProt, so any of them means the region
    // cannot go as it is; a copy does. Every region is created under the name
    // "xc-shared", which is what /proc/self/maps shows for it. When the maps
    // cannot be read, a copy is sent.
    static bool _otherMap(void)
        {
        i32 f = open((u8*)"/proc/self/maps", (i32)0);
        if (f < (i32)0)
            return true;
        u8 w[9];
        u32 wn = (u32)0;
        u8 buf[4096];
        bool found = false;
        while (!found)
            {
            i32 n = read(f, &buf[0], (i32)4096);
            if (n <= (i32)0)
                break;
            for (i32 i = (i32)0; i < n && !found; i++)
                {
                u8 c = buf[i];
                if (wn < (u32)9)
                    {
                    w[wn] = c;
                    wn++;
                    }
                else
                    {
                    for (u32 k = (u32)0; k < (u32)8; k++)
                        w[k] = w[k + (u32)1];
                    w[8] = c;
                    }
                if (wn == (u32)9 && w[0] == (u8)'x' && w[1] == (u8)'c'
                    && w[2] == (u8)'-' && w[3] == (u8)'s' && w[4] == (u8)'h'
                    && w[5] == (u8)'a' && w[6] == (u8)'r' && w[7] == (u8)'e'
                    && w[8] == (u8)'d')
                    found = true;
                }
            }
        close(f);
        return found;
        }

    // For sending: a descriptor for a read-only-protected region holding
    // this buffer's bytes, which the caller owns, and this buffer emptied.
    // The buffer's own region goes as it is when its only mapping was ours
    // (unmapped first: the protection applies to later mappings only); a
    // mapping the program kept means a copy goes instead. -1 when none can be
    // made.
    i32 _takeFd(void)
        {
        i32 fd = (i32)-1;
        if (_fd1 > (i32)0 && _bytes != (u8*)0)
            {
            u8* p = _bytes;
            u64 size = _size;
            bool sec = _secret;
            i32 own = _fd1 - (i32)1;
            _fd1 = (i32)0;
            if (sec)
                Memory.unlockSecret((pointer)p, size);
            munmap((pointer)p, size);
            _bytes = (u8*)0;
            if (!SharedBuffer._otherMap() && ASharedMemory_setProt(own, (i32)1) == (i32)0)
                fd = own;
            else
                {
                pointer m = mmap((pointer)0, size, (i32)1, (i32)1, own, (i64)0);   // PROT_READ, to copy from
                if ((i64)m != (i64)0 - (i64)1)
                    {
                    fd = SharedBuffer._sealedCopy((u8*)m, _length, sec);
                    munmap(m, size);
                    }
                close(own);
                }
            }
        else
            fd = SharedBuffer._sealedCopy(_bytes, _bytes == (u8*)0 ? (u64)0 : _length, _secret);
        _empty();
        return fd;
        }

    // A received shared-memory descriptor (this process owns `fd`): mapped
    // read-only when its protection is read-only, so nothing can change it;
    // null, and the descriptor closed, when it is not. The descriptor stays
    // with the buffer, so sending it on passes the same region on without a
    // copy.
    static SharedBuffer* _fromFd(i32 fd)
        {
        if (fd < (i32)0)
            return (SharedBuffer*)0;
        u64 size = ASharedMemory_getSize(fd);
        if (size == (u64)0)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        // Read-only protection: a mapping that can write must be refused.
        pointer w = mmap((pointer)0, size, (i32)3, (i32)1, fd, (i64)0);
        if ((i64)w != (i64)0 - (i64)1)
            {
            munmap(w, size);
            close(fd);
            return (SharedBuffer*)0;
            }
        pointer m = mmap((pointer)0, size, (i32)1, (i32)1, fd, (i64)0);   // PROT_READ, MAP_SHARED
        if ((i64)m == (i64)0 - (i64)1)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        SharedBuffer* r = new SharedBuffer();
        r._bytes = (u8*)m;
        r._size = size;
        r._length = size;
        r._readOnly = true;
        r._sealed = true;       // protected read-only: nothing can write it, nothing to wipe
        r._fd1 = fd + (i32)1;
        return r;
        }
#endif

#if _SHB_DARWIN_SHM
    // A POSIX shared-memory object of `size` bytes, close-on-exec, its name
    // unlinked at once so it lives only as long as its descriptors do: -1
    // when none can be made.
    static u32 _shmCount;
    static i32 _shm(u64 size)
        {
        for (u32 k = (u32)0; k < (u32)64; k = k + (u32)1)
            {
            SharedBuffer._shmCount = SharedBuffer._shmCount + (u32)1;
            String* nm = String.withFormat("/xcipc.%d.%u", getpid(), SharedBuffer._shmCount);
            i32 fd = shm_open(nm.cString(), (i32)(0x2 | 0x200 | 0x800), (u32)0x180);   // O_RDWR|O_CREAT|O_EXCL, 0600
            if (fd < (i32)0)
                continue;
            shm_unlink(nm.cString());
            fcntl(fd, (i32)2, (i32)1);                                              // F_SETFD, FD_CLOEXEC
            if (ftruncate(fd, (i64)size) != (i32)0)
                {
                close(fd);
                return (i32)-1;
                }
            return fd;
            }
        return (i32)-1;
        }

    // A shared object holding `len` bytes from `p`; -1 when none can be
    // made. A secret copy has its pages locked while it is written.
    static i32 _shmCopy(u8* p, u64 len, bool sec)
        {
        u64 size = len == (u64)0 ? (u64)0 : SharedBuffer._pages(len);
        i32 fd = SharedBuffer._shm(size);
        if (fd < (i32)0)
            return (i32)-1;
        if (size != (u64)0)
            {
            pointer m = mmap((pointer)0, size, (i32)3, (i32)1, fd, (i64)0);
            if ((i64)m == (i64)0 - (i64)1)
                {
                close(fd);
                return (i32)-1;
                }
            if (sec)
                Memory.lockSecret(m, size);
            memcpy(m, (pointer)p, len);
            if (sec)
                Memory.unlockSecret(m, size);
            munmap(m, size);
            }
        return fd;
        }

    // For sending: a descriptor for a shared memory object holding this
    // buffer's bytes, which the caller owns, and this buffer emptied. A
    // buffer received from another process is passed on as it is (its own
    // descriptor, mapped read-only here); any other is copied into a new
    // object: Darwin has no seal that would stop a writable mapping the
    // sender keeps, so the object is this process's own from the start.
    // -1 when no object can be made.
    i32 _takeFd(void)
        {
        if (_fd1 > (i32)0 && _bytes != (u8*)0)
            {
            i32 own = _fd1 - (i32)1;
            _fd1 = (i32)0;
            _empty();
            return own;
            }
        i32 fd = SharedBuffer._shmCopy(_bytes, _bytes == (u8*)0 ? (u64)0 : _length, _secret);
        _empty();
        return fd;
        }

    // A received shared object (this process owns `fd`), mapped read-only:
    // null, and the descriptor closed, when it cannot be mapped. The
    // descriptor stays with the buffer, so sending it on passes the same
    // object to the next process without a copy.
    static SharedBuffer* _fromFd(i32 fd)
        {
        if (fd < (i32)0)
            return (SharedBuffer*)0;
        // A POSIX shared-memory descriptor does not answer lseek (ESPIPE):
        // its size is the object's, from fstat (struct stat: st_size at
        // byte 96 on Darwin arm64).
        u8 sb[160];
        for (u32 i = (u32)0; i < (u32)160; i++)
            sb[i] = (u8)0;
        if (fstat(fd, &sb[0]) != (i32)0)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        i64 sz = ((i64*)&sb[96])[0];
        if (sz < (i64)0 || sz > (i64)$7FFFFFFF)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        SharedBuffer* r = new SharedBuffer();
        r._readOnly = true;
        r._fd1 = fd + (i32)1;
        if (sz > (i64)0)
            {
            pointer m = mmap((pointer)0, (u64)sz, (i32)1, (i32)1, fd, (i64)0);   // PROT_READ, MAP_SHARED
            if ((i64)m == (i64)0 - (i64)1)
                {
                r._fd1 = (i32)0;
                close(fd);
                return (SharedBuffer*)0;
                }
            r._bytes = (u8*)m;
            r._size = (u64)sz;
            r._length = (u64)sz;
            }
        return r;
        }
#endif

#if OS_macos
    // A received region (`size` bytes mapped at `p`, which this process
    // owns): a copy-on-write snapshot of it, read-only, and the mapping
    // dropped. Empty when the system refuses.
    static SharedBuffer* _snapshot(u8* p, u64 size)
        {
        SharedBuffer* r = new SharedBuffer();
        u64 at = (u64)0;
        if (size != (u64)0 && mach_vm_allocate(mach_task_self_, &at, size, (i32)1) == (i32)0)
            {
            if (mach_vm_copy(mach_task_self_, (u64)(pointer)p, size, at) == (i32)0)
                {
                r._bytes = (u8*)(pointer)at;
                r._size = size;
                r._length = size;
                r._readOnly = true;
                SharedBuffer._protectRead(r._bytes, size);
                }
            else
                mach_vm_deallocate(mach_task_self_, at, size);
            }
        if (p != (u8*)0 && size != (u64)0)
            mach_vm_deallocate(mach_task_self_, (u64)(pointer)p, size);
        return r;
        }

    // A region the transport mapped from xpc_shmem, resolved once its record
    // is read: a secret one is copied straight into secret storage and the
    // shared region wiped; any other gets the snapshot, and the shared
    // mapping is dropped.
    void _resolveXpc(bool sec)
        {
        if (!_xpc)
            return;
        if (sec)
            {
            _asSecret();
            return;
            }
        SharedBuffer* s = SharedBuffer._snapshot(_bytes, _size);
        _bytes = s._bytes;
        _size = s._size;
        _length = _length <= s._size ? _length : s._size;
        _readOnly = true;
        _xpc = false;
        s._bytes = (u8*)0;
        s._size = (u64)0;
        s._length = (u64)0;
        }

    // A POSIX shared-memory name, unused: "/xc-sh-<pid>-<n>". This process's
    // pid and a counter keep two senders apart within it.
    static u32 _shmCount;
    static void _shmName(u8* out)
        {
        i32 pid = getpid();
        SharedBuffer._shmCount = SharedBuffer._shmCount + (u32)1;
        u32 at = (u32)0;
        out[at] = (u8)'/'; at++;
        out[at] = (u8)'x'; at++;
        out[at] = (u8)'c'; at++;
        out[at] = (u8)'-'; at++;
        out[at] = (u8)'s'; at++;
        out[at] = (u8)'h'; at++;
        out[at] = (u8)'-'; at++;
        u8 d[20];
        u32 dn = (u32)0;
        if (pid == (i32)0)
            d[dn++] = (u8)'0';
        while (pid > (i32)0)
            {
            d[dn++] = (u8)((u8)'0' + (u8)(pid % (i32)10));
            pid = pid / (i32)10;
            }
        while (dn > (u32)0)
            out[at++] = d[--dn];
        out[at++] = (u8)'-';
        u32 c = SharedBuffer._shmCount;
        dn = (u32)0;
        while (c > (u32)0)
            {
            d[dn++] = (u8)((u8)'0' + (u8)(c % (u32)10));
            c = c / (u32)10;
            }
        while (dn > (u32)0)
            out[at++] = d[--dn];
        out[at] = (u8)0;
        }

    // For sending over a Unix socket (the plugin runner): a POSIX
    // shared-memory descriptor holding this buffer's bytes, which the caller
    // owns, and this buffer emptied. -1 when none can be made.
    i32 _takeFd(void)
        {
        u64 len = _bytes == (u8*)0 ? (u64)0 : _length;
        bool sec = _secret && _bytes != (u8*)0;
        u64 size = SharedBuffer._pages(len == (u64)0 ? (u64)4096 : len);
        i32 fd = (i32)-1;
        u8 nm[48];
        for (u32 tries = (u32)0; tries < (u32)16; tries++)
            {
            SharedBuffer._shmName(&nm[0]);
            fd = shm_open(&nm[0], (i32)(0x2 | 0x200 | 0x800), (u32)0x180);   // O_RDWR|O_CREAT|O_EXCL, 0600
            if (fd >= (i32)0)
                {
                shm_unlink(&nm[0]);
                break;
                }
            }
        if (fd < (i32)0)
            {
            _empty();
            return (i32)-1;
            }
        if (ftruncate(fd, (i64)size) != (i32)0)
            {
            close(fd);
            _empty();
            return (i32)-1;
            }
        pointer m = mmap((pointer)0, size, (i32)3, (i32)1, fd, (i64)0);   // PROT_READ|PROT_WRITE, MAP_SHARED
        if ((i64)m == (i64)0 - (i64)1)
            {
            close(fd);
            _empty();
            return (i32)-1;
            }
        if (sec)
            Memory.lockSecret(m, size);
        if (len != (u64)0)
            memcpy(m, (pointer)_bytes, len);
        if (sec)
            Memory.unlockSecret(m, size);
        munmap(m, size);
        _empty();
        return fd;
        }

    // A received shared-memory descriptor (this process owns `fd`): copied
    // into a private read-only region and the descriptor closed, so a sender
    // that kept another view cannot change what the receiver checked. Null
    // when it is not one.
    static SharedBuffer* _fromFd(i32 fd)
        {
        if (fd < (i32)0)
            return (SharedBuffer*)0;
        // macOS struct stat: st_size at byte 96 (arm64 and x86_64).
        u8 sb[160];
        for (u32 i = (u32)0; i < (u32)160; i++)
            sb[i] = (u8)0;
        if (fstat(fd, &sb[0]) != (i32)0)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        i64* szp = (i64*)&sb[96];
        i64 sz = szp[0];
        if (sz <= (i64)0)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        u64 size = (u64)sz;
        pointer m = mmap((pointer)0, size, (i32)1, (i32)1, fd, (i64)0);   // PROT_READ, MAP_SHARED
        if ((i64)m == (i64)0 - (i64)1)
            {
            close(fd);
            return (SharedBuffer*)0;
            }
        SharedBuffer* r = new SharedBuffer();
        u64 at = (u64)0;
        if (mach_vm_allocate(mach_task_self_, &at, size, (i32)1) != (i32)0)
            {
            munmap(m, size);
            close(fd);
            return (SharedBuffer*)0;
            }
        memcpy((pointer)at, m, size);
        munmap(m, size);
        close(fd);
        r._bytes = (u8*)(pointer)at;
        r._size = size;
        r._length = size;
        r._readOnly = true;
        SharedBuffer._protectRead(r._bytes, size);
        return r;
        }
#endif

#if OS_windows
    // Sent to another process (IPCWin.xc): a read-only handle to a section
    // holding the bytes, duplicated into the process `peer` names; 0 when
    // none could be made. A section only this buffer can write (one it made,
    // whose writable view this closes) goes as it is; any other region is
    // copied into a fresh section first, since a section cannot be sealed.
    // The buffer is emptied either way.
    u64 _takeSection(pointer peer)
        {
        pointer sec = (pointer)0;
        if (_sec != (pointer)0 && !_readOnly)
            {
            if (_secret && _bytes != (u8*)0)
                Memory.unlockSecret((pointer)_bytes, _size);      // the receiver's view locks itself
            UnmapViewOfFile((pointer)_bytes);
            _bytes = (u8*)0;
            sec = _sec;
            _sec = (pointer)0;
            }
        else
            {
            u64 size = _size > (u64)0 ? _size : (u64)4096;      // an empty buffer: one page
            sec = CreateFileMappingW((pointer)(i64)-1, (pointer)0, (u32)4, (u32)(size >> (u64)32), (u32)size, (u16*)0);
            if (sec == (pointer)0)
                {
                _empty();
                return (u64)0;
                }
            if (_length > (u64)0)
                {
                pointer v = MapViewOfFile(sec, (u32)2, (u32)0, (u32)0, size);
                if (v == (pointer)0)
                    {
                    CloseHandle(sec);
                    _empty();
                    return (u64)0;
                    }
                // A secret's copy is kept in memory while it is written
                // (#1605); the receiver's view locks itself.
                if (_secret)
                    Memory.lockSecret(v, size);
                memcpy(v, (pointer)_bytes, _length);
                if (_secret)
                    Memory.unlockSecret(v, size);
                UnmapViewOfFile(v);
                }
            // The section holds a copy now: the last writable holder wipes.
            if (_secret && _bytes != (u8*)0 && _length > (u64)0 && SharedBuffer._protectWrite(_bytes, _size))
                Memory.wipe((pointer)_bytes, (u64)_length);
            }
        pointer out = (pointer)0;
        // FILE_MAP_READ only, and DUPLICATE_CLOSE_SOURCE: no handle that can
        // write the section is left in this process.
        i32 ok = DuplicateHandle(GetCurrentProcess(), sec, peer, &out, (u32)4, (i32)0, (u32)1);
        _empty();
        return ok != (i32)0 ? (u64)out : (u64)0;
        }

    // Sent to another process that takes it from here: the section handle
    // stays open in this process (the caller closes it once the receiver has
    // duplicated it), and the buffer is emptied. 0 when none could be made.
    // A system worker's client sends regions this way: the worker, which the
    // client let open its process, duplicates the handle into itself.
    u64 _takeSectionLocal(void)
        {
        pointer sec = (pointer)0;
        if (_sec != (pointer)0 && !_readOnly)
            {
            if (_secret && _bytes != (u8*)0)
                Memory.unlockSecret((pointer)_bytes, _size);
            UnmapViewOfFile((pointer)_bytes);
            _bytes = (u8*)0;
            sec = _sec;
            _sec = (pointer)0;
            _empty();
            return (u64)sec;
            }
        u64 size = _size > (u64)0 ? _size : (u64)4096;      // an empty buffer: one page
        sec = CreateFileMappingW((pointer)(i64)-1, (pointer)0, (u32)4, (u32)(size >> (u64)32), (u32)size, (u16*)0);
        if (sec == (pointer)0)
            {
            _empty();
            return (u64)0;
            }
        if (_length > (u64)0)
            {
            pointer v = MapViewOfFile(sec, (u32)2, (u32)0, (u32)0, size);
            if (v == (pointer)0)
                {
                CloseHandle(sec);
                _empty();
                return (u64)0;
                }
            if (_secret)
                Memory.lockSecret(v, size);
            memcpy(v, (pointer)_bytes, _length);
            if (_secret)
                Memory.unlockSecret(v, size);
            UnmapViewOfFile(v);
            }
        if (_secret && _bytes != (u8*)0 && _length > (u64)0 && SharedBuffer._protectWrite(_bytes, _size))
            Memory.wipe((pointer)_bytes, (u64)_length);
        _empty();
        return (u64)sec;
        }

    // A section handle another process duplicated into this one: copied
    // into a private read-only region and the handle closed, so a sender
    // that kept another view cannot change what the receiver checked (as
    // the Unix descriptors are); null when it cannot be.
    static SharedBuffer* _fromSection(pointer h)
        {
        pointer v = MapViewOfFile(h, (u32)4, (u32)0, (u32)0, (u64)0);    // FILE_MAP_READ, the whole section
        if (v == (pointer)0)
            {
            CloseHandle(h);
            return (SharedBuffer*)0;
            }
        u8 mbi[48];                     // MEMORY_BASIC_INFORMATION: RegionSize at 24
        u64 size = (u64)0;
        if (VirtualQuery(v, (pointer)&mbi[0], (u64)48) != (u64)0)
            size = *(u64*)(pointer)&mbi[24];
        if (size == (u64)0)
            size = (u64)4096;
        u8* copy = SharedBuffer._map(size);
        if (copy == (u8*)0)
            {
            UnmapViewOfFile(v);
            CloseHandle(h);
            return (SharedBuffer*)0;
            }
        memcpy((pointer)copy, v, size);
        UnmapViewOfFile(v);
        CloseHandle(h);
        SharedBuffer* r = new SharedBuffer();
        r._readOnly = true;
        r._bytes = copy;
        r._size = size;
        r._length = size;
        SharedBuffer._protectRead(copy, size);
        // Sealed: nothing can write it any more and there is nothing to
        // wipe: a secret one is locked in memory (_asSecret).
        r._sealed = true;
        return r;
        }
#endif

    // ── The system's pages ──────────────────────────────────────────────────

    static u64 _pages(u64 n)
        {
#if ARCH_wasm32
        return n;
#else
#if OS_windows
        u64 page = (u64)4096;
#else
        u64 page = (u64)getpagesize();
#endif
        return (n + page - (u64)1) / page * page;
#endif
        }

    static u8* _map(u64 size)
        {
#if ARCH_wasm32
        return (u8*)0;
#elif OS_macos
        u64 at = (u64)0;
        if (mach_vm_allocate(mach_task_self_, &at, size, (i32)1) != (i32)0)
            return (u8*)0;
        return (u8*)(pointer)at;
#elif OS_windows
        return (u8*)VirtualAlloc((pointer)0, size, (u32)$3000, (u32)4);
#elif OS_darwin
        // iOS: MAP_PRIVATE | MAP_ANON is 0x1002 on Darwin.
        pointer m = mmap((pointer)0, size, (i32)3, (i32)$1002, (i32)0 - (i32)1, (i64)0);
        if ((i64)m == (i64)0 - (i64)1)
            return (u8*)0;
        return (u8*)m;
#else
        pointer m = mmap((pointer)0, size, (i32)3, (i32)$22, (i32)0 - (i32)1, (i64)0);
        if ((i64)m == (i64)0 - (i64)1)
            return (u8*)0;
        return (u8*)m;
#endif
        }

    static void _unmap(u8* p, u64 size)
        {
#if ARCH_wasm32
        return;
#elif OS_macos
        mach_vm_deallocate(mach_task_self_, (u64)(pointer)p, size);
#elif OS_windows
        VirtualFree((pointer)p, (u64)0, (u32)$8000);
#else
        munmap((pointer)p, size);
#endif
        }

    static void _protectRead(u8* p, u64 size)
        {
#if ARCH_wasm32
        return;                     // no page protection: read-only is _readOnly and the copy rule
#elif OS_macos
        // The current protection only: the region is still read-only to the
        // program, and a secret one can be made writable again for its wipe.
        mach_vm_protect(mach_task_self_, (u64)(pointer)p, size, (i32)0, (i32)1);
#elif OS_windows
        u32 old = (u32)0;
        VirtualProtect((pointer)p, size, (u32)2, &old);
#else
        mprotect((pointer)p, size, (i32)1);
#endif
        }

    // Read-write again, for the wipe of a region the receiver had protected
    // read-only (a secret one); false when the region cannot be made
    // writable (then there is no wipe).
    static bool _protectWrite(u8* p, u64 size)
        {
#if ARCH_wasm32
        return false;               // no page protection: nothing was made read-only to undo
#elif OS_macos
        return mach_vm_protect(mach_task_self_, (u64)(pointer)p, size, (i32)0, (i32)3) == (i32)0;
#elif OS_windows
        u32 old = (u32)0;
        return VirtualProtect((pointer)p, size, (u32)4, &old) != (i32)0;
#else
        return mprotect((pointer)p, size, (i32)3) == (i32)0;
#endif
        }
    }
