// label_names_per_function.xc — an arm64 local label is file-scoped, and its
// counter restarts in every function, so each label carries its function's
// own name. Two cases that once shared a label and failed to assemble:
// - a `while (at >= 0 && par(at) != p) at = par(at);` chain walk, rotated on
//   arm64 Linux and Android, whose exit reads the value the back edge
//   rewrites: those phi copies go behind a label of their own, and two such
//   functions in one file both named it `.Lpc_2`;
// - `Foo$bar_baz` and `Foo_bar$baz`, whose labels matched while `$` was
//   written as `_`.

#import "Stdio.xc"

class Ints
{
    i32* d;

    static Ints* sized(i32 n, i32 v)
        {
        Ints* o = new Ints();
        o.d = new i32[n];
        for (i32 i = 0; i < n; i = i + 1)
            o.d[i] = v;
        return o;
        }

    i32 get(i32 i) { return d[i]; }
    void set(i32 i, i32 v) { d[i] = v; }
}

class Tree
{
    Ints* cpar;

    // The node under p on c's chain (c itself when its parent is p); -2 when c is p.
    i32 under(i32 p, i32 c)
        {
        if (c == p)
            return -2;
        i32 at = c;
        while (at >= 0 && cpar.get(at) != p)
            at = cpar.get(at);
        return at;
        }

    // The same walk from the other side, in a second function of this file.
    i32 above(i32 p, i32 c)
        {
        if (c == p)
            return -3;
        i32 at = c;
        while (at >= 0 && cpar.get(at) != p)
            at = cpar.get(at);
        return at;
        }
}

class Foo
{
    static i64 bar_baz(Tree* t, i64 n)
        {
        i64 s = 0;
        for (i64 i = 0; i < n; i = i + 1)
            if (i > 3)
                s = s + i + t.under(1, (i32)(i % 8));
        return s;
        }
}

class Foo_bar
{
    static i64 baz(Tree* t, i64 n)
        {
        i64 s = 1;
        for (i64 i = 0; i < n; i = i + 1)
            if (i > 2)
                s = s + i * 2 + t.above(2, (i32)(i % 8));
        return s;
        }
}

i32 main(void)
{
    Tree* t = new Tree();
    t.cpar = Ints.sized(8, -1);
    for (i32 i = 1; i < 8; i = i + 1)
        t.cpar.set(i, i - 1);
    Stdio.printf("under %d %d %d\n", t.under(2, 6), t.under(9, 5), t.under(4, 4));
    Stdio.printf("above %d %d %d\n", t.above(3, 7), t.above(0, 0), t.above(6, 2));
    Stdio.printf("names %ld %ld\n", Foo.bar_baz(t, 10), Foo_bar.baz(t, 10));
    return 0;
}
