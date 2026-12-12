// varargs_many.xc — a variadic call with more than 16 arguments (#1315). Each
// value past the sixteenth used to read back as garbage: on the targets that
// pack variadic arguments into a buffer it held 16 slots, and arm64's relay of
// a forwarded `...` copied 16 words. printf forwards to String.withFormat,
// which forwards to appendFormat, so all three are reached; a program's own
// variadic function, and one that forwards its `...` to another, too.
#import "Stdio.xc"
#import "Foundation.xc"

// The sum of its n i32 arguments, read with va_arg.
i64 sumOf(i32 n, ...)
    {
    u8 ap;
    va_start(ap);
    i64 s = (i64)0;
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        s = s + (i64)va_arg_i32(ap);
    return s;
    }

// Forwards its whole tail to sumOf.
i64 forwardSum(i32 n, ...)
    {
    return sumOf(n, ...);
    }

i32 main(void)
    {
    Stdio.printf("%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d\n",
                 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18);
    String* s = String.withFormat("%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %s %d %d %ld",
                                  1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20,
                                  "twenty-one", 22, 23, (i64)24000000000);
    Stdio.printf("%s\n", s.cString());
    String* a = String.withCString("");
    a.appendFormat("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d", 20, 19, 18, 17, 16, 15, 14, 13,
                   12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1);
    Stdio.printf("%s\n", a.cString());
    Stdio.printf("sum %ld\n", sumOf((i32)24, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20,
                                    21, 22, 23, 24));
    Stdio.printf("forwarded %ld\n", forwardSum((i32)24, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18,
                                               19, 20, 21, 22, 23, 24));
    Stdio.printf("few %ld %ld\n", sumOf((i32)2, 40, 2), forwardSum((i32)0));
    return 0;
    }
