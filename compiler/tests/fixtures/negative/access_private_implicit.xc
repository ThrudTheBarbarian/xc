// A parent's private method called by bare name in a subclass (#943).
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

class Sub : Counter { u32 go(void) { return twice(); } }
i32 main(void) { Sub* s = new Sub(); Stdio.printf("%lu\n", s.go()); return 0; }
