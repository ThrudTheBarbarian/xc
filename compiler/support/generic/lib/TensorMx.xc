// TensorMx.xc — what the kernels of tensor expressions with block-scaled
// (MX) tensors use.
//
// A kernel reads an mx operand's element through its own type (f8, f4 or
// i8, exact in f32), then scales it by its block's scale byte here; it
// writes an mx destination a block at a time: the block's values first, for
// the largest magnitude and so the scale (the OCP rule, as TensorStorage.xc's
// _xt_mx_scale), then each value encoded with that scale (as _xt_mx_enc).
// These work on a float's bits in 32-bit integers, so each gives the same
// bits on the CPU and in every GPU kernel (whose float units may flush
// subnormals), and they need no 64-bit integers. The element formats are
// TensorStorage.xc's codes: 0 E4M3, 1 E5M2, 2 E2M1, 3 MXINT8. The compiler
// imports this file, with FloatPack.xc, into a unit whose tensor
// expressions take an mx tensor.

// floor(log2(v)) for 0 < v < 2^24.
u32 _xt_mxk_top(u32 v)
{
    u32 t = 0;
    if (v >= 65536)
        {
        t = 16;
        v = v >> 16;
        }
    if (v >= 256)
        {
        t = t + 8;
        v = v >> 8;
        }
    if (v >= 16)
        {
        t = t + 4;
        v = v >> 4;
        }
    if (v >= 4)
        {
        t = t + 2;
        v = v >> 2;
        }
    if (v >= 2)
        t = t + 1;
    return t;
}

// The f32 bits of (sign) m * 2^e, for m below 2^9 and e at least -149: what
// every element times every scale is. Exact, an infinity past f32's range.
u32 _xt_mxk_bits(u32 sign, u32 m, i32 e)
{
    if (m == 0)
        return sign;
    u32 top = _xt_mxk_top(m);
    i32 x = e + (i32)top + 127;
    if (x >= 255)
        return sign | 0x7F800000;
    if (x >= 1)
        return sign | ((u32)x << 23) | ((m << (23 - top)) & 0x7FFFFF);
    return sign | (m << (u32)(e + 149));
}

// An element's value v (exact in f32) times 2^(s - 127 + adj): its value in
// a block with scale byte s (adj is -6 for MXINT8, whose element is an
// integer times 2^-6). The f32 an element read gives (TensorStorage.xc's
// _xt_mx_dec, rounded to f32): NaN for scale 255, and a NaN element the
// quiet NaN of its sign.
f32 _xt_mxk_v(f32 v, u32 s, i32 adj)
{
    // Scales from 2^-95 to 2^95 give a normal result for every element, so
    // the multiply is exact on every device; a NaN element takes the slow
    // path for its bits.
    if (s >= 32 && s <= 222)
        {
        f32 r = v * _xt_fpk_float((u32)((i32)s + adj) << 23);
        if (r == r)
            return r;
        }
    if (s == 255)
        return _xt_fpk_float(0x7FC00000);
    u32 b = _xt_fpk_bits(v);
    u32 sign = b & (u32)0x80000000;
    u32 a = b & 0x7FFFFFFF;
    if (a > 0x7F800000)
        return _xt_fpk_float(sign | 0x7FC00000);
    if (a == 0 || a == 0x7F800000)
        return v;
    i32 x = (i32)(a >> 23) + (i32)s - 127 + adj;
    if (x >= 255)
        return _xt_fpk_float(sign | 0x7F800000);
    if (x >= 1)
        return _xt_fpk_float((b & (u32)0x807FFFFF) | ((u32)x << 23));
    return _xt_fpk_float(sign | (((a & 0x7FFFFF) | 0x800000) >> (u32)(1 - x)));
}

// 2^e exactly in f64, for e from -250 to 250.
f64 _xt_mxk_p2(i32 e)
{
    i32 h = e / 2;
    return (f64)_xt_fpk_float((u32)(h + 127) << 23) * (f64)_xt_fpk_float((u32)(e - h + 127) << 23);
}

// The same in f64, where every element times every scale is exact.
f64 _xt_mxk_v64(f32 v, u32 s, i32 adj)
{
    if (s == 255)
        return (f64)_xt_fpk_float(0x7FC00000);
    u32 b = _xt_fpk_bits(v);
    if ((b & 0x7FFFFFFF) > 0x7F800000)
        return (f64)_xt_fpk_float((b & (u32)0x80000000) | 0x7FC00000);
    return (f64)v * _xt_mxk_p2((i32)s - 127 + adj);
}

