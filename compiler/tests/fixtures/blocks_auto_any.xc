// blocks_auto_any.xc — `auto` takes a block from any expression whose type
// is a block, and the local is called like any block (#1625).
//
// The binding used to come only from what the parser could see: a spelled
// block type, a literal, or a free function's declared result. A method's
// result, a field, an array element or a call nested in another left the
// local untyped as a block, and `a(1)` failed with "Call to undeclared
// function 'a'".
#use Stdio
#import "Foundation.xc"

class Pipe : Object
{
    block _kept u32(u32);
    block _steps[2] u32(u32);

    block a u32(u32) adder(u32 base)
    {
        block add u32(u32 n) = { return base + n; }
        return add;
    }
    static block m u32(u32) scaler(u32 k)
    {
        block mul u32(u32 n) = { return k * n; }
        return mul;
    }
    Pipe* me() { return self; }
    void keep(block k u32(u32)) { _kept = k; }
    block k u32(u32) kept() { return _kept; }
    void setSteps(block s0 u32(u32), block s1 u32(u32)) { _steps[0] = s0; _steps[1] = s1; }
    u32 runAll(u32 v)
    {
        // An element of a block array field, inside the class.
        auto first = _steps[0];
        auto second = _steps[1];
        return second(first(v));
    }
}

block f u32(u32) pass(block g u32(u32)) { return g; }

i32 main(void)
{
    Pipe* p = new Pipe();

    // A method's result.
    auto a = p.adder(7);
    printf("method %u\n", a(1));

    // A static method's result.
    auto s = Pipe.scaler(3);
    printf("static %u\n", s(5));

    // A method reached through another call.
    auto c = p.me().adder(100);
    printf("chained %u\n", c(1));

    // A field, read directly and through a getter.
    p.keep(p.adder(20));
    auto k = p._kept;
    auto g = p.kept();
    printf("field %u getter %u\n", k(1), g(2));

    // Array elements, from inside the class.
    p.setSteps(p.adder(1), Pipe.scaler(10));
    printf("steps %u\n", p.runAll(4));

    // A call whose argument is a call: the outer result decides.
    auto n = pass(p.adder(40));
    printf("nested %u\n", n(2));

    // The auto local passes on as a block, and binds again.
    auto again = a;
    printf("again %u\n", again(a(0)));
    return 0;
}
