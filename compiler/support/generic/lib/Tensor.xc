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

// Tensor.xc — a tensor whose element type and rank are known at run time,
// and safetensors files.
// ===========================================================================
//
//     Map<String, Tensor>* w = Tensor.load("model.safetensors");
//     Tensor* e = w.get(String.withCString("embed.weight"));
//     tensor<bf16, 2> m = e.as<bf16, 2>();      // a view, no copy
//
//     Map<String, Tensor>* out = new Map();
//     out.set(String.withCString("m"), Tensor.of(m));
//     Tensor.save(out, "copy.safetensors");
//
// A Tensor holds a name, a safetensors dtype, a rank (0 to 8), shapes and
// strides counted in elements, a metadata map and a TensorStorage it shares
// with every tensor<T, R> made from it. `t.as<T, R>()` checks the element
// type and rank once and gives a tensor<T, R> over the same storage;
// `Tensor.of(x)` wraps a tensor<T, R> the same way. The compiler writes both
// for the classes a unit uses.
//
// ── safetensors ─────────────────────────────────────────────────────────────
//
// An 8-byte little-endian header length N, N bytes of JSON, then the data:
//
//     {"__metadata__":{"format":"pt"},
//      "a":{"dtype":"F32","shape":[2,3],"data_offsets":[0,24]}, …}
//
// Offsets count from the start of the data. Every tensor of a loaded file
// gets the file's `__metadata__` map (one map, shared). `save` writes the
// metadata of all its tensors, which must agree on each key.
//
// dtypes and the tensor<T, R> element types they view as:
//
//     F64 f64   F32 f32   F16 f16   BF16 bf16   F8_E4M3 f8   F8_E5M2 f8:pack(e5m2)
//     I64 i64   I32 i32   I16 i16   I8 i8       U64 u64      U32 u32
//     U16 u16   U8 u8     BOOL bool             F4 f4        F8_E8M0 u8 (the scale bytes)
//
// F4 holds two elements a byte, the first in the low nibble. F6_E2M3, F6_E3M2
// and C64 load and save, and have no element type to view them as.
//
// ── Storage ─────────────────────────────────────────────────────────────────
//
// macOS, iOS, Linux, Android and Windows map the file. A tensor's storage
// borrows its bytes from the mapping, which stays mapped until the last
// tensor using it is released. The mapping is private: a write to a loaded
// tensor changes the program's copy of that page, never the file. A tensor
// whose bytes lie in the first 64 of the file, or at an address that is not
// a multiple of its element's size, is copied into a storage of its own, so
// every element is aligned. wasm32, the Atari ST and the armv7 target read
// the file into storages of their own (files up to 2 GB there).
//
// A loaded tensor is in no par registry, so a par block or tensor
// expression reading it runs on the CPU; copy() it for a GPU.
//
// ── Errors ──────────────────────────────────────────────────────────────────
//
// `load`, `save` and `mx` throw a TensorError whose message names the file
// and the tensor. A file is checked before any tensor is made: the header's
// length within the file, the JSON, each tensor's dtype, rank, shape (whose
// element count must not overflow) and offsets (in range, matching dtype x
// shape, neither overlapping nor leaving gaps), and names (none twice).
//
// `as<T, R>()` on a Tensor that holds another type or rank stops the program
// with a report and status 134, as a view the strides cannot express does:
// test `elementType()` and `rank` first when the file may hold either.
//
// ── Availability ────────────────────────────────────────────────────────────
//
// Every target with tensors (all but xt6502).

#if ARCH_6502
#error "Tensor: not available on xt6502"
#endif

#import "Foundation.xc"
#import "Error.xc"
#import "Files.xc"
#import "TensorStorage.xc"

#if OS_windows
u64 CreateFileA(u8* name, u32 access, u32 share, pointer security, u32 disposition, u32 flags, u64 templ);
i32 GetFileSizeEx(u64 file, i64* size);
u64 CreateFileMappingA(u64 file, pointer security, u32 protect, u32 high, u32 low, u8* name);
pointer MapViewOfFile(u64 mapping, u32 access, u32 high, u32 low, u64 bytes);
i32 UnmapViewOfFile(pointer base);
i32 CloseHandle(u64 h);
#elif OS_unix
i32 open(u8* path, i32 flags);
i32 close(i32 fd);
i64 lseek(i32 fd, i64 offset, i32 whence);
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
i32 munmap(pointer addr, u64 len);
#endif

// ═════════════════════════════════════════════════════════════════════════════
// dtypes, in the order the reference writer sorts by (it writes the largest
// first, so every tensor of a file it writes is aligned).
// ═════════════════════════════════════════════════════════════════════════════

#define _TENSOR_DTYPES 20
#define _TENSOR_NONE 255

u8* _tensor_dtype_name(u32 c)
    {
    if (c == 0) return "BOOL";
    if (c == 1) return "F4";
    if (c == 2) return "F6_E2M3";
    if (c == 3) return "F6_E3M2";
    if (c == 4) return "U8";
    if (c == 5) return "I8";
    if (c == 6) return "F8_E5M2";
    if (c == 7) return "F8_E4M3";
    if (c == 8) return "F8_E8M0";
    if (c == 9) return "I16";
    if (c == 10) return "U16";
    if (c == 11) return "F16";
    if (c == 12) return "BF16";
    if (c == 13) return "I32";
    if (c == 14) return "U32";
    if (c == 15) return "F32";
    if (c == 16) return "C64";
    if (c == 17) return "F64";
    if (c == 18) return "I64";
    if (c == 19) return "U64";
    return "";
    }

u64 _tensor_dtype_bits(u32 c)
    {
    if (c == 1) return 4;
    if (c == 2 || c == 3) return 6;
    if (c <= 8) return 8;
    if (c <= 12) return 16;
    if (c <= 15) return 32;
    return 64;
    }

// The element type a tensor<T, R> of the dtype has, as the compiler names it
// in class names (a pack's `$` written `_`), or null.
u8* _tensor_dtype_elem(u32 c)
    {
    if (c == 0) return "bool";
    if (c == 1) return "f4";
    if (c == 4 || c == 8) return "u8";
    if (c == 5) return "i8";
    if (c == 6) return "f8_e5m2";
    if (c == 7) return "f8";
    if (c == 9) return "i16";
    if (c == 10) return "u16";
    if (c == 11) return "f16";
    if (c == 12) return "bf16";
    if (c == 13) return "i32";
    if (c == 14) return "u32";
    if (c == 15) return "f32";
    if (c == 17) return "f64";
    if (c == 18) return "i64";
    if (c == 19) return "u64";
    return (u8*)0;
    }

// The element type as a program writes it.
u8* _tensor_dtype_spell(u32 c)
    {
    if (c == 6) return "f8:pack(e5m2)";
    return _tensor_dtype_elem(c);
    }

bool _tensor_same(u8* a, u8* b)
    {
    if (a == (u8*)0 || b == (u8*)0)
        return a == b;
    u64 i = 0;
    while (a[i] != 0 && a[i] == b[i])
        i = i + 1;
    return a[i] == b[i];
    }

// The dtype of an element type (its class-name form), F8_E8M0 apart; NONE
// for a pack safetensors has no dtype for, and for block-scaled elements.
u32 _tensor_dtype_of(u8* elem)
    {
    for (u32 c = 0; c < _TENSOR_DTYPES; c++)
        if (c != 8 && _tensor_same(_tensor_dtype_elem(c), elem))
            return c;
    return _TENSOR_NONE;
    }

