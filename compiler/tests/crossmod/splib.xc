// splib.xc — a library that carries standard-library classes with state of
// their own (std-provided.sh, #1695): CoderDeflate's static tables, and
// Plugin's registry. Its clients use the same classes.
#import "Deflate.xc"
#if !ARCH_wasm32
#import "Plugin.xc"
#endif
class SpLib
    {
    // The length `CoderDeflate.deflate` makes of n bytes of a fixed pattern.
    static u32 pack(u32 n)
        {
        u8* buf = new u8[n];
        for (u32 i = (u32)0; i < n; i++)
            buf[i] = (u8)((i * (u32)7) % (u32)13);
        Data* out = new Data();
        CoderDeflate.deflate(buf, n, (u8)6, out);
        return out.length();
        }
#if !ARCH_wasm32
    // A plugin load that fails, and the error it leaves.
    static pointer failLoad(void)
        {
        Plugin.load(String.withCString("/nonexistent/sp.bundle"), (PluginConsent_t*)0);
        return (pointer)Plugin.lastError();
        }
    static pointer lastError(void) { return (pointer)Plugin.lastError(); }
#endif
    }
