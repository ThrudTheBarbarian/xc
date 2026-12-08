static int table[8] = {3, 1, 4, 1, 5, 9, 2, 6};
static const char *names[3] = {"zero", "one", "two"};
static int twice(int x) { return x * 2; }
static int thrice(int x) { return x * 3; }
static int (*ops[2])(int) = {twice, thrice};
int counter;
int pick(int k, int v) { return ops[k & 1](v) + table[k & 7]; }
int namelen(int i) { const char *s = names[i % 3]; int n = 0; while (s[n]) n++; return n; }
long long mul64(long long a, long long b) { return a * b + 0x123456789LL; }
double mix(double a, float b) { return a * 1.5 + (double)b - 0.25; }
int main(void) {
  int r = 0;
  for (int k = 0; k < 4; k++) r = r * 31 + pick(k, 7);
  for (int i = 0; i < 5; i++) { counter++; r += namelen(i); }
  r += (int)(mul64(123456789, 1000) & 0xffff);
  r += (int)(mix(2.0, 0.5) * 4);
  return (r ^ counter) & 0x7f;
}
