// test_win32_toolbar_search.xc — UXToolbar's search field on the native ToolbarWindow32: an EDIT over
// a separator that keeps its room, with the placeholder as its cue banner; no field hosted in the
// window; the app's text set quietly; the user's edits and Return reach the toolbar's callbacks.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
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
        win.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)500, (i16)200), content);
        app.addWindow(win);
        UXToolbar* tb = new UXToolbar();
        content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)500, (i16)36));
        tb.addItem((u8*)"compose", (u8*)"New", (i32)1, (i16)60);
        tb.addSpace();
        tb.addSearchField((u8*)"search", (u8*)"Search mail", (i32)7, (i16)200);
        tb.setOnSearchChange(&self.changed);
        tb.setOnSearchSubmit(&self.submitted);
        win.displayAll();
        pointer top = drv.windowNative(win.handle);
        pointer bar = FindWindowExA(top, (pointer)0, (pointer) "ToolbarWindow32", (pointer)0);
        pointer e = bar != (pointer)0 ? GetDlgItem(bar, (i32)$7000 + (i32)7) : (pointer)0;
        UXToolbarItem* it = tb.searchItem((i32)7);
        ck(it.field == (UXTextField*)0, "no field is hosted in the window: the toolbar's own");
        ck(e != (pointer)0, "the toolbar has an EDIT for the search item");
        u8 cls[32];
        GetClassNameA(e, (pointer)&cls[0], (i32)32);
        ck(UXIcon.same(&cls[0], (u8*)"Edit"), "  of the EDIT class");
        u16 cue[64];
        cue[0] = (u16)0;
        SendMessageW(e, (u32)$1502, (pointer)&cue[0], (pointer)64); // EM_GETCUEBANNER
        // Wine's EDIT keeps no cue banner (comctl32 6's EM_SETCUEBANNER); real Windows does
        bool wine = GetProcAddress(LoadLibraryA((u8*)"ntdll.dll"), (u8*)"wine_get_version") != (pointer)0;
        if (wine)
            {
            Stdio.printf("  (the cue banner is not checked under Wine)\n");
            }
        else
            {
            ck(cue[0] == (u16)83 && cue[7] == (u16)109, "  its cue banner is the placeholder");
            }
        RECT er;
        GetWindowRect(e, (pointer)&er);
        Stdio.printf("  (edit %d wide)\n", er.right - er.left);
        ck(er.right - er.left == (i32)200, "  as wide as the item");
        tb.setSearchText((i32)7, (u8*)"invoice");
        ck(UXIcon.same(tb.searchText((i32)7), (u8*)"invoice"), "setSearchText / searchText round-trip");
        ck(changes == (i32)0, "  and the app's text is not reported as an edit");
        u16 typed[16];
        u8* tt = (u8*)"march";
        for (i32 k = (i32)0; k < (i32)6; k = k + (i32)1)
            {
            typed[k] = (u16)tt[k];
            }
        SetWindowTextW(e, (pointer)&typed[0]); // as the user's edit arrives: an EN_CHANGE
        ck(changes == (i32)1 && lastTag == (i32)7, "an edit reaches setOnSearchChange with the tag");
        ck(UXIcon.same(tb.searchText((i32)7), (u8*)"march"), "  and searchText has it");
        SendMessageA(e, (u32)WM_KEYDOWN, (pointer)$0D, (pointer)0);
        ck(submits == (i32)1 && lastTag == (i32)7, "Return reaches setOnSearchSubmit with the tag");
        // the keyboard put in the search EDIT from code (Ctrl-F, "/"): its text selected, typing replaces it
        ck(tb.focusSearchField((i32)7) && GetFocus() == e && tb.searchFieldHasFocus((i32)7), "focusSearchField: the EDIT has the keyboard");
        i32 ch0 = changes;
        SendMessageW(e, (u32)$0102, (pointer)(i64)120, (pointer)0); // WM_CHAR x, as typing delivers it
        Stdio.printf("  (after typing: \"%s\")\n", tb.searchText((i32)7));
        ck(changes > ch0 && UXIcon.same(tb.searchText((i32)7), (u8*)"x"), "  a key typed replaces its text and reaches setOnSearchChange");
        Stdio.printf(gFails == (i32)0 ? "PASS: toolbar search (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    del.drv = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
