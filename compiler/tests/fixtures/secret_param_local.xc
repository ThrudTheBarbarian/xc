// secret_param_local.xc — a function with a `secret:` parameter and a
// `secret:` local (#1605): both slots are wiped when the function returns,
// after its releases, in a free function and in a method, on the normal
// path and on an early return.
#import "Foundation.xc"

void use(Data* d) { Stdio.printf("%u\n", declassify(d.length())); }

void f(secret: Data* a)
    {
    secret: Data* p = Data.withBytes((u8*)"xy", 2);
    use(declassify(p));
    }

u32 g(secret: Data* a, bool early)
    {
    secret: Data* p = Data.withBytes((u8*)"xyz", 3);
    if (early)
        return 1;
    use(declassify(p));
    return declassify(a.length());
    }

class K
    {
    void m(secret: Data* a)
        {
        secret: Data* p = Data.withBytes((u8*)"wxyz", 4);
        use(declassify(p));
        use(declassify(a));
        }
    }

i32 main(void)
    {
    f(Data.withBytes((u8*)"a", 1));
    Stdio.printf("%u\n", g(Data.withBytes((u8*)"ab", 2), true));
    Stdio.printf("%u\n", g(Data.withBytes((u8*)"ab", 2), false));
    (new K()).m(Data.withBytes((u8*)"a", 1));
    return 0;
    }
