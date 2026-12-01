// loop_annotations_combined.xc — a loop's annotations combine, in any order,
// after a comma or after a colon, as a function's do: `: serial :goal(accuracy)`
// was a parse error ("Unexpected token ':' in expression") while
// `: serial, goal(accuracy)` parsed. On both loop forms.

#import "Stdio.xc"

u32 a[40];

i32 main(void)
{
    for (u32 i in 0..40) a[i] = i * (u32)3 + (u32)1;
    f32 s = 0.0;
    for (u32 i = 0; i < 10; i++) : serial :goal(accuracy)
        s = s + (f32)i * 0.5;
    f32 t = 0.0;
    for (u32 i = 0; i < 10; i++) : serial, goal(speed)
        t = t + (f32)i * 0.25;
    u32 u = (u32)0;
    for (u32 i = 0; i < 40; i++) :goal(speed) :unroll
        u = u + a[i];
    u32 v = (u32)0;
    for (u32 i in 0..40) :unroll, serial
        v = v ^ a[i];
    u32 w = (u32)0;
    for (u32 i in 0..40) : goal(accuracy) : serial : unroll
        w = w + a[i] * (u32)2;
    u32 x = (u32)0;
    for (u32 i in 0..40) :serial:goal(accuracy)
        { x = x + (u32)1; }
    Stdio.printf("%d %d %lu %lu %lu %lu\n", (i32)s, (i32)t, u, v, w, x);
    return 0;
}
