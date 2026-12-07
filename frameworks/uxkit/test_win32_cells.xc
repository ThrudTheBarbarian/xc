// test_win32_cells.xc — UXTableView's custom cell views and styled cells on the native SysListView32: a
// cell with a view is drawn by the toolkit over its sub-item (custom draw), a plain one keeps its native
// text, and rows of their own heights all take the tallest (a report-view ListView has one height).  The
// list is printed offscreen and the unread dot looked for in its pixels.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXTextStyle.xc"
#import "AttributedString.xc"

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

class Inbox : Object<UXTableDataSource>
    {
    i32 views; // how many views it made
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"plain";
        }
    i16 heightOfRow(UXTableView* t, i32 row)
        {
        return row == (i32)1 ? (i16)30 : (i16)48;
        }
    UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
        {
        if (col != (i32)0)
            {
            return (UXView*)0;
            }
        MailRow* m = (MailRow* ?)reuse;
        if (m == (MailRow*)0)
            {
            m = new MailRow();
            views = views + (i32)1;
            }
        m.sender = row == (i32)0 ? (u8*)"Alice" : (row == (i32)1 ? (u8*)"Bob" : (u8*)"Carol");
        m.subject = (u8*)"Quarterly report";
        m.unread = row != (i32)1;
        m.fills = m.fills + (i32)1;
        return m;
        }
    AttributedString* attributedValueForCell(UXTableView* t, i32 row, i32 col)
        {
        if (col != (i32)1)
            {
            return (AttributedString*)0;
            }
        AttributedString* as = AttributedString.withString(String.withCString((u8*)"Today 09:41"));
        UXTextStyle.setBold(as, true, (i32)0, (i32)5);
        return as;
        }
    }

u32 gPx(pointer dc, i32 x, i32 y)
    {
    return GetPixel(dc, x, y);
    }
bool blueRef(u32 c) // a COLORREF (0x00BBGGRR) that is clearly blue
    {
    return ((c >> (u32)16) & (u32)255) > (u32)200 && (c & (u32)255) < (u32)60;
    }

class Delegate : Object<UXApplicationDelegate>
    {
    UXWin32Driver* drv;
    i32 applicationDidStart(UXApplication* app)
        {
        Inbox* ib = new Inbox();
        UXTableView* tv = new UXTableView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Inbox", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)220), tv);
        app.addWindow(win);
        tv.addColumn((u8*)"", (i16)200);
        tv.addColumn((u8*)"", (i16)120);
        tv.addColumn((u8*)"", (i16)80);
        tv.setShowsHeader(false);
        tv.setDataSource(ib);
        tv.reloadData();
        win.displayAll();
        pointer top = drv.windowNative(win.handle);
        pointer lv = FindWindowExA(top, (pointer)0, (pointer) "SysListView32", (pointer)0);
        ck(lv != (pointer)0, "a native SysListView32 was made");
        RECT r0;
        r0.left = (i32)0; // LVIR_BOUNDS
        SendMessageA(lv, (u32)$100E, (pointer)0, (pointer)&r0); // LVM_GETITEMRECT, row 0
        RECT r1;
        r1.left = (i32)0;
        SendMessageA(lv, (u32)$100E, (pointer)1, (pointer)&r1);
        Stdio.printf("  (rows %d and %d tall)\n", r0.bottom - r0.top, r1.bottom - r1.top);
        ck(r0.bottom - r0.top >= (i32)48 && r1.bottom - r1.top == r0.bottom - r0.top, "every row takes the tallest height (48)");
        u16 tb[32];
        tb[0] = (u16)0;
        LVITEM it;
        drv.lvitemInit(&it);
        it.iSubItem = (i32)2;
        it.pszText = (pointer)&tb[0];
        it.cchTextMax = (i32)32;
        SendMessageW(lv, (u32)$1073, (pointer)0, (pointer)&it); // LVM_GETITEMTEXTW
        ck(tb[0] == (u16)112 && tb[4] == (u16)110, "a plain column keeps its native text");
        pointer sdc = GetDC(lv);
        pointer mdc = CreateCompatibleDC(sdc);
        pointer bmp = CreateCompatibleBitmap(sdc, (i32)420, (i32)220);
        pointer old = SelectObject(mdc, bmp);
        PrintWindow(lv, mdc, (u32)1);
        ck(blueRef(gPx(mdc, r0.left + (i32)10, r0.top + (i32)14)), "row 0's cell shows the unread dot");
        ck(!blueRef(gPx(mdc, r1.left + (i32)10, r1.top + (i32)14)), "row 1's (read) shows none");
        SelectObject(mdc, old);
        DeleteObject(bmp);
        DeleteDC(mdc);
        ReleaseDC(lv, sdc);
        Stdio.printf(gFails == (i32)0 ? "PASS: table cells (Win32)\n" : "FAIL: %d check(s)\n", gFails);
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
