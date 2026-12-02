// TensorStorage.xc — the buffer behind tensor values.
//
// A `tensor<T, R>` value is a view: a reference to one TensorStorage, an
// element offset, and R shapes and R strides, all counted in elements. Every
// copy of the value refers to the same storage, so a write through one is seen
// through the others, and the storage goes when the last value referring to it
// goes. The compiler imports this file into any unit that uses a tensor type,
// and generates the value classes on top of it.
//
// The buffer is page-aligned (a `simd:` array), so a GPU on unified memory can
// use it in place, and zero-filled. Its size is ceil(count * bits / 8) bytes:
// f4 elements take a nibble each, element 0 in the low nibble.
//
// `residency` is for the par runtime: which devices hold a current copy of the
// buffer. Nothing sets it yet; it stays null.
//
// A block-scaled tensor's storage holds a second one, `scales`: its scale
// bytes, one per block. Releasing the first releases both. `sdata` is the
// scales' bytes as a plain pointer, so an element read takes no reference
// (which would keep a par block that reads elements off its threads).
//
// A storage may borrow its elements instead (borrow): `data` then points into
// memory something else owns, a mapped file for a loaded Tensor, and the
// storage holds a reference to that owner in place of the buffer.

#if ARCH_6502
// A tensor value (the storage, the offset, a shape and a stride for each
// dimension) is more than the 16 bytes xt6502 returns by value, and creating
// one returns it.
#error "tensors are not available on xt6502, whose functions return at most 16 bytes by value"
#endif

u64 _xt_tensor_live;

// A view the strides cannot express, a broadcast of the wrong shape and,
// under -fbounds-check, a slice out of range stop the program with a report
// on the error output and status 134, as a failed bounds check does.
#if ARCH_m68k || ARCH_wasm32
void _putc(u8 c);
#else
i32 write(i32 fd, u8* buf, i32 len);
#endif
void _xt_exit(i32 code);

void _xt_tensor_put(u8* s)
{
#if ARCH_m68k || ARCH_wasm32
    for (u32 i = 0; s[i] != 0; i++)
        _putc(s[i]);
#else
    u64 n = 0;
    while (s[n] != 0)
        n = n + 1;
    write(2, s, (i32)n);
#endif
}

void _xt_tensor_putNum(u64 v)
{
    u8 buf[24];
    u32 at = 23;
    buf[at] = 0;
    if (v == 0)
        {
        at = at - 1;
        buf[at] = '0';
        }
    while (v != 0)
        {
        at = at - 1;
        buf[at] = (u8)('0' + v % 10);
        v = v / 10;
        }
    _xt_tensor_put(&buf[at]);
}

void _xt_tensor_stop(void)
{
    _xt_tensor_put("  aborting\n");
    _xt_exit(134);
}

// broadcast(…): dimension `dim`, of size `from`, cannot become `to`.
void _xt_tensor_fail_broadcast(u64 dim, u64 from, u64 to)
{
    _xt_tensor_put("\n=== xcc: a tensor that cannot broadcast ===\n  dimension ");
    _xt_tensor_putNum(dim);
    _xt_tensor_put(" has size ");
    _xt_tensor_putNum(from);
    _xt_tensor_put(" and cannot broadcast to ");
    _xt_tensor_putNum(to);
    _xt_tensor_put(": only a dimension of size 1 repeats\n");
    _xt_tensor_stop();
}

// view(…) or reshape(…) (`what`) of `had` elements as `asked`.
void _xt_tensor_fail_count(u8* what, u64 had, u64 asked)
{
    _xt_tensor_put("\n=== xcc: a tensor reshaped to another size ===\n  ");
    _xt_tensor_put(what);
    _xt_tensor_put("() of ");
    _xt_tensor_putNum(had);
    _xt_tensor_put(had == 1 ? " element as " : " elements as ");
    _xt_tensor_putNum(asked);
    _xt_tensor_put("\n");
    _xt_tensor_stop();
}

