#import "XTIRParMSL_Private.h"
#import "XTIRParCheck.h"
#import "XTIROpcode.h"
#import "XTIRSymbol.h"
#import "XTIRSupport.h"

// A `par` block's kernel in WGSL, for WebGPU (the wasm32 target). The same
// analysis as the Metal, PTX and SPIR-V printers (XTIRParMSL's analyse), and the
// SPIR-V printer's shape: every SSA value a function variable, control flow as
// a dispatch loop (`loop { switch pc { … } }`), each pointer value a recipe (a
// buffer or a field, and an element index) resolved at its load or store.
//
// WGSL has 32-bit integers only, so exactly as the design asks
// (private:docs/Design/par-spirv-wgsl.md):
// - 8- and 16-bit values live in a u32, wrapped after every operation (the
//   same canonical forms as SPIR-V's); every 32-bit and narrower integer is a
//   u32, and a signed operation reads it through bitcast<i32>;
// - 64-bit integers are vec2<u32> (low, high word), added, subtracted,
//   multiplied, divided, shifted, compared and converted to and from f32 by
//   small functions printed with the kernel. Division follows WGSL's 32-bit
//   rules (x / 0 is x, x % 0 is 0), conversions round to nearest even and
//   saturate (NaN to 0) as WGSL's 32-bit ones do;
// - an array of 8- or 16-bit values or bools is an array<atomic<u32>>: a load
//   is atomicLoad and a shift and mask, a store clears and sets its bits with
//   atomicAnd / atomicOr, since the work items either side may write the other
//   bytes of the word at the same time (WGSL does not allow plain and atomic
//   access to one buffer, so its loads are atomic too).
// f64 has no WGSL form: a block that uses one runs on the CPU. Exactness is
// Vulkan's: +, -, * are correctly rounded, division and the transcendentals
// are not, so an accuracy block that uses one stays on the CPU.
//
// Bindings (group 0): 0 the object's bytes as array<u32> (read), 1 the span
// (lo, hi, per as three vec2<u32>), then one per captured array, global and
// reduction, in the header's order.

static const uint32_t kWgExit = 0xffffffffu;

static NSString* wgBareName(NSString* callee)
    {
    // A function of the program spelled like a maths name is not one.
    if (!XTIRParIsMathCallee(callee))
        return @"";
    NSString* m = callee;
    if ([m hasPrefix:@"Math$"])
        m = [m substringFromIndex:5];
    NSRange r = [m rangeOfString:@"__"];
    if (r.location != NSNotFound)
        m = [m substringToIndex:r.location];
    if ([m hasPrefix:@"_xm_"])
        m = [m substringFromIndex:4];
    if ([m hasSuffix:@"f"] && m.length > 3)
        m = [m substringToIndex:m.length - 1];
    return m;
    }

static NSString* wgShownName(NSString* irName)
    {
    NSRange r = [irName rangeOfString:@"__"];
    NSString* s = (r.location != NSNotFound && r.location > 0) ? [irName substringToIndex:r.location] : irName;
    return [s stringByReplacingOccurrencesOfString:@"$" withString:@"."];
    }

static uint32_t wgNarrowBits(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: return 8;
        case XTIRTypeKindI16: case XTIRTypeKindU16: return 16;
        default: return 0;
        }
    }

static uint32_t wgNarrowBytes(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindBool: return 1;
        case XTIRTypeKindI16: case XTIRTypeKindU16: return 2;
        default: return 0;
        }
    }

static BOOL wgWide(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI64 || t.kind == XTIRTypeKindU64;
    }

static BOOL wgSigned(XTIRType* t)
    {
    return t.kind == XTIRTypeKindI8 || t.kind == XTIRTypeKindI16 || t.kind == XTIRTypeKindI32 ||
           t.kind == XTIRTypeKindI64;
    }

static BOOL wgIsFloat(XTIRType* t)
    {
    return t.kind == XTIRTypeKindF32 || t.kind == XTIRTypeKindF64;
    }

// A value's WGSL type; nil for one this printer cannot hold.
static NSString* wgType(XTIRType* t)
    {
    switch (t.kind)
        {
        case XTIRTypeKindI8: case XTIRTypeKindU8: case XTIRTypeKindI16: case XTIRTypeKindU16:
        case XTIRTypeKindI32: case XTIRTypeKindU32: return @"u32";
        case XTIRTypeKindI64: case XTIRTypeKindU64: return @"vec2<u32>";
        case XTIRTypeKindF32: return @"f32";
        case XTIRTypeKindBool: return @"bool";
        default: return nil;
        }
    }

// The variable holding captured field k: f<k>, except where that spells a
// WGSL type (f16, f32) or a likely one (f64), which take a trailing underscore.
static NSString* wgFieldName(NSUInteger k)
    {
    if (k == 16 || k == 32 || k == 64)
        return [NSString stringWithFormat:@"f%lu_", (unsigned long)k];
    return [NSString stringWithFormat:@"f%lu", (unsigned long)k];
    }

// The 64-bit helpers, printed once at the top of every module that has a
// kernel: (low, high) pairs, wrapping as xc's 64-bit integers do.
static NSString* const kWg64 =
    @"fn xc_add64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {\n"
    @"  let lo = a.x + b.x;\n"
    @"  return vec2<u32>(lo, a.y + b.y + select(0u, 1u, lo < a.x));\n"
    @"}\n"
    @"fn xc_sub64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {\n"
    @"  return vec2<u32>(a.x - b.x, a.y - b.y - select(0u, 1u, a.x < b.x));\n"
    @"}\n"
    @"fn xc_mulwide(a: u32, b: u32) -> vec2<u32> {\n"
    @"  let al = a & 0xffffu; let ah = a >> 16u; let bl = b & 0xffffu; let bh = b >> 16u;\n"
    @"  let ll = al * bl; let lh = al * bh; let hl = ah * bl; let hh = ah * bh;\n"
    @"  let mid = (ll >> 16u) + (lh & 0xffffu) + (hl & 0xffffu);\n"
    @"  return vec2<u32>((ll & 0xffffu) | (mid << 16u), hh + (lh >> 16u) + (hl >> 16u) + (mid >> 16u));\n"
    @"}\n"
    @"fn xc_mul64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {\n"
    @"  let w = xc_mulwide(a.x, b.x);\n"
    @"  return vec2<u32>(w.x, w.y + a.x * b.y + a.y * b.x);\n"
    @"}\n"
    @"fn xc_shl64(a: vec2<u32>, n: u32) -> vec2<u32> {\n"
    @"  let s = n & 63u;\n"
    @"  if (s == 0u) { return a; }\n"
    @"  if (s >= 32u) { return vec2<u32>(0u, a.x << (s - 32u)); }\n"
    @"  return vec2<u32>(a.x << s, (a.y << s) | (a.x >> (32u - s)));\n"
    @"}\n"
    @"fn xc_lshr64(a: vec2<u32>, n: u32) -> vec2<u32> {\n"
    @"  let s = n & 63u;\n"
    @"  if (s == 0u) { return a; }\n"
    @"  if (s >= 32u) { return vec2<u32>(a.y >> (s - 32u), 0u); }\n"
    @"  return vec2<u32>((a.x >> s) | (a.y << (32u - s)), a.y >> s);\n"
    @"}\n"
    @"fn xc_ashr64(a: vec2<u32>, n: u32) -> vec2<u32> {\n"
    @"  let s = n & 63u;\n"
    @"  let sign = select(0u, 0xffffffffu, (a.y & 0x80000000u) != 0u);\n"
    @"  if (s == 0u) { return a; }\n"
    @"  if (s >= 32u) { return vec2<u32>(u32(i32(a.y) >> (s - 32u)), sign); }\n"
    @"  return vec2<u32>((a.x >> s) | (a.y << (32u - s)), u32(i32(a.y) >> s));\n"
    @"}\n"
    @"fn xc_ult64(a: vec2<u32>, b: vec2<u32>) -> bool {\n"
    @"  return a.y < b.y || (a.y == b.y && a.x < b.x);\n"
    @"}\n"
    @"fn xc_slt64(a: vec2<u32>, b: vec2<u32>) -> bool {\n"
    @"  return i32(a.y) < i32(b.y) || (a.y == b.y && a.x < b.x);\n"
    @"}\n"
    @"fn xc_sext64(x: u32) -> vec2<u32> {\n"
    @"  return vec2<u32>(x, select(0u, 0xffffffffu, (x & 0x80000000u) != 0u));\n"
    @"}\n"
    @"struct XcQR { q: vec2<u32>, r: vec2<u32> }\n"
    @"fn xc_neg64(a: vec2<u32>) -> vec2<u32> {\n"
    @"  return xc_sub64(vec2<u32>(0u, 0u), a);\n"
    @"}\n"
    @"fn xc_udivrem64(n: vec2<u32>, d: vec2<u32>) -> XcQR {\n"
    @"  if (d.x == 0u && d.y == 0u) { return XcQR(n, vec2<u32>(0u, 0u)); }\n"
    @"  var q = vec2<u32>(0u, 0u);\n"
    @"  var r = vec2<u32>(0u, 0u);\n"
    @"  var i = 64u;\n"
    @"  loop {\n"
    @"    if (i == 0u) { break; }\n"
    @"    i = i - 1u;\n"
    @"    var bit = (n.x >> i) & 1u;\n"
    @"    if (i >= 32u) { bit = (n.y >> (i - 32u)) & 1u; }\n"
    @"    r = vec2<u32>((r.x << 1u) | bit, (r.y << 1u) | (r.x >> 31u));\n"
    @"    if (!xc_ult64(r, d)) {\n"
    @"      r = xc_sub64(r, d);\n"
    @"      if (i >= 32u) { q.y = q.y | (1u << (i - 32u)); } else { q.x = q.x | (1u << i); }\n"
    @"    }\n"
    @"  }\n"
    @"  return XcQR(q, r);\n"
    @"}\n"
    @"fn xc_sdivrem64(a: vec2<u32>, b: vec2<u32>) -> XcQR {\n"
    @"  let na = (a.y >> 31u) != 0u;\n"
    @"  let nb = (b.y >> 31u) != 0u;\n"
    @"  let qr = xc_udivrem64(select(a, xc_neg64(a), na), select(b, xc_neg64(b), nb));\n"
    @"  return XcQR(select(qr.q, xc_neg64(qr.q), na != nb), select(qr.r, xc_neg64(qr.r), na));\n"
    @"}\n"
    @"fn xc_udiv64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> { return xc_udivrem64(a, b).q; }\n"
    @"fn xc_urem64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> { return xc_udivrem64(a, b).r; }\n"
    @"fn xc_sdiv64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {\n"
    @"  if (b.x == 0u && b.y == 0u) { return a; }\n"
    @"  if (b.x == 0xffffffffu && b.y == 0xffffffffu && a.x == 0u && a.y == 0x80000000u) { return a; }\n"
    @"  return xc_sdivrem64(a, b).q;\n"
    @"}\n"
    @"fn xc_srem64(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {\n"
    @"  if (b.x == 0u && b.y == 0u) { return vec2<u32>(0u, 0u); }\n"
    @"  if (b.x == 0xffffffffu && b.y == 0xffffffffu && a.x == 0u && a.y == 0x80000000u) { return vec2<u32>(0u, 0u); }\n"
    @"  return xc_sdivrem64(a, b).r;\n"
    @"}\n"
    @"fn xc_u64tof32(a: vec2<u32>) -> f32 {\n"
    @"  if (a.x == 0u && a.y == 0u) { return 0.0; }\n"
    @"  var lz = countLeadingZeros(a.y);\n"
    @"  if (a.y == 0u) { lz = 32u + countLeadingZeros(a.x); }\n"
    @"  let m = xc_shl64(a, lz);\n"
    @"  var mant = m.y >> 8u;\n"
    @"  let rest = m.y & 0xffu;\n"
    @"  let lower = (rest & 0x7fu) != 0u || m.x != 0u;\n"
    @"  if ((rest & 0x80u) != 0u && (lower || (mant & 1u) != 0u)) { mant = mant + 1u; }\n"
    @"  var e = 63u - lz;\n"
    @"  if (mant == 0x1000000u) { mant = 0x800000u; e = e + 1u; }\n"
    @"  return bitcast<f32>(((e + 127u) << 23u) | (mant & 0x7fffffu));\n"
    @"}\n"
    @"fn xc_s64tof32(a: vec2<u32>) -> f32 {\n"
    @"  if ((a.y >> 31u) != 0u) { return -xc_u64tof32(xc_neg64(a)); }\n"
    @"  return xc_u64tof32(a);\n"
    @"}\n"
    @"fn xc_f32tou64(f: f32) -> vec2<u32> {\n"
    @"  if (!(f >= 1.0)) { return vec2<u32>(0u, 0u); }\n"
    @"  if (f >= bitcast<f32>(0x5f800000u)) { return vec2<u32>(0xffffffffu, 0xffffffffu); }\n"
    @"  let bits = bitcast<u32>(f);\n"
    @"  let e = ((bits >> 23u) & 0xffu) - 127u;\n"
    @"  let mant = (bits & 0x7fffffu) | 0x800000u;\n"
    @"  if (e >= 23u) { return xc_shl64(vec2<u32>(mant, 0u), e - 23u); }\n"
    @"  return vec2<u32>(mant >> (23u - e), 0u);\n"
    @"}\n"
    @"fn xc_f32tos64(f: f32) -> vec2<u32> {\n"
    @"  if (f != f) { return vec2<u32>(0u, 0u); }\n"
    @"  if (f >= bitcast<f32>(0x5f000000u)) { return vec2<u32>(0xffffffffu, 0x7fffffffu); }\n"
    @"  if (f <= -bitcast<f32>(0x5f000000u)) { return vec2<u32>(0u, 0x80000000u); }\n"
    @"  if (f < 0.0) { return xc_neg64(xc_f32tou64(-f)); }\n"
    @"  return xc_f32tou64(f);\n"
    @"}\n";

