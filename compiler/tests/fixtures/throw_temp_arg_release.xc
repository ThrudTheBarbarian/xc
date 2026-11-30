// A call's temporary argument is released when the callee throws (#874),
// as the statement's end releases it when the call returns.
#import "Stdio.xc"
#import "Error.xc"
u32 gLive;
class Thing
    {
    void init(void) { gLive = gLive + 1; }
    void dealloc(void) { gLive = gLive - 1; }
    }
class Holder
    {
    Thing* t;
    Thing* get(void) { return t; }
    }
class E <Error>
    {
    String* m;
    String* message(void) { return m; }
    }
void take(Thing* a) throws
    {
    throw new E();
    }
void run(void) throws
    {
    Holder* h = new Holder();
    h.t = new Thing();
    take(h.get());
    }
i32 main(void)
    {
    try
        {
        run();
        }
    catch (E e)
        {
        }
    Stdio.printf("live %d\n", (i32)gLive);
    return 0;
    }
