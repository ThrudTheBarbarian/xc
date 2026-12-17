// test_ios_workspace.xc — UXWorkspace.openFile on iOS, in the simulator (run_ios_workspace.sh): iOS has
// no default app, so the "Open in" menu is offered for a file the app wrote; openFile's answer is
// whether it was presented (iOS answers no when no app takes the type).  A missing file is false.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXWorkspace.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_open_doc_shown(void);
u8* getenv(u8* name);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

i32 gSw;
i32 gSh;
u8 gPath[512];

void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    gDriver.boot(&gSw, &gSh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXWindow* w = new UXWindow();
    w.open((u8*)"Invitation", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), new UXView());
    app.addWindow(w);
    ux_ios_test_call_later((pointer)&openIt, (i32)500);
    }

void openIt(void)
    {
    u8* tmp = getenv((u8*)"TMPDIR");
    if (tmp == (u8*)0)
        {
        tmp = (u8*)"/tmp/";
        }
    i32 n = (i32)0;
    while (tmp[n] != (u8)0 && n < (i32)480)
        {
        gPath[n] = tmp[n];
        n = n + (i32)1;
        }
    if (n > (i32)0 && gPath[n - (i32)1] != (u8)'/')
        {
        gPath[n] = (u8)'/';
        n = n + (i32)1;
        }
    u8* leaf = (u8*)"invite.txt";
    i32 k = (i32)0;
    while (leaf[k] != (u8)0)
        {
        gPath[n] = leaf[k];
        n = n + (i32)1;
        k = k + (i32)1;
        }
    gPath[n] = (u8)0;
    Data* d = Data.withCapacity((u32)32);
    d.appendBytes((u8*)"UXWorkspace test\n", (i32)17);
    ck(UXFileIO.write(&gPath[0], d), "the app wrote its file");
    ck(!UXWorkspace.openFile((u8*)"/nonexistent/invite.txt", (u8*)0), "a missing file is false");
    bool ok = UXWorkspace.openFile(&gPath[0], (u8*)0);
    Stdio.printf("  openFile -> %d\n", ok ? 1 : 0);
    ck(ok, "openFile offers the Open in menu: true");
    ck((ux_ios_test_open_doc_shown() > (i32)0) == ok, "  the menu's presentation matches the answer");
    Stdio.printf("READY\n"); // run_ios_workspace.sh takes the simulator's screenshot now
    ux_ios_test_call_later((pointer)&finish, (i32)1500);
    }

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS ios-workspace\n" : (u8*)"FAIL ios-workspace (%d)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
