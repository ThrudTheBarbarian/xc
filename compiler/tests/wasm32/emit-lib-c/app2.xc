#import "Stdio.xc"
#import <CLib2>
i32 main(void)
    {
    CLib2* c = new CLib2();
    Stdio.printf("app before\n");
    i32 r = c.report((i32)41);
    Stdio.printf("app after %d\n", r);
    r = c.report((i32)7);
    Stdio.printf("app end %d\n", r);
    return 0;
    }
