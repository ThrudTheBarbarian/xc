// Each copy of a secret number below into a home that is not secret warns (#1605).
#import "Stdio.xc"
#import "Memory.xc"
class Box
    {
    secret: u32 pin;
    u32 plain;
    void keep(u32 v)
        {
        plain = pin;
        pin = v;
        }
    }
u32 gPlain;
secret: u32 gKey;
u32 leak(secret: u32 k) { return k + 1; }
secret: u32 keepIt(secret: u32 k) { return k + 1; }
u32 take(u32 v, secret: u32 w) { return v + declassify(w); }
i32 main(void)
    {
    secret: u8* key = Memory.secretBytes((u64)4);
    u32 b = key[0];
    secret: u32 c = key[1];
    c = b;
    u32 d = 0;
    d = c;
    gPlain = c;
    gKey = c;
    u8 buf[4];
    buf[0] = key[2];
    key[3] = buf[0];
    Box* bx = new Box();
    bx.plain = c;
    bx.pin = c;
    u32 r = take(c, c);
    u8* alias = key;
    u32 e = c > 2 ? 1 : 0;
    e = e + c;
    for (u32 i = 0; i < c; i++) d = d + 1;
    u32 shown = declassify(c);
    return (i32)(r + shown) & 0;
    }
