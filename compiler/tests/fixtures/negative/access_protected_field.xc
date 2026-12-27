// A protected field named outside its class and subclasses (#943).
// xtc: error "'step' is protected in 'Counter': only 'Counter' and its subclasses use it"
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

i32 main(void) { Counter* c = new Counter(); Stdio.printf("%lu\n", c.step); return 0; }
