// threads.cpp — std::thread with captured lambdas, std::atomic fetch_add and
// a std::mutex under lock_guard; the sums are the same in any interleaving.
#include <cstdio>
#include <thread>
#include <atomic>
#include <mutex>
#include <vector>
int main() {
    std::atomic<long> a{0}; long m = 0; std::mutex mu;
    std::vector<std::thread> ts;
    for (int t = 0; t < 4; t++) ts.emplace_back([&, t] { for (int i = 0; i < 10000; i++) { a.fetch_add(i % 7 + t); std::lock_guard<std::mutex> g(mu); m += i % 3; } });
    for (auto& t : ts) t.join();
    printf("%ld %ld\n", a.load(), m);
}