void _xt_tensor_fail_view(void)
{
    _xt_tensor_put("\n=== xcc: a view the strides cannot express ===\n  view() of a tensor whose elements are not "
                   "contiguous where the new shape merges dimensions: reshape() copies them, or copy() the tensor first\n");
    _xt_tensor_stop();
}

// -fbounds-check's test of one dimension of a slice `lo..hi` (`lo...hi` when
// incl is 1): lo <= hi + incl <= shape. The compiler calls it before the
// slice is taken, with the slice's site.
void _xt_check_tensor_slice(u64 lo, u64 hi, u64 incl, u64 shape, u8* site)
{
    u64 end = hi + incl;
    if (lo <= end && end <= shape && end >= hi)
        return;
    _xt_tensor_put("\n=== xcc: out-of-bounds slice ===\n  at ");
    _xt_tensor_put(site);
    _xt_tensor_put("\n  slice ");
    _xt_tensor_putNum(lo);
    _xt_tensor_put(incl != 0 ? "..." : "..");
    _xt_tensor_putNum(hi);
    _xt_tensor_put(", but the dimension holds ");
    _xt_tensor_putNum(shape);
    _xt_tensor_put(shape == 1 ? " element\n" : " elements\n");
    _xt_tensor_stop();
}

// The strides that give the `nrank` shapes `ns` over the elements of a view
// with shapes `os` and strides `ot` (`orank` of each), into `nt`; false when
// no strides can (a reshape that merges dimensions which are not laid out
// one after the other). The element counts are equal. Dimensions are taken
// in chunks, each a run the old strides lay out contiguously, as PyTorch's
// view does.
bool _xt_tensor_strides(u64* os, u64* ot, u64 orank, u64* ns, u64* nt, u64 nrank)
{
    u64 n = 1;
    for (u64 k = 0; k < orank; k++)
        n = n * os[k];
    if (n == 0)
        {
        // No elements: the contiguous strides do.
        u64 c = 1;
        u64 j = nrank;
        while (j > 0)
            {
            j = j - 1;
            nt[j] = c;
            if (ns[j] > 1)
                c = c * ns[j];
            }
        return true;
        }
    i64 vd = (i64)nrank - 1;
    u64 base = ot[orank - 1];
    u64 tn = 1;
    u64 vn = 1;
    u64 td = orank;
    while (td > 0)
        {
        td = td - 1;
        tn = tn * os[td];
        // A chunk ends where the dimension before this one does not follow
        // it in memory.
        if (td == 0 || (os[td - 1] != 1 && ot[td - 1] != tn * base))
            {
            while (vd >= 0 && (vn < tn || ns[vd] == 1))
                {
                nt[vd] = vn * base;
                vn = vn * ns[vd];
                vd = vd - 1;
                }
            if (vn != tn)
                return false;
            if (td > 0)
                {
                base = ot[td - 1];
                tn = 1;
                vn = 1;
                }
            }
        }
    return vd == -1;
}

// Block-scaled (MX) storage, `tensor<mx<E, B>, R>`: the elements in the
// storage's own buffer, as for a tensor<E, R>, and one ue8m0 scale byte per
// block of B elements in a second storage it holds (`scales`). A scale byte s
// is 2^(s - 127); 255 is NaN, and every element of its block reads NaN. The
// element formats, by code: 0 f8 (E4M3), 1 f8:pack(e5m2), 2 f4 (E2M1), 3 i8
// (MXINT8: a two's complement integer times 2^-6). The compiler writes each
// mx tensor class on these routines.

// A float's bits and back.
u64 _xt_mx_bits(f64 d)
{
    return *(u64*)&d;
}

f64 _xt_mx_float(u64 u)
{
    return *(f64*)&u;
}

// 2^n, for n well inside f64's normal range.
f64 _xt_mx_pow2(i64 n)
{
    return _xt_mx_float((u64)(n + 1023) << 52);
}

