// test_appkit_drawn_keyloop.xc — a view the toolkit draws that takes the keyboard is in AppKit's Tab loop
// (run_appkit_drawn_keyloop.sh): from a field, Tab reaches the drawn view (it becomes the window's
// first responder and takes the keys), Tab again the next field, Shift-Tab back; and the view made first
// responder from code (a click) moves AppKit's focus to it.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_field_focus(i32 handle, i32 node);
i32 ux_ak_test_focus_node(i32 handle);
void ux_ak_test_key_tab(i32 handle, i32 shift);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
// a list the app draws itself (a mail list, a trust web) that takes the keyboard
class CardList : UXView
    {
    i32 keys;
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    void keyDown(UXEvent* e)
        {
        keys = keys + (i32)1;
        }
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)240, (i32)240, (i32)245);
        }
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
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Mail", UXGeom.make((i16)40, (i16)40, (i16)360, (i16)240), c);
    app.addWindow(w);
    UXTextField* search = new UXTextField();
    c.addSubview(search, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)24));
    CardList* list = new CardList();
    c.addSubview(list, UXGeom.make((i16)10, (i16)50, (i16)300, (i16)120));
    UXTextField* reply = new UXTextField();
    c.addSubview(reply, UXGeom.make((i16)10, (i16)190, (i16)300, (i16)24));
    w.displayAll();
    i32 h = w.handle;
    ux_ak_test_field_focus(h, (i32)search.index);
    ck(ux_ak_test_focus_node(h) == (i32)search.index, "the search field has the focus");
    ux_ak_test_key_tab(h, (i32)0);
    Stdio.printf("  (after Tab: node %d; the list is %d)\n", ux_ak_test_focus_node(h), (i32)list.index);
    ck(ux_ak_test_focus_node(h) == (i32)list.index, "Tab: the drawn list has AppKit's focus");
    ck(w.firstResponder == (UXResponder*)list, "...and is the window's first responder");
    ux_ak_test_key_tab(h, (i32)0);
    ck(ux_ak_test_focus_node(h) == (i32)reply.index, "Tab again: the next field");
    ux_ak_test_key_tab(h, (i32)1);
    ck(ux_ak_test_focus_node(h) == (i32)list.index && w.firstResponder == (UXResponder*)list, "Shift-Tab: back to the list");
    // focused from code (a click on it): AppKit's focus follows
    ux_ak_test_field_focus(h, (i32)reply.index);
    w.makeFirstResponder((UXResponder*)search);
    w.makeFirstResponder((UXResponder*)list);
    ck(ux_ak_test_focus_node(h) == (i32)list.index, "made first responder from code: AppKit's focus moves to it");
    Stdio.printf(gFails == (i32)0 ? "PASS: drawn views in the Tab loop (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
