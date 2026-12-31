#import "Foundation.xc"
#import "Mutex.xc"
extern i32 add2(i32 a, i32 b);
i32 main()
    {
    Mutex* m = new Mutex();
    m.lock();
    i32 r = add2(40, 2);
    m.unlock();
    Stdio.printf("mutex ok, add2 = %d\n", r);
    return 0;
    }