// The largest power of two an element format holds: emax.
i64 _xt_mx_emax(u64 code)
{
    if (code == 0)
        return 8;
    if (code == 1)
        return 15;
    if (code == 2)
        return 2;
    return 0;
}

// x >= 0 rounded to the nearest integer, a tie to the even one.
u64 _xt_mx_rne(f64 x)
{
    u64 k = (u64)x;
    f64 r = x - (f64)k;
    if (r > 0.5 || (r == 0.5 && (k & 1) != 0))
        k = k + 1;
    return k;
}

// One element's pattern (an f4 in the low nibble of the byte).
u8 _xt_mx_load(u8* d, u64 bits, u64 i)
{
    if (bits == 4)
        {
        u8 b = d[i >> 1];
        if ((i & 1) != 0)
            return b >> 4;
        return b & 15;
        }
    return d[i];
}

void _xt_mx_store(u8* d, u64 bits, u64 i, u8 v)
{
    if (bits == 4)
        {
        u64 at = i >> 1;
        if ((i & 1) != 0)
            d[at] = (d[at] & 15) | (v << 4);
        else
            d[at] = (d[at] & 240) | (v & 15);
        return;
        }
    d[i] = v;
}

// The scale byte of a block of n values, by the OCP MX rule: the power of
// two 2^X with X = floor(log2(amax)) - emax, amax the largest finite
// magnitude, X kept to -127..127 (so an all-zero block, or one below the
// range, takes 2^-127). A NaN or an infinity in a block whose elements have
// neither (f4, i8) makes the scale NaN.
u8 _xt_mx_scale(f64* v, u64 n, u64 code)
{
    f64 amax = 0.0;
    bool special = false;
    for (u64 q = 0; q < n; q++)
        {
        f64 x = v[q];
        if (((_xt_mx_bits(x) >> 52) & 2047) == 2047)
            {
            special = true;
            continue;
            }
        if (x < 0.0)
            x = -x;
        if (x > amax)
            amax = x;
        }
    if (special && code >= 2)
        return 255;
    u64 e = (_xt_mx_bits(amax) >> 52) & 2047;
    if (e == 0)
        return 0;
    i64 x = (i64)e - 1023 - _xt_mx_emax(code);
    if (x < -127)
        x = -127;
    if (x > 127)
        x = 127;
    return (u8)(x + 127);
}

// v as an element of a block with scale byte s: v / 2^(s - 127), rounded to
// nearest even and saturating to the largest finite element. An infinity is
// an infinity in f8:pack(e5m2) and NaN in f8; a NaN is NaN in both. (A block
// of f4 or i8 holding either has the NaN scale, and its elements are 0.)
u8 _xt_mx_enc(f64 v, u8 s, u64 code)
{
    if (s == 255)
        return 0;
    u64 vb = _xt_mx_bits(v);
    bool neg = (vb >> 63) != 0;
    u8 sign = 0;
    if (neg)
        sign = code == 2 ? 8 : 128;
    if (((vb >> 52) & 2047) == 2047)
        {
        if (code == 1 && (vb & $FFFFFFFFFFFFF) == 0)
            return sign | 124;
        if (code <= 1)
            return sign | 127;
        return 0;
        }
    f64 a = v;
    if (neg)
        a = -a;
    a = a * _xt_mx_pow2(127 - (i64)s);
    if (code == 3)
        {
        f64 y = a * 64.0;
        u64 k = 127;
        if (y < 127.0)
            k = _xt_mx_rne(y);
        if (neg)
            return (u8)(0 - k);
        return (u8)k;
        }
    // A small float: mb mantissa bits, emin the smallest normal exponent,
    // top the largest finite pattern and max its value.
    i64 mb = 3;
    i64 emin = -6;
    u64 top = 126;
    f64 max = 448.0;
    if (code == 1)
        {
        mb = 2;
        emin = -14;
        top = 123;
        max = 57344.0;
        }
    else if (code == 2)
        {
        mb = 1;
        emin = 0;
        top = 7;
        max = 6.0;
        }
    u64 p = top;
    if (a < max)
        {
        u64 ab = (_xt_mx_bits(a) >> 52) & 2047;
        p = 0;
        if (ab != 0)
            {
            i64 e = (i64)ab - 1023;
            if (e < emin)
                e = emin;
            u64 k = _xt_mx_rne(a * _xt_mx_pow2(mb - e));
            p = ((u64)(e - emin) << mb) + k;
            if (p > top)
                p = top;
            }
        }
    return sign | (u8)p;
}

