// coro.cpp — a C++20 coroutine: a generator with its promise type, co_yield
// and resumption through a coroutine_handle, and the frame destroyed by RAII.
#include <cstdio>
#include <coroutine>
struct Gen {
    struct promise_type {
        int cur = 0;
        Gen get_return_object() { return Gen{std::coroutine_handle<promise_type>::from_promise(*this)}; }
        std::suspend_always initial_suspend() noexcept { return {}; }
        std::suspend_always final_suspend() noexcept { return {}; }
        std::suspend_always yield_value(int v) { cur = v; return {}; }
        void return_void() {}
        void unhandled_exception() {}
    };
    std::coroutine_handle<promise_type> h;
    ~Gen() { if (h) h.destroy(); }
    bool next() { h.resume(); return !h.done(); }
    int value() const { return h.promise().cur; }
};
Gen fib(int n) { int a = 0, b = 1; for (int i = 0; i < n; i++) { co_yield a; int t = a + b; a = b; b = t; } }
int main() { Gen g = fib(15); long s = 0; int last = 0; while (g.next()) { s += g.value(); last = g.value(); } printf("%ld %d\n", s, last); }
