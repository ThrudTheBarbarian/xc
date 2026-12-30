// math_deterministic_edges.xc — the IEEE 754 / C Annex F edge values of
// Math.exp, Math.ln, Math.pow and Math.tanh, float and double (#2107),
// printed as bit patterns: infinities, signed zeros, NaNs (canonical quiet
// out), subnormals, overflow and underflow boundaries, negative bases with
// integer and non-integer exponents. Every CPU target prints the same lines.
//
//xtc-na: xt6502, m68k — their size-first Math stays outside the guarantee
#import "Stdio.xc"
#import "Math.xc"

float f32b(u32 b) { return *(float*)&b; }
double f64b(u64 b) { return *(double*)&b; }
void pf(u8* n, float v)
    {
    u32 b = *(u32*)&v;
    if ((b & (u32)0x7FFFFFFF) > (u32)0x7F800000) b = (u32)0x7FC00000;
    Stdio.printf("%s %08x\n", n, b);
    }
void pd(u8* n, double v)
    {
    u64 b = *(u64*)&v;
    if ((b & (u64)0x7FFFFFFFFFFFFFFF) > (u64)0x7FF0000000000000) b = (u64)0x7FF8000000000000;
    Stdio.printf("%s %016llx\n", n, b);
    }

i32 main(void)
    {
    float pz = f32b((u32)0x00000000);
    float nz = f32b((u32)0x80000000);
    float pi = f32b((u32)0x7F800000);
    float ni = f32b((u32)0xFF800000);
    float pn = f32b((u32)0x7FC00000);
    float sn = f32b((u32)0x7FA00001);
    float one = 1.0;
    float mone = -1.0;
    float sub = f32b((u32)0x00000001);
    float maxf = f32b((u32)0x7F7FFFFF);
    double dpz = f64b((u64)0x0000000000000000);
    double dnz = f64b((u64)0x8000000000000000);
    double dpi = f64b((u64)0x7FF0000000000000);
    double dni = f64b((u64)0xFFF0000000000000);
    double dpn = f64b((u64)0x7FF8000000000000);
    double dsn = f64b((u64)0x7FF4000000000001);
    double dsub = f64b((u64)0x0000000000000001);
    double dmax = f64b((u64)0x7FEFFFFFFFFFFFFF);

    pf("exp 0", Math.exp(pz));
    pf("exp -0", Math.exp(nz));
    pf("exp 1", Math.exp(one));
    pf("exp -1", Math.exp(mone));
    pf("exp inf", Math.exp(pi));
    pf("exp -inf", Math.exp(ni));
    pf("exp nan", Math.exp(pn));
    pf("exp snan", Math.exp(sn));
    pf("exp sub", Math.exp(sub));
    pf("exp 88.72283", Math.exp(88.72283172607421875));
    pf("exp 88.72284", Math.exp(88.72283935546875));
    pf("exp 100", Math.exp(100.0));
    pf("exp -87.3365", Math.exp(-87.3365478515625));
    pf("exp -103.97207", Math.exp(-103.972076416015625));
    pf("exp -103.97208", Math.exp(-103.97208404541015625));
    pf("exp -110", Math.exp(-110.0));
    pf("exp 2^-26", Math.exp(f32b((u32)0x32800000)));
    pf("exp 2^-24", Math.exp(f32b((u32)0x33800000)));
    pf("ln 0", Math.ln(pz));
    pf("ln -0", Math.ln(nz));
    pf("ln 1", Math.ln(one));
    pf("ln 2", Math.ln(2.0));
    pf("ln 0.5", Math.ln(0.5));
    pf("ln sub", Math.ln(sub));
    pf("ln max", Math.ln(maxf));
    pf("ln -1", Math.ln(mone));
    pf("ln -2", Math.ln(-2.0));
    pf("ln -sub", Math.ln(f32b((u32)0x80000001)));
    pf("ln inf", Math.ln(pi));
    pf("ln -inf", Math.ln(ni));
    pf("ln nan", Math.ln(pn));
    pf("ln 1+ulp", Math.ln(f32b((u32)0x3F800001)));
    pf("ln 1-ulp", Math.ln(f32b((u32)0x3F7FFFFF)));
    pf("tanh 0", Math.tanh(pz));
    pf("tanh -0", Math.tanh(nz));
    pf("tanh inf", Math.tanh(pi));
    pf("tanh -inf", Math.tanh(ni));
    pf("tanh nan", Math.tanh(pn));
    pf("tanh 2^-27", Math.tanh(f32b((u32)0x32000000)));
    pf("tanh 2^-26", Math.tanh(f32b((u32)0x32800000)));
    pf("tanh -2^-26", Math.tanh(f32b((u32)0xB2800000)));
    pf("tanh 0.0625", Math.tanh(0.0625));
    pf("tanh -0.0625", Math.tanh(-0.0625));
    pf("tanh 0.062501", Math.tanh(f32b((u32)0x3D800001)));
    pf("tanh 0.5", Math.tanh(0.5));
    pf("tanh 1", Math.tanh(one));
    pf("tanh 1.5", Math.tanh(1.5));
    pf("tanh 9", Math.tanh(9.0));
    pf("tanh 9.02", Math.tanh(9.02));
    pf("tanh 9.021", Math.tanh(f32b((u32)0x41106010)));
    pf("tanh 20", Math.tanh(20.0));
    pf("tanh -20", Math.tanh(-20.0));
    pf("tanh 1000", Math.tanh(1000.0));

    pf("pow 0^3", Math.pow(pz, 3.0));
    pf("pow 0^-3", Math.pow(pz, -3.0));
    pf("pow 0^2", Math.pow(pz, 2.0));
    pf("pow 0^-2", Math.pow(pz, -2.0));
    pf("pow 0^0.5", Math.pow(pz, 0.5));
    pf("pow 0^-0.5", Math.pow(pz, -0.5));
    pf("pow 0^0", Math.pow(pz, pz));
    pf("pow 0^-0", Math.pow(pz, nz));
    pf("pow -0^3", Math.pow(nz, 3.0));
    pf("pow -0^-3", Math.pow(nz, -3.0));
    pf("pow -0^2", Math.pow(nz, 2.0));
    pf("pow -0^-2", Math.pow(nz, -2.0));
    pf("pow -0^0.5", Math.pow(nz, 0.5));
    pf("pow -0^1.5", Math.pow(nz, 1.5));
    pf("pow 1^nan", Math.pow(one, pn));
    pf("pow 1^inf", Math.pow(one, pi));
    pf("pow 1^-inf", Math.pow(one, ni));
    pf("pow -1^inf", Math.pow(mone, pi));
    pf("pow -1^-inf", Math.pow(mone, ni));
    pf("pow -1^0.5", Math.pow(mone, 0.5));
    pf("pow -1^3", Math.pow(mone, 3.0));
    pf("pow -1^-3", Math.pow(mone, -3.0));
    pf("pow -1^2", Math.pow(mone, 2.0));
    pf("pow nan^0", Math.pow(pn, pz));
    pf("pow nan^1", Math.pow(pn, one));
    pf("pow nan^nan", Math.pow(pn, pn));
    pf("pow 2^nan", Math.pow(2.0, pn));
    pf("pow 2^inf", Math.pow(2.0, pi));
    pf("pow 2^-inf", Math.pow(2.0, ni));
    pf("pow 0.5^inf", Math.pow(0.5, pi));
    pf("pow 0.5^-inf", Math.pow(0.5, ni));
    pf("pow -2^inf", Math.pow(-2.0, pi));
    pf("pow -0.5^inf", Math.pow(-0.5, pi));
    pf("pow -2^3", Math.pow(-2.0, 3.0));
    pf("pow -2^4", Math.pow(-2.0, 4.0));
    pf("pow -2^-3", Math.pow(-2.0, -3.0));
    pf("pow -2^0.5", Math.pow(-2.0, 0.5));
    pf("pow -2^1.5", Math.pow(-2.0, 1.5));
    pf("pow -2^1e9", Math.pow(-2.0, 1000000000.0));
    pf("pow -2^1e9+1", Math.pow(-2.0, 1000000001.0));
    pf("pow -0.5^-3", Math.pow(-0.5, -3.0));
    pf("pow inf^2", Math.pow(pi, 2.0));
    pf("pow inf^-2", Math.pow(pi, -2.0));
    pf("pow -inf^2", Math.pow(ni, 2.0));
    pf("pow -inf^3", Math.pow(ni, 3.0));
    pf("pow -inf^-2", Math.pow(ni, -2.0));
    pf("pow -inf^-3", Math.pow(ni, -3.0));
    pf("pow 2^0", Math.pow(2.0, pz));
    pf("pow 2^-0", Math.pow(2.0, nz));
    pf("pow 3^1", Math.pow(3.0, one));
    pf("pow 3^-1", Math.pow(3.0, mone));
    pf("pow 2^0.5", Math.pow(2.0, 0.5));
    pf("pow 2^-0.5", Math.pow(2.0, -0.5));
    pf("pow 2^24", Math.pow(2.0, 16777216.0));
    pf("pow 2^128", Math.pow(2.0, 128.0));
    pf("pow 2^-149", Math.pow(2.0, -149.0));
    pf("pow 2^-150", Math.pow(2.0, -150.0));
    pf("pow 2^10i16", Math.pow(2.0, (i16)10));
    pf("pow -2^3i16", Math.pow(-2.0, (i16)3));
    pf("pow sub^2", Math.pow(sub, 2.0));

    // double
    pd("dexp 1", Math.exp(1.0));
    pd("dexp -0", Math.exp(dnz));
    pd("dexp inf", Math.exp(dpi));
    pd("dexp -inf", Math.exp(dni));
    pd("dexp nan", Math.exp(dpn));
    pd("dexp snan", Math.exp(dsn));
    pd("dexp sub", Math.exp(dsub));
    pd("dexp 709.7827", Math.exp(709.782712893384));
    pd("dexp 709.7827+", Math.exp(709.7827128933841));
    pd("dexp 710", Math.exp(710.0));
    pd("dexp -700", Math.exp(-700.0));
    pd("dexp -745", Math.exp(-745.0));
    pd("dexp -745.1332", Math.exp(-745.1332191019411));
    pd("dexp -746", Math.exp(-746.0));
    pd("dexp -760", Math.exp(-760.0));
    pd("dexp 2^-54", Math.exp(f64b((u64)0x3C90000000000000)));
    pd("dexp 2^-53", Math.exp(f64b((u64)0x3CA0000000000000)));
    pd("dln 0", Math.ln(dpz));
    pd("dln -0", Math.ln(dnz));
    pd("dln 1", Math.ln(1.0));
    pd("dln 2", Math.ln(2.0));
    pd("dln sub", Math.ln(dsub));
    pd("dln max", Math.ln(dmax));
    pd("dln -1", Math.ln(-1.0));
    pd("dln inf", Math.ln(dpi));
    pd("dln -inf", Math.ln(dni));
    pd("dln nan", Math.ln(dpn));
    pd("dln 1+ulp", Math.ln(f64b((u64)0x3FF0000000000001)));
    pd("dln 1-ulp", Math.ln(f64b((u64)0x3FEFFFFFFFFFFFFF)));
    pd("dln 1+2^-52", Math.ln(1.0 + 2.220446049250313e-16));
    pd("dln 1-2^-53", Math.ln(1.0 - 1.1102230246251565e-16));
    pd("dtanh 0", Math.tanh(dpz));
    pd("dtanh -0", Math.tanh(dnz));
    pd("dtanh inf", Math.tanh(dpi));
    pd("dtanh -inf", Math.tanh(dni));
    pd("dtanh nan", Math.tanh(dpn));
    pd("dtanh 2^-54", Math.tanh(f64b((u64)0x3C90000000000000)));
    pd("dtanh 2^-20", Math.tanh(9.5367431640625e-07));
    pd("dtanh -2^-20", Math.tanh(-9.5367431640625e-07));
    pd("dtanh 0.5", Math.tanh(0.5));
    pd("dtanh -1.5", Math.tanh(-1.5));
    pd("dtanh 18.7", Math.tanh(18.7));
    pd("dtanh 18.72", Math.tanh(18.72));
    pd("dtanh 19.1", Math.tanh(19.1));
    pd("dtanh 19.2", Math.tanh(19.2));
    pd("dtanh -30", Math.tanh(-30.0));
    pd("dpow 0^3", Math.pow(dpz, 3.0));
    pd("dpow 0^-3", Math.pow(dpz, -3.0));
    pd("dpow -0^3", Math.pow(dnz, 3.0));
    pd("dpow -0^-2", Math.pow(dnz, -2.0));
    pd("dpow 1^nan", Math.pow(1.0, dpn));
    pd("dpow nan^0", Math.pow(dpn, dpz));
    pd("dpow -1^inf", Math.pow(-1.0, dpi));
    pd("dpow -2^3", Math.pow(-2.0, 3.0));
    pd("dpow -2^4", Math.pow(-2.0, 4.0));
    pd("dpow -2^0.5", Math.pow(-2.0, 0.5));
    pd("dpow -2^2^31+1", Math.pow(-2.0, 2147483649.0));
    pd("dpow -2^2^53", Math.pow(-2.0, 9007199254740992.0));
    pd("dpow 2^inf", Math.pow(2.0, dpi));
    pd("dpow 2^-inf", Math.pow(2.0, dni));
    pd("dpow 0.5^inf", Math.pow(0.5, dpi));
    pd("dpow 0.5^-inf", Math.pow(0.5, dni));
    pd("dpow inf^-2", Math.pow(dpi, -2.0));
    pd("dpow -inf^3", Math.pow(dni, 3.0));
    pd("dpow -inf^-3", Math.pow(dni, -3.0));
    pd("dpow 2^0.5", Math.pow(2.0, 0.5));
    pd("dpow 2^1024", Math.pow(2.0, 1024.0));
    pd("dpow 2^-1074", Math.pow(2.0, -1074.0));
    pd("dpow 2^-1075", Math.pow(2.0, -1075.0));
    pd("dpow 2^-3-i32", Math.pow(2.0, (i32)-3));
    pd("dpow -2^3-i32", Math.pow(-2.0, (i32)3));
    pd("dpow 2^10-u32", Math.pow(2.0, (u32)10));
    pd("dpow 1e308*10", Math.pow(1.0e308, 10.0));
    pd("dpow 1e-308*10", Math.pow(1.0e-308, 10.0));
    return 0;
    }
