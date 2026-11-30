// A client of a library whose functions and methods return a class by value:
// it takes each result as the interface says the library returns it.
#import "Stdio.xc"
#import <mod-byvalue>
i32 main(void)
{
        {
        Box r = makeBox(5);
        Stdio.printf("makeBox n=%d m=%d t=%d\n", r.n, r.m, r.t.id);
        Box s = same(r);
        Stdio.printf("same n=%d m=%d t=%d\n", s.n, s.m, s.t.id);
        Box u = bumped(r);
        Stdio.printf("bumped n=%d r.n=%d\n", u.n, r.n);
        Box o = Box.of(3);
        Stdio.printf("of sum=%d\n", o.sum());
        Box d = o.doubled();
        Stdio.printf("doubled sum=%d\n", d.sum());
        Stdio.printf("tags=%d\n", liveTags());
        }
    Stdio.printf("tags after=%d\n", liveTags());
    return 0;
}
