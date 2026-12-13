//xtc-na: xt6502 — too large for its 64 KB, and its printf has no %g; math_more_small covers it there
// math_more — Math's asin, acos, atan2, sinh, cosh, tanh, log10, log2,
// hypot, cbrt, floor, ceil, round, trunc, fmod, isNaN and isFinite (#1469),
// double and float, on ordinary values and on the edge values IEEE 754 and
// C's Annex F give them: NaN for asin/acos of |x| > 1, -infinity for the
// logarithms of 0, NaN for fmod(x, 0), pi for atan2(0, -0), +infinity for
// hypot(inf, NaN), halfway cases rounded away from zero, and so on. Values
// print to 12 significant figures (6 for float), so libraries that differ
// in the last ulp agree; NaN, the infinities and -0 print exactly.
#import "Stdio.xc"
#import "Math.xc"

void show(string name, double v)
{
    if (v != v)
        Stdio.printf("%s nan\n", name);
    else if (v == 1.0d / 0.0d)
        Stdio.printf("%s inf\n", name);
    else if (v == -1.0d / 0.0d)
        Stdio.printf("%s -inf\n", name);
    else if (v == 0.0d)
        Stdio.printf("%s %s\n", name, 1.0d / v < 0.0d ? "-0" : "0");
    else
        Stdio.printf("%s %.12g\n", name, v);
}

void showf(string name, float v)
{
    if (v != v)
        Stdio.printf("%s nan\n", name);
    else if ((double)v == 1.0d / 0.0d)
        Stdio.printf("%s inf\n", name);
    else if ((double)v == -1.0d / 0.0d)
        Stdio.printf("%s -inf\n", name);
    else if (v == (float)0.0d)
        Stdio.printf("%s %s\n", name, 1.0d / (double)v < 0.0d ? "-0" : "0");
    else
        Stdio.printf("%s %.6g\n", name, (double)v);
}

void flag(string name, bool b)
{
    Stdio.printf("%s %s\n", name, b ? "yes" : "no");
}