// A pointer value's recipe: the buffer or variable it is into, and the
// element index (a WGSL expression), if any.
@interface XTWgRecipe : NSObject
@property(nonatomic, copy) NSString* base;     // b3, g0, f5 …
@property(nonatomic, copy, nullable) NSString* index;   // a u32 variable's name, or nil
@property(nonatomic) XTIRType* pointee;
@property(nonatomic) BOOL words;               // a narrow element of an array<atomic<u32>>
@end

@implementation XTWgRecipe
@end

// One function being printed.
@interface XTWgFunc : NSObject
@property(nonatomic) NSMutableString* vars;
@property(nonatomic) NSMutableString* code;
@property(nonatomic) NSMutableDictionary<NSNumber*, NSString*>* varOf;   // value -> variable
@property(nonatomic) NSMutableDictionary<NSNumber*, XTWgRecipe*>* recipeOf;
@property(nonatomic) NSMutableSet<NSNumber*>* used;
@property(nonatomic, copy, nullable) NSString* retVar;
@property(nonatomic) NSUInteger temps;
@property(nonatomic) BOOL dry;   // the structured walk's dry run: shape only, no text
@end

@implementation XTWgFunc
@end

@interface XTIRParMSL (WGSLState)
@property(nonatomic) XTWgFunc* wf;
@property(nonatomic) NSMutableDictionary<NSString*, NSString*>* wgHelpers;   // callee -> WGSL function name
@property(nonatomic) NSMutableString* wgHelperText;
@property(nonatomic) NSMutableSet<NSString*>* wgWordBufs;                    // buffers of atomic words
@property(nonatomic) NSMutableDictionary<NSNumber*, NSString*>* wgBufName;   // field / -1-global -> buffer name
@end

#import <objc/runtime.h>

@implementation XTIRParMSL (WGSLState)

static char kWf, kWgHelpers, kWgHelperText, kWgWordBufs, kWgBufName;

