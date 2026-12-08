// test_web_accessibility.xc — UXView's accessibility on the web, read back from the node rig's record
// of the page's ARIA layer: every control is an item (a plain button is a button), a labelled one
// carries its label and description, a drawn heading is a heading at its frame, a token field's chips
// are read with their security state, a decorative view is left out, and an alert goes to the live
// region when it appears and when its words change (once); UXAccessibility.announce does too.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTokenField.xc"
#import "UXBanner.xc"
extern i32 ux_test_acc_count(i32 handle);
extern i32 ux_test_acc_item(i32 handle, i32 k, u8* out, i32 cap);
extern i32 ux_test_acc_said(u8* out, i32 cap);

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
States* gStates = (States*)0; // the field's delegate is weak: kept alive here
class Plain : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)240, (i32)240, (i32)240);
        }
    }
// The i-th element whose words contain `words`, or -1; its description into out.
i32 element(i32 h, u8* words, u8* out)
    {
    i32 n = ux_test_acc_count(h);
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        ux_test_acc_item(h, i, out, (i32)256);
        if (has(out, words))
            {
            return i;
            }
        }
    out[0] = (u8)0;
    return (i32)-1;
    }
void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Compose", UXGeom.make((i16)40, (i16)40, (i16)600, (i16)300), content);
    app.addWindow(win);
    Plain* heading = new Plain();
    content.addSubview(heading, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)24));
    heading.setAccessibilityRole((i32)UX_ROLE_HEADING);
    heading.setAccessibilityLabel((u8*)"New message");
    UXBanner* warn = new UXBanner();
    warn.setText((u8*)"Dave will receive this unencrypted.");
    content.addSubview(warn, UXGeom.make((i16)10, (i16)40, (i16)580, (i16)40));
    warn.setHidden(true);
    UXTokenField* to = new UXTokenField();
    content.addSubview(to, UXGeom.make((i16)10, (i16)90, (i16)580, (i16)30));
    gStates = new States();
    to.setDelegate(gStates);
    Plain* rule = new Plain();
    content.addSubview(rule, UXGeom.make((i16)10, (i16)130, (i16)580, (i16)2));
    rule.setAccessibilityLabel((u8*)"a decorative rule");
    rule.setAccessibilityHidden(true);
    UXLabel* subjLabel = new UXLabel();
    subjLabel.setTitle((u8*)"Subject");
    content.addSubview(subjLabel, UXGeom.make((i16)10, (i16)140, (i16)60, (i16)22));
    UXTextField* subject = new UXTextField();
    content.addSubview(subject, UXGeom.make((i16)80, (i16)140, (i16)300, (i16)22));
    subjLabel.labelFor(subject);
    UXButton* plain = new UXButton();
    plain.setTitle((u8*)"Attach");
    content.addSubview(plain, UXGeom.make((i16)10, (i16)260, (i16)90, (i16)28));
    UXButton* send = new UXButton();
    send.setTitle((u8*)"Send");
    content.addSubview(send, UXGeom.make((i16)500, (i16)260, (i16)90, (i16)28));
    send.setAccessibilityLabel((u8*)"Send message");
    send.setAccessibilityHint((u8*)"Sends it to everyone on the To line");
    win.tree.finalise();
    to.addToken((u8*)"bob@example.net");
    to.addToken((u8*)"dave@example.com");
    to.setAccessibilityLabel((u8*)"To");
    win.displayAll();
    i32 h = win.handle;
    u8 out[256];
    i32 said0 = ux_test_acc_said(&out[0], (i32)256);

    i32 si = element(h, (u8*)"Send message", &out[0]);
    Stdio.printf("  (send: %s)\n", &out[0]);
    ck(si >= (i32)0 && has(&out[0], (u8*)"button|") && has(&out[0], (u8*)"Sends it to everyone"), "a labelled button is a button with its label and hint");
    i32 pi = element(h, (u8*)"Attach", &out[0]);
    ck(pi >= (i32)0 && has(&out[0], (u8*)"button|Attach|"), "a plain button, nothing set, is still a button with its title");
    i32 hi = element(h, (u8*)"New message", &out[0]);
    Stdio.printf("  (heading: %s)\n", &out[0]);
    ck(hi >= (i32)0 && has(&out[0], (u8*)"heading|") && has(&out[0], (u8*)"10,10,300,24"), "a drawn heading is an element, a heading, at its frame");
    i32 di = element(h, (u8*)"dave@example.com", &out[0]);
    Stdio.printf("  (dave: %s)\n", &out[0]);
    ck(di >= (i32)0 && has(&out[0], (u8*)"will receive this unencrypted"), "a token is an element read with its security state");
    i32 bi = element(h, (u8*)"bob@example.net", &out[0]);
    ck(bi >= (i32)0 && has(&out[0], (u8*)"encrypted") && !has(&out[0], (u8*)"unencrypted"), "...and the encrypted one as encrypted");
    ck(element(h, (u8*)"decorative", &out[0]) < (i32)0, "a view hidden from accessibility is left out");
    ck(element(h, (u8*)"textbox|To|", &out[0]) >= (i32)0, "a token field's editor is a textbox with the field's label");
    ck(element(h, (u8*)"textbox|Subject|", &out[0]) >= (i32)0, "a field named by a label reads with the label's words");
    ck(element(h, (u8*)"text|Subject|", &out[0]) < (i32)0, "...and the label is not listed on its own");
    ck(element(h, (u8*)"Dave will receive", &out[0]) < (i32)0, "a hidden alert is not there");

    // the warning appears: it is an element, and it is read out once
    warn.setHidden(false);
    win.displayAll();
    i32 wi = element(h, (u8*)"Dave will receive", &out[0]);
    ck(wi >= (i32)0, "the shown alert is an element");
    i32 said1 = ux_test_acc_said(&out[0], (i32)256);
    Stdio.printf("  (said %d: %s)\n", said1 - said0, &out[0]);
    ck(said1 == said0 + (i32)1 && has(&out[0], (u8*)"Dave will receive this unencrypted"), "the alert is read out when it appears");
    win.displayAll();
    ck(ux_test_acc_said(&out[0], (i32)256) == said1, "...once, not on every pass");
    warn.setText((u8*)"Dave and Erin will receive this unencrypted.");
    win.displayAll();
    i32 said2 = ux_test_acc_said(&out[0], (i32)256);
    ck(said2 == said1 + (i32)1 && has(&out[0], (u8*)"Dave and Erin"), "...and again when its words change");
    UXAccessibility.announce((u8*)"Message sent");
    ck(ux_test_acc_said(&out[0], (i32)256) == said2 + (i32)1 && has(&out[0], (u8*)"Message sent"), "UXAccessibility.announce reads words out");
    Stdio.printf(gFails == (i32)0 ? "PASS: accessibility (web)\n" : "FAIL: %d check(s)\n", gFails);
    }
