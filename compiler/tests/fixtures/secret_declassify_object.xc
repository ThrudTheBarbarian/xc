// declassify(e) on an object (#1605) is e itself: borrowed when e is, owned
// when e is an owned call. Passed into a strong local, used as a receiver or
// wrapped round a fresh object, it is released exactly once, so a secret
// Data handed through it is not wiped and freed under its owner.
//xtc-na: xt6502 — no secret Data there
#import "Stdio.xc"
#import "Data.xc"
Data* make(void)
    {
    u8 raw[3] = { 5, 6, 7 };
    return Data.withBytes(&raw[0], 3);
    }
u32 viaLocal(Data* d)
    {
    Data* t = declassify(d);
    return t.length();
    }
i32 main(void)
    {
    secret: Data* s = Data.withBytes((u8*)"abcd", 4);
    u32 a = viaLocal(s);
    u32 b = declassify(s).length();
    u32 c = declassify(make()).length();
    Stdio.printf("%u %u %u, still %u\n", a, b, c, (u32)declassify(s.bytes()[0]));
    return 0;
    }
