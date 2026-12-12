// test_touch_staff.xc -- UXStaffView and UXChessBoardView in a real window on iOS (simulator), Android
// (emulator) and GTK: the staff drawn and read as its summary, the board's squares in their colours, and
// e2 then e4 tapped (clicked on GTK) reported as a move.  run_ios_touch_staff.sh,
// run_android_touch_staff.sh (-D TOUCH_ANDROID), run_gtk_linux.sh test_touch_staff (-D TOUCH_GTK).
#import <Stdio.xc>
#if TOUCH_ANDROID
#import "UXAndroidDriver.xc"
#elif TOUCH_GTK
#import "UXGtkDriver.xc"
#else
#import "UXIosDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXScore.xc"
#import "UXChess.xc"

#if TOUCH_ANDROID
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_touch(i32 handle, i32 phase, i32 x, i32 y);
extern void ux_and_test_call_later(pointer fn, i32 ms);
#elif TOUCH_GTK
extern void ux_gtk_pump();
extern void ux_gtk_test_click_at(i32 handle, i32 x, i32 y);
extern void ux_gtk_test_watchdog(i32 ms, i32 rc);
i32 usleep(u32 us);
void exit(i32 rc);
#else
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_touch(i32 handle, i32 phase, i32 x, i32 y);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
#endif

void quit(i32 rc)
    {
#if TOUCH_ANDROID
    ux_and_quit(rc);
#elif TOUCH_GTK
    exit(rc);
#else
    ux_ios_quit(rc);
#endif
    }
#if TOUCH_GTK
void settle(i32 ms)
    {
    for (i32 i = (i32)0; i < ms / (i32)20 + (i32)1; i = i + (i32)1)
        {
        ux_gtk_pump();
        usleep((u32)20000);
        }
    }
#endif
// run fn after ms (on GTK: pump the main loop that long, then run it)
void later(pointer fn, i32 ms)
    {
#if TOUCH_ANDROID
    ux_and_test_call_later(fn, ms);
#elif TOUCH_GTK
    settle(ms);
    callback f void(void) = (callback void(void))fn;
    f();
#else
    ux_ios_test_call_later(fn, ms);
#endif
    }
#if !TOUCH_GTK
void touch(i32 h, i32 phase, i32 x, i32 y)
    {
#if TOUCH_ANDROID
    ux_and_test_touch(h, phase, x, y);
#else
    ux_ios_test_touch(h, phase, x, y);
#endif
    }
#endif

i32 gFails;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
bool nearColour(u32 p, u32 want)
    {
    i32 dr = (i32)((p >> (u32)16) & (u32)255) - (i32)((want >> (u32)16) & (u32)255);
    i32 dg = (i32)((p >> (u32)8) & (u32)255) - (i32)((want >> (u32)8) & (u32)255);
    i32 db = (i32)(p & (u32)255) - (i32)(want & (u32)255);
    return dr * dr + dg * dg + db * db < (i32)300;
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
        n = n + (i32)1;
        }
    }

UXWindow* gWin;
UXStaffView* gStaff;
UXChessBoardView* gBoard;
Moves* gM;
i32 gStaffH;
#define ST_X 10
#define ST_Y 80
#define ST_W 340
i32 boardY(void)
    {
    return (i32)ST_Y + gStaffH + (i32)10;
    }
// a square's centre in the window: file 0..7 (a..h), row 0..7 from the top (rank 8 first)
i32 sqX(i32 file)
    {
    return (i32)ST_X + file * (i32)40 + (i32)20;
    }
i32 sqY(i32 row)
    {
    return boardY() + row * (i32)40 + (i32)20;
    }
void tap(i32 x, i32 y)
    {
#if TOUCH_GTK
    ux_gtk_test_click_at(gWin.handle, x, y);
#else
    touch(gWin.handle, (i32)0, x, y);
    touch(gWin.handle, (i32)2, x, y);
#endif
    }

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: staff and board under a finger\n" : "FAIL: %d check(s)\n", gFails);
    quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterE4(void)
    {
    Stdio.printf("  (moves %d: %d to %d)\n", gM.n, gM.from, gM.to);
    ck((u8*)"a tap on e4 reports e2-e4", gM.n == (i32)1 && gM.from == (i32)12 && gM.to == (i32)28);
    finish();
    }
