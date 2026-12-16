// test_android_clip_private.xc -- a private board in the clipboard's place (UXPasteboard.setGeneral) on
// Android (run_android_clip_private.sh, on an emulator): the fields (UXField) and the text view
// (UXTextEdit) cut, copy and paste through it on their text menu's items, which their Control keys give
// too, and the system clipboard keeps what it had.  The checks are clip_private_body.xc's.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "clip_private_body.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_text_item(i32 which);

class AndClip : ClipNative
    {
    void systemSet(u8* s)
        {
        ux_and_clip_set(s);
        }
    u8* systemText(void)
        {
        return ux_and_clip_text();
        }
    bool act(UXView* v, u8* role)
        {
        i32 k = UXPasteboard.streq(role, (u8*)"copy") ? (i32)0 : UXPasteboard.streq(role, (u8*)"cut") ? (i32)1 : (i32)2;
        return ux_and_test_text_item(k) != (i32)0;
        }
    }

UXWindow* gWin;
UXView* gC;
i32 gFails = 0;
String* gKeep;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void checks(void)
    {
    gFails = clipPrivateRun(gWin, gC, new AndClip());
    ux_and_clip_set(gKeep != (String*)0 ? gKeep.cString() : (u8*)"");
    Stdio.printf(gFails == (i32)0 ? "PASS: native text controls use a private board (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }

void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    u8* was = ux_and_clip_text();
    gKeep = was != (u8*)0 ? String.withCString(was) : (String*)0;
    gC = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Clipboard", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), gC);
    app.addWindow(gWin);
    gWin.displayAll();
    ux_and_test_call_later((pointer)&checks, (i32)800);
    }

void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
