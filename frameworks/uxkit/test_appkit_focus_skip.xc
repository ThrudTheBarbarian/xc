// test_appkit_focus_skip.xc -- Tab and Shift-Tab pass over hidden and disabled views, on AppKit
// (run_focus_skip.sh).  The toolkit's checks are focus_skip_body.xc's, the same on every backend; here
// AppKit's own Tab loop, which moves the keyboard between native fields and drawn views' focus proxies,
// is checked against the same form too.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "focus_skip_body.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_field_focus(i32 handle, i32 node);
i32 ux_ak_test_focus_node(i32 handle);
void ux_ak_test_key_tab(i32 handle, i32 shift);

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
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Compose", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)300), c);
    app.addWindow(w);
    FocusSkip* t = new FocusSkip();
    i32 fails = focusSkipRun(w, c, t);

    // AppKit's own loop over the same form, as it is now (everything shown but the hidden field, the
    // pane and the disabled field)
    Stdio.printf("AppKit's own Tab loop\n");
    i32 h = w.handle;
    ux_ak_test_field_focus(h, (i32)t.f1.index);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.f1.index, "the first field has AppKit's focus");
    ux_ak_test_key_tab(h, (i32)0);
    Stdio.printf("  (after Tab: node %d; the drawn view is %d)\n", ux_ak_test_focus_node(h), (i32)t.card.index);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.card.index && t.at(t.card), "Tab: past the hidden field, the hidden pane's field and drawn view and the disabled field, to the drawn view");
    ux_ak_test_key_tab(h, (i32)0);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.f2.index, "Tab: the last field");
    ux_ak_test_key_tab(h, (i32)1);
    ux_ak_test_key_tab(h, (i32)1);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.f1.index, "Shift-Tab twice: back to the first field");
    // the pane shown after its views were realized: its field and drawn view join AppKit's loop
    t.pane.setHidden(false);
    ux_ak_test_key_tab(h, (i32)0);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.fPane.index, "the pane shown: Tab reaches its field");
    ux_ak_test_key_tab(h, (i32)0);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.cardPane.index, "Tab: its drawn view");
    // hidden again with the keyboard in it: the drawn view's proxy leaves the loop with it
    t.pane.setHidden(true);
    fsCk(t.at(t.card) && ux_ak_test_focus_node(h) == (i32)t.card.index, "the pane hidden with the keyboard in it: the toolkit's and AppKit's focus go on to the drawn view");
    ux_ak_test_field_focus(h, (i32)t.f1.index);
    ux_ak_test_key_tab(h, (i32)0);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.card.index, "Tab from the first field passes over the hidden pane again");
    // disabled after it was realized: a drawn view leaves AppKit's loop too
    t.card.setEnabled(false);
    ux_ak_test_field_focus(h, (i32)t.f1.index);
    ux_ak_test_key_tab(h, (i32)0);
    fsCk(ux_ak_test_focus_node(h) == (i32)t.f2.index, "the drawn view disabled: Tab from the first field goes to the last");
    // a text view between two fields: the toolkit's checks, then AppKit's own keys in the native view
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Body", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)200), c2);
    app.addWindow(w2);
    FocusText* x = new FocusText();
    focusTextRun(w2, c2, x);
    Stdio.printf("AppKit's own keys in the native text view\n");
    i32 h2 = w2.handle;
    w2.makeFirstResponder((UXResponder*)x.tv);
    x.tv.setText(String.withCString((u8*)""));
    ux_ak_test_key_tab(h2, (i32)0); // insertTab:, as AppKit sends it from the Tab key
    fsCk(x.at((UXResponder*)x.tv) && x.tv.text().byteLength() == (u32)1 && x.tv.text().cString()[0] == (u8)9, "Tab: a tab typed in the text, the keyboard stays");
    ux_ak_test_key_tab(h2, (i32)1); // insertBacktab:
    fsCk(x.at((UXResponder*)x.fa) && ux_ak_test_focus_node(h2) == (i32)x.fa.index, "Shift-Tab: back to the field before, AppKit's focus too");
    x.tv.setAcceptsTab(false);
    w2.makeFirstResponder((UXResponder*)x.tv);
    ux_ak_test_key_tab(h2, (i32)0);
    fsCk(x.at((UXResponder*)x.fb) && ux_ak_test_focus_node(h2) == (i32)x.fb.index && x.tv.text().byteLength() == (u32)1,
         "setAcceptsTab(false), Tab: on to the field after, AppKit's focus too, nothing typed");
    fails = gFsFails;
    Stdio.printf(fails == (i32)0 ? "PASS: Tab passes over hidden and disabled views (AppKit)\n" : "FAIL: %d check(s)\n", fails);
    }
