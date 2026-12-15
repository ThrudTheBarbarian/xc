// test_appkit_sourcelist.xc — UXOutlineView's source-list look on a native NSOutlineView: the
// platform's sidebar style, the group heading as a group row that cannot be selected, and view-based
// rows with the SF Symbol and the badge.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXOutlineView.xc"
#import "UXEvent.xc"

i32 ux_ak_test_sourcelist_row(i32 handle, i32 node, i32 row, u8* out, i32 cap);
i32 ux_ak_test_sourcelist_label(i32 handle, i32 node, i32 row, u8* out, i32 cap);
i32 ux_ak_test_table_col_width(i32 handle, i32 node, i32 col);
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_table_selected(i32 handle, i32 node);
void ux_ak_run_for(i32 ms);
void ux_ak_test_set_appearance(i32 mode);
i32 ux_ak_test_table_alternating(i32 handle, i32 node);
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
bool near(i32 c, i32 r, i32 g, i32 b)
    {
    i32 dr = ((c >> 16) & 255) - r;
    i32 dg = ((c >> 8) & 255) - g;
    i32 db = (c & 255) - b;
    return dr <= 6 && dr >= -6 && dg <= 6 && dg >= -6 && db <= 6 && db >= -6;
    }

class Box : Object
    {
    u8* name;
    u8* badge;
    u8* icon;
    bool group;
    Array* kids;
    void init(void)
        {
        name = (u8*)"";
        badge = (u8*)0;
        icon = (u8*)0;
        group = false;
        kids = new Array();
        }
    }
Box* box(u8* name, u8* badge, u8* icon, bool group)
    {
    Box* b = new Box();
    b.name = name;
    b.badge = badge;
    b.icon = icon;
    b.group = group;
    return b;
    }
class Sidebar : Object<UXOutlineDataSource>
    {
    Box* root;
    void init(void)
        {
        root = new Box();
        }
    i32 numberOfChildren(UXOutlineView* o, Object* item)
        {
        Box* n = item == (Object*)0 ? root : (Box* ?)item;
        return (i32)n.kids.count();
        }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        Box* n = item == (Object*)0 ? root : (Box* ?)item;
        return n.kids.get((u16)i);
        }
    bool isExpandable(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).kids.count() > (u16)0;
        }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col)
        {
        return ((Box* ?)item).name;
        }
    u8* badgeForItem(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).badge;
        }
    bool isGroupItem(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).group;
        }
    u8* iconForItem(UXOutlineView* o, Object* item)
        {
        return ((Box* ?)item).icon;
        }
    }

// A row label's "field cell need col font" widths (ux_ak_test_sourcelist_label), parsed.
i32 lab[5];
void readLabel(i32 h, i32 n, i32 row)
    {
    u8 out[128];
    for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
        {
        lab[k] = (i32)-1;
        }
    if (ux_ak_test_sourcelist_label(h, n, row, &out[0], (i32)128) == (i32)0)
        {
        return;
        }
    i32 k = (i32)0;
    i32 v = (i32)0;
    bool any = false;
    for (i32 i = (i32)0; out[i] != (u8)0 && k < (i32)5; i = i + (i32)1)
        {
        if (out[i] >= (u8)48 && out[i] <= (u8)57)
            {
            v = v * (i32)10 + (i32)(out[i] - (u8)48);
            any = true;
            }
        else if (any)
            {
            lab[k] = v;
            k = k + (i32)1;
            v = (i32)0;
            any = false;
            }
        }
    if (any && k < (i32)5)
        {
        lab[k] = v;
        }
    }

