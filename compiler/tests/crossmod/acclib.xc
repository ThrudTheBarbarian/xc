// acclib.xc — access-lib.sh's library (#943): one class with a member at
// each level, private and internal fields before public ones (the client's
// layout must still place them), a readonly counter and a protected hook.
#import "Stdio.xc"

class Meter
    {
    private u32 _raw;
    internal u32 cal;
    public readonly u32 reads;
    protected u32 scale;
    public u32 label;

    void init(void) { _raw = (u32)10; cal = (u32)2; reads = (u32)0; scale = (u32)3; label = (u32)77; }
    public u32 raw(void) { reads++; return _raw; }
    internal u32 calibrated(void) { return _raw * cal; }
    protected u32 scaled(void) { return _raw * scale; }
    private u32 secretTwice(void) { return _raw * (u32)2; }
    public u32 viaPrivate(void) { return secretTwice() + calibrated(); }
    }
