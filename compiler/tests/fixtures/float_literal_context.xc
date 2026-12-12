// float_literal_context.xc — an unsuffixed floating literal takes the
// precision of the expression it is in (#1340): beside a double, or where the
// result is a double (an initialiser, an assignment, a parameter, a return),
// it is a double; in a float context it is a float; with no typed context
// (literals alone as a variadic argument, or with auto) it is a double, as in
// C. Folding works in that precision, so `0.1 + 0.2` given to a double is
// 0.30000000000000004 at every optimisation level, and given to a float it
// still folds in single precision. The `f` suffix still fixes the width, and
// a part of integers alone keeps its integer arithmetic. Given to a function
// with a float and a double overload, an unsuffixed literal takes the double
// one, as in C; a function with only a float version still takes it.
#import "Stdio.xc"
#import "Math.xc"

double half(double v) { return v * 0.5; }
double ret(void) { return 0.1 + 0.2; }
double arg(double v) { return v; }
float fret(void) { return 0.1 + 0.2; }
float farg(float v) { return v; }

class Ov : Object
    {
    static i32 f(float v) { return 1; }
    static i32 f(double v) { return 2; }
    static float g(float v) { return v; }
    }

void main(void)
    {
    double x = 1.0;
    double y = x * 0.1;
    double z = 0.1;
    double s = 0.1 + 0.2;
    double a;
    a = 0.1 + 0.2;
    double neg = -(0.1 + 0.2);
    double chain = 0.1 * 3.0 - 0.2;
    double idiv = (1 / 2) * 0.5 + 0.1;
    float f = 0.1 + 0.2;
    float fx = 1.0f;
    float fm = fx * (0.1 + 0.2);
    double fs = 0.1f + 0.2f;
    auto h = 0.1 + 0.2;
    auto h1 = 0.1;
    Stdio.printf("init %.17g %.17g %.17g\n", y, z, s);
    Stdio.printf("assign %.17g\n", a);
    Stdio.printf("neg %.17g chain %.17g idiv %.17g\n", neg, chain, idiv);
    Stdio.printf("float %.9g %.9g fsuffix %.17g\n", f, fm, fs);
    Stdio.printf("auto %.17g %.17g size %u %u\n", h, h1, (u32)sizeof(h), (u32)sizeof(h1));
    Stdio.printf("variadic %.17g %.17g\n", 0.1, 0.1 + 0.2);
    Stdio.printf("return %.17g %.9g\n", ret(), fret());
    Stdio.printf("argument %.17g %.9g\n", arg(0.1 + 0.2), farg(0.1 + 0.2));
    Stdio.printf("mixed %.17g %.17g\n", x * (0.1 + 0.2), half(0.1 + 0.2));
    Stdio.printf("overload atan %.17g sqrt %.17g\n", Math.atan(1.0), Math.sqrt(2.0));
    Stdio.printf("overload f %d %d %d g %.9g\n", Ov.f(0.1), Ov.f(0.1f), Ov.f(0.1 + 0.2), Ov.g(0.1));
    }
