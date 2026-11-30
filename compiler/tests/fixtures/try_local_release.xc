// A throw out of a try block releases the block's locals, as a jump out of
// it does (#873); a local of the function that throws was released already.
#import "Stdio.xc"
#import "Error.xc"
u32 gLive;
class Thing
    {
    void init(void) { gLive = gLive + 1; }
    void dealloc(void) { gLive = gLive - 1; }
    }
class E <Error>
    {
    String* m;
    String* message(void) { return m; }
    }
void thrower(void) throws
    {
    Thing* t = new Thing();
    throw new E();
    }
void thrower2(void) throws
    {
    throw new E();
    }
i32 main(void)
    {
    try
        {
        Thing* a = new Thing();
        thrower2();
        }
    catch (E e)
        {
        }
    Stdio.printf("live %d\n", (i32)gLive);
    try
        {
        thrower();
        }
    catch (E e)
        {
        }
    Stdio.printf("live %d\n", (i32)gLive);
    return 0;
    }
