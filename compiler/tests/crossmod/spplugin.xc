// spplugin.xc — a client of libSpLib (std-provided.sh, #1695): the library
// deflates first, then the program; and Plugin's registry is one, seen from
// either side.
#use Stdio
#import <SpLib>
#import "Deflate.xc"
#if !ARCH_wasm32
#import "Plugin.xc"
#endif
i32 main(void)
    {
    u32 b = SpLib.pack((u32)100000);
    u8* buf = new u8[100000];
    for (u32 i = (u32)0; i < (u32)100000; i++)
        buf[i] = (u8)((i * (u32)7) % (u32)13);
    Data* out = new Data();
    CoderDeflate.deflate(buf, (u32)100000, (u8)6, out);
    printf("deflate: library %u, program %u\n", b, out.length());
#if !ARCH_wasm32
    pointer e = SpLib.failLoad();
    printf("the library's plugin error, seen by the program: %u\n", (u32)(e != (pointer)0 && (pointer)Plugin.lastError() == e));
    Plugin.load(String.withCString("/nonexistent/sp2.bundle"), (PluginConsent_t*)0);
    printf("the program's plugin error, seen by the library: %u\n", (u32)(SpLib.lastError() == (pointer)Plugin.lastError()));
#endif
    return 0;
    }
