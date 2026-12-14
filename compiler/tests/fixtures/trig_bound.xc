// trig_bound — sin, cos and tan of a double within 1e-7 relative of the
// true value, including next to multiples of pi/2, where the result is
// near zero (or, for tan, very large) and must keep its sign and stay
// finite. The bound is the one xt6502 states for these functions (#1521);
// the other targets are within an ulp. The expected values are the doubles
// nearest the true ones.
#import "Stdio.xc"
#import "Math.xc"

bool near(double got, double want)
{
    double d = got - want;
    if (d < 0.0d)
        d = 0.0d - d;
    double m = want < 0.0d ? 0.0d - want : want;
    return d <= m * 1.0e-7d;
}

void check(string name, double x, double s, double c, double t)
{
    Stdio.printf("%s %s %s %s\n", name, near(Math.sin(x), s) ? "ok" : "sin off",
                 near(Math.cos(x), c) ? "ok" : "cos off", near(Math.tan(x), t) ? "ok" : "tan off");
}

i32 main(void)
{
    double h = 1.5707963267948966d;   // pi/2 rounded to a double
    check("0.5", 0.5d, 0.479425538604203d, 0.8775825618903728d, 0.5463024898437905d);
    check("-2", -2.0d, -0.9092974268256817d, -0.4161468365471424d, 2.185039863261519d);
    check("pi/2", h, 1.0d, 6.123233995736766e-17d, 1.633123935319537e+16d);
    check("pi", 2.0d * h, 1.2246467991473532e-16d, -1.0d, -1.2246467991473532e-16d);
    check("3pi/2", 3.0d * h, -1.0d, -1.8369701987210297e-16d, 5443746451065123.0d);
    check("3pi", 6.0d * h, 3.6739403974420594e-16d, -1.0d, -3.6739403974420594e-16d);
    check("29pi/2", 29.0d * h, 1.0d, -6.189806365883577e-19d, -1.6155594228467482e+18d);
    check("355", 355.0d, -3.014435335948845e-05d, -0.999999999545659d, 3.0144353373184265e-05d);
    check("1000pi/2", 1000.0d * h, -1.6070832296378168e-13d, 1.0d, -1.6070832296378168e-13d);
    check("636619pi/2", 636619.0d * h, -1.0d, -2.181673489219482e-11d, 45836373084.304245d);
    check("1e6", 1000000.0d, -0.34999350217129294d, 0.9367521275331447d, -0.373624453987599d);
    return 0;
}