- (XTWgFunc*)wf { return objc_getAssociatedObject(self, &kWf); }
- (void)setWf:(XTWgFunc*)v { objc_setAssociatedObject(self, &kWf, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)wgHelpers { return objc_getAssociatedObject(self, &kWgHelpers); }
- (void)setWgHelpers:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kWgHelpers, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableString*)wgHelperText { return objc_getAssociatedObject(self, &kWgHelperText); }
- (void)setWgHelperText:(NSMutableString*)v { objc_setAssociatedObject(self, &kWgHelperText, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableSet*)wgWordBufs { return objc_getAssociatedObject(self, &kWgWordBufs); }
- (void)setWgWordBufs:(NSMutableSet*)v { objc_setAssociatedObject(self, &kWgWordBufs, v, OBJC_ASSOCIATION_RETAIN); }
- (NSMutableDictionary*)wgBufName { return objc_getAssociatedObject(self, &kWgBufName); }
- (void)setWgBufName:(NSMutableDictionary*)v { objc_setAssociatedObject(self, &kWgBufName, v, OBJC_ASSOCIATION_RETAIN); }

@end

@implementation XTIRParMSL (WGSL)

// ── values ──────────────────────────────────────────────────────────────────

- (void)wgLine:(NSString*)s
    {
    [self.wf.code appendFormat:@"      %@\n", s];
    }

// A fresh `let` holding expr, so it is computed once: its name.
- (NSString*)wgLet:(NSString*)expr
    {
    NSString* n = [NSString stringWithFormat:@"t%lu", (unsigned long)self.wf.temps++];
    [self wgLine:[NSString stringWithFormat:@"let %@ = %@;", n, expr]];
    return n;
    }

- (void)wgSet:(XTIRInsn*)i to:(NSString*)expr
    {
    [self wgLine:[NSString stringWithFormat:@"%@ = %@;", self.wf.varOf[@(i.result.valueId)], expr]];
    }

// A u32 holding a narrow value, wrapped to type t's form (masked for unsigned,
// sign-extended for signed); anything else unchanged.
// A float to a 32-bit or narrower integer, saturating (LANGUAGE-SPEC 3.1): NaN
// 0 (tested by its bits), the low end by max, and the high end by min where
// the type's maximum is a float (8 and 16 bits); 32 bits, by min to the
// largest float below the end and a select of the maximum from the end up. No
// out-of-range value is ever converted. As the port.
- (NSString*)wgFpToInt:(XTIRType*)rt value:(NSString*)a signed:(BOOL)sgn
    {
    NSUInteger w = rt.byteWidth;
    NSString* lo = sgn ? (w == 1 ? @"-128.0" : w == 2 ? @"-32768.0" : @"-2147483648.0") : @"0.0";
    NSString* t = [NSString stringWithFormat:@"max(select(%@, 0.0, (bitcast<u32>(%@) & 0x7fffffffu) > 0x7f800000u), %@)", a, a, lo];
    if (w <= 2)
        {
        NSString* hi = sgn ? (w == 1 ? @"127.0" : @"32767.0") : (w == 1 ? @"255.0" : @"65535.0");
        return [self wgCanon:[NSString stringWithFormat:sgn ? @"u32(i32(min(%@, %@)))" : @"u32(min(%@, %@))", t, hi] type:rt];
        }
    if (sgn)
        return [NSString stringWithFormat:@"u32(select(i32(min(%@, 2147483520.0)), 2147483647i, %@ >= 2147483648.0))", t, a];
    return [NSString stringWithFormat:@"select(u32(min(%@, 4294967040.0)), 4294967295u, %@ >= 4294967296.0)", t, a];
    }

- (NSString*)wgCanon:(NSString*)v type:(XTIRType*)t
    {
    uint32_t bits = wgNarrowBits(t);
    if (!bits)
        return v;
    if (t.kind == XTIRTypeKindU8 || t.kind == XTIRTypeKindU16)
        return [NSString stringWithFormat:@"((%@) & 0x%xu)", v, (1u << bits) - 1];
    return [NSString stringWithFormat:@"u32(i32((%@) << %uu) >> %uu)", v, 32 - bits, 32 - bits];
    }

- (NSString*)wgU32Lit:(uint32_t)v
    {
    return [NSString stringWithFormat:@"%uu", v];
    }

// An operand's value as a WGSL expression, as type `want` for an immediate; nil when it cannot be.
- (nullable NSString*)wgValue:(XTIROperand*)op type:(nullable XTIRType*)want
    {
    switch (op.kind)
        {
        case XTIROperandKindUse:
            return self.wf.varOf[@(op.valueId)];
        case XTIROperandKindImmI:
            {
            if (!want)
                return nil;
            if (want.kind == XTIRTypeKindBool)
                return op.intValue ? @"true" : @"false";
            if (wgIsFloat(want) || !wgType(want))
                return nil;
            int64_t iv = op.intValue;
            if (wgWide(want))
                return [NSString stringWithFormat:@"vec2<u32>(%uu, %uu)", (uint32_t)(uint64_t)iv,
                                                  (uint32_t)((uint64_t)iv >> 32)];
            uint32_t nb = wgNarrowBits(want);
            if (nb)
                {
                uint64_t mask = (1ull << nb) - 1;
                iv = (int64_t)((uint64_t)iv & mask);
                if (wgSigned(want) && (iv >> (nb - 1)) & 1)
                    iv = iv - (int64_t)(1ull << nb);
                }
            return [self wgU32Lit:(uint32_t)iv];
            }
        case XTIROperandKindImmF:
            {
            if (want.kind != XTIRTypeKindF32)
                return nil;
            uint64_t raw = op.floatRawBytes;
            double d;
            memcpy(&d, &raw, sizeof d);
            float f = (float)d;
            uint32_t bits;
            memcpy(&bits, &f, sizeof bits);
            return [NSString stringWithFormat:@"bitcast<f32>(%uu)", bits];
            }
        default:
            return nil;
        }
    }

// v, the value of o, as 1 or 0 of type t where o is a bool, by WGSL's
// conversion; else v. nil for a 64-bit t (a pair of words). As the port.
- (nullable NSString*)wgBoolInt:(XTIROperand*)o value:(nullable NSString*)v type:(XTIRType*)t
    {
    if (!v || o.kind != XTIROperandKindUse || [self typeOf:o.valueId].kind != XTIRTypeKindBool)
        return v;
    if (wgWide(t) || !wgType(t) || t.kind == XTIRTypeKindBool)
        return nil;
    return [NSString stringWithFormat:@"%@(%@)", wgType(t), v];
    }

// ── instructions ────────────────────────────────────────────────────────────

- (BOOL)wgBinary:(XTIRInsn*)i
    {
    XTIRType* t = i.result.type;
    NSString* a = [self wgValue:i.operands[0] type:t];
    NSString* b = [self wgValue:i.operands[1] type:t];
    if (!a || !b || !wgType(t))
        return NO;
    // A bool operand of integer arithmetic (a `(u8)` of a comparison is
    // dropped, a Bool being a byte): 1 or 0 first, by WGSL's conversion; a
    // 64-bit one (a pair of words) is refused. As the port.
    if (t.kind != XTIRTypeKindBool)
        {
        BOOL b0 = i.operands[0].kind == XTIROperandKindUse && [self typeOf:i.operands[0].valueId].kind == XTIRTypeKindBool;
        BOOL b1 = i.operands[1].kind == XTIROperandKindUse && [self typeOf:i.operands[1].valueId].kind == XTIRTypeKindBool;
        if ((b0 || b1) && wgWide(t))
            return NO;
        if (b0)
            a = [NSString stringWithFormat:@"%@(%@)", wgType(t), a];
        if (b1)
            b = [NSString stringWithFormat:@"%@(%@)", wgType(t), b];
        }
    if (wgWide(t))
        {
        // A shift's count may be 32-bit: its low word either way.
        XTIRType* ct = i.operands[1].kind == XTIROperandKindUse ? [self typeOf:i.operands[1].valueId] : t;
        NSString* cnt = wgWide(ct) ? [NSString stringWithFormat:@"%@.x", b] : b;
        if (!wgWide(ct) && i.operands[1].kind == XTIROperandKindUse)
            b = [self wgValue:i.operands[1] type:ct];
        NSString* e = nil;
        switch (i.opcode)
            {
            case XTIROpAdd: e = [NSString stringWithFormat:@"xc_add64(%@, %@)", a, b]; break;
            case XTIROpSub: e = [NSString stringWithFormat:@"xc_sub64(%@, %@)", a, b]; break;
            case XTIROpMul: e = [NSString stringWithFormat:@"xc_mul64(%@, %@)", a, b]; break;
            case XTIROpAnd: e = [NSString stringWithFormat:@"(%@ & %@)", a, b]; break;
            case XTIROpOr: e = [NSString stringWithFormat:@"(%@ | %@)", a, b]; break;
            case XTIROpXor: e = [NSString stringWithFormat:@"(%@ ^ %@)", a, b]; break;
            case XTIROpShl: e = [NSString stringWithFormat:@"xc_shl64(%@, %@)", a, cnt]; break;
            case XTIROpLShr: e = [NSString stringWithFormat:@"xc_lshr64(%@, %@)", a, cnt]; break;
            case XTIROpAShr: e = [NSString stringWithFormat:@"xc_ashr64(%@, %@)", a, cnt]; break;
            case XTIROpUDiv: e = [NSString stringWithFormat:@"xc_udiv64(%@, %@)", a, b]; break;
            case XTIROpURem: e = [NSString stringWithFormat:@"xc_urem64(%@, %@)", a, b]; break;
            case XTIROpSDiv: e = [NSString stringWithFormat:@"xc_sdiv64(%@, %@)", a, b]; break;
            case XTIROpSRem: e = [NSString stringWithFormat:@"xc_srem64(%@, %@)", a, b]; break;
            default:
                return NO;
            }
        [self wgSet:i to:e];
        return YES;
        }
    if (t.kind == XTIRTypeKindF32 && [XTIRParMSL keepSubnormals]
        && (i.opcode == XTIROpFAdd || i.opcode == XTIROpFSub || i.opcode == XTIROpFMul || i.opcode == XTIROpFDiv))
        {
        // A block that keeps subnormals (setKeepSubnormals:): ParSoftFloat.xc's.
        NSString* h = [self wgHelperName:i.opcode == XTIROpFAdd ? @"xcFaddRn" : i.opcode == XTIROpFSub ? @"xcFsubRn"
                                       : i.opcode == XTIROpFMul ? @"xcFmulRn" : @"xcFdivRn"];
        if (!h)
            {
            [self because:@"it computes in bf16 or another pack whose values reach below float's normal range, and "
                          @"its GPU version has no float arithmetic that keeps them"];
            return NO;
            }
        [self wgSet:i to:[NSString stringWithFormat:@"%@(%@, %@)", h, a, b]];
        return YES;
        }
    if (t.kind == XTIRTypeKindF32)
        {
        NSString* op = nil;
        switch (i.opcode)
            {
            case XTIROpFAdd: op = @"+"; break;
            case XTIROpFSub: op = @"-"; break;
            case XTIROpFMul: op = @"*"; break;
            case XTIROpFDiv:
                if (!self.fast)
                    {
                    // Correctly rounded in integer arithmetic (ParSoftFloat.xc):
                    // a WebGPU device's own division is allowed 2.5 ulp.
                    NSString* h = [self wgHelperName:@"xcFdivRn"];
                    if (!h)
                        {
                        [self because:@"it divides floats, which a WebGPU device does not round exactly, and the "
                                      @"block's goal is accuracy"];
                        return NO;
                        }
                    [self wgSet:i to:[NSString stringWithFormat:@"%@(%@, %@)", h, a, b]];
                    return YES;
                    }
                op = @"/";
                break;
            default: return NO;
            }
        // An accuracy block's product, sum and difference through an integer
        // OR with a 0 the shader compiler cannot see: WGSL lets it contract
        // a*b + c into an FMA, and a browser's compiler reassociates float
        // operations too (Metal's fast math regrouped a reduction's running
        // sum, #967), so only an integer operation keeps each one rounded on
        // its own, in source order. As the port.
        if ((i.opcode == XTIROpFMul || i.opcode == XTIROpFAdd || i.opcode == XTIROpFSub) && !self.fast)
            [self wgSet:i to:[NSString stringWithFormat:@"bitcast<f32>(bitcast<u32>(%@ %@ %@) | xc_zero)", a, op, b]];
        else
            [self wgSet:i to:[NSString stringWithFormat:@"(%@ %@ %@)", a, op, b]];
        return YES;
        }
    if (t.kind == XTIRTypeKindBool)
        {
        NSString* op = i.opcode == XTIROpAnd ? @"&" : i.opcode == XTIROpOr ? @"|" : i.opcode == XTIROpXor ? @"!=" : nil;
        if (!op)
            return NO;
        [self wgSet:i to:[NSString stringWithFormat:@"(%@ %@ %@)", a, op, b]];
        return YES;
        }
    // A narrow operand is held in its own type's form; an operation of the
    // other signedness rereads its bits that way first.
    uint32_t nb = wgNarrowBits(t);
    BOOL wantsUnsigned = i.opcode == XTIROpUDiv || i.opcode == XTIROpURem || i.opcode == XTIROpLShr;
    BOOL wantsSigned = i.opcode == XTIROpSDiv || i.opcode == XTIROpSRem || i.opcode == XTIROpAShr;
    if (nb)
        {
        XTIRType* as = nil;
        if (wantsUnsigned && wgSigned(t))
            as = nb == 8 ? [XTIRType u8Type] : [XTIRType u16Type];
        else if (wantsSigned && !wgSigned(t))
            as = nb == 8 ? [XTIRType i8Type] : [XTIRType i16Type];
        if (as)
            {
            a = [self wgCanon:a type:as];
            if (i.opcode != XTIROpLShr && i.opcode != XTIROpAShr)
                b = [self wgCanon:b type:as];
            }
        }
    NSString* e = nil;
    switch (i.opcode)
        {
        case XTIROpAdd: e = [NSString stringWithFormat:@"(%@ + %@)", a, b]; break;
        case XTIROpSub: e = [NSString stringWithFormat:@"(%@ - %@)", a, b]; break;
        case XTIROpMul: e = [NSString stringWithFormat:@"(%@ * %@)", a, b]; break;
        case XTIROpUDiv: e = [NSString stringWithFormat:@"(%@ / %@)", a, b]; break;
        case XTIROpURem: e = [NSString stringWithFormat:@"(%@ %% %@)", a, b]; break;
        case XTIROpSDiv: e = [NSString stringWithFormat:@"u32(i32(%@) / i32(%@))", a, b]; break;
        case XTIROpSRem: e = [NSString stringWithFormat:@"u32(i32(%@) %% i32(%@))", a, b]; break;
        case XTIROpAnd: e = [NSString stringWithFormat:@"(%@ & %@)", a, b]; break;
        case XTIROpOr: e = [NSString stringWithFormat:@"(%@ | %@)", a, b]; break;
        case XTIROpXor: e = [NSString stringWithFormat:@"(%@ ^ %@)", a, b]; break;
        case XTIROpShl: e = [NSString stringWithFormat:@"(%@ << (%@ & 31u))", a, b]; break;
        case XTIROpLShr: e = [NSString stringWithFormat:@"(%@ >> (%@ & 31u))", a, b]; break;
        case XTIROpAShr: e = [NSString stringWithFormat:@"u32(i32(%@) >> (%@ & 31u))", a, b]; break;
        default: return NO;
        }
    [self wgSet:i to:[self wgCanon:e type:t]];
    return YES;
    }

- (BOOL)wgCompare:(XTIRInsn*)i
    {
    XTIRType* t = [self typeOf:i.operands[0].kind == XTIROperandKindUse ? i.operands[0].valueId
                                                                        : i.operands[1].valueId];
    if (!t)
        return NO;
    int bk = XTIRParBoolImmCompare(i, t);
    if (bk >= 0)
        {
        [self wgSet:i to:bk ? @"true" : @"false"];
        return YES;
        }
    // A bool compared with an integer, or by order: its 0 or 1, as the port.
    XTIRType* bt = XTIRParBoolCompareType(i, i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : nil,
                                          i.operands[1].kind == XTIROperandKindUse ? [self typeOf:i.operands[1].valueId] : nil);
    if (bt)
        t = bt;
    NSString* a = [self wgValue:i.operands[0] type:t];
    NSString* b = [self wgValue:i.operands[1] type:t];
    if (bt)
        {
        a = [self wgBoolInt:i.operands[0] value:a type:t];
        b = [self wgBoolInt:i.operands[1] value:b type:t];
        }
    if (!a || !b)
        return NO;
    NSString* e = nil;
    if (i.opcode == XTIROpFCmp)
        {
        static NSString* const fops[] = { @"==", @"!=", @"<", @">", @"<=", @">=" };
        if (i.predicate > XTIRFCmpOGE || t.kind != XTIRTypeKindF32)
            return NO;
        e = [NSString stringWithFormat:@"(%@ %@ %@)", a, fops[i.predicate], b];
        if ([XTIRParMSL keepSubnormals])
            {
            // > and >= are < and <= the other way round.
            static NSString* const sops[] = { @"xcFeqRn", @"xcFneRn", @"xcFltRn", @"xcFltRn", @"xcFleRn", @"xcFleRn" };
            NSString* h = [self wgHelperName:sops[i.predicate]];
            if (!h)
                {
                [self because:@"it computes in bf16 or another pack whose values reach below float's normal range, "
                              @"and its GPU version has no float comparison that keeps them"];
                return NO;
                }
            BOOL swap = i.predicate == XTIRFCmpOGT || i.predicate == XTIRFCmpOGE;
            e = [NSString stringWithFormat:@"%@(%@, %@)", h, swap ? b : a, swap ? a : b];
            }
        }
    else if (wgWide(t))
        {
        switch (i.predicate)
            {
            case XTIRICmpEQ: e = [NSString stringWithFormat:@"all(%@ == %@)", a, b]; break;
            case XTIRICmpNE: e = [NSString stringWithFormat:@"any(%@ != %@)", a, b]; break;
            case XTIRICmpSLT: e = [NSString stringWithFormat:@"xc_slt64(%@, %@)", a, b]; break;
            case XTIRICmpSGT: e = [NSString stringWithFormat:@"xc_slt64(%@, %@)", b, a]; break;
            case XTIRICmpSLE: e = [NSString stringWithFormat:@"!xc_slt64(%@, %@)", b, a]; break;
            case XTIRICmpSGE: e = [NSString stringWithFormat:@"!xc_slt64(%@, %@)", a, b]; break;
            case XTIRICmpULT: e = [NSString stringWithFormat:@"xc_ult64(%@, %@)", a, b]; break;
            case XTIRICmpUGT: e = [NSString stringWithFormat:@"xc_ult64(%@, %@)", b, a]; break;
            case XTIRICmpULE: e = [NSString stringWithFormat:@"!xc_ult64(%@, %@)", b, a]; break;
            case XTIRICmpUGE: e = [NSString stringWithFormat:@"!xc_ult64(%@, %@)", a, b]; break;
            default: return NO;
            }
        }
    else if (t.kind == XTIRTypeKindBool)
        {
        if (i.predicate == XTIRICmpEQ)
            e = [NSString stringWithFormat:@"(%@ == %@)", a, b];
        else if (i.predicate == XTIRICmpNE)
            e = [NSString stringWithFormat:@"(%@ != %@)", a, b];
        else
            return NO;
        }
    else
        {
        static NSString* const iops[] = { @"==", @"!=", @"<", @">", @"<=", @">=", @"<", @">", @"<=", @">=" };
        if (i.predicate > XTIRICmpUGE)
            return NO;
        BOOL s = i.predicate >= XTIRICmpSLT && i.predicate <= XTIRICmpSGE;
        e = s ? [NSString stringWithFormat:@"(i32(%@) %@ i32(%@))", a, iops[i.predicate], b]
              : [NSString stringWithFormat:@"(%@ %@ %@)", a, iops[i.predicate], b];
        }
    [self wgSet:i to:e];
    return YES;
    }

- (BOOL)wgConvert:(XTIRInsn*)i
    {
    XTIRType* rt = i.result.type;
    XTIRType* st = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : rt;
    NSString* a = [self wgValue:i.operands[0] type:st];
    if (!a || !wgType(rt) || !wgType(st))
        return NO;
    NSString* v = nil;
    if (st.kind == XTIRTypeKindBool && rt.kind != XTIRTypeKindBool)
        {
        if (wgIsFloat(rt))
            return NO;
        v = wgWide(rt) ? [NSString stringWithFormat:@"vec2<u32>(select(0u, 1u, %@), 0u)", a]
                       : [NSString stringWithFormat:@"select(0u, 1u, %@)", a];
        }
    else if (rt.kind == XTIRTypeKindBool)
        {
        if (st.kind == XTIRTypeKindBool)
            v = a;
        else if (wgIsFloat(st))
            return NO;
        else
            v = wgWide(st) ? [NSString stringWithFormat:@"any(%@ != vec2<u32>(0u, 0u))", a]
                           : [NSString stringWithFormat:@"(%@ != 0u)", a];
        }
    else if (wgIsFloat(st) || wgIsFloat(rt))
        {
        // 64-bit integers and floats convert through the helpers: rounded to
        // nearest even, and saturating (NaN to 0), as the 32-bit forms do.
        if (wgWide(st) && wgIsFloat(rt))
            {
            BOOL sg = i.opcode == XTIROpSIToFp || (i.opcode == XTIROpCopy && wgSigned(st));
            [self wgSet:i to:[NSString stringWithFormat:sg ? @"xc_s64tof32(%@)" : @"xc_u64tof32(%@)", a]];
            return YES;
            }
        if (wgIsFloat(st) && wgWide(rt))
            {
            BOOL sg = i.opcode == XTIROpFpToSI || (i.opcode == XTIROpCopy && wgSigned(rt));
            [self wgSet:i to:[NSString stringWithFormat:sg ? @"xc_f32tos64(%@)" : @"xc_f32tou64(%@)", a]];
            return YES;
            }
        switch (i.opcode)
            {
            case XTIROpCopy:
            case XTIROpSIToFp: case XTIROpUIToFp: case XTIROpFpToSI: case XTIROpFpToUI:
                {
                if (wgIsFloat(st) && wgIsFloat(rt))
                    v = a;
                else if (wgIsFloat(rt))
                    {
                    BOOL s = i.opcode == XTIROpSIToFp || (i.opcode == XTIROpCopy && wgSigned(st));
                    v = s ? [NSString stringWithFormat:@"f32(i32(%@))", a] : [NSString stringWithFormat:@"f32(%@)", a];
                    }
                else
                    {
                    BOOL s = i.opcode == XTIROpFpToSI || (i.opcode == XTIROpCopy && wgSigned(rt));
                    // A conversion float-range proved in range (`unchecked`)
                    // is the plain one, as on the CPU. As the port.
                    if (i.opcode != XTIROpCopy && !(i.predicate == XTIRConvUnchecked))
                        v = [self wgFpToInt:rt value:a signed:s];
                    else
                        v = [self wgCanon:s ? [NSString stringWithFormat:@"u32(i32(%@))", a]
                                            : [NSString stringWithFormat:@"u32(%@)", a]
                                     type:rt];
                    }
                break;
                }
            default:
                return NO;
            }
        }
    else
        {
        // Integers: the source with the extension the opcode asks for, at the
        // result's width, then wrapped to a narrow result.
        switch (i.opcode)
            {
            case XTIROpZExt: case XTIROpSExt: case XTIROpTrunc: case XTIROpCopy:
                {
                uint32_t sb = wgNarrowBits(st);
                BOOL extSigned = i.opcode == XTIROpSExt || (i.opcode != XTIROpZExt && wgSigned(st));
                NSString* x = a;
                if (sb && extSigned != wgSigned(st))
                    {
                    XTIRType* as = extSigned ? (sb == 8 ? [XTIRType i8Type] : [XTIRType i16Type])
                                             : (sb == 8 ? [XTIRType u8Type] : [XTIRType u16Type]);
                    x = [self wgCanon:x type:as];
                    }
                if (wgWide(st) && !wgWide(rt))
                    x = [NSString stringWithFormat:@"%@.x", x];
                else if (!wgWide(st) && wgWide(rt))
                    x = extSigned ? [NSString stringWithFormat:@"xc_sext64(%@)", x]
                                  : [NSString stringWithFormat:@"vec2<u32>(%@, 0u)", x];
                v = [self wgCanon:x type:rt];
                break;
                }
            default:
                return NO;
            }
        }
    [self wgSet:i to:v];
    return YES;
    }

- (BOOL)wgIsMaths:(NSString*)callee
    {
    NSString* m = wgBareName(callee);
    return [@[ @"sqrt", @"sin", @"cos", @"exp", @"ln", @"log", @"pow", @"floor", @"fma", @"abs", @"fabs", @"min",
               @"max" ] containsObject:m];
    }

// A maths call's WGSL built-in, or nil when it has none here (or none that
// is exact, for an accuracy block). Integer min/max/abs are on i32 or u32.
- (nullable NSString*)wgMaths:(NSString*)callee type:(XTIRType*)t args:(NSArray<NSString*>*)args
    {
    NSString* m = wgBareName(callee);
    BOOL f = t.kind == XTIRTypeKindF32;
    if (!f && (wgWide(t) || !wgType(t) || t.kind == XTIRTypeKindBool))
        return nil;
    NSString* j = [args componentsJoinedByString:@", "];
    BOOL s = !f && wgSigned(t);
    NSString* (^sgn)(NSString*) = ^NSString*(NSString* fn) {
      NSMutableArray* ia = [NSMutableArray array];
      for (NSString* x in args)
          [ia addObject:[NSString stringWithFormat:@"i32(%@)", x]];
      return [self wgCanon:[NSString stringWithFormat:@"u32(%@(%@))", fn, [ia componentsJoinedByString:@", "]] type:t];
    };
    if ([m isEqualToString:@"floor"])
        return f ? [NSString stringWithFormat:@"floor(%@)", j] : nil;
    if ([m isEqualToString:@"abs"] || [m isEqualToString:@"fabs"])
        return f ? [NSString stringWithFormat:@"abs(%@)", j] : s ? sgn(@"abs") : nil;
    if ([m isEqualToString:@"min"])
        return f ? [NSString stringWithFormat:@"min(%@)", j] : s ? sgn(@"min") : [NSString stringWithFormat:@"min(%@)", j];
    if ([m isEqualToString:@"max"])
        return f ? [NSString stringWithFormat:@"max(%@)", j] : s ? sgn(@"max") : [NSString stringWithFormat:@"max(%@)", j];
    if (!self.fast && f && [m isEqualToString:@"sqrt"])
        {
        NSString* h = [self wgHelperName:@"xcFsqrtRn"];
        return h ? [NSString stringWithFormat:@"%@(%@)", h, j] : nil;
        }
    if (!self.fast || !f)
        return nil;
    if ([m isEqualToString:@"sqrt"]) return [NSString stringWithFormat:@"sqrt(%@)", j];
    if ([m isEqualToString:@"sin"]) return [NSString stringWithFormat:@"sin(%@)", j];
    if ([m isEqualToString:@"cos"]) return [NSString stringWithFormat:@"cos(%@)", j];
    if ([m isEqualToString:@"exp"]) return [NSString stringWithFormat:@"exp(%@)", j];
    if ([m isEqualToString:@"ln"] || [m isEqualToString:@"log"]) return [NSString stringWithFormat:@"log(%@)", j];
    if ([m isEqualToString:@"pow"]) return [NSString stringWithFormat:@"pow(%@)", j];
    if ([m isEqualToString:@"fma"]) return [NSString stringWithFormat:@"fma(%@)", j];
    return nil;
    }

// The WGSL name of a function of the program the kernel calls, printing it
// once as a helper; nil (with the reason) when it cannot be printed.
- (nullable NSString*)wgHelperName:(NSString*)callee
    {
    NSString* name = self.wgHelpers[callee];
    if (name)
        return name;
    XTIRFunction* target = nil;
    for (XTIRFunction* g in self.module.functions)
        if ([g.name isEqualToString:callee])
            target = g;
    if (!target)
        return nil;
    XTIRParMSL* h = [XTIRParMSL new];
    h.module = self.module;
    h.fn = target;
    h.helperMode = YES;
    h.fast = self.fast;
    h.wgHelpers = self.wgHelpers;
    h.wgHelperText = self.wgHelperText;
    h.tables = self.tables;
    h.globals = self.globals;
    h.wgBufName = self.wgBufName;
    h.wgWordBufs = self.wgWordBufs;
    name = [NSString stringWithFormat:@"h%lu", (unsigned long)self.wgHelpers.count];
    self.wgHelpers[callee] = name;
    if (![h wgHelperNamed:name])
        {
        [self.wgHelpers removeObjectForKey:callee];
        [self because:[self callFailed:callee helper:h]];
        return nil;
        }
    return name;
    }

- (BOOL)wgCall:(XTIRInsn*)i
    {
    XTIRSymbol* sym = [self.module symbolForId:i.operands[0].symbolId];
    NSString* callee = sym.name;
    if ([callee isEqualToString:@"_xtc_sinit_run"] || [callee hasSuffix:@"$init"])
        return YES;
    // An integer divide by zero: raise the flag word with the site's code; the
    // host reports the error after the dispatch. As the port.
    if ([callee isEqualToString:@"_xt_div_zero"] && self.usesDz && !self.helperMode)
        {
        NSString* code = (i.operands.count > 1 && i.operands[1].kind == XTIROperandKindUse)
                             ? self.dzSites[@(i.operands[1].valueId)] : nil;
        if (!code)
            return NO;
        // The thread's first lowers its site's word to the low 32 bits of its
        // first item (#1926). As the port.
        NSInteger k = [self dzIndexOf:i.operands[1].valueId];
        if (k < 0)
            return NO;
        [self wgLine:[NSString stringWithFormat:@"if (!dzhit) { dzhit = true; atomicMin(&xflag[%ld], lo.x); }", (long)k]];
        return YES;
        }
    XTIRType* rt = i.result.type;
    // Under :goal(accuracy) an accuracy block's exp, ln, pow and tanh are the
    // deterministic routines (#2107).
    if (!self.fast)
        {
        NSString* det = XTIRParDetMathName(callee, rt);
        if (det)
            callee = det;
        }
    BOOL isVoid = !rt || rt.kind == XTIRTypeKindMemory;
    NSMutableArray<NSString*>* args = [NSMutableArray array];
    for (NSUInteger k = 1; k < i.operands.count; k++)
        {
        XTIROperand* o = i.operands[k];
        if (o.kind == XTIROperandKindUse && [self typeOf:o.valueId].kind == XTIRTypeKindMemory)
            continue;
        XTIRType* at = o.kind == XTIROperandKindUse ? [self typeOf:o.valueId] : rt;
        NSString* v = [self wgValue:o type:at];
        if (!v)
            return NO;
        [args addObject:v];
        }
    // A float's bits and back (ParSoftFloat.xc): WGSL's bit cast.
    // FloatPack.xc's the same.
    if (([callee isEqualToString:@"xcF32Bits"] || [callee isEqualToString:@"xcF32FromBits"]
         || [callee isEqualToString:@"_xt_fpk_bits"] || [callee isEqualToString:@"_xt_fpk_float"]) && args.count == 1)
        {
        BOOL toBits = [callee isEqualToString:@"xcF32Bits"] || [callee isEqualToString:@"_xt_fpk_bits"];
        [self wgSet:i to:[NSString stringWithFormat:toBits ? @"bitcast<u32>(%@)" : @"bitcast<f32>(%@)", args[0]]];
        return YES;
        }
    if ([self wgIsMaths:callee])
        {
        if (isVoid || !args.count)
            return NO;
        NSString* e = [self wgMaths:callee type:rt args:args];
        if (!e)
            {
            [self because:[NSString stringWithFormat:@"it calls %@, which a WebGPU device has only in an "
                                                     @"approximate form, and the block's goal is accuracy",
                                                     wgShownName(callee)]];
            return NO;
            }
        [self wgSet:i to:e];
        return YES;
        }
    // A function of the program: printed once, as a WGSL function.
    NSString* name = [self wgHelperName:callee];
    if (!name)
        return NO;
    NSString* call = [NSString stringWithFormat:@"%@(%@)", name, [args componentsJoinedByString:@", "]];
    if (isVoid)
        [self wgLine:[call stringByAppendingString:@";"]];
    else
        [self wgSet:i to:call];
    return YES;
    }

// The u32 index and bit shift of a narrow element in its word, as lets.
- (BOOL)wgWord:(XTWgRecipe*)r word:(NSString* _Nonnull* _Nonnull)word shift:(NSString* _Nonnull* _Nonnull)shift
    {
    uint32_t n = wgNarrowBytes(r.pointee);
    if (!n || !r.index)
        return NO;
    *word = [self wgLet:[NSString stringWithFormat:@"%@ >> %uu", r.index, n == 1 ? 2 : 1]];
    *shift = [self wgLet:[NSString stringWithFormat:@"(%@ & %uu) << %uu", r.index, n == 1 ? 3 : 1, n == 1 ? 3 : 4]];
    return YES;
    }

- (nullable NSString*)wgNarrowFrom:(NSString*)word shift:(NSString*)shift type:(XTIRType*)t
    {
    NSString* v = [NSString stringWithFormat:@"(%@ >> %@)", word, shift];
    if (t.kind == XTIRTypeKindBool)
        return [NSString stringWithFormat:@"((%@ & 0xffu) != 0u)", v];
    if (wgSigned(t))
        return [self wgCanon:v type:t];
    return [NSString stringWithFormat:@"(%@ & 0x%xu)", v, (1u << wgNarrowBits(t)) - 1];
    }

- (nullable NSString*)wgAccess:(XTWgRecipe*)r
    {
    if (!r.index)
        return [r.base hasPrefix:@"f"] ? r.base : [NSString stringWithFormat:@"%@[0]", r.base];
    return [NSString stringWithFormat:@"%@[%@]", r.base, r.index];
    }

// An array reduction's array fits a workgroup copy: at most 16 KB of 32-bit
// elements, as on the other GPUs (#143). As the port's wgArrTg.
static BOOL wgArrTg(NSString* w)
    {
    return w.length > 2 && XTParArrElems(w) * 4 <= 16384;
    }

// The atomic that folds a value into an element for an operator.
static NSString* wgArrFn(unichar c)
    {
    return c == '+' ? @"atomicAdd" : c == '|' ? @"atomicOr" : c == '&' ? @"atomicAnd" : @"atomicXor";
    }

// Whether field k's array reduction compares as signed: a min or max over
// i32 (#143), whose atomics are atomic<i32>. As the port's wgArrSigned.
- (BOOL)wgArrSigned:(NSInteger)k
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    return w.length > 2 && [w characterAtIndex:0] == 'm'
           && self.objLayout.fields[(NSUInteger)k].type.pointeeType.kind == XTIRTypeKindI32;
    }

