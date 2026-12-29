// blocks.xc: par blocks in a file of their own, for par-kept-site.sh.
#import "Par.xc"

#define N 100000
float gA[N];
float gB[N];

void first(float k)
    {
    par first
        {
        for (u32 i in 0..N)
            gA[i] = gA[i] + k;
        }
    }

void inner(float k)
    {
    par inner
        {
        for (u32 i in 0..N)
            gB[i] = gB[i] + gA[i] * k;
        }
    }
