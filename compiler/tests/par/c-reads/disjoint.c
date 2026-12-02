// i * 16 + k, which clang -O1 writes as `or disjoint (shl i, 4), k`: the
// reader takes it as an Add. It feeds an array address and a printed value.
#include <stdio.h>

static int t[8 * 16];
volatile int vn = 8;

__attribute__((noinline)) int idx(int i, int k)
    {
    return (i << 4) | (k & 15);
    }

// The same index as an address and as a value.
__attribute__((noinline)) long both(int i, int k)
    {
    int x = (i << 4) | (k & 15);
    return (long)t[x] * 1000 + x;
    }

int main(void)
    {
    int n = vn;
    for (int i = 0; i < n; i++)
        for (int k = 0; k < 16; k++)
            t[(i << 4) | k] = i * 3 + k;
    long s = 0;
    for (int i = 0; i < n; i++)
        for (int k = 0; k < 16; k += 5)
            s += t[(i << 4) | k] * (long)((i << 4) | k);
    printf("%ld %d %d %d %ld %ld\n", s, idx(n - 1, 7), idx(3, 15), t[(5 << 4) | 9], both(n - 2, 11), both(1, 6));
    return 0;
    }
