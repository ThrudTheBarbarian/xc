// shadow_nesting.xc — #1588. A name shadowed three levels deep (a class value,
// an i32 inside it, a class value again inside that), and the same class value
// nested in itself twice: each declaration is its own variable, live while the
// outer ones are, so each needs a slot of its own; sharing one by name and type
// made the innermost one's writes the outermost one's.
#import "Stdio.xc"
class V { i32 a; i32 b; }
i32 main(void)
    {
    // three levels: V t / i32 t / V t
    V t; t.a = 1; t.b = 2;
        {
        i32 t = 30;
            {
            V t; t.a = 300; t.b = 301;
            Stdio.printf("level3 %d %d\n", t.a, t.b);
            }
        t = t + 1;
        Stdio.printf("level2 %d\n", t);
        }
    Stdio.printf("level1 %d %d\n", t.a, t.b);
    // the same class value nested in itself, twice
    V u; u.a = 10; u.b = 11;
        {
        V u; u.a = 20; u.b = 21;
            {
            V u; u.a = 30; u.b = 31;
            Stdio.printf("u3 %d %d\n", u.a, u.b);
            }
        Stdio.printf("u2 %d %d\n", u.a, u.b);
        }
    Stdio.printf("u1 %d %d\n", u.a, u.b);
    return 0;
    }
