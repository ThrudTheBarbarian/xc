// test_web_sheet.xc — UXWindow.openSheet on the web: the sheet is the front window (so the parent
// takes no input), centred on its parent at its top; closing it gives the parent the front again and
// tells the app.  Under node with the recording rig.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"

i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gCloses;
class Ctl : Object
    {
    void closed(UXWindow* w)
        {
        gCloses = gCloses + (i32)1;
        }
    }
Ctl* gCtl; // kept: a callback does not keep its receiver
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("boot failed\n");
        return;
        }
    UXApplication* app = new UXApplication();
    gApp = app;
    gCtl = new Ctl();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mail", UXGeom.make((i16)40, (i16)30, (i16)600, (i16)400), new UXView());
    app.addWindow(win);
    UXWindow* sheet = new UXWindow();
    sheet.setOnSheetClose(&gCtl.closed);
    sheet.openSheet((u8*)"New Message", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)240), new UXView(), win, (i32)UX_SHEET_FULL);
    app.addWindow(sheet);
    ck(gWebFront == sheet.handle, "the sheet is the front window: input goes to it", gWebFront);
    ck(gWebWinX[sheet.handle] == (i32)140 && gWebWinY[sheet.handle] == (i32)30, "...centred on its parent, at its top", gWebWinX[sheet.handle]);
    app.closeWindow(sheet);
    ck(gCloses == (i32)1, "closing it tells the app", gCloses);
    ck(gWebFront == win.handle && win.isOpen(), "the parent is the front window again", gWebFront);
    Stdio.printf(gFails == (i32)0 ? "PASS: sheets (web)\n" : "FAIL: %d check(s)\n", gFails);
    }
