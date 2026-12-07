// test_toolbar_search.xc — UXToolbar's search field where the toolbar hosts it (AppKit headless, where
// the toolbar is drawn): the field is made and placed over its item, follows the layout, takes and
// gives its text, and its edits and Return reach setOnSearchChange / setOnSearchSubmit with the tag.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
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

class Watch : Object
    {
    i32 changes;
    i32 submits;
    i32 lastTag;
    void init(void)
        {
        changes = (i32)0;
        submits = (i32)0;
        lastTag = (i32)-1;
        }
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

void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mail", UXGeom.make((i16)40, (i16)40, (i16)400, (i16)200), content);
    UXToolbar* tb = new UXToolbar();
    content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)36));
    tb.addItem((u8*)"compose", (u8*)"New", (i32)1, (i16)60);
    tb.addFlexibleSpace();
    tb.addSearchField((u8*)"search", (u8*)"Search", (i32)7, (i16)180);
    Watch* w = new Watch();
    tb.setOnSearchChange(&w.changed);
    tb.setOnSearchSubmit(&w.submitted);
    win.displayAll();

    UXToolbarItem* it = tb.searchItem((i32)7);
    ck(it != (UXToolbarItem*)0 && it.type == (i32)UXTB_SEARCH, "the search item is there, by its tag");
    ck(it.field != (UXTextField*)0, "the toolbar hosts a text field for it");
    ck(it.field != (UXTextField*)0 && UXIcon.same(it.field.place, (u8*)"Search"), "  with the placeholder");
    UXRect f = it.field.frame();
    Stdio.printf("  (field at %d,%d %dx%d; item at %d width %d)\n", (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, (i32)it.x, (i32)it.w);
    ck(f.x == it.x && f.w == (i16)180 && (i32)f.x + (i32)f.w == (i32)400 - (i32)8, "  placed over its item, at the right (after the flexible space)");
    tb.setSearchText((i32)7, (u8*)"invoice");
    ck(UXIcon.same(tb.searchText((i32)7), (u8*)"invoice"), "setSearchText / searchText round-trip");
    it.field.setText((u8*)"invoice march");
    it.field.fieldDidChange();
    ck(w.changes == (i32)1 && w.lastTag == (i32)7, "an edit reaches setOnSearchChange with the tag");
    ck(UXIcon.same(tb.searchText((i32)7), (u8*)"invoice march"), "  and searchText has the new text");
    it.field.fieldDidSubmit();
    ck(w.submits == (i32)1 && w.lastTag == (i32)7, "Return reaches setOnSearchSubmit with the tag");
    // a toolbar too narrow for its fixed items (no flexible space to give): the field overflows, hidden
    UXToolbar* tb2 = new UXToolbar();
    content.addSubview(tb2, UXGeom.make((i16)0, (i16)40, (i16)200, (i16)36));
    tb2.addItem((u8*)"compose", (u8*)"New", (i32)1, (i16)60);
    tb2.addSearchField((u8*)"search", (u8*)"Search", (i32)8, (i16)180);
    tb2.placeSearchFields((i16)200);
    UXToolbarItem* it2 = tb2.searchItem((i32)8);
    ck(!it2.visible && it2.field.isHidden(), "too narrow: the field overflows and is hidden");
    ck(tb.itemAtLocalX((i16)300) == (i32)-1, "a click on the search item is not a button press");
    Stdio.printf(gFails == (i32)0 ? "PASS: toolbar search (hosted)\n" : "FAIL: %d check(s)\n", gFails);
    }
