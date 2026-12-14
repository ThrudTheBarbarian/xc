// A static call into a class with instance methods (its own or inherited),
// before any instance exists, does not run the instance init on the class's
// static data (#1505). init is the static initialiser only for a class whose
// methods are all static; here it is Foo's constructor, which calls
// super.init and an instance method, and must not run: no "hello".
#import "Stdio.xc"

class Base
    {
    i32 b;
    void init(void)
        {
        b = (i32)7;
        }
    void hello(void)
        {
        Stdio.printf("hello %d\n", b);
        }
    }

class Foo : Base
    {
    static i32 count;
    i32 x;
    void init(void)
        {
        super.init();
        self.hello();
        x = (i32)1;
        }
    static i32 value(void)
        {
        return count;
        }
    }

i32 main(void)
    {
    Stdio.printf("before\n");
    i32 v = Foo.value();
    Stdio.printf("value %d\n", v);
    return 0;
    }
