// ulpcheck.c — measures the error of the deterministic Math routines
// (ulpmath.xc, built from MathDet.xc) against a high-precision reference:
// long double for the float routines (exhaustive over all 2^32 inputs for
// exp, ln and tanh), __float128 (quadmath) for the double routines when the
// compiler has it, else x86-64's 80-bit long double. Reports, for each
// function, the maximum error in ulps of the result format, and how many
// results are not the correctly rounded one. NaN inputs and non-finite
// references are counted apart; math_deterministic_edges.xc checks them.
//
//   ./ulpcheck f32        exhaustive exp, ln, tanh + sampled pow
//   ./ulpcheck f64        sampled exp, ln, tanh, pow + boundary sweeps
//   ./ulpcheck quick      a small sample of everything
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <math.h>
#include <float.h>

#if defined(__SIZEOF_FLOAT128__) && defined(USE_QUADMATH)
#define HAVE_HIGH_REF 1
#include <quadmath.h>
typedef __float128 Ref;
#define REF_EXP expq
#define REF_LN logq
#define REF_TANH tanhq
#define REF_POW powq
#else
typedef long double Ref;
#if LDBL_MANT_DIG > 53
#define HAVE_HIGH_REF 1
#endif
#define REF_EXP expl
#define REF_LN logl
#define REF_TANH tanhl
#define REF_POW powl
#endif

// The float routines are measured against double: binary64 has 29 more bits
// than binary32, and the double library functions are accurate to about half
// a double ulp, so the reference's own error is below 1e-9 of a float ulp.
typedef double FRef;
#define FREF_EXP exp
#define FREF_LN log
#define FREF_TANH tanh
#define FREF_POW pow

extern float xc_ulp_expf(float);
extern float xc_ulp_lnf(float);
extern float xc_ulp_tanhf(float);
extern float xc_ulp_powf(float, float);
extern double xc_ulp_exp(double);
extern double xc_ulp_ln(double);
extern double xc_ulp_tanh(double);
extern double xc_ulp_pow(double, double);

typedef struct {
    double maxerr;
    uint64_t notrn;
    uint64_t checked;
    uint64_t skipped;
    uint64_t worst_in;   // input bits of the worst case
    uint64_t worst_in2;
    uint64_t worst_out;
    uint64_t worst_ref;
} Stat;

static void merge(Stat* a, const Stat* b)
    {
    if (b->maxerr > a->maxerr)
        {
        a->maxerr = b->maxerr; a->worst_in = b->worst_in; a->worst_in2 = b->worst_in2;
        a->worst_out = b->worst_out; a->worst_ref = b->worst_ref;
        }
    a->checked += b->checked; a->notrn += b->notrn; a->skipped += b->skipped;
    }

static float f32of(uint32_t b) { float f; memcpy(&f, &b, 4); return f; }
static uint32_t b32of(float f) { uint32_t b; memcpy(&b, &f, 4); return b; }
static double f64of(uint64_t b) { double d; memcpy(&d, &b, 8); return d; }
static uint64_t b64of(double d) { uint64_t b; memcpy(&b, &d, 8); return b; }

static double ulp32(float t)
    {
    float a = fabsf(t);
    if (a == 0.0f) return 0x1p-149;
    if (a == FLT_MAX) return 0x1p104;
    return (double)(nextafterf(a, INFINITY) - a);
    }

static double ulp64(double t)
    {
    double a = fabs(t);
    if (a == 0.0) return 0x1p-1074;
    if (a == DBL_MAX) return 0x1p971;
    return nextafter(a, INFINITY) - a;
    }

static void acc(Stat* s, double err, int notrn, uint64_t in, uint64_t in2, uint64_t out, uint64_t ref)
    {
    s->checked++;
    if (notrn) s->notrn++;
    if (err > s->maxerr)
        {
        s->maxerr = err; s->worst_in = in; s->worst_in2 = in2;
        s->worst_out = out; s->worst_ref = ref;
        }
    }

// One f32 unary point: f(x) against REF(x).
static void check1f(Stat* s, float (*fn)(float), FRef (*ref)(FRef), uint32_t xb)
    {
    float x = f32of(xb);
    if (isnan(x) || isinf(x)) { s->skipped++; return; }
    FRef r = ref((FRef)x);
    if (isnan(r) || isinf(r)) { s->skipped++; return; }
    float got = fn(x);
    float want = (float)r;
    if (isnan(got) || isinf(got)) { s->skipped++; return; }
    // error against the exact value, in ulps of the result format at want
    double u = ulp32(want == 0.0f ? 0.0f : want);
    double d = r - (double)got;
    if (d < 0) d = -d;
    double err = d / u;
    acc(s, err, b32of(got) != b32of(want), xb, 0, (uint64_t)b32of(got), (uint64_t)b32of(want));
    }

