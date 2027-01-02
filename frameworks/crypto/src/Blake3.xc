// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Blake3.xc — BLAKE3: a hash with output of any length, a keyed hash (a MAC
// or PRF) under a 32-byte key, and key derivation from a context string.
//
//     Data* d = Blake3.hash(bytes, n);                  // 32 bytes
//     Data* x = Blake3.hash(bytes, n, 100);             // 100 bytes
//     secret: Data* t = Blake3.keyedHash(key, bytes, n);        // key: 32 bytes
//     secret: Data* k = Blake3.deriveKey(context, material, n, 32);
//
//     Blake3* b = new Blake3();           // then b.initKeyed(key) or b.initDerive(context)
//     b.update(bytes, n);
//     Data* d = b.finalize(32);           // may be called again, and update() go on
//
// The input is split into 1024-byte chunks, each hashed on its own, and the
// chunks' chaining values are joined in a binary tree. A stack of subtree
// values holds the tree's right edge, so the memory used is fixed.
//
// The key, the chaining values, the buffered block and the working words
// are secret: fields, wiped when the object is freed. The compression has no
// branch and no table indexed by data, so its time depends on the lengths
// alone. A keyed hash, and the key material of a derivation, are compressed
// :constantTime; a plain hash, of public data, takes a copy of the same code
// without the constant-time frame clearing. Lengths are public.
#import "Foundation.xc"
#import "Memory.xc"

u32 _blake3IV[8] = {
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
};

// Where each message word of a round comes from in the round before.
u8 _blake3Perm[16] = { 2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8 };

#define _B3_CHUNK_START  1
#define _B3_CHUNK_END    2
#define _B3_PARENT       4
#define _B3_ROOT         8
#define _B3_KEYED        16
#define _B3_DERIVE_CTX   32
#define _B3_DERIVE_KEY   64

// One G step on four state words, with message words x and y.
#define _B3G(a, b, c, d, x, y)                                  \
    a = a + b + x; d = d ^ a; d = (d >> 16) | (d << 16);        \
    c = c + d;     b = b ^ c; b = (b >> 12) | (b << 20);        \
    a = a + b + y; d = d ^ a; d = (d >> 8) | (d << 24);         \
    c = c + d;     b = b ^ c; b = (b >> 7) | (b << 25);

// One round, its message words at q[r] to q[r + 15]: the columns, then the
// diagonals.
#define _B3ROUND(r)                                             \
    _B3G(v0, v4, v8,  v12, q[(r) + 0],  q[(r) + 1])             \
    _B3G(v1, v5, v9,  v13, q[(r) + 2],  q[(r) + 3])             \
    _B3G(v2, v6, v10, v14, q[(r) + 4],  q[(r) + 5])             \
    _B3G(v3, v7, v11, v15, q[(r) + 6],  q[(r) + 7])             \
    _B3G(v0, v5, v10, v15, q[(r) + 8],  q[(r) + 9])             \
    _B3G(v1, v6, v11, v12, q[(r) + 10], q[(r) + 11])            \
    _B3G(v2, v7, v8,  v13, q[(r) + 12], q[(r) + 13])            \
    _B3G(v3, v4, v9,  v14, q[(r) + 14], q[(r) + 15])

// The compression function's body (see Blake3._compress). Each round reads
// its own 16 words of the schedule, so no message word is held in a
// register across rounds and the 16 state words keep the registers.
#define _B3COMPRESS                                             \
    u32 v0 = cv[0]; u32 v1 = cv[1]; u32 v2 = cv[2]; u32 v3 = cv[3];     \
    u32 v4 = cv[4]; u32 v5 = cv[5]; u32 v6 = cv[6]; u32 v7 = cv[7];     \
    u32 v8 = _blake3IV[0]; u32 v9 = _blake3IV[1];               \
    u32 v10 = _blake3IV[2]; u32 v11 = _blake3IV[3];             \
    u32 v12 = (u32)counter; u32 v13 = (u32)(counter >> 32);     \
    u32 v14 = blockLen; u32 v15 = flags;                        \
    _B3ROUND(0) _B3ROUND(16) _B3ROUND(32) _B3ROUND(48)          \
    _B3ROUND(64) _B3ROUND(80) _B3ROUND(96)                      \
    if (wide)                                                   \
        {                                                       \
        out[8] = v8 ^ cv[0];   out[9] = v9 ^ cv[1];             \
        out[10] = v10 ^ cv[2]; out[11] = v11 ^ cv[3];           \
        out[12] = v12 ^ cv[4]; out[13] = v13 ^ cv[5];           \
        out[14] = v14 ^ cv[6]; out[15] = v15 ^ cv[7];           \
        }                                                       \
    out[0] = v0 ^ v8;  out[1] = v1 ^ v9;  out[2] = v2 ^ v10; out[3] = v3 ^ v11; \
    out[4] = v4 ^ v12; out[5] = v5 ^ v13; out[6] = v6 ^ v14; out[7] = v7 ^ v15;