// An element's pattern p (an E2M1 in its low four bits) taken apart: the
// sign in bit 31, 1 in bit 29 for an infinity or 2 for a NaN, the exponent
// of its lowest bit plus 64 in bits 16 to 23, and its integer significand
// below. What the destination's own element in a compound assignment reads.
u32 _xt_mxk_parts(u32 p, u32 code)
{
    u32 one = 1;
    if (code == 3)
        {
        if (p >= 128)
            return (u32)0x80000000 | (58 << 16) | (256 - p);
        return (58 << 16) | p;
        }
    u32 mb = 3;
    u32 eb = 4;
    u32 bias = 7;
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
    u32 ones = (one << eb) - one;
    u32 ef = (p >> mb) & ones;
    u32 f = p & ((one << mb) - one);
    u32 sign = 0;
    if ((p >> (eb + mb)) != 0)
        sign = (u32)0x80000000;
    if (code == 0 && ef == ones && f == 7)
        return sign | (2 << 29);
    if (code == 1 && ef == ones)
        return sign | ((f == 0 ? one : 2) << 29);
    if (ef == 0)
        return sign | ((65 - bias - mb) << 16) | f;
    return sign | ((64 + ef - bias - mb) << 16) | (f + (one << mb));
}

// Pattern p in a block with scale byte s, as f32 and as f64.
f32 _xt_mxk_d(u32 p, u32 s, u32 code)
{
    if (s == 255)
        return _xt_fpk_float(0x7FC00000);
    u32 q = _xt_mxk_parts(p, code);
    u32 sign = q & (u32)0x80000000;
    u32 k = (q >> 29) & 3;
    if (k == 1)
        return _xt_fpk_float(sign | 0x7F800000);
    if (k == 2)
        return _xt_fpk_float(sign | 0x7FC00000);
    return _xt_fpk_float(_xt_mxk_bits(sign, q & 511, (i32)((q >> 16) & 255) - 64 + (i32)s - 127));
}

f64 _xt_mxk_d64(u32 p, u32 s, u32 code)
{
    if (s == 255)
        return (f64)_xt_fpk_float(0x7FC00000);
    u32 q = _xt_mxk_parts(p, code);
    u32 sign = q & (u32)0x80000000;
    u32 k = (q >> 29) & 3;
    if (k == 1)
        return (f64)_xt_fpk_float(sign | 0x7F800000);
    if (k == 2)
        return (f64)_xt_fpk_float(sign | 0x7FC00000);
    f64 r = (f64)(q & 511) * _xt_mxk_p2((i32)((q >> 16) & 255) - 64 + (i32)s - 127);
    if (sign != 0)
        r = -r;
    return r;
}

// The largest power of two an element format holds: emax.
i32 _xt_mxk_emax(u32 code)
{
    if (code == 0)
        return 8;
    if (code == 1)
        return 15;
    if (code == 2)
        return 2;
    return 0;
}

// The scale byte of a block whose largest finite magnitude has the f32 bits
// am (sp not 0: the block holds a NaN or an infinity): the OCP rule, as
// _xt_mx_scale.
u32 _xt_mxk_scale(u32 am, u32 sp, u32 code)
{
    if (sp != 0 && code >= 2)
        return 255;
    i32 e = (i32)(am >> 23);
    if (e == 0)
        return 0;
    i32 x = e - 127 - _xt_mxk_emax(code);
    if (x < -127)
        x = -127;
    if (x > 127)
        x = 127;
    return (u32)(x + 127);
}

// The same from the f64 bits of the largest magnitude.
u32 _xt_mxk_scale64(u64 am, u32 sp, u32 code)
{
    if (sp != 0 && code >= 2)
        return 255;
    i32 e = (i32)(am >> 52);
    if (e == 0)
        return 0;
    i32 x = e - 1023 - _xt_mxk_emax(code);
    if (x < -127)
        x = -127;
    if (x > 127)
        x = 127;
    return (u32)(x + 127);
}

