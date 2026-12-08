// test_win32_outline_cells.xc — UXOutlineView's custom cell views on the native SysTreeView32: messages
// whose rows draw themselves (the unread dot) over their labels under a plain mailbox, and the tree's one
// item height the tallest asked for (a tree view has one).  The tree is printed offscreen and the dot
// looked for in its pixels.  Under Wine; the same test runs on real Windows.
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
    return dr <= 24 && dr >= -24 && dg <= 24 && dg >= -24 && db <= 24 && db >= -24;
    }
// clearly blue (the dot; sRGB readback shifts the exact value)
bool blue(i32 c)
    {
    return (c & 255) > 200 && ((c >> 16) & 255) < 60 && ((c >> 8) & 255) < 160;
    }
bool dark(i32 c)
    {
    return ((c >> 16) & 255) < 120 && ((c >> 8) & 255) < 120 && (c & 255) < 120;
    }

// A mail row: an unread dot at the left, the sender in bold, the subject beneath.
class MailRow : UXView
    {
    u8* sender;
    u8* subject;
    bool unread;
    i32 fills; // how often the data source filled it (reuse)
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)255, (i32)255, (i32)255);
        if (unread)
            {
            g.fillRectRGB(UXGeom.make((i16)6, (i16)10, (i16)8, (i16)8), (i32)0, (i32)122, (i32)255);
            }
        g.drawTextFontRGBA(sender, (i16)22, (i16)4, (u8*)0, (i32)14, (i32)UXWEIGHT_BOLD, false, (i32)0, (i32)0, (i32)0, (i32)255);
        g.drawTextFontRGBA(subject, (i16)22, (i16)24, (u8*)0, (i32)12, (i32)UXWEIGHT_NORMAL, false, (i32)90, (i32)90, (i32)90, (i32)255);
        }
    }

class Msg : Object
    {
    u8* sender;
    bool unread;
    }
class Box : Object
    {
    u8* name;
    Array<Msg>* msgs;
    }
class Tree : Object<UXOutlineDataSource>
    {
    Box* inbox;
    void init(void)
        {
        inbox = new Box();
        inbox.name = (u8*)"Inbox";
        inbox.msgs = new Array();
        Msg* a = new Msg();
        a.sender = (u8*)"Alice";
        a.unread = true;
        Msg* b = new Msg();
        b.sender = (u8*)"Bob";
        b.unread = false;
        inbox.msgs.add(a);
        inbox.msgs.add(b);
        }
    i32 numberOfChildren(UXOutlineView* o, Object* item)
        {
        if (item == (Object*)0) { return (i32)1; }
        return item == (Object*)inbox ? (i32)inbox.msgs.count() : (i32)0;
        }
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
        {
        if (item == (Object*)0) { return (Object*)inbox; }
        return inbox.msgs.get((u16)i);
        }
    bool isExpandable(UXOutlineView* o, Object* item) { return item == (Object*)inbox; }
    u8* valueForItem(UXOutlineView* o, Object* item, i32 col)
        {
        return item == (Object*)inbox ? inbox.name : ((Msg* ?)item).sender;
        }
    i16 heightOfItem(UXOutlineView* o, Object* item)
        {
        return item == (Object*)inbox ? (i16)24 : (i16)48;
        }
    UXView* viewForItem(UXOutlineView* o, Object* item, i32 col, UXView* reuse)
        {
        Msg* m = (Msg* ?)item;
        if (m == (Msg*)0)
            {
            return (UXView*)0; // the mailbox: its plain label
            }
        MailRow* v = (MailRow* ?)reuse;
        if (v == (MailRow*)0)
            {
            v = new MailRow();
            }
        v.sender = m.sender;
        v.subject = (u8*)"Hello";
        v.unread = m.unread;
        return v;
        }
    }
Tree* gTree;
bool blueRef(u32 c)
    {
    return ((c >> (u32)16) & (u32)255) > (u32)200 && (c & (u32)255) < (u32)60;
    }
// The rect of a tree item's label: [left, top, right, bottom].
void itemRect(pointer tv, pointer item, i32* r)
    {
    pointer* p = (pointer*)r;
    p[0] = item;
    SendMessageA(tv, (u32)$1104, (pointer)1, (pointer)r); // TVM_GETITEMRECT, the label only
    }
class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        gTree = new Tree();
        UXOutlineView* ov = new UXOutlineView();
        ov.addColumn((u8*)"", (i16)300);
        ov.setOutlineSource(gTree);
        ov.setExpanded((Object*)gTree.inbox, true);
        // the tree is filled when it is made: its source set before the window opens
        UXWindow* win = new UXWindow();
        win.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)260), ov);
        app.addWindow(win);
        ov.reloadData();
        win.displayAll();
        pointer tv = FindWindowExA(drv.windowNative(win.handle), (pointer)0, (pointer) "SysTreeView32", (pointer)0);
        ck(tv != (pointer)0, "a native SysTreeView32");
        i32 ih = (i32)(i64)SendMessageA(tv, (u32)$111C, (pointer)0, (pointer)0); // TVM_GETITEMHEIGHT
        Stdio.printf("  (item height %d)\n", ih);
        ck(ih == (i32)48, "the tree's one item height is the tallest asked for (48)");
        pointer root = SendMessageA(tv, (u32)$110A, (pointer)0, (pointer)0);  // TVGN_ROOT
        pointer alice = SendMessageA(tv, (u32)$110A, (pointer)4, root);       // TVGN_CHILD
        pointer bob = SendMessageA(tv, (u32)$110A, (pointer)1, alice);        // TVGN_NEXT
        ck(root != (pointer)0 && alice != (pointer)0 && bob != (pointer)0, "the mailbox open, its two messages under it");
        i32 ra[4];
        i32 rb[4];
        itemRect(tv, alice, &ra[0]);
        itemRect(tv, bob, &rb[0]);
        pointer sdc = GetDC(tv);
        pointer mdc = CreateCompatibleDC(sdc);
        pointer bmp = CreateCompatibleBitmap(sdc, (i32)360, (i32)260);
        pointer old = SelectObject(mdc, bmp);
        PrintWindow(tv, mdc, (u32)1);
        ck(blueRef(GetPixel(mdc, ra[0] + (i32)10, ra[1] + (i32)14)), "Alice's row is her view: the unread dot");
        ck(!blueRef(GetPixel(mdc, rb[0] + (i32)10, rb[1] + (i32)14)), "Bob's has none");
        SelectObject(mdc, old);
        DeleteObject(bmp);
        DeleteDC(mdc);
        ReleaseDC(tv, sdc);
        Stdio.printf(gFails == (i32)0 ? "PASS: outline cells (Win32)\n" : "FAIL: %d check(s)\n", gFails);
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
