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

// Tokenizer.xc — byte-level BPE tokenizers read from Hugging Face
// tokenizer.json files.
// ===========================================================================
//
//     Tokenizer* tok = Tokenizer.load("model/tokenizer.json");
//     tensor<i32, 1> ids = tok.encode(String.withCString("Hello, world"));
//     String* back = tok.decode(ids);                 // "Hello, world"
//
// encode gives the ids the Hugging Face `tokenizers` package gives for the
// same file and text, and decode turns ids back into text. The ids are a
// tensor<i32, 1>, the type Inference.embedding and the model code take.
//
// ── What a file may hold ────────────────────────────────────────────────────
//
//     model           BPE, with unk_token, continuing_subword_prefix,
//                     end_of_word_suffix, fuse_unk, byte_fallback and
//                     ignore_merges; merges as "a b" strings or ["a", "b"]
//     added_tokens    special or not, with lstrip, rstrip, single_word and
//                     normalized
//     normalizer      null, NFC, or a Sequence of those
//     pre_tokenizer   null, Split, ByteLevel, or a Sequence of those, with
//                     ByteLevel last. Split takes a literal String pattern,
//                     or the Regex the Qwen 3.5 and later tokenizers use, or
//                     the o200k expression the gpt-oss and GPT-4o tokenizers
//                     use (scanners below follow those two expressions), with
//                     any behavior and invert. ByteLevel takes add_prefix_space
//                     and use_regex: with use_regex true (the GPT-2,
//                     GPT-NeoX, Pythia and OLMoE layout) the text is first
//                     split by the GPT-2 expression below (a scanner over
//                     Unicode classes, no regular expression engine).
//     post_processor  null, ByteLevel, or TemplateProcessing with only the
//                     single sequence A and no special tokens (none adds
//                     ids)
//     decoder         null or ByteLevel
//
// Anything else is refused by load, with a message naming it, rather than
// tokenized differently. truncation and padding are ignored. When a
// tokenizer_config.json sits beside the file, its bos_token, eos_token,
// pad_token and unk_token give bosId() and the others.
//
// ── How a text is encoded ───────────────────────────────────────────────────
//
// As the tokenizers package does it:
//
//   1. Added tokens whose `normalized` is false are found in the raw text,
//      leftmost first and the longest at a position, and become their ids.
//      single_word skips a match with a word character (Unicode
//      Alphabetic, a mark, a decimal digit, a connector such as '_', or a
//      joiner) on either side; lstrip and rstrip take the white space
//      beside a match into it.
//   2. Each piece between them is normalised (NFC), then searched for the
//      added tokens whose `normalized` is true, in their normalised form.
//   3. What is left is split by the pre-tokenizer (a ByteLevel with
//      use_regex splits by the GPT-2 expression first), and each piece
//      mapped byte by byte to the GPT-2 alphabet (ByteLevel).
//   4. BPE merges each piece: the pair with the lowest rank first, the
//      leftmost of equal ranks. Pieces of up to 24 bytes are cached.
//
// setEncodeSpecialTokens(true) treats special added tokens as text.
//
// ── Unicode ─────────────────────────────────────────────────────────────────
//
// The character classes (letters, marks, numbers, white space) are Unicode
// 16.0, as the package's regular expressions see them, and NFC composes by
// Unicode 9.0, as its normaliser does, so both agree with it for every
// character. TokenizerUnicode.xc holds the tables (about 23 KB of source),
// decoded into lookup tables of about 170 KB the first time a tokenizer is
// made. A text that is not valid UTF-8 is read with each bad byte as
// U+FFFD.
//
// ── Decoding ────────────────────────────────────────────────────────────────
//
// decode maps each token back through the GPT-2 alphabet to bytes (a token
// with a character outside it, such as most added tokens, gives its own
// UTF-8), and reads the bytes as UTF-8 with each bad sequence as U+FFFD.
// Ids no token has are left out. decode(ids, true) leaves out special
// tokens too; the tokenizers package's decode does that by default.
//
// ── Threads ─────────────────────────────────────────────────────────────────
//
// A Tokenizer keeps working buffers and its cache in the object: use one
// from one thread at a time.
//
// ── Errors ──────────────────────────────────────────────────────────────────
//
// load throws a TokenizerError naming the file and what is wrong with it:
// JSON that cannot be read, a component or option this file does not
// support, a merge whose parts are not in the vocabulary.
//
// ── Availability ────────────────────────────────────────────────────────────
//
// Every target with tensors (all but xt6502).

#if ARCH_6502
#error "Tokenizer: not available on xt6502"
#endif

#import "Foundation.xc"
#import "Error.xc"
#import "Files.xc"
#import "TensorStorage.xc"
#import "TokenizerUnicode.xc"

#define _TOK_NONE $FFFFFFFF
#define _TOK_CACHE_SLOTS 8192
#define _TOK_CACHE_KEY 24

// Character classes, as _tok_cls gives them: one of the first five, plus
// _TOK_WORD for a word character (Unicode Alphabetic, M, Nd, Pc or
// Join_Control).
#define _TOK_O 0
#define _TOK_L 1
#define _TOK_M 2
#define _TOK_N 3
#define _TOK_WS 4
#define _TOK_WORD 8

// Pre-tokenizer steps and Split behaviours.
#define _TOK_SPLIT 1
#define _TOK_BYTELEVEL 2
#define _TOK_REMOVED 0
#define _TOK_ISOLATED 1
#define _TOK_MERGED_PREV 2
#define _TOK_MERGED_NEXT 3
#define _TOK_CONTIGUOUS 4
#define _TOK_PATTERN_LITERAL 0
#define _TOK_PATTERN_QWEN 1
#define _TOK_PATTERN_GPT2 2
#define _TOK_PATTERN_O200K 3

// A letter's general category, as _tok_lookup of _tok_cat gives it in the
// high four bits (see gen-tokenizer-unicode.py).
#define _TOK_SUB_NONE 0
#define _TOK_SUB_LU 1
#define _TOK_SUB_LL 2
#define _TOK_SUB_LT 3
#define _TOK_SUB_LM 4
#define _TOK_SUB_LO 5

// Added-token flags.
#define _TOK_SPECIAL 1
#define _TOK_LSTRIP 2
#define _TOK_RSTRIP 4
#define _TOK_SINGLE 8
#define _TOK_NORMALIZED 16

// The two Split expressions the scanners follow: the one of the Qwen 3.5
// and later tokenizers, and the o200k one of the gpt-oss and GPT-4o
// tokenizers. Anything else is refused.
u8* _tok_qwen_pattern(void)
    {
    return "(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\\r\\n\\p{L}\\p{N}]?[\\p{L}\\p{M}]+|\\p{N}"
           "| ?[^\\s\\p{L}\\p{M}\\p{N}]+[\\r\\n]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+";
    }

u8* _tok_o200k_pattern(void)
    {
    return "[^\\r\\n\\p{L}\\p{N}]?[\\p{Lu}\\p{Lt}\\p{Lm}\\p{Lo}\\p{M}]*"
           "[\\p{Ll}\\p{Lm}\\p{Lo}\\p{M}]+(?i:'s|'t|'re|'ve|'m|'ll|'d)?"
           "|[^\\r\\n\\p{L}\\p{N}]?[\\p{Lu}\\p{Lt}\\p{Lm}\\p{Lo}\\p{M}]+"
           "[\\p{Ll}\\p{Lm}\\p{Lo}\\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?"
           "|\\p{N}{1,3}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n/]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+";
    }

// ═════════════════════════════════════════════════════════════════════════════
// Unicode tables: decoded from TokenizerUnicode.xc once, into two-level
// tables (a block number for each 256 code points, then the blocks, each
// distinct block once) and two small hash tables.
// ═════════════════════════════════════════════════════════════════════════════

u8* _tok_cat;      // class of each code point
u8* _tok_ccc;      // canonical combining class (Unicode 9.0)
u8* _tok_qc;       // 1 where NFC may change a text holding the character
u32* _tok_dkey;    // decompositions: code point + 1, 0 when empty
u32* _tok_dfirst;
u32* _tok_dsecond; // 0 for a decomposition of one character
u32 _tok_dmask;
u64* _tok_ckey;    // compositions: (first << 21 | second) + 1, 0 when empty
u32* _tok_cval;
u32 _tok_cmask;
u16* _tok_b2u;     // the GPT-2 byte-level alphabet: byte -> code point
i16* _tok_u2b;     // and back, for code points below 324; -1 for others
bool _tok_ready;

u32 _tok_digit(u8 c)
    {
    if (c >= 'A' && c <= 'Z')
        return (u32)(c - 'A');
    if (c >= 'a' && c <= 'z')
        return (u32)(c - 'a') + 26;
    if (c >= '0' && c <= '9')
        return (u32)(c - '0') + 52;
    if (c == '+')
        return 62;
    return 63;
    }

// The numbers of a table string, one at a time.
class _TokDigits
    {
    u8* s;
    u32 at;

    u32 next(void)
        {
        u32 v = 0;
        u32 shift = 0;
        while (true)
            {
            u32 d = _tok_digit(s[at]);
            at = at + 1;
            v = v | ((d & 31) << shift);
            if ((d & 32) == 0)
                return v;
            shift = shift + 5;
            }
        return v;
        }
    }

u32 _tok_mix32(u32 k)
    {
    u32 h = k ^ (k >> 16);
    h = h * $45D9F3B;
    h = h ^ (h >> 16);
    h = h * $45D9F3B;
    return h ^ (h >> 16);
    }

u32 _tok_mix64(u64 k)
    {
    u64 x = k * $9E3779B97F4A7C15;
    return (u32)(x >> 32) ^ (u32)(x >> 7);
    }

// A full table of 0x110000 bytes as a two-level one: 0x1100 block numbers
// (u16, in the first 0x2200 bytes), then the distinct blocks.
u8* _tok_compress(u8* full)
    {
    u16* index = new u16[$1100];
    u32* hashes = new u32[$1100];
    u32* firsts = new u32[$1100];
    u32 distinct = 0;
    for (u32 b = 0; b < $1100; b++)
        {
        u8* blk = full + b * 256;
        u32 h = 2166136261;
        for (u32 i = 0; i < 256; i++)
            h = (h ^ (u32)blk[i]) * 16777619;
        u32 found = _TOK_NONE;
        for (u32 k = 0; k < distinct && found == _TOK_NONE; k++)
            {
            if (hashes[k] != h)
                continue;
            u8* other = full + firsts[k] * 256;
            bool same = true;
            for (u32 i = 0; i < 256 && same; i++)
                same = other[i] == blk[i];
            if (same)
                found = k;
            }
        if (found == _TOK_NONE)
            {
            found = distinct;
            hashes[distinct] = h;
            firsts[distinct] = b;
            distinct = distinct + 1;
            }
        index[b] = (u16)found;
        }
    u8* out = new u8[$2200 + distinct * 256];
    u16* oi = (u16*)out;
    for (u32 b = 0; b < $1100; b++)
        oi[b] = index[b];
    for (u32 k = 0; k < distinct; k++)
        {
        u8* src = full + firsts[k] * 256;
        u8* dst = out + $2200 + k * 256;
        for (u32 i = 0; i < 256; i++)
            dst[i] = src[i];
        }
    delete index;
    delete hashes;
    delete firsts;
    return out;
    }

u8 _tok_lookup(u8* t, u32 cp)
    {
    u16* index = (u16*)t;
    return t[$2200 + ((u32)index[cp >> 8] << 8) + (cp & 255)];
    }

// The class of cp, without the word bit.
u8 _tok_cls(u32 cp)
    {
    return _tok_lookup(_tok_cat, cp) & 7;
    }

// The general category of cp when it is a letter (one of _TOK_SUB_LU and up).
u8 _tok_lsub(u32 cp)
    {
    return _tok_lookup(_tok_cat, cp) >> 4;
    }

void _tok_add_decomposition(u32 cp, u32 first, u32 second)
    {
    u32 i = _tok_mix32(cp) & _tok_dmask;
    while (_tok_dkey[i] != 0)
        i = (i + 1) & _tok_dmask;
    _tok_dkey[i] = cp + 1;
    _tok_dfirst[i] = first;
    _tok_dsecond[i] = second;
    }

// The slot of cp's decomposition, or NONE.
u32 _tok_decomposition(u32 cp)
    {
    u32 i = _tok_mix32(cp) & _tok_dmask;
    while (_tok_dkey[i] != 0)
        {
        if (_tok_dkey[i] == cp + 1)
            return i;
        i = (i + 1) & _tok_dmask;
        }
    return _TOK_NONE;
    }

void _tok_add_composition(u32 first, u32 second, u32 cp)
    {
    u64 k = (((u64)first << 21) | (u64)second) + 1;
    u32 i = _tok_mix64(k) & _tok_cmask;
    while (_tok_ckey[i] != 0)
        i = (i + 1) & _tok_cmask;
    _tok_ckey[i] = k;
    _tok_cval[i] = cp;
    }

// Hangul syllables (algorithmic), as in UAX #15.
#define _TOK_SBASE $AC00
#define _TOK_LBASE $1100
#define _TOK_VBASE $1161
#define _TOK_TBASE $11A7
#define _TOK_LCOUNT 19
#define _TOK_VCOUNT 21
#define _TOK_TCOUNT 28
#define _TOK_NCOUNT 588
#define _TOK_SCOUNT 11172

// The primary composite of first and second, or NONE.
u32 _tok_compose(u32 first, u32 second)
    {
    if (first >= _TOK_LBASE && first < _TOK_LBASE + _TOK_LCOUNT
        && second >= _TOK_VBASE && second < _TOK_VBASE + _TOK_VCOUNT)
        return _TOK_SBASE + ((first - _TOK_LBASE) * _TOK_VCOUNT + (second - _TOK_VBASE)) * _TOK_TCOUNT;
    if (first >= _TOK_SBASE && first < _TOK_SBASE + _TOK_SCOUNT && (first - _TOK_SBASE) % _TOK_TCOUNT == 0
        && second > _TOK_TBASE && second < _TOK_TBASE + _TOK_TCOUNT)
        return first + (second - _TOK_TBASE);
    u64 k = (((u64)first << 21) | (u64)second) + 1;
    u32 i = _tok_mix64(k) & _tok_cmask;
    while (_tok_ckey[i] != 0)
        {
        if (_tok_ckey[i] == k)
            return _tok_cval[i];
        i = (i + 1) & _tok_cmask;
        }
    return _TOK_NONE;
    }

