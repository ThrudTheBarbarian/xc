// tensor_mx_views.xc — views of block-scaled tensors. A slice along the
// blocked dimension that starts and ends on block boundaries (or at the
// dimension's end, after a short block) is a view: it shares the storage, its
// scales come along, and a write through it is seen through the tensor. Any
// other slice along that dimension is a copy into new blocks that start at
// the slice's start, rounded again. Other dimensions slice freely, as views.
// A tensor blocked down its first dimension slices the same way. copy() is
// exact. elements() and scales() are views of the two areas, the second with
// the blocked dimension divided by the block length, rounded up.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

void show(u8* what, tensor<mxfp4, 2> t)
    {
    tensor<u8, 2> s = t.scales();
    Stdio.printf("%s: offset %d shape %d %d stride %d %d, scales offset %d shape %d %d stride %d %d\n", what, (i32)t.offset(),
                 (i32)t.shape(0), (i32)t.shape(1), (i32)t.stride(0), (i32)t.stride(1), (i32)s.offset(), (i32)s.shape(0),
                 (i32)s.shape(1), (i32)s.stride(0), (i32)s.stride(1));
    }

// The values of a view against the tensor at an offset: how many differ.
u32 diff(tensor<mxfp4, 2> v, tensor<mxfp4, 2> q, u64 r0, u64 c0)
    {
    u32 bad = 0;
    for (u64 i = 0; i < v.shape(0); i++)
        for (u64 j = 0; j < v.shape(1); j++)
            if (v[i, j] != q[r0 + i, c0 + j])
                bad = bad + 1;
    return bad;
    }

i32 main(void)
    {
    // 3 rows of 72: blocks 0..31, 32..63 and a short 64..71.
    tensor<f32, 2> a = new tensor<f32, 2>(3, 72);
    for (u64 i = 0; i < 3; i++)
        for (u64 j = 0; j < 72; j++)
            a[i, j] = (f32)((i32)((j * 5 + i * 11) % 17) - 8) * (f32)(1 + j / 32) * 0.5;
    tensor<mxfp4, 2> q = (tensor<mxfp4, 2>)a;
    show("q", q);

    // On the boundaries: views.
    tensor<mxfp4, 2> v1 = q[.., 32..64];
    show("q[.., 32..64]", v1);
    Stdio.printf("  differ %d\n", (i32)diff(v1, q, 0, 32));
    tensor<mxfp4, 2> v2 = q[1.., 64..];
    show("q[1.., 64..]", v2);
    Stdio.printf("  differ %d\n", (i32)diff(v2, q, 1, 64));
    tensor<mxfp4, 2> v3 = q[1...2, ..];
    show("q[1...2, ..]", v3);
    tensor<mxfp4, 1> row = q[2, 32..];
    Stdio.printf("q[2, 32..]: offset %d shape %d, scales offset %d shape %d; %f %f\n", (i32)row.offset(), (i32)row.shape(0),
                 (i32)row.scales().offset(), (i32)row.scales().shape(0), (f64)row[0], (f64)q[2, 32]);

    // A write through a view is a write to the tensor.
    v1[2, 0] = 3.0;
    Stdio.printf("through the view: q[2, 32] %f\n", (f64)q[2, 32]);

    // Off the boundaries (bounds known only as it runs): copies into new
    // blocks starting at the slice's start.
    u64 lo = 20;
    u64 hi = 50;
    tensor<mxfp4, 2> c1 = q[.., lo..hi];
    show("q[.., 20..50]", c1);
    tensor<f32, 2> want = new tensor<f32, 2>(3, 30);
    for (u64 i = 0; i < 3; i++)
        for (u64 j = 0; j < 30; j++)
            want[i, j] = q[i, 20 + j];
    tensor<mxfp4, 2> w = (tensor<mxfp4, 2>)want;
    u32 bad = 0;
    for (u64 i = 0; i < 3; i++)
        for (u64 j = 0; j < 30; j++)
            if (c1[i, j] != w[i, j])
                bad = bad + 1;
    Stdio.printf("  as the cast of its values: %d differ\n", (i32)bad);
    // A copy is its own storage.
    c1[0, 0] = 6.0;
    Stdio.printf("  q[0, 20] %f c1[0, 0] %f\n", (f64)q[0, 20], (f64)c1[0, 0]);
    u64 one = 1;
    tensor<mxfp4, 2> c2 = q[.., 32..(32 + one)];
    show("q[.., 32..33]", c2);

    // copy() keeps every block, exactly.
    tensor<mxfp4, 2> cp = q.copy();
    show("q.copy()", cp);
    Stdio.printf("  differ %d\n", (i32)diff(cp, q, 0, 0));

    // elements() and scales().
    tensor<f4, 2> e = q.elements();
    tensor<u8, 2> s = q.scales();
    Stdio.printf("elements shape %d %d, scales shape %d %d; q[1, 70] %f = %f x 2^(%d - 127)\n", (i32)e.shape(0),
                 (i32)e.shape(1), (i32)s.shape(0), (i32)s.shape(1), (f64)q[1, 70], (f64)e[1, 70], (i32)s[1, 2]);

    // Blocked down the first dimension: rows slice on boundaries of 32,
    // columns freely.
    tensor<mx<f4, 32, axis: 0>, 2> t = new tensor<mx<f4, 32, axis: 0>, 2>(70, 3);
    for (u64 i = 0; i < 70; i++)
        for (u64 j = 0; j < 3; j++)
            t[i, j] = (f32)((i32)(i % 9) - 4) * (f32)(j + 1);
    tensor<u8, 2> ts = t.scales();
    Stdio.printf("axis 0: scales shape %d %d stride %d %d\n", (i32)ts.shape(0), (i32)ts.shape(1), (i32)ts.stride(0),
                 (i32)ts.stride(1));
    tensor<mx<f4, 32>, 1> col = t[.., 2];
    Stdio.printf("t[.., 2]: shape %d stride %d, scales shape %d stride %d; %f %f\n", (i32)col.shape(0), (i32)col.stride(0),
                 (i32)col.scales().shape(0), (i32)col.scales().stride(0), (f64)col[41], (f64)t[41, 2]);
    tensor<mx<f4, 32, axis: 0>, 2> tv = t[32.., 1..];
    Stdio.printf("t[32.., 1..]: offset %d shape %d %d; %f %f\n", (i32)tv.offset(), (i32)tv.shape(0), (i32)tv.shape(1),
                 (f64)tv[5, 0], (f64)t[37, 1]);
    u64 r5 = 5;
    u64 r40 = 40;
    tensor<mx<f4, 32, axis: 0>, 2> tc = t[r5..r40, ..];
    Stdio.printf("t[5..40, ..]: offset %d shape %d %d, scales shape %d %d\n", (i32)tc.offset(), (i32)tc.shape(0),
                 (i32)tc.shape(1), (i32)tc.scales().shape(0), (i32)tc.scales().shape(1));
    return 0;
    }
