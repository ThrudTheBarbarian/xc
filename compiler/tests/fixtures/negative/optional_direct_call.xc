// A direct call to an optional protocol method is refused (#1758): the method
// may be absent, its slot is null, and the call used to jump through zero.
// Take `&d.maybe` and test it; see optional_fallback.xc.
// xtc: error "'maybe' is optional on protocol 'Del' — it may not be implemented, so it cannot be called directly. Take '&d.maybe' and test it before calling."
protocol Del {
    void must(void);
    optional i32 maybe(i32 x);
}
class Lacks <Del> {
    void must(void) { }
}
i32 callIt(Del* d) { return d.maybe(41); }
i32 main(void)
{
    return callIt(new Lacks());
}
