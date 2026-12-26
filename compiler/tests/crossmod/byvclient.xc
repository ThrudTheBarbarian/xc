// byvclient.xc — a client of byvalue-lib.sh holding the library's class by
// value: `b` lies just above `a`, whose last word has its two top bits set.
#import "Stdio.xc"
#import <ByvLib>

i32 main(void)
    {
    Counter a;
    Counter b;
    a.tail = (u32)$C0000000;
    a.pad = (u32)0;
    b.bump();
    b.bump();
    Counter* h = Counter.make();
    h.bump();
    Stdio.printf("a.tail %x a.n %u b.n %u h.n %u\n", a.tail, a.n, b.n, h.n);
    return 0;
    }
