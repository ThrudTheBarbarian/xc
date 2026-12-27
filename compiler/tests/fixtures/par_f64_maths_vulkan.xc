//xtc-na: xt6502, m68k, arm64, wasm32 — no Vulkan form: xt6502 and m68k run every block on the calling thread; Metal and WebGPU have no f64, so the block is refused for that reason first
//xtc-warn: because it calls Math.sin on f64 values, which a Vulkan GPU has only for 16- and 32-bit floats
//xtc-warn: because it uses double, which Apple GPUs do not have
// par_f64_maths_vulkan.xc — a `par` block that takes sin and cos of f64
// values gets no Vulkan kernel (#1994): GLSL.std.450's Sin and Cos take 16-
// and 32-bit floats only, so the module would be invalid and a driver may
// crash compiling it. The block runs on the CPU there. The count is printed
// to the nearest thousand, as another device may round differently.
#import "Stdio.xc"
#import "Math.xc"
#import "Par.xc"

#define SIZE (256 * 1024)

i32 main(void)
{
    u32 high = (u32)0;
    par waves :reduce(+ high)
        {
        for (u32 i in 0..SIZE)
            {
            double x = (double)i / 4096.0;
            if (Math.sin(x) * Math.cos(x * 0.5) > 0.25)
                high = high + (u32)1;
            }
        }
    Stdio.printf("high %lu thousand\n", (high + (u32)500) / (u32)1000);
    return 0;
}
