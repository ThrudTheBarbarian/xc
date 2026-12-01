// A static field is reached only from its own class (and its subclasses), so
// code outside reads and writes it through a static method. The compiler
// failed in lowering ("unsupported: member of a non-struct C SX .calls")
// instead of saying so.
// xtc: error "static field 'calls' of 'SX' is used outside its class; read and write it through a static method of SX"
#import "Stdio.xc"

class SX
{
    static u32 calls;
    static u32 bump(u32 by) { calls = calls + by; return calls; }
}

i32 main(void)
{
    SX.calls = (u32)5;
    Stdio.printf("%lu\n", SX.bump((u32)1));
    return 0;
}