// Rock 53: a heading's title is as wide as its row, in the sidebar's heading style on every heading,
// and follows the sidebar's width; it was cut at its words' width as measured in another font.
void headingWidths(UXAppKitDriver* d)
    {
    Stdio.printf("-- headings as wide as the sidebar\n");
    Sidebar* sb = new Sidebar();
    Box* mail = box((u8*)"Mailboxes", (u8*)0, (u8*)0, true);
    mail.kids.add(box((u8*)"Inbox", (u8*)"3", (u8*)"folder", false));
    sb.root.kids.add(mail);
    Box* acct = box((u8*)"someone.with.a.rather.long.name@example.com", (u8*)0, (u8*)0, true);
    acct.kids.add(box((u8*)"Archive", (u8*)0, (u8*)"folder", false));
    sb.root.kids.add(acct);
    UXOutlineView* ov = new UXOutlineView();
    UXView* root = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Headings", UXGeom.make((i16)60, (i16)60, (i16)300, (i16)240), root);
    root.addSubview(ov, UXGeom.make((i16)0, (i16)0, (i16)180, (i16)240)); // a 180-point sidebar
    ov.addColumn((u8*)"", (i16)180);
    ov.setSourceList(true);
    ov.setOutlineSource(sb);
    ov.reloadData();
    ov.setExpanded(mail, true);
    ov.setExpanded(acct, true);
    ov.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 n = (i32)ov.index;
    readLabel(h, n, (i32)0);
    i32 f0 = lab[0];
    i32 c0 = lab[1];
    i32 need0 = lab[2];
    i32 font0 = lab[4];
    Stdio.printf("  (Mailboxes: field %d, cell %d, needs %d, font %d)\n", f0, c0, need0, font0);
    ck(f0 >= c0 - (i32)6 && f0 > (i32)0, "a heading's title spans its row, not its words' measured width");
    ck(need0 <= f0, "...so \"Mailboxes\" fits whole in a 180-point sidebar");
    readLabel(h, n, (i32)2);
    i32 f2 = lab[0];
    i32 c2 = lab[1];
    i32 need2 = lab[2];
    i32 font2 = lab[4];
    Stdio.printf("  (long address: field %d, cell %d, needs %d, font %d)\n", f2, c2, need2, font2);
    ck(font2 == font0 && font0 > (i32)0, "every heading in the same heading style (the second one drew in the item font)");
    ck(f2 >= c2 - (i32)6 && need2 > f2, "a heading too long for the row is cut where the row ends");
    readLabel(h, n, (i32)1);
    ck(lab[4] > font0, "an item row keeps its own, larger font");
    // narrower and wider: the title follows
    ov.setFrame(UXGeom.make((i16)0, (i16)0, (i16)120, (i16)240));
    win.displayAll();
    i32 colAt120 = ux_ak_test_table_col_width(h, n, (i32)0);
    Stdio.printf("  (the column at a 120-point sidebar: %d)\n", colAt120);
    // the column fills what the scroll view shows: its width less a scroll bar and the rows' inset
    ck(colAt120 >= (i32)80 && colAt120 <= (i32)120, "a narrower sidebar: its column narrows with it (it kept its first width)");
    readLabel(h, n, (i32)2);
    i32 fn = lab[0];
    i32 cn = lab[1];
    readLabel(h, n, (i32)1);
    i32 itemNarrow = lab[1];
    i32 colNarrow = lab[3];
    Stdio.printf("  (narrow: an item row's cell %d, the column %d)\n", itemNarrow, colNarrow);
    ov.setFrame(UXGeom.make((i16)0, (i16)0, (i16)260, (i16)240));
    win.displayAll();
    i32 colAt260 = ux_ak_test_table_col_width(h, n, (i32)0);
    Stdio.printf("  (the column at a 260-point sidebar: %d)\n", colAt260);
    ck(colAt260 >= (i32)220 && colAt260 <= (i32)260 && colAt260 - colAt120 == (i32)140, "a wider sidebar: its column widens with it, by as much as the sidebar");
    readLabel(h, n, (i32)2);
    i32 fw = lab[0];
    i32 cw = lab[1];
    Stdio.printf("  (narrow: field %d of %d; wide: field %d of %d)\n", fn, cn, fw, cw);
    ck(fn >= cn - (i32)6, "a narrower sidebar: the heading's title still spans its row");
    ck(fw > f2 && fw >= cw - (i32)6, "a wider sidebar: the heading's title widens with it");
    win.close();
    }

class ColSrc : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t) { return (i32)5; }
    u8* valueForCell(UXTableView* t, i32 row, i32 col) { return col == (i32)0 ? (u8*)"Subject of a message" : (u8*)"Sender"; }
    }
