// tensor_mx_write.xc — a single-element write to a block-scaled tensor
// re-rounds its whole block: the block is decoded, the element replaced, the
// scale chosen again (the power of two at or above amax / max(E), so the new
// largest element is kept, not clipped) and the block encoded again. A write
// that raises the block's scale (a value beyond the block's largest) and one
// that lowers it (the largest replaced by a small one) are each checked,
// scale and elements, against the tensor cast of the decoded, edited block.
// The neighbouring blocks are untouched, and a view writes through to its
// storage.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

u32 gBad;

// q after `q[r, j] = v` against the cast of q's decoded values with v in
// place: every scale byte and every element of every block.
void writeCheck(u8* what, tensor<mxfp4, 2> q, u64 r, u64 j, f32 v)
    {
    tensor<f32, 2> d = (tensor<f32, 2>)q;
    d[r, j] = v;
    tensor<mxfp4, 2> want = (tensor<mxfp4, 2>)d;
    u8 before = q.scales()[r, j / 32];
    q[r, j] = v;
    u8 after = q.scales()[r, j / 32];
    tensor<u8, 2> qs = q.scales();
    tensor<u8, 2> ws = want.scales();
    for (u64 i = 0; i < qs.shape(0); i++)
        for (u64 k = 0; k < qs.shape(1); k++)
            if (qs[i, k] != ws[i, k])
                gBad = gBad + 1;
    for (u64 i = 0; i < q.shape(0); i++)
        for (u64 k = 0; k < q.shape(1); k++)
            if (q[i, k] != want[i, k])
                gBad = gBad + 1;
    Stdio.printf("%s: scale %d -> %d, element %f, %d mismatches\n", what, (i32)before, (i32)after, (f64)q[r, j], (i32)gBad);
    gBad = 0;
    }

void writeCheck8(u8* what, tensor<mxfp8, 1> q, u64 j, f32 v)
    {
    tensor<f32, 1> d = (tensor<f32, 1>)q;
    d[j] = v;
    tensor<mxfp8, 1> want = (tensor<mxfp8, 1>)d;
    u8 before = q.scales()[j / 32];
    q[j] = v;
    for (u64 k = 0; k < q.shape(0); k++)
        if (q[k] != want[k])
            gBad = gBad + 1;
    for (u64 k = 0; k < q.scales().shape(0); k++)
        if (q.scales()[k] != want.scales()[k])
            gBad = gBad + 1;
    Stdio.printf("%s: scale %d -> %d, element %f, %d mismatches\n", what, (i32)before, (i32)q.scales()[j / 32], (f64)q[j],
                 (i32)gBad);
    gBad = 0;
    }

i32 main(void)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(2, 64);
    for (u64 i = 0; i < 2; i++)
        for (u64 j = 0; j < 64; j++)
            a[i, j] = (f32)((i32)((j * 7 + i * 3) % 13) - 6) * 0.25;
    tensor<mxfp4, 2> q = (tensor<mxfp4, 2>)a;
    // Raise: 40 is far beyond the block's largest (1.5); its small elements
    // flush towards zero in the new scale.
    writeCheck("raise", q, 0, 5, 40.0);
    // Lower: the 40 replaced by a small value; the block's scale falls back.
    writeCheck("lower", q, 0, 5, 0.125);
    // A write that keeps the scale changes one element.
    writeCheck("keep", q, 1, 40, -1.0);
    // Through a view on a block boundary: the same storage.
    tensor<mxfp4, 2> v = q[.., 32..];
    v[1, 3] = 5.0;
    Stdio.printf("view write: q[1, 35] %f scale %d\n", (f64)q[1, 35], (i32)q.scales()[1, 1]);
    // The last, short block of a row of 40 elements (32 + 8).
    tensor<mxfp8, 1> s = new tensor<mxfp8, 1>(40);
    for (u64 j = 0; j < 40; j++)
        s[j] = (f32)j * 0.5;
    writeCheck8("short raise", s, 37, 1000.0);
    writeCheck8("short lower", s, 37, 0.001);
    // Compound assignment reads, then writes, through the same rule.
    s[3] += 2.0;
    Stdio.printf("compound: %f\n", (f64)s[3]);
    return 0;
    }
