// secret_qualifier.xc — `secret:` (#1605) on every kind of declaration, and
// Memory.wipe and Memory.equal. The qualifier parses on a global, a field, a
// parameter, a result, a local array and a local pointer, with and without
// its colon; a variable may still be NAMED `secret`. Memory.wipe zeroes what
// it is given and nothing past it; Memory.equal finds a difference at either
// end and none in equal buffers.
#import "Stdio.xc"
#import "Memory.xc"

secret: u32 gPin = 4321;

class Vault
{
    secret: u8* key;
    u32 length;

    void fill(u32 n)
    {
        length = n;
        key = new u8[n];
        for (u32 i = 0; i < n; i++)
            key[i] = (u8)(i * 7 + 1);
    }

    secret: u32 sum(void)
    {
        u32 s = 0;
        for (u32 i = 0; i < length; i++)
            s = s + key[i];
        return s;
    }
}

secret: u32 mix(secret: u32 a, u32 b)
{
    return a * 31 + b;
}

i32 main(void)
{
    secret: u8 buf[16];
    secret u8* alias = &buf[0];
    for (u32 i = 0; i < 16; i++)
        buf[i] = (u8)(0xA0 + i);
    Memory.wipe(alias + 4, 8);
    u32 kept = 0;
    u32 zero = 0;
    for (u32 i = 0; i < 16; i++)
    {
        if (buf[i] == 0)
            zero++;
        else
            kept++;
    }
    Stdio.printf("wipe: %u zeroed, %u kept, edges %u %u\n", zero, kept, declassify((u32)buf[3]),
                 declassify((u32)buf[12]));

    u8 a[8];
    u8 b[8];
    for (u32 i = 0; i < 8; i++)
    {
        a[i] = (u8)i;
        b[i] = (u8)i;
    }
    bool same = Memory.equal(&a[0], &b[0], 8);
    b[7] = 99;
    bool lastDiffers = !Memory.equal(&a[0], &b[0], 8);
    b[7] = 7;
    b[0] = 50;
    bool firstDiffers = !Memory.equal(&a[0], &b[0], 8);
    Stdio.printf("equal: same %u, last differs %u, first differs %u\n", same ? 1 : 0, lastDiffers ? 1 : 0,
                 firstDiffers ? 1 : 0);

    Vault* v = new Vault();
    v.fill(5);
    u32 secret = mix(gPin, v.sum());
    Stdio.printf("mix %u\n", declassify(secret));
    return 0;
}
