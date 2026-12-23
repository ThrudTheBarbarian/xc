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

#import "Foundation.xc"
#import "Coder.xc"

#if OS_darwin
extern u32 mach_task_self_;
i32 mach_vm_allocate(u32 task, u64* addr, u64 size, i32 flags);
i32 mach_vm_deallocate(u32 task, u64 addr, u64 size);
i32 mach_vm_protect(u32 task, u64 addr, u64 size, i32 setMaximum, i32 prot);
i32 mach_vm_copy(u32 task, u64 src, u64 size, u64 dst);
i32 getpagesize(void);
#elif OS_windows
pointer VirtualAlloc(pointer addr, u64 size, u32 type, u32 protect);
i32 VirtualFree(pointer addr, u64 size, u32 type);
i32 VirtualProtect(pointer addr, u64 size, u32 protect, u32* old);
#else
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
i32 munmap(pointer addr, u64 len);
i32 mprotect(pointer addr, u64 len, i32 prot);
i32 getpagesize(void);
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

    // A writable buffer of `n` bytes, zero-filled; empty when the system
    // has no memory for it.
    static SharedBuffer* withLength(u64 n)
        {
        SharedBuffer* b = new SharedBuffer();
        if (n == (u64)0)
            return b;
        u64 size = SharedBuffer._pages(n);
        u8* p = SharedBuffer._map(size);
        if (p == (u8*)0)
            return b;
        b._bytes = p;
        b._length = n;
        b._size = size;
        return b;
        }

    // The bytes; null for an empty buffer (one that was sent, or of length 0).
    u8* bytes(void)
        {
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
        SharedBuffer* b = SharedBuffer.withLength(_length);
        if (_length != (u64)0 && b._bytes != (u8*)0)
            {
#if OS_darwin
            mach_vm_copy(mach_task_self_, (u64)(pointer)_bytes, _size, (u64)(pointer)b._bytes);
#else
            memcpy((pointer)b._bytes, (pointer)_bytes, _length);
#endif
            }
        return b;
        }

    // The same as copy(): a writable private copy (ipc.md §10's name).
    SharedBuffer* mutableCopy(void)
        {
        return copy();
        }

    void dealloc(void)
        {
        if (_bytes != (u8*)0)
            SharedBuffer._unmap(_bytes, _size);
        _bytes = (u8*)0;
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
        _bytes = r._bytes;
        _size = r._size;
        _length = len;
        _readOnly = true;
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
        if (r._bytes != (u8*)0)
            SharedBuffer._protectRead(r._bytes, r._size);
        _bytes = (u8*)0;            // the region is r's now: not unmapped
        _length = (u64)0;
        _size = (u64)0;
        return r;
        }

    // Sent: the region now belongs to the message.
    void _empty(void)
        {
        if (_bytes != (u8*)0)
            SharedBuffer._unmap(_bytes, _size);
        _bytes = (u8*)0;
        _length = (u64)0;
        _size = (u64)0;
        }

#if OS_darwin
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
#endif

    // ── The system's pages ──────────────────────────────────────────────────

    static u64 _pages(u64 n)
        {
#if OS_windows
        u64 page = (u64)4096;
#else
        u64 page = (u64)getpagesize();
#endif
        return (n + page - (u64)1) / page * page;
        }

    static u8* _map(u64 size)
        {
#if OS_darwin
        u64 at = (u64)0;
        if (mach_vm_allocate(mach_task_self_, &at, size, (i32)1) != (i32)0)
            return (u8*)0;
        return (u8*)(pointer)at;
#elif OS_windows
        return (u8*)VirtualAlloc((pointer)0, size, (u32)$3000, (u32)4);
#else
        pointer m = mmap((pointer)0, size, (i32)3, (i32)$22, (i32)0 - (i32)1, (i64)0);
        if ((i64)m == (i64)0 - (i64)1)
            return (u8*)0;
        return (u8*)m;
#endif
        }

    static void _unmap(u8* p, u64 size)
        {
#if OS_darwin
        mach_vm_deallocate(mach_task_self_, (u64)(pointer)p, size);
#elif OS_windows
        VirtualFree((pointer)p, (u64)0, (u32)$8000);
#else
        munmap((pointer)p, size);
#endif
        }

    static void _protectRead(u8* p, u64 size)
        {
#if OS_darwin
        mach_vm_protect(mach_task_self_, (u64)(pointer)p, size, (i32)1, (i32)1);
#elif OS_windows
        u32 old = (u32)0;
        VirtualProtect((pointer)p, size, (u32)2, &old);
#else
        mprotect((pointer)p, size, (i32)1);
#endif
        }
    }
