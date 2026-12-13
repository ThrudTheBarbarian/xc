// math_more_small — every function math_more checks (#1469), once each with
// its main edge cases, in a program small enough for xt6502's 64 KB and
// printed with %.9f rather than %g, so that one expected output serves every
// target. math_more has the full set.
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
        Stdio.printf("%s %.9f\n", name, v);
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
        Stdio.printf("%s %.6f\n", name, (double)v);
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
    show("asin 2", Math.asin(2.0d));
    show("acos -1", Math.acos(-1.0d));

    show("atan2 1 -1", Math.atan2(1.0d, -1.0d));
    show("atan2 0 -0", Math.atan2(z, nz));
    show("atan2 -0 -0", Math.atan2(nz, nz));

    show("sinh 0.5", Math.sinh(0.5d));
    show("cosh -2", Math.cosh(-2.0d));
    show("tanh -2", Math.tanh(-2.0d));
    show("tanh -0", Math.tanh(nz));

    show("log10 1000", Math.log10(1000.0d));
    show("log10 0", Math.log10(z));
    show("log10 -1", Math.log10(-1.0d));
    show("log2 8", Math.log2(8.0d));

    show("hypot 3 4", Math.hypot(3.0d, 4.0d));
    show("hypot inf nan", Math.hypot(inf, nan));
    show("cbrt -8", Math.cbrt(-8.0d));

    show("floor -2.5", Math.floor(-2.5d));
    show("ceil -0.4", Math.ceil(-0.4d));
    show("round 2.5", Math.round(2.5d));
    show("round -0.5", Math.round(-0.5d));
    show("trunc -2.7", Math.trunc(-2.7d));

    show("fmod -5.5 2", Math.fmod(-5.5d, 2.0d));
    show("fmod 5 0", Math.fmod(5.0d, z));
    show("fmod -0 3", Math.fmod(nz, 3.0d));

    flag("isNaN nan", Math.isNaN(nan));
    flag("isFinite inf", Math.isFinite(inf));

    float fz = (float)0.0d;
    float finf = (float)1.0d / fz;
    float fnan = fz / fz;
    showf("asinf 0.5", Math.asin((float)0.5d));
    showf("roundf -1.5", Math.round((float)-1.5d));
    flag("isNaNf nan", Math.isNaN(fnan));
    flag("isFinitef inf", Math.isFinite(finf));
    return 0;
}
