// test_appkit_toolbar_customize.xc — UXToolbar customisation in the real NSToolbar (macOS,
// run_appkit_toolbar_customize.sh).  "save": the bar is built from the arrangement, runCustomization
// opens AppKit's own palette with the app's default set, a change the palette makes reaches the
// model and is saved, Reset rebuilds the bar.  "restore" (a second launch): the saved arrangement.
#import <Stdio.xc>
#if ARCH_wasm32
#else
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every build style (#1526)
#endif
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"
#import "UXKeyValueStore.xc"
i32 ux_ak_test_toolbar_palette(i32 handle, i32 op, i32 rm, i32 ins, i32 at, u8* buf, i32 cap);
i32 ux_ak_test_toolbar_item_tip(i32 handle, i32 tag, u8* buf, i32 cap);
i32 ux_ak_test_toolbar_item_enabled(i32 handle, i32 tag);
// the tooltip of the NSToolbar item with this tag, read back from the item
u8* itemTip(i32 h, i32 tag)
    {
    u8* b = new u8[(u32)256];
    b[0] = (u8)0;
    ux_ak_test_toolbar_item_tip(h, tag, b, (i32)256);
    return b;
    }
i32 gFails = 0;
bool gRestore = false;
u8 gBuf[512];
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool is(u8* a, u8* b)
    {
    return UXStr.same(a, b);
    }
u8* native(i32 h, i32 op)
    {
    ux_ak_test_toolbar_palette(h, op, (i32)-1, (i32)-1, (i32)0, &gBuf[0], (i32)512);
    return &gBuf[0];
    }
class Starter : Object<UXApplicationDelegate>
    {
    UXToolbar* tb;
    i32 applicationDidStart(UXApplication* app)
        {
        UXKeyValueStore* kv = UXKeyValueStore.forDomain((u8*)"uxkit-test-toolbar-customize");
        if (!gRestore)
            {
            kv.removeKey((u8*)"UXToolbar.test.main");
            }
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Mail", UXGeom.make((i16)80, (i16)80, (i16)720, (i16)360), content);
        app.addWindow(win);
        tb = new UXToolbar();
        content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)720, (i16)52));
        tb.allowItem((u8*)"new", (u8*)"New", (u8*)"compose", (i32)1, (i16)48);
        tb.allowItem((u8*)"reply", (u8*)"Reply", (u8*)"reply", (i32)2, (i16)48);
        tb.allowItem((u8*)"delete", (u8*)"Delete", (u8*)"delete", (i32)3, (i16)48);
        tb.allowItem((u8*)"flag", (u8*)"Flag", (u8*)"flag", (i32)4, (i16)48);
        tb.allowItem((u8*)"print", (u8*)"Print", (u8*)"print", (i32)5, (i16)48);
        tb.allowSearchField((u8*)"search", (u8*)"Search", (u8*)"Search", (i32)6, (i16)160);
        tb.setAutosaveStore(kv);
        tb.setAutosaveName((u8*)"test.main");
        tb.setDefaultItems((u8*)"new,reply,delete,flex,search");
        tb.setShowsMoreItem(true);
        tb.setItemToolTip((u8*)"reply", (u8*)"Reply to the sender");
        win.displayAll();
        i32 h = win.handle;
        if (gRestore)
            {
            Stdio.printf("  (native bar: %s)\n", native(h, (i32)2));
            ck(is(tb.itemIdentifiers(), (u8*)"print,new,flex,search"), "a second launch restores the saved arrangement");
            ck(is(native(h, (i32)2), (u8*)"t5,t1,flex,s6,t-2"), "  and the NSToolbar shows it (with More...)");
            kv.removeKey((u8*)"UXToolbar.test.main");
            Stdio.printf(gFails == (i32)0 ? "PASS: toolbar customisation restored (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
            app.stop();
            return (i32)0;
            }
        Stdio.printf("  (native bar: %s)\n", native(h, (i32)2));
        ck(is(native(h, (i32)2), (u8*)"t1,t2,t3,flex,s6,t-2"), "the NSToolbar shows the default set and More...");
        Stdio.printf("  (tips: new '%s', reply '%s', more '%s')\n", itemTip(h, (i32)1), itemTip(h, (i32)2), itemTip(h, (i32)-2));
        ck(is(itemTip(h, (i32)2), (u8*)"Reply to the sender"), "an item's own tooltip is on its NSToolbarItem");
        ck(is(itemTip(h, (i32)1), (u8*)"New"), "  one with a picture and no tooltip says its label");
        ck(is(itemTip(h, (i32)-2), (u8*)"More items, and Customize Toolbar…"), "  More... says what it does");
        ck(tb.runCustomization() == (UXToolbarSheet*)0, "runCustomization opens AppKit's own palette, not the drawn sheet");
        ck(ux_ak_test_toolbar_palette(h, (i32)0, (i32)-1, (i32)-1, (i32)0, &gBuf[0], (i32)512) == (i32)1, "  the palette is up");
        Stdio.printf("  (palette default set: %s)\n", native(h, (i32)1));
        ck(is(native(h, (i32)1), (u8*)"t1,t2,t3,flex,s6"), "  its default set is the app's");
        // what the palette does when Reply is dragged off and Flag dragged on at the front
        ux_ak_test_toolbar_palette(h, (i32)3, (i32)1, (i32)4, (i32)0, &gBuf[0], (i32)512);
        ux_ak_test_toolbar_palette(h, (i32)5, (i32)-1, (i32)-1, (i32)0, &gBuf[0], (i32)512);
        Stdio.printf("  (after the palette: model %s, native %s)\n", tb.itemIdentifiers(), native(h, (i32)2));
        ck(is(tb.itemIdentifiers(), (u8*)"flag,new,delete,flex,search"), "the palette's change reaches the model");
        ck(is(kv.stringFor((u8*)"UXToolbar.test.main"), (u8*)"flag,new,delete,flex,search"), "  and is saved under the autosave name");
        ck(is(native(h, (i32)2), (u8*)"t4,t1,t3,flex,s6,t-2"), "  the NSToolbar keeps it (not rebuilt)");
        Array<UXToolbarItem>* miss = tb.missingItems();
        ck(miss.count() == (u32)2 && is(((UXToolbarItem*)miss.get((u32)0)).label, (u8*)"Reply") && is(((UXToolbarItem*)miss.get((u32)1)).label, (u8*)"Print"),
           "More... lists Reply and Print, the items off the bar");
        ck(ux_ak_test_toolbar_palette(h, (i32)4, (i32)-1, (i32)-1, (i32)0, &gBuf[0], (i32)512) == (i32)1, "the palette closes");
        tb.resetToDefaults();
        win.displayAll();
        Stdio.printf("  (after Reset: native %s)\n", native(h, (i32)2));
        ck(is(native(h, (i32)2), (u8*)"t1,t2,t3,flex,s6,t-2"), "Reset to Defaults: the NSToolbar is rebuilt with the default set");
        tb.setItemIdentifiers((u8*)"print,new,flex,search");
        win.displayAll();
        Stdio.printf("  (after setItemIdentifiers: native %s)\n", native(h, (i32)2));
        ck(is(native(h, (i32)2), (u8*)"t5,t1,flex,s6,t-2"), "an arrangement the app sets is rebuilt into the NSToolbar");
        // per-item enabling (setItemEnabled): NSToolbarItem.enabled, live and through a rebuild
        ck(ux_ak_test_toolbar_item_enabled(h, (i32)1) == (i32)1, "New starts enabled");
        tb.setItemEnabled((i32)1, false);
        ck(ux_ak_test_toolbar_item_enabled(h, (i32)1) == (i32)0, "setItemEnabled(false): the NSToolbarItem is disabled at once");
        ck(ux_ak_test_toolbar_item_enabled(h, (i32)5) == (i32)1, "...the other items stay enabled");
        tb.setItemEnabled((i32)1, true);
        ck(ux_ak_test_toolbar_item_enabled(h, (i32)1) == (i32)1, "setItemEnabled(true): enabled again");
        tb.setItemEnabled((i32)5, false);
        tb.setItemIdentifiers((u8*)"new,print,flex,search");
        win.displayAll();
        ck(is(native(h, (i32)2), (u8*)"t1,t5,flex,s6,t-2") && ux_ak_test_toolbar_item_enabled(h, (i32)5) == (i32)0,
           "a greyed-out item stays disabled when the NSToolbar is rebuilt");
        tb.setItemEnabled((i32)5, true);
        tb.setItemIdentifiers((u8*)"print,new,flex,search"); // what the second launch expects to restore
        win.displayAll();
        Stdio.printf(gFails == (i32)0 ? "PASS: toolbar customisation (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }
void main(i32 argc, u8** argv)
    {
    gRestore = argc > 1 && UXStr.same(argv[1], (u8*)"restore");
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Starter* s = new Starter();
    app.setDelegate(s);
    app.run();
    }
