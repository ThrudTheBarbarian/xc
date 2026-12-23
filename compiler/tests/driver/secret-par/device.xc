// A par block that holds a secret runs on the CPU only (#1605); the other one may take the GPU.
#import "Stdio.xc"
#import "Memory.xc"
#import "Par.xc"
i32 main(void)
    {
    secret: u8* key = Memory.secretBytes((u64)256);
    u32* out = new u32[256];
    u32* plain = new u32[256];
    for (u32 i = 0; i < 256; i++) key[i] = (u8)i;
    par mix :device(gpu)
    {
        for (u32 i in 0..256)
            out[i] = (u32)key[i] * 3;
    }
    par open
    {
        for (u32 i in 0..256)
            plain[i] = i * 3;
    }
    u32 s = 0;
    for (u32 i = 0; i < 256; i++) s = s + declassify(out[i]) + plain[i];
    Stdio.printf("sum %u\n", declassify(s));
    return 0;
    }
