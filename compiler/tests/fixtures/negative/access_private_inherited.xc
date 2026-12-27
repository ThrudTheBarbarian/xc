// A parent's private field used by bare name in a subclass (#943).
// xtc: error "'_count' is private to 'Counter'"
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

class Sub : Counter { u32 peek(void) { return _count; } }
i32 main(void) { Sub* s = new Sub(); Stdio.printf("%lu\n", s.peek()); return 0; }
