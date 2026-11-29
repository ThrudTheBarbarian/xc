// class_static_array — a static array ivar is one class-wide array: written
// and read by static and instance methods, inherited by a subclass, and kept
// between calls.
#import "Stdio.xc"
class Holder
    {
    static u32 _xs[4];
    static i16 _ys[3];
    static void fill() { _ys[0] = 5; _ys[1] = -6; _ys[2] = 7; }
    static void put(u32 i, u32 v) { _xs[i] = v; }
    static u32 get(u32 i) { return _xs[i]; }
    i32 sumYs() { i32 s = 0; for (u32 i = 0; i < 3; i++) s = s + _ys[i]; return s; }
    }
class Sub : Holder
    {
    static void bump(u32 i) { _xs[i] = _xs[i] + 1; }
    }
i32 main(void)
    {
    Holder.fill();
    Holder.put(2, 7);
    Sub.bump(2);
    Sub.bump(3);
    Holder* h = new Holder();
    Stdio.printf("%u %u %u %d\n", Holder.get(2), Holder.get(3), Holder.get(0), h.sumYs());
    return 0;
    }
