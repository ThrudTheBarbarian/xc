// Loops that call into another image (#import <PenLib>), whose bodies the
// compiler cannot see, for auto-opaque.sh: each must stay serial under
// --par-style=auto, as the calls may write the object every item shares.
// V1 calls a visible helper that calls the library (one level down), V2 the
// same with a parameter, V3 a static method of the library, V4 a method on
// the object, V5 a free function of the library.
#import "Stdio.xc"
#import "Par.xc"
#import <PenLib>
u32 gN;
Pen* gPen;
class Helper
    {
    static void draw(Pen* p, u32 i)
        {
        p.stroke(i);
        }
    }
void v1(void)
    {
    for (u32 i = (u32)0; i < gN; i = i + (u32)1)                       // V1
        Helper.draw(gPen, i);
    }
void v2(Pen* local)
    {
    for (u32 i = (u32)0; i < gN; i = i + (u32)1)                       // V2
        Helper.draw(local, i);
    }
void v3(Pen* local)
    {
    for (u32 i = (u32)0; i < gN; i = i + (u32)1)                       // V3
        Pen.bumpStatic(local, i);
    }
void v4(Pen* local)
    {
    for (i32 q = 0; q < (i32)gN; q = q + 1)                            // V4
        local.stroke((u32)q);
    }
void v5(Pen* local)
    {
    for (u32 i = (u32)0; i < gN; i = i + (u32)1)                       // V5
        penBump(local, i);
    }
i32 main(void)
    {
    gN = (u32)200000;
    gPen = new Pen();
    u32 bad = (u32)0;
    for (u32 r = (u32)0; r < (u32)10; r = r + (u32)1) : serial
        {
        gPen.n = (u32)0;
        v1(); v2(gPen); v3(gPen); v4(gPen); v5(gPen);
        if (gPen.n != gN * (u32)5) bad = bad + (u32)1;
        }
    Stdio.printf("bad=%u of 10\n", bad);
    return (i32)0;
    }
