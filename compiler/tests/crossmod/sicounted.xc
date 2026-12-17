// sicounted.xc — Counted, imported by siobj.xc and siboth.xc (#655): both
// modules use its statics, and its static init runs once, whichever module
// uses them first. One source for both copies, as a link of objects that
// each define a class requires.
class Counted : Object
    {
    static i32 base;
    static u32 runs;
    static void init(void) { runs = runs + 1; base = 40; }
    static i32 get(void) { return base + 2; }
    static u32 initRuns(void) { return runs; }
    }