// The same for a binding's name `xc_arr<k>`.
- (BOOL)wgArrSignedBase:(NSString*)base
    {
    if (![base hasPrefix:@"xc_arr"])
        return NO;
    return [self wgArrSigned:[base substringFromIndex:6].integerValue];
    }

// The same by the reduction's word: + | & ^, min or max (#143). As the port's
// wgArrFnW.
static NSString* wgArrFnW(NSString* w)
    {
    if (w.length > 2 && [w characterAtIndex:0] == 'm')
        return [w characterAtIndex:1] == 'i' ? @"atomicMin" : @"atomicMax";
    return wgArrFn([w characterAtIndex:0]);
    }

// An update a[k] = a[k] op x of an array reduction (arrMatch: has just
// matched it, #143): one atomic on the workgroup's copy of the array, or on
// the array itself. As the port's wgArrStore.
- (BOOL)wgArrayStore:(XTIRInsn*)st field:(NSInteger)k x:(XTIROperand*)xo
    {
    NSString* w = [XTIRParMSL arrayReductionOf:(NSUInteger)k];
    XTIROperand* a = st.operands[0];
    if (!w.length || a.kind != XTIROperandKindUse)
        return NO;
    XTWgRecipe* r = self.wf.recipeOf[@(a.valueId)];
    if (!r)
        return NO;
    NSString* x = [self wgValue:xo type:r.pointee];
    if (!x)
        return NO;
    NSString* idx = r.index ?: @"0u";
    NSString* base = wgArrTg(w) ? [NSString stringWithFormat:@"xc_tg%ld", (long)k] : r.base;
    if ([self wgArrSigned:k])
        x = [NSString stringWithFormat:@"bitcast<i32>(%@)", x];
    [self wgLine:[NSString stringWithFormat:@"%@(&%@[%@], %@);", wgArrFnW(w), base, idx, x]];
    return YES;
    }

