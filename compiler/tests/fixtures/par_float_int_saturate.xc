// par_float_int_saturate — an out-of-range float to integer conversion in a
// par block saturates to the integer type's end and NaN gives 0, on the GPU
// as on the CPU (LANGUAGE-SPEC 3.1): f32 values in range, beyond either end of
// every integer width, the infinities and NaN, converted to all eight widths
// in a :device(cpu) block and in :device(gpu) blocks at both goals (four
// widths a block, within WebGPU's eight storage buffers a stage), and the
// same values widened to f64 where the GPU has doubles; every result compared bit for
// bit with the CPU's, and the CPU's printed for the first values.
// On a target with no GPU every block runs on the CPU, with the same output.
//xtc-na: xt6502, m68k — par has no threads there
#define ENABLE_64BIT 1
#import "Stdio.xc"
#import "Par.xc"

#define N 4096
f32 xs[N];
u8 c_u8[N];
u8 g_u8[N];
i8 c_i8[N];
i8 g_i8[N];
u16 c_u16[N];
u16 g_u16[N];
i16 c_i16[N];
i16 g_i16[N];
u32 c_u32[N];
u32 g_u32[N];
i32 c_i32[N];
i32 g_i32[N];
u64 c_u64[N];
u64 g_u64[N];
i64 c_i64[N];
i64 g_i64[N];

u32 differ(void)
    {
    u32 d = 0;
    for (u32 i = 0; i < N; i++) : serial
        {
        if (c_u8[i] != g_u8[i]) d++;
        if (c_i8[i] != g_i8[i]) d++;
        if (c_u16[i] != g_u16[i]) d++;
        if (c_i16[i] != g_i16[i]) d++;
        if (c_u32[i] != g_u32[i]) d++;
        if (c_i32[i] != g_i32[i]) d++;
        if (c_u64[i] != g_u64[i]) d++;
        if (c_i64[i] != g_i64[i]) d++;
        }
    return d;
    }

void clearGpu(void)
    {
    for (u32 i = 0; i < N; i++) : serial
        {
        g_u8[i] = (u8)0;
        g_i8[i] = (i8)0;
        g_u16[i] = (u16)0;
        g_i16[i] = (i16)0;
        g_u32[i] = (u32)0;
        g_i32[i] = (i32)0;
        g_u64[i] = (u64)0;
        g_i64[i] = (i64)0;
        }
    }

i32 main(void)
    {
    f32 v[11];
    v[0] = 3.75; v[1] = -3.75; v[2] = 200.5; v[3] = -200.5;
    v[4] = 70000.25; v[5] = -70000.25; v[6] = 1.2e23; v[7] = -1.2e23;
    f32 zero = (f32)(i32)(N - N);
    v[8] = 1.0 / zero; v[9] = -1.0 / zero; v[10] = zero / zero;
    for (u32 i = 0; i < N; i++) : serial
        xs[i] = v[i % 11];
    par convCpu :device(cpu)
        {
        for (u32 i in 0..N)
            {
            f32 x = xs[i];
            c_u8[i] = (u8)x;
            c_i8[i] = (i8)x;
            c_u16[i] = (u16)x;
            c_i16[i] = (i16)x;
            c_u32[i] = (u32)x;
            c_i32[i] = (i32)x;
            c_u64[i] = (u64)x;
            c_i64[i] = (i64)x;
            }
        }
    clearGpu();
    par conv_accuracy_narrow :device(gpu) :goal(accuracy)
        {
        for (u32 i in 0..N)
            {
            f32 x = xs[i];
            g_u8[i] = (u8)x;
            g_i8[i] = (i8)x;
            g_u16[i] = (u16)x;
            g_i16[i] = (i16)x;
            }
        }
    par conv_accuracy_wide :device(gpu) :goal(accuracy)
        {
        for (u32 i in 0..N)
            {
            f32 x = xs[i];
            g_u32[i] = (u32)x;
            g_i32[i] = (i32)x;
            g_u64[i] = (u64)x;
            g_i64[i] = (i64)x;
            }
        }
    Stdio.printf("gpu accuracy: %u differ\n", differ());
    clearGpu();
    par conv_speed_narrow :device(gpu) :goal(speed)
        {
        for (u32 i in 0..N)
            {
            f32 x = xs[i];
            g_u8[i] = (u8)x;
            g_i8[i] = (i8)x;
            g_u16[i] = (u16)x;
            g_i16[i] = (i16)x;
            }
        }
    par conv_speed_wide :device(gpu) :goal(speed)
        {
        for (u32 i in 0..N)
            {
            f32 x = xs[i];
            g_u32[i] = (u32)x;
            g_i32[i] = (i32)x;
            g_u64[i] = (u64)x;
            g_i64[i] = (i64)x;
            }
        }
    Stdio.printf("gpu speed: %u differ\n", differ());
    clearGpu();
    par conv_f64_narrow :device(gpu)
        {
        for (u32 i in 0..N)
            {
            f64 x = (f64)xs[i];
            g_u8[i] = (u8)x;
            g_i8[i] = (i8)x;
            g_u16[i] = (u16)x;
            g_i16[i] = (i16)x;
            }
        }
    par conv_f64_wide :device(gpu)
        {
        for (u32 i in 0..N)
            {
            f64 x = (f64)xs[i];
            g_u32[i] = (u32)x;
            g_i32[i] = (i32)x;
            g_u64[i] = (u64)x;
            g_i64[i] = (i64)x;
            }
        }
    Stdio.printf("gpu f64: %u differ\n", differ());
    for (u32 q = 0; q < 11; q++) : serial
        {
        Stdio.printf("%u u8: %lu\n", q, (u64)c_u8[q]);
        Stdio.printf("%u i8: %ld\n", q, (i64)c_i8[q]);
        Stdio.printf("%u u16: %lu\n", q, (u64)c_u16[q]);
        Stdio.printf("%u i16: %ld\n", q, (i64)c_i16[q]);
        Stdio.printf("%u u32: %lu\n", q, (u64)c_u32[q]);
        Stdio.printf("%u i32: %ld\n", q, (i64)c_i32[q]);
        Stdio.printf("%u u64: %lu\n", q, (u64)c_u64[q]);
        Stdio.printf("%u i64: %ld\n", q, (i64)c_i64[q]);
        }
    return 0;
    }
