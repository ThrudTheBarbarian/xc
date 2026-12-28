// A weak bound method in an overload's mangled name (#2037). A weak bound
// method is spelled `$wbound_u16()` inside the compiler, so the overload's
// name carried `(`, `)` and `$wbound_` unescaped, and the IR text did not
// parse back. Each overload answers which it is.
#import "Stdio.xc"

typedef u16 act_t(void);

class K
    {
    static i32 go(weak:act_t^ f) { if (f) return (i32)f() + (i32)20; return 9; }
    static i32 go(u32 n) { return 11; }
    static i32 go(string s) { return 12; }
    }

i32 main(void)
{
    Stdio.printf("%d %d %d\n", K.go((weak:act_t^)0), K.go((u32)3), K.go("x"));
    return 0;
}
