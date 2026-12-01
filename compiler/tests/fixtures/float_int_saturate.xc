// float_int_saturate — an out-of-range float to integer conversion saturates
// to the integer type's end, and NaN gives 0 (owner, 2026-12-01): every
// integer width from f16, bf16, f32 and f64, values in range, beyond either
// end, the infinities and NaN, read from memory (the conversion at run time)
// and written as literals (folded), at both goals.
#import "Stdio.xc"

f64 gv[11];

void run_f16_accuracy(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(accuracy)
        {
        f16 v = (f16)gv[q];
        Stdio.printf("f16 a %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("f16 a %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("f16 a %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("f16 a %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("f16 a %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("f16 a %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("f16 a %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("f16 a %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_bf16_accuracy(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(accuracy)
        {
        bf16 v = (bf16)gv[q];
        Stdio.printf("bf16 a %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("bf16 a %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("bf16 a %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("bf16 a %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("bf16 a %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("bf16 a %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("bf16 a %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("bf16 a %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_f32_accuracy(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(accuracy)
        {
        f32 v = (f32)gv[q];
        Stdio.printf("f32 a %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("f32 a %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("f32 a %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("f32 a %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("f32 a %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("f32 a %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("f32 a %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("f32 a %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_f64_accuracy(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(accuracy)
        {
        f64 v = (f64)gv[q];
        Stdio.printf("f64 a %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("f64 a %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("f64 a %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("f64 a %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("f64 a %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("f64 a %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("f64 a %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("f64 a %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_f16_speed(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(speed)
        {
        f16 v = (f16)gv[q];
        Stdio.printf("f16 s %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("f16 s %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("f16 s %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("f16 s %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("f16 s %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("f16 s %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("f16 s %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("f16 s %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_bf16_speed(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(speed)
        {
        bf16 v = (bf16)gv[q];
        Stdio.printf("bf16 s %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("bf16 s %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("bf16 s %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("bf16 s %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("bf16 s %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("bf16 s %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("bf16 s %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("bf16 s %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_f32_speed(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(speed)
        {
        f32 v = (f32)gv[q];
        Stdio.printf("f32 s %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("f32 s %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("f32 s %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("f32 s %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("f32 s %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("f32 s %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("f32 s %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("f32 s %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

void run_f64_speed(void)
    {
    for (u32 q = 0; q < 11; q++) : serial :goal(speed)
        {
        f64 v = (f64)gv[q];
        Stdio.printf("f64 s %u u8: %lu\n", q, (u64)(u8)v);
        Stdio.printf("f64 s %u i8: %ld\n", q, (i64)(i8)v);
        Stdio.printf("f64 s %u u16: %lu\n", q, (u64)(u16)v);
        Stdio.printf("f64 s %u i16: %ld\n", q, (i64)(i16)v);
        Stdio.printf("f64 s %u u32: %lu\n", q, (u64)(u32)v);
        Stdio.printf("f64 s %u i32: %ld\n", q, (i64)(i32)v);
        Stdio.printf("f64 s %u u64: %lu\n", q, (u64)(u64)v);
        Stdio.printf("f64 s %u i64: %ld\n", q, (i64)(i64)v);
        }
    }

i32 main(void)
    {
    gv[0] = 3.75d;
    gv[1] = -3.75d;
    gv[2] = 200.5d;
    gv[3] = -200.5d;
    gv[4] = 70000.25d;
    gv[5] = -70000.25d;
    gv[6] = 1.2e23d;
    gv[7] = -1.2e23d;
    gv[8] = 1.0d / 0.0d;
    gv[9] = -1.0d / 0.0d;
    gv[10] = 0.0d / 0.0d;
    run_f16_accuracy();
    run_bf16_accuracy();
    run_f32_accuracy();
    run_f64_accuracy();
    run_f16_speed();
    run_bf16_speed();
    run_f32_speed();
    run_f64_speed();
    Stdio.printf("lit (u8)1.2e23: %lu\n", (u64)(u8)1.2e23);
    Stdio.printf("lit (i8)-1.2e23: %ld\n", (i64)(i8)-1.2e23);
    Stdio.printf("lit (u16)70000.25: %lu\n", (u64)(u16)70000.25);
    Stdio.printf("lit (i16)-70000.25: %ld\n", (i64)(i16)-70000.25);
    Stdio.printf("lit (u32)-5.0: %lu\n", (u64)(u32)-5.0);
    Stdio.printf("lit (i32)-1.2e23: %ld\n", (i64)(i32)-1.2e23);
    Stdio.printf("lit (u64)1.2e23: %lu\n", (u64)(u64)1.2e23);
    Stdio.printf("lit (i64)-1.2e23: %ld\n", (i64)(i64)-1.2e23);
    Stdio.printf("lit (u8)300.0f: %lu\n", (u64)(u8)300.0f);
    Stdio.printf("lit (i8)-300.0f: %ld\n", (i64)(i8)-300.0f);
    Stdio.printf("lit (u32)-5.0f: %lu\n", (u64)(u32)-5.0f);
    Stdio.printf("lit (i32)3.0e10f: %ld\n", (i64)(i32)3.0e10f);
    return 0;
    }