// An element's value: the element times 2^(s - 127), exact in f64.
f64 _xt_mx_dec(u8 b, u8 s, u64 code)
{
    if (s == 255)
        return _xt_mx_float($7FF8000000000000);
    i64 x = (i64)s - 127;
    if (code == 3)
        {
        i64 n = (i64)b;
        if (n >= 128)
            n = n - 256;
        return (f64)n * _xt_mx_pow2(x - 6);
        }
    i64 mb = 3;
    i64 eb = 4;
    i64 bias = 7;
    if (code == 1)
        {
        mb = 2;
        eb = 5;
        bias = 15;
        }
    else if (code == 2)
        {
        mb = 1;
        eb = 2;
        bias = 1;
        }
    u64 ones = ((u64)1 << eb) - 1;
    u64 ef = ((u64)b >> mb) & ones;
    u64 m = (u64)b & (((u64)1 << mb) - 1);
    bool neg = ((u64)b >> (eb + mb)) != 0;
    f64 r = 0.0;
    if (code == 0 && ef == ones && m == 7)
        r = _xt_mx_float($7FF8000000000000);
    else if (code == 1 && ef == ones)
        r = _xt_mx_float(m == 0 ? $7FF0000000000000 : $7FF8000000000000);
    else if (ef == 0)
        r = (f64)m * _xt_mx_pow2(1 - bias - mb + x);
    else
        r = (f64)(m + ((u64)1 << mb)) * _xt_mx_pow2((i64)ef - bias - mb + x);
    if (neg)
        r = -r;
    return r;
}

// The n values of buf encoded as one block: its scale at *scale, its
// elements at base, base + step, … of the element buffer d.
void _xt_mx_put(u8* d, u64 bits, u64 code, u64 base, u64 step, u64 n, u8* scale, f64* buf)
{
    u8 s = _xt_mx_scale(buf, n, code);
    *scale = s;
    for (u64 q = 0; q < n; q++)
        _xt_mx_store(d, bits, base + q * step, _xt_mx_enc(buf[q], s, code));
}

// A slice of a block-scaled tensor written as an assignment's target must
// be a view: one that does not start and end on block boundaries along the
// blocked dimension is a copy, and a write into it would be lost. It stops
// the program.
void _xt_mx_fail_slice(void)
{
    _xt_tensor_put("\n=== xcc: a write into a slice of a block-scaled tensor that is not a view ===\n  the slice does not "
                   "start and end on block boundaries along its blocked dimension; a write re-rounds whole blocks, so "
                   "write a slice of whole blocks\n");
    _xt_tensor_stop();
}

// One element written: the block decoded into buf, element j replaced by v,
// and the block encoded again with its scale chosen afresh.
void _xt_mx_write(u8* d, u64 bits, u64 code, u64 base, u64 step, u64 n, u8* scale, f64* buf, u64 j, f64 v)
{
    u8 s = *scale;
    for (u64 q = 0; q < n; q++)
        buf[q] = _xt_mx_dec(_xt_mx_load(d, bits, base + q * step), s, code);
    buf[j] = v;
    _xt_mx_put(d, bits, code, base, step, n, scale, buf);
}

