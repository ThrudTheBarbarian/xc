// stpnoimp.xc — a client of libStpLib that names Sort without importing
// Sort.xc (std-private.sh, #1674): refused, and the error says which file
// to import.
#import "Stdio.xc"
#import <StpLib>
i32 main(void)
    {
    Sort.qsort((u16*)0, (u16)0, nil);
    Stdio.printf("%u\n", StpLib.first((u32)100));
    return 0;
    }