static void check1d(Stat* s, double (*fn)(double), Ref (*ref)(Ref), uint64_t xb)
    {
    double x = f64of(xb);
    if (isnan(x) || isinf(x)) { s->skipped++; return; }
    Ref r = ref((Ref)x);
    if (isnan(r) || isinf(r)) { s->skipped++; return; }
    double got = fn(x);
    double want = (double)r;
    if (isnan(got) || isinf(got)) { s->skipped++; return; }
    double u = ulp64(want);
    Ref d = r - (Ref)got;
    if (d < 0) d = -d;
    double err = (double)(d / (Ref)u);
    uint64_t g = b64of(got), w = b64of(want);
    s->checked++;
    if (g != w) s->notrn++;
    if (err > s->maxerr)
        {
        s->maxerr = err; s->worst_in = xb; s->worst_out = g; s->worst_ref = w;
        }
    }

// xorshift64* for the samples
static uint64_t rs = 0x9E3779B97F4A7C15ull;
static uint64_t rnd64(void)
    {
    rs ^= rs >> 12; rs ^= rs << 25; rs ^= rs >> 27;
    return rs * 2685821657736338717ull;
    }
static uint32_t rnd32(void) { return (uint32_t)(rnd64() >> 32); }

static void report(const char* name, const Stat* s)
    {
    printf("%-6s max %.6f ulp  not-correctly-rounded %llu  of %llu checked (%llu special skipped)\n",
           name, s->maxerr, (unsigned long long)s->notrn, (unsigned long long)s->checked,
           (unsigned long long)s->skipped);
    if (s->maxerr > 0)
        printf("       worst in %016llx %016llx  got %016llx  want %016llx\n",
               (unsigned long long)s->worst_in, (unsigned long long)s->worst_in2,
               (unsigned long long)s->worst_out, (unsigned long long)s->worst_ref);
    }

static void run_f32(int exhaustive, uint64_t nsamp)
    {
    Stat se = {0}, sl = {0}, st = {0}, sp = {0};
    if (exhaustive)
        {
        long long total = 0x100000000ll;
        #pragma omp parallel
            {
            Stat e = {0}, l = {0}, t = {0};
            #pragma omp for schedule(static)
            for (long long i = 0; i < total; i++)
                {
                uint32_t xb = (uint32_t)i;
                check1f(&e, xc_ulp_expf, FREF_EXP, xb);
                check1f(&l, xc_ulp_lnf, FREF_LN, xb);
                check1f(&t, xc_ulp_tanhf, FREF_TANH, xb);
                }
            #pragma omp critical
                {
                merge(&se, &e); merge(&sl, &l); merge(&st, &t);
                }
            }
        }
    else
        {
        for (uint64_t i = 0; i < nsamp; i++)
            {
            uint32_t xb = rnd32();
            check1f(&se, xc_ulp_expf, FREF_EXP, xb);
            check1f(&sl, xc_ulp_lnf, FREF_LN, xb);
            check1f(&st, xc_ulp_tanhf, FREF_TANH, xb);
            }
        }
    report("exp f32", &se);
    report("ln f32", &sl);
    report("tanh f32", &st);

    // pow f32: random pairs spread over the result ranges, plus x near 1.
    #pragma omp parallel
        {
        Stat p = {0};
        #pragma omp for schedule(static)
        for (long long i = 0; i < (long long)nsamp; i++)
            {
            uint64_t h = (uint64_t)i * 0x9E3779B97F4A7C15ull;
            h ^= h >> 29; h *= 0xBF58476D1CE4E5B9ull; h ^= h >> 32;
            uint32_t xb = (uint32_t)h;
            uint32_t k = (uint32_t)((i >> 2) & 3);
            if (k == 0) xb = (xb & 0x807FFFFFu) | (((120u + (xb >> 23) % 16u)) << 23);
            else if (k == 1) xb = (xb & 0x80000000u) | ((xb & 0x7FFFFFu) + 1u);
            else if (k == 2) xb = ((uint32_t)0x3F800000u + (xb & 0x7FFFFFu)) ^ (xb & 0x80000000u); // near 1
            else xb = (xb & 0x807FFFFFu) | (((100u + (xb >> 23) % 60u)) << 23);
            uint32_t yb = (uint32_t)(h >> 32);
            uint32_t ky = (uint32_t)((i >> 2) & 3);
            if (ky == 0) yb = (yb & 0x807FFFFFu) | (((125u + (yb >> 23) % 5u)) << 23);
            else if (ky == 1) yb = (yb & 0x80000000u) | ((yb & 0x7FFFFFu) + 1u);
            else if (ky == 2) { float e = (float)((int)(yb % 17u) - 8); memcpy(&yb, &e, 4); }
            else yb = (yb & 0x807FFFFFu) | (((100u + (yb >> 23) % 60u)) << 23);
            float x = f32of(xb), y = f32of(yb);
            if (isnan(x) || isnan(y) || isinf(x) || isinf(y)) { p.skipped++; continue; }
            FRef r = FREF_POW((FRef)x, (FRef)y);
            if (isnan(r)) { p.skipped++; continue; }
            if (isinf(r)) { p.skipped++; continue; }
            float got = xc_ulp_powf(x, y);
            if (isnan(got) || isinf(got)) { p.skipped++; continue; }
            float want = (float)r;
            // a result that underflows to zero has a non-zero exact value:
            // measure it against the smallest subnormal
            double u = ulp32(want);
            double d = r - (double)got;
            if (d < 0) d = -d;
            double err = d / u;
            acc(&p, err, b32of(got) != b32of(want), xb, yb, (uint64_t)b32of(got), (uint64_t)b32of(want));
            }
        #pragma omp critical
            {
            merge(&sp, &p);
            }
        }
    report("pow f32", &sp);
    }

