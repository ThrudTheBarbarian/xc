// u32 values at and above 2^31 convert to f32 and f64 exactly as unsigned,
// in a loop that keeps them in registers (#24: AVX-512's vcvtusi2ss/sd).
#import "Stdio.xc"
i32 main(void)
    {
    f32 s = 0.0;
    f64 t = 0.0;
    u32 base = 4000000000;
    for (u32 i = 0; i < 4; i++)
        {
        u32 v = base + i * 100000000;
        s = s + (f32)v * 0.5;
        t = t + (f64)v;
        }
    u32 small = 7;
    Stdio.printf("%.1f %.1f %.1f\n", (f64)s, t, (f64)((f32)small + s));
    return 0;
    }
