// Token.xc — a class libPvLib keeps to itself (lib-private.sh): built with
// --private on this directory, so its clients do not see it.
class Token
    {
    u32 v;
    void init(u32 x) { v = x; }
    u32 value(void) { return v * (u32)3; }
    }
