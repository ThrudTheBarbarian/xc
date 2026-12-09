#import "Stdio.xc"
#import <CLib2>
extern i32 app_c(i32 x);
i32 main(void)
    {
    CLib2* c = new CLib2();
    Stdio.printf("app3 before\n");
    i32 a = app_c((i32)1);
    i32 b = c.report(a);
    Stdio.printf("app3 end %d\n", b);
    return 0;
    }