static void run_f64(uint64_t nsamp)
    {
    Stat se = {0}, sl = {0}, st = {0}, sp = {0};
    #pragma omp parallel
        {
        Stat e = {0}, l = {0}, t = {0}, p = {0};
        #pragma omp for schedule(static)
        for (long long i = 0; i < (long long)nsamp; i++)
            {
            uint64_t h = (uint64_t)i * 0x9E3779B97F4A7C15ull;
            h ^= h >> 31; h *= 0x94D049BB133111EBull; h ^= h >> 29;
            uint64_t k = (uint64_t)i & 3;
            uint64_t xb = h;
            if (k == 1) xb = (xb & 0x800FFFFFFFFFFFFFull) | (((uint64_t)1022 + (xb >> 52) % 6) << 52);
            else if (k == 2) xb = (xb & 0x8000000000000000ull) | (((h >> 3) % 2100) << 52) | (h & 0xFFFFFFFFFFFFFull);
            else if (k == 3) xb = (xb & 0x8000000000000000ull) | (((uint64_t)1000 + ((h >> 3) % 60)) << 52) | (h & 0xFFFFFFFFFFFFFull);
            check1d(&se, xc_ulp_exp, REF_EXP, xb);
            check1d(&sl, xc_ulp_ln, REF_LN, xb);
            check1d(&st, xc_ulp_tanh, REF_TANH, xb);
            // near 1 for ln and pow
            uint64_t xb1 = 0x3FF0000000000000ull + (h & 0xFFFFFFFFFull) - (1ull << 39);
            check1d(&sl, xc_ulp_ln, REF_LN, xb1);

            uint64_t yb = h * 0xD6E8FEB86659FD93ull; yb ^= yb >> 27;
            uint64_t ky = (uint64_t)i & 3;
            if (ky == 0) yb = (yb & 0x800FFFFFFFFFFFFFull) | (((uint64_t)1021 + (yb >> 52) % 7) << 52);
            else if (ky == 1) yb = (yb & 0x8000000000000000ull) | ((yb & 0xFFFFFFFFFFFFFull) + 1);
            else if (ky == 2) { double e = (double)((int)(yb % 17) - 8); memcpy(&yb, &e, 8); }
            else yb = (yb & 0x8000000000000000ull) | (((uint64_t)1000 + ((yb >> 52) % 60)) << 52) | (yb & 0xFFFFFFFFFFFFFull);
            double x = f64of(xb), y = f64of(yb);
            if (isnan(x) || isnan(y) || isinf(x) || isinf(y)) { p.skipped++; continue; }
            Ref r = REF_POW((Ref)x, (Ref)y);
            if (isnan(r) || isinf(r)) { p.skipped++; continue; }
            double got = xc_ulp_pow(x, y);
            if (isnan(got) || isinf(got)) { p.skipped++; continue; }
            double want = (double)r;
            double u = ulp64(want);
            Ref d = r - (Ref)got;
            if (d < 0) d = -d;
            double err = (double)(d / (Ref)u);
            p.checked++;
            if (b64of(got) != b64of(want)) p.notrn++;
            if (err > p.maxerr)
                {
                p.maxerr = err; p.worst_in = xb; p.worst_in2 = yb;
                p.worst_out = b64of(got); p.worst_ref = b64of(want);
                }
            }
        #pragma omp critical
            {
            merge(&se, &e); merge(&sl, &l); merge(&st, &t); merge(&sp, &p);
            }
        }
    report("exp f64", &se);
    report("ln f64", &sl);
    report("tanh f64", &st);
    report("pow f64", &sp);
    }


