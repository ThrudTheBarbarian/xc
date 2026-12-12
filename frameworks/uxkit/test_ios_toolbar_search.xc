// test_ios_toolbar_search.xc — UXToolbar's search field on iOS: a UISearchBar as a bar item of the
// real UIToolbar, with the placeholder; no field hosted in the window; the app's text set without an
// edit report; the user's edits and the Search key reach the toolbar's callbacks with the tag.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"

extern i32 ux_ios_test_toolbar_search(i32 handle, i32 tag, u8* out, i32 cap);
extern void ux_ios_test_toolbar_search_type(i32 handle, i32 tag, u8* text, i32 submit);
extern void ux_ios_test_toolbar_search_insert(i32 handle, i32 tag, u8* text);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Watch : Object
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
    }
UXWindow* gWin;
UXToolbar* gTb;
Watch* gW;

void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void nativeChecks(void)
    {
    u8 out[256];
    i32 h = gWin.handle;
    UXToolbarItem* it = gTb.searchItem((i32)7);
    ck(it.field == (UXTextField*)0, "no field is hosted in the window: the toolbar's own");
    ck(ux_ios_test_toolbar_search(h, (i32)7, &out[0], (i32)256) != (i32)0, "the toolbar has a search bar");
    Stdio.printf("  (%s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"UISearchBar|Search mail|"), "  a UISearchBar in the toolbar, with the placeholder");
    gTb.setSearchText((i32)7, (u8*)"invoice");
    ux_ios_test_toolbar_search(h, (i32)7, &out[0], (i32)256);
    ck(UXIcon.same(&out[0], (u8*)"UISearchBar|Search mail|invoice"), "setSearchText shows in it");
    ck(gW.changes == (i32)0, "  and is not reported as an edit");
    ux_ios_test_toolbar_search_type(h, (i32)7, (u8*)"march", (i32)0);
    ck(gW.changes == (i32)1 && gW.lastTag == (i32)7, "the user's edit reaches setOnSearchChange with the tag");
    ck(UXIcon.same(gTb.searchText((i32)7), (u8*)"march"), "  and searchText has it");
    ux_ios_test_toolbar_search_type(h, (i32)7, (u8*)"", (i32)1);
    ck(gW.submits == (i32)1 && gW.lastTag == (i32)7, "the Search key reaches setOnSearchSubmit with the tag");
    // the keyboard put in the search bar from code: its text selected, typing replaces it
    ck(gTb.focusSearchField((i32)7) && gTb.searchFieldHasFocus((i32)7), "focusSearchField: the search bar has the keyboard");
    i32 ch0 = gW.changes;
    ux_ios_test_toolbar_search_insert(h, (i32)7, (u8*)"x"); // typed, through the text field's own input
    Stdio.printf("  (after typing: \"%s\")\n", gTb.searchText((i32)7));
    ck(gW.changes > ch0 && UXIcon.same(gTb.searchText((i32)7), (u8*)"x"), "  a key typed replaces its text and reaches setOnSearchChange");
    Stdio.printf(gFails == (i32)0 ? "PASS: toolbar search (iOS)\n" : "FAIL: %d check(s)\n", gFails);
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
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Mail", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    gTb = new UXToolbar();
    content.addSubview(gTb, UXGeom.make((i16)0, (i16)60, (i16)sw, (i16)44));
    gTb.addItem((u8*)"compose", (u8*)"New", (i32)1, (i16)60);
    gTb.addFlexibleSpace();
    gTb.addSearchField((u8*)"search", (u8*)"Search mail", (i32)7, (i16)220);
    gW = new Watch();
    gTb.setOnSearchChange(&gW.changed);
    gTb.setOnSearchSubmit(&gW.submitted);
    gWin.tree.finalise();
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&nativeChecks, (i32)800);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
