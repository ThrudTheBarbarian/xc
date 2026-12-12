// f64_literal_digits.xc — an f64 context takes an unsuffixed float literal
// from its digits, rounded once to double, as a pack does: `f64 a = 0.1;` is
// the double nearest 0.1, and `f64 b = 1.0e39;` is finite. Every way a literal
// meets an f64 is here: a declaration, an assignment and a compound one, a
// return, an argument (a function, a method, an overload set agreeing on the
// parameter), struct, class and array initialisers, binary operations and
// comparisons with an f64 operand, the conditional operator, a cast, a par
// block, a tensor<f64> expression, and global, static local and static ivar
// initialisers, folded at compile time. Negated literals and exponents too.
// A variadic argument is promoted to double, so it takes the double too, and
// so does an `auto` initialiser, which has no type of its own (#1340). An f32
// context keeps the literal an f32, as does an `f` suffix; `d` is a double
// anywhere. Each value is printed as its bits, the same on every
// target.
//xtc-na: xt6502, m68k — no par runtime or tensors there
//xtc-warn: the GPU holds arrays of float and integers
#import "Stdio.xc"
#import "Par.xc"

struct Pt
{
    f64 x;
    f64 y;
};

f64 gA = 0.1;
f64 gNeg = -0.1;
f64 gArr[3] = { 0.1, 0.2, 0.3 };
Pt gPt = { 0.7, -2.5e-3 };

class Box
{
    f64 v;
    static f64 k = 0.1;
    static f64 kk(void) { return k; }
    void init(void) { v = 0.3; }
    f64 scale(f64 s) { return s; }
}

void show(string what, f64 d)
{
    Stdio.printf("%s %016llx\n", what, *(u64*)&d);
}

void show32(string what, f32 f)
{
    Stdio.printf("%s %08x\n", what, *(u32*)&f);
}

f64 ret(void)
{
    return 0.1;
}

f64 retNeg(void)
{
    return -1.0e-40;
}

f64 id(f64 d)
{
    return d;
}

f64 pick(f64 d, i32 n)
{
    return d;
}

f64 pick(f64 d, f64 e)
{
    return e;
}

f64 stat(void)
{
    static f64 s = 0.3;
    return s;
}

f32 id32(f32 f)
{
    return f;
}

void contexts(void)
{
    f64 a = 0.1;
    f64 b = 1.0e39;
    f64 c = -0.1;
    f64 e = 2.5e-3;
    f64 big = 1.7976931348623157e308;
    show("decl", a);
    show("decl-1e39", b);
    show("decl-neg", c);
    show("decl-exp", e);
    show("decl-max", big);
    f64 x = 0;
    x = 0.3;
    show("assign", x);
    x = -0.7;
    show("assign-neg", x);
    f64 y = 1;
    y += 0.1;
    show("compound+", y);
    y = 1;
    y *= 0.1;
    show("compound*", y);
    show("return", ret());
    show("return-neg", retNeg());
    show("arg", id(0.1));
    show("arg-neg", id(-0.2));
    show("overload", pick(0.1, 3));
    show("overload2", pick(1, 0.2));
    Box* box = new Box();
    show("method", box.scale(0.3));
    show("field-init", box.v);
    show("static-ivar", Box.kk());
    show("static-local", stat());
}

void initialisers(void)
{
    f64 arr[3] = { 0.1, 0.2, 0.3 };
    show("array0", arr[0]);
    show("array1", arr[1]);
    show("array2", arr[2]);
    Pt p = { 0.1, -0.2 };
    show("struct.x", p.x);
    show("struct.y", p.y);
    show("global", gA);
    show("global-neg", gNeg);
    show("global-array0", gArr[0]);
    show("global-array2", gArr[2]);
    show("global-struct.x", gPt.x);
    show("global-struct.y", gPt.y);
}

void operators(void)
{
    f64 d = 3;
    show("mul", d * 0.1);
    show("add-left", 0.1 + d);
    show("sub-neg", d - -0.1);
    show("div", d / 0.3);
    f64 t = 0.1d;
    Stdio.printf("eq %d\n", t == 0.1 ? 1 : 0);
    Stdio.printf("lt %d\n", 0.1 < t ? 1 : 0);
    Stdio.printf("ge %d\n", t >= 0.1 ? 1 : 0);
    bool yes = d > 1;
    show("ternary", yes ? 0.1 : d);
    show("ternary-else", yes ? d : 0.7);
    show("cast", (f64)0.1);
    show("cast-neg", (f64)-0.1);
}

#define N 64
f64 src[N];
f64 dst[N];

void parallel(void)
{
    for (u32 i in 0..N)
        src[i] = (f64)i;
    par scale
    {
        for (u32 i in 0..N)
            dst[i] = src[i] * 0.1;
    }
    show("par1", dst[1]);
    show("par7", dst[7]);
}

void tensors(void)
{
    tensor<f64, 1> t = new tensor<f64, 1>(2);
    t[0] = 0.1;
    t[1] = 3;
    tensor<f64, 1> u = t * 0.1;
    tensor<f64, 1> v = 0.2 + t;
    show("tensor-set", t[0]);
    show("tensor-mul", u[1]);
    show("tensor-add", v[0]);
}

void singles(void)
{
    f32 f = 0.1;
    show32("f32", f);
    show32("f32-arg", id32(0.1));
    auto u = 0.1;
    f64 w = u;
    show("auto", w);
    f64 s = 0.1f;
    show("suffix-f", s);
    f64 dd = 0.1d;
    show("suffix-d", dd);
    f32 g = 1;
    show("f32-mul", g * 0.1);
    Stdio.printf("vararg %.17g\n", 0.1);
}

i32 main(void)
{
    contexts();
    initialisers();
    operators();
    parallel();
    tensors();
    singles();
    return 0;
}
