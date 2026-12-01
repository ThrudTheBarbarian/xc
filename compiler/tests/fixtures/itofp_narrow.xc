// itofp_narrow.xc — an integer narrower than 32 bits converts to a float from
// its own width. On m68k a byte or halfword lives in a long slot whose upper
// bits are what the operation that made it left there, and the conversion took
// all 32: `u16 a = (u16)(g16 << 3)` with g16 = 40000 converted as 320000.0
// rather than 57860.0. Found by the fuzzer's float tier.

#import "Stdio.xc"

u16 g16 = 40000;
i16 gs = -30000;
u8 g8 = 200;
i8 gb = -100;

u32 hi(f64 x) { u64 u = *(u64*)&x; return (u32)(u >> (u64)32); }
u32 b32(f32 x) { return *(u32*)&x; }

void main(void)
{
    u16 a = (u16)(g16 << (u16)3);
    u16 b = (u16)(g16 + g16);
    u16 c = (u16)(g16 <: (u16)3);
    i16 d = (i16)(gs + gs);
    u8 e = (u8)(g8 + g8);
    i8 f = (i8)(gb + gb);
    Stdio.printf("f64 %lx %lx %lx %lx %lx %lx\n", hi((f64)a), hi((f64)b), hi((f64)c), hi((f64)d), hi((f64)e), hi((f64)f));
    Stdio.printf("f32 %lx %lx %lx %lx %lx %lx\n", b32((f32)a), b32((f32)b), b32((f32)c), b32((f32)d), b32((f32)e), b32((f32)f));
}
