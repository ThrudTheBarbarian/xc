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
// load(bytes, name) and loadGGUF(bytes, name) take a file's bytes already in
// memory, as a Bundle resource answers them (on wasm32, where a page has no
// files, the way to load weights): every target borrows from them as from a
// mapping, under the same alignment rule, and the bytes stay while a tensor
// uses them.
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
i32 open(u8* path, i32 flags, ...);   // variadic, as C declares it (FileHandle passes a mode)
i32 close(i32 fd);
i64 lseek(i32 fd, i64 offset, i32 whence);
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
i32 munmap(pointer addr, u64 len);
#if OS_macos
// A mapped file in the par registry, so a GPU can bind its tensors where
// they lie (#927): see _TensorFile.open.
void _xtc_simd_register(pointer p, u64 bytes);
void _xtc_simd_unregister(pointer p);
#endif
#endif

// ═════════════════════════════════════════════════════════════════════════════
// dtypes, in the order the reference writer sorts by (it writes the largest
// first, so every tensor of a file it writes is aligned).
// ═════════════════════════════════════════════════════════════════════════════

#define _TENSOR_DTYPES 20
#define _TENSOR_NONE 255
#define _TENSOR_GGML 32    // the code of ggml block type g is 32 + g
#define _GGML_TYPES 42

// Is c the code of a ggml block type (Q4_K, ...)?
bool _tensor_blocks(u32 c)
    {
    return c >= _TENSOR_GGML && c < _TENSOR_GGML + _GGML_TYPES;
    }

// ggml's types, by number: the name, the elements a block holds and the bytes
// it takes (0 for a number ggml does not use, or no longer reads).
u8* _ggml_name(u32 g)
    {
    if (g == 0) return "F32";
    if (g == 1) return "F16";
    if (g == 2) return "Q4_0";
    if (g == 3) return "Q4_1";
    if (g == 6) return "Q5_0";
    if (g == 7) return "Q5_1";
    if (g == 8) return "Q8_0";
    if (g == 9) return "Q8_1";
    if (g == 10) return "Q2_K";
    if (g == 11) return "Q3_K";
    if (g == 12) return "Q4_K";
    if (g == 13) return "Q5_K";
    if (g == 14) return "Q6_K";
    if (g == 15) return "Q8_K";
    if (g == 16) return "IQ2_XXS";
    if (g == 17) return "IQ2_XS";
    if (g == 18) return "IQ3_XXS";
    if (g == 19) return "IQ1_S";
    if (g == 20) return "IQ4_NL";
    if (g == 21) return "IQ3_S";
    if (g == 22) return "IQ2_S";
    if (g == 23) return "IQ4_XS";
    if (g == 24) return "I8";
    if (g == 25) return "I16";
    if (g == 26) return "I32";
    if (g == 27) return "I64";
    if (g == 28) return "F64";
    if (g == 29) return "IQ1_M";
    if (g == 30) return "BF16";
    if (g == 34) return "TQ1_0";
    if (g == 35) return "TQ2_0";
    if (g == 39) return "MXFP4";
    if (g == 40) return "NVFP4";
    if (g == 41) return "Q1_0";
    return "";
    }

u64 _ggml_block(u32 g)
    {
    if (g >= _GGML_TYPES || _ggml_name(g)[0] == 0) return 0;
    if (g <= 1 || (g >= 24 && g <= 28) || g == 30) return 1;
    if (g <= 9 || g == 20 || g == 39) return 32;
    if (g == 40) return 64;
    if (g == 41) return 128;
    return 256;
    }

u64 _ggml_bytes(u32 g)
    {
    if (g == 0 || g == 26) return 4;
    if (g == 1 || g == 25 || g == 30) return 2;
    if (g == 24) return 1;
    if (g == 27 || g == 28) return 8;
    if (g == 2 || g == 20) return 18;
    if (g == 3) return 20;
    if (g == 6) return 22;
    if (g == 7) return 24;
    if (g == 8) return 34;
    if (g == 9) return 36;
    if (g == 10) return 84;
    if (g == 11 || g == 21) return 110;
    if (g == 12) return 144;
    if (g == 13) return 176;
    if (g == 14) return 210;
    if (g == 15) return 292;
    if (g == 16 || g == 35) return 66;
    if (g == 17) return 74;
    if (g == 18) return 98;
    if (g == 19) return 50;
    if (g == 22) return 82;
    if (g == 23) return 136;
    if (g == 29) return 56;
    if (g == 34) return 54;
    if (g == 39) return 17;
    if (g == 40) return 36;
    if (g == 41) return 18;
    return 0;
    }

// The dtype a ggml type loads as: the safetensors dtype of a plain type, MXFP4
// none (it loads as mxfp4), every other block type 32 + g.
u32 _ggml_code(u32 g)
    {
    if (g == 0) return 15;
    if (g == 1) return 11;
    if (g == 30) return 12;
    if (g == 28) return 17;
    if (g == 24) return 5;
    if (g == 25) return 9;
    if (g == 26) return 13;
    if (g == 27) return 18;
    if (g == 39) return _TENSOR_NONE;
    return _TENSOR_GGML + g;
    }

