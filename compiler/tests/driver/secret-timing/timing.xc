// Each branch, index and divisor below computed from a secret warns (#1605).
#import "Stdio.xc"
u8 gTable[16];
u32 pick(secret: u32 k, u32 n)
    {
    u32 r = 0;
    if (k > 3)
        r = 1;
    while (k > n)
        n = n + 1;
    for (u32 i = 0; i < k; i++)
        r = r + 1;
    u32 t = k > 2 ? 1 : 0;
    switch (k)
        {
        case 1: r = 2; break;
        default: break;
        }
    r = r + gTable[k & 15];
    r = r + n / (k | 1);
    r = r + n % (k | 1);
    r = r + gTable[n & 15];
    if (declassify(k) > 0)
        r = r + 1;
    return declassify(r + t);
    }
u32 safe(secret: u32 k, u32 n) :constantTime
    {
    return k > 3 ? n : 0;
    }
// A secret: result belongs to its own class's method: Door.open is not
// Vault.open, and only Vault's decides its branch (#1937).
class Vault
    {
    static secret: u32 open(void) { return 7; }
    }
class Door
    {
    static u32 open(void) { return 1; }
    }
u32 doors(void)
    {
    u32 r = 0;
    if (Door.open() == 1)
        r = 1;
    if (Vault.open() == 7)
        r = r + 2;
    return r;
    }
i32 main(void)
    {
    Stdio.printf("%u %u %u\n", pick(5, 2), safe(5, 2), doors());
    return 0;
    }
