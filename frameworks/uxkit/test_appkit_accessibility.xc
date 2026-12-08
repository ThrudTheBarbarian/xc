// test_appkit_accessibility.xc — UXView's accessibility on AppKit, read back from NSAccessibility:
// a native button takes its label, hint and role; a drawn heading and an alert strip are elements of
// the window's content view at their frames; a token field's chips are elements read with their
// security state; a decorative view is left out; an alert is announced when it appears and when its
// words change (once), and UXAccessibility.announce reads words out.  A token field's editor takes the
// field's label; a label naming a field gives it its words and is not read on its own; a native
// table's drawn cells are read as their cell views' words, and its rows are not walked as elements.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTokenField.xc"
#import "UXBanner.xc"
#import "UXTableView.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_acc_control(i32 handle, i32 node, u8* out, i32 cap);
i32 ux_ak_test_acc_elements(i32 handle);
i32 ux_ak_test_acc_element(i32 handle, i32 i, u8* out, i32 cap);
i32 ux_ak_test_acc_said(u8* out, i32 cap);
i32 ux_ak_test_table_cell_acc(i32 handle, i32 node, i32 row, i32 col, u8* out, i32 cap);
i32 ux_ak_test_acc_listed(i32 handle, i32 node);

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
// a mail row: a drawn cell view with one combined label
class MailRow : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)255, (i32)255);
        }
    }
class Inbox : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)2;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"";
        }
    UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
        {
        MailRow* m = (MailRow* ?)reuse;
        if (m == (MailRow*)0)
            {
            m = new MailRow();
            }
        m.setAccessibilityLabel(row == (i32)0 ? (u8*)"Unread, Alice, The quarterly report, 1 Dec" : (u8*)"Bob, Lunch, 2 Dec");
        return m;
        }
    }
Inbox* gInbox = (Inbox*)0;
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
    i32 n = ux_ak_test_acc_elements(h);
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        ux_ak_test_acc_element(h, i, out, (i32)256);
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
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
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
    UXLabel* other = new UXLabel();
    other.setTitle((u8*)"Reference");
    content.addSubview(other, UXGeom.make((i16)400, (i16)140, (i16)80, (i16)22));
    UXTableView* list = new UXTableView();
    content.addSubview(list, UXGeom.make((i16)10, (i16)170, (i16)380, (i16)80));
    list.addColumn((u8*)"", (i16)380);
    list.setShowsHeader(false);
    gInbox = new Inbox();
    list.setDataSource(gInbox);
    UXButton* send = new UXButton();
    send.setTitle((u8*)"Send");
    content.addSubview(send, UXGeom.make((i16)500, (i16)260, (i16)90, (i16)28));
    send.setAccessibilityLabel((u8*)"Send message");
    send.setAccessibilityHint((u8*)"Sends it to everyone on the To line");
    win.tree.finalise();
    to.addToken((u8*)"bob@example.net");
    to.addToken((u8*)"dave@example.com");
    to.setAccessibilityLabel((u8*)"To");
    list.reloadData();
    win.displayAll();
    i32 h = win.handle;
    u8 out[256];
    i32 said0 = ux_ak_test_acc_said(&out[0], (i32)256);

    ux_ak_test_acc_control(h, (i32)send.index, &out[0], (i32)256);
    Stdio.printf("  (send: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"Send message") && has(&out[0], (u8*)"Sends it to everyone"), "a native button takes its label and hint");
    i32 hi = element(h, (u8*)"New message", &out[0]);
    Stdio.printf("  (heading: %s)\n", &out[0]);
    ck(hi >= (i32)0 && has(&out[0], (u8*)"AXHeading|") && has(&out[0], (u8*)"|10,10,300,24"), "a drawn heading is an element, a heading, at its frame");
    i32 di = element(h, (u8*)"dave@example.com", &out[0]);
    Stdio.printf("  (dave: %s)\n", &out[0]);
    ck(di >= (i32)0 && has(&out[0], (u8*)"will receive this unencrypted"), "a token is an element read with its security state");
    i32 bi = element(h, (u8*)"bob@example.net", &out[0]);
    ck(bi >= (i32)0 && has(&out[0], (u8*)"encrypted") && !has(&out[0], (u8*)"unencrypted"), "...and the encrypted one as encrypted");
    ck(element(h, (u8*)"decorative", &out[0]) < (i32)0, "a view hidden from accessibility is left out");
    ux_ak_test_acc_control(h, (i32)to.entry.index, &out[0], (i32)256);
    Stdio.printf("  (to's editor: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"|To|"), "a token field's editor takes the field's label");
    ux_ak_test_acc_control(h, (i32)subject.index, &out[0], (i32)256);
    Stdio.printf("  (subject field: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"|Subject|"), "a field named by a label reads with the label's words");
    ck(ux_ak_test_acc_listed(h, (i32)subjLabel.index) == (i32)0 && ux_ak_test_acc_listed(h, (i32)other.index) == (i32)1 &&
           ux_ak_test_acc_listed(h, (i32)subject.index) == (i32)1,
       "...and the label is not among the content view's children (a plain label and the field are)");
    ux_ak_test_table_cell_acc(h, (i32)list.index, (i32)0, (i32)0, &out[0], (i32)256);
    Stdio.printf("  (table row 0: %s)\n", &out[0]);
    ck(has(&out[0], (u8*)"Unread, Alice, The quarterly report"), "a native table's drawn cell is read as its cell view's label");
    ck(element(h, (u8*)"Alice, The quarterly", &out[0]) < (i32)0, "...and the table's rows are not walked as stray elements over it");
    ck(element(h, (u8*)"Dave will receive", &out[0]) < (i32)0, "a hidden alert is not there");

    // the warning appears: it is an element, and it is read out once
    warn.setHidden(false);
    win.displayAll();
    i32 wi = element(h, (u8*)"Dave will receive", &out[0]);
    ck(wi >= (i32)0, "the shown alert is an element");
    i32 said1 = ux_ak_test_acc_said(&out[0], (i32)256);
    Stdio.printf("  (said %d: %s)\n", said1 - said0, &out[0]);
    ck(said1 == said0 + (i32)1 && has(&out[0], (u8*)"Dave will receive this unencrypted"), "the alert is read out when it appears");
    win.displayAll();
    ck(ux_ak_test_acc_said(&out[0], (i32)256) == said1, "...once, not on every pass");
    warn.setText((u8*)"Dave and Erin will receive this unencrypted.");
    win.displayAll();
    i32 said2 = ux_ak_test_acc_said(&out[0], (i32)256);
    ck(said2 == said1 + (i32)1 && has(&out[0], (u8*)"Dave and Erin"), "...and again when its words change");
    UXAccessibility.announce((u8*)"Message sent");
    ck(ux_ak_test_acc_said(&out[0], (i32)256) == said2 + (i32)1 && has(&out[0], (u8*)"Message sent"), "UXAccessibility.announce reads words out");
    Stdio.printf(gFails == (i32)0 ? "PASS: accessibility (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