// Tile-scaled storage, `tensor<mx<E, R x C, scale: S>, N>`: the elements as
// for mx<E, B>, and one scale per R x C tile of the last two dimensions, of
// type S by code: 0 e8m0 (a byte, 2^(s - 127)), 1 bf16, 2 f16, 3 f32. An
// element reads as its value times its tile's scale: exactly for e8m0, as
// mx<E, B> reads, and in f32 for the others (exact for bf16 and f16 scales,
// rounded once for f32). A tile is quantised as DeepSeek's reference
// quantiser does it, in f32: amax, the largest finite magnitude, at least
// 1e-4; the scale amax * (1 / max(E)) rounded to S (to nearest even; for
// e8m0 up to a power of two, so no element clips); each element x / scale,
// rounded to E to nearest even and saturating. These work on f32 bits in
// 32-bit integers, so a kernel on any device and the CPU agree bit for bit.

// The f32 bits of a float and back, on the CPU.
u32 _xt_mxt_bits(f32 v)
{
    return *(u32*)&v;
}

f32 _xt_mxt_float(u32 u)
{
    return *(f32*)&u;
}

// One scale's bits, and a scale stored.
u32 _xt_mxt_sload(u8* p, u64 scode, u64 i)
{
    if (scode == 0)
        return (u32)p[i];
    if (scode == 3)
        return ((u32*)p)[i];
    return (u32)((u16*)p)[i];
}

void _xt_mxt_sstore(u8* p, u64 scode, u64 i, u32 v)
{
    if (scode == 0)
        p[i] = (u8)v;
    else if (scode == 3)
        ((u32*)p)[i] = v;
    else
        ((u16*)p)[i] = (u16)v;
}

// An f16's bits as the f32 bits of the same value.
u32 _xt_mxt_h2f(u32 h)
{
    u32 sign = (h & 0x8000) << 16;
    u32 e = (h >> 10) & 31;
    u32 m = h & 1023;
    if (e == 31)
        return sign | 0x7F800000 | (m << 13);
    if (e == 0)
        {
        if (m == 0)
            return sign;
        e = 113;
        while ((m & 1024) == 0)
            {
            m = m << 1;
            e = e - 1;
            }
        return sign | (e << 23) | ((m & 1023) << 13);
        }
    return sign | ((e + 112) << 23) | (m << 13);
}

// A scale's bits (S by code) as the f32 bits of its value; the e8m0 NaN
// (255) is the quiet NaN.
u32 _xt_mxt_s32(u32 s, u32 scode)
{
    if (scode == 3)
        return s;
    if (scode == 1)
        return s << 16;
    if (scode == 2)
        return _xt_mxt_h2f(s);
    if (s == 255)
        return 0x7FC00000;
    if (s == 0)
        return 0x400000;
    return s << 23;
}

// A positive normal f32 (its bits b) rounded to S: bf16 and f16 to nearest
// even, saturating at their largest finite value; e8m0 to the power of two
// at or above it (DeepSeek's fast_round_scale), at most 2^127.
u32 _xt_mxt_sround(u32 b, u32 scode)
{
    u32 one = 1;
    if (scode == 3)
        return b;
    if (scode == 1)
        {
        u32 r = (b + 0x7FFF + ((b >> 16) & 1)) >> 16;
        if (r >= 0x7F80)
            r = 0x7F7F;
        return r;
        }
    if (scode == 2)
        {
        if (b >= 0x477FF000)
            return 0x7BFF;
        i32 e = (i32)(b >> 23) - 127;
        u32 m = b & 0x7FFFFF;
        if (e >= -14)
            {
            u32 h = ((u32)(e + 15) << 10) | (m >> 13);
            u32 rem = m & 0x1FFF;
            if (rem > 0x1000 || (rem == 0x1000 && (h & 1) != 0))
                h = h + 1;
            return h;
            }
        if (e < -25)
            return 0;
        m = m | 0x800000;
        u32 r = (u32)(0 - e - 1);
        u32 q = m >> r;
        u32 rem = m & ((one << r) - one);
        u32 half = one << (r - one);
        if (rem > half || (rem == half && (q & 1) != 0))
            q = q + 1;
        return q;
        }
    u32 e = b >> 23;
    if ((b & 0x7FFFFF) != 0)
        e = e + 1;
    if (e > 254)
        e = 254;
    return e;
}

