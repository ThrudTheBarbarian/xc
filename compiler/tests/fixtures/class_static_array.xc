// class_static_array — a static array ivar is one class-wide array: written
// and read by static and instance methods, inherited by a subclass, and kept
// between calls; brace and string initialisers on static arrays.
#import "Stdio.xc"
class Holder
    {
    static u32 _xs[4];
    static i16 _ys[3] = { 5, -6, 7 };
    static u8 _name[4] = "abc";
    static u32 _b[2] = { 9, 10 };
    static void put(u32 i, u32 v) { _xs[i] = v; }
    static u32 get(u32 i) { return _xs[i]; }
    static u8* name() { return &_name[0]; }
    static u32 b1() { return _b[1]; }
    i32 sumYs() { i32 s = 0; for (u32 i = 0; i < 3; i++) s = s + _ys[i]; return s; }
    }
class Sub : Holder
    {
    static void bump(u32 i) { _xs[i] = _xs[i] + 1; }
    }
i32 main(void)
    {
    Holder.put(2, 7);
    Sub.bump(2);
    Sub.bump(3);
    Holder* h = new Holder();
    Stdio.printf("%u %u %u %d %s %u\n", Holder.get(2), Holder.get(3), Holder.get(0), h.sumYs(), (u8*)Holder.name(), Holder.b1());
    return 0;
    }