static void checkpow32(Stat* s, float x, float y)
    {
    uint32_t xb = b32of(x), yb = b32of(y);
    if (isnan(x) || isnan(y) || isinf(x) || isinf(y)) { s->skipped++; return; }
    FRef r = FREF_POW((FRef)x, (FRef)y);
    if (isnan(r) || isinf(r)) { s->skipped++; return; }
    float got = xc_ulp_powf(x, y);
    if (isnan(got) || isinf(got)) { s->skipped++; return; }
    float want = (float)r;
    double u = ulp32(want);
    double d = r - (double)got;
    if (d < 0) d = -d;
    double err = d / u;
    acc(s, err, b32of(got) != b32of(want), xb, yb, (uint64_t)b32of(got), (uint64_t)b32of(want));
    }

static void checkpow64(Stat* s, double x, double y)
    {
    uint64_t xb = b64of(x), yb = b64of(y);
    if (isnan(x) || isnan(y) || isinf(x) || isinf(y)) { s->skipped++; return; }
    Ref r = REF_POW((Ref)x, (Ref)y);
    if (isnan(r) || isinf(r)) { s->skipped++; return; }
    double got = xc_ulp_pow(x, y);
    if (isnan(got) || isinf(got)) { s->skipped++; return; }
    double want = (double)r;
    double u = ulp64(want);
    Ref d = r - (Ref)got;
    if (d < 0) d = -d;
    double err = (double)(d / (Ref)u);
    s->checked++;
    if (b64of(got) != b64of(want)) s->notrn++;
    if (err > s->maxerr)
        {
        s->maxerr = err; s->worst_in = xb; s->worst_in2 = yb;
        s->worst_out = b64of(got); s->worst_ref = b64of(want);
        }
    }

// Boundary sweeps: around the limits of each function's range, where a
// uniform sample lands rarely (results near 0, 1, overflow and underflow;
// inputs near 1; the subnormal edges). The f32 single-argument functions are
// already exhaustive.
static void run_bounds_f32(void)
    {
    Stat pf = {0};
    // f32 pow: x near 1, and pairs whose result overflows, underflows or is
    // subnormal; integer and fractional exponents.
    static const float f32y[] = { 0.5f, -0.5f, 1.5f, 2.0f, -1.0f, -2.0f, 3.0f,
                                  0.33333334f, 1e7f, -1e7f, 16.0f, 149.0f, -149.0f, -150.0f };
    for (int k = -4096; k <= 4096; k++)
        {
        uint32_t xb = (uint32_t)((int64_t)0x3F800000 + k);
        for (unsigned j = 0; j < sizeof(f32y) / sizeof(f32y[0]); j++)
            checkpow32(&pf, f32of(xb), f32y[j]);
        }
    static const float f32b[] = { 2.0f, 0.5f, 10.0f, 1e-30f, 1e30f, 3.0f, 0.9f, 1.1f };
    for (unsigned j = 0; j < sizeof(f32b) / sizeof(f32b[0]); j++)
        for (int k = -4096; k <= 4096; k++)
            {
            uint32_t yb = (uint32_t)((int64_t)0x43000000 + k);   // near 128
            checkpow32(&pf, f32b[j], f32of(yb));
            uint32_t yb2 = (uint32_t)((int64_t)0xC3150000 + k);   // near -149
            checkpow32(&pf, f32b[j], f32of(yb2));
            }
    report("pow f32 bounds", &pf);
    }

