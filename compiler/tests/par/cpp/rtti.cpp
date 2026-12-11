// rtti.cpp — RTTI with virtual inheritance: a diamond through virtual bases,
// dynamic_cast across it (a cross cast and one that fails), typeid, and a
// field of the virtual base read through a second base.
#include <cstdio>
#include <typeinfo>
struct Base { virtual ~Base() {} virtual int f() const { return 1; } int b = 10; };
struct L : virtual Base { int f() const override { return 2; } int l = 20; };
struct R : virtual Base { int r = 30; };
struct D : L, R { int d = 40; int f() const override { return b + l + r + d; } };
int main() {
    D d; Base* p = &d; R* rp = &d;
    L* lp = dynamic_cast<L*>(rp);
    R* none = dynamic_cast<R*>(static_cast<Base*>(new L));
    printf("%d %d %d %d %d\n", p->f(), lp ? lp->l : -1, none ? 1 : 0, typeid(*p) == typeid(D) ? 1 : 0, rp->b);
}
