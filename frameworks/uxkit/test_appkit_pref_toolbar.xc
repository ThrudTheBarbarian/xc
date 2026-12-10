// test_appkit_pref_toolbar.xc — a settings window's pane toolbar on macOS (run_appkit_pref_toolbar.sh):
// UXToolbar.setSelectable and setPreferenceStyle make the real NSToolbar's items selectable tabs in the
// preference style; setSelectedItem shows in it, and a click selects the item and fires the action.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"
i32 ux_ak_test_toolbar_selected(i32 handle, i32* pref);
i32 ux_ak_test_toolbar_click(i32 handle, i32 tag);
i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 fired;
    i32 lastTag;
    UXToolbar* tb;
    void picked(UXControl* c)
        {
        fired = fired + (i32)1;
        lastTag = tb.selectedItem();
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Settings", UXGeom.make((i16)80, (i16)80, (i16)560, (i16)320), content);
        app.addWindow(win);
        tb = new UXToolbar();
        content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)560, (i16)52));
        tb.addFlexibleSpace();
        tb.addItem((u8*)"general", (u8*)"General", (i32)1, (i16)64);
        tb.setItemIcon((i32)1, (u8*)"settings");
        tb.addItem((u8*)"accounts", (u8*)"Accounts", (i32)2, (i16)64);
        tb.setItemIcon((i32)2, (u8*)"sf:at");
        tb.addItem((u8*)"junk", (u8*)"Junk", (i32)3, (i16)64);
        tb.setItemIcon((i32)3, (u8*)"junk");
        tb.addFlexibleSpace();
        tb.setSelectable(true);
        tb.setPreferenceStyle(true);
        tb.setSelectedItem((i32)2);
        tb.setAction(&self.picked);
        win.displayAll();
        i32 h = win.handle;
        i32 pref = (i32)0;
        i32 sel = ux_ak_test_toolbar_selected(h, &pref);
        Stdio.printf("  (native: selected %d, preference style %d)\n", sel, pref);
        ck(pref == (i32)1, "the window's toolbar has the preference style");
        ck(sel == (i32)2 && tb.selectedItem() == (i32)2, "setSelectedItem before it was shown: the native toolbar shows Accounts selected");
        tb.setSelectedItem((i32)3);
        win.displayAll();
        ck(ux_ak_test_toolbar_selected(h, &pref) == (i32)3, "...and a later setSelectedItem follows");
        ck(fired == (i32)0, "  without firing the action");
        ux_ak_test_toolbar_click(h, (i32)1);
        ck(ux_ak_test_toolbar_selected(h, &pref) == (i32)1 && tb.selectedItem() == (i32)1, "a click on General selects it, natively and in the model");
        ck(fired == (i32)1 && lastTag == (i32)1, "  and fires the action with it selected");
        Stdio.printf(gFails == (i32)0 ? "PASS: a pane toolbar (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Starter* s = new Starter();
    app.setDelegate(s);
    app.run();
    }
