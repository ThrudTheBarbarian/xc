// A private method taken as a bound method outside its class (#943).
// xtc: error "'twice' is private to 'Counter'"
#import "Stdio.xc"

class Counter
{
    private u32 _count;
    public readonly u32 total;
    protected u32 step;
    void init(void) { _count = (u32)0; total = (u32)0; step = (u32)1; }
    public u32 count(void) { return _count; }
    private u32 twice(void) { return _count * (u32)2; }
}

i32 main(void) { Counter* c = new Counter(); callback f u32(void) = &c.twice; if (f) Stdio.printf("%lu\n", f()); return 0; }
