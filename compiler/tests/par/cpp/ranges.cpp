// ranges.cpp — C++20 ranges and concepts: views::filter, transform, iota and
// reverse in a range-for, ranges::sort, a constrained function template and a
// concept with a requires-expression.
#include <cstdio>
#include <vector>
#include <ranges>
#include <concepts>
#include <algorithm>
template <std::integral T> T twice(T v) { return v * 2; }
template <typename T> concept Sized = requires(T t) { t.size(); };
template <Sized C> long count(const C& c) { return (long)c.size(); }
int main() {
    std::vector<int> v;
    for (int i = 0; i < 20; i++) v.push_back(i * 7 % 13);
    long s = 0;
    for (int x : v | std::views::filter([](int a) { return a % 2 == 0; }) | std::views::transform([](int a) { return a * a; })) s += x;
    auto r = std::views::iota(1, 11) | std::views::reverse;
    long t = 0; for (int x : r) t = t * 3 + x;
    std::ranges::sort(v);
    printf("%ld %ld %d %ld %d %d\n", s, t, twice(21), count(v), v.front(), v.back());
}
