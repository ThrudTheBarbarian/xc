// licm_guarded_field.xc — the loop's condition tests a FIELD against nil
// (`f != nil && i < f.count()`) and its body reads through that field: with
// the field nil, nothing may read through it (#1154, a field-guard form of
// #1112). The same loop with a local, a parameter, an `if` guard outside the
// loop, or a body that does not touch the field.
#import "Foundation.xc"
#import "Stdio.xc"
class Box
{
    Array* f;
    u32 bad()
    {
        u32 t = (u32)0;
        for (u32 i = (u32)0; f != nil && i < (u32)f.count(); i = i + (u32)1)
            t = t + (u32)f.count();
        return t;
    }
    u32 bodyNoField()
    {
        u32 t = (u32)0;
        for (u32 i = (u32)0; f != nil && i < (u32)f.count(); i = i + (u32)1)
            t = t + (u32)1;
        return t;
    }
    u32 viaLocal()
    {
        Array* b = f;
        u32 t = (u32)0;
        for (u32 i = (u32)0; b != nil && i < (u32)b.count(); i = i + (u32)1)
            t = t + (u32)b.count();
        return t;
    }
    u32 ifGuard()
    {
        u32 t = (u32)0;
        if (f != nil)
            for (u32 i = (u32)0; i < (u32)f.count(); i = i + (u32)1)
                t = t + (u32)f.count();
        return t;
    }
}
u32 viaParam(Array* b)
{
    u32 t = (u32)0;
    for (u32 i = (u32)0; b != nil && i < (u32)b.count(); i = i + (u32)1)
        t = t + (u32)b.count();
    return t;
}
i32 main(void)
{
    Box* x = new Box();
    Stdio.printf("nil: %u %u %u %u %u\n", x.bad(), x.bodyNoField(), x.viaLocal(), x.ifGuard(), viaParam(x.f));
    x.f = new Array();
    x.f.add((Object*)String.withCString("a"));
    x.f.add((Object*)String.withCString("b"));
    Stdio.printf("two: %u %u %u %u %u\n", x.bad(), x.bodyNoField(), x.viaLocal(), x.ifGuard(), viaParam(x.f));
    return (i32)0;
}
