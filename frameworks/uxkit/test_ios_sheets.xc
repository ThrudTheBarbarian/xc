// test_ios_sheets.xc — sheets over sheets on iOS (UXWindow.openSheet, close): closing a sheet that has
// another over it takes only that one away, and the one over it stays shown; in nine orders of opening
// and closing (some in one turn), no empty page is left and the right sheet is on top.  Run by
// run_ios_sheets.sh.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"

extern i32 ux_ios_test_sheets(i32* top);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
UXApplication* gA;
UXWindow* gWin;
UXWindow* gS[4];
i32 gScene;
i32 gAt;     // the place in the scene's steps
u8* gNames[9];
u8* gSteps[9];  // o<n> open sheet n, c<n> close it, w wait 400 ms
u8* gWant[9];   // the sheets left, lowest first ("" none)

void openS(i32 n)
    {
    UXView* body = new UXView();
    UXWindow* w = new UXWindow();
    w.openSheet((u8*)"Sheet", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)300), body, gWin, (i32)UX_SHEET_FULL);
    gA.addWindow(w);
    gS[n] = w;
    }
void closeS(i32 n)
    {
    if (gS[n] != (UXWindow*)0)
        {
        gA.closeWindow(gS[n]);
        gS[n] = (UXWindow*)0;
        }
    }
void step(void);
void nextScene(void);
// the sheets the scene wants, counted, and the topmost one's window handle
void check(void)
    {
    u8* want = gWant[gScene];
    i32 n = (i32)0;
    i32 topN = (i32)0;
    for (i32 i = (i32)0; want[i] != (u8)0; i = i + (i32)1)
        {
        if (want[i] >= (u8)'1' && want[i] <= (u8)'3')
            {
            n = n + (i32)1;
            topN = (i32)(want[i] - (u8)'0');
            }
        }
    i32 top = (i32)0;
    i32 got = ux_ios_test_sheets(&top);
    i32 wantTop = topN > (i32)0 && gS[topN] != (UXWindow*)0 ? gS[topN].handle : (i32)0;
    bool ok = got == n && top == wantTop;
    Stdio.printf("  %s %s: %d page(s) up, the top one %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", gNames[gScene], got,
                 top == (i32)0 ? (got == (i32)0 ? (u8*)"-" : (u8*)"EMPTY (no open sheet)") : (top == wantTop ? (u8*)"the right sheet" : (u8*)"ANOTHER sheet"));
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    for (i32 k = (i32)1; k <= (i32)3; k = k + (i32)1)
        {
        closeS(k);
        }
    ux_ios_test_call_later((pointer)&nextScene, (i32)800);
    }
// run the scene's steps from gAt; a wait comes back here 400 ms later
void step(void)
    {
    u8* s = gSteps[gScene];
    while (s[gAt] != (u8)0)
        {
        u8 c = s[gAt];
        if (c == (u8)'o' || c == (u8)'c')
            {
            i32 n = (i32)(s[gAt + (i32)1] - (u8)'0');
            gAt = gAt + (i32)2;
            if (c == (u8)'o')
                {
                openS(n);
                }
            else
                {
                closeS(n);
                }
            continue;
            }
        gAt = gAt + (i32)1;
        if (c == (u8)'w')
            {
            ux_ios_test_call_later((pointer)&step, (i32)400);
            return;
            }
        }
    check();
    }
void nextScene(void)
    {
    gScene = gScene + (i32)1;
    if (gScene >= (i32)9)
        {
        Stdio.printf(gFails == (i32)0 ? "PASS: sheets over sheets (iOS)\n" : "FAIL: %d check(s)\n", gFails);
        ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
        return;
        }
    gAt = (i32)0;
    step();
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)90000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    gA = new UXApplication();
    gA.running = true;
    gApp = gA;
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"sheets", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    gA.addWindow(gWin);
    gWin.displayAll();
    gNames[0] = (u8*)"opened, closed later (none left)";                 gSteps[0] = (u8*)"o1 w c1";          gWant[0] = (u8*)"";
    gNames[1] = (u8*)"opened and closed in one turn (none)";             gSteps[1] = (u8*)"o1 c1";            gWant[1] = (u8*)"";
    gNames[2] = (u8*)"closed while another lies on it (2 left)";         gSteps[2] = (u8*)"o1 w o2 w c1";     gWant[2] = (u8*)"2";
    gNames[3] = (u8*)"both closed, the lower first (none)";              gSteps[3] = (u8*)"o1 w o2 w c1 c2";  gWant[3] = (u8*)"";
    gNames[4] = (u8*)"both closed, the upper first (none)";              gSteps[4] = (u8*)"o1 w o2 w c2 c1";  gWant[4] = (u8*)"";
    gNames[5] = (u8*)"one closed and another opened in one turn (2)";    gSteps[5] = (u8*)"o1 w c1 o2";       gWant[5] = (u8*)"2";
    gNames[6] = (u8*)"open, close, open, close in one turn (none)";      gSteps[6] = (u8*)"o1 c1 o2 c2";      gWant[6] = (u8*)"";
    gNames[7] = (u8*)"the lowest of three closed (2 3 left)";            gSteps[7] = (u8*)"o1 w o2 w o3 w c1"; gWant[7] = (u8*)"2 3";
    gNames[8] = (u8*)"two opened in one turn, the lower closed (2)";     gSteps[8] = (u8*)"o1 o2 c1";         gWant[8] = (u8*)"2";
    gScene = (i32)-1;
    ux_ios_test_call_later((pointer)&nextScene, (i32)500);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
