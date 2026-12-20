// optional_fallback.xc — an optional protocol method called the safe way
// (#1758): `&d.maybe` is null when the delegate does not implement it, so the
// call is skipped and the fallback taken, where a direct call used to crash.
#import "Stdio.xc"
protocol Del {
    void must(void);
    optional i32 maybe(i32 x);
}
class Has <Del> {
    void must(void) { }
    i32 maybe(i32 x) { return x + 1; }
}
class Lacks <Del> {
    void must(void) { }
}
i32 callIt(Del* d)
{
    callback m i32(i32 x) = &d.maybe;
    if (!m)
        return -1;
    return m(41);
}
i32 main(void)
{
    Stdio.printf("has %d\n", callIt(new Has()));
    Stdio.printf("lacks %d\n", callIt(new Lacks()));
    return 0;
}
