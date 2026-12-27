// access_levels.xc — public / internal / protected / private / readonly
// (#943), each used where its level allows: a private field behind a public
// getter, a private helper called from its own class, a protected field and
// method from a subclass, a readonly field written by its own class and read
// from outside, a private init behind a static factory, and fields named
// `private` and `public` (the words are contextual).
#import "Stdio.xc"

class Counter
    {
    private u32 _count;
    public readonly u32 total;
    protected u32 step;
    internal u32 tag;
    u32 private;
    u32 public;

    void init(void)
        {
        _count = (u32)0;
        total = (u32)0;
        step = (u32)1;
        tag = (u32)7;
        private = (u32)3;
        public = (u32)4;
        }
    public u32 count(void) { return _count; }
    public void bump(void) { _count = _count + step; total++; }
    private u32 twice(void) { return _count * (u32)2; }
    public u32 report(void) { return twice(); }
    protected u32 stepOf(void) { return step; }
    }

class Fast : Counter
    {
    void init(void) { super.init(); step = (u32)5; }
    u32 stepTwice(void) { return stepOf() * (u32)2; }
    }

class Box
    {
    private u32 v;
    private void init(u32 x) { v = x; }
    static Box* make(u32 x) { return new Box(x); }
    u32 value(void) { return v; }
    }

i32 main(void)
{
    Counter* c = new Counter();
    c.bump();
    c.bump();
    Stdio.printf("count %lu total %lu report %lu tag %lu fields %lu %lu\n", c.count(), c.total, c.report(), c.tag, c.private, c.public);
    Fast* f = new Fast();
    f.bump();
    Stdio.printf("fast %lu step2 %lu\n", f.count(), f.stepTwice());
    Box* b = Box.make((u32)42);
    Stdio.printf("box %lu\n", b.value());
    return 0;
}
