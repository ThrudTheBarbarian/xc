// The static initialisers that still run before a class's first static call
// (#1505 keeps them): the init of a class whose methods are all static (its
// fields are class state, kept in its static block), and a `static void init`
// in a class that also has instance methods.
#import "Stdio.xc"

class Seeds
    {
    i32 seed;
    void init(void)
        {
        seed = (i32)42;
        }
    static i32 get(void)
        {
        return seed;
        }
    }

class Mixed
    {
    static i32 n;
    i32 x;
    static void init(void)
        {
        n = (i32)5;
        }
    void show(void)
        {
        Stdio.printf("x %d\n", x);
        }
    static i32 get(void)
        {
        return n;
        }
    }

i32 main(void)
    {
    Stdio.printf("seeds %d\n", Seeds.get());
    Stdio.printf("mixed %d\n", Mixed.get());
    return 0;
    }
