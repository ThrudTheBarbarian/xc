// protohost.xc — loads a by-protocol plugin image (#1860, plugin-abi.md §1)
// with Plugin.load, provides Fence (Plugin.provide(iface, impl)) and calls
// the plugin's Spice protocol through Plugin.open(iface): name returns a
// String, render takes a SharedBuffer and replies with one, and the plugin
// calls back into this program through Fence.
//     protohost <bundle> [yes|no|none]    consent answer when not yet trusted
#import "Stdio.xc"
#import "Process.xc"
#import "Plugin.xc"
#import "IPC.xc"

protocol Fence :version(2.1) :ipc
    {
    void emit(Data* bytes, block reply void(i32 used, Error* e));
    }

protocol Spice :version(1.2) :ipc
    {
    void render(SharedBuffer* src, u32 w, u32 h, block reply void(SharedBuffer* out, Error* e));
    void name(block reply void(String* n, Error* e));
    }

class HostFence <Fence>
    {
    void emit(Data* bytes, block reply void(i32 used, Error* e))
        {
        u8* p = bytes.bytes();
        Stdio.printf("host emit %u bytes:", bytes.length());
        for (u32 i = (u32)0; i < bytes.length(); i++)
            Stdio.printf(" %u", (u32)p[i]);
        Stdio.printf("\n");
        reply((i32)bytes.length() * (i32)2, nil);
        }
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

bool answerYes(String* name, String* publisher, String* domain, String* keyId)
{
    Stdio.printf("asked about %s, yes\n", name.cString());
    return true;
}

bool answerNo(String* name, String* publisher, String* domain, String* keyId)
{
    Stdio.printf("asked about %s, no\n", name.cString());
    return false;
}

String* gName;
Error* gNameErr;
SharedBuffer* gOut;
Error* gOutErr;

i32 main(void)
{
    String* b = Process.argument((u32)1);
    String* how = Process.argumentCount() > (u32)2 ? Process.argument((u32)2) : String.withCString("yes");
    Plugin.provide(Fence.ipc(), (Object*)new HostFence());
    PluginConsent_t* c = &answerYes;
    if (how.equals(String.withCString("no"))) c = &answerNo;
    if (how.equals(String.withCString("none"))) c = (PluginConsent_t*)0;
    Plugin* p = Plugin.load(b, c);
    if (p == (Plugin*)0)
        {
        Stdio.printf("refused: %s\n", Plugin.lastError().cString());
        return (i32)1;
        }
    Spice* s = (Spice* ?)p.open(Spice.ipc());
    if (s == (Spice*)0)
        {
        Stdio.printf("no proxy\n");
        return (i32)1;
        }
    gName = nil;
    gNameErr = nil;
    s.name(block void(String* n, Error* e) {
        gName = n;
        gNameErr = e;
        RunLoop.main().stop();
        });
    RunLoop.main().run();
    Stdio.printf("name %s (%s)\n", gName != nil ? gName.cString() : "nil", msg(gNameErr));
    SharedBuffer* src = SharedBuffer.withLength((u64)4);
    u8* sp = src.bytes();
    sp[0] = (u8)10; sp[1] = (u8)20; sp[2] = (u8)30; sp[3] = (u8)40;
    gOut = nil;
    gOutErr = nil;
    s.render(src, (u32)2, (u32)3, block void(SharedBuffer* out, Error* e) {
        gOut = out;
        gOutErr = e;
        RunLoop.main().stop();
        });
    RunLoop.main().run();
    if (gOut == nil)
        Stdio.printf("render: no buffer (%s)\n", msg(gOutErr));
    else
        {
        u8* q = gOut.bytes();
        Stdio.printf("render %lu bytes, read-only %s:", gOut.length(), gOut.isReadOnly() ? "yes" : "no");
        for (u64 i = (u64)0; i < gOut.length(); i++)
            Stdio.printf(" %u", (u32)q[i]);
        Stdio.printf(" (%s)\n", msg(gOutErr));
        }
    gOut = nil;
    gOutErr = nil;
    s.render((SharedBuffer*)0, (u32)2, (u32)3, block void(SharedBuffer* out, Error* e) {
        gOut = out;
        gOutErr = e;
        RunLoop.main().stop();
        });
    RunLoop.main().run();
    Stdio.printf("render without a source: %s\n", msg(gOutErr));
    return (i32)0;
}
