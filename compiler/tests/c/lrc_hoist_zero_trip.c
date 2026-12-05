#include <stdio.h>
/* An inner store loop is not run when its outer loop runs zero times
   (Csmith 1195499, #1012): loop-reduction-collapse hoisted it out of the
   outer loop without checking the outer loop runs at least once. */
static int g = 6;
int main(void)
{
    int i, j;
    for (i = 0; i == 16; i = i + 1)
        for (j = 5; j >= 0; j -= 1)
            g = 7;
    printf("%d\n", g);
    return 0;
}
