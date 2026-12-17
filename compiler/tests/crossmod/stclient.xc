// stclient.xc — a client of libStLib (std-statics.sh, #1695): it bumps
// SsTally's static counter itself, then through the library, then itself
// again. One counter per process counts 1 2 3; a copy each side counted 1 1 2.
#use Stdio
#import <StLib>
i32 main(void)
    {
    u32 a = SsTally.bump();
    u32 b = StLib.bump();
    u32 c = SsTally.bump();
    printf("tally: %u %u %u\n", a, b, c);
    return 0;
    }
