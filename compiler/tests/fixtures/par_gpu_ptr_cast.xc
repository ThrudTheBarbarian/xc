// par_gpu_ptr_cast.xc: a GPU block that reads an array through a pointer cast
// to another element type. Its Metal, Vulkan and WebGPU kernels have no such
// cast, so there the block runs on the CPU, and the compiler says why when it
// has no other kernel. The answer is the same wherever it runs.
//
//xtc-na: xt6502, m68k — par has no threads there
//xtc-warn: because it uses an operation its GPU version cannot express yet (IR op Bitcast)
#import "Stdio.xc"
#import "Par.xc"

u32 g[2000];
u32 out[1000];

i32 main(void)
    {
    for (u32 i in 0..2000)
        g[i] = i * (u32)0x01010101;
    par bytes :device(gpu)
        {
        for (u32 i in 0..1000)
            {
            u8* b = (u8*)&g[i];
            out[i] = g[i] + (u32)b[5];
            }
        }
    u32 sum = (u32)0;
    for (u32 i in 0..1000)
        sum = sum * (u32)31 + out[i];
    Stdio.printf("%u %u %u\n", out[0], out[999], sum);
    return 0;
    }
