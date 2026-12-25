// C functions and secrets (#1605): a secret passed where a C function's
// parameter is not secret: warns whatever its type, and in a C variadic tail;
// secret: on a C function's result warns at its declaration.
#import "Stdio.xc"
i32 seal(secret: u8* key, u32 n);
secret: u32 draw(void);
i32 write(i32 fd, u8* buf, i32 len);
i32 sum4(i32 n, ...);
i32 main(void)
    {
    secret: u8* key = new u8[32];
    secret: u32 k = (u32)7;
    seal(key, (u32)32);
    write(1, key, 32);
    write(1, (u8*)&k, 4);
    sum4(2, (i32)k, 3);
    write(1, declassify(key), 32);
    Stdio.printf("%u\n", declassify(k));
    return 0;
    }
