#import "Stdio.xc"
extern i32 c_twice(i32 x);
i32 main(void)
    {
    Stdio.printf("c_twice(21) = %d\n", c_twice((i32)21));
    return 0;
    }