// sig * 2^sh rounded to an integer, a tie to the even one; 65535 for a
// value no element format reaches.
u32 _xt_mxk_rne(u32 sig, i32 sh)
{
    u32 one = 1;
    if (sh >= 0)
        {
        if (sh >= 8)
            return 65535;
        return sig << (u32)sh;
        }
    u32 r = (u32)(0 - sh);
    if (r >= 26)
        return 0;
    u32 q = sig >> r;
    u32 rem = sig & ((one << r) - one);
    u32 half = one << (r - one);
    if (rem > half || (rem == half && (q & 1) != 0))
        q = q + 1;
    return q;
}

// An f32 value (its bits vb) as an element of a block with scale byte s:
// _xt_mx_enc's pattern, worked out from the f32 bits.
u32 _xt_mxk_enc(u32 vb, u32 s, u32 code)
{
    if (s == 255)
        return 0;
    u32 neg = vb >> 31;
    u32 sign = 0;
    if (neg != 0)
        sign = code == 2 ? 8 : 128;
    u32 a = vb & 0x7FFFFFFF;
    if (a >= 0x7F800000)
        {
        if (code == 1 && a == 0x7F800000)
            return sign | 124;
        if (code <= 1)
            return sign | 127;
        return 0;
        }
    if (a == 0)
        return code == 3 ? 0 : sign;
    // a is sig * 2^ex; the element is a / 2^X.
    u32 ef = a >> 23;
    u32 sig = a & 0x7FFFFF;
    i32 ex = -149;
    if (ef != 0)
        {
        sig = sig | 0x800000;
        ex = (i32)ef - 150;
        }
    i32 X = (i32)s - 127;
    if (code == 3)
        {
        u32 k = _xt_mxk_rne(sig, ex - X + 6);
        if (k > 127)
            k = 127;
        if (neg != 0)
            return (256 - k) & 255;
        return k;
        }
    i32 mb = 3;
    i32 emin = -6;
    u32 top = 126;
    if (code == 1)
        {
        mb = 2;
        emin = -14;
        top = 123;
        }
    else if (code == 2)
        {
        mb = 1;
        emin = 0;
        top = 7;
        }
    i32 e = (i32)_xt_mxk_top(sig) + ex - X;
    if (e < emin)
        e = emin;
    u32 p = ((u32)(e - emin) << (u32)mb) + _xt_mxk_rne(sig, ex - X + mb - e);
    if (p > top)
        p = top;
    return sign | p;
}

// Tile-scaled operands and destinations, `mx<E, R x C, scale: S>`
// (TensorStorage.xc's _xt_mxt_ routines; S by code: 0 e8m0, 1 bf16, 2 f16,
// 3 f32). An e8m0 tile reads as mx<E, B> does (_xt_mxk_v); the others read
// as the element's value times the scale, one f32 multiply.
f32 _xt_mxk_tv(f32 v, u32 s, u32 scode, i32 adj)
{
    if (adj != 0)
        v = v * 0.015625;
    return v * _xt_fpk_float(_xt_mxt_s32(s, scode));
}

f64 _xt_mxk_tv64(f32 v, u32 s, u32 scode, i32 adj)
{
    return (f64)_xt_mxk_tv(v, s, scode, adj);
}

// A destination tile's own element (pattern p, scale bits s), for a
// compound assignment.
f32 _xt_mxk_td(u32 p, u32 s, u32 code, u32 scode)
{
    if (scode == 0)
        return _xt_mxk_d(p, s, code);
    return _xt_mxk_tv(_xt_mxk_d(p, 127, code), s, scode, 0);
}

// A tile's scale (S's bits) from the f32 bits of its largest finite
// magnitude (sp not 0: it holds a NaN or an infinity).
u32 _xt_mxk_tscale(u32 am, u32 sp, u32 code, u32 scode)
{
    u32 sf = _xt_fpk_bits(_xt_fpk_float(_xt_mxt_floor(am)) * _xt_fpk_float(_xt_mxt_inv(code)));
    return _xt_mxt_sfinish(sf, sp, code, scode);
}

// An f32 value (its bits vb) as an element of a tile with scale bits s.
u32 _xt_mxk_tenc(u32 vb, u32 s, u32 code, u32 scode)
{
    if (scode == 0)
        return _xt_mxk_enc(vb, s, code);
    if (_xt_mxt_snan(s, scode) != 0)
        return 0;
    return _xt_mxk_enc(_xt_mxt_quot(vb, s, scode), 127, code);
}