void afterE2(void)
    {
    ck((u8*)"a tap on e2 selects it", gBoard.selected == (i32)12);
    tap(sqX((i32)4), sqY((i32)4));
    later((pointer)&afterE4, (i32)400);
    }
void drawn(void)
    {
    gDriver.windowInvalidate(gWin.handle);
    UXImage* img = gWin.snapshot((UXRect*)0);
    i32 ink = (i32)0;
    for (i32 y = (i32)ST_Y; img != (UXImage*)0 && y < (i32)ST_Y + gStaffH && y < img.h; y = y + (i32)1)
        {
        for (i32 x = (i32)ST_X; x < (i32)ST_X + (i32)ST_W && x < img.w; x = x + (i32)1)
            {
            if (((img.pixelRaw(x, y) >> (u32)8) & (u32)255) < (u32)90)
                {
                ink = ink + (i32)1;
                }
            }
        }
    Stdio.printf("  (staff %dx%d: %d ink pixels)\n", (i32)ST_W, gStaffH, ink);
    ck((u8*)"the staff is drawn: its lines, clef, notes and title", gStaffH > (i32)100 && ink > (i32)1000);
    ck((u8*)"it reads as its summary", same(gStaff.accessibilityLabel(), (u8*)"Air, 3/4, D major, 4 bars"));
    // e4 (empty, light) and d4 (empty, dark): row 4 from the top
    u32 e4 = img != (UXImage*)0 ? img.pixelRaw((i32)ST_X + (i32)4 * (i32)40 + (i32)20, boardY() + (i32)4 * (i32)40 + (i32)8) : (u32)0;
    u32 d4 = img != (UXImage*)0 ? img.pixelRaw((i32)ST_X + (i32)3 * (i32)40 + (i32)20, boardY() + (i32)4 * (i32)40 + (i32)8) : (u32)0;
    Stdio.printf("  (e4 %08x, d4 %08x)\n", e4, d4);
    ck((u8*)"the board's empty squares in their colours", nearColour(e4, (u32)$FFF0D9B5) && nearColour(d4, (u32)$FFB58863));
    tap(sqX((i32)4), sqY((i32)6));
    later((pointer)&afterE2, (i32)400);
    }

void testBody(void)
    {
    gFails = (i32)0;
#if TOUCH_ANDROID
    ux_and_test_watchdog((i32)20000, (i32)2);
#elif TOUCH_GTK
    ux_gtk_test_watchdog((i32)20000, (i32)2);
#else
    ux_ios_test_watchdog((i32)20000, (i32)2);
#endif
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        quit((i32)1);
        return;
        }
#if TOUCH_GTK
    sw = (i32)360;
    sh = (i32)760;
#endif
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"staff", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gDriver.setPostedHook(&uxRunPosted);
    RunLoop.main().setWakeHook(block void(void) { gDriver.wakeForPosted(); }, true);
    app.addWindow(win);
    UXStaffView* staff = new UXStaffView();
    staff.setABC((u8*)"X:1\nT:Air\nM:3/4\nL:1/8\nK:D\nf2 ed cB|A4 F2|G2 E2 C2|D6|]\n");
    gStaffH = staff.preferredHeightFor((i32)ST_W);
    content.addSubview(staff, UXGeom.make((i16)ST_X, (i16)ST_Y, (i16)ST_W, (i16)gStaffH));
    UXChessBoardView* board = new UXChessBoardView();
    content.addSubview(board, UXGeom.make((i16)ST_X, (i16)((i32)ST_Y + gStaffH + (i32)10), (i16)320, (i16)320));
    gM = new Moves();
    board.delegate = (UXChessBoardDelegate*)gM;
    board.setInteractive(true);
    win.tree.finalise();
    win.displayAll();
    gWin = win;
    gStaff = staff;
    gBoard = board;
    later((pointer)&drawn, (i32)800);
    }
void main(void)
    {
#if TOUCH_ANDROID
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
#elif TOUCH_GTK
    gDriver = new UXGtkDriver();
    testBody();
#else
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
#endif
    }