// The bytes one value of the dtype is swapped in on a big-endian target: an
// element's size, but 4 for C64 (two F32 values), and 1 (nothing to swap)
// below 16 bits.
u64 _tensor_swap_unit(u32 c)
    {
    if (c == 16)
        return 4;
    u64 bits = _tensor_dtype_bits(c);
    return bits >= 16 ? bits / 8 : 1;
    }

// Reverses each `unit` bytes of p[0, n): safetensors data is little-endian,
// and the Atari ST is the one big-endian target.
void _tensor_swap(u8* p, u64 n, u64 unit)
    {
    if (unit <= 1)
        return;
    for (u64 i = 0; i + unit <= n; i = i + unit)
        for (u64 k = 0; k < unit / 2; k++)
            {
            u8 x = p[i + k];
            p[i + k] = p[i + unit - 1 - k];
            p[i + unit - 1 - k] = x;
            }
    }

// ═════════════════════════════════════════════════════════════════════════════
// TensorError — what load, save and mx throw.
// ═════════════════════════════════════════════════════════════════════════════

class TensorError <Error>
    {
    String* _message;

    void init(String* message)
        {
        _message = message;
        }

    String* message(void)
        {
        return _message;
        }
    }

// ═════════════════════════════════════════════════════════════════════════════
// _TensorFile — a file being loaded: mapped where the system maps files, read
// in order elsewhere. A mapping outlives the load in the storages that
// borrow from it, and is unmapped when the last of them goes.
// ═════════════════════════════════════════════════════════════════════════════

class _TensorFile
    {
    u8* base;      // the mapping, or null
    u64 fileSize;  // the file's size in bytes
    i32 handle;    // the open file when it is read, else -1
    u64 at;        // where the next read starts

    void init(void)
        {
        base = (u8*)0;
        fileSize = 0;
        handle = -1;
        at = 0;
        }

    // The file at `path`, mapped or opened; a TensorError when it cannot be.
    static _TensorFile* opened(String* path) throws
        {
        _TensorFile* f = new _TensorFile();
#if OS_windows
        // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL.
        u64 h = CreateFileA(path.cString(), (u32)$80000000, 1, (pointer)0, 3, $80, 0);
        if (h == (u64)0 - (u64)1)
            throw new TensorError(Tensor._fileMessage(path, "cannot be opened"));
        i64 size = 0;
        if (GetFileSizeEx(h, &size) == 0)
            {
            CloseHandle(h);
            throw new TensorError(Tensor._fileMessage(path, "cannot be read"));
            }
        f.fileSize = (u64)size;
        if (f.fileSize >= 8)
            {
            // PAGE_WRITECOPY and FILE_MAP_COPY: a private copy-on-write view.
            u64 m = CreateFileMappingA(h, (pointer)0, 8, 0, 0, (u8*)0);
            if (m != 0)
                {
                f.base = (u8*)MapViewOfFile(m, 1, 0, 0, 0);
                CloseHandle(m);
                }
            CloseHandle(h);
            if (f.base == (u8*)0)
                throw new TensorError(Tensor._fileMessage(path, "cannot be mapped"));
            }
        else
            CloseHandle(h);
#elif OS_unix
        i32 fd = open(path.cString(), 0);
        if (fd < 0)
            throw new TensorError(Tensor._fileMessage(path, "cannot be opened"));
        i64 size = lseek(fd, 0, 2);
        if (size < 0)
            {
            close(fd);
            throw new TensorError(Tensor._fileMessage(path, "cannot be read"));
            }
        f.fileSize = (u64)size;
        if (f.fileSize >= 8)
            {
            // PROT_READ | PROT_WRITE, MAP_PRIVATE: copy-on-write. Linux takes
            // MAP_NORESERVE too, so a file larger than memory and swap maps.
#if OS_linux || OS_android
            i32 flags = $4002;
#else
            i32 flags = 2;
#endif
            pointer p = mmap((pointer)0, f.fileSize, 3, flags, fd, 0);
            close(fd);
            if (p == (pointer)0 || (i64)(u64)p == -1)
                throw new TensorError(Tensor._fileMessage(path, "cannot be mapped"));
            f.base = (u8*)p;
            }
        else
            close(fd);
#else
        i32 size = _xt_file_size(path.cString());
        i32 h = _xt_file_open(path.cString(), "rb");
        if (h < 0 || size < 0)
            {
            if (h >= 0)
                _xt_file_close(h);
            throw new TensorError(Tensor._fileMessage(path, "cannot be opened"));
            }
        f.fileSize = (u64)size;
        f.handle = h;
#endif
        return f;
        }

    // `n` bytes from `from` into dst. A read file is read in order, so `from`
    // must be where the last read ended.
    bool read(u64 from, u8* dst, u64 n)
        {
        if (base != (u8*)0)
            {
            u8* src = base + from;
            for (u64 i = 0; i < n; i++)
                dst[i] = src[i];
            return true;
            }
        if (handle < 0 || from != at)
            return false;
        u64 done = 0;
        while (done < n)
            {
            u64 want = n - done;
            if (want > $100000)
                want = $100000;
            i32 got = _xt_file_read(handle, dst + done, (u32)want);
            if (got <= 0)
                return false;
            done = done + (u64)got;
            }
        at = at + n;
        return true;
        }

    void finish(void)
        {
        if (handle >= 0)
            _xt_file_close(handle);
        handle = -1;
        }

    void dealloc(void)
        {
        finish();
        if (base == (u8*)0)
            return;
#if OS_windows
        UnmapViewOfFile((pointer)base);
#elif OS_unix
        munmap((pointer)base, fileSize);
#endif
        }
    }

// ═════════════════════════════════════════════════════════════════════════════
// _TensorHeader — the header's JSON, read strictly: an object of tensors,
// each {"dtype", "shape", "data_offsets"} (other keys skipped), and an
// optional "__metadata__" object of strings.
// ═════════════════════════════════════════════════════════════════════════════

class _TensorEntry
    {
    String* name;
    u32 code;
    u64 rank;
    u64 shape[8];
    u64 count;
    u64 begin;
    u64 end;
    }

