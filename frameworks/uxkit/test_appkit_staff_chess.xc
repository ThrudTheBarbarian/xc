// test_appkit_staff_chess.xc — UXStaffView and UXChessBoardView on AppKit: drawn in a window (the
// snapshot shows the staff's ink and the board's squares), read by a screen reader (the staff as its
// summary, the board as 64 squares), and the board moved with two real clicks through the window.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXScore.xc"
#import "UXChess.xc"

extern void ux_ak_set_capture(i32 on);
extern void ux_ak_test_release_after(i32 handle, i32 ms);
extern i32 ux_ak_test_input(i32 handle, i32 kind, i32 x, i32 y, i32 mods, i32 ch);
i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = 0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + 1;
        }
    return a[i] == b[i];
    }
bool near(u32 p, u32 want)
    {
    i32 dr = (i32)((p >> 16) & 255) - (i32)((want >> 16) & 255);
    i32 dg = (i32)((p >> 8) & 255) - (i32)((want >> 8) & 255);
    i32 db = (i32)(p & 255) - (i32)(want & 255);
    return dr * dr + dg * dg + db * db < 300;
    }
class Moves : Object<UXChessBoardDelegate>
    {
    i32 from;
    i32 to;
    i32 n;
    void chessBoardMove(UXChessBoardView* b, i32 f, i32 t, u8 p)
        {
        from = f;
        to = t;
        n = n + 1;
        }
    }
// A click as AppKit delivers one: a press built as AppKit builds it, handed to the window's content view,
// and its release posted to arrive while the press is followed (the board's trackMouse).
void click(UXWindow* win, i32 x, i32 y)
    {
    ux_ak_test_release_after(win.handle, 150);
    ux_ak_test_input(win.handle, 1, x, y, 0, 0);
    }
void main(void)
    {
    ux_ak_set_capture(1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = 0;
    i32 sh = 0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Staff and board", UXGeom.make((i16)0, (i16)0, (i16)660, (i16)780), content);
    app.addWindow(win);
    UXStaffView* staff = new UXStaffView();
    staff.setABC((u8*)"X:1\nT:Air\nM:3/4\nL:1/8\nK:D\nf2 ed cB|A4 F2|G2 E2 C2|D6|]\n");
    i32 sh2 = staff.preferredHeightFor(640);
    content.addSubview(staff, UXGeom.make((i16)10, (i16)10, (i16)640, (i16)sh2));
    UXChessBoardView* board = new UXChessBoardView();
    content.addSubview(board, UXGeom.make((i16)10, (i16)420, (i16)320, (i16)320));
    Moves* m = new Moves();
    board.delegate = (UXChessBoardDelegate*)m;
    board.setInteractive(true);
    win.tree.finalise();
    win.displayAll();
    UXImage* img = win.snapshot((UXRect*)0);
    i32 ink = 0;
    for (i32 y = 10; img != (UXImage*)0 && y < 10 + sh2 && y < img.h; y = y + 1)
        {
        for (i32 x = 10; x < 650 && x < img.w; x = x + 1)
            {
            if (((img.pixelRaw(x, y) >> 8) & 255) < 90)
                {
                ink = ink + 1;
                }
            }
        }
    Stdio.printf("  (staff %dx%d: %d ink pixels)\n", 640, sh2, ink);
    ck(sh2 > 100 && ink > 2000, "the staff is drawn: its lines, clef, notes and title");
    ck(same(staff.accessibilityLabel(), (u8*)"Air, 3/4, D major, 4 bars"), "it reads as its summary");
    // e4 (empty, light) and d4 (empty, dark): file e = column 4, rank 4 = row 4
    u32 e4 = img != (UXImage*)0 ? img.pixelRaw(10 + 4 * 40 + 20, 420 + 4 * 40 + 8) : 0;
    u32 d4 = img != (UXImage*)0 ? img.pixelRaw(10 + 3 * 40 + 20, 420 + 4 * 40 + 8) : 0;
    Stdio.printf("  (e4 %x, d4 %x)\n", e4, d4);
    ck(near(e4, 0xFFF0D9B5) && near(d4, 0xFFB58863), "the board's empty squares in their colours");
    Array* items = new Array();
    board.accessibilityItems(items);
    UXAccItem* a8 = items.count() == (u32)64 ? (UXAccItem*)items.get((u32)0) : (UXAccItem*)0;
    UXAccItem* e2 = items.count() == (u32)64 ? (UXAccItem*)items.get((u32)52) : (UXAccItem*)0;
    ck(a8 != (UXAccItem*)0 && same(a8.label, (u8*)"a8, black rook") && e2 != (UXAccItem*)0 && same(e2.label, (u8*)"e2, white pawn")
       && a8.x == 10 && a8.y == 420 && a8.w == 40, "64 squares for a screen reader, each its piece, where it is");
    // e2, then e4: two clicks through the window
    click(win, 10 + 4 * 40 + 20, 420 + 6 * 40 + 20);
    ck(board.selected == 12 && win.firstResponder == (UXResponder*)board, "a click on e2 selects it, and the board takes the keyboard");
    click(win, 10 + 4 * 40 + 20, 420 + 4 * 40 + 20);
    ck(m.n == 1 && m.from == 12 && m.to == 28, "a click on e4 reports e2-e4");
    win.close();
    Stdio.printf(gFails == 0 ? "PASS: staff and board (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
