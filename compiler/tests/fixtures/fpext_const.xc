// fpext_const.xc — a double initialised from an f32 literal.
//
// An `f` literal given to a double is widened, which is exact: the double
// holds the float's value, sign and all. The optimiser folds the widening of
// a constant into a double constant; the bits must be the ones the run-time
// conversion makes. -0.0f keeps its sign, a float denormal becomes the normal
// double of the same value, 0.1f stays the float 0.1 (not the double 0.1), and
// a NaN (made from explicit bits: a NaN's sign from 0.0 / 0.0 is the CPU's)
// is widened by the hardware, quiet and with its payload. Printed as bits, the
// exact answer on every target.
#import "Stdio.xc"

void show(u8* what, double d)
    {
    Stdio.printf("%s %016llx\n", what, *(u64*)&d);
    }

i32 main(void)
    {
    double z = 0.0f;
    double nz = -0.0f;
    double den = 1e-40f;
    double big = 3.4028235e38f;
    double tenth = 0.1f;
    double one = 1.0f;
    show("0.0", z);
    show("-0.0", nz);
    show("1e-40", den);
    show("3.4028235e38", big);
    show("0.1", tenth);
    show("1.0", one);
    // The NaN from explicit bits (quiet, positive, a payload), so every CPU
    // widens the same input: a NaN made by 0.0 / 0.0 is negative on x86-64
    // and positive on arm64.
    u32 qb = (u32)$7FC12340;
    float qp = *(float*)&qb;
    double dq = (double)qp;
    show("nan", dq);
    return 0;
    }
