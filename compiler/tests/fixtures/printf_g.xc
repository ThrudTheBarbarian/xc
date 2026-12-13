// printf_g — %g and %e as C prints them (#1478): %g's significant digits,
// its choice of fixed or exponent form, its dropped trailing zeros, %e's
// two-digit exponent, rounding that carries into a new digit, ties and
// near-ties, -0 and the infinities, with and without a precision. (Not NaN:
// the sign of 0/0 differs between processors, and C prints it.)
#import "Stdio.xc"

i32 main(void)
{
    double z = 0.0d;
    Stdio.printf("%g %g %g %g\n", 3.0d, 0.5d, 100.0d, 1234567.0d);
    Stdio.printf("%g %g %g %g\n", 123456.0d, 0.0001d, 0.00001234d, 1.0e-10d);
    Stdio.printf("%.12g %.12g %.3g %.1g\n", 3.14159265358979d, 2.0d / 3.0d, 99.96d, 0.95d);
    Stdio.printf("%.0g %.2g %.10g %.17g\n", 7.5d, 1.0e300d, 1.0e22d, 0.1d);
    Stdio.printf("%g %g %g %g\n", z, -z, 1.0d / z, -1.0d / z);
    Stdio.printf("%g\n", -2.5e-300d);
    Stdio.printf("%e %e %e\n", 3.0d, 0.000123d, -6.02214076e23d);
    Stdio.printf("%.2e %.0e %.3e %e\n", 9.996d, 25.0d, 1.0e-300d, z);
    Stdio.printf("%lg %le\n", 1.5d, 1.5d);
    return 0;
}
