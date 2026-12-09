// Copies into and out of 2-byte tensors at many sizes. While auto measures a
// size it may run the block as tiles across the CPU and a GPU; a GPU writes a
// 2-byte element as an atomic update of its 32-bit word, which a CPU writing
// the other half of that word does not see, so such a block must run on one
// device. Each size here is a fresh measurement: every element must arrive.
//xtc-na: xt6502, m68k — a tensor value is wider than the 16 bytes xt6502 returns by value; on the ST the largest size's tensors (about 7 MB) need more than its 4 MB
#import "Stdio.xc"

u32 gSeed;
f32 rnd(void) { gSeed = gSeed * 1664525 + 1013904223; return (f32)(gSeed >> 8) / 16777216.0 - 0.5; }
bool sameB(bf16 a, bf16 b) { return *(u16*)&a == *(u16*)&b; }
bool sameH(f16 a, f16 b) { return *(u16*)&a == *(u16*)&b; }

i32 main(void)
    {
    gSeed = 4242;
    u64 k = 96;
    u32 bad = 0;
    for (u32 s = 0; s < 64; s++) : serial
        {
        u64 n = (u64)3001 + (u64)s * (u64)97;
        tensor<bf16, 2> wb = new tensor<bf16, 2>(n, k);
        tensor<f16, 2> wh = new tensor<f16, 2>(n, k);
        for (u64 i = 0; i < n; i++) : serial
            for (u64 j = 0; j < k; j++) : serial
                { wb[i, j] = (bf16)rnd(); wh[i, j] = (f16)rnd(); }
        tensor<bf16, 2> bt = new tensor<bf16, 2>(k, n);
        bt.transpose()[.., ..] = wb;
        tensor<bf16, 2> bc = bt.transpose().copy();
        tensor<f16, 2> ht = new tensor<f16, 2>(k, n);
        ht.transpose()[.., ..] = wh;
        tensor<f16, 2> hc = ht.transpose().copy();
        for (u64 i = 0; i < n; i++) : serial
            for (u64 j = 0; j < k; j++) : serial
                {
                if (!sameB(bt[j, i], wb[i, j]) || !sameB(bc[i, j], wb[i, j]))
                    bad++;
                if (!sameH(ht[j, i], wh[i, j]) || !sameH(hc[i, j], wh[i, j]))
                    bad++;
                }
        }
    Stdio.printf("narrow tiles: %u differ\n", bad);
    return 0;
    }