void _tok_unicode_init(void)
    {
    if (_tok_ready)
        return;
    u8* full = new u8[$110000];

    _TokDigits* r = new _TokDigits();
    r.s = _tok_cat_table();
    u32 cp = 0;
    for (u32 k = 0; k < _TOK_CAT_RUNS; k++)
        {
        u32 v = r.next();
        u32 n = (v >> 8) + 1;
        u8 c = (u8)(v & 255);
        for (u32 i = 0; i < n; i++)
            full[cp + i] = c;
        cp = cp + n;
        }
    _tok_cat = _tok_compress(full);

    r.s = _tok_ccc_table();
    r.at = 0;
    cp = 0;
    for (u32 k = 0; k < _TOK_CCC_RUNS; k++)
        {
        u32 n = r.next() + 1;
        u8 c = (u8)r.next();
        for (u32 i = 0; i < n; i++)
            full[cp + i] = c;
        cp = cp + n;
        }
    _tok_ccc = _tok_compress(full);

    // The quick check starts from the non-starters.
    for (u32 i = 0; i < $110000; i++)
        full[i] = full[i] != 0 ? (u8)1 : (u8)0;
    _tok_dmask = 4095;
    _tok_dkey = new u32[4096];
    _tok_dfirst = new u32[4096];
    _tok_dsecond = new u32[4096];
    _tok_cmask = 2047;
    _tok_ckey = new u64[2048];
    _tok_cval = new u32[2048];
    r.s = _tok_dec_table();
    r.at = 0;
    cp = 0;
    for (u32 k = 0; k < _TOK_DEC_COUNT; k++)
        {
        u32 v = r.next();
        cp = cp + (v >> 2);
        u32 z = r.next();
        u32 first = (z & 1) != 0 ? cp - ((z + 1) >> 1) : cp + (z >> 1);
        u32 second = 0;
        if ((v & 2) != 0)
            second = r.next();
        _tok_add_decomposition(cp, first, second);
        if ((v & 1) != 0)
            {
            _tok_add_composition(first, second, cp);
            full[second] = 1;
            }
        else
            full[cp] = 1;
        }
    for (u32 c = _TOK_VBASE; c < _TOK_VBASE + _TOK_VCOUNT; c++)
        full[c] = 1;
    for (u32 c = _TOK_TBASE + 1; c < _TOK_TBASE + _TOK_TCOUNT; c++)
        full[c] = 1;
    _tok_qc = _tok_compress(full);
    delete full;

    // GPT-2's bytes_to_unicode: printable Latin-1 bytes stand for
    // themselves, the others for 256, 257, … in byte order.
    _tok_b2u = new u16[256];
    _tok_u2b = new i16[324];
    for (u32 c = 0; c < 324; c++)
        _tok_u2b[c] = (i16)-1;
    u32 extra = 0;
    for (u32 b = 0; b < 256; b++)
        {
        bool keep = (b >= 33 && b <= 126) || (b >= 161 && b <= 172) || b >= 174;
        u32 u = b;
        if (!keep)
            {
            u = 256 + extra;
            extra = extra + 1;
            }
        _tok_b2u[b] = (u16)u;
        _tok_u2b[u] = (i16)b;
        }
    _tok_ready = true;
    }

// ═════════════════════════════════════════════════════════════════════════════
// UTF-8
// ═════════════════════════════════════════════════════════════════════════════

bool _tok_cont(u8 c)
    {
    return (c & $C0) == $80;
    }

// The code point at s[i] of the n bytes, its length in *len. A byte that
// does not start a valid sequence reads as U+FFFD, one byte long.
u32 _tok_utf8(u8* s, u32 n, u32 i, u32* len)
    {
    u32 c = (u32)s[i];
    if (c < $80)
        {
        *len = 1;
        return c;
        }
    if (c >= $C2 && c < $E0 && i + 1 < n && _tok_cont(s[i + 1]))
        {
        *len = 2;
        return ((c & $1F) << 6) | ((u32)s[i + 1] & $3F);
        }
    if (c >= $E0 && c < $F0 && i + 2 < n && _tok_cont(s[i + 1]) && _tok_cont(s[i + 2]))
        {
        u32 v = ((c & $0F) << 12) | (((u32)s[i + 1] & $3F) << 6) | ((u32)s[i + 2] & $3F);
        if (v >= $800 && (v < $D800 || v > $DFFF))
            {
            *len = 3;
            return v;
            }
        }
    if (c >= $F0 && c < $F5 && i + 3 < n && _tok_cont(s[i + 1]) && _tok_cont(s[i + 2]) && _tok_cont(s[i + 3]))
        {
        u32 v = ((c & $07) << 18) | (((u32)s[i + 1] & $3F) << 12) | (((u32)s[i + 2] & $3F) << 6) | ((u32)s[i + 3] & $3F);
        if (v >= $10000 && v < $110000)
            {
            *len = 4;
            return v;
            }
        }
    *len = 1;
    return $FFFD;
    }

// Writes cp at d, returning its length.
u32 _tok_put_utf8(u8* d, u32 cp)
    {
    if (cp < $80)
        {
        d[0] = (u8)cp;
        return 1;
        }
    if (cp < $800)
        {
        d[0] = (u8)($C0 | (cp >> 6));
        d[1] = (u8)($80 | (cp & $3F));
        return 2;
        }
    if (cp < $10000)
        {
        d[0] = (u8)($E0 | (cp >> 12));
        d[1] = (u8)($80 | ((cp >> 6) & $3F));
        d[2] = (u8)($80 | (cp & $3F));
        return 3;
        }
    d[0] = (u8)($F0 | (cp >> 18));
    d[1] = (u8)($80 | ((cp >> 12) & $3F));
    d[2] = (u8)($80 | ((cp >> 6) & $3F));
    d[3] = (u8)($80 | (cp & $3F));
    return 4;
    }

// The length of the bad sequence at s[i], 0 when s[i] starts a valid one
// (whose length is then in *len): the maximal-subpart rule a lossy UTF-8
// reading uses.
u32 _tok_bad_utf8(u8* s, u32 n, u32 i, u32* len)
    {
    u8 b = s[i];
    if (b < $80)
        {
        *len = 1;
        return 0;
        }
    if (b >= $C2 && b <= $DF)
        {
        if (i + 1 < n && _tok_cont(s[i + 1]))
            {
            *len = 2;
            return 0;
            }
        return 1;
        }
    if (b >= $E0 && b <= $EF)
        {
        u8 lo = $80;
        u8 hi = $BF;
        if (b == $E0)
            lo = $A0;
        if (b == $ED)
            hi = $9F;
        if (i + 1 >= n || s[i + 1] < lo || s[i + 1] > hi)
            return 1;
        if (i + 2 >= n || !_tok_cont(s[i + 2]))
            return 2;
        *len = 3;
        return 0;
        }
    if (b >= $F0 && b <= $F4)
        {
        u8 lo = $80;
        u8 hi = $BF;
        if (b == $F0)
            lo = $90;
        if (b == $F4)
            hi = $8F;
        if (i + 1 >= n || s[i + 1] < lo || s[i + 1] > hi)
            return 1;
        if (i + 2 >= n || !_tok_cont(s[i + 2]))
            return 2;
        if (i + 3 >= n || !_tok_cont(s[i + 3]))
            return 3;
        *len = 4;
        return 0;
        }
    return 1;
    }

void _tok_free(pointer p)
    {
    __arc_release(p);
    }

u32 _tok_hash_bytes(u8* s, u32 n)
    {
    u32 h = 2166136261;
    for (u32 i = 0; i < n; i++)
        h = (h ^ (u32)s[i]) * 16777619;
    return h;
    }

bool _tok_same_bytes(u8* a, u8* b, u32 n)
    {
    for (u32 i = 0; i < n; i++)
        if (a[i] != b[i])
            return false;
    return true;
    }

// ═════════════════════════════════════════════════════════════════════════════
// TokenizerError
// ═════════════════════════════════════════════════════════════════════════════

class TokenizerError <Error>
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
// _TokJson — a strict JSON reader over the file's bytes. Values are read in
// place; `fields` records where each known key's value starts in an object,
// so a component can be read whatever order its keys come in.
// ═════════════════════════════════════════════════════════════════════════════

#define _TOK_KEYS 43

