// Blocks that capture a secret (#1605): such a block is a secret value. Its
// capture is a secret field, wiped when the block is freed; storing the block
// where it is not secret, or passing it where the parameter is not secret:,
// warns. A block parameter or local may be declared secret:.
#import "Stdio.xc"
void later(block w void(void))
    {
    w();
    }
void keep(secret: block w void(void))
    {
    w();
    }
i32 main(void)
    {
    secret: u32 k = (u32)7;
    u32 open = (u32)3;
    block f void(void) = block void(void) { Stdio.printf("%u\n", declassify(k)); };
    later(f);
    later(block void(void) { Stdio.printf("%u\n", open); });
    secret: block g void(void) = block void(void) { Stdio.printf("%u\n", declassify(k) + (u32)1); };
    keep(g);
    keep(block void(void) { Stdio.printf("%u\n", declassify(k) + (u32)2); });
    return 0;
    }
