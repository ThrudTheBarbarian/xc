// A file larger than the file-system worker's 1 MiB block (#1170): 3 MiB
// and a bit written at an odd offset in one call, read back in one call.
#import "Stdio.xc"
#import "FileHandle.xc"

i32 main(void)
    {
    u32 n = (u32)(3 * 1024 * 1024 + 4099);
    u8* src = new u8[n];
    u8* dst = new u8[n];
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        src[i] = (u8)((i * (u32)131 + (i >> (u32)12)) & (u32)255);
    FileHandle* f = FileHandle.open(String.withCString("big.bin"), (u32)(FILE_READ | FILE_WRITE | FILE_CREATE | FILE_TRUNCATE));
    if (f == (FileHandle*)0)
        {
        Stdio.printf("open failed\n");
        return 1;
        }
    i64 w = f.writeAt((u64)7, src, n);
    i64 r = f.readAt((u64)7, dst, n);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        if (dst[i] != src[i]) bad = bad + (u32)1;
    Stdio.printf("wrote %lld, read %lld, size %lld, differing %u\n", w, r, f.length(), bad);
    f.close();
    return 0;
    }
