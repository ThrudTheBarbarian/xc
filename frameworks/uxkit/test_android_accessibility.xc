// test_android_accessibility.xc — UXView's accessibility on Android, read back from the nodes the
// platform builds for a screen reader (run_android_accessibility.sh, an emulator or device): a native
// button takes its label and hint; a drawn heading is a virtual view marked as a heading at its frame; a token field's chips are elements read with their
// security state; a decorative view is left out; an alert is announced when it appears and when its
// words change (once), and UXAccessibility.announce posts an announcement.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTokenField.xc"
#import "UXBanner.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_acc_control(i32 handle, i32 node, u8* out, i32 cap);
extern i32 ux_and_test_acc_count(i32 handle);
extern i32 ux_and_test_acc_item(i32 handle, i32 i, u8* out, i32 cap);
extern i32 ux_and_test_acc_said(u8* out, i32 cap);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
class States : Object<UXTokenFieldDelegate>
    {
    i32 styleForToken(UXTokenField* f, u8* value)
        {
        return has(value, (u8*)"dave") ? (i32)UX_TOKEN_OPEN_LOCK | (i32)UX_TOKEN_PROVISIONAL : (i32)UX_TOKEN_SECURE;
        }
    }
States* gStates = (States*)0;
class Plain : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)240, (i32)240, (i32)240);
        }
    }
i32 element(i32 h, u8* words, u8* out)
    {
    i32 n = ux_and_test_acc_count(h);
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        ux_and_test_acc_item(h, i, out, (i32)256);
        if (has(out, words))
            {
            return i;
            }
        }
    out[0] = (u8)0;
    return (i32)-1;
    }
UXWindow* gWin;
UXBanner* gWarn;
UXButton* gSend;
void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    i32 h = gWin.handle;
    u8 out[256];
    i32 said0 = ux_and_test_acc_said(&out[0], (i32)256);
    ux_and_test_acc_control(h, (i32)gSend.index, &out[0], (i32)256);
    Stdio.printf("  (send: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"Send message") && has(&out[0], (u8*)"Sends it to everyone"), "a native button takes its label and hint");
    i32 hi = element(h, (u8*)"New message", &out[0]);
    Stdio.printf("  (heading: %s)\n", &out[0]);
    ck(hi >= (i32)0 && has(&out[0], (u8*)"|heading|"), "a drawn heading is a virtual view marked as a heading");
    i32 di = element(h, (u8*)"dave@example.com", &out[0]);
    Stdio.printf("  (dave: %s)\n", &out[0]);
    ck(di >= (i32)0 && has(&out[0], (u8*)"will receive this unencrypted"), "a token is an element read with its security state");
    ck(element(h, (u8*)"decorative", &out[0]) < (i32)0, "a view hidden from accessibility is left out");
    ck(element(h, (u8*)"Dave will receive", &out[0]) < (i32)0, "a hidden alert is not there");
    gWarn.setHidden(false);
    gWin.displayAll();
    ck(element(h, (u8*)"Dave will receive", &out[0]) >= (i32)0, "the shown alert is an element");
    i32 said1 = ux_and_test_acc_said(&out[0], (i32)256);
    ck(said1 == said0 + (i32)1 && has(&out[0], (u8*)"Dave will receive this unencrypted"), "the alert is announced when it appears");
    gWin.displayAll();
    ck(ux_and_test_acc_said(&out[0], (i32)256) == said1, "...once, not on every pass");
    gWarn.setText((u8*)"Dave and Erin will receive this unencrypted.");
    gWin.displayAll();
    i32 said2 = ux_and_test_acc_said(&out[0], (i32)256);
    ck(said2 == said1 + (i32)1 && has(&out[0], (u8*)"Dave and Erin"), "...and again when its words change");
    UXAccessibility.announce((u8*)"Message sent");
    ck(ux_and_test_acc_said(&out[0], (i32)256) == said2 + (i32)1 && has(&out[0], (u8*)"Message sent"), "UXAccessibility.announce reads words out");
    Stdio.printf(gFails == (i32)0 ? "PASS: accessibility (Android)\n" : "FAIL: %d check(s)\n", gFails);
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
    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), c);
    app.addWindow(gWin);
    Plain* heading = new Plain();
    c.addSubview(heading, UXGeom.make((i16)20, (i16)70, (i16)300, (i16)24));
    heading.setAccessibilityRole((i32)UX_ROLE_HEADING);
    heading.setAccessibilityLabel((u8*)"New message");
    gWarn = new UXBanner();
    gWarn.setText((u8*)"Dave will receive this unencrypted.");
    c.addSubview(gWarn, UXGeom.make((i16)20, (i16)100, (i16)340, (i16)40));
    gWarn.setHidden(true);
    UXTokenField* to = new UXTokenField();
    c.addSubview(to, UXGeom.make((i16)20, (i16)150, (i16)340, (i16)30));
    gStates = new States();
    to.setDelegate(gStates);
    Plain* rule = new Plain();
    c.addSubview(rule, UXGeom.make((i16)20, (i16)190, (i16)340, (i16)2));
    rule.setAccessibilityLabel((u8*)"a decorative rule");
    rule.setAccessibilityHidden(true);
    gSend = new UXButton();
    gSend.setTitle((u8*)"Send");
    c.addSubview(gSend, UXGeom.make((i16)260, (i16)220, (i16)100, (i16)36));
    gSend.setAccessibilityLabel((u8*)"Send message");
    gSend.setAccessibilityHint((u8*)"Sends it to everyone on the To line");
    gWin.tree.finalise();
    to.addToken((u8*)"bob@example.net");
    to.addToken((u8*)"dave@example.com");
    gWin.displayAll();
    ux_and_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
