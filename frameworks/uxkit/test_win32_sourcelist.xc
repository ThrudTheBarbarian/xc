// test_win32_sourcelist.xc — UXOutlineView's source-list look on the native SysTreeView32: no lines,
// full-row selection, 24-pixel rows on the tint, the heading bold and refused as a selection, and the
// icon and the badge drawn by custom draw (the tree printed offscreen and its pixels read).
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXOutlineView.xc"

i32 PrintWindow(pointer hwnd, pointer hdc, u32 flags);
pointer GetDC(pointer hwnd);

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

bool darker(u32 c, i32 than)
    {
    i32 r = (i32)(c & (u32)255);
    i32 g = (i32)((c >> (u32)8) & (u32)255);
    i32 b = (i32)((c >> (u32)16) & (u32)255);
    return r < than && g < than && b < than;
    }
// Whether any pixel in the box is darker than the tint by a margin (ink drawn there).
bool inked(pointer dc, i32 x0, i32 y0, i32 x1, i32 y1)
    {
    for (i32 y = y0; y < y1; y = y + (i32)1)
        {
        for (i32 x = x0; x < x1; x = x + (i32)1)
            {
            if (darker(GetPixel(dc, x, y), (i32)180))
                {
                return true;
                }
            }
        }
    return false;
    }

UXOutlineView* gOv;
Sidebar* gSb;
Box* gMail;

class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        gSb = new Sidebar();
        gMail = box((u8*)"Mailboxes", (u8*)0, (u8*)0, true);
        gMail.kids.add(box((u8*)"Inbox", (u8*)"12", (u8*)"folder", false));
        gMail.kids.add(box((u8*)"Sent", (u8*)"", (u8*)"folder", false));
        gMail.kids.add(box((u8*)"Drafts", (u8*)0, (u8*)0, false));
        gSb.root.kids.add(gMail);
        gOv = new UXOutlineView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Sidebar", UXGeom.make((i16)60, (i16)60, (i16)240, (i16)200), gOv);
        app.addWindow(win);
        gOv.addColumn((u8*)"", (i16)240);
        gOv.setOutlineSource(gSb);
        gOv.setSourceList(true);
        gOv.setExpanded(gMail, true);
        gOv.reloadData();
        win.displayAll();
        pointer top = drv.windowNative(win.handle);
        pointer tree = FindWindowExA(top, (pointer)0, (pointer) "SysTreeView32", (pointer)0);
        ck(tree != (pointer)0, "a native SysTreeView32 was made");
        u32 style = (u32)(u64)GetWindowLongPtrA(tree, (i32)-16);
        ck((style & (u32)TVS_HASLINES) == (u32)0 && (style & (u32)$1000) != (u32)0, "no lines, full-row selection");
        ck((i32)(i64)SendMessageA(tree, (u32)$111C, (pointer)0, (pointer)0) == (i32)24, "rows are 24 tall");
        ck((u32)(u64)SendMessageA(tree, (u32)$111F, (pointer)0, (pointer)0) == (u32)$00EEECEC, "the sidebar's tint");
        pointer hGroup = SendMessageA(tree, (u32)TVM_GETNEXTITEM, (pointer)0, (pointer)0); // TVGN_ROOT
        TVITEM it;
        w32TvitemInit(&it);
        it.mask = (u32)(TVIF_HANDLE | $0008);
        it.hItem = hGroup;
        it.stateMask = (u32)$0010;
        SendMessageA(tree, (u32)TVM_GETITEMA, (pointer)0, (pointer)&it);
        ck((it.state & (u32)$0010) != (u32)0, "the heading is bold");
        SendMessageA(tree, (u32)TVM_SELECTITEM, (pointer)TVGN_CARET, hGroup);
        ck(SendMessageA(tree, (u32)TVM_GETNEXTITEM, (pointer)TVGN_CARET, (pointer)0) != hGroup, "the heading cannot be selected");
        pointer hInbox = SendMessageA(tree, (u32)TVM_GETNEXTITEM, (pointer)4, hGroup); // TVGN_CHILD
        SendMessageA(tree, (u32)TVM_SELECTITEM, (pointer)TVGN_CARET, hInbox);
        ck(SendMessageA(tree, (u32)TVM_GETNEXTITEM, (pointer)TVGN_CARET, (pointer)0) == hInbox, "Inbox can be selected");
        SendMessageA(tree, (u32)TVM_SELECTITEM, (pointer)TVGN_CARET, (pointer)0);
        // print the tree offscreen and look for the icon and the badge in Inbox's row
        i32 rr[4];
        pointer* rp = (pointer*)&rr[0];
        rp[0] = hInbox;
        SendMessageA(tree, (u32)$1104, (pointer)0, (pointer)&rr[0]); // the whole row
        i32 tr[4];
        pointer* tp = (pointer*)&tr[0];
        tp[0] = hInbox;
        SendMessageA(tree, (u32)$1104, (pointer)1, (pointer)&tr[0]); // the title alone
        pointer sdc = GetDC(tree);
        pointer mdc = CreateCompatibleDC(sdc);
        pointer bmp = CreateCompatibleBitmap(sdc, (i32)240, (i32)200);
        pointer old = SelectObject(mdc, bmp);
        PrintWindow(tree, mdc, (u32)1); // PW_CLIENTONLY
        Stdio.printf("  (Inbox row %d..%d, title from x %d)\n", rr[1], rr[3], tr[0]);
        ck(inked(mdc, tr[0] - (i32)20, rr[1] + (i32)2, tr[0] - (i32)2, rr[3] - (i32)2), "Inbox's icon is drawn before its title");
        ck(inked(mdc, rr[2] - (i32)40, rr[1] + (i32)2, rr[2] - (i32)4, rr[3] - (i32)2), "Inbox's badge is drawn at the right");
        pointer hSent = SendMessageA(tree, (u32)TVM_GETNEXTITEM, (pointer)1, hInbox); // TVGN_NEXT
        rp[0] = hSent;
        SendMessageA(tree, (u32)$1104, (pointer)0, (pointer)&rr[0]);
        ck(!inked(mdc, rr[2] - (i32)40, rr[1] + (i32)2, rr[2] - (i32)4, rr[3] - (i32)2), "Sent's empty badge draws nothing");
        SelectObject(mdc, old);
        DeleteObject(bmp);
        DeleteDC(mdc);
        ReleaseDC(tree, sdc);
        Stdio.printf(gFails == (i32)0 ? "PASS: source list (Win32)\n" : "FAIL: %d check(s)\n", gFails);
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
