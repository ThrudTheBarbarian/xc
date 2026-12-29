#include <stdio.h>
/* #2063: a loop lifted to a par block calls a function whose result no one
   reads (the call stays for what it might do). Its Vulkan version has no
   variable for that result, and lowering it crashed the compile at -O2 and
   -O3 on x86-64 Linux and Windows x64. */
static int g[2] = { 1, 1 };

static int f(int a, int b)
{
    return b == 0 ? a : a % b;
}

int main(void)
{
    for (int i = 0; i < 2; i++) {
        int l = 0;
        l = g[i] || f(5, 3);
    }
    printf("done\n");
    return 0;
}
