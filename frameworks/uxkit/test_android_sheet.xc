// test_android_sheet.xc — UXWindow.openSheet on Android: a half-height sheet lies across the bottom half
// of the screen over a scrim, its window that size; a tap on the scrim closes the window and tells the
// app; a full sheet takes all but a strip at the top, and close() takes it away.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"

extern i32 ux_and_test_sheet(i32 handle, u8* out, i32 cap);
extern void ux_and_test_sheet_tap_scrim(i32 handle);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool startsWith(u8* s, u8* p)
    {
    i32 i = (i32)0;
    while (p[i] != (u8)0)
        {
        if (s[i] != p[i])
            {
            return false;
            }
        i = i + (i32)1;
        }
    return true;
    }
i32 gCloses;
class Ctl : Object
    {
    void closed(UXWindow* w)
        {
        gCloses = gCloses + (i32)1;
        }
    }
UXApplication* gA;
UXWindow* gWin;
UXWindow* gHalf;
UXWindow* gFull;
Ctl* gCtl;
i32 gSh;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void fullChecks(void)
    {
    u8 out[64];
    ck(ux_and_test_sheet(gFull.handle, &out[0], (i32)64) != (i32)0 && startsWith(&out[0], (u8*)"1 "), "a full sheet is a sheet");
    Stdio.printf("  (%s)\n", &out[0]);
    i32 h = gFull.handle;
    gA.closeWindow(gFull);
    ck(ux_and_test_sheet(h, &out[0], (i32)64) == (i32)0 && gCloses == (i32)2, "close() takes it away and tells the app");
    ck(gWin.isOpen() && gA.windows.count() == (u16)1, "the window under it stays");
    Stdio.printf(gFails == (i32)0 ? "PASS: sheets (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void halfChecks(void)
    {
    u8 out[64];
    ck(ux_and_test_sheet(gHalf.handle, &out[0], (i32)64) != (i32)0 && startsWith(&out[0], (u8*)"2 "),
       "a half-height sheet is a sheet");
    Stdio.printf("  (%s)\n", &out[0]);
    i32 cw = (i32)0;
    i32 ch = (i32)0;
    gDriver.windowContentGeometry(gHalf.handle, &cw, &ch);
    ck(ch == gSh / (i32)2, "its window is half the screen's height");
    i32 h = gHalf.handle;
    ux_and_test_sheet_tap_scrim(h);
    ck(gCloses == (i32)1 && !gHalf.isOpen() && ux_and_test_sheet(h, &out[0], (i32)64) == (i32)0,
       "a tap on the scrim closes the window and tells the app");
    ck(gWin.isOpen(), "...and the window under it stays");
    UXView* form = new UXView();
    gFull = new UXWindow();
    gFull.setOnSheetClose(&gCtl.closed);
    gFull.openSheet((u8*)"Settings", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)300), form, gWin, (i32)UX_SHEET_FULL);
    gA.addWindow(gFull);
    ux_and_test_call_later((pointer)&fullChecks, (i32)1500);
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    gSh = sh;
    gA = new UXApplication();
    gA.running = true;
    gApp = gA;
    gCtl = new Ctl();
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Inbox", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    gA.addWindow(gWin);
    UXView* form = new UXView();
    gHalf = new UXWindow();
    gHalf.setOnSheetClose(&gCtl.closed);
    gHalf.openSheet((u8*)"New Message", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)300), form, gWin, (i32)UX_SHEET_HALF);
    gA.addWindow(gHalf);
    UXTextField* subject = new UXTextField();
    form.addSubview(subject, UXGeom.make((i16)20, (i16)20, (i16)300, (i16)32));
    gHalf.displayAll();
    ux_and_test_call_later((pointer)&halfChecks, (i32)1500);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
