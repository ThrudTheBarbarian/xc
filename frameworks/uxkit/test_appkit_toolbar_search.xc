// test_appkit_toolbar_search.xc — UXToolbar's search field on macOS: an NSSearchToolbarItem in the real
// NSToolbar (no field hosted in the window), with the placeholder; the app's text reaches it, and the
// user's edits and Return reach setOnSearchChange / setOnSearchSubmit with the tag.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"

i32 ux_ak_test_toolbar_search(i32 handle, i32 tag, u8* out, i32 cap);
void ux_ak_test_toolbar_search_type(i32 handle, i32 tag, u8* text, i32 submit);
void ux_ak_test_responder_key(i32 handle, i32 keyCode, i32 ch, i32 mods);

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
    i32 changes;
    i32 submits;
    i32 lastTag;
    void changed(UXToolbar* t, i32 tag)
        {
        changes = changes + (i32)1;
        lastTag = tag;
        }
    void submitted(UXToolbar* t, i32 tag)
        {
        submits = submits + (i32)1;
        lastTag = tag;
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)600, (i16)300), content);
        app.addWindow(win);
        UXToolbar* tb = new UXToolbar();
        content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)600, (i16)36));
        tb.addItem((u8*)"compose", (u8*)"New", (i32)1, (i16)60);
        tb.addFlexibleSpace();
        tb.addSearchField((u8*)"search", (u8*)"Search", (i32)7, (i16)200);
        tb.setOnSearchChange(&self.changed);
        tb.setOnSearchSubmit(&self.submitted);
        win.displayAll();
        u8 out[256];
        i32 h = win.handle;
        UXToolbarItem* it = tb.searchItem((i32)7);
        ck(it != (UXToolbarItem*)0 && it.field == (UXTextField*)0, "no field is hosted in the window: the toolbar's own");
        ck(ux_ak_test_toolbar_search(h, (i32)7, &out[0], (i32)256) != (i32)0, "the native toolbar has the search field");
        Stdio.printf("  (%s)\n", &out[0]);
        ck(UXIcon.same(&out[0], (u8*)"NSSearchToolbarItem|Search|"), "  an NSSearchToolbarItem, with the placeholder");
        tb.setSearchText((i32)7, (u8*)"invoice");
        ux_ak_test_toolbar_search(h, (i32)7, &out[0], (i32)256);
        ck(UXIcon.same(&out[0], (u8*)"NSSearchToolbarItem|Search|invoice"), "setSearchText shows in it");
        ck(changes == (i32)0, "  and is not reported as an edit");
        ux_ak_test_toolbar_search_type(h, (i32)7, (u8*)"invoice march", (i32)0);
        ck(changes == (i32)1 && lastTag == (i32)7, "the user's edit reaches setOnSearchChange with the tag");
        ck(UXIcon.same(tb.searchText((i32)7), (u8*)"invoice march"), "  and searchText has it");
        ux_ak_test_toolbar_search_type(h, (i32)7, (u8*)"", (i32)1);
        ck(submits == (i32)1 && lastTag == (i32)7, "Return reaches setOnSearchSubmit with the tag");
        // the keyboard put in the search item from code (Command-F, "/"): its text selected, typing replaces it
        ck(tb.focusSearchField((i32)7) && tb.searchFieldHasFocus((i32)7), "focusSearchField: the search item's field has the keyboard");
        i32 ch0 = changes;
        ux_ak_test_responder_key(h, (i32)7, (i32)120, (i32)0); // x, typed
        Stdio.printf("  (after typing: \"%s\")\n", tb.searchText((i32)7));
        ck(changes > ch0 && UXIcon.same(tb.searchText((i32)7), (u8*)"x"), "  a key typed replaces its text and reaches setOnSearchChange");
        Stdio.printf(gFails == (i32)0 ? "PASS: toolbar search (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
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