- (BOOL)wgStatement:(XTIRInsn*)i
    {
    XTIRType* rt = i.result.type;
    // An array reduction's update (arrayCheck, #143): its load and operation
    // print as nothing, its store as one atomic.
    if (!self.helperMode && self.arrSkip)
        {
        if (i.result && [self.arrSkip containsObject:@(i.result.valueId)])
            return YES;
        NSInteger fk = 0;
        XTIRValueId ldv = 0, binv = 0;
        XTIROperand* x = nil;
        if (i.opcode == XTIROpStore && ([self arrMatch:i field:&fk load:&ldv op:&binv x:&x] || [self arrMinMaxStore:i field:&fk x:&x]))
            return [self wgArrayStore:i field:fk x:x];
        }
    if (i.result && rt.kind != XTIRTypeKindMemory && ![self.wf.used containsObject:@(i.result.valueId)] &&
        i.opcode != XTIROpCall && i.opcode != XTIROpStore)
        return YES;
    switch (i.opcode)
        {
        case XTIROpConst:
            {
            NSString* v = [self wgValue:i.operands[0] type:rt];
            if (!v)
                return NO;
            [self wgSet:i to:v];
            return YES;
            }
        case XTIROpAdd: case XTIROpSub: case XTIROpMul: case XTIROpUDiv: case XTIROpSDiv:
        case XTIROpURem: case XTIROpSRem: case XTIROpAnd: case XTIROpOr: case XTIROpXor:
        case XTIROpShl: case XTIROpLShr: case XTIROpAShr:
        case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv:
            return [self wgBinary:i];
        case XTIROpNot:
            {
            NSString* a = [self wgValue:i.operands[0] type:rt];
            // A bool operand of an integer ~: its 0 or 1 first. As the port.
            if (rt.kind != XTIRTypeKindBool)
                a = [self wgBoolInt:i.operands[0] value:a type:rt];
            if (!a)
                return NO;
            [self wgSet:i to:rt.kind == XTIRTypeKindBool ? [NSString stringWithFormat:@"!%@", a]
                                                         : [self wgCanon:[NSString stringWithFormat:@"~%@", a] type:rt]];
            return YES;
            }
        case XTIROpNeg:
        case XTIROpFNeg:
            {
            NSString* a = [self wgValue:i.operands[0] type:rt];
            if (rt.kind != XTIRTypeKindF32)
                a = [self wgBoolInt:i.operands[0] value:a type:rt];
            if (!a)
                return NO;
            if (rt.kind == XTIRTypeKindF32)
                [self wgSet:i to:[NSString stringWithFormat:@"-%@", a]];
            else if (wgWide(rt))
                [self wgSet:i to:[NSString stringWithFormat:@"xc_sub64(vec2<u32>(0u, 0u), %@)", a]];
            else
                [self wgSet:i to:[self wgCanon:[NSString stringWithFormat:@"(0u - %@)", a] type:rt]];
            return YES;
            }
        case XTIROpFSqrt:
            {
            NSString* a = [self wgValue:i.operands[0] type:rt];
            if (!a || rt.kind != XTIRTypeKindF32)
                return NO;
            if (!self.fast)
                {
                // Correctly rounded in integer arithmetic (ParSoftFloat.xc).
                NSString* h = [self wgHelperName:@"xcFsqrtRn"];
                if (!h)
                    {
                    [self because:@"it takes a square root, which a WebGPU device does not round exactly, and the "
                                  @"block's goal is accuracy"];
                    return NO;
                    }
                [self wgSet:i to:[NSString stringWithFormat:@"%@(%@)", h, a]];
                return YES;
                }
            [self wgSet:i to:[NSString stringWithFormat:@"sqrt(%@)", a]];
            return YES;
            }
        case XTIROpICmp:
        case XTIROpFCmp:
            return [self wgCompare:i];
        case XTIROpZExt: case XTIROpSExt: case XTIROpTrunc: case XTIROpSIToFp: case XTIROpUIToFp:
        case XTIROpFpToSI: case XTIROpFpToUI: case XTIROpCopy:
            return [self wgConvert:i];
        case XTIROpSelect:
            {
            NSString* c = [self wgValue:i.operands[0] type:nil];
            // An integer condition is true when not zero: select() takes a bool
            // only. As the port.
            XTIRType* ct = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : nil;
            if (c && ct && ct.kind != XTIRTypeKindBool)
                c = [NSString stringWithFormat:@"bool(%@)", c];
            NSString* a = [self wgValue:i.operands[1] type:rt];
            NSString* b = [self wgValue:i.operands[2] type:rt];
            if (!c || !a || !b)
                return NO;
            // A bool arm of a Select of bytes: 1 or 0, by WGSL's conversion. As
            // the port.
            if (rt.kind != XTIRTypeKindBool)
                {
                BOOL ba = i.operands[1].kind == XTIROperandKindUse && [self typeOf:i.operands[1].valueId].kind == XTIRTypeKindBool;
                BOOL bb = i.operands[2].kind == XTIROperandKindUse && [self typeOf:i.operands[2].valueId].kind == XTIRTypeKindBool;
                if ((ba || bb) && (wgWide(rt) || !wgType(rt)))
                    return NO;
                if (ba)
                    a = [NSString stringWithFormat:@"%@(%@)", wgType(rt), a];
                if (bb)
                    b = [NSString stringWithFormat:@"%@(%@)", wgType(rt), b];
                }
            [self wgSet:i to:[NSString stringWithFormat:@"select(%@, %@, %@)", b, a, c]];
            return YES;
            }
        case XTIROpFieldAddr:
            {
            NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
            if (k < 0)
                return NO;   // a field of a struct element: not in this cut
            if (self.objLayout.fields[(NSUInteger)k].type.kind == XTIRTypeKindPtr)
                return YES;   // a captured array's slot: only ever loaded, as the buffer
            XTWgRecipe* r = [XTWgRecipe new];
            r.base = wgFieldName((NSUInteger)k);
            r.pointee = self.objLayout.fields[(NSUInteger)k].type;
            self.wf.recipeOf[@(i.result.valueId)] = r;
            return YES;
            }
        case XTIROpElementAddr:
            {
            XTWgRecipe* b = i.operands[0].kind == XTIROperandKindUse ? self.wf.recipeOf[@(i.operands[0].valueId)] : nil;
            if (!b || !rt.pointeeType || [b.base hasPrefix:@"f"])
                return NO;   // an element of a field of the object: not in this cut
            // A work item's array holds one slot per element of its own type:
            // an index by any other width would land elsewhere.
            if ([b.base hasPrefix:@"loc_"] && rt.pointeeType.byteWidth != b.pointee.byteWidth)
                return NO;
            XTIRType* it = i.operands[1].kind == XTIROperandKindUse ? [self typeOf:i.operands[1].valueId]
                                                                    : [XTIRType i64Type];
            NSString* idx = [self wgValue:i.operands[1] type:it];
            if (!idx || wgIsFloat(it) || it.kind == XTIRTypeKindBool || !wgType(it))
                return NO;
            // An element index is a u32: a buffer has fewer than 2^32 elements.
            if (wgWide(it))
                idx = [NSString stringWithFormat:@"%@.x", idx];
            if (b.index)
                idx = [NSString stringWithFormat:@"(%@ + %@)", b.index, idx];
            // In a function variable: the pointer may be used in another block.
            NSString* e = [@"e" stringByAppendingString:[[self name:i.result.valueId] substringFromIndex:1]];
            [self.wf.vars appendFormat:@"  var %@: u32;\n", e];
            [self wgLine:[NSString stringWithFormat:@"%@ = %@;", e, idx]];
            XTWgRecipe* r = [XTWgRecipe new];
            r.base = b.base;
            r.words = b.words;
            r.pointee = rt.pointeeType;
            r.index = e;
            self.wf.recipeOf[@(i.result.valueId)] = r;
            return YES;
            }
        case XTIROpBitcast:
            {
            if (rt.kind == XTIRTypeKindPtr)
                {
                XTWgRecipe* b = i.operands[0].kind == XTIROperandKindUse
                                    ? self.wf.recipeOf[@(i.operands[0].valueId)] : nil;
                if (!b || b.pointee.byteWidth != rt.pointeeType.byteWidth ||
                    ![wgType(b.pointee) isEqualToString:wgType(rt.pointeeType) ?: @""])
                    return NO;
                self.wf.recipeOf[@(i.result.valueId)] = b;
                return YES;
                }
            XTIRType* st = i.operands[0].kind == XTIROperandKindUse ? [self typeOf:i.operands[0].valueId] : rt;
            NSString* a = [self wgValue:i.operands[0] type:st];
            // A bool's byte as an integer: 1 or 0, by WGSL's conversion (a bool
            // has no bits to reinterpret). As the port.
            if (a && st.kind == XTIRTypeKindBool && rt.kind != XTIRTypeKindBool && wgType(rt))
                {
                [self wgSet:i to:[self wgCanon:[NSString stringWithFormat:@"%@(%@)", wgType(rt), a] type:rt]];
                return YES;
                }
            // And an integer's byte as a bool: not zero.
            if (a && rt.kind == XTIRTypeKindBool && st.kind != XTIRTypeKindBool)
                {
                [self wgSet:i to:[NSString stringWithFormat:@"bool(%@)", a]];
                return YES;
                }
            if (!a || st.byteWidth != rt.byteWidth || !wgType(rt) || !wgType(st))
                return NO;
            if ([wgType(st) isEqualToString:wgType(rt)])
                [self wgSet:i to:[self wgCanon:a type:rt]];   // a narrow result in its own form
            else if (st.byteWidth == 4)
                [self wgSet:i to:[NSString stringWithFormat:@"bitcast<%@>(%@)", wgType(rt), a]];
            else
                return NO;
            return YES;
            }
        case XTIROpLoad:
            {
            // An array reduction's array: a binding of its own (#143).
            NSNumber* arr = self.helperMode ? nil : self.arrOf[@(i.result.valueId)];
            if (arr)
                {
                XTWgRecipe* r = [XTWgRecipe new];
                r.base = [NSString stringWithFormat:@"xc_arr%@", arr];
                r.pointee = rt.pointeeType;
                r.words = NO;
                self.wf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            NSNumber* buf = self.bufferOf[@(i.result.valueId)];
            if (buf)
                {
                XTWgRecipe* r = [XTWgRecipe new];
                r.base = self.wgBufName[buf];
                r.pointee = rt.pointeeType;
                r.words = [self.wgWordBufs containsObject:r.base];
                self.wf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            if (rt.kind == XTIRTypeKindPtr)
                return NO;
            if ([self.sinitOf[@(i.operands[0].valueId)] boolValue])
                {
                [self wgSet:i to:[self wgValue:[XTIROperand immIWithType:rt value:2] type:rt]];
                return YES;
                }
            XTWgRecipe* r = self.wf.recipeOf[@(i.operands[0].valueId)];
            if (!r || !wgType(rt) || ![wgType(r.pointee) isEqualToString:wgType(rt)])
                return NO;
            if (r.words)
                {
                NSString* w = nil;
                NSString* sh = nil;
                if (![self wgWord:r word:&w shift:&sh])
                    return NO;
                NSString* word = [self wgLet:[NSString stringWithFormat:@"atomicLoad(&%@[%@])", r.base, w]];
                [self wgSet:i to:[self wgNarrowFrom:word shift:sh type:r.pointee]];
                return YES;
                }
            // A min or max array's element is an atomic (#143): read so.
            if ([r.base hasPrefix:@"xc_arr"])
                [self wgSet:i to:[NSString stringWithFormat:[self wgArrSignedBase:r.base] ? @"bitcast<u32>(atomicLoad(&%@))" : @"atomicLoad(&%@)",
                                                            [self wgAccess:r]]];
            else
                [self wgSet:i to:[self wgAccess:r]];
            return YES;
            }
        case XTIROpStore:
            {
            if (i.operands[0].kind != XTIROperandKindUse)
                return NO;
            // A class's static-init flag: the host ran the init before the
            // block, so the flag reads as done and a store to it changes nothing.
            if ([self.sinitOf[@(i.operands[0].valueId)] boolValue])
                return YES;
            XTWgRecipe* r = self.wf.recipeOf[@(i.operands[0].valueId)];
            if (!r)
                return NO;
            NSString* v = [self wgValue:i.operands[1] type:r.pointee];
            if (!v)
                return NO;
            // A bool value stored to an integer element (a `(u8)b` the
            // lowering leaves as the bool itself): its 0 or 1 as a u32 or i32.
            if (i.operands[1].kind == XTIROperandKindUse && [self typeOf:i.operands[1].valueId].kind == XTIRTypeKindBool
                && r.pointee.kind != XTIRTypeKindBool)
                {
                NSString* it = r.words ? @"u32" : wgType(r.pointee);
                if (!it)
                    return NO;
                v = [NSString stringWithFormat:@"%@(%@)", it, v];
                }
            if (r.words)
                {
                // Clear the element's bits in its word, then set them: two
                // atomic updates, so a neighbour writing the other bytes of the
                // word at the same time keeps its bytes.
                NSString* w = nil;
                NSString* sh = nil;
                if (![self wgWord:r word:&w shift:&sh])
                    return NO;
                uint32_t mask = wgNarrowBytes(r.pointee) == 1 ? 0xff : 0xffff;
                NSString* bits = r.pointee.kind == XTIRTypeKindBool ? [NSString stringWithFormat:@"select(0u, 1u, %@)", v]
                                                                    : [NSString stringWithFormat:@"(%@ & 0x%xu)", v, mask];
                [self wgLine:[NSString stringWithFormat:@"atomicAnd(&%@[%@], ~(0x%xu << %@));", r.base, w, mask, sh]];
                [self wgLine:[NSString stringWithFormat:@"atomicOr(&%@[%@], %@ << %@);", r.base, w, bits, sh]];
                return YES;
                }
            [self wgLine:[NSString stringWithFormat:@"%@ = %@;", [self wgAccess:r], v]];
            return YES;
            }
        case XTIROpCall:
            return [self wgCall:i];
        case XTIROpAddrOf:
            {
            if (self.dzSites[@(i.result.valueId)])
                return YES;
            if (self.sinitOf[@(i.result.valueId)])
                return YES;
            // A work item's own array (declared by wgDeclareValues).
            NSNumber* loc = self.localOf[@(i.result.valueId)];
            if (loc)
                {
                XTWgRecipe* r = [XTWgRecipe new];
                r.base = [NSString stringWithFormat:@"loc_%@", loc];
                r.pointee = rt.pointeeType;
                self.wf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            NSString* tn = self.tableOf[@(i.result.valueId)];
            if (tn)
                {
                XTWgRecipe* r = [XTWgRecipe new];
                r.base = [NSString stringWithFormat:@"tbl_%lu", (unsigned long)[self.tables indexOfObject:tn]];
                r.pointee = rt.pointeeType;
                self.wf.recipeOf[@(i.result.valueId)] = r;
                return YES;
                }
            NSString* g = self.globalOf[@(i.result.valueId)];
            if (!g)
                return NO;
            XTWgRecipe* r = [XTWgRecipe new];
            r.base = self.wgBufName[@(-1 - (NSInteger)[self.globals indexOfObject:g])];
            r.pointee = rt.pointeeType;
            r.words = [self.wgWordBufs containsObject:r.base];
            self.wf.recipeOf[@(i.result.valueId)] = r;
            return YES;
            }
        case XTIROpDbgValue:
            return YES;
        default:
            return NO;
        }
    }

// ── control flow: the dispatch loop ─────────────────────────────────────────

// The phi copies for the edge from -> target, as a parallel copy: every
// incoming value into a let first, then the stores; each conditional on `cond`
// (nil: always), keeping the variable's old value when it does not hold.
- (BOOL)wgEdgeFrom:(XTIRBlock*)from to:(XTIRBlock*)target cond:(nullable NSString*)cond whenTrue:(BOOL)whenTrue
              lets:(NSMutableArray<NSString*>*)lets dsts:(NSMutableArray<NSString*>*)dsts
    {
    for (XTIRInsn* phi in target.phiNodes)
        {
        if (!phi.result || phi.result.type.kind == XTIRTypeKindMemory)
            continue;
        if (phi.result.type.kind == XTIRTypeKindPtr)
            return NO;   // a phi of pointers: not in this cut
        XTIROperand* in = nil;
        for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2)
            if (phi.operands[k].blockRef == from)
                in = phi.operands[k + 1];
        if (!in)
            return NO;
        NSString* v = [self wgValue:in type:phi.result.type];
        NSString* dst = self.wf.varOf[@(phi.result.valueId)];
        if (!v)
            return NO;
        // A bool incoming at a phi of bytes is 1 or 0, by WGSL's conversion; a
        // byte at a bool phi, not zero. As the port.
        XTIRType* it = in.kind == XTIROperandKindUse ? [self typeOf:in.valueId] : nil;
        if (it && (it.kind == XTIRTypeKindBool) != (phi.result.type.kind == XTIRTypeKindBool))
            {
            if (it.kind == XTIRTypeKindBool)
                {
                if (wgWide(phi.result.type) || !wgType(phi.result.type))
                    return NO;
                v = [NSString stringWithFormat:@"%@(%@)", wgType(phi.result.type), v];
                }
            else
                v = [NSString stringWithFormat:@"bool(%@)", v];
            }
        if (!dst)
            continue;
        if (cond)
            v = whenTrue ? [NSString stringWithFormat:@"select(%@, %@, %@)", dst, v, cond]
                         : [NSString stringWithFormat:@"select(%@, %@, %@)", v, dst, cond];
        [lets addObject:[self wgLet:v]];
        [dsts addObject:dst];
        }
    return YES;
    }

- (void)wgStores:(NSArray<NSString*>*)lets dsts:(NSArray<NSString*>*)dsts
    {
    for (NSUInteger k = 0; k < lets.count; k++)
        [self wgLine:[NSString stringWithFormat:@"%@ = %@;", dsts[k], lets[k]]];
    }

// The function's blocks as `loop { switch pc { … } }`, run while `guard`
// (nil: always) holds.
- (BOOL)wgDispatchGuard:(nullable NSString*)guard
    {
    XTWgFunc* f = self.wf;
    [f.code appendString:@"  var pc: u32 = 0u;\n"];
    [f.code appendFormat:@"  loop {\n    if (pc == %uu%@) { break; }\n    switch pc {\n", kWgExit,
                         guard ? [NSString stringWithFormat:@" || !(%@)", guard] : @""];
    for (NSUInteger k = 0; k < self.fn.blocks.count; k++)
        {
        XTIRBlock* b = self.fn.blocks[k];
        [f.code appendFormat:@"    case %luu: {\n", (unsigned long)k];
        for (XTIRInsn* i in b.instructions)
            if (![self wgStatement:i])
                {
                [self because:[self whyFor:i ptx:YES]];
                return NO;
                }
        XTIRInsn* t = b.terminator;
        NSMutableArray<NSString*>* lets = [NSMutableArray array];
        NSMutableArray<NSString*>* dsts = [NSMutableArray array];
        switch (t.opcode)
            {
            case XTIROpBranch:
                if (![self wgEdgeFrom:b to:t.operands[0].blockRef cond:nil whenTrue:YES lets:lets dsts:dsts])
                    return NO;
                [self wgStores:lets dsts:dsts];
                [self wgLine:[NSString stringWithFormat:@"pc = %@u;", self.blockIndex[t.operands[0].blockRef.name]]];
                break;
            case XTIROpCondBranch:
                {
                NSString* c = [self wgValue:t.operands[0] type:nil];
                if (!c)
                    return NO;
                c = [self wgLet:c];
                XTIRBlock* yes = t.operands[1].blockRef;
                XTIRBlock* no = t.operands[2].blockRef;
                if (yes == no)
                    {
                    if (![self wgEdgeFrom:b to:yes cond:nil whenTrue:YES lets:lets dsts:dsts])
                        return NO;
                    }
                else if (![self wgEdgeFrom:b to:yes cond:c whenTrue:YES lets:lets dsts:dsts] ||
                         ![self wgEdgeFrom:b to:no cond:c whenTrue:NO lets:lets dsts:dsts])
                    return NO;
                [self wgStores:lets dsts:dsts];
                [self wgLine:[NSString stringWithFormat:@"pc = select(%@u, %@u, %@);", self.blockIndex[no.name],
                                                        self.blockIndex[yes.name], c]];
                break;
                }
            case XTIROpReturn:
                {
                XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
                XTIRType* rvt = !rv ? nil : rv.kind == XTIROperandKindUse ? [self typeOf:rv.valueId] : self.fn.returnType;
                if (self.helperMode && rvt && rvt.kind != XTIRTypeKindMemory)
                    {
                    NSString* v = [self wgValue:rv type:rvt];
                    if (!v || !f.retVar)
                        return NO;
                    [self wgLine:[NSString stringWithFormat:@"%@ = %@;", f.retVar, v]];
                    }
                [self wgLine:[NSString stringWithFormat:@"pc = %uu;", kWgExit]];
                break;
                }
            // After a divide by zero has raised the flag: this work item stops,
            // as at its end, so the barriers and the reduction still run.
            case XTIROpUnreachable:
                if (!self.usesDz || self.helperMode)
                    return NO;
                [self wgLine:[NSString stringWithFormat:@"pc = %uu;", kWgExit]];
                break;
            default:
                return NO;
            }
        [f.code appendString:@"    }\n"];
        }
    [f.code appendFormat:@"    default: { pc = %uu; }\n    }\n  }\n", kWgExit];
    return YES;
    }

// ── control flow: structured ────────────────────────────────────────────────
// The Metal printer's plan (planStructure) printed as WGSL `loop { }` and
// `if { } else { }`, as the SPIR-V printer does, so a SIMD group's threads
// reconverge after each; values stay in variables and phis copies on their
// edges. A dry walk learns whether the shape fits; any other shape keeps the
// dispatch loop. The body sits in a loop that runs once, so the kernel's
// return is a `break` from anywhere outside its own loops.

- (void)wgStructLine:(NSString*)s
    {
    if (!self.wf.dry)
        [self wgLine:s];
    }

- (BOOL)wgJumpFrom:(NSUInteger)u to:(NSUInteger)v loop:(NSInteger)h exit:(NSInteger)e follow:(NSInteger)fo
    {
    if (!self.wf.dry)
        {
        NSMutableArray<NSString*>* lets = [NSMutableArray array];
        NSMutableArray<NSString*>* dsts = [NSMutableArray array];
        if (![self wgEdgeFrom:self.fn.blocks[u] to:self.fn.blocks[v] cond:nil whenTrue:YES lets:lets dsts:dsts])
            return NO;
        [self wgStores:lets dsts:dsts];
        }
    if ((NSInteger)v == h)
        {
        [self wgStructLine:@"continue;"];
        return YES;
        }
    if ((NSInteger)v == e)
        {
        [self wgStructLine:@"break;"];
        return YES;
        }
    if ((NSInteger)v == fo)
        return YES;
    if (self.loopOf[@(v)])
        return [self wgStructuredLoop:v exit:e follow:fo outerLoop:h];
    if ([self.fwdPreds[v] unsignedIntegerValue] != 1)
        return NO;
    return [self wgStructuredBlock:v loop:h exit:e follow:fo];
    }

- (BOOL)wgStructuredLoop:(NSUInteger)x exit:(NSInteger)oe follow:(NSInteger)of outerLoop:(NSInteger)oh
    {
    if ([self.fwdPreds[x] unsignedIntegerValue] != 1)
        return NO;
    NSUInteger ex = [self.loopExit[@(x)] unsignedIntegerValue];
    if (oh >= 0 && ![self.loopOf[@(oh)] containsIndex:ex] && (NSInteger)ex != oe && (NSInteger)ex != of)
        return NO;
    [self wgStructLine:@"loop {"];
    if (![self wgStructuredBlock:x loop:(NSInteger)x exit:(NSInteger)ex follow:-1])
        return NO;
    [self wgStructLine:@"}"];
    if ((NSInteger)ex == of)
        return YES;
    if ((NSInteger)ex == oh)
        {
        [self wgStructLine:@"continue;"];
        return YES;
        }
    if ((NSInteger)ex == oe)
        {
        [self wgStructLine:@"break;"];
        return YES;
        }
    if (self.loopOf[@(ex)])
        return NO;
    return [self wgStructuredBlock:ex loop:oh exit:oe follow:of];
    }

- (BOOL)wgStructuredBlock:(NSUInteger)x loop:(NSInteger)h exit:(NSInteger)e follow:(NSInteger)fo
    {
    XTWgFunc* f = self.wf;
    XTIRBlock* b = self.fn.blocks[x];
    if (!f.dry)
        for (XTIRInsn* i in b.instructions)
            if (![self wgStatement:i])
                {
                [self because:[self whyFor:i ptx:YES]];
                return NO;
                }
    XTIRInsn* t = b.terminator;
    if (t.opcode == XTIROpReturn)
        {
        if (self.helperMode)
            {
            XTIROperand* rv = t.operands.count ? t.operands[0] : nil;
            XTIRType* rvt = !rv ? nil : rv.kind == XTIROperandKindUse ? [self typeOf:rv.valueId] : self.fn.returnType;
            if (!f.dry)
                {
                if (rvt && rvt.kind != XTIRTypeKindMemory)
                    {
                    NSString* v = [self wgValue:rv type:rvt];
                    if (!v)
                        return NO;
                    [self wgLine:[NSString stringWithFormat:@"return %@;", v]];
                    }
                else
                    [self wgLine:@"return;"];
                }
            return YES;
            }
        // The kernel's work ends: a break from the loop that runs once,
        // which only works from outside any loop of the kernel's own.
        if (h >= 0)
            return NO;
        [self wgStructLine:@"break;"];
        return YES;
        }
    if (t.opcode == XTIROpBranch)
        return [self wgJumpFrom:x to:[self indexOf:t.operands[0].blockRef] loop:h exit:e follow:fo];
    if (t.opcode != XTIROpCondBranch)
        return NO;
    NSUInteger n = self.fn.blocks.count;
    NSInteger j = [self.ipdom[x] integerValue];
    if (j < 0)
        return NO;
    NSInteger join = (j == (NSInteger)n) ? fo : j;
    if (join >= 0 && join != h && join != e && join != fo)
        if (h >= 0 && ![self.loopOf[@(h)] containsIndex:(NSUInteger)join])
            return NO;
    if (!f.dry)
        {
        NSString* c = [self wgValue:t.operands[0] type:nil];
        if (!c)
            return NO;
        [self wgLine:[NSString stringWithFormat:@"if (%@) {", c]];
        }
    if (![self wgJumpFrom:x to:[self indexOf:t.operands[1].blockRef] loop:h exit:e follow:join])
        return NO;
    [self wgStructLine:@"} else {"];
    if (![self wgJumpFrom:x to:[self indexOf:t.operands[2].blockRef] loop:h exit:e follow:join])
        return NO;
    [self wgStructLine:@"}"];
    if (join < 0 || join == fo)
        return YES;
    if (join == h)
        {
        [self wgStructLine:@"continue;"];
        return YES;
        }
    if (join == e)
        {
        [self wgStructLine:@"break;"];
        return YES;
        }
    if (self.loopOf[@(join)])
        return [self wgStructuredLoop:(NSUInteger)join exit:e follow:fo outerLoop:h];
    return [self wgStructuredBlock:(NSUInteger)join loop:h exit:e follow:fo];
    }

- (BOOL)wgStructuredWalk
    {
    return self.loopOf[@0] ? [self wgStructuredLoop:0 exit:-1 follow:-1 outerLoop:-1]
                           : [self wgStructuredBlock:0 loop:-1 exit:-1 follow:-1];
    }

// The function's blocks, structured where their shape allows, else as the
// dispatch loop; run while `guard` (nil: always) holds.
- (BOOL)wgBodyGuard:(nullable NSString*)guard
    {
    XTWgFunc* f = self.wf;
    f.dry = YES;
    BOOL fits = [self planStructure] && [self wgStructuredWalk];
    f.dry = NO;
    if (!fits)
        return [self wgDispatchGuard:guard];
    [self wgLine:@"loop {"];
    if (guard)
        [self wgLine:[NSString stringWithFormat:@"if (!(%@)) { break; }", guard]];
    if (![self wgStructuredWalk])
        return NO;
    [self wgLine:@"break;"];
    [self wgLine:@"}"];
    return YES;
    }

// A variable for every SSA value that is read and is not a pointer or the
// memory token; a type this cut cannot hold fails.
- (BOOL)wgDeclareValues
    {
    // Values are named by their order in the walk, as the Metal printer names
    // them (name:), not by id: the port numbers its values differently.
    self.ordinal = [NSMutableDictionary dictionary];
    NSUInteger ord = 0;
    for (XTIRBlock* b in self.fn.blocks)
        {
        for (XTIRInsn* i in b.phiNodes)
            if (i.result && i.result.type.kind != XTIRTypeKindMemory)
                self.ordinal[@(i.result.valueId)] = @(ord++);
        for (XTIRInsn* i in b.instructions)
            if (i.result && i.result.type.kind != XTIRTypeKindMemory)
                self.ordinal[@(i.result.valueId)] = @(ord++);
        }
    NSMutableSet<NSNumber*>* used = [NSMutableSet set];
    for (XTIRBlock* b in self.fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        if (b.terminator)
            [all addObject:b.terminator];
        for (XTIRInsn* i in all)
            for (XTIROperand* o in i.operands)
                if (o.kind == XTIROperandKindUse)
                    [used addObject:@(o.valueId)];
        }
    self.wf.used = used;
    for (XTIRBlock* b in self.fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:b.phiNodes];
        [all addObjectsFromArray:b.instructions];
        for (XTIRInsn* i in all)
            {
            if (!i.result)
                continue;
            XTIRType* t = i.result.type;
            if (t.kind == XTIRTypeKindMemory || t.kind == XTIRTypeKindPtr || ![used containsObject:@(i.result.valueId)])
                continue;
            NSString* ty = wgType(t);
            if (!ty)
                {
                [self because:t.kind == XTIRTypeKindF64 ? @"it uses a double, which WebGPU does not have"
                                                         : @"it uses a value its WebGPU version cannot hold"];
                return NO;
                }
            NSString* n = [self name:i.result.valueId];
            self.wf.varOf[@(i.result.valueId)] = n;
            [self.wf.vars appendFormat:@"  var %@: %@;\n", n, ty];
            }
        }
    // The work item's own arrays, in the order first met: function-scope
    // arrays, an element a slot of its WGSL type (a narrow one in a u32).
    for (NSNumber* k in [self.localBytes.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        XTIRType* et = self.localElem[k];
        NSString* ty = wgType(et);
        if (!ty || !et.byteWidth)
            {
            [self because:et.kind == XTIRTypeKindF64 ? @"it uses a double, which WebGPU does not have"
                                                      : @"it uses a local value its WebGPU version cannot place"];
            return NO;
            }
        [self.wf.vars appendFormat:@"  var loc_%@: array<%@, %lu>;\n", k, ty,
                                   (unsigned long)(self.localBytes[k].unsignedIntegerValue / et.byteWidth)];
        }
    return YES;
    }

- (XTWgFunc*)wgNewFunc
    {
    XTWgFunc* f = [XTWgFunc new];
    f.vars = [NSMutableString string];
    f.code = [NSMutableString string];
    f.varOf = [NSMutableDictionary dictionary];
    f.recipeOf = [NSMutableDictionary dictionary];
    return f;
    }

- (void)wgResetAnalysis
    {
    self.def = [NSMutableDictionary dictionary];
    self.space = [NSMutableDictionary dictionary];
    self.bufferOf = [NSMutableDictionary dictionary];
    self.bufferFields = [NSMutableIndexSet indexSet];
    self.reductionFields = [NSMutableIndexSet indexSet];
    self.blockIndex = [NSMutableDictionary dictionary];
    if (!self.globals)
        self.globals = [NSMutableArray array];
    self.globalOf = [NSMutableDictionary dictionary];
    }

// A helper the kernel calls, printed into wgHelperText as `fn name(…)`.
- (BOOL)wgHelperNamed:(NSString*)name
    {
    [self wgResetAnalysis];
    if (![self analyse])
        return NO;
    NSUInteger bi = 0;
    for (XTIRBlock* b in self.fn.blocks)
        self.blockIndex[b.name] = @(bi++);
    XTIRType* rt = self.fn.returnType;
    BOOL isVoid = !rt || rt.kind == XTIRTypeKindVoid || rt.kind == XTIRTypeKindMemory;
    NSString* ret = isVoid ? nil : wgType(rt);
    if (!isVoid && !ret)
        return NO;
    self.wf = [self wgNewFunc];
    NSMutableArray<NSString*>* params = [NSMutableArray array];
    for (NSUInteger k = 0; k + 1 < self.fn.paramTypes.count; k++)
        {
        NSString* t = wgType(self.fn.paramTypes[k]);
        if (!t)
            return NO;
        [params addObject:[NSString stringWithFormat:@"p%lu: %@", (unsigned long)k, t]];
        // Parameter n is value n, read as the parameter itself (never written).
        self.wf.varOf[@(k)] = [NSString stringWithFormat:@"p%lu", (unsigned long)k];
        }
    if (![self wgDeclareValues])
        return NO;
    if (!isVoid)
        {
        self.wf.retVar = @"ret";
        [self.wf.vars appendFormat:@"  var ret: %@;\n", ret];
        }
    if (![self wgBodyGuard:nil])
        return NO;
    [self.wgHelperText appendFormat:@"fn %@(%@)%@ {\n%@%@%@}\n", name, [params componentsJoinedByString:@", "],
                                    isVoid ? @"" : [NSString stringWithFormat:@" -> %@", ret], self.wf.vars,
                                    self.wf.code, isVoid ? @"" : @"  return ret;\n"];
    return YES;
    }

// A field of the object, read from its bytes (binding 0, array<u32>) at byte
// offset `off`: a WGSL expression of the field's type, or nil.
- (nullable NSString*)wgFieldFrom:(uint32_t)off type:(XTIRType*)t
    {
    uint32_t w = off >> 2;
    if (wgNarrowBytes(t))
        {
        NSString* word = [NSString stringWithFormat:@"args[%uu]", w];
        return [self wgNarrowFrom:word shift:[self wgU32Lit:(off & 3) * 8] type:t];
        }
    if (off & 3)
        return nil;
    switch (t.kind)
        {
        case XTIRTypeKindI32: case XTIRTypeKindU32: return [NSString stringWithFormat:@"args[%uu]", w];
        case XTIRTypeKindF32: return [NSString stringWithFormat:@"bitcast<f32>(args[%uu])", w];
        case XTIRTypeKindI64: case XTIRTypeKindU64:
            return [NSString stringWithFormat:@"vec2<u32>(args[%uu], args[%uu])", w, w + 1];
        default: return nil;
        }
    }

// A read-only table's value: `array<T, K>(...)` with its exact bits (floats
// through bitcast), or nil.
- (nullable NSString*)wgTableValues:(XTIRSymbol*)g layout:(XTIRLayout*)l
    {
    if (!g || !l || !l.isArray || !parTableElem(l.elementType))
        return nil;
    XTIRType* et = l.elementType;
    NSString* ty = wgType(et);
    if (!ty || et.kind == XTIRTypeKindF64)
        return nil;
    uint32_t ew = et.byteWidth;
    NSMutableString* out = [NSMutableString stringWithFormat:@"array<%@, %llu>(", ty,
                                                              (unsigned long long)l.elementCount64];
    for (uint64_t k = 0; k < l.elementCount64; k++)
        {
        uint64_t raw = parTableBits(g, k, ew);
        NSString* lit = nil;
        switch (et.kind)
            {
            case XTIRTypeKindI8: lit = [NSString stringWithFormat:@"0x%08xu", (unsigned)(uint32_t)(int32_t)(int8_t)raw]; break;
            case XTIRTypeKindI16: lit = [NSString stringWithFormat:@"0x%08xu", (unsigned)(uint32_t)(int32_t)(int16_t)raw]; break;
            case XTIRTypeKindU8: lit = [NSString stringWithFormat:@"0x%08xu", (unsigned)(raw & 0xff)]; break;
            case XTIRTypeKindU16: lit = [NSString stringWithFormat:@"0x%08xu", (unsigned)(raw & 0xffff)]; break;
            case XTIRTypeKindI32: case XTIRTypeKindU32:
                lit = [NSString stringWithFormat:@"0x%08xu", (unsigned)(uint32_t)raw]; break;
            case XTIRTypeKindF32:
                lit = [NSString stringWithFormat:@"bitcast<f32>(0x%08xu)", (unsigned)(uint32_t)raw]; break;
            case XTIRTypeKindI64: case XTIRTypeKindU64:
                lit = [NSString stringWithFormat:@"vec2<u32>(0x%08xu, 0x%08xu)", (unsigned)(uint32_t)raw,
                                                        (unsigned)(uint32_t)(raw >> 32)]; break;
            default: return nil;
            }
        if (k)
            [out appendString:@", "];
        [out appendString:lit];
        }
    [out appendString:@")"];
    return out;
    }

- (nullable NSString*)wgPrint
    {
    [self wgResetAnalysis];
    self.tables = [NSMutableArray array];
    XTIRType* selfT = self.fn.paramTypes.count ? self.fn.paramTypes[0] : nil;
    self.objLayout = selfT.kind == XTIRTypeKindPtr ? selfT.pointeeType.layout : nil;
    NSArray<XTIRLayoutField*>* fl = self.objLayout.fields;
    if (!self.objLayout || fl.count < 3 || fl[1].type.kind != XTIRTypeKindI64 || fl[2].type.kind != XTIRTypeKindI64)
        return nil;
    if (![self analyse])
        return nil;
    [self addLargeHelperTables];
    NSUInteger bi = 0;
    for (XTIRBlock* b in self.fn.blocks)
        self.blockIndex[b.name] = @(bi++);
    self.wgHelpers = [NSMutableDictionary dictionary];
    self.wgHelperText = [NSMutableString string];
    self.wgWordBufs = [NSMutableSet set];
    self.wgBufName = [NSMutableDictionary dictionary];

    // The object's fields the kernel uses (other than captured arrays): lo,
    // hi, and every `FieldAddr self, #k`, in field order, as kernel variables.
    NSMutableIndexSet* used = [NSMutableIndexSet indexSetWithIndex:1];
    [used addIndex:2];
    for (XTIRBlock* b in self.fn.blocks)
        for (XTIRInsn* i in b.instructions)
            if (i.opcode == XTIROpFieldAddr && i.result)
                {
                NSInteger k = [self selfFieldOf:[XTIROperand useWithValueId:i.result.valueId]];
                if (k >= 0 && fl[(NSUInteger)k].type.kind != XTIRTypeKindPtr)
                    [used addIndex:(NSUInteger)k];
                }
    self.wf = [self wgNewFunc];
    NSMutableString* fieldInit = [NSMutableString string];
    __block BOOL bad = NO;
    [used enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        NSString* ty = wgType(fl[k].type);
        NSString* from = ty ? [self wgFieldFrom:fl[k].byteOffset type:fl[k].type] : nil;
        if (!from)
            {
            [self because:fl[k].type.kind == XTIRTypeKindF64 ? @"it uses a double, which WebGPU does not have"
                                                              : @"it uses a captured value its WebGPU version cannot hold"];
            bad = YES;
            *stop = YES;
            return;
            }
        [self.wf.vars appendFormat:@"  var %@: %@;\n", wgFieldName(k), ty];
        [fieldInit appendFormat:@"  %@ = %@;\n", wgFieldName(k), from];
    }];
    if (bad)
        return nil;

    // Bindings: the object (0), the span (1), then buffers in the header's order.
    NSMutableString* meta = [NSMutableString stringWithFormat:@"// xcpar wgsl size=%u lo=%u hi=%u", self.objLayout.size,
                                                              fl[1].byteOffset, fl[2].byteOffset];
    NSMutableString* decls = [NSMutableString string];
    [decls appendString:@"@group(0) @binding(0) var<storage, read> args: array<u32>;\n"];
    [decls appendString:@"@group(0) @binding(1) var<storage, read> span: array<vec2<u32>, 3>;\n"];
    __block uint32_t binding = 2;
    NSString* (^declare)(NSString*, XTIRType*) = ^NSString*(NSString* name, XTIRType* et) {
      NSString* t = wgType(et);
      if (!t || et.kind == XTIRTypeKindF64)
          return nil;
      BOOL narrow = wgNarrowBytes(et) != 0;
      [decls appendFormat:@"@group(0) @binding(%u) var<storage, read_write> %@: array<%@>;\n", binding++, name,
                          narrow ? @"atomic<u32>" : t];
      if (narrow)
          [self.wgWordBufs addObject:name];
      return name;
    };
    [self.bufferFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        XTIRType* et = fl[k].type.pointeeType;
        NSString* n = declare([NSString stringWithFormat:@"b%lu", (unsigned long)k], et);
        if (!n)
            {
            [self because:et.kind == XTIRTypeKindF64 ? @"it uses an array of doubles, which WebGPU does not have"
                                                      : @"it uses an array of values its WebGPU version cannot hold"];
            bad = YES;
            *stop = YES;
            return;
            }
        [meta appendFormat:@" buf=%u:%lu:%u", fl[k].byteOffset, (unsigned long)(k - 3), et.byteWidth];
        self.wgBufName[@(k)] = n;
    }];
    if (bad)
        return nil;
    for (NSUInteger gi = 0; gi < self.globals.count; gi++)
        {
        XTIRSymbol* g = [self.module symbolForName:self.globals[gi]];
        XTIRType* gt = g.globalType;
        XTIRType* et = gt.kind == XTIRTypeKindAgg ? [gt.layout fieldTypeAt:0] : gt;
        // An array of structs: the word it is held in (XTParWordStructs).
        if (XTParWordOf(et))
            et = XTParWordOf(et);
        NSString* n = declare([NSString stringWithFormat:@"g%lu", (unsigned long)gi], et);
        if (!n)
            {
            [self because:[NSString stringWithFormat:@"it uses %@, which its WebGPU version cannot hold",
                                                     wgShownName(g.name)]];
            return nil;
            }
        [meta appendFormat:@" glob=%@:%u", self.globals[gi], et.byteWidth];
        self.wgBufName[@(-1 - (NSInteger)gi)] = n;
        }
    [meta appendString:[XTIRParMSL extraMeta]];
    NSMutableArray<NSString*>* reds = [NSMutableArray array];
    // A device-side reduction (bug 645) when every reduced field is a 32-bit
    // value with an operator its type takes: workgroups of 256, combined
    // through workgroup memory; thread 0 writes the group's partial.
    __block BOOL devred = self.redOps != nil && self.reductionFields.count > 0;
    uint64_t wgOther = 0;
    NSMutableString* wgDecls = [NSMutableString string];
    NSMutableString* wgTail = [NSMutableString string];
    [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
        XTIRType* t = fl[k].type;
        if (!wgType(t) || ![used containsIndex:k])
            {
            [self because:@"it reduces a value its WebGPU version cannot hold"];
            bad = YES;
            *stop = YES;
            return;
            }
        // An 8- or 16-bit value or a bool: a u32 slot per thread (a third
        // field, the stride), of which the host takes the low bytes.
        BOOL narrow = wgNarrowBytes(t) != 0;
        [meta appendFormat:@" red=%u:%u%@", fl[k].byteOffset, t.byteWidth, narrow ? @":4" : @""];
        NSString* n = [NSString stringWithFormat:@"r%lu", (unsigned long)k];
        [decls appendFormat:@"@group(0) @binding(%u) var<storage, read_write> %@: array<%@>;\n", binding++, n,
                            narrow ? @"u32" : wgType(t)];
        [reds addObject:t.kind == XTIRTypeKindBool
                            ? [NSString stringWithFormat:@"%@[tid] = select(0u, 1u, %@);", n, wgFieldName(k)]
                            : [NSString stringWithFormat:@"%@[tid] = %@;", n, wgFieldName(k)]];
        NSString* op = self.redOps[@(k)];
        BOOL isF = t.kind == XTIRTypeKindF32;
        BOOL okT = t.kind == XTIRTypeKindI32 || t.kind == XTIRTypeKindU32 || isF;
        NSString* comb = nil;
        if (okT && ([op isEqualToString:@"min"] || [op isEqualToString:@"max"]))
            comb = [NSString stringWithFormat:@"%@(w%lu[lid], w%lu[lid + s])", op, (unsigned long)k, (unsigned long)k];
        else if (okT && ([op isEqualToString:@"+"] || [op isEqualToString:@"*"] ||
                         (!isF && ([op isEqualToString:@"&"] || [op isEqualToString:@"|"] || [op isEqualToString:@"^"]))))
            comb = [NSString stringWithFormat:@"w%lu[lid] %@ w%lu[lid + s]", (unsigned long)k, op, (unsigned long)k];
        if (!comb)
            devred = NO;
        else
            {
            [wgDecls appendFormat:@"var<workgroup> w%lu: array<%@, 256>;\n", (unsigned long)k, wgType(t)];
            [wgTail appendFormat:@"  w%lu[lid] = %@;\n  workgroupBarrier();\n"
                                 @"  for (var s = 128u; s > 0u; s = s >> 1u) {\n"
                                 @"    if (lid < s) { w%lu[lid] = %@; }\n    workgroupBarrier();\n  }\n"
                                 @"  if (lid == 0u) { %@[wid.x + wid.y * 65535u] = w%lu[0]; }\n",
                                 (unsigned long)k, wgFieldName(k), (unsigned long)k, comb, n, (unsigned long)k];
            }
    }];
    if (bad)
        return nil;
    if (devred)
        wgOther += (uint64_t)self.reductionFields.count * 256 * 4;
    // The array reductions (#143): `arr=<off>:<bytes>:<tg>` each, the array a
    // binding of atomics after the reductions'; one of at most 16 KB also a
    // copy in workgroup memory. As the port.
    NSMutableString* arrDecls = [NSMutableString string];
    NSMutableString* arrFill = [NSMutableString string];
    NSMutableString* arrFold = [NSMutableString string];
    unsigned wgSize = devred ? 256u : 64u;
    for (NSUInteger k = 0; self.arrUsed && k < fl.count; k++)
        {
        if (![self.arrUsed containsIndex:k])
            continue;
        NSString* aw = [XTIRParMSL arrayReductionOf:k];
        NSString* ty = wgType(fl[k].type.pointeeType);
        if (!aw || !ty)
            {
            [self because:@"its WebGPU version cannot hold its array reduction's array"];
            return nil;
            }
        long long n = XTParArrElems(aw);
        BOOL tg = wgArrTg(aw);
        if ([self wgArrSigned:(NSInteger)k])
            ty = @"i32";
        [meta appendFormat:@" arr=%u:%lld:%u", fl[k].byteOffset, n * 4, tg ? 1u : 0u];
        [decls appendFormat:@"@group(0) @binding(%u) var<storage, read_write> xc_arr%lu: array<atomic<%@>>;\n", binding++,
                            (unsigned long)k, ty];
        if (tg)
            {
            unichar c = [aw characterAtIndex:0];
            BOOL sgn = [ty isEqualToString:@"i32"];
            BOOL mm = aw.length > 2 && c == 'm';
            BOOL isMin = mm && [aw characterAtIndex:1] == 'i';
            NSString* idv = c == '&' ? (sgn ? @"-1i" : @"0xffffffffu")
                            : mm ? (isMin ? (sgn ? @"2147483647i" : @"0xffffffffu") : (sgn ? @"(-2147483647i - 1i)" : @"0u"))
                            : (sgn ? @"0i" : @"0u");
            wgOther += (uint64_t)n * 4;
            [arrDecls appendFormat:@"var<workgroup> xc_tg%lu: array<atomic<%@>, %lld>;\n", (unsigned long)k, ty, n];
            [arrFill appendFormat:@"  for (var i = lid; i < %lldu; i = i + %uu) { atomicStore(&xc_tg%lu[i], %@); }\n", n, wgSize,
                                  (unsigned long)k, idv];
            [arrFold appendFormat:@"  for (var i = lid; i < %lldu; i = i + %uu) { let v = atomicLoad(&xc_tg%lu[i]); if (v != %@) { %@(&xc_arr%lu[i], v); } }\n",
                                  n, wgSize, (unsigned long)k, idv, wgArrFnW(aw), (unsigned long)k];
            }
        }
    BOOL anyTg = arrFill.length > 0;
    // The divide-by-zero flag word: the last binding, so no other moves. The
    // host zeroes it, reads it after the dispatch, and stops the program when
    // an item raised it. As the port.
    if (self.usesDz)
        {
        [meta appendFormat:@" dz=%@", self.dzFile ?: @"?"];
        [meta appendString:[self dzList]];
        [decls appendFormat:@"@group(0) @binding(%u) var<storage, read_write> xflag: array<atomic<u32>>;\n", binding++];
        }

    // The kernel: the thread's lo and hi, the run loop, its partials.
    if (![self wgDeclareValues])
        return nil;
    NSMutableString* body = [NSMutableString string];
    // xc_zero: 0 whenever the thread has items, from a value only the
    // dispatch knows.
    if (!self.fast)
        [body appendString:@"  xc_zero = 1u - min(span[2].x | span[2].y, 1u);\n"];
    [body appendString:fieldInit];
    // Past 65535 workgroups the dispatch is two-dimensional (WebGPU's limit
    // per dimension): rows of 65535 groups of 64 (of 256 for devred).
    if (devred)
        [body appendString:@"  let tid = gid.x + gid.y * 16776960u;\n"];
    else
        [body appendString:@"  let tid = gid.x + gid.y * 4194240u;\n"];
    [body appendString:@"  let lo = xc_add64(span[0], xc_mul64(vec2<u32>(tid, 0u), span[2]));\n"];
    // A thread's first divide by zero alone lowers a flag word (#1926).
    if (self.usesDz)
        [body appendString:@"  var dzhit = false;\n"];
    [body appendString:@"  let end = xc_add64(lo, span[2]);\n"];
    [body appendString:@"  let hi = select(span[1], end, xc_slt64(end, span[1]));\n"];
    [body appendString:@"  f1 = lo;\n  f2 = hi;\n"];
    if (![self wgBodyGuard:@"xc_slt64(lo, hi)"])
        return nil;
    if (anyTg)
        {
        [body appendString:arrFill];
        [body appendString:@"  workgroupBarrier();\n"];
        }
    [body appendString:self.wf.code];
    if (anyTg)
        {
        [body appendString:@"  workgroupBarrier();\n"];
        [body appendString:arrFold];
        }
    if (devred)
        // Every thread reaches every barrier: one past the range holds its
        // reductions' starting values, which leave the result unchanged.
        [body appendString:wgTail];
    else if (reds.count)
        [body appendFormat:@"  if (xc_slt64(lo, span[1])) {\n    %@\n  }\n", [reds componentsJoinedByString:@"\n    "]];
    if (self.why)
        return nil;

    // The fixed order (#2118): an accuracy-goal float + or * reduction's
    // partials, one workgroup of 256 items each (the runtime's plan runs one
    // item a thread), folded by the host by the tree (ParLayout.foldTree).
    // As the port.
    __block BOOL tree = NO;
    if (devred && !self.fast)
        [self.reductionFields enumerateIndexesUsingBlock:^(NSUInteger k, BOOL* stop) {
          NSString* rop = self.redOps[@(k)];
          if ((fl[k].type.kind == XTIRTypeKindF32 || fl[k].type.kind == XTIRTypeKindF64) &&
              ([rop isEqualToString:@"+"] || [rop isEqualToString:@"*"]))
              tree = YES;
        }];
    if (devred)
        [meta appendString:tree ? @" devred tree" : @" devred"];
    if (self.fast)
        [meta appendString:@" wgsl fast"];
    else
        [meta appendString:@" wgsl"];
    // Read-only tables: one copy in workgroup memory, written once by the
    // workgroup's first invocation at the head of the entry point, where the
    // kernel's 16 KB workgroup budget holds them; a Private array would be a
    // copy in every invocation (#2161), measured 4x slower at 256 entries on
    // WebGPU. Past the budget: Private, as before.
    uint64_t tblBudget = wgOther >= 16384 ? 0 : 16384 - wgOther;
    uint64_t tblUsed = 0;
    BOOL anyWgTbl = NO;
    NSMutableString* tblDecls = [NSMutableString string];
    NSMutableString* tblInit = [NSMutableString string];
    for (NSUInteger ti = 0; ti < self.tables.count; ti++)
        {
        XTIRLayout* l = nil;
        XTIRSymbol* g = [self tableSymbolNamed:self.tables[ti] layout:&l];
        NSString* vals = [self wgTableValues:g layout:l];
        if (!vals)
            {
            [self because:[NSString stringWithFormat:@"it uses the global %@", wgShownName(self.tables[ti])]];
            return nil;
            }
        NSString* ty = wgType(l.elementType);
        uint64_t bytes = l.elementCount64 * l.elementType.byteWidth;
        if (tblUsed + bytes <= tblBudget)
            {
            [tblDecls appendFormat:@"var<workgroup> tbl_%lu: array<%@, %llu>;\n", (unsigned long)ti, ty,
                                    (unsigned long long)l.elementCount64];
            [tblInit appendFormat:@"  if (lid == 0u) { tbl_%lu = %@; }\n", (unsigned long)ti, vals];
            tblUsed += bytes;
            anyWgTbl = YES;
            }
        else
            [tblDecls appendFormat:@"var<private> tbl_%lu: array<%@, %llu> = %@;\n", (unsigned long)ti, ty,
                                    (unsigned long long)l.elementCount64, vals];
        }
    if (anyWgTbl)
        [body insertString:[NSString stringWithFormat:@"%@  workgroupBarrier();\n", tblInit] atIndex:0];
    NSMutableString* out = [NSMutableString stringWithFormat:@"%@\n", meta];
    [out appendString:decls];
    [out appendString:tblDecls];
    if (!self.fast)
        [out appendString:@"var<private> xc_zero: u32;\n"];
    if (devred)
        [out appendString:wgDecls];
    [out appendString:arrDecls];
    [out appendString:kWg64];
    [out appendString:self.wgHelperText];
    if (devred)
        [out appendFormat:@"@compute @workgroup_size(256)\nfn main(@builtin(global_invocation_id) gid: vec3<u32>, "
                          @"@builtin(local_invocation_index) lid: u32, @builtin(workgroup_id) wid: vec3<u32>) {\n%@%@}\n",
                          self.wf.vars, body];
    else if (anyTg || anyWgTbl)
        [out appendFormat:@"@compute @workgroup_size(64)\nfn main(@builtin(global_invocation_id) gid: vec3<u32>, "
                          @"@builtin(local_invocation_index) lid: u32) {\n%@%@}\n",
                          self.wf.vars, body];
    else
        [out appendFormat:@"@compute @workgroup_size(64)\nfn main(@builtin(global_invocation_id) gid: vec3<u32>) {\n%@%@}\n",
                          self.wf.vars, body];
    return out;
    }

+ (nullable NSString*)wgslForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                                why:(NSString* _Nullable* _Nullable)why
    {
    return [self wgslForKernel:run module:module fast:fast redOps:nil why:why];
    }

+ (nullable NSString*)wgslForKernel:(XTIRFunction*)run module:(XTIRModule*)module fast:(BOOL)fast
                             redOps:(nullable NSDictionary<NSNumber*, NSString*>*)redOps
                                why:(NSString* _Nullable* _Nullable)why
    {
    XTIRParMSL* p = [XTIRParMSL new];
    p.module = module;
    p.fn = run;
    p.fast = fast;
    p.redOps = redOps;
    NSString* out = [p wgPrint];
    if (!out && why)
        *why = p.why;
    return out;
    }

@end
