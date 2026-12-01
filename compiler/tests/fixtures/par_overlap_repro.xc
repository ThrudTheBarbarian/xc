//xtc-flags: target=arm64 --par-style=auto
// par_overlap_repro.xc: #942 as reported. smooth() is lifted; called with
// its output one element past its input it runs serially, and must print
// what the plain loop does (--par-style=cpu): 4242157311 12.062745 12.062745.
#import "Stdio.xc"
float w[8];
float buf[200];
void smooth(float* outp, float* inp, u32 n)
    {
    for (u32 i in 0..n)
        {
        float s = inp[i];
        for (u32 j in 0..8)
            s = s * 0.5f + w[j];
        outp[i] = s;
        }
    }
i32 main(void)
    {
    for (u32 k in 0..8) w[k] = (float)k;
    for (u32 i in 0..200) buf[i] = (float)i;
    smooth(&buf[1], &buf[0], (u32)150);
    u32 h = (u32)0;
    u32* b = (u32*)&buf[0];
    for (u32 i in 0..200) h = h * (u32)31 + b[i];
    Stdio.printf("%u %f %f\n", h, (double)buf[5], (double)buf[150]);
    return 0;
    }
