// Each formatted secret below is an error (#1605); the lines marked ok are not.
#import "Stdio.xc"
#import "Data.xc"
class Box
    {
    secret: u32 pin;
    u32 plain;
    void show(void)
        {
        Stdio.printf("%u %u\n", plain, pin);
        }
    }
secret: u32 gKey = 7;
secret: u32 derive(u32 x) { return x * 3; }
void say(string fmt, ...)
    {
    Stdio.printf(fmt, ...);
    }
i32 main(void)
    {
    secret: u8* key = Memory.secretBytes((u64)4);
    u32 b = key[0];
    Stdio.printf("%u\n", b);
    u32 c = 0;
    c = b + 1;
    Stdio.printf("%u %u\n", c, declassify(c));
    Stdio.printf("%u\n", gKey);
    Stdio.printf("%u\n", derive(2));
    say("%u\n", gKey);
    Box* bx = new Box();
    Stdio.printf("%u %u\n", bx.plain, bx.pin);
    secret: Data* d = Data.withBytes(key, 4);
    Stdio.printf("%u\n", d.length());
    String* s = String.withFormat("%u", key[1]);
    Stdio.printf("%u\n", declassify(key[2]) + 1);
    u32 sum = 0;
    for (u32 i = 0; i < 4; i++) sum = sum + key[i];
    Stdio.printf("%u\n", sum);
    return 0;
    }
