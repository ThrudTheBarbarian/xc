// test_appkit_pref_toolbar_drawn.xc — a pane toolbar where UXKit draws it (an offscreen capture, and the
// backends with no toolbar in the frame): the selected pane is drawn highlighted
// (run_appkit_pref_toolbar_drawn.sh).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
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
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Settings", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)120), content);
    app.addWindow(win);
    UXToolbar* tb = new UXToolbar();
    content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)52));
    tb.addItem((u8*)"general", (u8*)"General", (i32)1, (i16)70);
    tb.addItem((u8*)"accounts", (u8*)"Accounts", (i32)2, (i16)70);
    tb.addItem((u8*)"junk", (u8*)"Junk", (i32)3, (i16)70);
    tb.setSelectable(true);
    tb.setPreferenceStyle(true);
    tb.setSelectedItem((i32)2);
    win.displayAll();
    u32* px = (u32*)malloc((u32)(400 * 120 * 4));
    ux_ak_window_snapshot(win.handle, (i32)0, (i32)0, (i32)400, (i32)120, px);
    UXToolbarItem* a = tb.itemAt((i32)1);
    UXToolbarItem* g = tb.itemAt((i32)0);
    UXRect tf = tb.absoluteFrame();
    u32 inSel = px[((i32)tf.y + (i32)4) * (i32)400 + (i32)tf.x + (i32)a.x + (i32)3] & (u32)$FFFFFF;
    u32 inOther = px[((i32)tf.y + (i32)4) * (i32)400 + (i32)tf.x + (i32)g.x + (i32)3] & (u32)$FFFFFF;
    Stdio.printf("  (behind Accounts %06x, behind General %06x)\n", (i32)inSel, (i32)inOther);
    ck(inSel != inOther, "the selected pane is drawn highlighted, the others not");
    Stdio.printf(gFails == (i32)0 ? "PASS: a pane toolbar, drawn (AppKit capture)\n" : "FAIL: %d check(s)\n", gFails);
    }
