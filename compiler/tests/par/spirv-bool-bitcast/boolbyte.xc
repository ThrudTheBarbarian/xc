// boolbyte.xc — a par kernel that turns a bool into a byte (spirv-bool-bitcast.sh):
// the IR's Bitcast of a Bool. b1 is the fuzzer's case (seed 892054's grid); b2
// turns a byte into a bool; b3 ORs a comparison into a byte (seed 896076); b4
// joins a comparison and a byte in a nested ternary, a phi (seed 1000286).
#import "Stdio.xc"
#import "Par.xc"
u32 out[4096];
u32 out2[4096];
u8 bytes[4096];
u32 out3[4096];
u32 out4[4096];
i32 main(void)
    {
    u16 k = (u16)3;
    for (u32 i in 0..4096) bytes[i] = (u8)(i % (u32)3);
    par b1 :grid(256, 16) {
        out[par.y * (u32)256 + par.x] = (u32)((i8)((((u16)par.x / (u16)37) != k)));
    }
    par b2 :grid(256, 16) {
        bool t = (bool)(bytes[par.y * (u32)256 + par.x]);
        out2[par.y * (u32)256 + par.x] = t ? (u32)7 : (u32)9;
    }
    par b3 :grid(33, 17) {
        out3[par.y * (u32)33 + par.x] = (u32)(((u8)(par.x == (u32)3)) | (u8)82);
    }
    par b4 :grid(33, 17) {
        out4[par.y * (u32)33 + par.x] = (u32)((((par.x & (u32)1) != (u32)0)
            ? ((((par.y & (u32)1) != (u32)0) ? ((u8)(par.x < (u32)7)) : ((u8)(par.y + (u32)2))))
            : ((u8)9)));
    }
    u32 c = (u32)0;
    for (u32 i in 0..4096) c = c * (u32)31 + out[i] + out2[i] + out3[i] + out4[i];
    Stdio.printf("%lu\n", c);
    return 0;
    }
