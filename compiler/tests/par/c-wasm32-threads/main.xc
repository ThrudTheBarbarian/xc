// xc's threads calling C (#1235): each thread's C thread-locals and errno
// are its own, libc knows each thread apart, and a recursive mutex
// serialises them.
#import "Stdio.xc"
#import "Thread.xc"
extern void c_init(void);
extern i32 c_bump(i32 n);
extern i32 c_errno(void);
extern void c_add(i32 slot, i32 n);
extern i32 c_shared(void);
extern i32 c_distinct(void);

class Worker : Object
    {
    i32 slot;
    i32 count;
    i32 err;
    void run(void)
        {
        count = c_bump(slot + (i32)4);
        c_add(slot, (i32)20000);
        err = c_errno();
        }
    }

i32 main(void)
    {
    c_init();
    i32 mine = c_bump((i32)3);
    Worker* a = new Worker();
    a.slot = (i32)1;
    Worker* b = new Worker();
    b.slot = (i32)2;
    Thread* ta = Thread.spawn(&a.run);
    Thread* tb = Thread.spawn(&b.run);
    c_add((i32)0, (i32)20000);
    ta.join();
    tb.join();
    Stdio.printf("main %d errno %d\n", mine, c_errno());
    Stdio.printf("threads %d errno %d, %d errno %d\n", a.count, a.err, b.count, b.err);
    Stdio.printf("shared %d distinct %d\n", c_shared(), c_distinct());
    return 0;
    }