// The f32 bits of 1 / max(E), the reference quantiser's factor: 1/448,
// 1/57344, 1/6, and 64/127 (MXINT8's largest value is 127/64), each rounded
// to f32.
u32 _xt_mxt_inv(u32 code)
{
    if (code == 0)
        return 0x3B124925;
    if (code == 1)
        return 0x37924925;
    if (code == 2)
        return 0x3E2AAAAB;
    return 0x3F010204;
}

// The f32 bits of a / b, rounded to nearest even: a finite, b positive and
// finite. Restoring division of the significands, in 32-bit integers.
u32 _xt_mxt_div(u32 a, u32 b)
{
    u32 one = 1;
    u32 sign = a & (u32)0x80000000;
    u32 aa = a & 0x7FFFFFFF;
    if (aa == 0)
        return sign;
    i32 ea = (i32)(aa >> 23);
    u32 ma = aa & 0x7FFFFF;
    if (ea == 0)
        {
        ea = 1;
        while ((ma & 0x800000) == 0)
            {
            ma = ma << 1;
            ea = ea - 1;
            }
        }
    else
        ma = ma | 0x800000;
    i32 eb = (i32)(b >> 23);
    u32 mb = b & 0x7FFFFF;
    if (eb == 0)
        {
        eb = 1;
        while ((mb & 0x800000) == 0)
            {
            mb = mb << 1;
            eb = eb - 1;
            }
        }
    else
        mb = mb | 0x800000;
    i32 e = ea - eb + 127;
    if (ma < mb)
        {
        ma = ma << 1;
        e = e - 1;
        }
    // 26 quotient bits: the leading one, 23 more, a guard bit and one below.
    u32 r = ma;
    u32 q = 0;
    for (u32 i = 0; i < 26; i++)
        {
        q = q << 1;
        if (r >= mb)
            {
            r = r - mb;
            q = q | 1;
            }
        r = r << 1;
        }
    u32 sh = 2;
    if (e <= 0)
        sh = (u32)(3 - e);
    if (sh >= 27)
        return sign;
    u32 m = q >> sh;
    u32 rem = q & ((one << sh) - one);
    u32 half = one << (sh - one);
    if (rem > half || (rem == half && (r != 0 || (m & 1) != 0)))
        m = m + 1;
    if (e <= 0)
        return sign | m;
    if (m >= 0x1000000)
        {
        m = m >> 1;
        e = e + 1;
        }
    if (e >= 255)
        return sign | 0x7F800000;
    return sign | ((u32)e << 23) | (m & 0x7FFFFF);
}

// A tile's largest finite magnitude (f32 bits) as the quantiser takes it:
// at least 1e-4.
u32 _xt_mxt_floor(u32 am)
{
    if (am < 0x38D1B717)
        return 0x38D1B717;
    return am;
}

// A tile's scale (S's bits) from sf, the f32 bits of amax * (1 / max(E));
// sp not 0: the tile holds a NaN or an infinity, which makes an f4 or i8
// tile's scale NaN.
u32 _xt_mxt_sfinish(u32 sf, u32 sp, u32 code, u32 scode)
{
    if (sp != 0 && code >= 2)
        {
        if (scode == 0)
            return 255;
        if (scode == 1)
            return 0x7FC0;
        if (scode == 2)
            return 0x7E00;
        return 0x7FC00000;
        }
    return _xt_mxt_sround(sf, scode);
}

// The same from am, the f32 bits of the tile's largest finite magnitude
// (on the CPU).
u32 _xt_mxt_scale(u32 am, u32 sp, u32 code, u32 scode)
{
    u32 sf = _xt_mxt_bits(_xt_mxt_float(_xt_mxt_floor(am)) * _xt_mxt_float(_xt_mxt_inv(code)));
    return _xt_mxt_sfinish(sf, sp, code, scode);
}