class Blake3
    {
    secret: u32 _key[8];        // the key words: the IV, the key, or the derived context key
    secret: u32 _cv[8];         // the current chunk's chaining value
    secret: u32 _stack[432];    // the subtrees' chaining values, 8 words each (54 levels)
    secret: u32 _q[112];        // the message schedule of the block being compressed
    secret: u32 _t[16];         // a chaining value or an output block being made
    secret: u32 _r[8];          // the root node's chaining value, in finalize
    secret: u8 _buf[64];        // the current chunk's block not yet compressed
    u64 _chunk;                 // the current chunk's index
    u32 _bufLen;
    u32 _blocks;                // blocks of the current chunk compressed
    u32 _stackLen;
    u32 _flags;                 // the mode: 0, keyed, or deriving

    // The schedule of all seven rounds from its first 16 words, q[0] to
    // q[15]: each round's words are the round before's, permuted.
    static void _expand(u32* q)
        {
        for (u32 r = 16; r < 112; r = r + 16) : serial
            for (u32 i = 0; i < 16; i++) : serial
                q[r + i] = q[r - 16 + (u32)_blake3Perm[i]];
        }

    // The schedule of a 64-byte block at p (little-endian words).
    static void _schedule(u32* q, u8* p)
        {
        for (u32 i = 0; i < 16; i++) : serial
            q[i] = (u32)p[i * 4] | ((u32)p[i * 4 + 1] << 8) | ((u32)p[i * 4 + 2] << 16) | ((u32)p[i * 4 + 3] << 24);
        Blake3._expand(q);
        }

    // The compression function on chaining value cv and schedule q. With
    // wide false, out gets the 8-word chaining value; with wide true, the 16
    // words of a root output block. out may be cv when wide is false.
    static void _compress(u32* cv, u32* q, u32 blockLen, u64 counter, u32 flags, u32* out, bool wide)
        {
        _B3COMPRESS
        }

    // The same, constant-time, for a key or key material.
    static void _compressCt(u32* cv, u32* q, u32 blockLen, u64 counter, u32 flags, u32* out, bool wide) : constantTime
        {
        _B3COMPRESS
        }

    // The compression in mode flags: constant-time unless the input is
    // public (a plain hash, or a derivation's context string).
    static void _compressIn(u32 mode, u32* cv, u32* q, u32 blockLen, u64 counter, u32 flags, u32* out, bool wide)
        {
        if ((mode & (_B3_KEYED | _B3_DERIVE_KEY)) != 0)
            Blake3._compressCt(cv, q, blockLen, counter, flags, out, wide);
        else
            Blake3._compress(cv, q, blockLen, counter, flags, out, wide);
        }

    // The chaining value of the whole 1024-byte chunk at p, index chunk,
    // into out, with q as the schedule's space.
    static void _chunkCv(u8* p, u64 chunk, u32* key, u32 mode, u32* q, u32* out)
        {
        for (u32 i = 0; i < 8; i++) : serial
            out[i] = key[i];
        for (u32 b = 0; b < 16; b++) : serial
            {
            u32 f = mode;
            if (b == 0)
                f = f | _B3_CHUNK_START;
            if (b == 15)
                f = f | _B3_CHUNK_END;
            Blake3._schedule(q, p + b * 64);
            Blake3._compressIn(mode, out, q, 64, chunk, f, out, false);
            }
        }

    // A parent node's chaining value from its children's, into out (which
    // may be left or right).
    void _parent(u32* left, u32* right, u32* out)
        {
        for (u32 i = 0; i < 8; i++) : serial
            {
            _q[i] = left[i];
            _q[i + 8] = right[i];
            }
        Blake3._expand(&_q[0]);
        Blake3._compressIn(_flags, &_key[0], &_q[0], 64, (u64)0, _flags | _B3_PARENT, out, false);
        }

    // A finished chunk's chaining value onto the stack, total being the
    // number of chunks so far: as many completed subtrees as total has
    // trailing zero bits are merged first.
    void _push(u32* cv, u64 total)
        {
        for (u32 i = 0; i < 8; i++) : serial
            _t[i] = cv[i];
        while ((total & 1) == 0) : serial
            {
            _stackLen = _stackLen - 1;
            self._parent(&_stack[_stackLen * 8], &_t[0], &_t[0]);
            total = total >> 1;
            }
        for (u32 i = 0; i < 8; i++) : serial
            _stack[_stackLen * 8 + i] = _t[i];
        _stackLen = _stackLen + 1;
        }

    // A new chunk with the key words as its chaining value.
    void _newChunk(void)
        {
        for (u32 i = 0; i < 8; i++) : serial
            _cv[i] = _key[i];
        _blocks = 0;
        _bufLen = 0;
        }

    // Begin a hash in mode flags with key words k.
    void _start(u32* k, u32 flags)
        {
        for (u32 i = 0; i < 8; i++) : serial
            _key[i] = k[i];
        _flags = flags;
        _chunk = 0;
        _stackLen = 0;
        self._newChunk();
        Memory.wipe((pointer)&_buf[0], 64);
        }

    // A new unkeyed hash; init() again starts the object over.
    void init(void)
        {
        self._start(&_blake3IV[0], 0);
        }

    // A new keyed hash under a 32-byte key.
    void initKeyed(secret: u8* key) : constantTime
        {
        secret: u32 k[8];
        for (u32 i = 0; i < 8; i++) : serial
            k[i] = (u32)key[i * 4] | ((u32)key[i * 4 + 1] << 8) | ((u32)key[i * 4 + 2] << 16) | ((u32)key[i * 4 + 3] << 24);
        self._start(&k[0], _B3_KEYED);
        }

    // A new key derivation for a context string: the context is hashed to
    // the key words, and the key material then goes through update().
    void initDerive(String* context)
        {
        self._start(&_blake3IV[0], _B3_DERIVE_CTX);
        u32 n = context != (String*)0 ? context.byteLength() : 0;
        if (n > 0)
            self.update(context.cString(), n);
        secret: u8 ck[32];
        self.finalizeInto(&ck[0], 32);
        secret: u32 k[8];
        for (u32 i = 0; i < 8; i++) : serial
            k[i] = (u32)ck[i * 4] | ((u32)ck[i * 4 + 1] << 8) | ((u32)ck[i * 4 + 2] << 16) | ((u32)ck[i * 4 + 3] << 24);
        self._start(&k[0], _B3_DERIVE_KEY);
        }

    // The flags for the current chunk's next block.
    u32 _chunkFlags(void)
        {
        return _flags | (_blocks == 0 ? _B3_CHUNK_START : 0);
        }

    // The buffered block, full, into the chunk's chaining value; when it is
    // the chunk's last, the chunk is finished and pushed. Called only when
    // more input follows.
    void _flushBlock(void)
        {
        Blake3._schedule(&_q[0], &_buf[0]);
        if (_blocks == 15)
            {
            Blake3._compressIn(_flags, &_cv[0], &_q[0], 64, _chunk, self._chunkFlags() | _B3_CHUNK_END, &_cv[0], false);
            _chunk = _chunk + 1;
            self._push(&_cv[0], _chunk);
            self._newChunk();
            }
        else
            {
            Blake3._compressIn(_flags, &_cv[0], &_q[0], 64, _chunk, self._chunkFlags(), &_cv[0], false);
            _blocks = _blocks + 1;
            _bufLen = 0;
            }
        }

    // n more bytes of input.
    void update(secret: u8* p, u32 n)
        {
        u32 at = 0;
        while (at < n) : serial
            {
            if (_bufLen == 64)
                self._flushBlock();
            // Whole chunks straight from the input, while more input follows
            // them (the last chunk may be the root, so it waits).
            while (_blocks == 0 && _bufLen == 0 && n - at > 1024) : serial
                {
                Blake3._chunkCv(p + at, _chunk, &_key[0], _flags, &_q[0], &_cv[0]);
                _chunk = _chunk + 1;
                self._push(&_cv[0], _chunk);
                self._newChunk();
                at = at + 1024;
                }
            u32 k = 64 - _bufLen;
            if (k > n - at)
                k = n - at;
            for (u32 i = 0; i < k; i++) : serial
                _buf[_bufLen + i] = p[at + i];
            _bufLen = _bufLen + k;
            at = at + k;
            }
        }

    // outLen bytes of output into out. The hash is unchanged, so more input
    // may follow and finalize be called again.
    void finalizeInto(secret: u8* out, u32 outLen)
        {
        // The current chunk's last block, zero-padded.
        for (u32 i = 0; i < 16; i++) : serial
            _q[i] = 0;
        for (u32 i = 0; i < _bufLen; i++) : serial
            _q[i / 4] = _q[i / 4] | ((u32)_buf[i] << (8 * (i % 4)));
        Blake3._expand(&_q[0]);
        for (u32 i = 0; i < 8; i++) : serial
            _r[i] = _cv[i];
        u64 counter = _chunk;
        u32 blockLen = _bufLen;
        u32 flags = self._chunkFlags() | _B3_CHUNK_END;
        // Up the right edge of the tree: each subtree on the stack is the
        // left child of a parent whose right child is what is below it.
        u32 s = _stackLen;
        while (s > 0) : serial
            {
            s = s - 1;
            Blake3._compressIn(_flags, &_r[0], &_q[0], blockLen, counter, flags, &_t[0], false);
            for (u32 i = 0; i < 8; i++) : serial
                {
                _q[i] = _stack[s * 8 + i];
                _q[i + 8] = _t[i];
                _r[i] = _key[i];
                }
            Blake3._expand(&_q[0]);
            counter = 0;
            blockLen = 64;
            flags = _flags | _B3_PARENT;
            }
        // The root node, compressed once for each 64 bytes of output.
        u32 o = 0;
        u64 block = 0;
        while (o < outLen) : serial
            {
            Blake3._compressIn(_flags, &_r[0], &_q[0], blockLen, block, flags | _B3_ROOT, &_t[0], true);
            for (u32 i = 0; i < 64 && o < outLen; i++) : serial
                {
                out[o] = (u8)(_t[i / 4] >> (8 * (i % 4)));
                o = o + 1;
                }
            block = block + 1;
            }
        }

    // outLen bytes of output, as Data.
    Data* finalize(u32 outLen)
        {
        Data* d = Data.withLength(outLen);
        self.finalizeInto(d.bytes(), outLen);
        return d;
        }

    // The 32-byte hash of n bytes.
    static Data* hash(u8* p, u32 n)
        {
        return Blake3.hash(p, n, 32);
        }

    // outLen bytes of the hash of n bytes.
    static Data* hash(u8* p, u32 n, u32 outLen)
        {
        Blake3* b = new Blake3();
        b.update(p, n);
        return b.finalize(outLen);
        }

    // The 32-byte keyed hash of n bytes under a 32-byte key.
    static secret: Data* keyedHash(secret: u8* key, secret: u8* p, u32 n)
        {
        return Blake3.keyedHash(key, p, n, 32);
        }

    // outLen bytes of the keyed hash.
    static secret: Data* keyedHash(secret: u8* key, secret: u8* p, u32 n, u32 outLen)
        {
        Blake3* b = new Blake3();
        b.initKeyed(key);
        b.update(p, n);
        secret: Data* d = Data.withLength(outLen);
        b.finalizeInto(d.bytes(), outLen);
        return d;
        }

    // outLen bytes of key derived from n bytes of key material for a
    // context string, which should be fixed, unique to the application and
    // the purpose, and not made from secret or variable data.
    static secret: Data* deriveKey(String* context, secret: u8* material, u32 n, u32 outLen)
        {
        Blake3* b = new Blake3();
        b.initDerive(context);
        b.update(material, n);
        secret: Data* d = Data.withLength(outLen);
        b.finalizeInto(d.bytes(), outLen);
        return d;
        }
    }

#undef _B3COMPRESS
#undef _B3ROUND
#undef _B3G
#undef _B3_CHUNK_START
#undef _B3_CHUNK_END
#undef _B3_PARENT
#undef _B3_ROOT
#undef _B3_KEYED
#undef _B3_DERIVE_CTX
#undef _B3_DERIVE_KEY
