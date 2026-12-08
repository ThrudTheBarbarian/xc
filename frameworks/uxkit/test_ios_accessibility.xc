// test_ios_accessibility.xc — UXView's accessibility on iOS, read back from UIAccessibility
// (run_ios_accessibility.sh, the simulator): a native button takes its label and hint; a drawn heading
// is an element with the header trait at its frame; a token field's chips are elements read with their
// security state; a decorative view is left out; an alert is announced when it appears and when its
// words change (once), and UXAccessibility.announce posts an announcement.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTokenField.xc"
#import "UXBanner.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_acc_control(i32 handle, i32 node, u8* out, i32 cap);
extern i32 ux_ios_test_acc_elements(i32 handle);
extern i32 ux_ios_test_acc_element(i32 handle, i32 i, u8* out, i32 cap);
extern i32 ux_ios_test_acc_said(u8* out, i32 cap);
extern i32 ux_ios_test_acc_listed(i32 handle, i32 node);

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
    i32 n = ux_ios_test_acc_elements(h);
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        ux_ios_test_acc_element(h, i, out, (i32)256);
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
UXTokenField* gTo;
UXLabel* gSubjLabel;
UXTextField* gSubject;
UXLabel* gOther;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    i32 h = gWin.handle;
    u8 out[256];
    i32 said0 = ux_ios_test_acc_said(&out[0], (i32)256);
    ux_ios_test_acc_control(h, (i32)gSend.index, &out[0], (i32)256);
    Stdio.printf("  (send: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"Send message") && has(&out[0], (u8*)"Sends it to everyone"), "a native button takes its label and hint");
    i32 hi = element(h, (u8*)"New message", &out[0]);
    Stdio.printf("  (heading: %s)\n", &out[0]);
    ck(hi >= (i32)0 && has(&out[0], (u8*)"65536|") && has(&out[0], (u8*)"|20,70,300,24"), "a drawn heading is an element with the header trait, at its frame");
    i32 di = element(h, (u8*)"dave@example.com", &out[0]);
    Stdio.printf("  (dave: %s)\n", &out[0]);
    ck(di >= (i32)0 && has(&out[0], (u8*)"will receive this unencrypted"), "a token is an element read with its security state");
    ck(element(h, (u8*)"decorative", &out[0]) < (i32)0, "a view hidden from accessibility is left out");
    ux_ios_test_acc_control(h, (i32)gTo.entry.index, &out[0], (i32)256);
    Stdio.printf("  (to's editor: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"|To|"), "a token field's editor takes the field's label");
    ux_ios_test_acc_control(h, (i32)gSubject.index, &out[0], (i32)256);
    ck(has(&out[0], (u8*)"|Subject|"), "a field named by a label reads with the label's words");
    ck(ux_ios_test_acc_listed(h, (i32)gSubjLabel.index) == (i32)0 && ux_ios_test_acc_listed(h, (i32)gOther.index) == (i32)1 &&
           ux_ios_test_acc_listed(h, (i32)gSubject.index) == (i32)1,
       "...and the label is not among the container's elements (a plain label and the field are)");
    ck(element(h, (u8*)"Dave will receive", &out[0]) < (i32)0, "a hidden alert is not there");
    gWarn.setHidden(false);
    gWin.displayAll();
    ck(element(h, (u8*)"Dave will receive", &out[0]) >= (i32)0, "the shown alert is an element");
    i32 said1 = ux_ios_test_acc_said(&out[0], (i32)256);
    ck(said1 == said0 + (i32)1 && has(&out[0], (u8*)"Dave will receive this unencrypted"), "the alert is announced when it appears");
    gWin.displayAll();
    ck(ux_ios_test_acc_said(&out[0], (i32)256) == said1, "...once, not on every pass");
    gWarn.setText((u8*)"Dave and Erin will receive this unencrypted.");
    gWin.displayAll();
    i32 said2 = ux_ios_test_acc_said(&out[0], (i32)256);
    ck(said2 == said1 + (i32)1 && has(&out[0], (u8*)"Dave and Erin"), "...and again when its words change");
    UXAccessibility.announce((u8*)"Message sent");
    ck(ux_ios_test_acc_said(&out[0], (i32)256) == said2 + (i32)1 && has(&out[0], (u8*)"Message sent"), "UXAccessibility.announce posts an announcement");
    Stdio.printf(gFails == (i32)0 ? "PASS: accessibility (iOS)\n" : "FAIL: %d check(s)\n", gFails);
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
    gTo = to;
    c.addSubview(to, UXGeom.make((i16)20, (i16)150, (i16)340, (i16)30));
    gSubjLabel = new UXLabel();
    gSubjLabel.setTitle((u8*)"Subject");
    c.addSubview(gSubjLabel, UXGeom.make((i16)20, (i16)270, (i16)70, (i16)30));
    gSubject = new UXTextField();
    c.addSubview(gSubject, UXGeom.make((i16)100, (i16)270, (i16)260, (i16)30));
    gSubjLabel.labelFor(gSubject);
    gOther = new UXLabel();
    gOther.setTitle((u8*)"Reference");
    c.addSubview(gOther, UXGeom.make((i16)20, (i16)310, (i16)200, (i16)30));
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
    to.setAccessibilityLabel((u8*)"To");
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
