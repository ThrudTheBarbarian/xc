// atan_bound — atan, asin, acos and atan2 of a double within 1e-7 relative
// of the true value, the bound xt6502 states for them (the other targets
// are within an ulp). The expected values are the doubles nearest the true
// ones.
#import "Stdio.xc"
#import "Math.xc"

void check(string name, double got, double want)
{
    double d = got - want;
    if (d < 0.0d)
        d = 0.0d - d;
    double m = want < 0.0d ? 0.0d - want : want;
    Stdio.printf("%s %s\n", name, d <= m * 1.0e-7d ? "ok" : "off");
}

i32 main(void)
{
    check("atan 0.3", Math.atan(0.3d), 0.2914567944778671d);
    check("atan -0.9", Math.atan(-0.9d), -0.7328151017865067d);
    check("atan 1", Math.atan(1.0d), 0.7853981633974483d);
    check("atan 7", Math.atan(7.0d), 1.4288992721907328d);
    check("atan 1e10", Math.atan(1.0e10d), 1.5707963266948965d);
    check("asin 0.5", Math.asin(0.5d), 0.5235987755982988d);
    check("asin -0.999", Math.asin(-0.999d), -1.526071239626163d);
    check("acos 0.1", Math.acos(0.1d), 1.4706289056333368d);
    check("acos -0.75", Math.acos(-0.75d), 2.4188584057763776d);
    check("atan2 1 -2", Math.atan2(1.0d, -2.0d), 2.677945044588987d);
    check("atan2 -3 -0.5", Math.atan2(-3.0d, -0.5d), -1.7359450042095235d);
    return 0;
}
