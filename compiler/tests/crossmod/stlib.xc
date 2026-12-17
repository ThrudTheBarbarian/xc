// stlib.xc — a library that bumps a standard-library class's static ivar
// (std-statics.sh, #1695). SsTally is appended to the prelude's Map.xc in the
// test's copy of the standard library, so both sides compile it.
class StLib
    {
    static u32 bump(void) { return SsTally.bump(); }
    }
