static int table[6] = {2, 3, 5, 7, 11, 13};
static const char *names[3] = {"zero", "one", "two"};
static int twice(int x) { return 2 * x; }
static int square(int x) { return x * x; }
static int (*ops[2])(int) = {twice, square};
static int counter;
int *table_ptr = &table[2];
int c_apply(int k, int v) { counter++; return ops[k & 1](v) + table[k % 6]; }
int c_namelen(int i) { const char *s = names[i % 3]; int n = 0; while (s[n]) n++; return n; }
int c_counter(void) { return counter; }
int c_third(void) { return *table_ptr; }
