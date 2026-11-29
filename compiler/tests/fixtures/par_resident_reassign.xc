// A tensor result kept on the GPU and then replaced (#846): `e = a * k`
// again computes the new value into the slot holding the old one, which is
// still alive until the assignment ends. Its copy stays on the device (in
// the park) instead of coming back to the host, and comes back only if it
// is read: here the first value is still held as `keep` and read at the end,
// and the last `e` is read; the two values in between are never fetched.
//xtc-na: xt6502, m68k — tensors are not available on xt6502; on the ST its tensors (4 MB each, three alive at once) are more than the machine has
#import "Stdio.xc"
i32 main(void)
{
    tensor<f32, 1> a = new tensor<f32, 1>(1048576);
    for (u32 i = 0; i < 1048576; i++) : serial
        a[i] = (f32)(i % 17);
    tensor<f32, 1> e = a * 2.0;
    tensor<f32, 1> keep = e;
    for (u32 r = 0; r < 3; r++) : serial
        e = a * (f32)(r + 3);
    f64 s = 0.0;
    f64 k = 0.0;
    for (u32 i = 0; i < 1048576; i++) : serial
        {
        s = s + (f64)e[i];
        k = k + (f64)keep[i];
        }
    Stdio.printf("e %.1f keep %.1f\n", s, k);
    return 0;
}
