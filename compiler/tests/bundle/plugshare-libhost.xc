// plugshare-libhost.xc — a host that links libLibD (plugshare-lib.xc) and
// loads plugshare-d, which both carry Deflate.xc: an object made by any of
// the three is a CoderDeflate to all of them (tests/bundle/plugin-share.sh,
// #1696).
#import "Stdio.xc"
#import "Process.xc"
#import "Plugin.xc"
#import "Deflate.xc"
#import <LibD>
typedef Object* Make_t(void);
typedef i32 Is_t(Object* o);
bool yes(String* name, String* publisher, String* domain, String* keyId) { return true; }
i32 main(void)
{
    Plugin* d = Plugin.load(Process.argument((u32)1), &yes);
    if (d == (Plugin*)0) { Stdio.printf("refused: %s\n", Plugin.lastError().cString()); return 1; }
    Make_t* pm = (Make_t*)d.symbol(String.withCString("ShareD$make"));
    Is_t* pi = (Is_t*)d.symbol(String.withCString("ShareD$isCoder"));
    Object* h = new CoderDeflate();
    Object* l = libMake();
    Object* p = pm();
    Stdio.printf("casts %d%d %d%d %d%d\n", libIsCoder(h), pi(h), libIsCoder(p), pi(l),
                 ((CoderDeflate* ?)l != nil) ? 1 : 0, ((CoderDeflate* ?)p != nil) ? 1 : 0);
    return 0;
}
