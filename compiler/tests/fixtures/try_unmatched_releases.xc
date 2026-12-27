// try_unmatched_releases.xc — an error no inner catch arm matches passes to
// the outer try's handler, and on the way it releases the object locals of
// the outer try body it leaves, as a raising call there does. `Res` here was
// never released when the inner `catch (E e)` did not match an `F`.
#import "Foundation.xc"
#import "Error.xc"

class E <Error> { String* message(void) { return String.withCString("e"); } }
class F <Error> { String* message(void) { return String.withCString("f"); } }

class Res
    {
    u32 id;
    void dealloc(void) { Stdio.printf("dealloc %lu\n", id); }
    }

Res* make(u32 id) throws { Res* r = new Res(); r.id = id; return r; }
void fail(void) throws { throw new F(); }

i32 main(void)
    {
    try
        {
        Res* r = make((u32)1);
        try
            {
            fail();
            }
        catch (E e)
            {
            Stdio.printf("inner\n");
            }
        Stdio.printf("after %lu\n", r.id);
        }
    catch (F f)
        {
        Stdio.printf("outer %s\n", f.message().cString());
        }
    Stdio.printf("end\n");
    return 0;
    }
