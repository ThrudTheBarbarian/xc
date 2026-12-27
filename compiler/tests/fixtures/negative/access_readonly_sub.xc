// A readonly field written by a subclass, by bare name (#943).
// xtc: error "'total' is readonly: only 'Counter' writes it"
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

class Sub : Counter { void reset(void) { total = (u32)0; } }
i32 main(void) { Sub* s = new Sub(); s.reset(); return 0; }