static void run_bounds_f64(void)
    {
    Stat se = {0}, sl = {0}, st = {0}, pfd = {0};
    // f64 ln near 1 and at powers of two and the normal/subnormal edges.
    for (int k = -8192; k <= 8192; k++)
        check1d(&sl, xc_ulp_ln, REF_LN, (uint64_t)((int64_t)0x3FF0000000000000ll + k));
    static const double ed[] = { 1.0, 2.0, 0.5, 0.7071067811865476, 1.4142135623730951,
                                 2.2250738585072014e-308, 5e-324, 1.7976931348623157e308 };
    for (unsigned j = 0; j < sizeof(ed) / sizeof(ed[0]); j++)
        {
        uint64_t b = b64of(ed[j]);
        for (int k = -256; k <= 256; k++) check1d(&sl, xc_ulp_ln, REF_LN, b + (uint64_t)k);
        }
    // f64 exp at overflow, the normal limit and underflow.
    static const double ex[] = { 709.782712893384, 709.7827128933841, 708.3964185322641,
                                 -708.3964185322641, -745.1332191019411, 0.0, 0.5 };
    for (unsigned j = 0; j < sizeof(ex) / sizeof(ex[0]); j++)
        {
        uint64_t b = b64of(ex[j]);
        for (int k = -20000; k <= 20000; k++) check1d(&se, xc_ulp_exp, REF_EXP, b + (uint64_t)k);
        }
    // f64 tanh at 0, the tiny cut-offs, and the saturation point.
    for (int k = -2048; k <= 2048; k++) check1d(&st, xc_ulp_tanh, REF_TANH, (uint64_t)((int64_t)k));
    static const double th[] = { 1.3877787807814457e-17, 2.7755575615628914e-17, 9.5367431640625e-7,
                                 18.0, 19.0, 19.1, 19.2, 0.5, 1.0 };
    for (unsigned j = 0; j < sizeof(th) / sizeof(th[0]); j++)
        {
        uint64_t b = b64of(th[j]);
        for (int k = -2048; k <= 2048; k++)
            {
            check1d(&st, xc_ulp_tanh, REF_TANH, b + (uint64_t)k);
            check1d(&st, xc_ulp_tanh, REF_TANH, b + 0x8000000000000000ull + (uint64_t)k);
            }
        }
    // f64 pow near 1, and pairs whose result reaches the overflow, normal or
    // subnormal limits.
    static const double p64y[] = { 0.5, -0.5, 1.5, 2.0, 3.0, -1.0, 0.3333333333333333,
                                   1e10, -1e10, 0.9999999999, 1074.0, -1074.0, -1075.0, 1024.0 };
    for (int k = -4096; k <= 4096; k++)
        {
        uint64_t xb = (uint64_t)((int64_t)0x3FF0000000000000ll + k);
        for (unsigned j = 0; j < sizeof(p64y) / sizeof(p64y[0]); j++)
            checkpow64(&pfd, f64of(xb), p64y[j]);
        }
    static const double p64b[] = { 2.0, 0.5, 10.0, 1e-300, 1e300, 3.0, 0.9, 1.1 };
    for (unsigned j = 0; j < sizeof(p64b) / sizeof(p64b[0]); j++)
        for (int k = -4096; k <= 4096; k++)
            {
            checkpow64(&pfd, p64b[j], f64of((uint64_t)((int64_t)0x4090000000000000ll + k)));   // near 1024
            checkpow64(&pfd, p64b[j], f64of((uint64_t)((int64_t)0xC090C80000000000ll + k)));   // near -1074
            }
    report("exp f64 bounds", &se);
    report("ln f64 bounds", &sl);
    report("tanh f64 bounds", &st);
    report("pow f64 bounds", &pfd);
    }

int main(int argc, char** argv)
    {
    const char* mode = argc > 1 ? argv[1] : "quick";
    uint64_t nsamp = argc > 2 ? strtoull(argv[2], 0, 10) : 20000000ull;
    if (strcmp(mode, "quick") == 0) nsamp = 1000000ull;
    if (strcmp(mode, "bounds") == 0)
        {
        run_bounds_f32();
#ifdef HAVE_HIGH_REF
        run_bounds_f64();
#else
        fprintf(stderr, "ulpcheck: bounds for f64 need a reference beyond double; run on x86-64 Linux\n");
#endif
        return 0;
        }
#ifdef HAVE_HIGH_REF
    if (strcmp(mode, "f32") == 0)
        { run_f32(1, nsamp); run_bounds_f32(); run_bounds_f64(); }
    else if (strcmp(mode, "f64") == 0)
        { run_f64(nsamp); run_bounds_f32(); run_bounds_f64(); }
    else
        {
        run_f32(0, nsamp);
        run_f64(nsamp);
        run_bounds_f32();
        run_bounds_f64();
        }
#else
    if (strcmp(mode, "f64") == 0)
        fprintf(stderr, "ulpcheck: this host's long double has no precision beyond double; run f64 on x86-64 Linux\n");
    else
        {
        run_f32(strcmp(mode, "f32") == 0, nsamp);
        run_bounds_f32();
        }
#endif
    return 0;
    }
