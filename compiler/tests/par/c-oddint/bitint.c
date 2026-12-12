// Odd-width integers in the IR xcc reads: unsigned _BitInt(3) values are
// loaded, stored and compared as i3. count, above and ones are xcc's (a
// load, an equality or unsigned compare, a constant written -1); fill's
// truncation to i3 stays clang's. The answers must be clang's.
#include <stdio.h>

typedef unsigned _BitInt(3) u3;

#define N 4096
static u3 g[N];

__attribute__((noinline)) void fill(u3* a, int n)
{
    for (int i = 0; i < n; i++)
        a[i] = (u3)(i * 5 + (i >> 3));
}

__attribute__((noinline)) int count(u3* a, int n, u3 k)
{
    int c = 0;
    for (int i = 0; i < n; i++)
        if (a[i] == k)
            c++;
    return c;
}

__attribute__((noinline)) int above(u3* a, int n, u3 k)
{
    int c = 0;
    for (int i = 0; i < n; i++)
        if (a[i] > k)
            c++;
    return c;
}

__attribute__((noinline)) int ones(u3* a, int n)
{
    int c = 0;
    for (int i = 0; i < n; i++)
        if (a[i] == (u3)-1)
            c++;
    return c;
}

int main(void)
{
    fill(g, N);
    for (unsigned k = 0; k < 8; k++)
        printf("%u: %d %d\n", k, count(g, N, (u3)k), above(g, N, (u3)k));
    printf("sevens %d\n", ones(g, N));
    return 0;
}
