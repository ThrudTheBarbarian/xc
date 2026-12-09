#include <stdio.h>
#include <stdlib.h>
int app_c(int x) { int *p = malloc(sizeof *p); *p = x * 10; printf("app C %d\n", *p); int r = *p; free(p); return r; }
