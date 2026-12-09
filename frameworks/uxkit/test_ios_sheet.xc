// test_ios_sheet.xc — UXWindow.openSheet on iOS: a half-height sheet is a page sheet at the medium
// detent, its window the sheet's size; the user swiping it away closes the window and tells the app;
// a full sheet is at the large detent, and close() takes it away.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"

extern i32 ux_ios_test_sheet(i32 handle, u8* out, i32 cap);
extern void ux_ios_test_sheet_swipe(i32 handle);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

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
UXWindow* gPop;
void popChecks(void);
Ctl* gCtl;
i32 gSh;

void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void fullChecks(void)
    {
    u8 out[64];
    ck(ux_ios_test_sheet(gFull.handle, &out[0], (i32)64) != (i32)0 && startsWith(&out[0], (u8*)"1 large"), "a full sheet is at the large detent");
    Stdio.printf("  (%s)\n", &out[0]);
    i32 h = gFull.handle;
    gA.closeWindow(gFull);
    ck(ux_ios_test_sheet(h, &out[0], (i32)64) == (i32)0 && gCloses == (i32)2, "close() takes it away and tells the app");
    ck(gWin.isOpen() && gA.windows.count() == (u16)1, "the window under it stays");
    // a popover: iOS's driver has none, so a half-height sheet the user swipes away
    UXView* body = new UXView();
    gPop = new UXWindow();
    gPop.setOnSheetClose(&gCtl.closed);
    gPop.openPopover(UXGeom.make((i16)0, (i16)0, (i16)260, (i16)110), body, gWin, UXGeom.make((i16)20, (i16)60, (i16)80, (i16)28), (i32)UX_EDGE_BOTTOM);
    gA.addWindow(gPop);
    ux_ios_test_call_later((pointer)&popChecks, (i32)1000);
    }
void popChecks(void)
    {
    u8 out[64];
    ck(gPop.isPopover && ux_ios_test_sheet(gPop.handle, &out[0], (i32)64) != (i32)0 && startsWith(&out[0], (u8*)"2 medium"),
       "a popover, where the driver has none, is a half-height sheet");
    Stdio.printf("  (%s)\n", &out[0]);
    i32 h = gPop.handle;
    ux_ios_test_sheet_swipe(h);
    ck(gCloses == (i32)3 && !gPop.isOpen(), "...the user swipes it away, and the app hears");
    Stdio.printf(gFails == (i32)0 ? "PASS: sheets (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void halfChecks(void)
    {
    u8 out[64];
    ck(ux_ios_test_sheet(gHalf.handle, &out[0], (i32)64) != (i32)0 && startsWith(&out[0], (u8*)"2 medium"),
       "a half-height sheet is a page sheet at the medium detent");
    Stdio.printf("  (%s)\n", &out[0]);
    i32 cw = (i32)0;
    i32 ch = (i32)0;
    gDriver.windowContentGeometry(gHalf.handle, &cw, &ch);
    ck(ch > (i32)200 && ch < gSh, "its window is the sheet's size, not the screen's");
    i32 h = gHalf.handle;
    ux_ios_test_sheet_swipe(h);
    ck(gCloses == (i32)1 && !gHalf.isOpen() && ux_ios_test_sheet(h, &out[0], (i32)64) == (i32)0,
       "swiping it away closes the window and tells the app");
    ck(gWin.isOpen(), "...and the window under it stays");
    UXView* form = new UXView();
    gFull = new UXWindow();
    gFull.setOnSheetClose(&gCtl.closed);
    gFull.openSheet((u8*)"Settings", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)300), form, gWin, (i32)UX_SHEET_FULL);
    gA.addWindow(gFull);
    ux_ios_test_call_later((pointer)&fullChecks, (i32)800);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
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
    ux_ios_test_call_later((pointer)&halfChecks, (i32)1000);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