// A table of several columns follows its view's width both ways, its columns sharing the change.
void columnsFollow(UXAppKitDriver* d)
    {
    Stdio.printf("-- a table's columns follow its width\n");
    UXTableView* tv = new UXTableView();
    UXView* root = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Columns", UXGeom.make((i16)60, (i16)60, (i16)460, (i16)200), root);
    root.addSubview(tv, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)200));
    tv.addColumn((u8*)"Subject", (i16)260);
    tv.addColumn((u8*)"From", (i16)120);
    tv.setDataSource(new ColSrc());
    tv.reloadData();
    win.displayAll();
    i32 h = win.handle;
    i32 n = (i32)tv.index;
    i32 a0 = ux_ak_test_table_col_width(h, n, (i32)0);
    i32 b0 = ux_ak_test_table_col_width(h, n, (i32)1);
    tv.setFrame(UXGeom.make((i16)0, (i16)0, (i16)240, (i16)200));
    win.displayAll();
    i32 a1 = ux_ak_test_table_col_width(h, n, (i32)0);
    i32 b1 = ux_ak_test_table_col_width(h, n, (i32)1);
    tv.setFrame(UXGeom.make((i16)0, (i16)0, (i16)440, (i16)200));
    win.displayAll();
    i32 a2 = ux_ak_test_table_col_width(h, n, (i32)0);
    i32 b2 = ux_ak_test_table_col_width(h, n, (i32)1);
    Stdio.printf("  (columns at 400: %d + %d; at 240: %d + %d; at 440: %d + %d)\n", a0, b0, a1, b1, a2, b2);
    ck(a1 + b1 <= (i32)240 && a1 < a0, "a narrower table: its columns narrow to fit (they kept their widths)");
    ck(a2 + b2 > (i32)400 && a2 + b2 <= (i32)440, "a wider table: its columns widen to fill it");
    win.close();
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    Sidebar* sb = new Sidebar();
    Box* mail = box((u8*)"Mailboxes", (u8*)0, (u8*)0, true);
    mail.kids.add(box((u8*)"Inbox", (u8*)"12", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Sent", (u8*)"", (u8*)"folder", false));
    mail.kids.add(box((u8*)"Drafts", (u8*)0, (u8*)0, false));
    sb.root.kids.add(mail);

    UXOutlineView* ov = new UXOutlineView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Sidebar", UXGeom.make((i16)40, (i16)40, (i16)220, (i16)200), ov);
    ov.addColumn((u8*)"", (i16)220);
    ov.setOutlineSource(sb);
    ov.setSourceList(true);
    ov.reloadData();
    ov.setExpanded(mail, true);
    ov.reloadData();
    win.displayAll();
    u8 out[256];
    i32 h = win.handle;
    i32 n = (i32)ov.index;
    ck(ux_ak_test_sourcelist_row(h, n, (i32)0, &out[0], (i32)256) != (i32)0, "a native NSOutlineView was made");
    Stdio.printf("  (row 0: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"sourcelist 1 0 Mailboxes||0"), "the heading: a group row in the sidebar style, not selectable");
    ux_ak_test_sourcelist_row(h, n, (i32)1, &out[0], (i32)256);
    Stdio.printf("  (row 1: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"sourcelist 0 1 Inbox|12|1"), "Inbox: selectable, its symbol, its badge 12");
    ux_ak_test_sourcelist_row(h, n, (i32)3, &out[0], (i32)256);
    Stdio.printf("  (row 3: %s)\n", &out[0]);
    ck(UXIcon.same(&out[0], (u8*)"sourcelist 0 1 Drafts||0"), "Drafts: no symbol, no badge");
    // a sidebar never stripes, whatever alternatingRows says (it is on by default)
    ck(ux_ak_test_table_alternating(h, n) == (i32)0, "a source list draws no stripes");
    // dark: the rows' labels are light (a capture drew the sidebar's vibrant text as a dim blend)
    ux_ak_test_set_appearance((i32)2);
    win.displayAll();
    u32* px = (u32*)malloc((u32)(220 * 200 * 4));
    ux_ak_window_snapshot(h, (i32)0, (i32)0, (i32)220, (i32)200, px);
    i32 brightest = (i32)0;
    for (i32 y = (i32)26; y < (i32)46; y = y + (i32)1)
        {
        for (i32 x = (i32)40; x < (i32)110; x = x + (i32)1)
            {
            i32 v = (i32)((px[y * (i32)220 + x] >> (u32)8) & (u32)255);
            brightest = v > brightest ? v : brightest;
            }
        }
    Stdio.printf("  (dark: the Inbox label's brightest ink %d)\n", brightest);
    ck(brightest > (i32)200, "dark: an unselected row's label is near-white, not a dim grey");
    ux_ak_test_set_appearance((i32)0);
    // a row selected by the app (selectRow after reloadData), not clicked: the native outline shows it,
    // as the sidebar's highlight behind the row
    u32* sp = (u32*)malloc((u32)(220 * 200 * 4));
    ux_ak_window_snapshot(h, (i32)0, (i32)0, (i32)220, (i32)200, sp);
    u32 before = sp[36 * (i32)220 + (i32)150] & (u32)$FFFFFF; // Inbox's row, right of its label
    ov.selectRow((i32)1);
    win.displayAll();
    ux_ak_run_for((i32)50);
    Stdio.printf("  (native selected row: %d)\n", ux_ak_test_table_selected(h, n));
    ck(ov.selectedRow == (i32)1 && ux_ak_test_table_selected(h, n) == (i32)1, "selectRow from code reaches the native outline");
    ux_ak_window_snapshot(h, (i32)0, (i32)0, (i32)220, (i32)200, sp);
    u32 after = sp[36 * (i32)220 + (i32)150] & (u32)$FFFFFF;
    Stdio.printf("  (Inbox's row behind: %06x before, %06x selected)\n", (i32)before, (i32)after);
    ck(after != before, "...and its highlight is drawn behind the row");
    // two accounts, each a heading with its mailboxes, and a mailbox of the second chosen from code before
    // the window is first shown (e3mail's sidebar)
    Sidebar* sb2 = new Sidebar();
    Box* home = box((u8*)"Home", (u8*)0, (u8*)0, true);
    home.kids.add(box((u8*)"Inbox", (u8*)"3", (u8*)"tray", false));
    home.kids.add(box((u8*)"Sent", (u8*)0, (u8*)"paperplane", false));
    home.kids.add(box((u8*)"Trash", (u8*)0, (u8*)"trash", false));
    Box* work = box((u8*)"Work", (u8*)0, (u8*)0, true);
    work.kids.add(box((u8*)"Inbox", (u8*)"7", (u8*)"tray", false));
    work.kids.add(box((u8*)"Sent", (u8*)0, (u8*)"paperplane", false));
    sb2.root.kids.add(home);
    sb2.root.kids.add(work);
    UXOutlineView* ov2 = new UXOutlineView();
    UXWindow* win2 = new UXWindow();
    win2.open((u8*)"Two accounts", UXGeom.make((i16)300, (i16)40, (i16)220, (i16)260), ov2);
    ov2.addColumn((u8*)"", (i16)220);
    ov2.setOutlineSource(sb2);
    ov2.setSourceList(true);
    ov2.reloadData();
    ov2.setExpanded(home, true);
    ov2.setExpanded(work, true);
    ov2.reloadData();
    ov2.selectRow((i32)5); // Work's Inbox: Home, Inbox, Sent, Trash, Work, [Inbox]
    win2.displayAll();
    ux_ak_run_for((i32)50);
    i32 h2 = win2.handle;
    Stdio.printf("  (two accounts: the model's row %d, the native outline's %d)\n", ov2.selectedRow, ux_ak_test_table_selected(h2, (i32)ov2.index));
    ck(ux_ak_test_table_selected(h2, (i32)ov2.index) == (i32)5, "two accounts, chosen before the first display: the native outline shows it");
    u32* sp2 = (u32*)malloc((u32)(220 * 260 * 4));
    ux_ak_window_snapshot(h2, (i32)0, (i32)0, (i32)220, (i32)260, sp2);
    i32 ry = (i32)0;
    i32 rx = (i32)150;
    u32 bgc = sp2[250 * (i32)220 + rx] & (u32)$FFFFFF;
    bool bar = false;
    for (ry = (i32)100; ry < (i32)200 && !bar; ry = ry + (i32)1)
        {
        // (one column: a Mac with a mouse shows a scroll bar, which narrows the rows)
        bar = (sp2[ry * (i32)220 + rx] & (u32)$FFFFFF) != bgc && (sp2[(ry + (i32)8) * (i32)220 + rx] & (u32)$FFFFFF) != bgc;
        }
    ck(bar, "...and the capture draws its highlight");
    // e3mail's reload: reloadData, the same row chosen again; then the same row once more with no reload
    ov2.reloadData();
    ov2.selectRow((i32)5);
    win2.displayAll();
    ux_ak_run_for((i32)50);
    ck(ux_ak_test_table_selected(h2, (i32)ov2.index) == (i32)5, "reloaded and chosen again: still shown");
    ov2.selectRow((i32)5);
    win2.displayAll();
    ux_ak_run_for((i32)50);
    ck(ux_ak_test_table_selected(h2, (i32)ov2.index) == (i32)5 && ov2.selectedRow == (i32)5, "...and chosen once more, unchanged: still shown");
    // an app that redraws often (every second while it syncs): display after display, nothing changed
    for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
        {
        win2.displayAll();
        ux_ak_run_for((i32)20);
        }
    Stdio.printf("  (after four more displays: the model's row %d, the native outline's %d)\n", ov2.selectedRow,
                 ux_ak_test_table_selected(h2, (i32)ov2.index));
    ck(ux_ak_test_table_selected(h2, (i32)ov2.index) == (i32)5 && ov2.selectedRow == (i32)5,
       "redrawn again and again: the selection stays, native and in the model");
    headingWidths(d);
    columnsFollow(d);
    Stdio.printf(gFails == (i32)0 ? "PASS: source list (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
