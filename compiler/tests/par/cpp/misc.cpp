// misc.cpp — smaller library pieces: bitset wider than a word, to_chars and
// from_chars, priority_queue, mt19937 (a fixed seed) and chrono durations.
#include <cstdio>
#include <bitset>
#include <charconv>
#include <queue>
#include <random>
#include <chrono>
#include <string>
int main() {
    std::bitset<70> bs; bs.set(3); bs.set(69); bs.flip(10);
    char buf[32]; auto r = std::to_chars(buf, buf + 32, 123456789); *r.ptr = 0; int v = 0; std::from_chars(buf, r.ptr, v);
    std::priority_queue<int> pq; for (int i = 0; i < 10; i++) pq.push(i * 37 % 11);
    std::mt19937 g(42); unsigned s = 0; for (int i = 0; i < 5; i++) s ^= g();
    auto d = std::chrono::milliseconds(1500) + std::chrono::seconds(2);
    printf("%zu %s %d %d %u %lld\n", bs.count(), buf, v, pq.top(), s, (long long)d.count());
}
