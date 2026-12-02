// A loop's constant moved to its preheader is read only where the preheader
// dominates. The walk that finds the loop's blocks runs on through the
// Return after it, so `i * 5` in the tail, which the `c` branch reaches
// without passing the preheader, read a register nothing had written.
#include <stdio.h>

struct S { int a[9]; };
struct S g[4][5];
volatile int vc = 1;
int ve = 2;

__attribute__((noinline)) int h(int r) { return r & 1; }

__attribute__((noinline)) int f(int c, long i)
    {
    int r = 0;
    if (c)
        r = 7;
    else
        {
again:
        r += (vc > 0 && h(r));
        if (--ve > 0)
            goto again;
        }
    return g[i][3].a[5] + r;
    }

int main(void)
    {
    g[2][3].a[5] = 40;
    printf("%d\n", f(1, 2));
    printf("%d\n", f(0, 2));
    return 0;
    }