u8* _tensor_dtype_name(u32 c)
    {
    if (_tensor_blocks(c))
        return _ggml_name(c - _TENSOR_GGML);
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
    if (_tensor_blocks(c)) return 0;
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
    Data* data;    // the bytes base points into when they came as a Data, else null

    void init(void)
        {
        base = (u8*)0;
        fileSize = 0;
        handle = -1;
        at = 0;
        data = (Data*)0;
        }

    // A file's bytes already in memory (a Bundle resource, a download): read
    // where they lie, as a mapping is, the tensors borrowing from them while
    // they are kept.
    static _TensorFile* withData(Data* d)
        {
        _TensorFile* f = new _TensorFile();
        f.data = d;
        f.base = d.bytes();
        f.fileSize = (u64)d.length();
        return f;
        }

    // The file at `path`, mapped or opened; a TensorError when it cannot be.
    static _TensorFile* opened(String* path) throws
        {
        return _TensorFile.openedAs(path, false);
        }

    // The same, its messages naming GGUF when `gguf`.
    static _TensorFile* openedAs(String* path, bool gguf) throws
        {
        _TensorFile* f = new _TensorFile();
#if OS_windows
        // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL.
        u64 h = CreateFileA(path.cString(), (u32)$80000000, 1, (pointer)0, 3, $80, 0);
        if (h == (u64)0 - (u64)1)
            throw new TensorError(Tensor._openMessage(path, "cannot be opened", gguf));
        i64 size = 0;
        if (GetFileSizeEx(h, &size) == 0)
            {
            CloseHandle(h);
            throw new TensorError(Tensor._openMessage(path, "cannot be read", gguf));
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
                throw new TensorError(Tensor._openMessage(path, "cannot be mapped", gguf));
            }
        else
            CloseHandle(h);
#elif OS_unix
        i32 fd = open(path.cString(), 0);
        if (fd < 0)
            throw new TensorError(Tensor._openMessage(path, "cannot be opened", gguf));
        i64 size = lseek(fd, 0, 2);
        if (size < 0)
            {
            close(fd);
            throw new TensorError(Tensor._openMessage(path, "cannot be read", gguf));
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
                throw new TensorError(Tensor._openMessage(path, "cannot be mapped", gguf));
            f.base = (u8*)p;
#if OS_macos
            // In the par registry, as a page-aligned heap block is, so a GPU
            // binds the file's tensors where they lie (Metal: a no-copy
            // buffer, dropped through the free hook at the unmap). macOS
            // only, until CUDA and Vulkan take the free hook too (#927): CUDA
            // pins a registered block and unpins it through the block's own
            // free, which a mapping does not have.
            _xtc_simd_register(p, (f.fileSize + (u64)4095) / (u64)4096 * (u64)4096);
#endif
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
            throw new TensorError(Tensor._openMessage(path, "cannot be opened", gguf));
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
        if (base == (u8*)0 || data != (Data*)0)
            return;
#if OS_windows
        UnmapViewOfFile((pointer)base);
#elif OS_unix
#if OS_macos
        // Out of the par registry first: a device buffer over the mapping
        // goes (the free hook), then the pages.
        _xtc_simd_unregister((pointer)base);
#endif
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
    u32 ggml;      // the ggml type of a GGUF file's tensor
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

#if ARCH_arm64 || ARCH_x86_64 || OS_windows
// ── DLPack (Tensor.fromDLPack, Tensor.toDLPack) ──────────────────────────────

// The dtype of DLPack element code `code` of `bits` bits, or NONE.
u32 _tensor_dlpack_dtype(u32 code, u32 bits)
    {
    if (code == 0)          // kDLInt
        return bits == 8 ? 5 : bits == 16 ? 9 : bits == 32 ? 13 : bits == 64 ? 18 : _TENSOR_NONE;
    if (code == 1)          // kDLUInt
        return bits == 8 ? 4 : bits == 16 ? 10 : bits == 32 ? 14 : bits == 64 ? 19 : _TENSOR_NONE;
    if (code == 2)          // kDLFloat
        return bits == 16 ? 11 : bits == 32 ? 15 : bits == 64 ? 17 : _TENSOR_NONE;
    if (code == 4 && bits == 16)    // kDLBfloat
        return 12;
    if (code == 6 && bits == 8)     // kDLBool
        return 0;
    return _TENSOR_NONE;
    }

// DLPack's element code and bits for dtype c; bits stays 0 when it has none.
void _tensor_dlpack_code(u32 c, u32* code, u32* bits)
    {
    if (c == 5 || c == 9 || c == 13 || c == 18)
        *code = 0;
    else if (c == 4 || c == 10 || c == 14 || c == 19)
        *code = 1;
    else if (c == 11 || c == 15 || c == 17)
        *code = 2;
    else if (c == 12)
        *code = 4;
    else if (c == 0)
        *code = 6;
    else
        return;
    *bits = (u32)_tensor_dtype_bits(c);
    }

typedef void _DLPackDeleter_t(pointer managed);

// A DLManagedTensor's own deleter, called with it.
void _xc_dlpack_release(pointer managed)
    {
    _DLPackDeleter_t* d = *(_DLPackDeleter_t**)(pointer)((u8*)managed + 56);
    if (d != (_DLPackDeleter_t*)0)
        d(managed);
    }

// The deleter of a DLManagedTensor Tensor.toDLPack made: its storage
// released, its memory freed.
void _xc_dlpack_deleter(pointer managed)
    {
    u8* m = (u8*)managed;
    __arc_release(*(pointer*)(pointer)(m + 48));
    delete m;
    }

// What a Tensor.fromDLPack storage borrows from: the producer's deleter runs
// when it goes.
class _DLPackOwner
    {
    pointer managed;

    void dealloc(void)
        {
        _xc_dlpack_release(managed);
        }
    }
#endif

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
    i32 _ggml;             // the ggml type of a tensor loaded from GGUF, else -1
    String* _elemS;        // _elem and _spell when they are built (a tile-scaled tensor's)
    String* _spellS;

    void init(void)
        {
        _name = String.withCString("");
        _code = _TENSOR_NONE;
        _metadata = new Map();
        _ggml = -1;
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

    // The ggml type of a tensor loaded from a GGUF file (0 F32, 12 Q4_K,
    // ...), else -1.
    i32 ggmlType(void)
        {
        return _ggml;
        }

    // How many elements one block of a ggml block type holds (256 for Q4_K),
    // else 1.
    u64 blockLength(void)
        {
        if (_tensor_blocks(_code))
            return _ggml_block(_code - _TENSOR_GGML);
        return 1;
        }

    // The bytes one block of a ggml block type takes (144 for Q4_K), else 0.
    u64 blockBytes(void)
        {
        if (_tensor_blocks(_code))
            return _ggml_bytes(_code - _TENSOR_GGML);
        return 0;
        }

    // The size of one element in bits; 0 for a ggml block type, whose
    // elements share their block's bytes.
    u64 bits(void)
        {
        if (_tensor_blocks(_code))
            return 0;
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
        if (_tensor_blocks(_code))
            return count() / blockLength() * blockBytes();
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

    // as<T, R>()'s check, as an error rather than a stop: for a caller that
    // reports it (a Python module's shim, #774). `what` names the value.
    void __expect(u8* elem, u64 rank, u8* spell, u8* what) throws
        {
        if (_elem != (u8*)0 && _tensor_same(_elem, elem) && _rank == rank && _storage != (TensorStorage*)0)
            return;
        String* m = String.withCString(what);
        m.appendCString(": ");
        if (_storage == (TensorStorage*)0)
            m.appendCString("nothing");
        else
            m.append(Tensor._holds(_code, _spell, _rank, &_shape[0]));
        m.appendCString(" arrived, not tensor<");
        m.appendCString(spell);
        m.appendCString(", ");
        m.append(String.withU64(rank));
        m.appendCString(">");
        throw new TensorError(m);
        }

#if ARCH_arm64 || ARCH_x86_64 || OS_windows
    // ── DLPack ───────────────────────────────────────────────────────────
    // A DLManagedTensor (dlpack.h; the unversioned form `__dlpack__` gives
    // by default): a DLTensor { data, device { type, id }, ndim, dtype
    // { code, bits, lanes }, shape, strides, byte_offset }, then manager_ctx
    // and deleter, 64 bytes on these targets.

    // A Tensor viewing the memory of a DLManagedTensor this takes over: no
    // copy. The CPU's memory, or a device's the CPU can address: pinned host
    // memory (kDLCUDAHost, kDLROCMHost) and CUDA managed memory. The
    // producer's deleter runs when the last view of it goes, or now, when
    // the tensor is refused: memory the CPU cannot address, an element type
    // no tensor<T, R> has, a rank outside 1 to 8, or a negative stride.
    static Tensor* fromDLPack(pointer managed) throws
        {
        return Tensor._fromDLPack(managed, (pointer)0, (Object*)0);
        }

    // The same over memory only a GPU addresses, which `owner` has taken
    // over and stands for at `host` (the par runtime's adoption, #774): the
    // tensor views `host`, and keeps `owner`, whose last release gives the
    // memory back. A refused tensor is left to `owner`.
    static Tensor* fromDLPackOwned(pointer managed, pointer host, Object* owner) throws
        {
        return Tensor._fromDLPack(managed, host, owner);
        }

    static Tensor* _fromDLPack(pointer managed, pointer host, Object* owner) throws
        {
        u8* m = (u8*)managed;
        String* why = (String*)0;
        u8* data = *(u8**)(pointer)m;
        i32 dev = *(i32*)(pointer)(m + 8);
        i32 ndim = *(i32*)(pointer)(m + 16);
        u32 code = (u32)m[20];
        u32 bits = (u32)m[21];
        u32 lanes = (u32)*(u16*)(pointer)(m + 22);
        i64* shape = *(i64**)(pointer)(m + 24);
        i64* strides = *(i64**)(pointer)(m + 32);
        u64 boff = *(u64*)(pointer)(m + 40);
        u32 c = _tensor_dlpack_dtype(code, bits);
        if (owner == (Object*)0 && dev != (i32)1 && dev != (i32)3 && dev != (i32)11 && dev != (i32)13)
            why = String.withFormat("a DLPack tensor on device type %d, whose memory the CPU cannot address", dev);
        else if (lanes != (u32)1 || c == _TENSOR_NONE)
            why = String.withFormat("a DLPack tensor of element code %u, %u bits, %u lanes, which no tensor<T, R> has", code, bits, lanes);
        else if (ndim < (i32)1 || ndim > (i32)8)
            why = String.withFormat("a DLPack tensor of rank %d: a tensor<T, R> has rank 1 to 8", ndim);
        else if (boff % (u64)(bits / (u32)8) != (u64)0)
            why = String.withFormat("a DLPack tensor %lu bytes into its memory, not a whole number of elements", boff);
        Tensor* t = new Tensor();
        u64 span = 1;
        for (u32 k = 0; why == (String*)0 && k < (u32)ndim; k++)
            {
            if (shape[k] < (i64)0 || (strides != (i64*)0 && strides[k] < (i64)0))
                why = String.withCString("a DLPack tensor with a negative shape or stride");
            else
                t._shape[k] = (u64)shape[k];
            }
        if (why != (String*)0)
            {
            if (owner == (Object*)0)
                _xc_dlpack_release(managed);
            throw new TensorError(why);
            }
        // Row major where DLPack gives no strides.
        u64 st = 1;
        u32 k = (u32)ndim;
        while (k > 0)
            {
            k = k - 1;
            t._stride[k] = strides != (i64*)0 ? (u64)strides[k] : st;
            st = st * t._shape[k];
            }
        for (u32 j = 0; j < (u32)ndim; j++)
            {
            if (t._shape[j] == 0)
                span = 0;
            else if (span != 0)
                span = span + (t._shape[j] - 1) * t._stride[j];
            }
        t._name = String.withCString("dlpack");
        t._code = c;
        t._elem = _tensor_dtype_elem(c);
        t._spell = _tensor_dtype_spell(c);
        t._rank = (u64)ndim;
        t._offset = 0;
        if (owner != (Object*)0)
            {
            t._storage = TensorStorage.borrow((u8*)host, span, (u64)bits, (pointer)owner);
            return t;
            }
        _DLPackOwner* o = new _DLPackOwner();
        o.managed = managed;
        t._storage = TensorStorage.borrow(data + boff, span, (u64)bits, (pointer)o);
        return t;
        }

    // A refusal as a TensorError, for code that cannot throw one itself (a
    // Python module's shims, #774).
    static void __refuse(String* message) throws
        {
        throw new TensorError(message);
        }

    // A DLManagedTensor released without being taken: its own deleter runs.
    static void dropDLPack(pointer managed)
        {
        if (managed != (pointer)0)
            _xc_dlpack_release(managed);
        }

    // t as a DLManagedTensor, viewing t's storage, which it keeps until its
    // deleter runs: no copy. Refused for element types DLPack has no code
    // for (f4, f8 and the block-scaled ones).
    static pointer toDLPack(Tensor* t) throws
        {
        u32 code = 0;
        u32 bits = 0;
        if (t._storage != (TensorStorage*)0 && t._storage.scales == (TensorStorage*)0)
            _tensor_dlpack_code(t._code, &code, &bits);
        if (bits == 0)
            {
            String* m = String.withCString("a ");
            m.append(Tensor._holds(t._code, t._spell, t._rank, &t._shape[0]));
            m.appendCString(" has no DLPack form");
            throw new TensorError(m);
            }
        u8* m = new u8[64 + 16 * t._rank];
        i64* shape = (i64*)(pointer)(m + 64);
        i64* strides = (i64*)(pointer)(m + 64 + 8 * t._rank);
        for (u64 k = 0; k < t._rank; k++)
            {
            shape[k] = (i64)t._shape[k];
            strides[k] = (i64)t._stride[k];
            }
        *(u8**)(pointer)m = t._storage.data + t._offset * (u64)(bits / (u32)8);
        *(i32*)(pointer)(m + 8) = (i32)1;
        *(i32*)(pointer)(m + 12) = (i32)0;
        *(i32*)(pointer)(m + 16) = (i32)t._rank;
        m[20] = (u8)code;
        m[21] = (u8)bits;
        *(u16*)(pointer)(m + 22) = (u16)1;
        *(i64**)(pointer)(m + 24) = shape;
        *(i64**)(pointer)(m + 32) = strides;
        *(u64*)(pointer)(m + 40) = (u64)0;
        __arc_retain((pointer)t._storage);
        *(pointer*)(pointer)(m + 48) = (pointer)t._storage;
        *(pointer*)(pointer)(m + 56) = (pointer)&_xc_dlpack_deleter;
        return (pointer)m;
        }
#endif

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
        // Tiles of the last two dimensions, when the shapes say so and blocks
        // of 32 along the last do not fit.
        u64 tile = Tensor._tileOf(elements, scales);
        bool blocks = (scales._code == 4 || scales._code == 8) && elements._code != 4 && elements._rank == scales._rank &&
                      elements._rank > 0 && (elements._shape[elements._rank - 1] + 31) / 32 == scales._shape[scales._rank - 1];
        for (u64 k = 0; blocks && k + 1 < elements._rank; k++)
            if (elements._shape[k] != scales._shape[k])
                blocks = false;
        if (!blocks && tile != 0 && elements._code != 4)
            return Tensor.mxTiles(elements, scales, tile / 512, tile % 512);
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

    // Whether `sc` is the ue8m0 scale tensor of an MXFP8 (or MX-int8)
    // checkpoint's `el`: U8 or F8_E8M0, one byte per 32 elements along the
    // last dimension, every other dimension the same. A block-wise FP8
    // checkpoint's `_scale_inv` (BF16 or F32, one per 128 x 128 tile) is not.
    static bool _mxScaleOf(Tensor* el, Tensor* sc)
        {
        String* ed = el.dtype();
        if (!ed.equals(String.withCString("F8_E4M3")) && !ed.equals(String.withCString("F8_E5M2"))
            && !ed.equals(String.withCString("I8")))
            return false;
        String* sd = sc.dtype();
        if (!sd.equals(String.withCString("U8")) && !sd.equals(String.withCString("F8_E8M0")))
            return false;
        u64 r = el.rank();
        if (r == 0 || sc.rank() != r)
            return false;
        for (u64 k = 0; k + 1 < r; k++)
            if (sc.shape(k) != el.shape(k))
                return false;
        return sc.shape(r - 1) == (el.shape(r - 1) + 31) / 32;
        }

    // `tensors` with each block- or tile-scaled pair replaced by one
    // tensor; every other tensor as it was. The conventions recognised:
    // `<x>_blocks` and `<x>_scales` (the MXFP4 checkpoints'); `<x>` with
    // `<x>_scale_inv` holding one ue8m0 byte per 32 along the last dimension
    // (the MXFP8 checkpoints', `quant_method: mxfp8`); and an F8_E4M3 or
    // F8_E5M2 `<x>` with `<x>_scale_inv`, or `<y>.weight` with `<y>.scale`,
    // holding one scale per tile of the last two dimensions (the block-FP8
    // checkpoints', `quant_method: fp8`), the tile the shapes say. A
    // `_blocks` pair Tensor.mx refuses is an error.
    static Map<String, Tensor>* combineMx(Map<String, Tensor>* tensors) throws
        {
        return Tensor._combine(tensors, 0);
        }

    // The same, the tile taken from the checkpoint's config.json
    // (`weight_block_size`) where it fits the shapes.
    static Map<String, Tensor>* combineMx(Map<String, Tensor>* tensors, String* configPath) throws
        {
        return Tensor._combine(tensors, Tensor._weightBlock(configPath));
        }

    // The weight a `.scale` or `_scale_inv` key belongs to: `<y>.weight` for
    // `<y>.scale`, else 0.
    static String* _dotWeight(String* key)
        {
        String* sc = String.withCString(".scale");
        if (!key.hasSuffix(sc))
            return (String*)0;
        String* b = String.withBytes(key.cString(), key.byteLength() - 6);
        b.appendCString(".weight");
        return b;
        }

    static Map<String, Tensor>* _combine(Map<String, Tensor>* tensors, u64 tile) throws
        {
        Map<String, Tensor>* out = new Map();
        Array* keys = tensors.allKeys();
        String* bs = String.withCString("_blocks");
        String* ss = String.withCString("_scales");
        String* si = String.withCString("_scale_inv");
        for (u32 j = 0; j < keys.count(); j++)
            {
            String* key = (String*)keys.get(j);
            // `<x>` with an MXFP8 `<x>_scale_inv`: one mx tensor named <x>.
            String* ik = String.withString(key);
            ik.append(si);
            Tensor* isc = tensors.get(ik);
            if (isc != (Tensor*)0 && Tensor._mxScaleOf(tensors.get(key), isc))
                {
                Tensor* m = Tensor.mx(tensors.get(key), isc);
                m._name = key;
                out.set(key, m);
                continue;
                }
            // `<x>` with `<x>_scale_inv`, or `<y>.weight` with `<y>.scale`,
            // in tiles.
            if (isc == (Tensor*)0 && key.hasSuffix(String.withCString(".weight")))
                {
                String* dk = String.withBytes(key.cString(), key.byteLength() - 7);
                dk.appendCString(".scale");
                isc = tensors.get(dk);
                }
            u64 tl = Tensor._tileScaleOf(tensors.get(key), isc, tile);
            if (tl != 0)
                {
                Tensor* m = Tensor.mxTiles(tensors.get(key), isc, tl / 512, tl % 512);
                m._name = key;
                out.set(key, m);
                continue;
                }
            if (key.hasSuffix(si))
                {
                String* b = String.withBytes(key.cString(), key.byteLength() - 10);
                Tensor* el = tensors.get(b);
                if (el != (Tensor*)0 && (Tensor._mxScaleOf(el, tensors.get(key)) || Tensor._tileScaleOf(el, tensors.get(key), tile) != 0))
                    continue;
                }
            String* dw = Tensor._dotWeight(key);
            if (dw != (String*)0 && Tensor._tileScaleOf(tensors.get(dw), tensors.get(key), tile) != 0)
                continue;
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

    // ── Tile-scaled tensors ──────────────────────────────────────────────

    // The code of a tile scale's dtype (TensorStorage.xc's: 0 e8m0, 1 bf16,
    // 2 f16, 3 f32), or -1.
    static i32 _tileScaleCode(u32 c)
        {
        if (c == 4 || c == 8)
            return 0;
        if (c == 12)
            return 1;
        if (c == 11)
            return 2;
        if (c == 15)
            return 3;
        return -1;
        }

    // Do elements [..., r, c] and scales [..., sr, sc] fit tiles of tr x tc?
    static bool _tilesFit(Tensor* el, Tensor* sc, u64 tr, u64 tc)
        {
        u64 q = el._rank;
        if (q < 2 || sc._rank != q || tr < 1 || tr > 256 || tc < 1 || tc > 256)
            return false;
        for (u64 k = 0; k + 2 < q; k++)
            if (el._shape[k] != sc._shape[k])
                return false;
        return (el._shape[q - 2] + tr - 1) / tr == sc._shape[q - 2] && (el._shape[q - 1] + tc - 1) / tc == sc._shape[q - 1];
        }

    // The tile the shapes say, as rows * 512 + columns, or 0: the smallest
    // power of two that fits both dimensions (square tiles, as every block-
    // FP8 checkpoint has them), else each dimension divided exactly.
    static u64 _tileOf(Tensor* el, Tensor* sc)
        {
        u64 q = el._rank;
        if (q < 2 || sc._rank != q || sc._shape[q - 2] == 0 || sc._shape[q - 1] == 0)
            return 0;
        for (u64 t = 1; t <= 256; t = t * 2)
            if (Tensor._tilesFit(el, sc, t, t))
                return t * 512 + t;
        u64 tr = (el._shape[q - 2] + sc._shape[q - 2] - 1) / sc._shape[q - 2];
        u64 tc = (el._shape[q - 1] + sc._shape[q - 1] - 1) / sc._shape[q - 1];
        if (Tensor._tilesFit(el, sc, tr, tc))
            return tr * 512 + tc;
        return 0;
        }

    // A tile-scaled tensor, tensor<mx<E, tr x tc, scale: S>, R>, from its
    // elements (F8_E4M3, F8_E5M2, F4 or I8, [..., r, c]) and its scales, one
    // per tile of the last two dimensions ([..., r / tr, c / tc], each
    // rounded up, as block-FP8 checkpoints keep their `weight_scale_inv`):
    // U8 or F8_E8M0 (e8m0), BF16, F16 or F32. An element's value is its
    // pattern's value times its tile's scale (the checkpoints' scale_inv
    // multiplies). No copy: the result shares both storages (on wasm32, the
    // Atari ST and armv7 it copies them).
    static Tensor* mxTiles(Tensor* elements, Tensor* scales, u64 tr, u64 tc) throws
        {
        if (elements == (Tensor*)0 || scales == (Tensor*)0 || elements._storage == (TensorStorage*)0 ||
            scales._storage == (TensorStorage*)0)
            throw new TensorError(String.withCString("Tensor.mx: a tensor with no storage"));
        i32 sc = Tensor._tileScaleCode(scales._code);
        if (sc < 0)
            throw new TensorError(Tensor._mxMessage(elements, scales, "tile scales are U8, F8_E8M0, BF16, F16 or F32"));
        u32 c = elements._code;
        if (!(c == 1 || c == 7 || c == 6 || c == 5))
            throw new TensorError(Tensor._mxMessage(elements, scales, "tile-scaled elements are F4, F8_E4M3, F8_E5M2 or I8"));
        if (!elements.isContiguous() || !scales.isContiguous())
            throw new TensorError(Tensor._mxMessage(elements, scales, "the elements and scales must be contiguous"));
        if (!Tensor._tilesFit(elements, scales, tr, tc))
            {
            String* m = String.withCString("elements ");
            m.append(Tensor._describe(c, elements._rank, &elements._shape[0]));
            m.appendCString(" do not match scales ");
            m.append(Tensor._describe(scales._code, scales._rank, &scales._shape[0]));
            m.appendFormat(" in tiles of %lu x %lu: elements [..., r, c] take scales [..., r / %lu, c / %lu] rounded up", tr, tc, tr,
                           tc);
            throw new TensorError(Tensor._mxMessage(elements, scales, m.cString()));
            }
        if (c == 1 && (elements._offset & 1) != 0)
            throw new TensorError(Tensor._mxMessage(elements, scales, "the F4 elements do not start on a byte"));
        Tensor* t = new Tensor();
        t._name = String.withString(elements._name);
        t._metadata = elements._metadata;
        u64 q = elements._rank;
        t._rank = q;
        u64 total = 1;
        u64 stotal = 1;
        for (u64 k = 0; k < q; k++)
            {
            t._shape[k] = elements._shape[k];
            total = total * elements._shape[k];
            stotal = stotal * scales._shape[k];
            }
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
        u64 bits = c == 1 ? 4 : 8;
        u64 sbits = 16;
        if (sc == 0)
            sbits = 8;
        else if (sc == 3)
            sbits = 32;
        t._storage = Tensor._share(elements, total, bits);
        t._storage.scales = Tensor._share(scales, stotal, sbits);
        t._storage.sdata = t._storage.scales.data;
        u8* en = "f8";
        u8* es = "f8";
        if (c == 1)
            {
            en = "f4";
            es = "f4";
            }
        else if (c == 6)
            {
            en = "f8_e5m2";
            es = "f8:pack(e5m2)";
            }
        else if (c == 5)
            {
            en = "i8";
            es = "i8";
            }
        u8* sn = "e8m0";
        if (sc == 1)
            sn = "bf16";
        else if (sc == 2)
            sn = "f16";
        else if (sc == 3)
            sn = "f32";
        t._elemS = String.withFormat("mx_%s_%lux%lu_s%s", en, tr, tc, sn);
        if (c == 7 && tr == 128 && tc == 128 && sc == 1)
            t._spellS = String.withCString("fp8block");
        else if (c == 7 && tr == 128 && tc == 128 && sc == 3)
            t._spellS = String.withCString("fp8block32");
        else
            t._spellS = String.withFormat("mx<%s, %lu x %lu, scale: %s>", es, tr, tc, sn);
        t._elem = t._elemS.cString();
        t._spell = t._spellS.cString();
        return t;
        }

    // `weight_block_size` [r, c] in a checkpoint's config.json (anywhere in
    // it: quantization_config, or text_config's): r for k 0, c for k 1; 0
    // when the file or the key is missing.
    static u64 weightBlockSize(String* configPath, u64 k)
        {
        u64 b = Tensor._weightBlock(configPath);
        if (k == 0)
            return b / 512;
        return b % 512;
        }

    // The same as r * 512 + c.
    static u64 _weightBlock(String* configPath)
        {
        i32 size = _xt_file_size(configPath.cString());
        i32 h = _xt_file_open(configPath.cString(), "rb");
        if (h < 0 || size <= 0)
            {
            if (h >= 0)
                _xt_file_close(h);
            return 0;
            }
        u8* buf = new u8[(u64)size + 1];
        i32 got = _xt_file_read(h, buf, (u32)size);
        _xt_file_close(h);
        u64 out = 0;
        if (got == size)
            {
            buf[size] = 0;
            u8* key = "\"weight_block_size\"";
            for (u64 i = 0; out == 0 && i + 19 <= (u64)size; i++)
                {
                u64 m = 0;
                while (m < 19 && buf[i + m] == key[m])
                    m = m + 1;
                if (m < 19)
                    continue;
                u64 j = i + 19;
                while (j < (u64)size && (buf[j] == ' ' || buf[j] == '\n' || buf[j] == '\r' || buf[j] == '\t' || buf[j] == ':'))
                    j = j + 1;
                if (j >= (u64)size || buf[j] != '[')
                    continue;
                u64 v[2];
                u64 nv = 0;
                j = j + 1;
                while (nv < 2 && j < (u64)size)
                    {
                    while (j < (u64)size && (buf[j] == ' ' || buf[j] == '\n' || buf[j] == '\r' || buf[j] == '\t' || buf[j] == ','))
                        j = j + 1;
                    if (j >= (u64)size || buf[j] < '0' || buf[j] > '9')
                        break;
                    u64 x = 0;
                    while (j < (u64)size && buf[j] >= '0' && buf[j] <= '9' && x < 100000)
                        {
                        x = x * 10 + (u64)(buf[j] - '0');
                        j = j + 1;
                        }
                    v[nv] = x;
                    nv = nv + 1;
                    }
                if (nv == 2 && v[0] >= 1 && v[0] <= 256 && v[1] >= 1 && v[1] <= 256)
                    out = v[0] * 512 + v[1];
                }
            }
        delete buf;
        return out;
        }

    // Is `sc` a tile scale tensor of the block-FP8 checkpoint weight `el`
    // (F8_E4M3 or F8_E5M2 elements; tile 0 when none fits)? The tile is
    // `tile` (rows * 512 + columns) when given and it fits, else what the
    // shapes say.
    static u64 _tileScaleOf(Tensor* el, Tensor* sc, u64 tile)
        {
        if (el == (Tensor*)0 || sc == (Tensor*)0 || (el._code != 7 && el._code != 6) || Tensor._tileScaleCode(sc._code) < 0)
            return 0;
        if (tile != 0 && Tensor._tilesFit(el, sc, tile / 512, tile % 512))
            return tile;
        return Tensor._tileOf(el, sc);
        }

    // ── Messages ─────────────────────────────────────────────────────────

    static String* _fileMessage(String* path, u8* what)
        {
        return Tensor._fileMessageS(path, String.withCString(what));
        }

    static String* _openMessage(String* path, u8* what, bool gguf)
        {
        if (gguf)
            return Tensor._ggufMessage(path, String.withCString(what));
        return Tensor._fileMessage(path, what);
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

    // Every tensor of the safetensors or GGUF file at `path` (a GGUF file
    // starts with the bytes "GGUF"), by name, in the order of their data.
    static Map<String, Tensor>* load(String* path) throws
        {
        return Tensor._loadFile(_TensorFile.opened(path), path);
        }

    // The same from a file's bytes already in memory (a Bundle resource, a
    // download): the tensors borrow from `bytes`, which they keep. `name`
    // names the file in an error's message.
    static Map<String, Tensor>* load(Data* bytes, String* name) throws
        {
        return Tensor._loadFile(_TensorFile.withData(bytes), name);
        }

    static Map<String, Tensor>* _loadFile(_TensorFile* f, String* path) throws
        {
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
        if (lb[0] == 'G' && lb[1] == 'G' && lb[2] == 'U' && lb[3] == 'F')
            {
            GGUFFile* g = _GGUFReader.parse(f, path, &lb[0]);
            return g.tensors();
            }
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
            bool borrow = f.base != (u8*)0 && at >= 64 && (u64)(pointer)(f.base + at) % size == 0;
#else
            // Elsewhere only a file's bytes in memory (a Data) are borrowed from.
            bool borrow = f.data != (Data*)0 && at >= 64 && (u64)(pointer)(f.base + at) % size == 0;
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

    // ── GGUF ─────────────────────────────────────────────────────────────

    static GGUFFile* loadGGUF(u8* path) throws
        {
        String* p = String.withCString(path);
        return Tensor.loadGGUF(p);
        }

    // The GGUF file at `path`: its tensors, as load gives them, and its
    // metadata, typed.
    static GGUFFile* loadGGUF(String* path) throws
        {
        return Tensor._loadGGUFFile(_TensorFile.openedAs(path, true), path);
        }

    // The same from a file's bytes already in memory, as load(bytes, name).
    static GGUFFile* loadGGUF(Data* bytes, String* name) throws
        {
        return Tensor._loadGGUFFile(_TensorFile.withData(bytes), name);
        }

    static GGUFFile* _loadGGUFFile(_TensorFile* f, String* path) throws
        {
        u8 lb[8];
        if (f.fileSize < 8 || !f.read(0, &lb[0], 8) || lb[0] != 'G' || lb[1] != 'G' || lb[2] != 'U' || lb[3] != 'F')
            throw new TensorError(Tensor._ggufMessage(path, String.withCString("not a GGUF file: it does not start with \"GGUF\"")));
        return _GGUFReader.parse(f, path, &lb[0]);
        }

    static String* _ggufMessage(String* path, String* what)
        {
        String* s = String.withCString("gguf: ");
        s.append(path);
        s.appendCString(": ");
        s.append(what);
        return s;
        }

    // ── Dequantizing ─────────────────────────────────────────────────────

    String* _dqMessage(u8* what)
        {
        String* m = String.withCString("tensor '");
        m.append(_name);
        m.appendCString("': dequantize: ");
        m.appendCString(what);
        return m;
        }

    // The tensor's values as a new F32 tensor of the same shape: the ggml
    // block types Q4_0, Q4_1, Q5_0, Q5_1, Q8_0, Q2_K, Q3_K, Q4_K, Q5_K, Q6_K
    // and Q8_K as ggml's reference code decodes them, mxfp4, and every plain
    // number type (floating point, integers, bool). Any other type is a
    // TensorError.
    Tensor* dequantize(void) throws
        {
        if (_storage == (TensorStorage*)0)
            throw new TensorError(_dqMessage("the tensor has no storage"));
        bool plain = _code < _TENSOR_DTYPES && _code != 1 && _code != 2 && _code != 3 && _code != 6 && _code != 7 &&
                     _code != 8 && _code != 16 && _storage.scales == (TensorStorage*)0;
        bool mx4 = _storage.scales != (TensorStorage*)0 && _tensor_same(_elem, "mx_f4_32");
        u32 g = _tensor_blocks(_code) ? _code - _TENSOR_GGML : 0;
        bool blocks = _tensor_blocks(_code) && (g == 2 || g == 3 || g == 6 || g == 7 || g == 8 || (g >= 10 && g <= 15));
        if (!plain && !mx4 && !blocks)
            {
            String* m = String.withCString("");
            if (_code != _TENSOR_NONE)
                m.appendCString(_tensor_dtype_name(_code));
            else if (_spell != (u8*)0)
                m.appendCString(_spell);
            else
                m.appendCString("this type");
            m.appendCString(" is not supported for conversion yet");
            throw new TensorError(_dqMessage(m.cString()));
            }
        u64 n = count();
        Tensor* t = new Tensor();
        t._name = _name;
        t._metadata = _metadata;
        t._code = 15;
        t._elem = "f32";
        t._spell = "f32";
        t._rank = _rank;
        u64 st = 1;
        u64 k = _rank;
        while (k > 0)
            {
            k = k - 1;
            t._shape[k] = _shape[k];
            t._stride[k] = st;
            st = st * _shape[k];
            }
        t._storage = TensorStorage.alloc(n, 32);
        f32* y = (f32*)t._storage.data;
        if (n == 0)
            return t;
        if (plain)
            _dqPlain(y, n);
        else if (mx4)
            _dqMx4(y, n);
        else
            {
            if (!isContiguous() || _offset != 0)
                throw new TensorError(_dqMessage("the blocks are not contiguous"));
            _gguf_dequantize(g, _storage.data, y, n / _ggml_block(g));
            }
        return t;
        }

    // Each element of a plain type, through the strides.
    void _dqPlain(f32* y, u64 n)
        {
        u64 idx[8];
        for (u64 k = 0; k < _rank; k++)
            idx[k] = 0;
        u64 size = _storage.bits / 8;
        u8* data = _storage.data;
        for (u64 e = 0; e < n; e++)
            {
            u64 at = _offset;
            for (u64 k = 0; k < _rank; k++)
                at = at + idx[k] * _stride[k];
            u8* p = data + at * size;
            f32 v = 0.0;
            u32 c = _code;
            if (c == 15)
                v = *(f32*)p;
            else if (c == 17)
                v = (f32)*(f64*)p;
            else if (c == 11)
                v = _gguf_half((u32)*(u16*)p);
            else if (c == 12)
                v = _gguf_f32((u32)*(u16*)p << 16);
            else if (c == 5)
                v = (f32)*(i8*)p;
            else if (c == 4)
                v = (f32)*(u8*)p;
            else if (c == 9)
                v = (f32)*(i16*)p;
            else if (c == 10)
                v = (f32)*(u16*)p;
            else if (c == 13)
                v = (f32)*(i32*)p;
            else if (c == 14)
                v = (f32)*(u32*)p;
            else if (c == 18)
                v = (f32)*(i64*)p;
            else if (c == 19)
                v = (f32)*(u64*)p;
            else if (c == 0)
                v = p[0] != 0 ? 1.0 : 0.0;
            y[e] = v;
            u64 k = _rank;
            while (k > 0)
                {
                k = k - 1;
                idx[k] = idx[k] + 1;
                if (idx[k] < _shape[k])
                    break;
                idx[k] = 0;
                }
            }
        }

    // mxfp4, contiguous: element i is f4 code x scale 2^(s - 127), the scale
    // of its block of 32 along the last dimension (NaN for a scale byte of
    // 255, as the OCP format reads it).
    void _dqMx4(f32* y, u64 n)
        {
        u64 last = _rank > 0 ? _shape[_rank - 1] : 1;
        u64 nb = (last + 31) / 32;
        u8* el = _storage.data;
        u8* sc = _storage.sdata;
        for (u64 i = 0; i < n; i++)
            {
            u64 at = _offset + i;
            u32 code = (u32)((el[at >> 1] >> ((at & 1) * 4)) & 15);
            u32 s = (u32)sc[_soffset + (i / last) * nb + (i % last) / 32];
            y[i] = _gguf_e2m1(code) * _gguf_e8m0(s);
            }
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
            if (t._code == _TENSOR_NONE || _tensor_blocks(t._code))
                {
                m.appendCString("holds ");
                if (_tensor_blocks(t._code))
                    {
                    m.append(Tensor._describe(t._code, t._rank, &t._shape[0]));
                    m.appendCString(", a ggml block type safetensors has no dtype for: dequantize() it first");
                    }
                else
                    {
                    m.append(Tensor._holds(t._code, t._spell, t._rank, &t._shape[0]));
                    if (t._storage.scales != (TensorStorage*)0)
                        m.appendCString(", which is block-scaled: save its elements() and scales() as two tensors");
                    else
                        m.appendCString(", which safetensors has no dtype for");
                    }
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

// ═════════════════════════════════════════════════════════════════════════════
// GGUF — ggml's model files: a header, typed metadata, tensor infos, the data.
// ═════════════════════════════════════════════════════════════════════════════

f32 _gguf_f32(u32 b)
    {
    u32 x = b;
    return *(f32*)&x;
    }

f64 _gguf_f64(u64 b)
    {
    u64 x = b;
    return *(f64*)&x;
    }

// An IEEE half's value, exactly.
f32 _gguf_half(u32 h)
    {
    u32 s = (h & $8000) << 16;
    u32 e = (h >> 10) & 31;
    u32 m = h & 1023;
    if (e == 31)
        return _gguf_f32(s | $7F800000 | (m << 13));
    if (e != 0)
        return _gguf_f32(s | ((e + 112) << 23) | (m << 13));
    if (m == 0)
        return _gguf_f32(s);
    u32 x = 113;
    while ((m & $400) == 0)
        {
        m = m << 1;
        x = x - 1;
        }
    return _gguf_f32(s | (x << 23) | ((m & 1023) << 13));
    }

// The half at p, little-endian.
f32 _gguf_h(u8* p)
    {
    return _gguf_half((u32)p[0] | ((u32)p[1] << 8));
    }

// An f4 (e2m1) code's value; code 8 is -0.
f32 _gguf_e2m1(u32 c)
    {
    u32 m = c & 7;
    u32 b = 0;
    if (m == 1) b = $3F000000;
    else if (m == 2) b = $3F800000;
    else if (m == 3) b = $3FC00000;
    else if (m == 4) b = $40000000;
    else if (m == 5) b = $40400000;
    else if (m == 6) b = $40800000;
    else if (m == 7) b = $40C00000;
    if ((c & 8) != 0)
        b = b | $80000000;
    return _gguf_f32(b);
    }

// An E8M0 scale byte's value, 2^(s - 127); NaN for 255.
f32 _gguf_e8m0(u32 s)
    {
    if (s == 255)
        return _gguf_f32($7FC00000);
    if (s == 0)
        return _gguf_f32($00400000);
    return _gguf_f32(s << 23);
    }

// Q4_K's and Q5_K's 6-bit scale (`min` false) or min of sub-block j.
u32 _gguf_k4(u8* s, u32 j, bool min)
    {
    if (j < 4)
        return (u32)(min ? s[j + 4] : s[j]) & 63;
    if (min)
        return ((u32)s[j + 4] >> 4) | (((u32)s[j] >> 6) << 4);
    return ((u32)s[j + 4] & 15) | (((u32)s[j - 4] >> 6) << 4);
    }

// `nb` blocks of ggml type g at x, decoded into y as ggml's reference code
// (dequantize_row_*) decodes them, operation for operation in f32.
void _gguf_dequantize(u32 g, u8* x, f32* y, u64 nb)
    {
    for (u64 i = 0; i < nb; i++)
        {
        if (g == 2 || g == 3 || g == 6 || g == 7 || g == 8)
            {
            // Q4_0 d qs[16]; Q4_1 d m qs[16]; Q5_0 d qh[4] qs[16];
            // Q5_1 d m qh[4] qs[16]; Q8_0 d qs[32].
            u8* b = x + i * _ggml_bytes(g);
            u64 o = i * 32;
            f32 d = _gguf_h(b);
            if (g == 8)
                {
                for (u32 j = 0; j < 32; j++)
                    y[o + j] = (f32)(i32)(i8)b[2 + j] * d;
                continue;
                }
            bool hasMin = g == 3 || g == 7;
            f32 m = hasMin ? _gguf_h(b + 2) : 0.0;
            u8* p = b + (hasMin ? 4 : 2);
            u32 qh = 0;
            if (g == 6 || g == 7)
                {
                qh = (u32)p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24);
                p = p + 4;
                }
            for (u32 j = 0; j < 16; j++)
                {
                i32 x0 = (i32)(p[j] & 15);
                i32 x1 = (i32)(p[j] >> 4);
                if (g == 6 || g == 7)
                    {
                    x0 = x0 | (i32)(((qh >> j) << 4) & $10);
                    x1 = x1 | (i32)((qh >> (j + 12)) & $10);
                    }
                if (g == 2)
                    {
                    x0 = x0 - 8;
                    x1 = x1 - 8;
                    }
                else if (g == 6)
                    {
                    x0 = x0 - 16;
                    x1 = x1 - 16;
                    }
                if (hasMin)
                    {
                    y[o + j] = (f32)x0 * d + m;
                    y[o + j + 16] = (f32)x1 * d + m;
                    }
                else
                    {
                    y[o + j] = (f32)x0 * d;
                    y[o + j + 16] = (f32)x1 * d;
                    }
                }
            continue;
            }
        u64 o = i * 256;
        if (g == 10)
            {
            // Q2_K: scales[16] qs[64] d dmin.
            u8* b = x + i * 84;
            u8* q = b + 16;
            f32 d = _gguf_h(b + 80);
            f32 mn = _gguf_h(b + 82);
            u32 is = 0;
            for (u32 n = 0; n < 2; n++)
                {
                u32 shift = 0;
                for (u32 j = 0; j < 4; j++)
                    {
                    for (u32 half = 0; half < 2; half++)
                        {
                        u32 sc = (u32)b[is];
                        is = is + 1;
                        f32 dl = d * (f32)(sc & 15);
                        f32 ml = mn * (f32)(sc >> 4);
                        for (u32 l = 0; l < 16; l++)
                            {
                            y[o] = dl * (f32)(i32)((q[l + 16 * half] >> shift) & 3) - ml;
                            o = o + 1;
                            }
                        }
                    shift = shift + 2;
                    }
                q = q + 32;
                }
            }
        else if (g == 11)
            {
            // Q3_K: hmask[32] qs[64] scales[12] d.
            u8* b = x + i * 110;
            u8* hm = b;
            u8* q = b + 32;
            u8* s = b + 96;
            f32 d = _gguf_h(b + 108);
            i32 scl[16];
            for (u32 k = 0; k < 16; k++)
                {
                u32 lo = ((u32)s[k % 8] >> (4 * (k / 8))) & 15;
                u32 hi = ((u32)s[8 + k % 4] >> (2 * (k / 4))) & 3;
                scl[k] = (i32)(lo | (hi << 4)) - 32;
                }
            u32 is = 0;
            u32 m = 1;
            for (u32 n = 0; n < 2; n++)
                {
                u32 shift = 0;
                for (u32 j = 0; j < 4; j++)
                    {
                    for (u32 half = 0; half < 2; half++)
                        {
                        f32 dl = d * (f32)scl[is];
                        is = is + 1;
                        for (u32 l = 0; l < 16; l++)
                            {
                            u32 at = l + 16 * half;
                            i32 v = (i32)((q[at] >> shift) & 3) - ((hm[at] & m) != 0 ? 0 : 4);
                            y[o] = dl * (f32)v;
                            o = o + 1;
                            }
                        }
                    shift = shift + 2;
                    m = m << 1;
                    }
                q = q + 32;
                }
            }
        else if (g == 12 || g == 13)
            {
            // Q4_K: d dmin scales[12] qs[128]; Q5_K: d dmin scales[12] qh[32] qs[128].
            u8* b = x + i * _ggml_bytes(g);
            f32 d = _gguf_h(b);
            f32 mn = _gguf_h(b + 2);
            u8* s = b + 4;
            u8* qh = b + 16;
            u8* q = b + (g == 12 ? 16 : 48);
            u32 u1 = 1;
            u32 u2 = 2;
            for (u32 c = 0; c < 4; c++)
                {
                f32 d1 = d * (f32)_gguf_k4(s, 2 * c, false);
                f32 m1 = mn * (f32)_gguf_k4(s, 2 * c, true);
                f32 d2 = d * (f32)_gguf_k4(s, 2 * c + 1, false);
                f32 m2 = mn * (f32)_gguf_k4(s, 2 * c + 1, true);
                for (u32 l = 0; l < 32; l++)
                    {
                    i32 v = (i32)(q[l] & 15);
                    if (g == 13 && (qh[l] & u1) != 0)
                        v = v + 16;
                    y[o + l] = d1 * (f32)v - m1;
                    }
                for (u32 l = 0; l < 32; l++)
                    {
                    i32 v = (i32)(q[l] >> 4);
                    if (g == 13 && (qh[l] & u2) != 0)
                        v = v + 16;
                    y[o + 32 + l] = d2 * (f32)v - m2;
                    }
                o = o + 64;
                q = q + 32;
                u1 = u1 << 2;
                u2 = u2 << 2;
                }
            }
        else if (g == 14)
            {
            // Q6_K: ql[128] qh[64] scales[16] (signed) d.
            u8* b = x + i * 210;
            u8* ql = b;
            u8* qh = b + 128;
            u8* sc = b + 192;
            f32 d = _gguf_h(b + 208);
            for (u32 n = 0; n < 2; n++)
                {
                for (u32 l = 0; l < 32; l++)
                    {
                    u32 is = l / 16;
                    u32 h = (u32)qh[l];
                    i32 q1 = (i32)(((u32)ql[l] & 15) | (((h >> 0) & 3) << 4)) - 32;
                    i32 q2 = (i32)(((u32)ql[l + 32] & 15) | (((h >> 2) & 3) << 4)) - 32;
                    i32 q3 = (i32)(((u32)ql[l] >> 4) | (((h >> 4) & 3) << 4)) - 32;
                    i32 q4 = (i32)(((u32)ql[l + 32] >> 4) | (((h >> 6) & 3) << 4)) - 32;
                    f32 s1 = d * (f32)(i32)(i8)sc[is];
                    f32 s2 = d * (f32)(i32)(i8)sc[is + 2];
                    f32 s3 = d * (f32)(i32)(i8)sc[is + 4];
                    f32 s4 = d * (f32)(i32)(i8)sc[is + 6];
                    y[o + l] = s1 * (f32)q1;
                    y[o + l + 32] = s2 * (f32)q2;
                    y[o + l + 64] = s3 * (f32)q3;
                    y[o + l + 96] = s4 * (f32)q4;
                    }
                o = o + 128;
                ql = ql + 64;
                qh = qh + 32;
                sc = sc + 8;
                }
            }
        else if (g == 15)
            {
            // Q8_K: d (f32) qs[256] bsums[16].
            u8* b = x + i * 292;
            f32 d = _gguf_f32((u32)b[0] | ((u32)b[1] << 8) | ((u32)b[2] << 16) | ((u32)b[3] << 24));
            for (u32 j = 0; j < 256; j++)
                y[o + j] = d * (f32)(i32)(i8)b[4 + j];
            }
        }
    }

// The bytes a metadata value of the type takes (the least, for a string or an
// array), and its name as xc spells the type.
u64 _gguf_size(u32 t)
    {
    if (t == 0 || t == 1 || t == 7) return 1;
    if (t == 2 || t == 3) return 2;
    if (t == 4 || t == 5 || t == 6) return 4;
    if (t == 9) return 12;
    return 8;
    }

u8* _gguf_type_name(u32 t)
    {
    if (t == 0) return "u8";
    if (t == 1) return "i8";
    if (t == 2) return "u16";
    if (t == 3) return "i16";
    if (t == 4) return "u32";
    if (t == 5) return "i32";
    if (t == 6) return "f32";
    if (t == 7) return "bool";
    if (t == 8) return "string";
    if (t == 9) return "array";
    if (t == 10) return "u64";
    if (t == 11) return "i64";
    if (t == 12) return "f64";
    return "?";
    }

// A float in the fewest significant digits that read back as the same value
// (as an f32 when `single`), written as C's %g writes it.
String* _gguf_float_text(f64 v, bool single)
    {
    if (v != v)
        return String.withCString("nan");
    if (v - v != v - v)
        return String.withCString(v < 0.0 ? "-inf" : "inf");
    u32 most = single ? 9 : 17;
    for (u32 p = 1; p < most; p++)
        {
        String* s = String.withFormat("%.*e", (i32)(p - 1), v);
        u8* c = s.cString();
        u32 i = 0;
        bool neg = c[0] == '-';
        if (neg)
            i = 1;
        u64 m = 0;
        while (c[i] == '.' || (c[i] >= '0' && c[i] <= '9'))
            {
            if (c[i] != '.')
                m = m * 10 + (u64)(c[i] - '0');
            i = i + 1;
            }
        if (c[i] != 'e')
            continue;
        i = i + 1;
        bool eneg = c[i] == '-';
        if (c[i] == '-' || c[i] == '+')
            i = i + 1;
        i32 ex = 0;
        while (c[i] >= '0' && c[i] <= '9')
            {
            ex = ex * 10 + (i32)(c[i] - '0');
            i = i + 1;
            }
        if (eneg)
            ex = 0 - ex;
        i32 k = ex - (i32)(p - 1);
        if (p > 15 || k > 22 || k < -22)
            continue;
        f64 pw = 1.0;
        for (i32 q = 0; q < (k < 0 ? 0 - k : k); q++)
            pw = pw * 10.0;
        f64 back = k >= 0 ? (f64)m * pw : (f64)m / pw;
        if (neg)
            back = 0.0 - back;
        if (single ? (f32)back == (f32)v : back == v)
            return String.withFormat("%.*g", (i32)p, v);
        }
    return String.withFormat("%.*g", (i32)most, v);
    }

// ─────────────────────────────────────────────────────────────────────────────
// GGUFValue — one metadata value: a number, a bool, a string, or an array of
// any of them (arrays included).
// ─────────────────────────────────────────────────────────────────────────────

class GGUFValue
    {
    u32 _type;       // GGUF's value type: 0 u8 ... 12 f64
    u32 _etype;      // an array's element type
    u64 _n;          // an array's length
    u64 _v;          // a scalar's bytes, as a little-endian number
    String* _s;      // a string
    u8* _raw;        // an array of numbers or bools: its elements, little-endian
    Array* _items;   // an array of strings or arrays

    void init(void)
        {
        _raw = (u8*)0;
        }

    void dealloc(void)
        {
        if (_raw != (u8*)0)
            delete _raw;
        }

    // GGUF's type number (0 u8, 1 i8, 2 u16, 3 i16, 4 u32, 5 i32, 6 f32,
    // 7 bool, 8 string, 9 array, 10 u64, 11 i64, 12 f64).
    u32 type(void)
        {
        return _type;
        }

    // "u32", "string", "array", ...
    String* typeName(void)
        {
        return String.withCString(_gguf_type_name(_type));
        }

    bool isArray(void)
        {
        return _type == 9;
        }

    // An array's element type (a type number), else the value's own.
    u32 elementType(void)
        {
        return _type == 9 ? _etype : _type;
        }

    // An array's length; 1 for any other value.
    u64 count(void)
        {
        return _type == 9 ? _n : 1;
        }

    static i64 _int(u32 t, u64 v)
        {
        if (t == 1) return (i64)(i8)(u8)v;
        if (t == 3) return (i64)(i16)(u16)v;
        if (t == 5) return (i64)(i32)(u32)v;
        if (t == 6) return (i64)_gguf_f32((u32)v);
        if (t == 12) return (i64)_gguf_f64(v);
        if (t == 8 || t == 9) return 0;
        return (i64)v;
        }

    static f64 _float(u32 t, u64 v)
        {
        if (t == 6) return (f64)_gguf_f32((u32)v);
        if (t == 12) return _gguf_f64(v);
        if (t == 10) return (f64)v;
        if (t == 8 || t == 9) return 0.0;
        return (f64)GGUFValue._int(t, v);
        }

    static String* _text(u32 t, u64 v)
        {
        if (t == 7) return String.withCString(v != 0 ? "true" : "false");
        if (t == 6) return _gguf_float_text((f64)_gguf_f32((u32)v), true);
        if (t == 12) return _gguf_float_text(_gguf_f64(v), false);
        if (t == 0 || t == 2 || t == 4 || t == 10) return String.withU64(v);
        return String.withI64(GGUFValue._int(t, v));
        }

    // A scalar as an integer (a float truncated, a bool 0 or 1); 0 for a
    // string or an array.
    i64 intValue(void)
        {
        return GGUFValue._int(_type, _v);
        }

    // A u64 as it is; any other number as intValue gives it.
    u64 uintValue(void)
        {
        if (_type == 10)
            return _v;
        return (u64)GGUFValue._int(_type, _v);
        }

    f64 floatValue(void)
        {
        return GGUFValue._float(_type, _v);
        }

    bool boolValue(void)
        {
        return _type != 8 && _type != 9 && GGUFValue._float(_type, _v) != 0.0;
        }

    // A string, or null for any other value.
    String* stringValue(void)
        {
        return _type == 8 ? _s : (String*)0;
        }

    u64 _rawAt(u64 i)
        {
        u64 sz = _gguf_size(_etype);
        u64 v = 0;
        for (u64 k = 0; k < sz; k++)
            v = v | ((u64)_raw[i * sz + k] << (8 * k));
        return v;
        }

    bool _numAt(u64 i)
        {
        return _type == 9 && i < _n && _raw != (u8*)0;
        }

    // Item i of an array of numbers or bools, as intValue, uintValue,
    // floatValue and boolValue read a scalar: 0 or false past the end, or
    // when the items are strings or arrays.
    i64 intAt(u64 i)
        {
        return _numAt(i) ? GGUFValue._int(_etype, _rawAt(i)) : 0;
        }

    u64 uintAt(u64 i)
        {
        if (!_numAt(i))
            return 0;
        if (_etype == 10)
            return _rawAt(i);
        return (u64)GGUFValue._int(_etype, _rawAt(i));
        }

    f64 floatAt(u64 i)
        {
        return _numAt(i) ? GGUFValue._float(_etype, _rawAt(i)) : 0.0;
        }

    bool boolAt(u64 i)
        {
        return _numAt(i) && GGUFValue._float(_etype, _rawAt(i)) != 0.0;
        }

    // Item i of an array of strings, or null.
    String* stringAt(u64 i)
        {
        if (_type != 9 || _etype != 8 || i >= _n)
            return (String*)0;
        return (String*)_items.get((u32)i);
        }

    // Item i of an array as a value of its own, or null past the end.
    GGUFValue* at(u64 i)
        {
        if (_type != 9 || i >= _n)
            return (GGUFValue*)0;
        if (_etype == 9)
            return (GGUFValue*)_items.get((u32)i);
        GGUFValue* v = new GGUFValue();
        v._type = _etype;
        if (_etype == 8)
            v._s = (String*)_items.get((u32)i);
        else
            v._v = _rawAt(i);
        return v;
        }

    // The value as text: a string as it is, a number in decimal (a float in
    // the fewest digits that read back as it), true or false, an array as
    // [a, b, ...] with its strings quoted as JSON quotes them.
    String* text(void)
        {
        if (_type == 8)
            return String.withString(_s);
        if (_type != 9)
            return GGUFValue._text(_type, _v);
        String* s = String.withCString("[");
        for (u64 i = 0; i < _n; i++)
            {
            if (i > 0)
                s.appendCString(", ");
            if (_etype == 8)
                Tensor._quote(s, (String*)_items.get((u32)i));
            else if (_etype == 9)
                s.append(((GGUFValue*)_items.get((u32)i)).text());
            else
                s.append(GGUFValue._text(_etype, _rawAt(i)));
            }
        s.appendByte(']');
        return s;
        }
    }

// ─────────────────────────────────────────────────────────────────────────────
// GGUFFile — what Tensor.loadGGUF gives: the tensors and the metadata.
// ─────────────────────────────────────────────────────────────────────────────

class GGUFFile
    {
    String* _path;
    u32 _version;
    u64 _alignment;
    u64 _dataOffset;
    Map<String, Tensor>* _tensors;
    Map<String, GGUFValue>* _metadata;
    Array* _keys;
    Array* _names;

    String* path(void)
        {
        return _path;
        }

    // 2 or 3.
    u32 version(void)
        {
        return _version;
        }

    // general.alignment, or 32 when the file does not set it.
    u64 alignment(void)
        {
        return _alignment;
        }

    // The byte of the file where the tensors' data starts.
    u64 dataOffset(void)
        {
        return _dataOffset;
        }

    // The tensors by name, as Tensor.load gives them.
    Map<String, Tensor>* tensors(void)
        {
        return _tensors;
        }

    // Every metadata value by key.
    Map<String, GGUFValue>* metadata(void)
        {
        return _metadata;
        }

    // The metadata's keys, in the file's order.
    Array* keys(void)
        {
        return _keys;
        }

    // The tensors' names, in the order of the file's tensor infos.
    Array* tensorNames(void)
        {
        return _names;
        }

    // The value of `key`, or null.
    GGUFValue* get(u8* key)
        {
        return _metadata.get(String.withCString(key));
        }

    GGUFValue* get(String* key)
        {
        return _metadata.get(key);
        }
    }

// ─────────────────────────────────────────────────────────────────────────────
// _GGUFReader — reads and checks a GGUF file. Every count and length is
// checked against the bytes left in the file before anything is read or
// allocated for it, and every tensor before any is made.
// ─────────────────────────────────────────────────────────────────────────────

class _GGUFReader
    {
    _TensorFile* f;
    String* path;
    u8* buf;        // the file from byte 0: the mapping, or what has been read
    u8* own;        // buf, when the reader allocated it
    u64 loaded;     // how many bytes of buf hold the file
    u64 cap;
    u64 size;       // the file's size
    u64 at;         // where the next read starts
    String* where;  // the key or tensor being read, for messages

    void init(void)
        {
        own = (u8*)0;
        where = (String*)0;
        }

    void dealloc(void)
        {
        if (own != (u8*)0)
            delete own;
        }

    void fail(String* what) throws
        {
        String* m = String.withCString("");
        if (where != (String*)0)
            {
            m.append(where);
            m.appendCString(": ");
            }
        m.append(what);
        throw new TensorError(Tensor._ggufMessage(path, m));
        }

    void failC(u8* what) throws
        {
        fail(String.withCString(what));
        }

    void setWhere(u8* kind, String* name)
        {
        String* w = String.withCString(kind);
        w.appendCString(" '");
        w.append(name);
        w.appendCString("'");
        where = w;
        }

    void setWhereN(u8* kind, u64 n)
        {
        String* w = String.withCString(kind);
        w.appendCString(" #");
        w.append(String.withU64(n));
        where = w;
        }

    // The next n bytes: within the file, else an error saying `what` runs
    // past its end; read into buf when the file is not mapped.
    void need(u64 n, u8* what) throws
        {
        if (n > size - at)
            {
            String* m = String.withCString(what);
            m.appendCString(" runs past the end of the file (");
            m.append(String.withU64(size));
            m.appendCString(" bytes)");
            fail(m);
            }
        if (n <= loaded - at)
            return;
        u64 want = at + n;
        u64 to = size - want > $10000 ? want + $10000 : size;
        if (to > cap)
            {
            u64 nc = cap * 2;
            if (nc < to)
                nc = to;
            u8* nb = new u8[nc];
            for (u64 i = 0; i < loaded; i++)
                nb[i] = buf[i];
            if (own != (u8*)0)
                delete own;
            own = nb;
            buf = nb;
            cap = nc;
            }
        if (!f.read(loaded, buf + loaded, to - loaded))
            failC("the file cannot be read");
        loaded = to;
        }

    // A little-endian number of `bytes` bytes, already in buf.
    u64 le(u64 bytes)
        {
        u64 v = 0;
        for (u64 k = 0; k < bytes; k++)
            v = v | ((u64)buf[at + k] << (8 * k));
        at = at + bytes;
        return v;
        }

    // A string: a u64 length, then its bytes.
    String* str(u8* what) throws
        {
        String* lw = String.withCString(what);
        lw.appendCString("'s length");
        need(8, lw.cString());
        u64 n = le(8);
        if (n > size - at || n > $7FFFFFFF)
            {
            String* m = String.withCString(what);
            m.appendCString(", ");
            m.append(String.withU64(n));
            if (n > size - at)
                {
                m.appendCString(" bytes, runs past the end of the file (");
                m.append(String.withU64(size));
                m.appendCString(" bytes)");
                }
            else
                m.appendCString(" bytes, is longer than the 2147483647 a String holds");
            fail(m);
            }
        need(n, what);
        String* s = String.withBytes(buf + at, (u32)n);
        at = at + n;
        return s;
        }

    // A value of type t; arrays inside arrays at most 16 deep.
    GGUFValue* value(u32 t, u32 depth) throws
        {
        GGUFValue* v = new GGUFValue();
        v._type = t;
        if (t == 8)
            {
            v._s = str("the string");
            return v;
            }
        if (t != 9)
            {
            u64 sz = _gguf_size(t);
            need(sz, "the value");
            v._v = le(sz);
            if (t == 7 && v._v > 1)
                {
                String* m = String.withCString("a bool that is neither 0 nor 1 (");
                m.append(String.withU64(v._v));
                m.appendCString(")");
                fail(m);
                }
            return v;
            }
        if (depth >= 16)
            failC("arrays nested more than 16 deep");
        need(12, "the array's type and length");
        u32 et = (u32)le(4);
        u64 n = le(8);
        if (et > 12)
            {
            String* m = String.withCString("an array of unknown type ");
            m.append(String.withU64(et));
            fail(m);
            }
        v._etype = et;
        v._n = n;
        u64 min = _gguf_size(et);
        if (n > (size - at) / min)
            {
            String* m = String.withCString("an array of ");
            m.append(String.withU64(n));
            m.appendCString(" items, more than the ");
            m.append(String.withU64(size - at));
            m.appendCString(" bytes left in the file hold");
            fail(m);
            }
        if (n > $7FFFFFFF && (et == 8 || et == 9))
            failC("an array of more than 2147483647 strings or arrays");
        if (et == 8 || et == 9)
            {
            v._items = new Array();
            for (u64 i = 0; i < n; i++)
                {
                if (et == 8)
                    v._items.add(str("a string in the array"));
                else
                    v._items.add(value(9, depth + 1));
                }
            return v;
            }
        u64 bytes = n * min;
        need(bytes, "the array");
        v._raw = new u8[bytes == 0 ? 1 : bytes];
        for (u64 i = 0; i < bytes; i++)
            v._raw[i] = buf[at + i];
        at = at + bytes;
        if (et == 7)
            for (u64 i = 0; i < n; i++)
                if (v._raw[i] > 1)
                    {
                    String* m = String.withCString("item ");
                    m.append(String.withU64(i));
                    m.appendCString(" of the array is a bool that is neither 0 nor 1 (");
                    m.append(String.withU64((u64)v._raw[i]));
                    m.appendCString(")");
                    fail(m);
                    }
        return v;
        }

    // n bytes of the file from `from` into dst: tensors are copied in the
    // order of their data, so a file that is read is read forwards.
    bool copyOut(u64 from, u8* dst, u64 n)
        {
        u64 done = 0;
        if (from < loaded)
            {
            done = loaded - from < n ? loaded - from : n;
            for (u64 i = 0; i < done; i++)
                dst[i] = buf[from + i];
            }
        if (done == n)
            return true;
        u64 pos = from + done;
        u8 skip[512];
        while (f.at < pos)
            {
            u64 c = pos - f.at;
            if (c > 512)
                c = 512;
            if (!f.read(f.at, &skip[0], c))
                return false;
            }
        return f.read(pos, dst + done, n - done);
        }

    static String* describe(u32 g, u64 rank, u64* shape)
        {
        String* s = String.withCString(_ggml_name(g));
        s.appendByte(' ');
        Tensor._appendShape(s, rank, shape);
        return s;
        }

    // The file whose first 8 bytes, "GGUF" and the version, are in lb.
    static GGUFFile* parse(_TensorFile* f, String* path, u8* lb) throws
        {
        _GGUFReader* r = new _GGUFReader();
        r.f = f;
        r.path = path;
        r.size = f.fileSize;
        if (f.base != (u8*)0)
            {
            r.buf = f.base;
            r.loaded = r.size;
            r.cap = r.size;
            }
        else
            {
            r.own = new u8[8];
            for (u32 k = 0; k < 8; k++)
                r.own[k] = lb[k];
            r.buf = r.own;
            r.loaded = 8;
            r.cap = 8;
            }
        r.at = 4;
        GGUFFile* g = r.read();
        f.finish();
        return g;
        }

    GGUFFile* read(void) throws
        {
        u32 ver = (u32)le(4);
        if (ver == $02000000 || ver == $03000000)
            failC("a big-endian GGUF file, which this reader does not read");
        if (ver != 2 && ver != 3)
            {
            String* m = String.withCString("GGUF version ");
            m.append(String.withU64(ver));
            m.appendCString(", which this reader does not read (it reads 2 and 3)");
            fail(m);
            }
        need(16, "the header");
        u64 nt = le(8);
        u64 nkv = le(8);
        if (nkv > (size - at) / 13)
            {
            String* m = String.withCString("the header counts ");
            m.append(String.withU64(nkv));
            m.appendCString(" metadata keys, more than the file's ");
            m.append(String.withU64(size));
            m.appendCString(" bytes hold");
            fail(m);
            }

        // The metadata.
        Map<String, GGUFValue>* meta = new Map();
        Map<String, String>* text = new Map();
        Array* keys = new Array();
        for (u64 i = 0; i < nkv; i++)
            {
            setWhereN("key", i);
            String* key = str("the key");
            setWhere("key", key);
            if (meta.containsKey(key))
                failC("appears twice");
            need(4, "the value's type");
            u32 t = (u32)le(4);
            if (t > 12)
                {
                String* m = String.withCString("a value of unknown type ");
                m.append(String.withU64(t));
                fail(m);
                }
            GGUFValue* v = value(t, 0);
            meta.set(key, v);
            keys.add(key);
            if (t != 9)
                text.set(key, v.text());
            }
        u64 align = 32;
        GGUFValue* av = meta.get(String.withCString("general.alignment"));
        if (av != (GGUFValue*)0)
            {
            where = String.withCString("key 'general.alignment'");
            if (av._type != 4)
                {
                String* m = String.withCString("a ");
                m.appendCString(_gguf_type_name(av._type));
                m.appendCString(", not a u32");
                fail(m);
                }
            if (av._v == 0 || (av._v & (av._v - 1)) != 0)
                {
                String* m = String.withU64(av._v);
                m.appendCString(", which is not a power of two");
                fail(m);
                }
            align = av._v;
            }

        // The tensor infos.
        where = (String*)0;
        if (nt > (size - at) / 24 || nt > $7FFFFFFF)
            {
            String* m = String.withCString("the header counts ");
            m.append(String.withU64(nt));
            m.appendCString(" tensors, more than the ");
            m.append(String.withU64(size - at));
            m.appendCString(" bytes left in the file describe");
            fail(m);
            }
        Array* entries = new Array();
        Array* names = new Array();
        Map<String, _TensorEntry>* seen = new Map();
        for (u64 j = 0; j < nt; j++)
            {
            setWhereN("tensor", j);
            String* name = str("the tensor's name");
            setWhere("tensor", name);
            if (seen.containsKey(name))
                failC("appears twice");
            _TensorEntry* e = new _TensorEntry();
            e.name = name;
            need(4, "the tensor's rank");
            u64 nd = le(4);
            if (nd > 8)
                {
                String* m = String.withU64(nd);
                m.appendCString(" dimensions, but a Tensor holds at most 8");
                fail(m);
                }
            need(8 * nd, "the tensor's dimensions");
            e.rank = nd;
            e.count = 1;
            bool over = false;
            for (u64 k = 0; k < nd; k++)
                {
                u64 d = le(8);
                if (d > $7FFFFFFFFFFFFFFF)
                    {
                    String* m = String.withCString("dimension ");
                    m.append(String.withU64(k));
                    m.appendCString(" is ");
                    m.append(String.withU64(d));
                    m.appendCString(", more than 2^63 - 1");
                    fail(m);
                    }
                // GGUF lists the innermost dimension first.
                e.shape[nd - 1 - k] = d;
                if (d != 0 && e.count > $FFFFFFFFFFFFFFFF / d)
                    over = true;
                e.count = e.count * d;
                }
            need(12, "the tensor's type and offset");
            u32 g = (u32)le(4);
            e.begin = le(8);
            if (g >= _GGML_TYPES || _ggml_block(g) == 0)
                {
                String* m = String.withCString("unknown ggml type ");
                m.append(String.withU64(g));
                fail(m);
                }
            e.ggml = g;
            e.code = _ggml_code(g);
            u64 blk = _ggml_block(g);
            u64 tb = _ggml_bytes(g);
            if (over)
                {
                String* m = _GGUFReader.describe(g, nd, &e.shape[0]);
                m.appendCString(" holds more elements than 64 bits count");
                fail(m);
                }
            u64 inner = nd > 0 ? e.shape[nd - 1] : 1;
            if (inner % blk != 0)
                {
                String* m = _GGUFReader.describe(g, nd, &e.shape[0]);
                m.appendCString(": the innermost dimension, ");
                m.append(String.withU64(inner));
                m.appendCString(", is not a multiple of the ");
                m.append(String.withU64(blk));
                m.appendCString(" elements of a block");
                fail(m);
                }
            u64 nblocks = e.count / blk;
            if (nblocks > $FFFFFFFFFFFFFFFF / tb)
                {
                String* m = _GGUFReader.describe(g, nd, &e.shape[0]);
                m.appendCString(" takes more bytes than 64 bits count");
                fail(m);
                }
            u64 bytes = nblocks * tb;
            if (e.begin % align != 0)
                {
                String* m = String.withCString("offset ");
                m.append(String.withU64(e.begin));
                m.appendCString(" is not a multiple of the alignment, ");
                m.append(String.withU64(align));
                fail(m);
                }
            e.end = bytes > $FFFFFFFFFFFFFFFF - e.begin ? $FFFFFFFFFFFFFFFF : e.begin + bytes;
            seen.set(name, e);
            entries.add(e);
            names.add(name);
            }

        // The data: after the infos, at the alignment.
        where = (String*)0;
        u64 start = at + (align - at % align) % align;
        if (nt == 0 && size > start)
            {
            String* m = String.withU64(size - start);
            m.appendCString(" bytes after the header, which holds no tensors");
            fail(m);
            }
        if (nt > 0 && start > size)
            {
            String* m = String.withCString("the data would start at byte ");
            m.append(String.withU64(start));
            m.appendCString(", past the end of the file (");
            m.append(String.withU64(size));
            m.appendCString(" bytes)");
            fail(m);
            }
        u64 dataLen = nt > 0 ? size - start : 0;
        u32 n = (u32)nt;
        u64* k1 = new u64[n == 0 ? 1 : n];
        u64* k2 = new u64[n == 0 ? 1 : n];
        for (u32 j = 0; j < n; j++)
            {
            _TensorEntry* e = (_TensorEntry*)entries.get(j);
            if (e.end > dataLen)
                {
                setWhere("tensor", e.name);
                delete k1;
                delete k2;
                String* m = String.withCString("its data, ");
                if (e.end == $FFFFFFFFFFFFFFFF)
                    m.appendCString("more bytes than 64 bits count");
                else
                    {
                    m.append(String.withU64(e.end - e.begin));
                    m.appendCString(" bytes at offset ");
                    m.append(String.withU64(e.begin));
                    }
                m.appendCString(", runs past the end of the data (");
                m.append(String.withU64(dataLen));
                m.appendCString(" bytes)");
                fail(m);
                }
            k1[j] = e.begin;
            k2[j] = e.end;
            }
        u32* order = new u32[n == 0 ? 1 : n];
        _tensor_sort(order, n, k1, k2, (Array*)0);
        delete k1;
        delete k2;
        // In offset order, each starts where the last ends, padded to the
        // alignment; nothing follows the last but its padding.
        u64 pos = 0;
        _TensorEntry* prev = (_TensorEntry*)0;
        for (u32 j = 0; j < n; j++)
            {
            _TensorEntry* e = (_TensorEntry*)entries.get(order[j]);
            if (e.begin != pos)
                {
                String* m = String.withCString("");
                if (prev != (_TensorEntry*)0 && e.begin < prev.end)
                    {
                    m.appendCString("tensors '");
                    m.append(prev.name);
                    m.appendCString("' and '");
                    m.append(e.name);
                    m.appendCString("' overlap: [");
                    m.append(String.withU64(prev.begin));
                    m.appendCString(", ");
                    m.append(String.withU64(prev.end));
                    m.appendCString(") and [");
                    m.append(String.withU64(e.begin));
                    m.appendCString(", ");
                    m.append(String.withU64(e.end));
                    m.appendCString(")");
                    }
                else
                    {
                    m.appendCString("tensor '");
                    m.append(e.name);
                    m.appendCString("' starts at byte ");
                    m.append(String.withU64(e.begin));
                    m.appendCString(" of the data, not at ");
                    m.append(String.withU64(pos));
                    if (prev == (_TensorEntry*)0)
                        m.appendCString(", where the first tensor's data starts");
                    else
                        {
                        m.appendCString(", where '");
                        m.append(prev.name);
                        m.appendCString("' ends, padded to the alignment");
                        }
                    }
                delete order;
                fail(m);
                }
            pos = e.end + (align - e.end % align) % align;
            if (e.end > e.begin || prev == (_TensorEntry*)0)
                prev = e;
            }
        if (n > 0 && dataLen > pos)
            {
            String* m = String.withCString("the data holds ");
            m.append(String.withU64(dataLen));
            m.appendCString(" bytes, but the tensors end at ");
            m.append(String.withU64(pos));
            delete order;
            fail(m);
            }

        // The tensors, in the order of their data.
        Map<String, Tensor>* out = new Map();
        for (u32 j = 0; j < n; j++)
            {
            _TensorEntry* e = (_TensorEntry*)entries.get(order[j]);
            Tensor* t = makeTensor(e, start, text);
            if (t == (Tensor*)0)
                {
                delete order;
                where = (String*)0;
                failC("the file cannot be read");
                }
            out.set(e.name, t);
            }
        delete order;
        GGUFFile* gf = new GGUFFile();
        gf._path = path;
        gf._version = ver;
        gf._alignment = align;
        gf._dataOffset = start;
        gf._tensors = out;
        gf._metadata = meta;
        gf._keys = keys;
        gf._names = names;
        return gf;
        }

    // A checked entry's tensor: plain types borrow from the mapping (or are
    // read into storages of their own), MXFP4 is laid out as mxfp4, every
    // other block type keeps its blocks as the file has them. Null when the
    // file cannot be read.
    Tensor* makeTensor(_TensorEntry* e, u64 start, Map<String, String>* text)
        {
        Tensor* t = new Tensor();
        t._name = e.name;
        t._code = e.code;
        t._ggml = (i32)e.ggml;
        t._rank = e.rank;
        t._metadata = text;
        u64 st = 1;
        u64 k = e.rank;
        while (k > 0)
            {
            k = k - 1;
            t._shape[k] = e.shape[k];
            t._stride[k] = st;
            st = st * e.shape[k];
            }
        u64 pos = start + e.begin;
        u64 nbytes = e.end - e.begin;
        if (e.ggml == 39)
            {
            // MXFP4 blocks are a scale byte, then 16 bytes whose low nibbles
            // are elements 0-15 and high nibbles 16-31; mxfp4 keeps elements
            // in order, two a byte (the first in the low nibble), and the
            // scales apart.
            u64 nb = e.count / 32;
            TensorStorage* es = TensorStorage.alloc(e.count, 4);
            TensorStorage* ss = TensorStorage.alloc(nb, 8);
            u8* src = (u8*)0;
            u8* tmp = (u8*)0;
            if (pos + nbytes <= loaded)
                src = buf + pos;
            else
                {
                tmp = new u8[nbytes == 0 ? 1 : nbytes];
                if (!copyOut(pos, tmp, nbytes))
                    {
                    delete tmp;
                    return (Tensor*)0;
                    }
                src = tmp;
                }
            for (u64 b = 0; b < nb; b++)
                {
                u8* blk = src + b * 17;
                ss.data[b] = blk[0];
                for (u64 j = 0; j < 16; j++)
                    {
                    u8 lo = (u8)(blk[1 + j] & 15);
                    u8 hi = (u8)(blk[1 + j] >> 4);
                    u64 sh = (j & 1) * 4;
                    es.data[b * 16 + (j >> 1)] = es.data[b * 16 + (j >> 1)] | (u8)(lo << sh);
                    es.data[b * 16 + 8 + (j >> 1)] = es.data[b * 16 + 8 + (j >> 1)] | (u8)(hi << sh);
                    }
                }
            if (tmp != (u8*)0)
                delete tmp;
            u64 q = e.rank;
            u64 sst = 1;
            k = q;
            while (k > 0)
                {
                k = k - 1;
                t._sstride[k] = sst;
                sst = sst * (k == q - 1 ? e.shape[k] / 32 : e.shape[k]);
                }
            es.scales = ss;
            es.sdata = ss.data;
            t._storage = es;
            t._elem = "mx_f4_32";
            t._spell = "mxfp4";
            return t;
            }
        bool plainType = e.code < _TENSOR_DTYPES;
        u64 bits = plainType ? _tensor_dtype_bits(e.code) : 8;
        u64 n = plainType ? e.count : nbytes;
        u64 size1 = bits / 8;
        if (plainType)
            {
            t._elem = _tensor_dtype_elem(e.code);
            t._spell = _tensor_dtype_spell(e.code);
            }
#if OS_windows || OS_unix
        bool borrow = f.base != (u8*)0 && pos >= 64 && (u64)(pointer)(f.base + pos) % size1 == 0;
#else
        // Elsewhere only a file's bytes in memory (a Data) are borrowed from.
        bool borrow = f.data != (Data*)0 && pos >= 64 && (u64)(pointer)(f.base + pos) % size1 == 0;
#endif
        if (borrow)
            t._storage = TensorStorage.borrow(f.base + pos, n, bits, (pointer)f);
        else
            {
            t._storage = TensorStorage.alloc(n, bits);
            if (!copyOut(pos, t._storage.data, nbytes))
                return (Tensor*)0;
#if ARCH_m68k
            if (plainType)
                _tensor_swap(t._storage.data, nbytes, _tensor_swap_unit(e.code));
#endif
            }
        return t;
        }
    }
