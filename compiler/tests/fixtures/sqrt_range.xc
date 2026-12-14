// sqrt_range — Math.sqrt of a double within 1 ulp of the true root across
// the whole range, from a subnormal to the largest double, and its special
// cases: NaN for a negative argument; +-0, +inf and NaN as they are (#1539).
// The expected roots are the doubles nearest the true ones.
#import "Stdio.xc"
#import "Math.xc"

void check(string name, double x, double want)
{
    double d = Math.sqrt(x) - want;
    if (d < 0.0d)
        d = 0.0d - d;
    Stdio.printf("%s %s\n", name, d <= want * 2.3e-16d ? "ok" : "off");
}

void show(string name, double v)
{
    if (v != v)
        Stdio.printf("%s nan\n", name);
    else if (v == 0.0d)
        Stdio.printf("%s %s\n", name, 1.0d / v < 0.0d ? "-0" : "0");
    else if (v - v != 0.0d)
        Stdio.printf("%s inf\n", name);
    else
        Stdio.printf("%s %.6f\n", name, v);
}

i32 main(void)
{
    check("2", 2.0d, 1.4142135623730951d);
    check("0.25", 0.25d, 0.5d);
    check("1e300", 1.0e300d, 1e+150d);
    check("1e-300", 1.0e-300d, 1e-150d);
    check("max", 1.7976931348623157e308d, 1.3407807929942596e+154d);
    check("min normal", 2.2250738585072014e-308d, 1.4916681462400413e-154d);
    check("subnormal", 4.9e-324d, 2.2227587494850775e-162d);
    double z = 0.0d;
    show("-4", Math.sqrt(-4.0d));
    show("0", Math.sqrt(z));
    show("-0", Math.sqrt(z * -1.0d));
    show("inf", Math.sqrt(1.0d / z));
    show("nan", Math.sqrt(z / z));
    show("1", Math.sqrt(1.0d));
    return 0;
}