i32 main(void)
{
    double z = 0.0d;
    double inf = 1.0d / z;
    double nan = z / z;
    double nz = -z;

    show("asin 0.5", Math.asin(0.5d));
    show("asin -1", Math.asin(-1.0d));
    show("asin 1", Math.asin(1.0d));
    show("asin 2", Math.asin(2.0d));
    show("asin -0", Math.asin(nz));
    show("acos 0.5", Math.acos(0.5d));
    show("acos -1", Math.acos(-1.0d));
    show("acos 1", Math.acos(1.0d));
    show("acos 1.5", Math.acos(1.5d));

    show("atan2 1 1", Math.atan2(1.0d, 1.0d));
    show("atan2 1 -1", Math.atan2(1.0d, -1.0d));
    show("atan2 -1 -1", Math.atan2(-1.0d, -1.0d));
    show("atan2 0 -0", Math.atan2(z, nz));
    show("atan2 -0 -0", Math.atan2(nz, nz));
    show("atan2 0 0", Math.atan2(z, z));
    show("atan2 1 0", Math.atan2(1.0d, z));
    show("atan2 inf inf", Math.atan2(inf, inf));
    show("atan2 nan 1", Math.atan2(nan, 1.0d));

    show("sinh 0.5", Math.sinh(0.5d));
    show("sinh -2", Math.sinh(-2.0d));
    show("sinh -0", Math.sinh(nz));
    show("sinh 1000", Math.sinh(1000.0d));
    show("sinh nan", Math.sinh(nan));
    show("cosh 0.5", Math.cosh(0.5d));
    show("cosh -2", Math.cosh(-2.0d));
    show("cosh 0", Math.cosh(z));
    show("cosh 1000", Math.cosh(1000.0d));
    show("tanh 0.5", Math.tanh(0.5d));
    show("tanh -2", Math.tanh(-2.0d));
    show("tanh 30", Math.tanh(30.0d));
    show("tanh -0", Math.tanh(nz));
    show("tanh inf", Math.tanh(inf));
    show("tanh -inf", Math.tanh(-inf));

    show("log10 1000", Math.log10(1000.0d));
    show("log10 0.5", Math.log10(0.5d));
    show("log10 0", Math.log10(z));
    show("log10 -1", Math.log10(-1.0d));
    show("log10 inf", Math.log10(inf));
    show("log2 8", Math.log2(8.0d));
    show("log2 0.1", Math.log2(0.1d));
    show("log2 0", Math.log2(z));
    show("log2 -0", Math.log2(nz));
    show("log2 -2", Math.log2(-2.0d));

    show("hypot 3 4", Math.hypot(3.0d, 4.0d));
    show("hypot 1e300 1e300", Math.hypot(1.0e300d, 1.0e300d));
    show("hypot inf nan", Math.hypot(inf, nan));
    show("hypot nan 1", Math.hypot(nan, 1.0d));
    show("hypot -0 -0", Math.hypot(nz, nz));
    show("cbrt 27", Math.cbrt(27.0d));
    show("cbrt -8", Math.cbrt(-8.0d));
    show("cbrt 2", Math.cbrt(2.0d));
    show("cbrt -0", Math.cbrt(nz));
    show("cbrt inf", Math.cbrt(inf));

    show("floor 2.5", Math.floor(2.5d));
    show("floor -2.5", Math.floor(-2.5d));
    show("floor -0", Math.floor(nz));
    show("floor -0.4", Math.floor(-0.4d));
    show("ceil 2.5", Math.ceil(2.5d));
    show("ceil -2.5", Math.ceil(-2.5d));
    show("ceil -0.4", Math.ceil(-0.4d));
    show("round 2.5", Math.round(2.5d));
    show("round -2.5", Math.round(-2.5d));
    show("round 0.5", Math.round(0.5d));
    show("round -0.5", Math.round(-0.5d));
    show("round 1.4999", Math.round(1.4999d));
    show("round -0", Math.round(nz));
    show("round 4503599627370497", Math.round(4503599627370497.0d));
    show("trunc 2.7", Math.trunc(2.7d));
    show("trunc -2.7", Math.trunc(-2.7d));
    show("trunc -0.3", Math.trunc(-0.3d));
    show("trunc inf", Math.trunc(inf));

    show("fmod 5.5 2", Math.fmod(5.5d, 2.0d));
    show("fmod -5.5 2", Math.fmod(-5.5d, 2.0d));
    show("fmod 5.5 -2", Math.fmod(5.5d, -2.0d));
    show("fmod 5 0", Math.fmod(5.0d, z));
    show("fmod 0 3", Math.fmod(z, 3.0d));
    show("fmod -0 3", Math.fmod(nz, 3.0d));
    show("fmod inf 2", Math.fmod(inf, 2.0d));
    show("fmod 5 inf", Math.fmod(5.0d, inf));
    show("fmod 1e17 3", Math.fmod(1.0e17d, 3.0d));

    flag("isNaN nan", Math.isNaN(nan));
    flag("isNaN 1", Math.isNaN(1.0d));
    flag("isNaN inf", Math.isNaN(inf));
    flag("isFinite 1", Math.isFinite(1.0d));
    flag("isFinite inf", Math.isFinite(inf));
    flag("isFinite nan", Math.isFinite(nan));
    flag("isFinite -0", Math.isFinite(nz));

    float fz = (float)0.0d;
    float finf = (float)1.0d / fz;
    float fnan = fz / fz;
    showf("asinf 0.5", Math.asin((float)0.5d));
    showf("asinf 2", Math.asin((float)2.0d));
    showf("acosf 0.25", Math.acos((float)0.25d));
    showf("atan2f 0 -0", Math.atan2(fz, -fz));
    showf("atan2f -1 -1", Math.atan2((float)-1.0d, (float)-1.0d));
    showf("sinhf 1", Math.sinh((float)1.0d));
    showf("coshf 1", Math.cosh((float)1.0d));
    showf("tanhf 1", Math.tanh((float)1.0d));
    showf("log10f 0", Math.log10(fz));
    showf("log10f 200", Math.log10((float)200.0d));
    showf("log2f 3", Math.log2((float)3.0d));
    showf("log2f -1", Math.log2((float)-1.0d));
    showf("hypotf 5 12", Math.hypot((float)5.0d, (float)12.0d));
    showf("hypotf inf nan", Math.hypot(finf, fnan));
    showf("cbrtf -27", Math.cbrt((float)-27.0d));
    showf("floorf -1.5", Math.floor((float)-1.5d));
    showf("ceilf -1.5", Math.ceil((float)-1.5d));
    showf("roundf -1.5", Math.round((float)-1.5d));
    showf("roundf 0.5", Math.round((float)0.5d));
    showf("truncf -1.5", Math.trunc((float)-1.5d));
    showf("fmodf 7 -3", Math.fmod((float)7.0d, (float)-3.0d));
    showf("fmodf 1 0", Math.fmod((float)1.0d, fz));
    flag("isNaNf nan", Math.isNaN(fnan));
    flag("isFinitef inf", Math.isFinite(finf));
    flag("isFinitef 2", Math.isFinite((float)2.0d));
    return 0;
}
