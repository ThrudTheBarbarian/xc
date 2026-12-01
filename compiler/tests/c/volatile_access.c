#include <stdio.h>
#include <stdint.h>
#include <signal.h>
#include <sys/time.h>
/* Volatile accesses stay exactly as written (#901): each function below
   holds a pattern one pass would change if the accesses were plain ones.
   c-volatile.sh counts each function's memory accesses in the -O3 code. */
volatile int32_t va[9];
volatile int32_t vr;
volatile uint8_t vb[2];
int32_t sink;

/* vectorise: nine element reads and nine element writes, not 16-byte ones */
__attribute__((noinline)) void vec_loop(void) { for (uint64_t i = 0; i < 9; i++) va[i] ^= 7; }
/* load CSE: two reads of one volatile are two reads */
__attribute__((noinline)) int32_t two_reads(void) { return vr + vr; }
/* LICM: a volatile read in a loop is read every trip */
__attribute__((noinline)) int32_t read_in_loop(int32_t n) { int32_t s = 0; for (int32_t i = 0; i < n; i++) s += vr; return s; }
/* dead store: both stores happen */
__attribute__((noinline)) void two_stores(void) { vr = 1; vr = 2; }
/* store merging: two byte stores stay two */
__attribute__((noinline)) void byte_stores(void) { vb[0] = 1; vb[1] = 2; }
/* dead load: a read whose value is unused still happens */
__attribute__((noinline)) void unused_read(void) { (void)vr; }
/* LICM: a loop waiting on a volatile flag that a signal handler sets reads
   it every trip (read once, before the loop, it would never end) */
volatile sig_atomic_t flag;
static void onalarm(int s) { (void)s; flag = 1; }
__attribute__((noinline)) int spin(void) { int n = 0; while (!flag) n = 1; return n; }
/* mem2reg: a volatile local stays in memory: two stores, two reads */
__attribute__((noinline)) int32_t local(int32_t x) { volatile int32_t t = x; t = t + 1; return t; }

int main(void)
{
    for (int i = 0; i < 9; i++) va[i] = i;
    vr = 5;
    vec_loop();
    int32_t a = two_reads();
    int32_t b = read_in_loop(3);
    two_stores();
    byte_stores();
    unused_read();
    int32_t c = local(41);
    signal(SIGALRM, onalarm);
    struct itimerval t = {{0, 0}, {0, 20000}};
    setitimer(ITIMER_REAL, &t, 0);
    int d = spin();
    printf("%d %d %d %d %d %d %d %d %d\n", va[0], va[8], a, b, vr, vb[0], vb[1], c, d);
    return 0;
}
