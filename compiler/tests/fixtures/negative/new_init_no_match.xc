// `new T(args)` whose arguments convert to no init of that arity compiled
// silently and ran no init, so every field read back zero (#897). It names
// the inits of that arity instead.
// xtc: error "`new Holder(...)` matches no init: the arguments do not convert to the parameters of Holder.init(b). An allocation that matches no init would leave every field uninitialised."
#import "Stdio.xc"
class Box { u32 n; }
class Holder
{
    u32 got;
    void init(Box* b) { got = 77; }
}
i32 main(void)
{
    Holder* h = new Holder(5);
    Stdio.printf("got %u\n", h.got);
    return 0;
}
