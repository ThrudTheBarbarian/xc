// test_toolbar_customize.xc — UXToolbar customisation, headless: the allowed and default sets, the
// arrangement saved under an autosave name and restored by a new toolbar, More... listing exactly
// the allowed items not on the bar, Reset to Defaults, the drawn sheet's drops (in, along, out), and
// per-item enabling (setItemEnabled) kept through all of it.
#import <Stdio.xc>
#if ARCH_wasm32
#else
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every build style (#1526)
#endif
#import "UXToolbar.xc"
#import "UXKeyValueStore.xc"
#import "UXEvent.xc"

i32 gFails = 0;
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
UXToolbar* makeBar(UXKeyValueStore* kv)
    {
    UXToolbar* t = new UXToolbar();
    t.allowItem((u8*)"new", (u8*)"New", (u8*)"new", (i32)1, (i16)48);
    t.allowItem((u8*)"reply", (u8*)"Reply", (u8*)"reply", (i32)2, (i16)48);
    t.allowItem((u8*)"delete", (u8*)"Delete", (u8*)"delete", (i32)3, (i16)48);
    t.allowItem((u8*)"flag", (u8*)"Flag", (u8*)"flag", (i32)4, (i16)48);
    t.allowItem((u8*)"print", (u8*)"Print", (u8*)"", (i32)5, (i16)48);
    t.allowSearchField((u8*)"search", (u8*)"Search", (u8*)"Search", (i32)6, (i16)160);
    t.setAutosaveStore(kv);
    t.setAutosaveName((u8*)"test.main");
    t.setDefaultItems((u8*)"new,reply,delete,flex,search");
    return t;
    }
// The labels More... lists, joined
u8* moreLabels(UXToolbar* t)
    {
    Array<UXToolbarItem>* m = t.missingItems();
    u8* out = (u8*)"";
    for (u32 i = (u32)0; i < m.count(); i = i + (u32)1)
        {
        UXToolbarItem* it = (UXToolbarItem*)m.get(i);
        out = i == (u32)0 ? UXStr.dup(it.label) : UXStr.append(UXStr.append(out, (u8*)","), it.label);
        }
    return out;
    }

void main(void)
    {
    UXKeyValueStore* kv = UXKeyValueStore.forDomain((u8*)"uxkit-test-toolbar-customize");
    kv.removeKey((u8*)"UXToolbar.test.main");
    UXToolbar* t = makeBar(kv);
    ck(t.allowedCount() == (i32)6, "six items allowed");
    ck(is(t.defaultItems(), (u8*)"new,reply,delete,flex,search"), "the default set as given");
    ck(is(t.itemIdentifiers(), (u8*)"new,reply,delete,flex,search"), "a first launch shows the default set");
    ck(t.count() == (i32)5 && t.itemAt((i32)4).type == (i32)UXTB_SEARCH && t.itemAt((i32)0).tag == (i32)1, "the bar's items are the allowed ones, with their tags and kinds");
    ck(is(t.itemAt((i32)0).icon, (u8*)"new"), "an item keeps its icon");
    ck(is(moreLabels(t), (u8*)"Flag,Print"), "More... lists exactly the allowed items not on the bar");

    // the user's arrangement: saved, and a new toolbar (the next launch) restores it
    t.setItemIdentifiers((u8*)"flag,new,bogus,flag,space,print,sep,search");
    ck(is(t.itemIdentifiers(), (u8*)"flag,new,space,print,sep,search"), "unknown identifiers dropped, each item once, gaps kept");
    ck(is(kv.stringFor((u8*)"UXToolbar.test.main"), (u8*)"flag,new,space,print,sep,search"), "saved under the autosave name");
    ck(is(moreLabels(t), (u8*)"Reply,Delete"), "More... follows the arrangement");
    UXToolbar* t2 = makeBar(kv);
    ck(is(t2.itemIdentifiers(), (u8*)"flag,new,space,print,sep,search"), "restored on the next launch");

    // More...: the trailing item, and its menu
    t2.setShowsMoreItem(true);
    ck(t2.itemAt(t2.count() - (i32)1).tag == (i32)UXTB_MORE_TAG, "More... is the bar's last item");
    ck(is(t2.itemIdentifiers(), (u8*)"flag,new,space,print,sep,search"), "More... is not part of the arrangement");
    UXMenu* mm = t2.moreMenu();
    ck(mm.items.count() == (u32)4 && is(((UXMenuItem*)mm.items.get((u32)0)).title, (u8*)"Reply") && is(((UXMenuItem*)mm.items.get((u32)1)).title, (u8*)"Delete"),
       "More...'s menu: the missing items by name, then Customize Toolbar...");
    t2.morePicked(((UXMenuItem*)mm.items.get((u32)1)));
    ck(t2.clickedTag() == (i32)3, "choosing one from More... is a click on it (its tag)");

    // per-item enabling: greyed out by tag (or identifier), kept through rearranging, Reset, overflow
    t2.setItemIdentifiers((u8*)"new,reply,delete,flex,search");
    ck(t2.isItemEnabled((i32)2), "an item starts enabled");
    t2.setItemEnabled((i32)2, false);                 // Reply, on the bar
    ck(t2.setItemEnabledIdent((u8*)"flag", false), "an item greyed out by its identifier (Flag, not on the bar)");
    ck(!t2.setItemEnabledIdent((u8*)"bogus", false), "...an unknown identifier: false");
    ck(!t2.isItemEnabled((i32)2) && !t2.isItemEnabledIdent((u8*)"flag") && t2.isItemEnabled((i32)1), "greyed out: Reply and Flag, not New");
    i32 ri = (i32)-1;
    for (i32 i = (i32)0; i < t2.nativeItemCount(); i = i + (i32)1)
        {
        if (t2.nativeItemTag(i) == (i32)2)
            {
            ri = i;
            }
        }
    ck(ri >= (i32)0 && t2.nativeItemEnabled(ri) == (i32)0 && t2.nativeItemEnabled((i32)0) == (i32)1, "a native toolbar is told which items are greyed out");
    // a click on the greyed-out item does nothing; on an enabled one it is a click
    t2.layout((i16)600);
    i32 before = t2.clickedTag();
    UXToolbarItem* ri2 = t2.itemAt(ri);
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventMouseDown;
    e.x = (i16)(ri2.x + ri2.w / (i16)2);
    e.y = (i16)8;
    t2.mouseDown(e);
    ck(t2.clickedTag() == before, "a click on a greyed-out item fires nothing");
    UXToolbarItem* ni = t2.itemAt((i32)0);
    e.x = (i16)(ni.x + ni.w / (i16)2);
    t2.mouseDown(e);
    ck(t2.clickedTag() == (i32)1, "...on an enabled item it is a click (its tag)");
    t2.applyNativeItemClick((i32)2);
    ck(t2.clickedTag() == (i32)1 && t2.skipFire, "a native click reported on a greyed-out item is not an action");
    t2.skipFire = false;
    // More...: the missing items, a greyed-out one dimmed and unpickable
    UXMenu* mm2 = t2.moreMenu();
    UXMenuItem* flagItem = (UXMenuItem*)0;
    for (u32 i = (u32)0; i < mm2.items.count(); i = i + (u32)1)
        {
        UXMenuItem* mi = (UXMenuItem*)mm2.items.get(i);
        if (is(mi.title, (u8*)"Flag"))
            {
            flagItem = mi;
            }
        }
    ck(flagItem != (UXMenuItem*)0 && !flagItem.enabled, "More... shows a greyed-out item dimmed");
    if (flagItem != (UXMenuItem*)0)
        {
        t2.morePicked(flagItem);
        }
    ck(t2.clickedTag() == (i32)1, "...and choosing it anyway does nothing");
    // kept through rearranging, overflow and Reset, and undone by setItemEnabled(true)
    t2.setItemIdentifiers((u8*)"flag,reply,new,flex,search");
    t2.layout((i16)60);
    t2.layout((i16)600);
    ck(!t2.isItemEnabled((i32)2) && !t2.isItemEnabled((i32)4), "kept through a rearrangement and an overflow");
    t2.setItemEnabled((i32)4, true);
    ck(t2.isItemEnabled((i32)4) && !t2.isItemEnabled((i32)2), "setItemEnabled(true) undoes it for that item only");
    t2.setItemEnabled((i32)2, true);

    // Reset
    t2.resetToDefaults();
    ck(is(t2.itemIdentifiers(), (u8*)"new,reply,delete,flex,search"), "Reset to Defaults restores the default set");
    ck(is(kv.stringFor((u8*)"UXToolbar.test.main"), (u8*)"new,reply,delete,flex,search"), "and saves it");
    ck(is(moreLabels(t2), (u8*)"Flag,Print"), "More... lists the defaults' missing items again");

    // the drawn sheet's drops, without a window
    UXToolbarSheetView* v = new UXToolbarSheetView();
    v.setBar(t2);
    ck(v.palette.count() == (u32)9, "the sheet's grid: the six allowed items and the three gaps");
    v.drop((u8*)"flag", (i32)-1, (i32)1);
    ck(is(t2.itemIdentifiers(), (u8*)"new,flag,reply,delete,flex,search"), "a drop from the grid inserts the item where it lands");
    v.drop((u8*)"flag", (i32)1, (i32)4);
    ck(is(t2.itemIdentifiers(), (u8*)"new,reply,delete,flag,flex,search"), "a drag along the bar moves it");
    v.drop((u8*)"reply", (i32)-1, (i32)0);
    ck(is(t2.itemIdentifiers(), (u8*)"reply,new,delete,flag,flex,search"), "an item already on the bar dropped from the grid moves, once");
    v.drop((u8*)"delete", (i32)2, (i32)-1);
    ck(is(t2.itemIdentifiers(), (u8*)"reply,new,flag,flex,search"), "a drag off the bar removes it");
    v.drop((u8*)"space", (i32)-1, (i32)0);
    v.drop((u8*)"space", (i32)-1, (i32)0);
    ck(is(t2.itemIdentifiers(), (u8*)"space,space,reply,new,flag,flex,search"), "gaps may be on the bar more than once");
    v.drop((u8*)"print", (i32)-1, (i32)-1);
    ck(is(t2.itemIdentifiers(), (u8*)"space,space,reply,new,flag,flex,search"), "a drop from the grid off the bar changes nothing");
    ck(is(kv.stringFor((u8*)"UXToolbar.test.main"), (u8*)"space,space,reply,new,flag,flex,search"), "each drop is saved");
    ck(is(moreLabels(t2), (u8*)"Delete,Print"), "More... after the sheet: what it took off");

    kv.removeKey((u8*)"UXToolbar.test.main");
    Stdio.printf(gFails == (i32)0 ? "PASS: toolbar customisation\n" : "FAIL: %d check(s)\n", gFails);
    }
