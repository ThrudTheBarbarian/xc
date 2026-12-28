// Overloads that differ by a callback type, an object or a primitive pointer,
// and a typed collection (#2037). A callback type is spelled `$bound_void(C*)`
// inside the compiler, and its `(`, `*` and `)` reached the overload's symbol
// name unescaped, so the IR text did not parse back ("internal: the IR did
// not round-trip"). Every overload is called and answers which it is.
#import "Stdio.xc"
#import "Foundation.xc"

class C { i32 a; }

class K
    {
    static i32 go(i32 a) { return 1; }
    static i32 go(callback x void(C* c), string n) { if (x) x((C*)0); return 2; }
    static i32 go(callback x void(u32 v)) { if (x) x((u32)5); return 7; }
    static i32 go(C* c) { return 3; }
    static i32 go(i32* p, u32 n) { return 4; }
    static i32 go(Array<String>* xs) { return 6; }
    static i32 sum(u32* v) { return (i32)(v[0] + v[3]); }
    static i32 sum(i32* v) { return v[1]; }
    }

class T1
    {
    i32 n;
    void one(C* c) { n = n + (i32)1; }
    void val(u32 v) { n = n + (i32)v; }
    }

i32 main(void)
{
    T1* p = new T1();
    i32 x = 5;
    u32 uv[4] = {1, 2, 3, 4};
    i32 iv[4] = {7, 8, 9, 10};
    Array<String>* xs = new Array();
    i32 a = K.go((i32)1);
    i32 b = K.go(&p.one, "one");
    i32 c = K.go(&p.val);
    Stdio.printf("%d %d %d %d %d %d %d %d n=%d\n", a, b, c, K.go(new C()), K.go(&x, (u32)1), K.go(xs),
                 K.sum(&uv[0]), K.sum(&iv[0]), p.n);
    return 0;
}
