// plugshare-host.xc — loads two plugins that carry Map and NotificationCenter,
// which it carries itself, and checks that the three share one copy of their
// state (tests/bundle/plugin-share.sh, #1696).
#import "Stdio.xc"
#import "Process.xc"
#import "Plugin.xc"
#import "NotificationCenter.xc"
typedef Object* Make_t(void);
typedef i32 Is_t(Object* o);
bool yes(String* name, String* publisher, String* domain, String* keyId) { return true; }
i32 main(void)
{
    Plugin* a = Plugin.load(Process.argument((u32)1), &yes);
    Plugin* b = Plugin.load(Process.argument((u32)2), &yes);
    if (a == (Plugin*)0 || b == (Plugin*)0) { Stdio.printf("refused: %s\n", Plugin.lastError().cString()); return 1; }
    Make_t* am = (Make_t*)a.symbol(String.withCString("ShareA$make"));
    Is_t* ai = (Is_t*)a.symbol(String.withCString("ShareA$isMap"));
    Make_t* ac = (Make_t*)a.symbol(String.withCString("ShareA$center"));
    Make_t* bm = (Make_t*)b.symbol(String.withCString("ShareB$make"));
    Is_t* bi = (Is_t*)b.symbol(String.withCString("ShareB$isMap"));
    Make_t* bc = (Make_t*)b.symbol(String.withCString("ShareB$center"));
    Map* m = new Map();
    Object* x = am();
    Object* y = bm();
    Stdio.printf("casts %d%d%d %d%d%d\n", ai(m), bi(m), ai(y), bi(x), ((Map* ?)x != nil) ? 1 : 0, ((Map* ?)y != nil) ? 1 : 0);
    Object* c = NotificationCenter.shared();
    Stdio.printf("centers %d%d\n", c == ac() ? 1 : 0, c == bc() ? 1 : 0);
    return 0;
}
