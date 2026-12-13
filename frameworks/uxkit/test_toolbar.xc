// test_toolbar.xc — UXToolbar layout: fixed items, flexible spaces, overflow, hit-test.
#import <Stdio.xc>
#import "UXToolbar.xc"
#import "UXFormatBar.xc"
#define UX_FMT_HEIGHT_CHECK UX_FMT_HEIGHT

i32 gFails;
void check(u8* what, i32 got, i32 want)
    {
    if (got == want)
        {
        Stdio.printf("  ok   %s = %d\n", what, (i16)got);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d (want %d)\n", what, (i16)got, (i16)want);
        gFails = gFails + (i32)1;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    // defaults: inset=8, spacing=6.

    // ---- flexible space pushes a trailing item to the right ----------------
    UXToolbar* tb = new UXToolbar();
    tb.addItem((u8*)"new", (u8*)"New", (i32)1, (i16)50);
    tb.addItem((u8*)"open", (u8*)"Open", (i32)2, (i16)50);
    tb.addFlexibleSpace();
    tb.addItem((u8*)"info", (u8*)"Info", (i32)3, (i16)50);
    check("count", tb.count(), (i32)4);

    tb.layout((i16)300);
    // fixedTotal = 50+50+50 = 150; gaps = 3*6 = 18; avail = 300-16 = 284; flex = 284-150-18 = 116
    check("new at inset", (i32)tb.itemAt((i32)0).x, (i32)8);
    check("open after new (8+50+6)", (i32)tb.itemAt((i32)1).x, (i32)64);
    // flex item at index2: x = 64+50+6 = 120, w = 116
    check("flex x", (i32)tb.itemAt((i32)2).x, (i32)120);
    check("flex absorbs leftover", (i32)tb.itemAt((i32)2).w, (i32)116);
    // info at index3: x = 120 + 116 + 6 = 242, i.e. pushed right
    check("info pushed right", (i32)tb.itemAt((i32)3).x, (i32)242);
    check("no overflow", tb.overflow(), (i32)0);

    // hit-test (spaces are not hittable)
    check("hit New", tb.itemAtLocalX((i16)20), (i32)0);
    check("hit Open", tb.itemAtLocalX((i16)70), (i32)1);
    check("hit in flex space -> nothing", tb.itemAtLocalX((i16)150), (i32)-1);
    check("hit Info", tb.itemAtLocalX((i16)250), (i32)3);

    // ---- overflow: too many fixed items, no flex ---------------------------
    UXToolbar* ov = new UXToolbar();
    for (i32 i = (i32)0; i < (i32)8; i = i + (i32)1)
        {
        ov.addItem((u8*)"x", (u8*)"Item", (i32)i, (i16)60);
        }
    // 8 items * 60 + 7*6 gaps = 480+42 = 522; in width 250 most overflow
    ov.layout((i16)250);
    check("some items overflowed", ov.overflow() > (i32)0 ? (i32)1 : (i32)0, (i32)1);
    // first item is visible and placed
    check("first item visible", ov.itemAt((i32)0).visible ? (i32)1 : (i32)0, (i32)1);
    // the very last item overflowed (not visible)
    check("last item overflowed", ov.itemAt((i32)7).visible ? (i32)1 : (i32)0, (i32)0);
    // how many fit: within width 250, inset 8 each side -> usable ~234; each item 60+6 -> 3 fit (3*66=198, 4th=264>242)
    i32 visN = (i32)0;
    for (i32 i = (i32)0; i < (i32)8; i = i + (i32)1)
        {
        if (ov.itemAt(i).visible)
            {
            visN = visN + (i32)1;
            }
        }
    check("3 items fit before overflow", visN, (i32)3);
    check("overflow count is 5", ov.overflow(), (i32)5);

    // ---- separators + spaces ----------------------------------------------
    UXToolbar* sp = new UXToolbar();
    sp.addItem((u8*)"a", (u8*)"A", (i32)1, (i16)40);
    sp.addSeparator();
    sp.addItem((u8*)"b", (u8*)"B", (i32)2, (i16)40);
    sp.layout((i16)200);
    check("separator laid out between", (i32)sp.itemAt((i32)1).w, (i32)2);
    check("separator is not hittable as an item", sp.itemAtLocalX((i16)(sp.itemAt((i32)1).x)), (i32)-1);

    // ---- icons: a UXIcon name per item, mapped to each platform's own picture -----
    UXToolbar* ic = new UXToolbar();
    ic.addItem((u8*)"new", (u8*)"New", (i32)1, (i16)44);
    ic.addItem((u8*)"plain", (u8*)"Plain", (i32)2, (i16)44);
    ic.setItemIcon((i32)1, (u8*)"new");
    check("an item takes an icon name", UXIcon.same(ic.nativeItemIcon((i32)0), (u8*)"new") ? (i32)1 : (i32)0, (i32)1);
    check("...and one given none has none", ic.nativeItemIcon((i32)1)[0] == (u8)0 ? (i32)1 : (i32)0, (i32)1);
    // a pane toolbar: setSelectedItem by tag, selectedItem back
    UXToolbar* panes = new UXToolbar();
    panes.addItem((u8*)"general", (u8*)"General", (i32)11, (i16)64);
    panes.addItem((u8*)"accounts", (u8*)"Accounts", (i32)12, (i16)64);
    panes.setSelectable(true);
    check("nothing selected at first", panes.selectedItem(), (i32)-1);
    panes.setSelectedItem((i32)12);
    check("setSelectedItem(12): Accounts is selected", panes.selectedItem(), (i32)12);
    check("...the second item", panes.selection(), (i32)1);
    panes.setSelectedItem((i32)99);
    check("an unknown tag leaves it", panes.selectedItem(), (i32)12);
    check("every UXIcon name is known", UXIcon.isKnown((u8*)"delete") && UXIcon.isKnown((u8*)"folder") ? (i32)1 : (i32)0, (i32)1);
    check("...and a stranger is not", UXIcon.isKnown((u8*)"teapot") ? (i32)1 : (i32)0, (i32)0);
    check("delete is the SF Symbol trash", UXIcon.same(UXIcon.sfSymbol((u8*)"delete"), (u8*)"trash") ? (i32)1 : (i32)0, (i32)1);
    // the mail set, and any SF Symbol by name on Apple platforms
    check("reply is the SF Symbol arrowshape.turn.up.left", UXIcon.same(UXIcon.sfSymbol((u8*)"reply"), (u8*)"arrowshape.turn.up.left") ? (i32)1 : (i32)0, (i32)1);
    check("getMail is envelope.arrow.triangle.branch", UXIcon.same(UXIcon.sfSymbol((u8*)"getMail"), (u8*)"envelope.arrow.triangle.branch") ? (i32)1 : (i32)0, (i32)1);
    check("every mail name is known", UXIcon.isKnown((u8*)"replyAll") && UXIcon.isKnown((u8*)"forwardMail") && UXIcon.isKnown((u8*)"archive") &&
                                      UXIcon.isKnown((u8*)"compose") && UXIcon.isKnown((u8*)"inbox") && UXIcon.isKnown((u8*)"unlock") ? (i32)1 : (i32)0, (i32)1);
    check("sf:<name> passes an SF Symbol through", UXIcon.same(UXIcon.sfSymbol((u8*)"sf:tray.full"), (u8*)"tray.full") ? (i32)1 : (i32)0, (i32)1);
    check("...and is no drawn icon", UXIcon.isKnown((u8*)"sf:tray.full") ? (i32)1 : (i32)0, (i32)0);
    check("new is the Windows STD_FILENEW bitmap", UXIcon.win32Std((u8*)"new"), (i32)6);
    check("play is Android's ic_media_play", UXIcon.same(UXIcon.androidDrawable((u8*)"play"), (u8*)"ic_media_play") ? (i32)1 : (i32)0, (i32)1);
    check("an unknown name has no SF Symbol", UXIcon.sfSymbol((u8*)"teapot")[0] == (u8)0 ? (i32)1 : (i32)0, (i32)1);
    // a contact, a saved search and "later"
    check("person, smartMailbox and snooze are known", UXIcon.isKnown((u8*)"person") && UXIcon.isKnown((u8*)"smartMailbox") && UXIcon.isKnown((u8*)"snooze") ? (i32)1 : (i32)0, (i32)1);
    check("person is person.crop.circle", UXIcon.same(UXIcon.sfSymbol((u8*)"person"), (u8*)"person.crop.circle") ? (i32)1 : (i32)0, (i32)1);
    check("smartMailbox is folder.badge.gearshape", UXIcon.same(UXIcon.sfSymbol((u8*)"smartMailbox"), (u8*)"folder.badge.gearshape") ? (i32)1 : (i32)0, (i32)1);
    check("snooze is clock", UXIcon.same(UXIcon.sfSymbol((u8*)"snooze"), (u8*)"clock") ? (i32)1 : (i32)0, (i32)1);
    check("...on GTK: avatar, saved search, alarm", UXIcon.same(UXIcon.freedesktopIcon((u8*)"person"), (u8*)"avatar-default-symbolic") &&
                                                  UXIcon.same(UXIcon.freedesktopIcon((u8*)"smartMailbox"), (u8*)"folder-saved-search-symbolic") &&
                                                  UXIcon.same(UXIcon.freedesktopIcon((u8*)"snooze"), (u8*)"alarm-symbolic") ? (i32)1 : (i32)0, (i32)1);
    check("...on Android snooze is ic_lock_idle_alarm", UXIcon.same(UXIcon.androidDrawable((u8*)"snooze"), (u8*)"ic_lock_idle_alarm") ? (i32)1 : (i32)0, (i32)1);
    check("...and none is a Windows standard bitmap (drawn there)", UXIcon.win32Std((u8*)"person") + UXIcon.win32Std((u8*)"snooze"), (i32)-2);
    // documents of other kinds: a table, a chart, a diagram, a 3D model
    check("table, chart, diagram and cube are known", UXIcon.isKnown((u8*)"table") && UXIcon.isKnown((u8*)"chart") && UXIcon.isKnown((u8*)"diagram") && UXIcon.isKnown((u8*)"cube") ? (i32)1 : (i32)0, (i32)1);
    check("table is tablecells, then square.grid.3x2", UXIcon.same(UXIcon.sfSymbol((u8*)"table"), (u8*)"tablecells|square.grid.3x2") ? (i32)1 : (i32)0, (i32)1);
    check("chart is chart.xyaxis.line first", UXIcon.same(UXIcon.sfSymbol((u8*)"chart"), (u8*)"chart.xyaxis.line|chart.bar|waveform.path.ecg") ? (i32)1 : (i32)0, (i32)1);
    check("diagram is point.3.connected.trianglepath.dotted first", UXIcon.sfSymbol((u8*)"diagram")[37] == (u8)124 ? (i32)1 : (i32)0, (i32)1);
    check("cube is cube", UXIcon.same(UXIcon.sfSymbol((u8*)"cube"), (u8*)"cube") ? (i32)1 : (i32)0, (i32)1);
    check("sf:a|b passes a list through", UXIcon.same(UXIcon.sfSymbol((u8*)"sf:a.b|c"), (u8*)"a.b|c") ? (i32)1 : (i32)0, (i32)1);
    check("...on GTK table is the spreadsheet", UXIcon.same(UXIcon.freedesktopIcon((u8*)"table"), (u8*)"x-office-spreadsheet-symbolic") ? (i32)1 : (i32)0, (i32)1);
    check("...and the four are drawn on Windows and Android", UXIcon.win32Std((u8*)"table") + UXIcon.win32Std((u8*)"chart") + UXIcon.win32Std((u8*)"diagram") + UXIcon.win32Std((u8*)"cube") +
                                                        (i32)UXIcon.androidDrawable((u8*)"cube")[0], (i32)-4);
    check("the names are the last four", UXIcon.indexOf((u8*)"cube"), (i32)UX_ICON_COUNT - (i32)1);

    // ---- the inline style: a bar inside a view, drawn as UXFormatBar is ----------------------
    UXToolbar* il = new UXToolbar();
    check("a toolbar is window chrome", (i32)il.kind(), (i32)UXKindToolbar);
    il.setInline(true);
    check("...an inline one is a view UXKit draws", (i32)il.kind(), (i32)UXKindView);
    il.addItem((u8*)"del", (u8*)"Delete", (i32)1, (i16)60);
    il.setItemIcon((i32)1, (u8*)"delete");
    il.addItem((u8*)"arc", (u8*)"Archive", (i32)2, (i16)60);
    il.setItemIcon((i32)2, (u8*)"archive");
    il.addSeparator();
    il.addItem((u8*)"more", (u8*)"More", (i32)3, (i16)60); // no icon: its label
    il.addFlexibleSpace();
    il.addItem((u8*)"inf", (u8*)"Info", (i32)4, (i16)60);
    il.setItemIcon((i32)4, (u8*)"info");
    check("an icon item is a format-bar button wide", (i32)il.itemWidth(il.itemAt((i32)0)), (i32)UX_BAR_BUTTON);
    check("...a separator a group gap", (i32)il.itemWidth(il.itemAt((i32)2)), (i32)UX_BAR_GAP);
    check("...a label item wider than an icon one", il.itemWidth(il.itemAt((i32)3)) > (i16)UX_BAR_BUTTON ? (i32)1 : (i32)0, (i32)1);
    il.layout((i16)300);
    check("the buttons start at the edge", (i32)il.itemAt((i32)0).x, (i32)0);
    check("...and touch, as the format bar's do", (i32)il.itemAt((i32)1).x, (i32)UX_BAR_BUTTON);
    check("the separator follows", (i32)il.itemAt((i32)2).x, (i32)UX_BAR_BUTTON * (i32)2);
    check("the flexible space pushes Info to the right edge", (i32)il.itemAt((i32)5).x + (i32)il.itemAt((i32)5).w, (i32)300);
    check("inlineWidth is the items end to end", il.inlineWidth(),
          (i32)UX_BAR_BUTTON * (i32)3 + (i32)UX_BAR_GAP + (i32)il.itemWidth(il.itemAt((i32)3)));
    check("the format bar is as high as an inline toolbar", (i32)UX_FMT_HEIGHT_CHECK, (i32)UX_BAR_HEIGHT);
    // a press acts on the release, over the same item
    UXEvent* ev = new UXEvent();
    ev.x = (i16)40; // Archive
    il.mouseDown(ev);
    check("a press does not act yet", il.clickedTag(), (i32)-1);
    check("...it darkens the item", il.pressedIndex, (i32)1);
    il.mouseUp(ev);
    check("the release over it acts", il.clickedTag(), (i32)2);
    check("...and the press is over", il.pressedIndex, (i32)-1);
    ev.x = (i16)10;
    il.mouseDown(ev);
    ev.x = (i16)40;
    il.mouseUp(ev);
    check("released over another item: nothing", il.clickedTag(), (i32)2);
    // the item under the pointer is lit, until the pointer leaves
    ev.x = (i16)10;
    il.mouseMoved(ev);
    check("hover lights Delete", il.hoveredIndex, (i32)0);
    ev.x = (i16)150; // the flexible space
    il.mouseMoved(ev);
    check("...nothing over a space", il.hoveredIndex, (i32)-1);
    ev.x = (i16)290;
    il.mouseMoved(ev);
    check("...Info", il.hoveredIndex, (i32)5);
    il.mouseExited(ev);
    check("leaving puts it out", il.hoveredIndex, (i32)-1);
    check("an inline bar hosts its own search field", il.searchIsNative() ? (i32)1 : (i32)0, (i32)0);

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXToolbar — flexible-space distribution, overflow, separators, hit-test, icons.\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