class _TensorHeader
    {
    u8* p;
    u64 n;
    u64 at;
    String* path;

    void fail(u8* what) throws
        {
        String* s = String.withCString("the header is not valid JSON at byte ");
        s.append(String.withU64(at));
        s.appendCString(": ");
        s.appendCString(what);
        throw new TensorError(Tensor._fileMessageS(path, s));
        }

    void ws(void)
        {
        while (at < n && (p[at] == ' ' || p[at] == 9 || p[at] == 10 || p[at] == 13))
            at = at + 1;
        }

    bool peek(u8 c)
        {
        ws();
        return at < n && p[at] == c;
        }

    void expect(u8 c, u8* what) throws
        {
        ws();
        if (at >= n || p[at] != c)
            fail(what);
        at = at + 1;
        }

    u32 hex4(void) throws
        {
        u32 v = 0;
        for (u32 k = 0; k < 4; k++)
            {
            if (at >= n)
                fail("a \\u escape cut short");
            u8 c = p[at];
            u32 d = 0;
            if (c >= '0' && c <= '9')
                d = (u32)(c - '0');
            else if (c >= 'a' && c <= 'f')
                d = (u32)(c - 'a') + 10;
            else if (c >= 'A' && c <= 'F')
                d = (u32)(c - 'A') + 10;
            else
                fail("a \\u escape that is not four hex digits");
            v = v * 16 + d;
            at = at + 1;
            }
        return v;
        }

    void putCode(String* s, u32 c)
        {
        if (c < $80)
            s.appendByte((u8)c);
        else if (c < $800)
            {
            s.appendByte((u8)($C0 | (c >> 6)));
            s.appendByte((u8)($80 | (c & $3F)));
            }
        else if (c < $10000)
            {
            s.appendByte((u8)($E0 | (c >> 12)));
            s.appendByte((u8)($80 | ((c >> 6) & $3F)));
            s.appendByte((u8)($80 | (c & $3F)));
            }
        else
            {
            s.appendByte((u8)($F0 | (c >> 18)));
            s.appendByte((u8)($80 | ((c >> 12) & $3F)));
            s.appendByte((u8)($80 | ((c >> 6) & $3F)));
            s.appendByte((u8)($80 | (c & $3F)));
            }
        }

    String* str(void) throws
        {
        expect('"', "a string expected");
        String* s = String.withCString("");
        while (true)
            {
            if (at >= n)
                fail("a string with no closing quote");
            u8 c = p[at];
            at = at + 1;
            if (c == '"')
                return s;
            if (c < $20)
                fail("a control character in a string");
            if (c != '\\')
                {
                s.appendByte(c);
                continue;
                }
            if (at >= n)
                fail("a string with no closing quote");
            u8 e = p[at];
            at = at + 1;
            if (e == '"' || e == '\\' || e == '/')
                s.appendByte(e);
            else if (e == 'b')
                s.appendByte(8);
            else if (e == 'f')
                s.appendByte(12);
            else if (e == 'n')
                s.appendByte(10);
            else if (e == 'r')
                s.appendByte(13);
            else if (e == 't')
                s.appendByte(9);
            else if (e == 'u')
                {
                u32 u = hex4();
                if (u >= $DC00 && u < $E000)
                    fail("a lone low surrogate");
                if (u >= $D800 && u < $DC00)
                    {
                    if (at + 1 >= n || p[at] != '\\' || p[at + 1] != 'u')
                        fail("a high surrogate with no low one");
                    at = at + 2;
                    u32 lo = hex4();
                    if (lo < $DC00 || lo >= $E000)
                        fail("a high surrogate with no low one");
                    u = $10000 + ((u - $D800) << 10) + (lo - $DC00);
                    }
                putCode(s, u);
                }
            else
                fail("an unknown escape in a string");
            }
        return s;
        }

    // A non-negative integer, as an offset or a dimension is written.
    u64 uint(void) throws
        {
        ws();
        if (at >= n || p[at] < '0' || p[at] > '9')
            fail("a non-negative integer expected");
        if (p[at] == '0' && at + 1 < n && p[at + 1] >= '0' && p[at + 1] <= '9')
            fail("a number with a leading zero");
        u64 v = 0;
        while (at < n && p[at] >= '0' && p[at] <= '9')
            {
            u64 d = (u64)(p[at] - '0');
            if (v > ($FFFFFFFFFFFFFFFF - d) / 10)
                fail("an integer too large for 64 bits");
            v = v * 10 + d;
            at = at + 1;
            }
        if (at < n && (p[at] == '.' || p[at] == 'e' || p[at] == 'E'))
            fail("a non-negative integer expected");
        return v;
        }

    bool word(u8* w)
        {
        u64 k = 0;
        while (w[k] != 0)
            {
            if (at + k >= n || p[at + k] != w[k])
                return false;
            k = k + 1;
            }
        at = at + k;
        return true;
        }

    // Any value, skipped: a key a tensor's entry may carry that this reader
    // does not use. Without recursion, so a deep nest costs no stack.
    void skip(void) throws
        {
        u8 open[64];
        u32 depth = 0;
        bool want = true;      // a value comes next
        while (true)
            {
            if (want)
                {
                ws();
                if (at >= n)
                    fail("a value expected");
                u8 c = p[at];
                if (c == '{' || c == '[')
                    {
                    if (depth == 64)
                        fail("nesting deeper than 64");
                    open[depth] = c;
                    depth = depth + 1;
                    at = at + 1;
                    if (peek(c == '{' ? '}' : ']'))
                        {
                        at = at + 1;
                        depth = depth - 1;
                        want = false;
                        }
                    else if (c == '{')
                        {
                        str();
                        expect(':', "':' expected");
                        }
                    continue;
                    }
                if (c == '"')
                    str();
                else if (word("true") || word("false") || word("null"))
                    {
                    }
                else if (c == '-' || (c >= '0' && c <= '9'))
                    {
                    if (c == '-')
                        at = at + 1;
                    if (at >= n || p[at] < '0' || p[at] > '9')
                        fail("a number expected");
                    while (at < n && ((p[at] >= '0' && p[at] <= '9') || p[at] == '.' || p[at] == 'e' || p[at] == 'E' ||
                                      p[at] == '+' || p[at] == '-'))
                        at = at + 1;
                    }
                else
                    fail("a value expected");
                want = false;
                }
            // After a value: the end, the next item, or the container's end.
            if (depth == 0)
                return;
            u8 o = open[depth - 1];
            if (peek(','))
                {
                at = at + 1;
                if (o == '{')
                    {
                    str();
                    expect(':', "':' expected");
                    }
                want = true;
                continue;
                }
            expect(o == '{' ? '}' : ']', o == '{' ? "',' or '}' expected" : "',' or ']' expected");
            depth = depth - 1;
            }
        }

    String* tensorMessage(String* name, u8* what)
        {
        String* s = String.withCString("tensor '");
        s.append(name);
        s.appendCString("': ");
        s.appendCString(what);
        return s;
        }

    // One tensor's entry, `{"dtype": …, "shape": […], "data_offsets": [b, e]}`.
    _TensorEntry* entry(String* name) throws
        {
        _TensorEntry* t = new _TensorEntry();
        t.name = name;
        bool dt = false;
        bool sh = false;
        bool of = false;
        bool over = false;
        expect('{', "a tensor's entry is an object");
        if (peek('}'))
            at = at + 1;
        else
            while (true)
                {
                String* k = str();
                expect(':', "':' expected");
                if (k.equals(String.withCString("dtype")))
                    {
                    if (dt)
                        throw new TensorError(Tensor._fileMessageS(path, tensorMessage(name, "two dtype fields")));
                    dt = true;
                    String* d = str();
                    t.code = _TENSOR_NONE;
                    for (u32 c = 0; c < _TENSOR_DTYPES; c++)
                        if (d.equals(String.withCString(_tensor_dtype_name(c))))
                            t.code = c;
                    if (t.code == _TENSOR_NONE)
                        {
                        String* m = tensorMessage(name, "unknown dtype '");
                        m.append(d);
                        m.appendCString("'");
                        throw new TensorError(Tensor._fileMessageS(path, m));
                        }
                    }
                else if (k.equals(String.withCString("shape")))
                    {
                    if (sh)
                        throw new TensorError(Tensor._fileMessageS(path, tensorMessage(name, "two shape fields")));
                    sh = true;
                    expect('[', "a shape is an array");
                    t.rank = 0;
                    t.count = 1;
                    if (peek(']'))
                        at = at + 1;
                    else
                        while (true)
                            {
                            u64 d = uint();
                            if (t.rank < 8)
                                t.shape[t.rank] = d;
                            t.rank = t.rank + 1;
                            if (d != 0 && t.count > $FFFFFFFFFFFFFFFF / d)
                                over = true;
                            t.count = t.count * d;
                            if (peek(','))
                                {
                                at = at + 1;
                                continue;
                                }
                            expect(']', "',' or ']' expected");
                            break;
                            }
                    }
                else if (k.equals(String.withCString("data_offsets")))
                    {
                    if (of)
                        throw new TensorError(Tensor._fileMessageS(path, tensorMessage(name, "two data_offsets fields")));
                    of = true;
                    expect('[', "data_offsets is an array of two offsets");
                    t.begin = uint();
                    expect(',', "data_offsets is an array of two offsets");
                    t.end = uint();
                    expect(']', "data_offsets is an array of two offsets");
                    }
                else
                    skip();
                if (peek(','))
                    {
                    at = at + 1;
                    continue;
                    }
                expect('}', "',' or '}' expected");
                break;
                }
        if (!dt)
            throw new TensorError(Tensor._fileMessageS(path, tensorMessage(name, "no dtype")));
        if (!sh)
            throw new TensorError(Tensor._fileMessageS(path, tensorMessage(name, "no shape")));
        if (!of)
            throw new TensorError(Tensor._fileMessageS(path, tensorMessage(name, "no data_offsets")));
        if (t.rank > 8)
            {
            String* m = tensorMessage(name, "rank ");
            m.append(String.withU64(t.rank));
            m.appendCString(", but a Tensor holds at most 8 dimensions");
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        u64 bits = _tensor_dtype_bits(t.code);
        String* desc = Tensor._describe(t.code, t.rank, &t.shape[0]);
        if (over || (t.count != 0 && t.count > $FFFFFFFFFFFFFFFF / bits))
            {
            String* m = tensorMessage(name, "");
            m.append(desc);
            m.appendCString(" holds more elements than 64 bits count");
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        if ((t.count * bits) % 8 != 0)
            {
            String* m = tensorMessage(name, "");
            m.append(desc);
            m.appendCString(" does not fill a whole number of bytes");
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        u64 bytes = t.count * bits / 8;
        if (t.end < t.begin || t.end - t.begin != bytes)
            {
            String* m = tensorMessage(name, "data_offsets [");
            m.append(String.withU64(t.begin));
            m.appendCString(", ");
            m.append(String.withU64(t.end));
            if (t.end < t.begin)
                m.appendCString("] end before they begin");
            else
                {
                m.appendCString("] hold ");
                m.append(String.withU64(t.end - t.begin));
                m.appendCString(t.end - t.begin == 1 ? " byte, but " : " bytes, but ");
                m.append(desc);
                m.appendCString(" takes ");
                m.append(String.withU64(bytes));
                }
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        return t;
        }

    // `"__metadata__": {"key": "value", …}` (or null).
    Map<String, String>* metadata(void) throws
        {
        Map<String, String>* m = new Map();
        ws();
        if (word("null"))
            return m;
        expect('{', "__metadata__ is an object of strings");
        if (peek('}'))
            {
            at = at + 1;
            return m;
            }
        while (true)
            {
            String* k = str();
            expect(':', "':' expected");
            if (!peek('"'))
                {
                String* s = String.withCString("__metadata__: the value of '");
                s.append(k);
                s.appendCString("' is not a string");
                throw new TensorError(Tensor._fileMessageS(path, s));
                }
            String* v = str();
            if (m.containsKey(k))
                {
                String* s = String.withCString("__metadata__: '");
                s.append(k);
                s.appendCString("' appears twice");
                throw new TensorError(Tensor._fileMessageS(path, s));
                }
            m.set(k, v);
            if (peek(','))
                {
                at = at + 1;
                continue;
                }
            expect('}', "',' or '}' expected");
            return m;
            }
        return m;
        }
    }

// Indexes 0..n-1 in idx, sorted by (k1, k2) ascending, or by (k1, then the
// names' bytes) when `names` is given. A merge sort: a hostile header may
// hold a great many tensors.
void _tensor_sort(u32* idx, u32 n, u64* k1, u64* k2, Array* names)
    {
    u32* tmp = new u32[n == 0 ? 1 : n];
    for (u32 i = 0; i < n; i++)
        idx[i] = i;
    u32 w = 1;
    while (w < n)
        {
        u32 lo = 0;
        while (lo < n)
            {
            u32 mid = lo + w;
            if (mid > n)
                mid = n;
            u32 hi = mid + w;
            if (hi > n)
                hi = n;
            u32 a = lo;
            u32 b = mid;
            u32 o = lo;
            while (a < mid || b < hi)
                {
                bool takeA = b >= hi;
                if (a < mid && b < hi)
                    {
                    u32 x = idx[a];
                    u32 y = idx[b];
                    if (k1[x] != k1[y])
                        takeA = k1[x] < k1[y];
                    else if (names != (Array*)0)
                        takeA = ((String*)names.get(x)).compare((String*)names.get(y)) <= 0;
                    else
                        takeA = k2[x] <= k2[y];
                    }
                if (takeA)
                    {
                    tmp[o] = idx[a];
                    a = a + 1;
                    }
                else
                    {
                    tmp[o] = idx[b];
                    b = b + 1;
                    }
                o = o + 1;
                }
            for (u32 i = lo; i < hi; i++)
                idx[i] = tmp[i];
            lo = hi;
            }
        w = w * 2;
        }
    delete tmp;
    }

// ═════════════════════════════════════════════════════════════════════════════
// Tensor
// ═════════════════════════════════════════════════════════════════════════════

class Tensor
    {
    String* _name;
    u32 _code;             // the dtype, or _TENSOR_NONE
    u8* _elem;             // the tensor<T, R> element type, class-name form, or null
    u8* _spell;            // the element type as written
    u64 _rank;
    u64 _shape[8];
    u64 _stride[8];        // in elements
    u64 _offset;           // in elements, from the storage's start
    u64 _soffset;          // a block-scaled tensor's scales: offset and strides
    u64 _sstride[8];
    TensorStorage* _storage;
    Map<String, String>* _metadata;

    void init(void)
        {
        _name = String.withCString("");
        _code = _TENSOR_NONE;
        _metadata = new Map();
        }

    // ── What it holds ────────────────────────────────────────────────────

    String* name(void)
        {
        return _name;
        }

    void setName(String* n)
        {
        _name = n;
        }

    // The safetensors dtype ("F32"), or an empty string for an element type
    // safetensors has none for.
    String* dtype(void)
        {
        return String.withCString(_tensor_dtype_name(_code));
        }

    // The element type of the tensor<T, R> it views as ("f32",
    // "f8:pack(e5m2)", "mxfp4"), or null when there is none (F6_E2M3, F6_E3M2,
    // C64).
    String* elementType(void)
        {
        if (_spell == (u8*)0)
            return (String*)0;
        return String.withCString(_spell);
        }

    u64 rank(void)
        {
        return _rank;
        }

    u64 shape(u64 k)
        {
        return _shape[k];
        }

    u64 stride(u64 k)
        {
        return _stride[k];
        }

    u64 offset(void)
        {
        return _offset;
        }

    u64 count(void)
        {
        u64 c = 1;
        for (u64 k = 0; k < _rank; k++)
            c = c * _shape[k];
        return c;
        }

    // The size of one element in bits.
    u64 bits(void)
        {
        if (_storage != (TensorStorage*)0)
            return _storage.bits;
        return _tensor_dtype_bits(_code);
        }

    bool isContiguous(void)
        {
        u64 want = 1;
        u64 k = _rank;
        while (k > 0)
            {
            k = k - 1;
            if (_shape[k] != 1 && _stride[k] != want)
                return false;
            want = want * _shape[k];
            }
        return true;
        }

    // The byte holding the first element (null with no storage).
    u8* bytes(void)
        {
        if (_storage == (TensorStorage*)0)
            return (u8*)0;
        return _storage.data + ((_offset * _storage.bits) >> 3);
        }

    // How many bytes its elements take, laid out contiguously.
    u64 byteCount(void)
        {
        return (count() * bits() + 7) >> 3;
        }

    Map<String, String>* metadata(void)
        {
        return _metadata;
        }

    void setMetadata(Map<String, String>* m)
        {
        _metadata = m != (Map<String, String>*)0 ? m : new Map();
        }

    TensorStorage* storage(void)
        {
        return _storage;
        }

    // ── tensor<T, R> ─────────────────────────────────────────────────────

    // A Tensor over a tensor<T, R>'s storage (Tensor.of, written by the
    // compiler for each tensor class): element type `elem` in its class-name
    // form, `spell` as written.
    static Tensor* __wrap(TensorStorage* s, u64 offset, u64 rank, u8* elem, u8* spell)
        {
        Tensor* t = new Tensor();
        t._storage = s;
        t._offset = offset;
        t._rank = rank;
        t._elem = elem;
        t._spell = spell;
        t._code = _tensor_dtype_of(elem);
        return t;
        }

    // as<T, R>(): holds it `elem` (class-name form) and `rank`? Otherwise the
    // program stops, saying what it holds and what was asked (`spell`).
    void __as(u8* elem, u64 rank, u8* spell)
        {
        if (_elem != (u8*)0 && _tensor_same(_elem, elem) && _rank == rank && _storage != (TensorStorage*)0)
            return;
        _xt_tensor_put("\n=== xcc: a Tensor viewed as a tensor it does not hold ===\n  '");
        _xt_tensor_put(_name.cString());
        _xt_tensor_put("' holds ");
        if (_storage == (TensorStorage*)0)
            _xt_tensor_put("nothing (no storage)");
        else
            _xt_tensor_put(Tensor._holds(_code, _spell, _rank, &_shape[0]).cString());
        _xt_tensor_put(", not tensor<");
        _xt_tensor_put(spell);
        _xt_tensor_put(", ");
        _xt_tensor_putNum(rank);
        _xt_tensor_put(">\n");
        _xt_tensor_stop();
        }

    // ── Block-scaled (MX) tensors ────────────────────────────────────────

    // A storage over t's bytes from its first element, for n elements of
    // `bits` bits: shared with t's storage where the par runtime keeps a
    // registry of its blocks (TensorStorage.borrow), a copy elsewhere.
    static TensorStorage* _share(Tensor* t, u64 n, u64 bits)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        return TensorStorage.borrow(t.bytes(), n, bits, (pointer)t._storage);
#else
        TensorStorage* s = TensorStorage.alloc(n, bits);
        u8* src = t.bytes();
        for (u64 i = 0; i < s.bytes; i++)
            s.data[i] = src[i];
        return s;
#endif
        }

    static String* _mxMessage(Tensor* e, Tensor* s, u8* what)
        {
        String* m = String.withCString("Tensor.mx('");
        m.append(e._name);
        m.appendCString("', '");
        m.append(s._name);
        m.appendCString("'): ");
        m.appendCString(what);
        return m;
        }

    // A block-scaled tensor (tensor<mxfp4, R>, mxfp8, mxfp8e5 or mxint8:
    // blocks of 32 along the last dimension) from its elements and its scale
    // bytes, as safetensors files keep them: `scales` is U8 or F8_E8M0, one
    // byte a block, shaped [..., nb]; `elements` is either U8 shaped
    // [..., nb, 16] (two f4 elements a byte, the first in the low nibble: the
    // `_blocks` tensors of MXFP4 checkpoints), or F4, F8_E4M3, F8_E5M2 or I8
    // shaped [..., n] with nb = n / 32 rounded up. No copy: the result shares
    // both storages (on wasm32, the Atari ST and armv7 it copies them).
    static Tensor* mx(Tensor* elements, Tensor* scales) throws
        {
        if (elements == (Tensor*)0 || scales == (Tensor*)0 || elements._storage == (TensorStorage*)0 ||
            scales._storage == (TensorStorage*)0)
            throw new TensorError(String.withCString("Tensor.mx: a tensor with no storage"));
        if (scales._code != 4 && scales._code != 8)
            throw new TensorError(Tensor._mxMessage(elements, scales, "the scales are U8 or F8_E8M0"));
        if (!elements.isContiguous() || !scales.isContiguous())
            throw new TensorError(Tensor._mxMessage(elements, scales, "the elements and scales must be contiguous"));
        u64 q = scales._rank;
        if (q == 0)
            throw new TensorError(Tensor._mxMessage(elements, scales, "the scales have no dimensions"));
        u64 nb = scales._shape[q - 1];
        u32 c = elements._code;
        bool packed = c == 4;
        if (!(packed || c == 1 || c == 7 || c == 6 || c == 5))
            throw new TensorError(Tensor._mxMessage(elements, scales, "the elements are U8 (f4 pairs), F4, F8_E4M3, F8_E5M2 or I8"));
        bool fits = elements._rank == (packed ? q + 1 : q);
        for (u64 k = 0; k + 1 < q && fits; k++)
            if (elements._shape[k] != scales._shape[k])
                fits = false;
        u64 n = 0;
        if (fits && packed)
            {
            fits = elements._shape[q - 1] == nb && elements._shape[q] == 16;
            n = nb * 32;
            }
        else if (fits)
            {
            n = elements._shape[q - 1];
            fits = (n + 31) / 32 == nb;
            }
        if (!fits)
            {
            String* m = String.withCString("elements ");
            m.append(Tensor._describe(c, elements._rank, &elements._shape[0]));
            m.appendCString(" do not match scales ");
            m.append(Tensor._describe(scales._code, q, &scales._shape[0]));
            m.appendCString(packed ? ": U8 elements are [..., nb, 16] for scales [..., nb]"
                                   : ": elements [..., n] take scales [..., n / 32 rounded up]");
            throw new TensorError(Tensor._mxMessage(elements, scales, m.cString()));
            }
        if (c == 1 && (elements._offset & 1) != 0)
            throw new TensorError(Tensor._mxMessage(elements, scales, "the F4 elements do not start on a byte"));
        Tensor* t = new Tensor();
        String* nm = String.withString(elements._name);
        if (nm.hasSuffix(String.withCString("_blocks")))
            nm = String.withBytes(nm.cString(), nm.byteLength() - 7);
        t._name = nm;
        t._metadata = elements._metadata;
        t._rank = q;
        u64 total = 1;
        for (u64 k = 0; k + 1 < q; k++)
            {
            t._shape[k] = scales._shape[k];
            total = total * scales._shape[k];
            }
        t._shape[q - 1] = n;
        u64 st = 1;
        u64 sst = 1;
        u64 k = q;
        while (k > 0)
            {
            k = k - 1;
            t._stride[k] = st;
            t._sstride[k] = sst;
            st = st * t._shape[k];
            sst = sst * scales._shape[k];
            }
        u64 bits = (packed || c == 1) ? 4 : 8;
        t._storage = Tensor._share(elements, total * n, bits);
        t._storage.scales = Tensor._share(scales, total * nb, 8);
        t._storage.sdata = t._storage.scales.data;
        if (bits == 4)
            {
            t._elem = "mx_f4_32";
            t._spell = "mxfp4";
            }
        else if (c == 7)
            {
            t._elem = "mx_f8_32";
            t._spell = "mxfp8";
            }
        else if (c == 6)
            {
            t._elem = "mx_f8_e5m2_32";
            t._spell = "mxfp8e5";
            }
        else
            {
            t._elem = "mx_i8_32";
            t._spell = "mxint8";
            }
        return t;
        }

    // `tensors` with each pair `<x>_blocks` and `<x>_scales` that Tensor.mx
    // takes (the MXFP4 checkpoints' convention) replaced by one block-scaled
    // tensor `<x>`; every other tensor as it was. A pair Tensor.mx refuses is
    // an error.
    static Map<String, Tensor>* combineMx(Map<String, Tensor>* tensors) throws
        {
        Map<String, Tensor>* out = new Map();
        Array* keys = tensors.allKeys();
        String* bs = String.withCString("_blocks");
        String* ss = String.withCString("_scales");
        for (u32 j = 0; j < keys.count(); j++)
            {
            String* key = (String*)keys.get(j);
            String* base = (String*)0;
            if (key.hasSuffix(bs))
                base = String.withBytes(key.cString(), key.byteLength() - 7);
            else if (key.hasSuffix(ss))
                {
                String* b = String.withBytes(key.cString(), key.byteLength() - 7);
                String* bk = String.withString(b);
                bk.append(bs);
                if (tensors.containsKey(bk))
                    continue;
                }
            if (base != (String*)0)
                {
                String* sk = String.withString(base);
                sk.append(ss);
                Tensor* sc = tensors.get(sk);
                if (sc != (Tensor*)0)
                    {
                    Tensor* el = tensors.get(key);
                    Tensor* m = Tensor.mx(el, sc);
                    m._name = base;
                    out.set(base, m);
                    continue;
                    }
                }
            out.set(key, tensors.get(key));
            }
        return out;
        }

    // ── Messages ─────────────────────────────────────────────────────────

    static String* _fileMessage(String* path, u8* what)
        {
        return Tensor._fileMessageS(path, String.withCString(what));
        }

    static String* _fileMessageS(String* path, String* what)
        {
        String* s = String.withCString("safetensors: ");
        s.append(path);
        s.appendCString(": ");
        s.append(what);
        return s;
        }

    static void _appendShape(String* s, u64 rank, u64* shape)
        {
        s.appendByte('[');
        for (u64 k = 0; k < rank; k++)
            {
            if (k > 0)
                s.appendCString(", ");
            s.append(String.withU64(shape[k]));
            }
        s.appendByte(']');
        }

    // "F32 [2, 3]".
    static String* _describe(u32 code, u64 rank, u64* shape)
        {
        String* s = String.withCString(_tensor_dtype_name(code));
        s.appendByte(' ');
        Tensor._appendShape(s, rank > 8 ? 8 : rank, shape);
        return s;
        }

    // What a Tensor holds, for as<T, R>()'s report: "tensor<f32, 2> [3, 4]
    // (F32)", "F6_E2M3 [8], which no tensor<T, R> holds", "a scalar (F32)".
    static String* _holds(u32 code, u8* spell, u64 rank, u64* shape)
        {
        String* s = String.withCString("");
        if (rank == 0)
            {
            s.appendCString("a scalar");
            if (code != _TENSOR_NONE)
                {
                s.appendCString(" (");
                s.appendCString(_tensor_dtype_name(code));
                s.appendCString(")");
                }
            return s;
            }
        if (spell == (u8*)0)
            {
            s.append(Tensor._describe(code, rank, shape));
            s.appendCString(", which no tensor<T, R> holds");
            return s;
            }
        s.appendCString("tensor<");
        s.appendCString(spell);
        s.appendCString(", ");
        s.append(String.withU64(rank));
        s.appendCString("> ");
        Tensor._appendShape(s, rank, shape);
        if (code != _TENSOR_NONE)
            {
            s.appendCString(" (");
            s.appendCString(_tensor_dtype_name(code));
            s.appendCString(")");
            }
        return s;
        }

    // ── Loading ──────────────────────────────────────────────────────────

    static Map<String, Tensor>* load(u8* path) throws
        {
        String* p = String.withCString(path);
        return Tensor.load(p);
        }

    // Every tensor of the safetensors file at `path`, by name, in the order
    // of their data.
    static Map<String, Tensor>* load(String* path) throws
        {
        _TensorFile* f = _TensorFile.opened(path);
        u64 len = f.fileSize;
        if (len < 8)
            {
            String* m = String.withCString("the file holds ");
            m.append(String.withU64(len));
            m.appendCString(len == 1 ? " byte, fewer than the 8 of the header's length" : " bytes, fewer than the 8 of the header's length");
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        u8 lb[8];
        if (!f.read(0, &lb[0], 8))
            throw new TensorError(Tensor._fileMessage(path, "cannot be read"));
        u64 hn = 0;
        for (u32 k = 0; k < 8; k++)
            hn = hn | ((u64)lb[k] << (8 * k));
        if (hn > 100000000)
            {
            String* m = String.withCString("the header's length, ");
            m.append(String.withU64(hn));
            m.appendCString(" bytes, is more than the 100000000 allowed");
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        if (hn > len - 8)
            {
            String* m = String.withCString("the header's length, ");
            m.append(String.withU64(hn));
            m.appendCString(" bytes, runs past the end of the file (");
            m.append(String.withU64(len));
            m.appendCString(" bytes)");
            throw new TensorError(Tensor._fileMessageS(path, m));
            }
        u8* hp = (u8*)0;
        u8* own = (u8*)0;
        if (f.base != (u8*)0)
            hp = f.base + 8;
        else
            {
            own = new u8[hn == 0 ? 1 : hn];
            hp = own;
            if (!f.read(8, own, hn))
                throw new TensorError(Tensor._fileMessage(path, "cannot be read"));
            }
        Map<String, Tensor>* out = Tensor._parse(f, path, hp, hn);
        if (own != (u8*)0)
            delete own;
        f.finish();
        return out;
        }

    static Map<String, Tensor>* _parse(_TensorFile* f, String* path, u8* hp, u64 hn) throws
        {
        // The header is UTF-8 text.
        u64 i = 0;
        while (i < hn)
            {
            u8 c = hp[i];
            if (c < $80)
                {
                i = i + 1;
                continue;
                }
            u64 more = 0;
            u32 cp = 0;
            if (c >= $C2 && c < $E0)
                {
                more = 1;
                cp = (u32)(c & $1F);
                }
            else if (c >= $E0 && c < $F0)
                {
                more = 2;
                cp = (u32)(c & $0F);
                }
            else if (c >= $F0 && c < $F5)
                {
                more = 3;
                cp = (u32)(c & $07);
                }
            bool bad = more == 0 || i + more >= hn;
            for (u64 k = 1; k <= more && !bad; k++)
                {
                if ((hp[i + k] & $C0) != $80)
                    bad = true;
                cp = (cp << 6) | (u32)(hp[i + k] & $3F);
                }
            if (more == 2 && (cp < $800 || (cp >= $D800 && cp < $E000)))
                bad = true;
            if (more == 3 && (cp < $10000 || cp > $10FFFF))
                bad = true;
            if (bad)
                {
                String* m = String.withCString("the header is not UTF-8 text at byte ");
                m.append(String.withU64(i));
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            i = i + more + 1;
            }
        _TensorHeader* h = new _TensorHeader();
        h.p = hp;
        h.n = hn;
        h.at = 0;
        h.path = path;
        if (hn == 0 || hp[0] != '{')
            throw new TensorError(Tensor._fileMessage(path, "the header does not start with '{'"));
        Array* entries = new Array();
        Map<String, _TensorEntry>* seen = new Map();
        Map<String, String>* meta = (Map<String, String>*)0;
        h.expect('{', "'{' expected");
        if (h.peek('}'))
            h.at = h.at + 1;
        else
            while (true)
                {
                String* name = h.str();
                h.expect(':', "':' expected");
                if (name.equals(String.withCString("__metadata__")))
                    {
                    if (meta != (Map<String, String>*)0)
                        throw new TensorError(Tensor._fileMessage(path, "__metadata__ appears twice"));
                    meta = h.metadata();
                    }
                else
                    {
                    if (seen.containsKey(name))
                        {
                        String* m = String.withCString("tensor '");
                        m.append(name);
                        m.appendCString("' appears twice in the header");
                        throw new TensorError(Tensor._fileMessageS(path, m));
                        }
                    _TensorEntry* e = h.entry(name);
                    seen.set(name, e);
                    entries.add(e);
                    }
                if (h.peek(','))
                    {
                    h.at = h.at + 1;
                    continue;
                    }
                h.expect('}', "',' or '}' expected");
                break;
                }
        h.ws();
        if (h.at != hn)
            h.fail("text after the header's object");
        if (meta == (Map<String, String>*)0)
            meta = new Map();

        // The data: in range, in order, no overlaps, no gaps, nothing after.
        u64 dataLen = f.fileSize - 8 - hn;
        u32 n = entries.count();
        u64* k1 = new u64[n == 0 ? 1 : n];
        u64* k2 = new u64[n == 0 ? 1 : n];
        for (u32 j = 0; j < n; j++)
            {
            _TensorEntry* e = (_TensorEntry*)entries.get(j);
            if (e.end > dataLen)
                {
                String* m = String.withCString("tensor '");
                m.append(e.name);
                m.appendCString("': data_offsets [");
                m.append(String.withU64(e.begin));
                m.appendCString(", ");
                m.append(String.withU64(e.end));
                m.appendCString("] run past the end of the data (");
                m.append(String.withU64(dataLen));
                m.appendCString(dataLen == 1 ? " byte)" : " bytes)");
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            k1[j] = e.begin;
            k2[j] = e.end;
            }
        u32* order = new u32[n == 0 ? 1 : n];
        _tensor_sort(order, n, k1, k2, (Array*)0);
        delete k1;
        delete k2;
        u64 pos = 0;
        _TensorEntry* prev = (_TensorEntry*)0;
        for (u32 j = 0; j < n; j++)
            {
            _TensorEntry* e = (_TensorEntry*)entries.get(order[j]);
            if (e.begin < pos)
                {
                String* m = String.withCString("tensors '");
                m.append(prev.name);
                m.appendCString("' and '");
                m.append(e.name);
                m.appendCString("' overlap: [");
                m.append(String.withU64(prev.begin));
                m.appendCString(", ");
                m.append(String.withU64(prev.end));
                m.appendCString("] and [");
                m.append(String.withU64(e.begin));
                m.appendCString(", ");
                m.append(String.withU64(e.end));
                m.appendCString("]");
                delete order;
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            if (e.begin > pos)
                {
                String* m = String.withCString("tensor '");
                m.append(e.name);
                m.appendCString("' starts at byte ");
                m.append(String.withU64(e.begin));
                if (prev == (_TensorEntry*)0)
                    m.appendCString(" of the data, not 0");
                else
                    {
                    m.appendCString(", but '");
                    m.append(prev.name);
                    m.appendCString("' ends at ");
                    m.append(String.withU64(pos));
                    }
                m.appendCString(": the data must leave no gaps");
                delete order;
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            pos = e.end;
            if (e.end > e.begin || prev == (_TensorEntry*)0)
                prev = e;
            }
        if (pos != dataLen)
            {
            String* m = String.withCString("the data holds ");
            m.append(String.withU64(dataLen));
            m.appendCString(" bytes, but the tensors end at ");
            m.append(String.withU64(pos));
            delete order;
            throw new TensorError(Tensor._fileMessageS(path, m));
            }

        // The tensors, in the order of their data.
        Map<String, Tensor>* out = new Map();
        u64 start = 8 + hn;
        for (u32 j = 0; j < n; j++)
            {
            _TensorEntry* e = (_TensorEntry*)entries.get(order[j]);
            Tensor* t = new Tensor();
            t._name = e.name;
            t._code = e.code;
            t._elem = _tensor_dtype_elem(e.code);
            t._spell = _tensor_dtype_spell(e.code);
            t._rank = e.rank;
            t._metadata = meta;
            u64 st = 1;
            u64 k = e.rank;
            while (k > 0)
                {
                k = k - 1;
                t._shape[k] = e.shape[k];
                t._stride[k] = st;
                st = st * e.shape[k];
                }
            u64 bits = _tensor_dtype_bits(e.code);
            u64 at = start + e.begin;
            u64 size = bits >= 8 ? bits / 8 : 1;
#if OS_windows || OS_unix
            bool borrow = f.base != (u8*)0 && at >= 64 && at % size == 0;
#else
            bool borrow = false;
#endif
            if (borrow)
                t._storage = TensorStorage.borrow(f.base + at, e.count, bits, (pointer)f);
            else
                {
                t._storage = TensorStorage.alloc(e.count, bits);
                if (!f.read(at, t._storage.data, e.end - e.begin))
                    {
                    delete order;
                    throw new TensorError(Tensor._fileMessage(path, "cannot be read"));
                    }
#if ARCH_m68k
                _tensor_swap(t._storage.data, e.end - e.begin, _tensor_swap_unit(e.code));
#endif
                }
            out.set(e.name, t);
            }
        delete order;
        return out;
        }

    // ── Saving ───────────────────────────────────────────────────────────

    static void save(Map<String, Tensor>* tensors, u8* path) throws
        {
        String* p = String.withCString(path);
        Tensor.save(tensors, p);
        }

    // Writes `tensors` to `path` as a safetensors file, each under its key in
    // the map. Tensors go in the order the reference writer uses (the larger
    // elements first, then by name), the header padded with spaces to a
    // multiple of 8 bytes, so every element is aligned in the file and a file
    // read and saved again is the same file.
    static void save(Map<String, Tensor>* tensors, String* path) throws
        {
        if (tensors == (Map<String, Tensor>*)0)
            throw new TensorError(Tensor._fileMessage(path, "no tensors to save"));
        Array* names = tensors.allKeys();
        u32 n = names.count();
        Array* list = new Array();
        Map<String, String>* meta = new Map();
        Map<String, String>* metaFrom = new Map();
        u64* k1 = new u64[n == 0 ? 1 : n];
        for (u32 j = 0; j < n; j++)
            {
            String* name = (String*)names.get(j);
            Tensor* t = tensors.get(name);
            list.add(t);
            String* m = String.withCString("tensor '");
            m.append(name);
            m.appendCString("' ");
            if (name.equals(String.withCString("__metadata__")))
                {
                m.appendCString("has the name the header keeps for the metadata");
                delete k1;
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            if (t == (Tensor*)0 || t._storage == (TensorStorage*)0)
                {
                m.appendCString("has no storage");
                delete k1;
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            if (t._code == _TENSOR_NONE)
                {
                m.appendCString("holds ");
                m.append(Tensor._holds(t._code, t._spell, t._rank, &t._shape[0]));
                if (t._storage.scales != (TensorStorage*)0)
                    m.appendCString(", which is block-scaled: save its elements() and scales() as two tensors");
                else
                    m.appendCString(", which safetensors has no dtype for");
                delete k1;
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            if ((t.count() * _tensor_dtype_bits(t._code)) % 8 != 0)
                {
                m.append(Tensor._describe(t._code, t._rank, &t._shape[0]));
                m.appendCString(" does not fill a whole number of bytes");
                delete k1;
                throw new TensorError(Tensor._fileMessageS(path, m));
                }
            k1[j] = (u64)(_TENSOR_DTYPES - 1 - t._code);
            // The metadata of all of them, which must agree.
            Map<String, String>* tm = t._metadata;
            if (tm != (Map<String, String>*)0)
                {
                Array* mk = tm.allKeys();
                for (u32 q = 0; q < mk.count(); q++)
                    {
                    String* key = (String*)mk.get(q);
                    String* v = tm.get(key);
                    String* had = meta.get(key);
                    if (had == (String*)0)
                        {
                        meta.set(key, v);
                        metaFrom.set(key, name);
                        }
                    else if (!had.equals(v))
                        {
                        String* c = String.withCString("tensors '");
                        c.append(metaFrom.get(key));
                        c.appendCString("' and '");
                        c.append(name);
                        c.appendCString("' give the metadata '");
                        c.append(key);
                        c.appendCString("' different values");
                        delete k1;
                        throw new TensorError(Tensor._fileMessageS(path, c));
                        }
                    }
                }
            }
        u32* order = new u32[n == 0 ? 1 : n];
        _tensor_sort(order, n, k1, k1, names);
        delete k1;

        // The header: the metadata (its keys in byte order), then each tensor.
        String* hdr = String.withCString("{");
        bool first = true;
        if (meta.count() > 0)
            {
            hdr.appendCString("\"__metadata__\":{");
            Array* mk = meta.allKeys();
            u32 mn = mk.count();
            u64* z = new u64[mn == 0 ? 1 : mn];
            for (u32 q = 0; q < mn; q++)
                z[q] = 0;
            u32* mo = new u32[mn == 0 ? 1 : mn];
            _tensor_sort(mo, mn, z, z, mk);
            for (u32 q = 0; q < mn; q++)
                {
                String* key = (String*)mk.get(mo[q]);
                if (q > 0)
                    hdr.appendByte(',');
                Tensor._quote(hdr, key);
                hdr.appendByte(':');
                Tensor._quote(hdr, meta.get(key));
                }
            delete z;
            delete mo;
            hdr.appendByte('}');
            first = false;
            }
        u64 pos = 0;
        for (u32 j = 0; j < n; j++)
            {
            String* name = (String*)names.get(order[j]);
            Tensor* t = (Tensor*)list.get(order[j]);
            if (!first)
                hdr.appendByte(',');
            first = false;
            Tensor._quote(hdr, name);
            hdr.appendCString(":{\"dtype\":\"");
            hdr.appendCString(_tensor_dtype_name(t._code));
            hdr.appendCString("\",\"shape\":[");
            for (u64 k = 0; k < t._rank; k++)
                {
                if (k > 0)
                    hdr.appendByte(',');
                hdr.append(String.withU64(t._shape[k]));
                }
            u64 size = t.count() * _tensor_dtype_bits(t._code) / 8;
            hdr.appendCString("],\"data_offsets\":[");
            hdr.append(String.withU64(pos));
            hdr.appendByte(',');
            hdr.append(String.withU64(pos + size));
            hdr.appendCString("]}");
            pos = pos + size;
            }
        hdr.appendByte('}');
        while (hdr.byteLength() % 8 != 0)
            hdr.appendByte(' ');

        i32 fh = _xt_file_open(path.cString(), "wb");
        if (fh < 0)
            {
            delete order;
            throw new TensorError(Tensor._fileMessage(path, "cannot be written"));
            }
        u8 lb[8];
        u64 hn = (u64)hdr.byteLength();
        for (u32 k = 0; k < 8; k++)
            lb[k] = (u8)((hn >> (8 * k)) & $FF);
        bool ok = _xt_file_write(fh, &lb[0], 8) == 8 && _xt_file_write(fh, hdr.cString(), (u32)hn) == (i32)hn;
        u8* buf = new u8[$100000];
        for (u32 j = 0; j < n && ok; j++)
            ok = Tensor._writeData(fh, (Tensor*)list.get(order[j]), buf);
        delete buf;
        delete order;
        _xt_file_close(fh);
        if (!ok)
            throw new TensorError(Tensor._fileMessage(path, "cannot be written"));
        }

    // A JSON string, as the reference writer escapes one.
    static void _quote(String* s, String* v)
        {
        s.appendByte('"');
        u8* p = v.cString();
        u32 n = v.byteLength();
        for (u32 i = 0; i < n; i++)
            {
            u8 c = p[i];
            if (c == '"' || c == '\\')
                {
                s.appendByte('\\');
                s.appendByte(c);
                }
            else if (c == 8)
                s.appendCString("\\b");
            else if (c == 12)
                s.appendCString("\\f");
            else if (c == 10)
                s.appendCString("\\n");
            else if (c == 13)
                s.appendCString("\\r");
            else if (c == 9)
                s.appendCString("\\t");
            else if (c < $20)
                {
                u8* hex = "0123456789abcdef";
                s.appendCString("\\u00");
                s.appendByte(hex[c >> 4]);
                s.appendByte(hex[c & 15]);
                }
            else
                s.appendByte(c);
            }
        s.appendByte('"');
        }

    // The elements of t, in order, contiguous: through `buf` (1 MB), a chunk
    // at a time.
    static bool _writeData(i32 fh, Tensor* t, u8* buf)
        {
        u64 bits = t._storage.bits;
        u64 total = t.count();
        if (total == 0)
            return true;
        u8* data = t._storage.data;
        u64 fill = 0;
        if (t.isContiguous() && (bits % 8 == 0 || (t._offset * bits) % 8 == 0))
            {
            u8* src = data + ((t._offset * bits) >> 3);
            u64 n = (total * bits) >> 3;
            u64 done = 0;
            while (done < n)
                {
                u64 c = n - done;
                if (c > $100000)
                    c = $100000;
                for (u64 i = 0; i < c; i++)
                    buf[i] = src[done + i];
#if ARCH_m68k
                _tensor_swap(buf, c, _tensor_swap_unit(t._code));
#endif
                if (_xt_file_write(fh, buf, (u32)c) != (i32)c)
                    return false;
                done = done + c;
                }
            return true;
            }
        // Strided: element by element, an index for each dimension.
        u64 idx[8];
        for (u64 k = 0; k < t._rank; k++)
            idx[k] = 0;
        u64 size = bits / 8;
        bool half = false;
        for (u64 e = 0; e < total; e++)
            {
            u64 at = t._offset;
            for (u64 k = 0; k < t._rank; k++)
                at = at + idx[k] * t._stride[k];
            if (bits == 4)
                {
                u8 v = (u8)((data[at >> 1] >> ((at & 1) * 4)) & 15);
                if (!half)
                    buf[fill] = v;
                else
                    {
                    buf[fill] = buf[fill] | (u8)(v << 4);
                    fill = fill + 1;
                    }
                half = !half;
                }
            else
                {
                u8* src = data + at * size;
                for (u64 b = 0; b < size; b++)
                    buf[fill + b] = src[b];
                fill = fill + size;
                }
            if (fill + 8 > $100000)
                {
#if ARCH_m68k
                _tensor_swap(buf, fill, _tensor_swap_unit(t._code));
#endif
                if (_xt_file_write(fh, buf, (u32)fill) != (i32)fill)
                    return false;
                fill = 0;
                }
            u64 k = t._rank;
            while (k > 0)
                {
                k = k - 1;
                idx[k] = idx[k] + 1;
                if (idx[k] < t._shape[k])
                    break;
                idx[k] = 0;
                }
            }
#if ARCH_m68k
        _tensor_swap(buf, fill, _tensor_swap_unit(t._code));
#endif
        if (fill > 0 && _xt_file_write(fh, buf, (u32)fill) != (i32)fill)
            return false;
        return true;
        }
    }
