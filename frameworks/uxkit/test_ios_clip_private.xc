// test_ios_clip_private.xc -- a private board in the clipboard's place (UXPasteboard.setGeneral) on iOS
// (run_clip_private.sh, in the simulator): the native fields and text view cut, copy and paste through it
// on their edit menu's actions, and UIPasteboard's general pasteboard keeps what it had (emptied after).  The checks are
// clip_private_body.xc's.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "clip_private_body.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_responder_action(u8* sel);
extern void ux_ios_test_spin(i32 ms);


class IosClip : ClipNative
    {
    void systemSet(u8* s)
        {
        ux_ios_clip_set(s);
        }
    u8* systemText(void)
        {
        return ux_ios_clip_text();
        }
    bool act(UXView* v, u8* role)
        {
        u8* sel = UXPasteboard.streq(role, (u8*)"copy") ? (u8*)"copy:" : UXPasteboard.streq(role, (u8*)"cut") ? (u8*)"cut:" : (u8*)"paste:";
        return ux_ios_test_responder_action(sel) != (i32)0;
        }
    void settle()
        {
        ux_ios_test_spin((i32)300);
        }
    }

UXWindow* gWin;
UXView* gC;
i32 gFails = 0;
String* gKeep;

void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    gFails = clipPrivateRun(gWin, gC, new IosClip());
    ux_ios_clip_set(gKeep != (String*)0 ? gKeep.cString() : (u8*)"");
    Stdio.printf(gFails == (i32)0 ? "PASS: native text controls use a private board (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }

void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    // the simulator's clipboard is not read first: reading another app's copy asks the user (Allow
    // Paste), which a test cannot answer; it is emptied after
    gKeep = (String*)0;
    gC = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Clipboard", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), gC);
    app.addWindow(gWin);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&checks, (i32)800);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
