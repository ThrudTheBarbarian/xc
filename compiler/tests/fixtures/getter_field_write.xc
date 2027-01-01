// getter_field_write.xc — writes when a class has a field and a same-named
// getter (#2208).
//   T1 public field with private getter: c.x = 5 writes the field; the
//      private getter is not called by the write.
//   T2 f64 field with i32 getter: plain write stores the f64; c.x += 1.0
//      reads through the getter (3) and writes 4.0 to the field.
//   T3 getter only over a u8 field: g.n += 1 reads through n() (105),
//      writes 106 to the field, and the getter runs once.
#import "Stdio.xc"

class Priv
    {
    public i32 x;
    private i32 x() { return 3; }
    public i32 raw() { return x; }
    }

class Mixed
    {
    public f64 x;
    public i32 x() { return 3; }
    public f64 raw() { return x; }
    }

class Counted
    {
    public u8 n;
    public u8 calls;
    public u8 n() { calls = calls + 1; return n + 100; }
    public u8 raw() { return n; }
    }

i32 main()
    {
    Priv* p = new Priv();
    p.x = 5;
    Stdio.printf("priv %d\n", p.raw());

    Mixed* m = new Mixed();
    m.x = 2.0;
    Stdio.printf("mixed %.1f\n", m.raw());
    m.x += 1.0;
    f64 g = (f64)m.x;
    Stdio.printf("mixed %.1f %.1f\n", m.raw(), g);

    Counted* c = new Counted();
    c.n = 5;
    c.n += 1;
    Stdio.printf("counted %d %d\n", (i32)c.raw(), (i32)c.calls);
    return 0;
    }