// The f32 bits of x / scale for an element x (its f32 bits vb) of a tile
// whose scale is not e8m0 (bits s): what the element format rounds. A NaN
// or infinite x stays as it is; a zero scale gives a zero.
u32 _xt_mxt_quot(u32 vb, u32 s, u32 scode)
{
    u32 sv = _xt_mxt_s32(s, scode);
    if ((vb & 0x7FFFFFFF) >= 0x7F800000)
        return vb;
    if ((sv & 0x7FFFFFFF) == 0)
        return vb & (u32)0x80000000;
    return _xt_mxt_div(vb, sv);
}

// Is a scale (S's bits) NaN? Its tile's elements are then all NaN.
u32 _xt_mxt_snan(u32 s, u32 scode)
{
    if ((_xt_mxt_s32(s, scode) & 0x7FFFFFFF) > 0x7F800000)
        return 1;
    return 0;
}

// An element's pattern in a tile with scale bits s (on the CPU).
u8 _xt_mxt_enc(u32 vb, u32 s, u64 code, u64 scode)
{
    if (scode == 0)
        return _xt_mx_enc((f64)_xt_mxt_float(vb), (u8)s, code);
    if (_xt_mxt_snan(s, (u32)scode) != 0)
        return 0;
    return _xt_mx_enc((f64)_xt_mxt_float(_xt_mxt_quot(vb, s, (u32)scode)), 127, code);
}

// An element's value: pattern p times scale s (exact for e8m0, as mx<E, B>
// reads; rounded to f32 for the others, as an f32 multiply rounds it).
f64 _xt_mxt_dec64(u8 p, u32 s, u64 code, u64 scode)
{
    if (scode == 0)
        return _xt_mx_dec(p, (u8)s, code);
    return (f64)(f32)(_xt_mx_dec(p, 127, code) * (f64)_xt_mxt_float(_xt_mxt_s32(s, (u32)scode)));
}

f32 _xt_mxt_dec(u8 p, u32 s, u64 code, u64 scode)
{
    return (f32)_xt_mxt_dec64(p, s, code, scode);
}

// The L0 x L1 values of buf (row by row) encoded as one tile: its scale at
// index si of sd, its elements at base + t0 * rs + t1 * cs of d.
void _xt_mxt_put(u8* d, u64 bits, u64 code, u64 scode, u64 base, u64 rs, u64 cs, u64 L0, u64 L1, u8* sd, u64 si, f32* buf)
{
    u32 am = 0;
    u32 sp = 0;
    u64 n = L0 * L1;
    for (u64 q = 0; q < n; q++)
        {
        u32 a = _xt_mxt_bits(buf[q]) & 0x7FFFFFFF;
        if (a >= 0x7F800000)
            sp = 1;
        else if (a > am)
            am = a;
        }
    u32 s = _xt_mxt_scale(am, sp, (u32)code, (u32)scode);
    _xt_mxt_sstore(sd, scode, si, s);
    for (u64 t0 = 0; t0 < L0; t0++)
        for (u64 t1 = 0; t1 < L1; t1++)
            _xt_mx_store(d, bits, base + t0 * rs + t1 * cs, _xt_mxt_enc(_xt_mxt_bits(buf[t0 * L1 + t1]), s, code, scode));
}

// One element written: its tile decoded, element (j0, j1) of the tile
// replaced by v, and the tile encoded again with its scale chosen afresh.
void _xt_mxt_write(u8* d, u64 bits, u64 code, u64 scode, u64 base, u64 rs, u64 cs, u64 L0, u64 L1, u8* sd, u64 si, u64 j0,
                   u64 j1, f32 v)
{
    f32* buf = new f32[L0 * L1];
    u32 s = _xt_mxt_sload(sd, scode, si);
    for (u64 t0 = 0; t0 < L0; t0++)
        for (u64 t1 = 0; t1 < L1; t1++)
            buf[t0 * L1 + t1] = _xt_mxt_dec(_xt_mx_load(d, bits, base + t0 * rs + t1 * cs), s, code, scode);
    buf[j0 * L1 + j1] = v;
    _xt_mxt_put(d, bits, code, scode, base, rs, cs, L0, L1, sd, si, buf);
    delete buf;
}

