//xtc-na: xt6502 — it checks 12 digits and angles up to 1e300; xt6502 states 1e-7 below 1.6e6 (#1521), which trig_bound checks
// trig_reduce — sin, cos and tan where reducing the angle by a multiple of
// pi/2 needs many bits of pi (#1477, and #1521 on xt6502): next to multiples
// of pi/2, at large multiples, at 1e6 to 1e300, and at
// 6381956970095103 * 2^797, the double closest to a multiple of pi/2
// relative to its size. Printed to 12
// significant figures: a reduction that keeps too few bits of pi gets the
// results near zero wrong in their leading digits.
#import "Stdio.xc"
#import "Math.xc"

void show(string name, double x)
{
    Stdio.printf("%s sin %.12g cos %.12g tan %.12g\n", name, Math.sin(x), Math.cos(x), Math.tan(x));
}

i32 main(void)
{
    double h = 1.5707963267948966d;   // pi/2 rounded to a double
    show("pi/2", h);
    show("pi", 2.0d * h);
    show("3pi/2", 3.0d * h);
    show("3pi", 6.0d * h);
    show("29pi/2", 29.0d * h);
    show("355", 355.0d);
    show("1000pi/2", 1000.0d * h);
    show("636619pi/2", 636619.0d * h);
    show("1e6", 1.0e6d);
    show("1e10", 1.0e10d);
    show("1e15", 1.0e15d);
    show("1e22", 1.0e22d);
    show("1e100", 1.0e100d);
    show("1e300", 1.0e300d);
    show("-1e300", -1.0e300d);
    double hard = 6381956970095103.0d;
    for (i32 i = 0; i < 797; i++)
        hard = hard * 2.0d;
    show("hard", hard);
    return 0;
}
