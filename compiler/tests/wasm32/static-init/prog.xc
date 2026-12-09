// A class's static initialiser in a program that imports Thread.xc but
// starts no thread: its statics are thread-safe, so the loader runs the
// initialiser through the function table, which the module must export.
#import "Stdio.xc"
#import "Thread.xc"
class Counter : Object
    {
    static i32 base = 40;
    static i32 next(void) { base = base + 1; return base; }
    }
i32 main(void)
    {
    Stdio.printf("%d %d\n", Counter.next(), Counter.next());
    return 0;
    }
