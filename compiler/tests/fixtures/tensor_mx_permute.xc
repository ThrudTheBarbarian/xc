// tensor_mx_permute.xc — transpose() and permute(…) of block-scaled (mx)
// tensors: a view over the same elements and scale bytes, its blocked
// dimension moved with its blocks (a transposed mxfp4 is an mx<f4, 32,
// axis: 0>; a rank-3 permute puts the blocked dimension where the
// permutation sends it). Each view reads what the source reads at the
// permuted position, its scales() are the source's permuted, an
// expression over it computes from those values, a write through it changes
// the source's blocks, and transposing back gives the source's class again.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

i32 main(void)
    {
    u64 R = 40;
    u64 C = 70;
    tensor<f32, 2> a = new tensor<f32, 2>(R, C);
    for (u64 i = 0; i < R; i++) : serial
        for (u64 j = 0; j < C; j++) : serial
            a[i, j] = (f32)(i32)((i * 37 + j * 11) % 199) * 0.03 - 3.0;
    tensor<mxfp4, 2> q = (tensor<mxfp4, 2>)a;
    tensor<mx<f4, 32, axis: 0>, 2> t = q.transpose();
    u32 bad = 0;
    for (u64 i = 0; i < R; i++) : serial
        for (u64 j = 0; j < C; j++) : serial
            if (t[j, i] != q[i, j])
                bad = bad + 1;
    tensor<u8, 2> qs = q.scales();
    tensor<u8, 2> ts = t.scales();
    for (u64 i = 0; i < R; i++) : serial
        for (u64 b = 0; b < 3; b++) : serial
            if (ts[b, i] != qs[i, b])
                bad = bad + 1;
    Stdio.printf("transpose: %d mismatches, scales %d x %d\n", (i32)bad, (i32)ts.shape(0), (i32)ts.shape(1));

    // An expression over the view, and a write through it: q's row 2 is
    // t's column 2, a slice of t along its unblocked dimension. Times 4, each
    // of row 2's blocks takes a scale four times larger and keeps its
    // elements, so the row reads four times its old values.
    bad = 0;
    tensor<f32, 2> e = t * 2.0 + a.transpose();
    for (u64 i = 0; i < R; i++) : serial
        for (u64 j = 0; j < C; j++) : serial
            if (e[j, i] != q[i, j] * 2.0 + a[i, j])
                bad = bad + 1;
    tensor<mxfp4, 2> before = q.copy();
    t[.., 2...2] = t[.., 2...2] * 4.0;
    for (u64 i = 0; i < R; i++) : serial
        for (u64 j = 0; j < C; j++) : serial
            {
            f32 want = before[i, j];
            if (i == 2)
                want = want * 4.0;
            if (q[i, j] != want)
                bad = bad + 1;
            }
    Stdio.printf("through the view: %d mismatches\n", (i32)bad);

    // Back again: the source's own class.
    tensor<mxfp4, 2> back = t.transpose();
    bad = 0;
    for (u64 i = 0; i < R; i++) : serial
        for (u64 j = 0; j < C; j++) : serial
            if (back[i, j] != q[i, j])
                bad = bad + 1;
    Stdio.printf("back: %d mismatches\n", (i32)bad);

    // Rank 3: the blocked dimension (the last) sent to 0, then to 1.
    tensor<f32, 3> c = new tensor<f32, 3>(3, 5, 64);
    for (u64 i = 0; i < 3; i++) : serial
        for (u64 j = 0; j < 5; j++) : serial
            for (u64 k = 0; k < 64; k++) : serial
                c[i, j, k] = (f32)(i32)((i * 7 + j * 13 + k * 3) % 23) - 11.0;
    tensor<mxfp8, 3> p = (tensor<mxfp8, 3>)c;
    tensor<mx<f8, 32, axis: 0>, 3> p0 = p.permute(2, 0, 1);
    tensor<mx<f8, 32, axis: 1>, 3> p1 = p.permute(0, 2, 1);
    bad = 0;
    for (u64 i = 0; i < 3; i++) : serial
        for (u64 j = 0; j < 5; j++) : serial
            for (u64 k = 0; k < 64; k++) : serial
                {
                if (p0[k, i, j] != p[i, j, k])
                    bad = bad + 1;
                if (p1[i, k, j] != p[i, j, k])
                    bad = bad + 1;
                }
    tensor<f32, 3> s1 = p1 + 1.0;
    for (u64 i = 0; i < 3; i++) : serial
        for (u64 j = 0; j < 5; j++) : serial
            for (u64 k = 0; k < 64; k++) : serial
                if (s1[i, k, j] != p[i, j, k] + 1.0)
                    bad = bad + 1;
    Stdio.printf("permute: %d mismatches, p0 scales %d x %d x %d\n", (i32)bad, (i32)p0.scales().shape(0), (i32)p0.scales().shape(1),
                 (i32)p0.scales().shape(2));
    return 0;
    }