// A slice of a tile-scaled tensor written as an assignment's target must be
// a view: one whose last two dimensions do not start and end on tile
// boundaries is a copy, and a write into it would be lost.
void _xt_mxt_fail_slice(void)
{
    _xt_tensor_put("\n=== xcc: a write into a slice of a tile-scaled tensor that is not a view ===\n  the slice does not "
                   "start and end on tile boundaries along its last two dimensions; a write re-rounds whole tiles, so "
                   "write a slice of whole tiles\n");
    _xt_tensor_stop();
}

class TensorStorage
    {
    simd: u8* data;      // the elements, page-aligned, zero-filled
    u64 count;           // how many elements
    u64 bytes;           // the buffer's size in bytes
    u64 bits;            // the size of one element in bits (4 for f4)
    pointer residency;   // the par runtime's device copies (null for now)
    TensorStorage* scales; // a block-scaled tensor's scale bytes, else null
    simd: u8* sdata;     // scales.data, read without touching scales' count
    pointer owner;       // what `data` belongs to when the storage borrows it, else null

    // A zero-filled storage for n elements of `elemBits` bits each.
    static TensorStorage* alloc(u64 n, u64 elemBits)
        {
        TensorStorage* s = new TensorStorage();
        s.count = n;
        s.bits = elemBits;
        s.bytes = (n * elemBits + 7) >> 3;
#if ARCH_wasm32
        // wasm32 measures a heap block for a GPU (Par.spanOf) as its count
        // of elements times the size of the elements a kernel reads, so the
        // elements are allocated as integers of their own width.
        if (elemBits == 64)
            s.data = (simd: u8*)new u64[n];
        else if (elemBits == 32)
            s.data = (simd: u8*)new u32[n];
        else if (elemBits == 16)
            s.data = (simd: u8*)new u16[n];
        else
            s.data = new u8[s.bytes];
#else
        s.data = new u8[s.bytes];
#endif
#if ARCH_arm64 || ARCH_x86_64
        // f4 elements are indexed through an f4[], whose checks (under
        // -fbounds-check) count elements: the header holds n, as new f4[n]'s
        // does on these targets.
        if (elemBits == 4 && n != 0)
            {
            // Addressed as an integer, so a checked build does not read the
            // header word as element -32 of the buffer.
            u64* count = (u64*)(pointer)((u64)(pointer)s.data - 32);
            *count = n;
            }
#endif
        _xt_tensor_live = _xt_tensor_live + 1;
        return s;
        }

    // A storage of n elements of `elemBits` bits each at `p`, memory that
    // `from` owns: the storage keeps a reference to `from` and never frees
    // `p`. Only on the targets whose par runtime keeps a registry of its
    // blocks (arm64, x86-64, Windows): the memory is in no block it knows, so
    // a par block reading it runs on the CPU.
    static TensorStorage* borrow(u8* p, u64 n, u64 elemBits, pointer from)
        {
        TensorStorage* s = new TensorStorage();
        s.count = n;
        s.bits = elemBits;
        s.bytes = (n * elemBits + 7) >> 3;
        s.data = (simd: u8*)p;
        __arc_retain(from);
        s.owner = from;
        _xt_tensor_live = _xt_tensor_live + 1;
        return s;
        }

    void dealloc(void)
        {
        if (owner == (pointer)0)
            delete data;
        else
            __arc_release(owner);
        _xt_tensor_live = _xt_tensor_live - 1;
        }

    // How many storages are alive: a count for tests, not synchronised
    // between threads.
    static u64 live(void)
        {
        return _xt_tensor_live;
        }
    }
