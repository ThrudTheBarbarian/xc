// pylib.xc — python-binding.sh's library: exported C-ABI definitions of
// each kind --emit-python binds, and one it leaves out.
#import "Stdio.xc"
#import "Error.xc"

class Oops <Error>
    {
    String* msg;
    String* message(void) { return msg; }
    }

u8 gGreeting[64];

extern i32 add(i32 a, i32 b) { return a + b; }
extern double scale(double x, float k) { return x * (double)k; }
extern bool isEven(u64 n) { return n % (u64)2 == (u64)0; }
extern u32 length(string s) { u32 n = (u32)0; while (s[n] != (u8)0) n++; return n; }
extern string greet(string name)
    {
    u8* hi = (u8*)"hello, ";
    u32 n = (u32)0;
    while (hi[n] != (u8)0) { gGreeting[n] = hi[n]; n++; }
    u32 k = (u32)0;
    while (name[k] != (u8)0 && n < (u32)62) { gGreeting[n] = name[k]; n++; k++; }
    gGreeting[n] = (u8)0;
    return (string)&gGreeting[0];
    }
extern i32 divide(i32 a, i32 b) throws
    {
    if (b == (i32)0)
        {
        Oops* e = new Oops();
        e.msg = String.withCString("divide by zero");
        throw e;
        }
    return a / b;
    }
extern void touch(void) { }
extern u32 count(String* s) { return s.byteLength(); }

// Tensors, through DLPack (#774): taken without a copy, written in place,
// and one given back.
extern f32 total(tensor<f32, 2> t)
    {
    f32 s = 0.0;
    for (u64 i = 0; i < t.shape(0); i++)
        for (u64 j = 0; j < t.shape(1); j++)
            s += t[i, j];
    return s;
    }
extern void scaleBy(tensor<f32, 1> t, f32 k)
    {
    for (u64 i = 0; i < t.shape(0); i++)
        t[i] = t[i] * k;
    }
extern tensor<i32, 1> ramp(u32 n)
    {
    tensor<i32, 1> r = new tensor<i32, 1>((u64)n);
    for (u32 i = 0; i < n; i++)
        r[i] = (i32)i * 10;
    return r;
    }