class _TokJson
    {
    u8* p;
    u64 n;
    u64 at;
    String* label;
    u8* buf;       // the last string read, unescaped
    u32 blen;
    u32 bcap;
    u64 pos[43];   // value positions from fields(), NONE when absent

    void init(void)
        {
        p = (u8*)0;
        n = 0;
        at = 0;
        buf = new u8[256];
        blen = 0;
        bcap = 256;
        }

    void dealloc(void)
        {
        _tok_free((pointer)buf);
        }

    String* message(u8* what)
        {
        String* s = String.withCString("tokenizer: ");
        s.append(label);
        s.appendCString(": ");
        s.appendCString(what);
        return s;
        }

    void fail(u8* what) throws
        {
        String* s = String.withCString("tokenizer: ");
        s.append(label);
        s.appendCString(": not valid JSON at byte ");
        s.append(String.withU64(at));
        s.appendCString(": ");
        s.appendCString(what);
        throw new TokenizerError(s);
        }

    void ws(void)
        {
        while (at < n && (p[at] == ' ' || p[at] == 9 || p[at] == 10 || p[at] == 13))
            at = at + 1;
        }

    u8 peekc(void)
        {
        ws();
        if (at >= n)
            return 0;
        return p[at];
        }

    bool take(u8 c)
        {
        ws();
        if (at < n && p[at] == c)
            {
            at = at + 1;
            return true;
            }
        return false;
        }

    void expect(u8 c, u8* what) throws
        {
        if (!take(c))
            fail(what);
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

    // `null`, taken if it is next.
    bool null(void)
        {
        ws();
        return word("null");
        }

    void putByte(u8 c)
        {
        if (blen == bcap)
            {
            u8* g = new u8[bcap * 2];
            for (u32 i = 0; i < blen; i++)
                g[i] = buf[i];
            _tok_free((pointer)buf);
            buf = g;
            bcap = bcap * 2;
            }
        buf[blen] = c;
        blen = blen + 1;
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

    // A string, unescaped into buf/blen.
    void str(void) throws
        {
        ws();
        if (at >= n || p[at] != '"')
            fail("a string was expected");
        at = at + 1;
        blen = 0;
        while (true)
            {
            u64 start = at;
            while (at < n && p[at] != '"' && p[at] != '\\' && p[at] >= 32)
                at = at + 1;
            u32 run = (u32)(at - start);
            if (blen + run > bcap)
                {
                u32 c = bcap;
                while (c < blen + run)
                    c = c * 2;
                u8* g = new u8[c];
                for (u32 i = 0; i < blen; i++)
                    g[i] = buf[i];
                _tok_free((pointer)buf);
                buf = g;
                bcap = c;
                }
            for (u32 i = 0; i < run; i++)
                buf[blen + i] = p[start + i];
            blen = blen + run;
            if (at >= n)
                fail("a string is not closed");
            u8 c = p[at];
            if (c == '"')
                {
                at = at + 1;
                return;
                }
            if (c < 32)
                fail("a control character in a string");
            at = at + 1;
            if (at >= n)
                fail("a string is not closed");
            u8 e = p[at];
            at = at + 1;
            if (e == '"' || e == '\\' || e == '/')
                putByte(e);
            else if (e == 'b')
                putByte(8);
            else if (e == 'f')
                putByte(12);
            else if (e == 'n')
                putByte(10);
            else if (e == 'r')
                putByte(13);
            else if (e == 't')
                putByte(9);
            else if (e == 'u')
                {
                u32 v = hex4();
                if (v >= $DC00 && v <= $DFFF)
                    fail("a lone trailing surrogate");
                if (v >= $D800 && v <= $DBFF)
                    {
                    if (at + 1 >= n || p[at] != '\\' || p[at + 1] != 'u')
                        fail("a lone leading surrogate");
                    at = at + 2;
                    u32 lo = hex4();
                    if (lo < $DC00 || lo > $DFFF)
                        fail("a lone leading surrogate");
                    v = $10000 + ((v - $D800) << 10) + (lo - $DC00);
                    }
                u8 tmp[4];
                u32 k = _tok_put_utf8(&tmp[0], v);
                for (u32 i = 0; i < k; i++)
                    putByte(tmp[i]);
                }
            else
                fail("an unknown escape in a string");
            }
        }

    bool strIs(u8* lit)
        {
        u32 k = 0;
        while (lit[k] != 0)
            {
            if (k >= blen || buf[k] != lit[k])
                return false;
            k = k + 1;
            }
        return k == blen;
        }

    String* strValue(void)
        {
        return String.withBytes(buf, blen);
        }

    // A non-negative integer below 2^32 - 1.
    u32 id(u8* what) throws
        {
        ws();
        if (at >= n || p[at] < '0' || p[at] > '9')
            fail(what);
        u64 v = 0;
        while (at < n && p[at] >= '0' && p[at] <= '9')
            {
            v = v * 10 + (u64)(p[at] - '0');
            if (v >= $FFFFFFFF)
                fail(what);
            at = at + 1;
            }
        if (at < n && (p[at] == '.' || p[at] == 'e' || p[at] == 'E'))
            fail(what);
        return (u32)v;
        }

    bool boolean(u8* what) throws
        {
        ws();
        if (word("true"))
            return true;
        if (word("false"))
            return false;
        fail(what);
        return false;
        }

    // Any value, skipped, without recursion.
    void skip(void) throws
        {
        u32 depth = 0;
        while (true)
            {
            u8 c = peekc();
            if (c == '{' || c == '[')
                {
                at = at + 1;
                depth = depth + 1;
                u8 close = c == '{' ? (u8)'}' : (u8)']';
                if (take(close))
                    depth = depth - 1;
                else
                    {
                    if (c == '{')
                        {
                        str();
                        expect(':', "':' was expected after a key");
                        }
                    continue;
                    }
                }
            else if (c == '"')
                str();
            else if (c == 't' || c == 'f')
                boolean("a value was expected");
            else if (c == 'n')
                {
                if (!null())
                    fail("a value was expected");
                }
            else if (c == '-' || (c >= '0' && c <= '9'))
                {
                at = at + 1;
                while (at < n && ((p[at] >= '0' && p[at] <= '9') || p[at] == '.' || p[at] == 'e'
                                  || p[at] == 'E' || p[at] == '+' || p[at] == '-'))
                    at = at + 1;
                }
            else
                fail("a value was expected");
            // After a value: close the containers it ends, then a comma.
            while (true)
                {
                if (depth == 0)
                    return;
                if (take(','))
                    {
                    // The next element; an object's starts with its key.
                    break;
                    }
                if (take('}') || take(']'))
                    {
                    depth = depth - 1;
                    continue;
                    }
                fail("',' or the end of an object or array was expected");
                }
            // Inside an object the next element is a key and ':'.
            if (_inObject())
                {
                str();
                expect(':', "':' was expected after a key");
                }
            }
        }

    // Whether the innermost open container at `at` (just after a comma) is
    // an object: the next non-space byte is then a key's '"' followed, after
    // the string, by ':'.
    bool _inObject(void)
        {
        u64 save = at;
        ws();
        if (at >= n || p[at] != '"')
            {
            at = save;
            return false;
            }
        u64 k = at + 1;
        while (k < n && p[k] != '"')
            {
            if (p[k] == '\\')
                k = k + 1;
            k = k + 1;
            }
        k = k + 1;
        while (k < n && (p[k] == ' ' || p[k] == 9 || p[k] == 10 || p[k] == 13))
            k = k + 1;
        at = save;
        return k < n && p[k] == ':';
        }

    // The index of a key this reader knows, or -1.
    i32 keyIndex(void)
        {
        if (strIs("type")) return 0;
        if (strIs("vocab")) return 1;
        if (strIs("merges")) return 2;
        if (strIs("unk_token")) return 3;
        if (strIs("continuing_subword_prefix")) return 4;
        if (strIs("end_of_word_suffix")) return 5;
        if (strIs("fuse_unk")) return 6;
        if (strIs("byte_fallback")) return 7;
        if (strIs("ignore_merges")) return 8;
        if (strIs("dropout")) return 9;
        if (strIs("pattern")) return 10;
        if (strIs("behavior")) return 11;
        if (strIs("invert")) return 12;
        if (strIs("add_prefix_space")) return 13;
        if (strIs("trim_offsets")) return 14;
        if (strIs("use_regex")) return 15;
        if (strIs("normalizers")) return 16;
        if (strIs("pretokenizers")) return 17;
        if (strIs("decoders")) return 18;
        if (strIs("processors")) return 19;
        if (strIs("id")) return 20;
        if (strIs("content")) return 21;
        if (strIs("single_word")) return 22;
        if (strIs("lstrip")) return 23;
        if (strIs("rstrip")) return 24;
        if (strIs("normalized")) return 25;
        if (strIs("special")) return 26;
        if (strIs("added_tokens")) return 27;
        if (strIs("normalizer")) return 28;
        if (strIs("pre_tokenizer")) return 29;
        if (strIs("post_processor")) return 30;
        if (strIs("decoder")) return 31;
        if (strIs("model")) return 32;
        if (strIs("Regex")) return 33;
        if (strIs("String")) return 34;
        if (strIs("bos_token")) return 35;
        if (strIs("eos_token")) return 36;
        if (strIs("pad_token")) return 37;
        if (strIs("single")) return 38;
        if (strIs("pair")) return 39;
        if (strIs("special_tokens")) return 40;
        if (strIs("Sequence")) return 41;
        if (strIs("type_id")) return 42;
        return -1;
        }

    // The object at `at`: records where the value of each known key starts
    // (the last when a key is there twice), skips the rest, and leaves `at`
    // after the object.
    void fields(void) throws
        {
        for (u32 k = 0; k < _TOK_KEYS; k++)
            pos[k] = $FFFFFFFFFFFFFFFF;
        expect('{', "an object was expected");
        if (take('}'))
            return;
        while (true)
            {
            str();
            i32 k = keyIndex();
            expect(':', "':' was expected after a key");
            ws();
            if (k >= 0)
                pos[k] = at;
            skip();
            if (take(','))
                continue;
            expect('}', "',' or '}' was expected");
            return;
            }
        }

    bool has(u32 k)
        {
        return pos[k] != $FFFFFFFFFFFFFFFF;
        }
    }

// ═════════════════════════════════════════════════════════════════════════════
// _TokFile — a whole file read into memory.
// ═════════════════════════════════════════════════════════════════════════════

class _TokFile
    {
    u8* bytes;
    u64 size;

    void dealloc(void)
        {
        _tok_free((pointer)bytes);
        }

    // The file at path, or null when it cannot be read.
    static _TokFile* readAll(String* path)
        {
        i32 h = _xt_file_open(path.cString(), "rb");
        if (h < 0)
            return (_TokFile*)0;
        i32 sz = _xt_file_size(path.cString());
        u32 cap = sz > 0 ? (u32)sz + 1 : 4096;
        u8* b = new u8[cap];
        u32 len = 0;
        while (true)
            {
            if (len == cap)
                {
                u8* g = new u8[cap * 2];
                for (u32 i = 0; i < len; i++)
                    g[i] = b[i];
                delete b;
                b = g;
                cap = cap * 2;
                }
            i32 got = _xt_file_read(h, b + len, cap - len);
            if (got < 0)
                {
                _xt_file_close(h);
                delete b;
                return (_TokFile*)0;
                }
            if (got == 0)
                break;
            len = len + (u32)got;
            }
        _xt_file_close(h);
        _TokFile* f = new _TokFile();
        f.bytes = b;
        f.size = (u64)len;
        return f;
        }
    }

// ═════════════════════════════════════════════════════════════════════════════
// Tokenizer
// ═════════════════════════════════════════════════════════════════════════════

class Tokenizer
    {
    String* _label;

    // The model's vocabulary: token bytes in one pool, an offset and length
    // for each id (NONE for an id with no token), and a hash table of id + 1.
    u8* _pool;
    u32 _poolLen;
    u32 _poolCap;
    u32* _voff;
    u32* _vlen;
    u32 _vcap;        // ids _voff can hold
    u32 _vmax;        // largest id + 1
    u32 _vcount;      // tokens in the vocabulary
    u32* _vslot;
    u32 _vmask;

    // Merges: (left << 32 | right) -> ((rank + 1) << 32 | merged id).
    u64* _mkey;
    u64* _mval;
    u32 _mmask;
    u32 _mcount;

    // Added tokens: content (and normalised content) in their own pool.
    u32 _acount;
    u32 _acap;
    u32* _aid;
    u32* _aoff;
    u32* _alen;
    u32* _anoff;
    u32* _anlen;
    u8* _aflags;
    u8* _apool;
    u32 _apoolLen;
    u32 _apoolCap;
    u32* _aidSlot;    // id -> index + 1
    u32 _aidMask;
    u32* _afirst;     // per first byte: the start of its candidates in _alist
    u32* _alist;      // indices, by first byte, longest first
    u32* _anfirst;    // the same for the normalised contents
    u32* _anlist;
    u32 _amatch;      // the length of the last match _findAdded found

    // Components.
    bool _nfc;
    u32 _steps;
    u8 _stepKind[8];
    u8 _stepBehavior[8];
    bool _stepInvert[8];
    u8 _stepPattern[8];
    u8* _literal[8];
    u32 _literalLen[8];
    bool _byteLevel;
    bool _prefixSpace;
    bool _decByteLevel;

    // The BPE options.
    i64 _unk;
    bool _fuseUnk;
    bool _byteFallback;
    bool _ignoreMerges;
    u8* _prefix;
    u32 _prefixLen;
    u8* _suffix;
    u32 _suffixLen;
    u32 _byteSym[256];
    u32 _fallback[256];

    // From tokenizer_config.json.
    i64 _bos;
    i64 _eos;
    i64 _pad;
    i64 _unkCfg;
    bool _encodeSpecial;

    // Working buffers.
    i32* _out;
    u32 _outLen;
    u32 _outCap;
    u8* _nbuf;        // a normalised segment
    u32 _nbufCap;
    u32* _dcp;        // code points while normalising
    u32 _dcpCap;
    u32* _ccp;        // a piece's code points, classes and byte offsets
    u8* _ccl;
    u8* _csub;        // a letter's general category, as _tok_lsub gives it
    u32* _cof;
    u32 _cCap;
    u32* _rng;        // a stack of byte ranges, one frame per step
    u32 _rngTop;
    u32 _rngCap;
    u8* _pbuf;        // a piece with a space put before it
    u32 _pbufCap;
    u8* _wbuf;        // a word in the byte-level alphabet
    u32 _wbufCap;
    u8* _tbuf;        // a symbol with prefix or suffix
    u32 _tbufCap;
    u8* _lbuf;        // the left token of a merge while loading
    u32 _lbufCap;
    u32* _sym;        // BPE symbols and their links
    u32* _nxt;
    u32* _prv;
    u32* _rank;
    u32* _nid;
    u64* _heap;
    u32 _symCount;
    u32 _symCap;

    // The cache: a key's length (0 when the slot is empty), its bytes, its
    // ids.
    u8* _ckeyLen;
    u8* _ckey;
    u8* _cidCount;
    u32* _cids;

    void init(void)
        {
        _tok_unicode_init();
        _label = String.withCString("");
        _poolCap = 1 << 16;
        _pool = new u8[_poolCap];
        _vcap = 1024;
        _voff = new u32[_vcap];
        _vlen = new u32[_vcap];
        for (u32 i = 0; i < _vcap; i++)
            _voff[i] = _TOK_NONE;
        _vmask = 1023;
        _vslot = new u32[1024];
        _mmask = 1023;
        _mkey = new u64[1024];
        _mval = new u64[1024];
        _acap = 16;
        _aid = new u32[16];
        _aoff = new u32[16];
        _alen = new u32[16];
        _anoff = new u32[16];
        _anlen = new u32[16];
        _aflags = new u8[16];
        _apoolCap = 1024;
        _apool = new u8[1024];
        _aidMask = 0;
        _aidSlot = (u32*)0;
        _afirst = new u32[257];
        _alist = new u32[1];
        _anfirst = new u32[257];
        _anlist = new u32[1];
        _unk = -1;
        _bos = -1;
        _eos = -1;
        _pad = -1;
        _unkCfg = -1;
        _prefix = new u8[1];
        _suffix = new u8[1];
        for (u32 k = 0; k < 8; k++)
            _literal[k] = (u8*)0;
        _outCap = 256;
        _out = new i32[256];
        _nbufCap = 256;
        _nbuf = new u8[256];
        _dcpCap = 64;
        _dcp = new u32[64];
        _cCap = 256;
        _ccp = new u32[256];
        _ccl = new u8[256];
        _csub = new u8[256];
        _cof = new u32[257];
        _rngCap = 512;
        _rng = new u32[512];
        _pbufCap = 256;
        _pbuf = new u8[256];
        _wbufCap = 256;
        _wbuf = new u8[256];
        _tbufCap = 64;
        _tbuf = new u8[64];
        _lbufCap = 64;
        _lbuf = new u8[64];
        _symCap = 0;
        _sym = (u32*)0;
        _nxt = (u32*)0;
        _prv = (u32*)0;
        _rank = (u32*)0;
        _nid = (u32*)0;
        _heap = (u64*)0;
        _growSymbols(256);
        _ckeyLen = new u8[_TOK_CACHE_SLOTS];
        _ckey = new u8[_TOK_CACHE_SLOTS * _TOK_CACHE_KEY];
        _cidCount = new u8[_TOK_CACHE_SLOTS];
        _cids = new u32[_TOK_CACHE_SLOTS * _TOK_CACHE_KEY];
        }

    void dealloc(void)
        {
        _tok_free((pointer)_pool);
        _tok_free((pointer)_voff);
        _tok_free((pointer)_vlen);
        _tok_free((pointer)_vslot);
        _tok_free((pointer)_mkey);
        _tok_free((pointer)_mval);
        _tok_free((pointer)_aid);
        _tok_free((pointer)_aoff);
        _tok_free((pointer)_alen);
        _tok_free((pointer)_anoff);
        _tok_free((pointer)_anlen);
        _tok_free((pointer)_aflags);
        _tok_free((pointer)_apool);
        _tok_free((pointer)_aidSlot);
        _tok_free((pointer)_afirst);
        _tok_free((pointer)_alist);
        _tok_free((pointer)_anfirst);
        _tok_free((pointer)_anlist);
        _tok_free((pointer)_prefix);
        _tok_free((pointer)_suffix);
        for (u32 k = 0; k < 8; k++)
            _tok_free((pointer)_literal[k]);
        _tok_free((pointer)_out);
        _tok_free((pointer)_nbuf);
        _tok_free((pointer)_dcp);
        _tok_free((pointer)_ccp);
        _tok_free((pointer)_ccl);
        _tok_free((pointer)_csub);
        _tok_free((pointer)_cof);
        _tok_free((pointer)_rng);
        _tok_free((pointer)_pbuf);
        _tok_free((pointer)_wbuf);
        _tok_free((pointer)_tbuf);
        _tok_free((pointer)_lbuf);
        _tok_free((pointer)_sym);
        _tok_free((pointer)_nxt);
        _tok_free((pointer)_prv);
        _tok_free((pointer)_rank);
        _tok_free((pointer)_nid);
        _tok_free((pointer)_heap);
        _tok_free((pointer)_ckeyLen);
        _tok_free((pointer)_ckey);
        _tok_free((pointer)_cidCount);
        _tok_free((pointer)_cids);
        }

    // ── Loading ─────────────────────────────────────────────────────────────

    static Tokenizer* load(u8* path) throws
        {
        String* p = String.withCString(path);
        return Tokenizer.load(p);
        }

    // The tokenizer.json at path, with the special tokens of the
    // tokenizer_config.json beside it when there is one.
    static Tokenizer* load(String* path) throws
        {
        _TokFile* f = _TokFile.readAll(path);
        if (f == (_TokFile*)0)
            {
            String* m = String.withCString("tokenizer: ");
            m.append(path);
            m.appendCString(": cannot be read");
            throw new TokenizerError(m);
            }
        Tokenizer* t = new Tokenizer();
        t._label = path;
        t._parse(f.bytes, f.size);
        String* dir = path.deletingLastPathComponent();
        String* cfg = dir.isEmpty() ? String.withCString("tokenizer_config.json")
                                    : dir.appendingPathComponent(String.withCString("tokenizer_config.json"));
        _TokFile* c = _TokFile.readAll(cfg);
        if (c != (_TokFile*)0)
            t._parseConfig(c.bytes, c.size, cfg);
        return t;
        }

    // A tokenizer from the text of a tokenizer.json.
    static Tokenizer* withJSON(String* json) throws
        {
        Tokenizer* t = new Tokenizer();
        t._label = String.withCString("tokenizer.json text");
        t._parse(json.cString(), (u64)json.byteLength());
        return t;
        }

    // The same, with the text of a tokenizer_config.json for the special
    // token ids.
    static Tokenizer* withJSON(String* json, String* config) throws
        {
        Tokenizer* t = Tokenizer.withJSON(json);
        t._parseConfig(config.cString(), (u64)config.byteLength(), String.withCString("tokenizer_config.json text"));
        return t;
        }

    void _fail(String* what) throws
        {
        String* s = String.withCString("tokenizer: ");
        s.append(_label);
        s.appendCString(": ");
        s.append(what);
        throw new TokenizerError(s);
        }

    void _failC(u8* what) throws
        {
        _fail(String.withCString(what));
        }

    void _parse(u8* bytes, u64 n) throws
        {
        _TokJson* j = new _TokJson();
        j.p = bytes;
        j.n = n;
        j.label = _label;
        j.fields();
        if (j.peekc() != 0)
            j.fail("text after the top-level object");
        u64 addedAt = j.pos[27];
        u64 normAt = j.pos[28];
        u64 preAt = j.pos[29];
        u64 postAt = j.pos[30];
        u64 decAt = j.pos[31];
        u64 modelAt = j.pos[32];
        if (modelAt == $FFFFFFFFFFFFFFFF)
            _failC("there is no model");
        _parseModel(j, modelAt);
        if (addedAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = addedAt;
            if (!j.null())
                _parseAdded(j);
            }
        if (normAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = normAt;
            if (!j.null())
                _parseNormalizer(j, 0);
            }
        if (preAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = preAt;
            if (!j.null())
                _parsePre(j, 0);
            }
        for (u32 k = 0; k < _steps; k++)
            if (_stepKind[k] == _TOK_BYTELEVEL && k + 1 != _steps)
                _failC("the pre-tokenizer's ByteLevel is not its last step");
        if (postAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = postAt;
            if (!j.null())
                _parsePost(j, 0);
            }
        if (decAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = decAt;
            if (!j.null())
                _parseDecoder(j, 0);
            }
        _finishAdded();
        _finishModel();
        }

    // The type of the component object at j.at (fields() already read), as
    // a String for messages.
    String* _typeOf(_TokJson* j) throws
        {
        if (!j.has(0))
            return String.withCString("(no type)");
        j.at = j.pos[0];
        j.str();
        return j.strValue();
        }

    void _unsupported(u8* what, String* type) throws
        {
        String* s = String.withCString(what);
        s.appendCString(" '");
        s.append(type);
        s.appendCString("' is not supported");
        _fail(s);
        }

    void _parseNormalizer(_TokJson* j, u32 depth) throws
        {
        j.fields();
        String* type = _typeOf(j);
        if (type.equals(String.withCString("NFC")))
            {
            _nfc = true;
            return;
            }
        if (type.equals(String.withCString("Sequence")) && j.has(16) && depth < 8)
            {
            j.at = j.pos[16];
            j.expect('[', "the normalizers of a Sequence were expected");
            if (j.take(']'))
                return;
            while (true)
                {
                if (!j.null())
                    _parseNormalizer(j, depth + 1);
                if (j.take(','))
                    continue;
                j.expect(']', "',' or ']' was expected");
                return;
                }
            }
        _unsupported("the normalizer", type);
        }

    void _parsePre(_TokJson* j, u32 depth) throws
        {
        u64 start = j.at;
        j.fields();
        u64 after = j.at;
        String* type = _typeOf(j);
        if (type.equals(String.withCString("Sequence")) && j.has(17) && depth < 8)
            {
            j.at = j.pos[17];
            j.expect('[', "the pre-tokenizers of a Sequence were expected");
            if (!j.take(']'))
                {
                while (true)
                    {
                    _parsePre(j, depth + 1);
                    if (j.take(','))
                        continue;
                    j.expect(']', "',' or ']' was expected");
                    break;
                    }
                }
            j.at = after;
            return;
            }
        if (_steps == 8)
            _failC("the pre-tokenizer has more than 8 steps");
        u32 k = _steps;
        if (type.equals(String.withCString("ByteLevel")))
            {
            _stepKind[k] = _TOK_BYTELEVEL;
            u64 aps = j.pos[13];
            u64 rex = j.pos[15];
            if (aps != $FFFFFFFFFFFFFFFF)
                {
                j.at = aps;
                _prefixSpace = j.boolean("add_prefix_space is not true or false");
                }
            else
                _prefixSpace = true;
            bool useRegex = true;
            if (rex != $FFFFFFFFFFFFFFFF)
                {
                j.at = rex;
                useRegex = j.boolean("use_regex is not true or false");
                }
            _stepPattern[k] = useRegex ? _TOK_PATTERN_GPT2 : _TOK_PATTERN_LITERAL;
            _byteLevel = true;
            _steps = _steps + 1;
            j.at = after;
            return;
            }
        if (type.equals(String.withCString("Split")))
            {
            _stepKind[k] = _TOK_SPLIT;
            u64 pat = j.pos[10];
            u64 beh = j.pos[11];
            u64 inv = j.pos[12];
            if (pat == $FFFFFFFFFFFFFFFF || beh == $FFFFFFFFFFFFFFFF)
                _failC("a Split pre-tokenizer needs a pattern and a behavior");
            j.at = beh;
            j.str();
            if (j.strIs("Removed"))
                _stepBehavior[k] = _TOK_REMOVED;
            else if (j.strIs("Isolated"))
                _stepBehavior[k] = _TOK_ISOLATED;
            else if (j.strIs("MergedWithPrevious"))
                _stepBehavior[k] = _TOK_MERGED_PREV;
            else if (j.strIs("MergedWithNext"))
                _stepBehavior[k] = _TOK_MERGED_NEXT;
            else if (j.strIs("Contiguous"))
                _stepBehavior[k] = _TOK_CONTIGUOUS;
            else
                _unsupported("the Split behavior", j.strValue());
            _stepInvert[k] = false;
            if (inv != $FFFFFFFFFFFFFFFF)
                {
                j.at = inv;
                _stepInvert[k] = j.boolean("invert is not true or false");
                }
            j.at = pat;
            j.fields();
            if (j.has(34))
                {
                j.at = j.pos[34];
                j.str();
                if (j.blen == 0)
                    _failC("a Split pattern is an empty string");
                _stepPattern[k] = _TOK_PATTERN_LITERAL;
                u8* lit = new u8[j.blen];
                for (u32 i = 0; i < j.blen; i++)
                    lit[i] = j.buf[i];
                _literal[k] = lit;
                _literalLen[k] = j.blen;
                }
            else if (j.has(33))
                {
                j.at = j.pos[33];
                j.str();
                if (j.strIs(_tok_qwen_pattern()))
                    _stepPattern[k] = _TOK_PATTERN_QWEN;
                else if (j.strIs(_tok_o200k_pattern()))
                    _stepPattern[k] = _TOK_PATTERN_O200K;
                else
                    {
                    String* s = String.withCString("the Split pattern ");
                    s.append(j.strValue());
                    s.appendCString(" is not one Tokenizer follows");
                    _fail(s);
                    }
                }
            else
                _failC("a Split pattern is neither Regex nor String");
            _steps = _steps + 1;
            j.at = after;
            return;
            }
        j.at = start;
        _unsupported("the pre-tokenizer", type);
        }

    void _parsePost(_TokJson* j, u32 depth) throws
        {
        j.fields();
        u64 after = j.at;
        String* type = _typeOf(j);
        if (type.equals(String.withCString("ByteLevel")))
            {
            j.at = after;
            return;
            }
        if (type.equals(String.withCString("TemplateProcessing")))
            {
            // Only a template that adds no ids: single is the one
            // sequence A (and no special tokens). A pair template is
            // never used, and type_id is not used either.
            if (j.has(40))
                {
                j.at = j.pos[40];
                j.expect('{', "the special tokens of a TemplateProcessing were expected");
                if (!j.take('}'))
                    _failC("a TemplateProcessing post-processor with special tokens is not supported");
                }
            if (!j.has(38))
                _failC("a TemplateProcessing post-processor without a single template is not supported");
            j.at = j.pos[38];
            j.expect('[', "the single template of a TemplateProcessing was expected");
            j.fields();
            if (!j.has(41) || !j.take(']'))
                _failC("a TemplateProcessing post-processor whose single template is not one Sequence is not supported");
            j.at = j.pos[41];
            j.fields();
            if (!j.has(20))
                _failC("a TemplateProcessing Sequence without an id is not supported");
            j.at = j.pos[20];
            j.str();
            if (!j.strIs("A"))
                _failC("a TemplateProcessing post-processor with a sequence other than A is not supported");
            j.at = after;
            return;
            }
        if (type.equals(String.withCString("Sequence")) && j.has(19) && depth < 8)
            {
            j.at = j.pos[19];
            j.expect('[', "the processors of a Sequence were expected");
            if (!j.take(']'))
                {
                while (true)
                    {
                    _parsePost(j, depth + 1);
                    if (j.take(','))
                        continue;
                    j.expect(']', "',' or ']' was expected");
                    break;
                    }
                }
            j.at = after;
            return;
            }
        _unsupported("the post-processor", type);
        }

    void _parseDecoder(_TokJson* j, u32 depth) throws
        {
        j.fields();
        u64 after = j.at;
        String* type = _typeOf(j);
        if (type.equals(String.withCString("ByteLevel")))
            {
            _decByteLevel = true;
            j.at = after;
            return;
            }
        _unsupported("the decoder", type);
        }

    // ── The vocabulary ──────────────────────────────────────────────────────

    void _growIds(u32 need)
        {
        u32 c = _vcap;
        while (c < need)
            c = c * 2;
        u32* o = new u32[c];
        u32* l = new u32[c];
        for (u32 i = 0; i < _vcap; i++)
            {
            o[i] = _voff[i];
            l[i] = _vlen[i];
            }
        for (u32 i = _vcap; i < c; i++)
            o[i] = _TOK_NONE;
        _tok_free((pointer)_voff);
        _tok_free((pointer)_vlen);
        _voff = o;
        _vlen = l;
        _vcap = c;
        }

    void _rehashVocab(u32 slots)
        {
        _tok_free((pointer)_vslot);
        _vslot = new u32[slots];
        _vmask = slots - 1;
        for (u32 id = 0; id < _vmax; id++)
            {
            if (_voff[id] == _TOK_NONE)
                continue;
            u32 i = _tok_hash_bytes(_pool + _voff[id], _vlen[id]) & _vmask;
            while (_vslot[i] != 0)
                i = (i + 1) & _vmask;
            _vslot[i] = id + 1;
            }
        }

    // The id of the token s[0..n) in the model's vocabulary, or NONE.
    u32 _vocabId(u8* s, u32 n)
        {
        u32 i = _tok_hash_bytes(s, n) & _vmask;
        u32* slots = _vslot;
        while (true)
            {
            u32 e = slots[i];
            if (e == 0)
                return _TOK_NONE;
            u32 id = e - 1;
            if (_vlen[id] == n && _tok_same_bytes(_pool + _voff[id], s, n))
                return id;
            i = (i + 1) & _vmask;
            }
        return _TOK_NONE;
        }

    void _addVocab(u8* s, u32 n, u32 id)
        {
        if (_poolLen + n > _poolCap)
            {
            u32 c = _poolCap;
            while (c < _poolLen + n)
                c = c * 2;
            u8* g = new u8[c];
            for (u32 i = 0; i < _poolLen; i++)
                g[i] = _pool[i];
            _tok_free((pointer)_pool);
            _pool = g;
            _poolCap = c;
            }
        // A key given twice keeps its last id, as a JSON map does.
        u32 old = _vocabId(s, n);
        if (old != _TOK_NONE)
            {
            _voff[old] = _TOK_NONE;
            _vcount = _vcount - 1;
            _rehashVocab(_vmask + 1);
            }
        if (id >= _vcap)
            _growIds(id + 1);
        if (_voff[id] == _TOK_NONE)
            _vcount = _vcount + 1;
        for (u32 i = 0; i < n; i++)
            _pool[_poolLen + i] = s[i];
        bool reused = _voff[id] != _TOK_NONE;
        _voff[id] = _poolLen;
        _vlen[id] = n;
        _poolLen = _poolLen + n;
        if (id + 1 > _vmax)
            _vmax = id + 1;
        if (reused || (_vcount + 1) * 2 > _vmask + 1)
            {
            u32 slots = _vmask + 1;
            while ((_vcount + 1) * 2 > slots)
                slots = slots * 2;
            _rehashVocab(slots);
            return;
            }
        u32 i = _tok_hash_bytes(s, n) & _vmask;
        while (_vslot[i] != 0)
            i = (i + 1) & _vmask;
        _vslot[i] = id + 1;
        }

    void _parseModel(_TokJson* j, u64 at) throws
        {
        j.at = at;
        j.fields();
        String* type = j.has(0) ? _typeOf(j) : String.withCString("BPE");
        if (!type.equals(String.withCString("BPE")))
            _unsupported("the model", type);
        u64 vocabAt = j.pos[1];
        u64 mergesAt = j.pos[2];
        u64 unkAt = j.pos[3];
        u64 prefixAt = j.pos[4];
        u64 suffixAt = j.pos[5];
        u64 fuseAt = j.pos[6];
        u64 fallbackAt = j.pos[7];
        u64 ignoreAt = j.pos[8];
        u64 dropoutAt = j.pos[9];
        if (dropoutAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = dropoutAt;
            if (!j.null())
                _failC("BPE dropout is not supported (it makes encoding random)");
            }
        if (fuseAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = fuseAt;
            _fuseUnk = j.boolean("fuse_unk is not true or false");
            }
        if (fallbackAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = fallbackAt;
            _byteFallback = j.boolean("byte_fallback is not true or false");
            }
        if (ignoreAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = ignoreAt;
            _ignoreMerges = j.boolean("ignore_merges is not true or false");
            }
        if (prefixAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = prefixAt;
            if (!j.null())
                {
                j.str();
                _tok_free((pointer)_prefix);
                _prefix = new u8[j.blen + 1];
                for (u32 i = 0; i < j.blen; i++)
                    _prefix[i] = j.buf[i];
                _prefixLen = j.blen;
                }
            }
        if (suffixAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = suffixAt;
            if (!j.null())
                {
                j.str();
                _tok_free((pointer)_suffix);
                _suffix = new u8[j.blen + 1];
                for (u32 i = 0; i < j.blen; i++)
                    _suffix[i] = j.buf[i];
                _suffixLen = j.blen;
                }
            }
        if (vocabAt == $FFFFFFFFFFFFFFFF)
            _failC("the model has no vocab");
        j.at = vocabAt;
        j.expect('{', "the vocab was expected to be an object");
        if (!j.take('}'))
            {
            while (true)
                {
                j.str();
                j.expect(':', "':' was expected after a key");
                u32 id = j.id("a token's id is not a whole number below 4294967295");
                _addVocab(j.buf, j.blen, id);
                if (j.take(','))
                    continue;
                j.expect('}', "',' or '}' was expected");
                break;
                }
            }
        if (unkAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = unkAt;
            if (!j.null())
                {
                j.str();
                u32 u = _vocabId(j.buf, j.blen);
                if (u == _TOK_NONE)
                    {
                    String* s = String.withCString("the unk_token '");
                    s.append(j.strValue());
                    s.appendCString("' is not in the vocabulary");
                    _fail(s);
                    }
                _unk = (i64)u;
                }
            }
        if (mergesAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = mergesAt;
            if (!j.null())
                _parseMerges(j);
            }
        }

    void _growTemp(u32 need)
        {
        if (need <= _tbufCap)
            return;
        u32 c = _tbufCap;
        while (c < need)
            c = c * 2;
        _tok_free((pointer)_tbuf);
        _tbuf = new u8[c];
        _tbufCap = c;
        }

    void _mergeMissing(u32 rank, u8* s, u32 n) throws
        {
        String* m = String.withCString("merge ");
        m.append(String.withU32(rank));
        m.appendCString(": '");
        m.append(String.withBytes(s, n));
        m.appendCString("' is not in the vocabulary");
        _fail(m);
        }

    void _addMerge(u32 rank, u8* a, u32 an, u8* b, u32 bn) throws
        {
        u32 ia = _vocabId(a, an);
        if (ia == _TOK_NONE)
            _mergeMissing(rank, a, an);
        u32 ib = _vocabId(b, bn);
        if (ib == _TOK_NONE)
            _mergeMissing(rank, b, bn);
        // The merged token: a, then b without the subword prefix.
        u32 cut = _prefixLen <= bn ? _prefixLen : bn;
        _growTemp(an + bn);
        for (u32 i = 0; i < an; i++)
            _tbuf[i] = a[i];
        for (u32 i = cut; i < bn; i++)
            _tbuf[an + i - cut] = b[i];
        u32 mn = an + bn - cut;
        u32 im = _vocabId(_tbuf, mn);
        if (im == _TOK_NONE)
            _mergeMissing(rank, _tbuf, mn);
        if ((_mcount + 1) * 2 > _mmask + 1)
            _rehashMerges((_mmask + 1) * 2);
        u64 key = ((u64)ia << 32) | (u64)ib;
        u64 val = (((u64)rank + 1) << 32) | (u64)im;
        u32 i = _tok_mix64(key) & _mmask;
        while (_mval[i] != 0)
            {
            if (_mkey[i] == key)
                {
                // A pair given twice keeps its last rank.
                _mval[i] = val;
                return;
                }
            i = (i + 1) & _mmask;
            }
        _mkey[i] = key;
        _mval[i] = val;
        _mcount = _mcount + 1;
        }

    void _rehashMerges(u32 slots)
        {
        u64* ok = _mkey;
        u64* ov = _mval;
        u32 old = _mmask + 1;
        _mkey = new u64[slots];
        _mval = new u64[slots];
        _mmask = slots - 1;
        for (u32 k = 0; k < old; k++)
            {
            if (ov[k] == 0)
                continue;
            u32 i = _tok_mix64(ok[k]) & _mmask;
            while (_mval[i] != 0)
                i = (i + 1) & _mmask;
            _mkey[i] = ok[k];
            _mval[i] = ov[k];
            }
        _tok_free((pointer)ok);
        _tok_free((pointer)ov);
        }

    void _parseMerges(_TokJson* j) throws
        {
        j.expect('[', "the merges were expected to be an array");
        if (j.take(']'))
            return;
        u32 rank = 0;
        while (true)
            {
            if (j.peekc() == '[')
                {
                j.at = j.at + 1;
                j.str();
                // A buffer of the object's, so a throw below leaks nothing.
                if (j.blen > _lbufCap)
                    {
                    _tok_free((pointer)_lbuf);
                    _lbufCap = j.blen;
                    _lbuf = new u8[_lbufCap];
                    }
                for (u32 i = 0; i < j.blen; i++)
                    _lbuf[i] = j.buf[i];
                u32 ln = j.blen;
                j.expect(',', "a merge was expected to be a pair of strings");
                j.str();
                j.expect(']', "a merge was expected to be a pair of strings");
                _addMerge(rank, _lbuf, ln, j.buf, j.blen);
                }
            else
                {
                j.str();
                u32 sp = 0;
                while (sp < j.blen && j.buf[sp] != ' ')
                    sp = sp + 1;
                if (sp == j.blen)
                    {
                    String* m = String.withCString("merge ");
                    m.append(String.withU32(rank));
                    m.appendCString(" has no space between its two tokens");
                    _fail(m);
                    }
                _addMerge(rank, j.buf, sp, j.buf + sp + 1, j.blen - sp - 1);
                }
            rank = rank + 1;
            if (j.take(','))
                continue;
            j.expect(']', "',' or ']' was expected");
            break;
            }
        }

    // ── Added tokens ────────────────────────────────────────────────────────

    // The index of the added token with these bytes, or NONE.
    u32 _addedByContent(u8* s, u32 n)
        {
        for (u32 k = 0; k < _acount; k++)
            if (_alen[k] == n && _tok_same_bytes(_apool + _aoff[k], s, n))
                return k;
        return _TOK_NONE;
        }

    u32 _apoolPut(u8* s, u32 n)
        {
        if (_apoolLen + n > _apoolCap)
            {
            u32 c = _apoolCap;
            while (c < _apoolLen + n)
                c = c * 2;
            u8* g = new u8[c];
            for (u32 i = 0; i < _apoolLen; i++)
                g[i] = _apool[i];
            _tok_free((pointer)_apool);
            _apool = g;
            _apoolCap = c;
            }
        u32 at = _apoolLen;
        for (u32 i = 0; i < n; i++)
            _apool[at + i] = s[i];
        _apoolLen = _apoolLen + n;
        return at;
        }

    void _growAdded(void)
        {
        u32 c = _acap * 2;
        u32* a = new u32[c];
        u32* o = new u32[c];
        u32* l = new u32[c];
        u32* no = new u32[c];
        u32* nl = new u32[c];
        u8* f = new u8[c];
        for (u32 i = 0; i < _acount; i++)
            {
            a[i] = _aid[i];
            o[i] = _aoff[i];
            l[i] = _alen[i];
            no[i] = _anoff[i];
            nl[i] = _anlen[i];
            f[i] = _aflags[i];
            }
        _tok_free((pointer)_aid);
        _tok_free((pointer)_aoff);
        _tok_free((pointer)_alen);
        _tok_free((pointer)_anoff);
        _tok_free((pointer)_anlen);
        _tok_free((pointer)_aflags);
        _aid = a;
        _aoff = o;
        _alen = l;
        _anoff = no;
        _anlen = nl;
        _aflags = f;
        _acap = c;
        }

    void _parseAdded(_TokJson* j) throws
        {
        j.expect('[', "added_tokens was expected to be an array");
        if (j.take(']'))
            return;
        while (true)
            {
            j.fields();
            u64 after = j.at;
            if (!j.has(21))
                _failC("an added token has no content");
            u8 flags = 0;
            bool special = false;
            if (j.has(26))
                {
                j.at = j.pos[26];
                special = j.boolean("special is not true or false");
                }
            if (special)
                flags = flags | _TOK_SPECIAL;
            bool normalized = !special;
            if (j.has(25))
                {
                j.at = j.pos[25];
                normalized = j.boolean("normalized is not true or false");
                }
            if (normalized)
                flags = flags | _TOK_NORMALIZED;
            if (j.has(23))
                {
                j.at = j.pos[23];
                if (j.boolean("lstrip is not true or false"))
                    flags = flags | _TOK_LSTRIP;
                }
            if (j.has(24))
                {
                j.at = j.pos[24];
                if (j.boolean("rstrip is not true or false"))
                    flags = flags | _TOK_RSTRIP;
                }
            if (j.has(22))
                {
                j.at = j.pos[22];
                if (j.boolean("single_word is not true or false"))
                    flags = flags | _TOK_SINGLE;
                }
            j.at = j.pos[21];
            j.str();
            if (j.blen == 0)
                _failC("an added token's content is empty");
            // The id the tokenizers package gives it: the vocabulary's, an
            // earlier added token's, or the next after both.
            u32 vid = _vocabId(j.buf, j.blen);
            u32 prior = _addedByContent(j.buf, j.blen);
            if (prior != _TOK_NONE)
                {
                // Added again: the later flags replace the earlier.
                _aflags[prior] = flags;
                j.at = after;
                if (j.take(','))
                    continue;
                j.expect(']', "',' or ']' was expected");
                return;
                }
            u32 id = vid;
            if (id == _TOK_NONE)
                {
                u32 next = _vcount;
                bool any = false;
                u32 maxId = 0;
                for (u32 k = 0; k < _acount; k++)
                    {
                    if (!any || _aid[k] > maxId)
                        maxId = _aid[k];
                    any = true;
                    }
                if (any && (maxId >= _vcount || _vcount == 0))
                    next = maxId + 1;
                id = next;
                }
            if (_acount == _acap)
                _growAdded();
            u32 k = _acount;
            _aid[k] = id;
            _aoff[k] = _apoolPut(j.buf, j.blen);
            _alen[k] = j.blen;
            _aflags[k] = flags;
            _acount = _acount + 1;
            j.at = after;
            if (j.take(','))
                continue;
            j.expect(']', "',' or ']' was expected");
            return;
            }
        }

    // A bucket index for each first byte: list[first[b] .. first[b + 1]) are
    // the tokens starting with b, longest first.
    void _bucket(bool normalized)
        {
        u32* first = new u32[257];
        u32 total = 0;
        for (u32 k = 0; k < _acount; k++)
            {
            bool n = (_aflags[k] & _TOK_NORMALIZED) != 0;
            if (n == normalized)
                {
                u32 len = normalized ? _anlen[k] : _alen[k];
                if (len > 0)
                    {
                    u8 b = normalized ? _apool[_anoff[k]] : _apool[_aoff[k]];
                    first[(u32)b + 1] = first[(u32)b + 1] + 1;
                    total = total + 1;
                    }
                }
            }
        for (u32 b = 0; b < 256; b++)
            first[b + 1] = first[b + 1] + first[b];
        u32* list = new u32[total + 1];
        u32* fill = new u32[256];
        for (u32 b = 0; b < 256; b++)
            fill[b] = first[b];
        for (u32 k = 0; k < _acount; k++)
            {
            bool n = (_aflags[k] & _TOK_NORMALIZED) != 0;
            if (n != normalized)
                continue;
            u32 len = normalized ? _anlen[k] : _alen[k];
            if (len == 0)
                continue;
            u8 b = normalized ? _apool[_anoff[k]] : _apool[_aoff[k]];
            // Insert keeping the bucket longest first (stable).
            u32 at = fill[b];
            while (at > first[b])
                {
                u32 prev = list[at - 1];
                u32 plen = normalized ? _anlen[prev] : _alen[prev];
                if (plen >= len)
                    break;
                list[at] = prev;
                at = at - 1;
                }
            list[at] = k;
            fill[b] = fill[b] + 1;
            }
        delete fill;
        if (normalized)
            {
            _tok_free((pointer)_anfirst);
            _tok_free((pointer)_anlist);
            _anfirst = first;
            _anlist = list;
            }
        else
            {
            _tok_free((pointer)_afirst);
            _tok_free((pointer)_alist);
            _afirst = first;
            _alist = list;
            }
        }

    void _finishAdded(void)
        {
        // Each normalised token is searched for in its normalised form.
        for (u32 k = 0; k < _acount; k++)
            {
            _anoff[k] = _aoff[k];
            _anlen[k] = _alen[k];
            if ((_aflags[k] & _TOK_NORMALIZED) != 0 && _nfc)
                {
                u8* tmp = new u8[_alen[k]];
                for (u32 i = 0; i < _alen[k]; i++)
                    tmp[i] = _apool[_aoff[k] + i];
                u32 m = _normalize(tmp, _alen[k]);
                if (m != _TOK_NONE)
                    {
                    _anoff[k] = _apoolPut(_nbuf, m);
                    _anlen[k] = m;
                    }
                delete tmp;
                }
            }
        _bucket(false);
        _bucket(true);
        u32 slots = 16;
        while (slots < _acount * 2)
            slots = slots * 2;
        _tok_free((pointer)_aidSlot);
        _aidSlot = new u32[slots];
        _aidMask = slots - 1;
        for (u32 k = 0; k < _acount; k++)
            {
            u32 i = _tok_mix32(_aid[k]) & _aidMask;
            while (_aidSlot[i] != 0)
                {
                // The same id twice: the first token keeps it.
                if (_aid[_aidSlot[i] - 1] == _aid[k])
                    break;
                i = (i + 1) & _aidMask;
                }
            if (_aidSlot[i] == 0)
                _aidSlot[i] = k + 1;
            }
        }

    // The added token with this id, or NONE.
    u32 _addedById(u32 id)
        {
        if (_acount == 0)
            return _TOK_NONE;
        u32 i = _tok_mix32(id) & _aidMask;
        while (_aidSlot[i] != 0)
            {
            u32 k = _aidSlot[i] - 1;
            if (_aid[k] == id)
                return k;
            i = (i + 1) & _aidMask;
            }
        return _TOK_NONE;
        }

    void _finishModel(void)
        {
        // The ids of single bytes in the byte-level alphabet, and of the
        // <0xXX> tokens byte_fallback uses.
        u8 tmp[8];
        for (u32 b = 0; b < 256; b++)
            {
            u32 k = _tok_put_utf8(&tmp[0], (u32)_tok_b2u[b]);
            _byteSym[b] = _vocabId(&tmp[0], k);
            u8* hex = "0123456789ABCDEF";
            tmp[0] = '<';
            tmp[1] = '0';
            tmp[2] = 'x';
            tmp[3] = hex[b >> 4];
            tmp[4] = hex[b & 15];
            tmp[5] = '>';
            _fallback[b] = _vocabId(&tmp[0], 6);
            }
        }

    // ── tokenizer_config.json ───────────────────────────────────────────────

    // The id named by the value at j.at: a string, an object with "content",
    // or null.
    i64 _configToken(_TokJson* j) throws
        {
        if (j.null())
            return -1;
        if (j.peekc() == '{')
            {
            j.fields();
            if (!j.has(21))
                return -1;
            j.at = j.pos[21];
            if (j.null())
                return -1;
            }
        j.str();
        return tokenToId(j.strValue());
        }

    void _parseConfig(u8* bytes, u64 n, String* label) throws
        {
        _TokJson* j = new _TokJson();
        j.p = bytes;
        j.n = n;
        j.label = label;
        j.fields();
        u64 bosAt = j.pos[35];
        u64 eosAt = j.pos[36];
        u64 padAt = j.pos[37];
        u64 unkAt = j.pos[3];
        if (bosAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = bosAt;
            _bos = _configToken(j);
            }
        if (eosAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = eosAt;
            _eos = _configToken(j);
            }
        if (padAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = padAt;
            _pad = _configToken(j);
            }
        if (unkAt != $FFFFFFFFFFFFFFFF)
            {
            j.at = unkAt;
            _unkCfg = _configToken(j);
            }
        }

    // ── Queries ─────────────────────────────────────────────────────────────

    // The id of a token, written as the vocabulary writes it ("Ġthe"), or
    // an added token's content; -1 when there is none.
    i64 tokenToId(String* token)
        {
        u8* s = token.cString();
        u32 n = token.byteLength();
        u32 k = _addedByContent(s, n);
        if (k != _TOK_NONE)
            return (i64)_aid[k];
        u32 id = _vocabId(s, n);
        if (id == _TOK_NONE)
            return -1;
        return (i64)id;
        }

    // The token with this id, as the vocabulary writes it, or null.
    String* idToToken(i64 id)
        {
        if (id < 0 || id >= (i64)$FFFFFFFF)
            return (String*)0;
        u32 k = _addedById((u32)id);
        if (k != _TOK_NONE)
            return String.withBytes(_apool + _aoff[k], _alen[k]);
        if ((u32)id >= _vmax || _voff[(u32)id] == _TOK_NONE)
            return (String*)0;
        return String.withBytes(_pool + _voff[(u32)id], _vlen[(u32)id]);
        }

    // One more than the largest id of the vocabulary and the added tokens.
    u32 vocabSize(void)
        {
        u32 n = _vmax;
        for (u32 k = 0; k < _acount; k++)
            if (_aid[k] + 1 > n)
                n = _aid[k] + 1;
        return n;
        }

    // The number of merges.
    u32 mergeCount(void)
        {
        return _mcount;
        }

    // The number of added tokens.
    u32 addedTokenCount(void)
        {
        return _acount;
        }

    // Whether the id is a special added token's.
    bool isSpecial(i64 id)
        {
        if (id < 0 || id >= (i64)$FFFFFFFF)
            return false;
        u32 k = _addedById((u32)id);
        return k != _TOK_NONE && (_aflags[k] & _TOK_SPECIAL) != 0;
        }

    // The ids tokenizer_config.json names, or -1.
    i64 bosId(void)
        {
        return _bos;
        }

    i64 eosId(void)
        {
        return _eos;
        }

    i64 padId(void)
        {
        return _pad;
        }

    // The config's unk_token, else the model's, else -1.
    i64 unkId(void)
        {
        if (_unkCfg >= 0)
            return _unkCfg;
        return _unk;
        }

    // Whether special added tokens are read as text by encode.
    bool encodeSpecialTokens(void)
        {
        return _encodeSpecial;
        }

    void setEncodeSpecialTokens(bool on)
        {
        _encodeSpecial = on;
        }

    // ── Normalisation (NFC) ─────────────────────────────────────────────────

    void _growNormal(u32 need)
        {
        if (need <= _nbufCap)
            return;
        u32 c = _nbufCap;
        while (c < need)
            c = c * 2;
        _tok_free((pointer)_nbuf);
        _nbuf = new u8[c];
        _nbufCap = c;
        }

    void _pushCp(u32 cp, u32* count)
        {
        if (*count == _dcpCap)
            {
            u32* g = new u32[_dcpCap * 2];
            for (u32 i = 0; i < _dcpCap; i++)
                g[i] = _dcp[i];
            _tok_free((pointer)_dcp);
            _dcp = g;
            _dcpCap = _dcpCap * 2;
            }
        _dcp[*count] = cp;
        *count = *count + 1;
        }

    // cp's full canonical decomposition, appended to _dcp.
    void _decompose(u32 cp, u32* count)
        {
        if (cp >= _TOK_SBASE && cp < _TOK_SBASE + _TOK_SCOUNT)
            {
            u32 si = cp - _TOK_SBASE;
            _pushCp(_TOK_LBASE + si / _TOK_NCOUNT, count);
            _pushCp(_TOK_VBASE + (si % _TOK_NCOUNT) / _TOK_TCOUNT, count);
            if (si % _TOK_TCOUNT != 0)
                _pushCp(_TOK_TBASE + si % _TOK_TCOUNT, count);
            return;
            }
        u32 d = _tok_decomposition(cp);
        if (d == _TOK_NONE)
            {
            _pushCp(cp, count);
            return;
            }
        _decompose(_tok_dfirst[d], count);
        if (_tok_dsecond[d] != 0)
            _decompose(_tok_dsecond[d], count);
        }

    // NFC of s[0..n) into _nbuf, returning its length, or NONE when the
    // text is already in NFC (every character passes the quick check).
    u32 _normalize(u8* s, u32 n)
        {
        u32 i = 0;
        bool stable = true;
        while (i < n && stable)
            {
            if (s[i] < $80)
                {
                i = i + 1;
                continue;
                }
            u32 len = 1;
            u32 cp = _tok_utf8(s, n, i, &len);
            if (_tok_lookup(_tok_qc, cp) != 0)
                stable = false;
            i = i + len;
            }
        if (stable)
            return _TOK_NONE;
        // Decompose.
        u32 count = 0;
        i = 0;
        while (i < n)
            {
            u32 len = 1;
            u32 cp = _tok_utf8(s, n, i, &len);
            _decompose(cp, &count);
            i = i + len;
            }
        // Put each run of non-starters in canonical order (stable).
        for (u32 k = 1; k < count; k++)
            {
            u32 c = _dcp[k];
            u8 cc = _tok_lookup(_tok_ccc, c);
            if (cc == 0)
                continue;
            u32 m = k;
            while (m > 0)
                {
                u8 pc = _tok_lookup(_tok_ccc, _dcp[m - 1]);
                if (pc <= cc)
                    break;
                _dcp[m] = _dcp[m - 1];
                m = m - 1;
                }
            _dcp[m] = c;
            }
        // Compose.
        u32 outN = 0;
        u32 starter = _TOK_NONE;
        i32 last = -1;   // the class of the last character after the starter, -1 for none
        for (u32 k = 0; k < count; k++)
            {
            u32 c = _dcp[k];
            u8 cc = _tok_lookup(_tok_ccc, c);
            if (starter != _TOK_NONE && (last < 0 || last < (i32)cc))
                {
                u32 comp = _tok_compose(_dcp[starter], c);
                if (comp != _TOK_NONE)
                    {
                    _dcp[starter] = comp;
                    continue;
                    }
                }
            if (cc == 0)
                {
                starter = outN;
                last = -1;
                }
            else
                last = (i32)cc;
            _dcp[outN] = c;
            outN = outN + 1;
            }
        _growNormal(outN * 4);
        u32 m = 0;
        for (u32 k = 0; k < outN; k++)
            m = m + _tok_put_utf8(_nbuf + m, _dcp[k]);
        return m;
        }

    // The NFC form of a text, when the tokenizer has an NFC normaliser;
    // otherwise a copy of the text.
    String* normalize(String* text)
        {
        u8* s = text.cString();
        u32 n = text.byteLength();
        if (!_nfc)
            return String.withBytes(s, n);
        u32 m = _normalize(s, n);
        if (m == _TOK_NONE)
            return String.withBytes(s, n);
        return String.withBytes(_nbuf, m);
        }

    // ── Pre-tokenization ────────────────────────────────────────────────────

    void _growChars(u32 need)
        {
        if (need <= _cCap)
            return;
        u32 c = _cCap;
        while (c < need)
            c = c * 2;
        _tok_free((pointer)_ccp);
        _tok_free((pointer)_ccl);
        _tok_free((pointer)_csub);
        _tok_free((pointer)_cof);
        _ccp = new u32[c];
        _ccl = new u8[c];
        _csub = new u8[c];
        _cof = new u32[c + 1];
        _cCap = c;
        }

    void _pushRange(u32 a, u32 b)
        {
        if (_rngTop + 2 > _rngCap)
            {
            u32* g = new u32[_rngCap * 2];
            for (u32 i = 0; i < _rngTop; i++)
                g[i] = _rng[i];
            _tok_free((pointer)_rng);
            _rng = g;
            _rngCap = _rngCap * 2;
            }
        _rng[_rngTop] = a;
        _rng[_rngTop + 1] = b;
        _rngTop = _rngTop + 2;
        }

    bool _isLM(u32 i)
        {
        u8 c = _ccl[i];
        return c == _TOK_L || c == _TOK_M;
        }

    bool _isOther(u32 i)
        {
        return _ccl[i] == _TOK_O;
        }

    // Whether character i matches a letter of a contraction, case folded
    // as the expression's (?i: ) does.
    bool _fold(u32 i, u8 letter)
        {
        u32 c = _ccp[i];
        if (c == (u32)letter || c == (u32)letter - 32)
            return true;
        return letter == 's' && c == $17F;
        }

    // The end of the run of letters and marks from character i.
    u32 _runLM(u32 i, u32 n)
        {
        while (i < n && _isLM(i))
            i = i + 1;
        return i;
        }

    // The end (in characters) of the match of the Qwen expression at
    // character i of n. Every character starts a match, so the matches
    // cover the text.
    //
    //   (?i:'s|'t|'re|'ve|'m|'ll|'d)   a contraction, either case (ſ for s)
    //   [^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+   letters and marks, after at most
    //                                   one character that is not a line
    //                                   break, letter or number
    //   \p{N}                           one number
    //    ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*   other characters, after at most one
    //                                   space, then any line breaks
    //   \s*[\r\n]+                      white space to its last line break
    //   \s+(?!\S)                       white space but its last character,
    //                                   unless it ends the text
    //   \s+                             white space
    //
    // The alternatives are tried in order, as a backtracking engine does;
    // the comments say what each matches once backtracking is done.
    u32 _qwenMatch(u32 i, u32 n)
        {
        u32 c = _ccp[i];
        if (c == '\'' && i + 1 < n)
            {
            if (_fold(i + 1, 's') || _fold(i + 1, 't') || _fold(i + 1, 'm') || _fold(i + 1, 'd'))
                return i + 2;
            if (i + 2 < n)
                {
                if ((_fold(i + 1, 'r') && _fold(i + 2, 'e')) || (_fold(i + 1, 'v') && _fold(i + 2, 'e'))
                    || (_fold(i + 1, 'l') && _fold(i + 2, 'l')))
                    return i + 3;
                }
            }
        if (_isLM(i))
            return _runLM(i + 1, n);
        u8 cl = _ccl[i];
        if (c != 13 && c != 10 && cl != _TOK_N && i + 1 < n && _isLM(i + 1))
            return _runLM(i + 2, n);
        if (cl == _TOK_N)
            return i + 1;
        u32 j = i;
        if (c == ' ' && i + 1 < n && _isOther(i + 1))
            j = i + 1;
        if (_isOther(j))
            {
            while (j < n && _isOther(j))
                j = j + 1;
            while (j < n && (_ccp[j] == 13 || _ccp[j] == 10))
                j = j + 1;
            return j;
            }
        // White space.
        j = i;
        u32 lastBreak = _TOK_NONE;
        while (j < n && _ccl[j] == _TOK_WS)
            {
            if (_ccp[j] == 13 || _ccp[j] == 10)
                lastBreak = j;
            j = j + 1;
            }
        if (lastBreak != _TOK_NONE)
            return lastBreak + 1;
        if (j == n || j - 1 == i)
            return j;
        return j - 1;
        }

    // Whether character i is in [\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}] (an upper
    // letter, or a letter that has no case, or a mark).
    bool _isOUp(u32 i)
        {
        if (_ccl[i] == _TOK_M)
            return true;
        if (_ccl[i] != _TOK_L)
            return false;
        u8 s = _csub[i];
        return s == _TOK_SUB_LU || s == _TOK_SUB_LT || s == _TOK_SUB_LM || s == _TOK_SUB_LO;
        }

    // Whether character i is in [\p{Ll}\p{Lm}\p{Lo}\p{M}] (a lower letter,
    // or a letter that has no case, or a mark).
    bool _isOLow(u32 i)
        {
        if (_ccl[i] == _TOK_M)
            return true;
        if (_ccl[i] != _TOK_L)
            return false;
        u8 s = _csub[i];
        return s == _TOK_SUB_LL || s == _TOK_SUB_LM || s == _TOK_SUB_LO;
        }

    // Whether character i is in [^\r\n\p{L}\p{N}].
    bool _isOX(u32 i)
        {
        u32 c = _ccp[i];
        return c != 13 && c != 10 && _ccl[i] != _TOK_L && _ccl[i] != _TOK_N;
        }

    // Whether character i is in [^\s\p{L}\p{N}]: other characters, marks
    // among them.
    bool _isONot(u32 i)
        {
        u8 c = _ccl[i];
        return c != _TOK_WS && c != _TOK_L && c != _TOK_N;
        }

    // The length in characters of the contraction at character i
    // ((?i:'s|'t|'re|'ve|'m|'ll|'d), either case, ſ for s), or 0.
    u32 _oContraction(u32 i, u32 n)
        {
        if (_ccp[i] != '\'' || i + 1 >= n)
            return 0;
        if (_fold(i + 1, 's') || _fold(i + 1, 't') || _fold(i + 1, 'm') || _fold(i + 1, 'd'))
            return 2;
        if (i + 2 < n)
            {
            if ((_fold(i + 1, 'r') && _fold(i + 2, 'e')) || (_fold(i + 1, 'v') && _fold(i + 2, 'e'))
                || (_fold(i + 1, 'l') && _fold(i + 2, 'l')))
                return 3;
            }
        return 0;
        }

    // The end (in characters) of V+ from the position after a U* run that
    // stopped at k, having started at `start`: the V run starting at the
    // last V character of [start, k), or _TOK_NONE when there is none.
    u32 _oLowRun(u32 start, u32 k, u32 n)
        {
        if (k == start)
            return _TOK_NONE;
        u32 p = k - 1;
        while (p > start && !_isOLow(p))
            p = p - 1;
        if (!_isOLow(p))
            return _TOK_NONE;
        u32 e = p + 1;
        while (e < n && _isOLow(e))
            e = e + 1;
        return e;
        }

    // The end of the first alternative of the o200k expression from
    // `start`, its optional leading character already taken:
    //
    //   [\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+
    //   (?i:'s|'t|'re|'ve|'m|'ll|'d)?
    //
    // U* and V+ are greedy; when V+ has nothing after U*, U* gives back
    // characters one at a time until one is a V (the last one that is).
    u32 _oWord1(u32 start, u32 n)
        {
        u32 k = start;
        while (k < n && _isOUp(k))
            k = k + 1;
        u32 e = _TOK_NONE;
        if (k < n && _isOLow(k))
            {
            e = k + 1;
            while (e < n && _isOLow(e))
                e = e + 1;
            }
        else
            e = _oLowRun(start, k, n);
        if (e == _TOK_NONE)
            return e;
        return e + _oContraction(e, n);
        }

    // The end of the second alternative from `start`, its optional leading
    // character already taken:
    //
    //   [\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*
    //   (?i:'s|'t|'re|'ve|'m|'ll|'d)?
    u32 _oWord2(u32 start, u32 n)
        {
        if (start >= n || !_isOUp(start))
            return _TOK_NONE;
        u32 e = start + 1;
        while (e < n && _isOUp(e))
            e = e + 1;
        while (e < n && _isOLow(e))
            e = e + 1;
        return e + _oContraction(e, n);
        }

    // The end of the match of the o200k expression at character i of n.
    // Every character starts a match, so the matches cover the text.
    //
    //   X? U* V+ C?            letters and marks after at most one character
    //                          that is not a line break, letter or number;
    //                          U = Lu, Lt, Lm, Lo, M; V = Ll, Lm, Lo, M;
    //                          C = the contraction (?i:'s|'t|...)
    //   X? U+ V* C?            the same, with a run of U before the V run
    //   \p{N}{1,3}             one to three numbers
    //    ?[^\s\p{L}\p{N}]+[\r\n/]*   other characters after at most one
    //                          space, then any line breaks and slashes
    //   \s*[\r\n]+             white space to its last line break
    //   \s+(?!\S)              white space but its last character, unless it
    //                          ends the text
    //   \s+                    white space
    //
    // The alternatives are tried in order, as a backtracking engine does:
    // the first whole, with and without its leading character, then the
    // second.
    u32 _o200kMatch(u32 i, u32 n)
        {
        bool x = _isOX(i);
        u32 e = _TOK_NONE;
        if (x)
            e = _oWord1(i + 1, n);
        if (e == _TOK_NONE)
            e = _oWord1(i, n);
        if (e == _TOK_NONE && x)
            e = _oWord2(i + 1, n);
        if (e == _TOK_NONE)
            e = _oWord2(i, n);
        if (e != _TOK_NONE)
            return e;
        if (_ccl[i] == _TOK_N)
            {
            u32 j = i + 1;
            while (j < n && j - i < 3 && _ccl[j] == _TOK_N)
                j = j + 1;
            return j;
            }
        u32 j = i;
        if (_ccp[i] == ' ' && i + 1 < n && _isONot(i + 1))
            j = i + 1;
        if (_isONot(j))
            {
            while (j < n && _isONot(j))
                j = j + 1;
            while (j < n && (_ccp[j] == 13 || _ccp[j] == 10 || _ccp[j] == '/'))
                j = j + 1;
            return j;
            }
        // White space.
        j = i;
        u32 lastBreak = _TOK_NONE;
        while (j < n && _ccl[j] == _TOK_WS)
            {
            if (_ccp[j] == 13 || _ccp[j] == 10)
                lastBreak = j;
            j = j + 1;
            }
        if (lastBreak != _TOK_NONE)
            return lastBreak + 1;
        if (j == n || j - 1 == i)
            return j;
        return j - 1;
        }

    // The class of character i as the GPT-2 expression's classes see it:
    // 0 white space, 1 letter (\p{L}), 2 number (\p{N}), 3 other (marks
    // too: they are neither white space, letter nor number).
    u8 _gpt2Cls(u32 i)
        {
        u8 c = _ccl[i];
        if (c == _TOK_WS)
            return 0;
        if (c == _TOK_L)
            return 1;
        if (c == _TOK_N)
            return 2;
        return 3;
        }

    // The end (in characters) of the match of the GPT-2 expression at
    // character i of n. Every character starts a match, so the matches
    // cover the text.
    //
    //   's|'t|'re|'ve|'m|'ll|'d   a contraction, lower case only
    //    ?\p{L}+                   letters, after at most one space
    //    ?\p{N}+                   numbers, after at most one space
    //    ?[^\s\p{L}\p{N}]+         other characters, after at most one
    //                             space
    //   \s+(?!\S)                 white space but its last character,
    //                             unless it ends the text
    //   \s+                       white space
    //
    // Only an ASCII space joins the run after it. The alternatives are
    // tried in order, as a backtracking engine does.
    u32 _gpt2Match(u32 i, u32 n)
        {
        u32 c = _ccp[i];
        if (c == '\'' && i + 1 < n)
            {
            u32 d = _ccp[i + 1];
            if (d == 's' || d == 't' || d == 'm' || d == 'd')
                return i + 2;
            if (i + 2 < n)
                {
                u32 e = _ccp[i + 2];
                if ((d == 'r' && e == 'e') || (d == 'v' && e == 'e') || (d == 'l' && e == 'l'))
                    return i + 3;
                }
            }
        u8 cl = _gpt2Cls(i);
        if (cl != 0)
            {
            u32 j = i + 1;
            while (j < n && _gpt2Cls(j) == cl)
                j = j + 1;
            return j;
            }
        if (c == ' ' && i + 1 < n)
            {
            u8 next = _gpt2Cls(i + 1);
            if (next != 0)
                {
                u32 j = i + 2;
                while (j < n && _gpt2Cls(j) == next)
                    j = j + 1;
                return j;
                }
            }
        // White space: all of it, or all but its last character when
        // something follows.
        u32 j = i + 1;
        while (j < n && _gpt2Cls(j) == 0)
            j = j + 1;
        if (j == n)
            return j;
        if (j - 1 > i)
            return j - 1;
        return j;
        }

    // Decodes s[0..n) into _ccp, _ccl and _cof, and pushes the GPT-2
    // expression's pieces onto the range stack; returns the base.
    u32 _gpt2Split(u8* s, u32 n)
        {
        u32 base = _rngTop;
        if (n == 0)
            return base;
        _growChars(n);
        u32 nc = 0;
        u32 i = 0;
        while (i < n)
            {
            u32 len = 1;
            u32 cp = _tok_utf8(s, n, i, &len);
            _ccp[nc] = cp;
            _ccl[nc] = _tok_cls(cp);
            _cof[nc] = i;
            nc = nc + 1;
            i = i + len;
            }
        _cof[nc] = n;
        u32 c = 0;
        while (c < nc)
            {
            u32 e = _gpt2Match(c, nc);
            _pushRange(_cof[c], _cof[e]);
            c = e;
            }
        return base;
        }

    // s[0..n) with a space before it when the ByteLevel step adds one,
    // with the new length in *m; points into _pbuf when it adds one.
    u8* _withLeadSpace(u8* s, u32 n, u32* m)
        {
        if (!(_prefixSpace && (n == 0 || s[0] != ' ')))
            {
            *m = n;
            return s;
            }
        if (n + 1 > _pbufCap)
            {
            u32 c = _pbufCap;
            while (c < n + 1)
                c = c * 2;
            _tok_free((pointer)_pbuf);
            _pbuf = new u8[c];
            _pbufCap = c;
            }
        _pbuf[0] = ' ';
        for (u32 i = 0; i < n; i++)
            _pbuf[i + 1] = s[i];
        *m = n + 1;
        return _pbuf;
        }

    // Pushes the pieces Split step k makes of s[0..n): the matches and the
    // text between them, arranged by the step's behaviour.
    void _split(u32 k, u8* s, u32 n)
        {
        u32 base = _rngTop;
        if (n == 0)
            return;
        // The matches, as byte ranges on the range stack.
        if (_stepPattern[k] == _TOK_PATTERN_QWEN || _stepPattern[k] == _TOK_PATTERN_O200K)
            {
            bool o200k = _stepPattern[k] == _TOK_PATTERN_O200K;
            _growChars(n);
            u32 nc = 0;
            u32 i = 0;
            while (i < n)
                {
                u32 len = 1;
                u32 cp = _tok_utf8(s, n, i, &len);
                _ccp[nc] = cp;
                _ccl[nc] = _tok_cls(cp);
                if (o200k)
                    _csub[nc] = _tok_lsub(cp);
                _cof[nc] = i;
                nc = nc + 1;
                i = i + len;
                }
            _cof[nc] = n;
            u32 c = 0;
            while (c < nc)
                {
                u32 e = o200k ? _o200kMatch(c, nc) : _qwenMatch(c, nc);
                _pushRange(_cof[c], _cof[e]);
                c = e;
                }
            }
        else
            {
            u8* lit = _literal[k];
            u32 ln = _literalLen[k];
            u32 i = 0;
            while (i + ln <= n)
                {
                if (_tok_same_bytes(s + i, lit, ln))
                    {
                    _pushRange(i, i + ln);
                    i = i + ln;
                    }
                else
                    i = i + 1;
                }
            }
        // The matches and the gaps between them, above the matches, each
        // (start, end) with bit 31 of start set for a match (after invert).
        u32 matches = (_rngTop - base) / 2;
        u32 out = _rngTop;
        u32 prev = 0;
        bool inv = _stepInvert[k];
        for (u32 m = 0; m < matches; m++)
            {
            u32 a = _rng[base + 2 * m];
            u32 b = _rng[base + 2 * m + 1];
            if (prev != a)
                _pushRange(prev | (inv ? $80000000 : 0), a);
            _pushRange(a | (inv ? 0 : $80000000), b);
            prev = b;
            }
        if (prev != n)
            _pushRange(prev | (inv ? $80000000 : 0), n);
        // Arranged by the behaviour, written over the matches from `base`.
        u32 pieces = (_rngTop - out) / 2;
        u32 w = base;
        u8 beh = _stepBehavior[k];
        bool prevMatch = false;
        for (u32 q = 0; q < pieces; q++)
            {
            u32 a0 = _rng[out + 2 * q];
            u32 b = _rng[out + 2 * q + 1];
            bool isMatch = (a0 & $80000000) != 0;
            u32 a = a0 & $7FFFFFFF;
            if (beh == _TOK_ISOLATED)
                {
                _rng[w] = a;
                _rng[w + 1] = b;
                w = w + 2;
                }
            else if (beh == _TOK_REMOVED)
                {
                if (!isMatch)
                    {
                    _rng[w] = a;
                    _rng[w + 1] = b;
                    w = w + 2;
                    }
                }
            else if (beh == _TOK_MERGED_PREV)
                {
                if (isMatch && !prevMatch && w > base)
                    _rng[w - 1] = b;
                else
                    {
                    _rng[w] = a;
                    _rng[w + 1] = b;
                    w = w + 2;
                    }
                }
            else if (beh == _TOK_CONTIGUOUS)
                {
                if (isMatch == prevMatch && w > base)
                    _rng[w - 1] = b;
                else
                    {
                    _rng[w] = a;
                    _rng[w + 1] = b;
                    w = w + 2;
                    }
                }
            else
                {
                // MergedWithNext: the same as MergedWithPrevious, from the
                // end; done below.
                _rng[w] = a0;
                _rng[w + 1] = b;
                w = w + 2;
                }
            prevMatch = isMatch;
            }
        if (beh == _TOK_MERGED_NEXT)
            {
            // Walk back to front, merging a match into the piece after it.
            u32 cnt = (w - base) / 2;
            u32 r = w;   // write position, moving down
            bool nextMatch = false;
            u32 q = cnt;
            while (q > 0)
                {
                q = q - 1;
                u32 a0 = _rng[base + 2 * q];
                u32 b = _rng[base + 2 * q + 1];
                bool isMatch = (a0 & $80000000) != 0;
                u32 a = a0 & $7FFFFFFF;
                if (isMatch && !nextMatch && r < w)
                    _rng[r] = a;
                else
                    {
                    r = r - 2;
                    _rng[r] = a;
                    _rng[r + 1] = b;
                    }
                nextMatch = isMatch;
                }
            // Move [r, w) down to base.
            u32 moved = w - r;
            for (u32 t = 0; t < moved; t++)
                _rng[base + t] = _rng[r + t];
            w = base + moved;
            }
        _rngTop = w;
        }

    // Pre-tokenizer step k and the ones after it, then the model, on
    // s[0..n).
    void _steps(u32 k, u8* s, u32 n)
        {
        if (k == _steps)
            {
            _model(s, n);
            return;
            }
        if (_stepKind[k] == _TOK_BYTELEVEL)
            {
            u32 m = 0;
            u8* p = _withLeadSpace(s, n, &m);
            if (_stepPattern[k] == _TOK_PATTERN_GPT2)
                {
                u32 base = _gpt2Split(p, m);
                u32 top = _rngTop;
                for (u32 r = base; r < top; r = r + 2)
                    {
                    u32 a = _rng[r];
                    u32 b = _rng[r + 1];
                    if (b > a)
                        _steps(k + 1, p + a, b - a);
                    }
                _rngTop = base;
                return;
                }
            _steps(k + 1, p, m);
            return;
            }
        u32 base = _rngTop;
        _split(k, s, n);
        u32 top = _rngTop;
        for (u32 r = base; r < top; r = r + 2)
            {
            u32 a = _rng[r];
            u32 b = _rng[r + 1];
            if (b > a)
                _steps(k + 1, s + a, b - a);
            }
        _rngTop = base;
        }

    // The pieces the pre-tokenizer makes of a text (after normalisation),
    // each written in the byte-level alphabet when the pre-tokenizer ends
    // with ByteLevel, as the tokenizers package's pre_tokenize_str shows
    // them. Added tokens are not looked for.
    Array* preTokenize(String* text)
        {
        Array* out = new Array();
        u8* s = text.cString();
        u32 n = text.byteLength();
        if (_nfc)
            {
            u32 m = _normalize(s, n);
            if (m != _TOK_NONE)
                {
                s = new u8[m];
                for (u32 i = 0; i < m; i++)
                    s[i] = _nbuf[i];
                n = m;
                _collect(out, 0, s, n);
                delete s;
                return out;
                }
            }
        _collect(out, 0, s, n);
        return out;
        }

    // Adds s[0..n) to out as a piece, byte mapped when the pre-tokenizer
    // ends with ByteLevel.
    void _collectBytes(Array* out, u8* s, u32 n)
        {
        String* p = new String();
        if (_byteLevel)
            {
            u8 tmp[4];
            for (u32 i = 0; i < n; i++)
                {
                u32 m = _tok_put_utf8(&tmp[0], (u32)_tok_b2u[s[i]]);
                p.appendBytes(&tmp[0], m);
                }
            }
        else
            p.appendBytes(s, n);
        if (p.byteLength() > 0)
            out.add(p);
        }

    void _collect(Array* out, u32 k, u8* s, u32 n)
        {
        if (k == _steps || _stepKind[k] == _TOK_BYTELEVEL)
            {
            u32 n0 = n;
            if (k < _steps)
                s = _withLeadSpace(s, n, &n0);
            if (k < _steps && _stepPattern[k] == _TOK_PATTERN_GPT2)
                {
                u32 base = _gpt2Split(s, n0);
                u32 top = _rngTop;
                for (u32 r = base; r < top; r = r + 2)
                    {
                    u32 a = _rng[r];
                    u32 b = _rng[r + 1];
                    if (b > a)
                        _collectBytes(out, s + a, b - a);
                    }
                _rngTop = base;
                return;
                }
            _collectBytes(out, s, n0);
            return;
            }
        u32 base = _rngTop;
        _split(k, s, n);
        u32 top = _rngTop;
        for (u32 r = base; r < top; r = r + 2)
            {
            u32 a = _rng[r];
            u32 b = _rng[r + 1];
            if (b > a)
                _collect(out, k + 1, s + a, b - a);
            }
        _rngTop = base;
        }

    // ── BPE ─────────────────────────────────────────────────────────────────

    void _growSymbols(u32 need)
        {
        if (need <= _symCap)
            return;
        u32 c = _symCap == 0 ? 256 : _symCap;
        while (c < need)
            c = c * 2;
        u32* s = new u32[c];
        for (u32 i = 0; i < _symCount; i++)
            s[i] = _sym[i];
        _tok_free((pointer)_sym);
        _tok_free((pointer)_nxt);
        _tok_free((pointer)_prv);
        _tok_free((pointer)_rank);
        _tok_free((pointer)_nid);
        _tok_free((pointer)_heap);
        _sym = s;
        _nxt = new u32[c];
        _prv = new u32[c];
        _rank = new u32[c];
        _nid = new u32[c];
        _heap = new u64[c * 3];
        _symCap = c;
        }

    void _pushSym(u32 id)
        {
        if (_symCount == _symCap)
            _growSymbols(_symCap + 1);
        _sym[_symCount] = id;
        _symCount = _symCount + 1;
        }

    void _emit(u32 id)
        {
        if (_outLen == _outCap)
            {
            i32* g = new i32[_outCap * 2];
            for (u32 i = 0; i < _outLen; i++)
                g[i] = _out[i];
            _tok_free((pointer)_out);
            _out = g;
            _outCap = _outCap * 2;
            }
        _out[_outLen] = (i32)id;
        _outLen = _outLen + 1;
        }

    // The rank and merged id of the pair (a, b): ((rank + 1) << 32 | id),
    // 0 when they do not merge.
    u64 _pair(u32 a, u32 b)
        {
        u64 key = ((u64)a << 32) | (u64)b;
        u32 i = _tok_mix64(key) & _mmask;
        while (true)
            {
            u64 v = _mval[i];
            if (v == 0)
                return 0;
            if (_mkey[i] == key)
                return v;
            i = (i + 1) & _mmask;
            }
        return 0;
        }

    // The word w[0..n) in the byte-level alphabet, into _wbuf; its length.
    u32 _byteLevelWord(u8* w, u32 n)
        {
        if (n * 2 > _wbufCap)
            {
            u32 c = _wbufCap;
            while (c < n * 2)
                c = c * 2;
            _tok_free((pointer)_wbuf);
            _wbuf = new u8[c];
            _wbufCap = c;
            }
        u32 m = 0;
        for (u32 i = 0; i < n; i++)
            m = m + _tok_put_utf8(_wbuf + m, (u32)_tok_b2u[w[i]]);
        return m;
        }

    // The first symbols of a word, as the tokenizers package makes them:
    // one per character, with the subword prefix on all but the first and
    // the suffix on the last; a character not in the vocabulary becomes its
    // <0xXX> bytes (byte_fallback), else the unknown token (fused when
    // fuse_unk), else nothing.
    void _initialSymbols(u8* w, u32 n)
        {
        u32 i = 0;
        bool hasUnk = false;
        while (i < n)
            {
            u32 len = 1;
            _tok_utf8(w, n, i, &len);
            bool firstC = i == 0;
            bool lastC = i + len == n;
            u32 tn = len + (firstC ? 0 : _prefixLen) + (lastC ? _suffixLen : 0);
            _growTemp(tn);
            u32 t = 0;
            if (!firstC)
                for (u32 q = 0; q < _prefixLen; q++)
                    {
                    _tbuf[t] = _prefix[q];
                    t = t + 1;
                    }
            for (u32 q = 0; q < len; q++)
                {
                _tbuf[t] = w[i + q];
                t = t + 1;
                }
            if (lastC)
                for (u32 q = 0; q < _suffixLen; q++)
                    {
                    _tbuf[t] = _suffix[q];
                    t = t + 1;
                    }
            u32 id = _vocabId(_tbuf, tn);
            if (id != _TOK_NONE)
                {
                if (hasUnk)
                    {
                    _pushSym((u32)_unk);
                    hasUnk = false;
                    }
                _pushSym(id);
                }
            else
                {
                bool done = false;
                if (_byteFallback)
                    {
                    bool all = true;
                    for (u32 q = 0; q < tn && all; q++)
                        all = _fallback[_tbuf[q]] != _TOK_NONE;
                    if (all)
                        {
                        for (u32 q = 0; q < tn; q++)
                            _pushSym(_fallback[_tbuf[q]]);
                        done = true;
                        }
                    }
                if (!done && _unk >= 0)
                    {
                    if (hasUnk && !_fuseUnk)
                        _pushSym((u32)_unk);
                    hasUnk = true;
                    }
                }
            i = i + len;
            }
        if (hasUnk)
            _pushSym((u32)_unk);
        }

    void _heapPush(u32* size, u64 e)
        {
        u32 i = *size;
        *size = i + 1;
        u64* h = _heap;
        while (i > 0)
            {
            u32 parent = (i - 1) >> 1;
            if (h[parent] <= e)
                break;
            h[i] = h[parent];
            i = parent;
            }
        h[i] = e;
        }

    u64 _heapPop(u32* size)
        {
        u64* h = _heap;
        u64 top = h[0];
        u32 n = *size - 1;
        *size = n;
        if (n == 0)
            return top;
        u64 e = h[n];
        u32 i = 0;
        while (true)
            {
            u32 l = 2 * i + 1;
            if (l >= n)
                break;
            u32 r = l + 1;
            u32 c = (r < n && h[r] < h[l]) ? r : l;
            if (h[c] >= e)
                break;
            h[i] = h[c];
            i = c;
            }
        h[i] = e;
        return top;
        }

    // Sets the pair rank at symbol i (with the symbol after it) and pushes
    // it when the pair merges.
    void _rankAt(u32 i, u32* hs)
        {
        u32 j = _nxt[i];
        if (j == _symCount)
            {
            _rank[i] = _TOK_NONE;
            return;
            }
        u64 v = _pair(_sym[i], _sym[j]);
        if (v == 0)
            {
            _rank[i] = _TOK_NONE;
            return;
            }
        u32 r = (u32)(v >> 32) - 1;
        _rank[i] = r;
        _nid[i] = (u32)v;
        _heapPush(hs, ((u64)r << 32) | (u64)i);
        }

    // Merges _sym[0.._symCount) by rank, lowest first and leftmost first
    // among equals, and emits the result.
    void _mergeAndEmit(void)
        {
        u32 m = _symCount;
        if (m >= 2)
            {
            // The heap (3 x _symCap) holds at most m - 1 entries and two
            // more per merge.
            for (u32 i = 0; i < m; i++)
                {
                _nxt[i] = i + 1;
                _prv[i] = i == 0 ? _TOK_NONE : i - 1;
                }
            u32 hs = 0;
            for (u32 i = 0; i < m; i++)
                _rankAt(i, &hs);
            while (hs > 0)
                {
                u64 e = _heapPop(&hs);
                u32 r = (u32)(e >> 32);
                u32 i = (u32)e;
                if (_rank[i] != r)
                    continue;
                u32 j = _nxt[i];
                _sym[i] = _nid[i];
                u32 after = _nxt[j];
                _nxt[i] = after;
                if (after != m)
                    _prv[after] = i;
                _rank[j] = _TOK_NONE;
                _rankAt(i, &hs);
                u32 p = _prv[i];
                if (p != _TOK_NONE)
                    _rankAt(p, &hs);
                }
            u32 i = 0;
            while (i != m)
                {
                _emit(_sym[i]);
                i = _nxt[i];
                }
            return;
            }
        if (m == 1)
            _emit(_sym[0]);
        }

    // BPE on one piece (raw bytes; mapped to the byte-level alphabet when
    // the pre-tokenizer has ByteLevel), with the cache.
    void _model(u8* w, u32 n)
        {
        if (n == 0)
            return;
        u32 slot = 0;
        if (n <= _TOK_CACHE_KEY)
            {
            slot = _tok_hash_bytes(w, n) & (_TOK_CACHE_SLOTS - 1);
            if ((u32)_ckeyLen[slot] == n && _tok_same_bytes(_ckey + slot * _TOK_CACHE_KEY, w, n))
                {
                u32 c = (u32)_cidCount[slot];
                u32* ids = _cids + slot * _TOK_CACHE_KEY;
                for (u32 i = 0; i < c; i++)
                    _emit(ids[i]);
                return;
                }
            }
        u32 start = _outLen;
        _symCount = 0;
        bool done = false;
        if (_ignoreMerges)
            {
            u8* word = w;
            u32 wn = n;
            if (_byteLevel)
                {
                wn = _byteLevelWord(w, n);
                word = _wbuf;
                }
            u32 id = _vocabId(word, wn);
            if (id != _TOK_NONE)
                {
                _emit(id);
                done = true;
                }
            }
        if (!done)
            {
            bool fast = _byteLevel && _prefixLen == 0 && _suffixLen == 0;
            if (fast)
                {
                _growSymbols(n);
                for (u32 i = 0; i < n && fast; i++)
                    {
                    u32 id = _byteSym[w[i]];
                    if (id == _TOK_NONE)
                        fast = false;
                    else
                        _sym[i] = id;
                    }
                if (fast)
                    _symCount = n;
                }
            if (!fast)
                {
                _symCount = 0;
                if (_byteLevel)
                    {
                    u32 wn = _byteLevelWord(w, n);
                    _initialSymbols(_wbuf, wn);
                    }
                else
                    _initialSymbols(w, n);
                }
            _mergeAndEmit();
            }
        if (n <= _TOK_CACHE_KEY && _outLen - start <= _TOK_CACHE_KEY)
            {
            u32 c = _outLen - start;
            _ckeyLen[slot] = (u8)n;
            u8* key = _ckey + slot * _TOK_CACHE_KEY;
            for (u32 i = 0; i < n; i++)
                key[i] = w[i];
            _cidCount[slot] = (u8)c;
            u32* ids = _cids + slot * _TOK_CACHE_KEY;
            for (u32 i = 0; i < c; i++)
                ids[i] = (u32)_out[start + i];
            }
        }

    // ── Encoding ────────────────────────────────────────────────────────────

    bool _isWordChar(u32 cp)
        {
        return (_tok_lookup(_tok_cat, cp) & _TOK_WORD) != 0;
        }

    // The code point that ends s[0..n), for single_word.
    u32 _lastCp(u8* s, u32 n)
        {
        u32 i = n - 1;
        while (i > 0 && _tok_cont(s[i]))
            i = i - 1;
        u32 len = 1;
        return _tok_utf8(s, n, i, &len);
        }

    // The added token (normalised or not) matching at s[i], the longest,
    // or NONE; its length in _amatch.
    u32 _findAdded(u8* s, u32 n, u32 i, bool normalized)
        {
        u32* first = normalized ? _anfirst : _afirst;
        u32* list = normalized ? _anlist : _alist;
        u32 b = (u32)s[i];
        u32 lo = first[b];
        u32 hi = first[b + 1];
        for (u32 q = lo; q < hi; q++)
            {
            u32 k = list[q];
            u32 len = normalized ? _anlen[k] : _alen[k];
            u8* t = _apool + (normalized ? _anoff[k] : _aoff[k]);
            if (i + len <= n && _tok_same_bytes(s + i, t, len))
                {
                _amatch = len;
                return k;
                }
            }
        return _TOK_NONE;
        }

    // Finds the added tokens in s[0..n) and encodes the text around them:
    // the first pass (raw text, tokens not normalised) normalises what is
    // left; the second (normalised text) pre-tokenizes it.
    void _splitAdded(u8* s, u32 n, bool normalized)
        {
        u32 count = 0;
        for (u32 k = 0; k < _acount; k++)
            if (((_aflags[k] & _TOK_NORMALIZED) != 0) == normalized)
                count = count + 1;
        if (count == 0)
            {
            _afterAdded(s, n, normalized);
            return;
            }
        u32 startOffset = 0;
        u32 i = 0;
        while (i < n)
            {
            u32 k = _findAdded(s, n, i, normalized);
            if (k == _TOK_NONE)
                {
                i = i + 1;
                continue;
                }
            u32 start = i;
            u32 stop = i + _amatch;
            i = stop;
            u8 f = _aflags[k];
            if (_encodeSpecial && (f & _TOK_SPECIAL) != 0)
                continue;
            if ((f & _TOK_SINGLE) != 0)
                {
                bool startSpace = start == 0 || !_isWordChar(_lastCp(s, start));
                bool stopSpace = stop == n;
                if (!stopSpace)
                    {
                    u32 len = 1;
                    stopSpace = !_isWordChar(_tok_utf8(s, n, stop, &len));
                    }
                if (!startSpace || !stopSpace)
                    continue;
                }
            if ((f & _TOK_LSTRIP) != 0)
                {
                u32 ns = start;
                while (ns > 0)
                    {
                    u32 q = ns - 1;
                    while (q > 0 && _tok_cont(s[q]))
                        q = q - 1;
                    u32 len = 1;
                    if (_tok_cls(_tok_utf8(s, n, q, &len)) != _TOK_WS)
                        break;
                    ns = q;
                    }
                start = ns > startOffset ? ns : startOffset;
                }
            if ((f & _TOK_RSTRIP) != 0)
                {
                while (stop < n)
                    {
                    u32 len = 1;
                    if (_tok_cls(_tok_utf8(s, n, stop, &len)) != _TOK_WS)
                        break;
                    stop = stop + len;
                    }
                }
            if (startOffset < start)
                _afterAdded(s + startOffset, start - startOffset, normalized);
            _emit(_aid[k]);
            startOffset = stop;
            }
        if (startOffset < n)
            _afterAdded(s + startOffset, n - startOffset, normalized);
        }

    void _afterAdded(u8* s, u32 n, bool normalized)
        {
        if (normalized)
            {
            _steps(0, s, n);
            return;
            }
        if (_nfc)
            {
            u32 m = _normalize(s, n);
            if (m != _TOK_NONE)
                {
                // _nbuf is reused by the next segment's normalisation only.
                u8* copy = new u8[m];
                for (u32 i = 0; i < m; i++)
                    copy[i] = _nbuf[i];
                _splitAdded(copy, m, true);
                delete copy;
                return;
                }
            }
        _splitAdded(s, n, true);
        }

    // The ids of a text, as the tokenizers package's encode gives them.
    tensor<i32, 1> encode(String* text)
        {
        return encode(text, true);
        }

    // The same; addSpecialTokens asks the post-processor to add its tokens,
    // and the post-processors Tokenizer reads add none.
    tensor<i32, 1> encode(String* text, bool addSpecialTokens)
        {
        _outLen = 0;
        _rngTop = 0;
        _splitAdded(text.cString(), text.byteLength(), false);
        tensor<i32, 1> t = new tensor<i32, 1>(_outLen);
        if (_outLen > 0)
            {
            i32* d = t.data();
            for (u32 i = 0; i < _outLen; i++)
                d[i] = _out[i];
            }
        return t;
        }

    // ── Decoding ────────────────────────────────────────────────────────────

    // The bytes of the token with this id, appended to `out` (when not
    // null) as the decoder gives them; false when no token has the id or it
    // is a special token being skipped.
    bool _tokenBytes(i64 id, bool skipSpecial, Data* out)
        {
        if (id < 0 || id >= (i64)$FFFFFFFF)
            return false;
        u8* s = (u8*)0;
        u32 n = 0;
        u32 k = _addedById((u32)id);
        if (k != _TOK_NONE)
            {
            if (skipSpecial && (_aflags[k] & _TOK_SPECIAL) != 0)
                return false;
            s = _apool + _aoff[k];
            n = _alen[k];
            }
        else
            {
            if ((u32)id >= _vmax || _voff[(u32)id] == _TOK_NONE)
                return false;
            s = _pool + _voff[(u32)id];
            n = _vlen[(u32)id];
            }
        if (out == (Data*)0)
            return true;
        if (!_decByteLevel)
            {
            out.appendBytes(s, n);
            return true;
            }
        // Every character in the byte-level alphabet: its bytes; else the
        // token's own UTF-8.
        bool all = true;
        u32 i = 0;
        while (i < n && all)
            {
            u32 len = 1;
            u32 cp = _tok_utf8(s, n, i, &len);
            all = cp < 324 && _tok_u2b[cp] >= 0;
            i = i + len;
            }
        if (!all)
            {
            out.appendBytes(s, n);
            return true;
            }
        i = 0;
        while (i < n)
            {
            u32 len = 1;
            u32 cp = _tok_utf8(s, n, i, &len);
            out.appendByte((u8)_tok_u2b[cp]);
            i = i + len;
            }
        return true;
        }

    // The text of the ids.
    String* decode(tensor<i32, 1> ids)
        {
        return decode(ids, false);
        }

    // The text of the ids, leaving out special tokens when skipSpecialTokens.
    String* decode(tensor<i32, 1> ids, bool skipSpecialTokens)
        {
        Data* bytes = Data.withCapacity(256);
        u64 count = ids.count;
        bool first = true;
        for (u64 q = 0; q < count; q++)
            {
            i64 id = (i64)ids[q];
            if (!_decByteLevel)
                {
                // No decoder: the tokens joined by spaces.
                if (!_tokenBytes(id, skipSpecialTokens, (Data*)0))
                    continue;
                if (!first)
                    bytes.appendByte(' ');
                first = false;
                }
            _tokenBytes(id, skipSpecialTokens, bytes);
            }
        return _lossy(bytes.bytes(), bytes.length());
        }

    // Bytes as UTF-8, each bad sequence read as U+FFFD.
    String* _lossy(u8* b, u32 n)
        {
        String* s = new String();
        s.reserve(n);
        u32 i = 0;
        u32 run = 0;
        while (i < n)
            {
            u32 len = 1;
            u32 bad = _tok_bad_utf8(b, n, i, &len);
            if (bad == 0)
                {
                i = i + len;
                continue;
                }
            if (i > run)
                s.appendBytes(b + run, i - run);
            s.appendByte($EF);
            s.appendByte($BF);
            s.appendByte($BD);
            i = i + bad;
            run = i;
            }
        if (n > run)
            s.appendBytes(b + run, n - run);
        return s;
        }
    }
