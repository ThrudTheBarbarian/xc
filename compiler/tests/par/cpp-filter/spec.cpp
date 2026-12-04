// Dynamic exception specifications (C++14 and before): each function with
// a loop has a `filter` clause in its landing pad, which xcc reads and
// writes into the LSDA's exception-spec table (#983). An exception of a
// listed type passes through; any other reaches std::terminate, as in
// clang++'s build. Run with an argument naming the case.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>

struct Noisy
    {
    int id;
    explicit Noisy(int i) : id(i) {}
    ~Noisy() { std::printf("~Noisy %d\n", id); }
    };

__attribute__((noinline)) void may(int x)
    {
    if (x == 3) throw x;
    if (x == 5) throw 'c';
    if (x == 7) throw 2.5;
    }

// throw(int): an int passes, after the destructor (a cleanup and a filter).
__attribute__((noinline)) int ints(int n) throw(int)
    {
    Noisy guard(n);
    int s = 0;
    for (int i = 0; i < n; i++) { may(i); s += i; }
    return s;
    }

// throw(int, char): a char passes too; a double does not.
__attribute__((noinline)) int two(int n, int bad) throw(int, char)
    {
    int s = 0;
    for (int i = 0; i < n; i++) { may(i == 2 ? bad : 0); s += i; }
    return s;
    }

// A catch inside a filter: the char is caught here, the int passes.
__attribute__((noinline)) int caught(int n) throw(int)
    {
    int s = 0;
    for (int i = 0; i < n; i++)
        {
        try { may(i == 1 ? 5 : i); s += i; }
        catch (char c) { std::printf("caught %c\n", c); s += 100; }
        }
    return s;
    }

// throw(int) again, but the char comes first: it may not pass.
__attribute__((noinline)) int charfirst(int n) throw(int)
    {
    Noisy guard(n);
    int s = 0;
    for (int i = 0; i < n; i++) { may(i == 1 ? 5 : 0); s += i; }
    return s;
    }

// throw(): nothing may pass.
__attribute__((noinline)) int none(int n) throw()
    {
    int s = 0;
    for (int i = 0; i < n; i++) { may(i); s += i; }
    return s;
    }

int main(int argc, char** argv)
    {
    std::set_terminate([] { std::printf("terminate\n"); std::fflush(stdout); std::_Exit(3); });
    const char* c = argc > 1 ? argv[1] : "pass";
    if (std::strcmp(c, "pass") == 0)
        {
        try { std::printf("ints %d\n", ints(3)); } catch (int e) { std::printf("int %d\n", e); }
        try { std::printf("ints %d\n", ints(6)); } catch (int e) { std::printf("int %d\n", e); }
        try { std::printf("two %d\n", two(4, 5)); } catch (char e) { std::printf("char %c\n", e); }
        try { std::printf("caught %d\n", caught(5)); } catch (int e) { std::printf("int %d\n", e); }
        std::printf("none %d\n", none(3));
        return 0;
        }
    if (std::strcmp(c, "double") == 0)
        std::printf("two %d\n", two(4, 7));
    else if (std::strcmp(c, "char") == 0)
        std::printf("charfirst %d\n", [] { try { return charfirst(9); } catch (...) { return -1; } }());
    else if (std::strcmp(c, "none") == 0)
        std::printf("none %d\n", none(9));
    return 0;
    }
