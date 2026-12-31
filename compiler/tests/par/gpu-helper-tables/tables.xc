// Read-only global tables read by helper functions called from par blocks
// (#2161): the kernel embeds their initial values as constant data. A table
// the program writes stays a buffer (the block runs on the CPU).
#import "Stdio.xc"
#import "Par.xc"

f32 fTbl[8] = { 0.5, -1.25, 2.0, 3.5, -0.125, 4.75, 8.0, -16.5 };
i32 iTbl[8] = { 3, -7, 11, 0, 42, -1, 100, 9 };
u64 uTbl[4] = { (u64)0x123456789abcdef0, (u64)1, (u64)0xffffffffffffffff, (u64)0x8000000000000000 };
u8 bTbl[4] = { (u8)250, (u8)1, (u8)128, (u8)7 };
i16 sTbl[4] = { (i16)-300, (i16)7, (i16)-1, (i16)32767 };

f32 flook(u32 i) { return fTbl[i & (u32)7]; }
i32 ilook(u32 i) { return iTbl[i & (u32)7]; }
u64 ulook(u32 i) { return uTbl[i & (u32)3]; }
u32 blook(u32 i) { return (u32)bTbl[i & (u32)3]; }
i32 slook(u32 i) { return (i32)sTbl[i & (u32)3]; }

// 1 KB: too big to embed; bound once as a read-only buffer.
f32 bigTbl[256] = { 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0, 25.0, 26.0, 27.0, 28.0, 29.0, 30.0, 31.0, 32.0, 33.0, 34.0, 35.0, 36.0, 37.0, 38.0, 39.0, 40.0, 41.0, 42.0, 43.0, 44.0, 45.0, 46.0, 47.0, 48.0, 49.0, 50.0, 51.0, 52.0, 53.0, 54.0, 55.0, 56.0, 57.0, 58.0, 59.0, 60.0, 61.0, 62.0, 63.0, 64.0, 65.0, 66.0, 67.0, 68.0, 69.0, 70.0, 71.0, 72.0, 73.0, 74.0, 75.0, 76.0, 77.0, 78.0, 79.0, 80.0, 81.0, 82.0, 83.0, 84.0, 85.0, 86.0, 87.0, 88.0, 89.0, 90.0, 91.0, 92.0, 93.0, 94.0, 95.0, 96.0, 97.0, 98.0, 99.0, 100.0, 101.0, 102.0, 103.0, 104.0, 105.0, 106.0, 107.0, 108.0, 109.0, 110.0, 111.0, 112.0, 113.0, 114.0, 115.0, 116.0, 117.0, 118.0, 119.0, 120.0, 121.0, 122.0, 123.0, 124.0, 125.0, 126.0, 127.0, 128.0, 129.0, 130.0, 131.0, 132.0, 133.0, 134.0, 135.0, 136.0, 137.0, 138.0, 139.0, 140.0, 141.0, 142.0, 143.0, 144.0, 145.0, 146.0, 147.0, 148.0, 149.0, 150.0, 151.0, 152.0, 153.0, 154.0, 155.0, 156.0, 157.0, 158.0, 159.0, 160.0, 161.0, 162.0, 163.0, 164.0, 165.0, 166.0, 167.0, 168.0, 169.0, 170.0, 171.0, 172.0, 173.0, 174.0, 175.0, 176.0, 177.0, 178.0, 179.0, 180.0, 181.0, 182.0, 183.0, 184.0, 185.0, 186.0, 187.0, 188.0, 189.0, 190.0, 191.0, 192.0, 193.0, 194.0, 195.0, 196.0, 197.0, 198.0, 199.0, 200.0, 201.0, 202.0, 203.0, 204.0, 205.0, 206.0, 207.0, 208.0, 209.0, 210.0, 211.0, 212.0, 213.0, 214.0, 215.0, 216.0, 217.0, 218.0, 219.0, 220.0, 221.0, 222.0, 223.0, 224.0, 225.0, 226.0, 227.0, 228.0, 229.0, 230.0, 231.0, 232.0, 233.0, 234.0, 235.0, 236.0, 237.0, 238.0, 239.0, 240.0, 241.0, 242.0, 243.0, 244.0, 245.0, 246.0, 247.0, 248.0, 249.0, 250.0, 251.0, 252.0, 253.0, 254.0, 255.0, 256.0 };

f32 wTbl[4] = { 1.0, 2.0, 3.0, 4.0 };
f32 biglook(u32 i) { return bigTbl[i & (u32)255]; }
// Reads a small table and the 1 KB one: the block cannot be inlined as one
// kernel, so it takes the plain kernel path (small table embedded, 1 KB
// table bound as a buffer on SPIR-V and WGSL).
f32 bothlook(u32 i) { return flook(i) + biglook(i); }

f32 wlook(u32 i) { return wTbl[i & (u32)3]; }

i32 main(void) {
    u32 n = (u32)4096;
    f32* fo = new f32[n];
    par tfloat :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) fo[i] = flook(i) + (f32)(i & (u32)15);
    }
    i32* io = new i32[n];
    par tint :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) io[i] = ilook(i) * (i32)3 + (i32)(i & (u32)7);
    }
    u64* uo = new u64[n];
    par tu64 :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) uo[i] = ulook(i) ^ (u64)i;
    }
    u32* bo = new u32[n];
    par tbyte :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) bo[i] = blook(i) + (u32)(i & (u32)3);
    }
    i32* so = new i32[n];
    par tshort :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) so[i] = slook(i) + (i32)(i & (u32)3);
    }
    f32* go = new f32[n];
    par tbig :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) go[i] = biglook(i) + (f32)(i & (u32)7);
    }
    f32* xo = new f32[n];
    par tboth :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) xo[i] = bothlook(i) + (f32)(i & (u32)3);
    }
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1) {
        if (fo[i] != flook(i) + (f32)(i & (u32)15)) bad = bad + (u32)1;
        if (io[i] != ilook(i) * (i32)3 + (i32)(i & (u32)7)) bad = bad + (u32)1;
        if (uo[i] != (ulook(i) ^ (u64)i)) bad = bad + (u32)1;
        if (bo[i] != blook(i) + (u32)(i & (u32)3)) bad = bad + (u32)1;
        if (so[i] != slook(i) + (i32)(i & (u32)3)) bad = bad + (u32)1;
        if (go[i] != biglook(i) + (f32)(i & (u32)7)) bad = bad + (u32)1;
        if (xo[i] != bothlook(i) + (f32)(i & (u32)3)) bad = bad + (u32)1;
    }
    Stdio.printf("helper tables bad=%u\n", bad);

    wTbl[2] = 30.0;
    f32* wo = new f32[n];
    par twrite :device(gpu) :goal(accuracy) {
        for (u32 i in 0..n) wo[i] = wlook(i) + (f32)(i & (u32)3);
    }
    u32 wbad = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        if (wo[i] != wTbl[i & (u32)3] + (f32)(i & (u32)3)) wbad = wbad + (u32)1;
    Stdio.printf("written table bad=%u\n", wbad);
    return (i32)0;
}
