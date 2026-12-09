#import "Stdio.xc"
#import <CLib>
i32 main(void)
    {
    CLib* c = new CLib();
    i32 r = (i32)0;
    for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
        r = r * (i32)7 + c.apply(k, (i32)5);
    Stdio.printf("apply %d namelen %d %d third %d calls %d\n", r, c.namelen((i32)0), c.namelen((i32)2), c.third(), c.calls());
    return 0;
    }
