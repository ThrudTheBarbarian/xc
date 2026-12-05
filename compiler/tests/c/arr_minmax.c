/* Per-element min and max through a data index (#143): each of these loops
 * keeps h[k] the smallest or largest x seen, written the ways C programs
 * write it. Every loop is a parallel block; the last two must not be taken
 * as min or max (one stores another value, one tests another array). */
#include <stdio.h>
#include <stdint.h>
#define N 300000
static uint32_t key[N];
static uint32_t v32[N];
static uint32_t a[256], b[256], c[256], d[256];
static int32_t s1[256], s2[256];
static uint8_t u8m[256];
static int16_t i16x[256];
static uint32_t other[256], cnt[256];

static void fill(void)
{
    for (int i = 0; i < 256; i++) {
        a[i] = 0xffffffffu; b[i] = 0; c[i] = 0xffffffffu; d[i] = 0;
        s1[i] = 2147483647; s2[i] = -2147483647 - 1;
        u8m[i] = 200; i16x[i] = -30000; other[i] = 0x80000000u; cnt[i] = 7;
    }
}

int main(void)
{
    for (int i = 0; i < N; i++) {
        key[i] = (uint32_t)(i * 2654435761u) >> 24;
        v32[i] = (uint32_t)i * 40503u ^ (uint32_t)(i >> 3);
    }
    fill();
    for (int i = 0; i < N; i++) { uint32_t x = v32[i]; if (x < a[key[i]]) a[key[i]] = x; }
    for (int i = 0; i < N; i++) { uint32_t x = v32[i]; if (b[key[i]] < x) b[key[i]] = x; }
    for (int i = 0; i < N; i++) { uint32_t x = v32[i]; if (x <= c[key[i]]) c[key[i]] = x; }
    for (int i = 0; i < N; i++) { uint32_t x = v32[i]; if (!(x <= d[key[i]])) d[key[i]] = x; }
    for (int i = 0; i < N; i++) { int32_t x = (int32_t)v32[i]; if (x < s1[key[i]]) s1[key[i]] = x; }
    for (int i = 0; i < N; i++) { int32_t x = (int32_t)v32[i]; if (s2[key[i]] <= x) s2[key[i]] = x; }
    for (int i = 0; i < N; i++) { uint8_t x = (uint8_t)(v32[i] >> 5); if (x < u8m[key[i]]) u8m[key[i]] = x; }
    for (int i = 0; i < N; i++) { int16_t x = (int16_t)v32[i]; if (x > i16x[key[i]]) i16x[key[i]] = x; }
    /* Not min or max: */
    for (int i = 0; i < N; i++) { uint32_t x = v32[i]; if (x < other[key[i]]) other[key[i]] = x + 1; }
    for (int i = 0; i < N; i++) { uint32_t x = v32[i]; if (x < a[key[i]] + 9) cnt[key[i]] = x; }
    uint64_t h = 0;
    for (int i = 0; i < 256; i++) {
        h = h * 1000003u + a[i]; h = h * 1000003u + b[i]; h = h * 1000003u + c[i]; h = h * 1000003u + d[i];
        h = h * 1000003u + (uint32_t)s1[i]; h = h * 1000003u + (uint32_t)s2[i];
        h = h * 1000003u + u8m[i]; h = h * 1000003u + (uint16_t)i16x[i];
        h = h * 1000003u + other[i]; h = h * 1000003u + cnt[i];
    }
    printf("%llu\n%u %u %u %u %d %d %u %d %u %u\n", (unsigned long long)h, a[3], b[3], c[3], d[3], s1[3], s2[3],
           u8m[3], i16x[3], other[3], cnt[3]);
    return 0;
}
