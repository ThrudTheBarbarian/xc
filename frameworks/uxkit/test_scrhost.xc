// test_scrhost.xc — Windows .scr hosting (UXScreenSaverHost): one executable is both the harness and
// the host.  Run under Wine (or on Windows; it needs a desktop, not session 0):
//   scrhost            the harness: opens a parent window and starts itself as the screensaver host
//     /p <hwnd>        preview: an embedded child window in the parent, following its size, gone with it
//     /c:<hwnd>        configure: a settings window owned by the handle, the owner disabled until it closes
//     /s               show: the cover on every display, dismissed (and the program ended) by a key
//   sh run_screensaver.sh win32
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXEvent.xc"
#import "UXScreenSaver.xc"

i32 CreateProcessA(pointer app, pointer cmd, pointer pa, pointer ta, i32 inherit, u32 flags, pointer env, pointer cwd,
                   pointer si, pointer pi);
u32 WaitForSingleObject(pointer h, u32 ms);
i32 GetExitCodeProcess(pointer h, u32* code);
pointer FindWindowA(pointer cls, pointer title);
pointer GetWindow(pointer hwnd, u32 cmd);
i32 PostMessageA(pointer hwnd, u32 msg, pointer wp, pointer lp);

i32 gFails;
i32 gChecks;
i32 gPaint;

class PaintView : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)20, (i32)120, (i32)80);
        gPaint = gPaint + (i32)1;
        }
    }

void ck(bool ok, u8* what)
    {
    gChecks = gChecks + (i32)1;
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

u8* uxDec(u64 v, u8* buf, i32 cap)
    {
    u8 tmp[24];
    i32 n = (i32)0;
    if (v == (u64)0)
        {
        tmp[n] = (u8)'0';
        n = (i32)1;
        }
    while (v > (u64)0 && n < (i32)22)
        {
        tmp[n] = (u8)((u8)'0' + (u8)(v % (u64)10));
        n = n + (i32)1;
        v = v / (u64)10;
        }
    i32 i = (i32)0;
    while (i < n && i < cap - (i32)1)
        {
        buf[i] = tmp[n - (i32)1 - i];
        i = i + (i32)1;
        }
    buf[i] = (u8)0;
    return buf;
    }

// ---- the host side: the same executable started with /p, /c or /s --------------------------------
i32 childMain(i32 argc, u8** argv)
    {
    UXApplication* app = new UXApplication();
    app.setDriver(new UXWin32Driver());
    UXScreenSaverHost* host = UXScreenSaverHost.parse(argc, argv);
    if (host == (UXScreenSaverHost*)0)
        {
        Stdio.printf("FAIL: the host did not recognise its arguments\n");
        return (i32)3;
        }
    host.setContentView(block make UXView* (i32 display) { return new PaintView(); });
    host.setConfigView(block make UXView* (void) { return new PaintView(); });
    return host.run(app);
    }

// ---- the harness side ---------------------------------------------------------------------------
u8 gExe[512];
i32 gPhase;
i32 gMs;
i32 gWait;
pointer gParentHwnd;
pointer gChild;
pointer gProc;
pointer gProc2;
pointer gSettings;
i32 gExit;
UXWindow* gW1;
UXWindow* gW2;
UXApplication* gHarness;

pointer spawnHost(u8* args, pointer* outProc)
    {
    u8 cmd[700];
    i32 i = (i32)0;
    while (gExe[i] != (u8)0 && i < (i32)480)
        {
        cmd[i] = gExe[i];
        i = i + (i32)1;
        }
    cmd[i] = (u8)' ';
    i = i + (i32)1;
    i32 j = (i32)0;
    while (args[j] != (u8)0 && i < (i32)690)
        {
        cmd[i] = args[j];
        i = i + (i32)1;
        j = j + (i32)1;
        }
    cmd[i] = (u8)0;
    u8 si[128];
    for (i = (i32)0; i < (i32)128; i = i + (i32)1)
        {
        si[i] = (u8)0;
        }
    ((u32*)&si[0])[0] = (u32)104; // sizeof(STARTUPINFOA)
    pointer pi[4];
    pi[0] = (pointer)0;
    pi[1] = (pointer)0;
    pi[2] = (pointer)0;
    pi[3] = (pointer)0;
    i32 ok = CreateProcessA((pointer)&gExe[0], (pointer)&cmd[0], (pointer)0, (pointer)0, (i32)1, (u32)0,
                            (pointer)0, (pointer)0, (pointer)&si[0], (pointer)&pi[0]);
    if (ok == (i32)0)
        {
        return (pointer)0;
        }
    *outProc = pi[0];
    return pi[0];
    }

bool procDone(pointer proc, i32* code)
    {
    if (WaitForSingleObject(proc, (u32)0) != (u32)0)
        {
        return false;
        }
    u32 c = (u32)0;
    GetExitCodeProcess(proc, &c);
    *code = (i32)c;
    return true;
    }

void rectOf(pointer hwnd, i32* w, i32* h)
    {
    i32 rc[4];
    rc[0] = 0; rc[1] = 0; rc[2] = 0; rc[3] = 0;
    if (GetClientRect(hwnd, (pointer)&rc[0]) != (i32)0)
        {
        *w = rc[2] - rc[0];
        *h = rc[3] - rc[1];
        }
    else
        {
        *w = (i32)0;
        *h = (i32)0;
        }
    }

// On screen: the WS_VISIBLE style bit.  (IsWindowVisible also asks the desktop window, which a
// service session's is not — a test in session 0 still sees the window shown.)
bool shown(pointer hwnd)
    {
    return hwnd != (pointer)0 && ((i64)GetWindowLongPtrA(hwnd, (i32)-16) & (i64)$10000000) != (i64)0;
    }

bool classIs(pointer hwnd, u8* name)
    {
    u8 cn[64];
    i32 n = GetClassNameA(hwnd, (pointer)&cn[0], (i32)64);
    if (n <= (i32)0)
        {
        return false;
        }
    i32 i = (i32)0;
    while (name[i] != (u8)0 && i < n)
        {
        if (cn[i] != name[i])
            {
            return false;
            }
        i = i + (i32)1;
        }
    return name[i] == (u8)0 && i == n;
    }

void harnessTurn(void)
    {
    gMs = gMs + (i32)30;
    u8 num[24];
    if (gPhase == (i32)0)
        {
        // the embedded preview: a WS_CHILD UXKit window inside the parent's client area
        gChild = GetWindow(gParentHwnd, (u32)5); // GW_CHILD
        if (gChild == (pointer)0)
            {
            if (gMs - gWait > (i32)4000)
                {
                ck(false, "/p: the host opened a child window in the parent");
                gPhase = (i32)9;
                }
            return;
            }
        ck(classIs(gChild, (u8*)"UXWin32"), "/p: the child window is a UXKit window");
        ck(GetParent(gChild) == gParentHwnd, "/p: its parent is the window given on the command line");
        i64 st = (i64)GetWindowLongPtrA(gChild, (i32)-16); // GWL_STYLE
        ck((st & (i64)$40000000) != (i64)0, "/p: it has WS_CHILD");
        i32 pw = (i32)0;
        i32 ph = (i32)0;
        i32 cw = (i32)0;
        i32 ch = (i32)0;
        rectOf(gParentHwnd, &pw, &ph);
        rectOf(gChild, &cw, &ch);
        Stdio.printf("  (parent client %dx%d, child client %dx%d)\n", pw, ph, cw, ch);
        ck(cw == pw && ch == ph, "/p: it fills the parent's client area");
        ck(!procDone(gProc, &gExit), "/p: the host is still running while its parent lives");
        // the parent resizes: the host follows it
        gW1.setFrame((i32)40, (i32)40, (i32)520, (i32)380);
        gWait = gMs;
        gPhase = (i32)1;
        return;
        }
    if (gPhase == (i32)1)
        {
        i32 pw = (i32)0;
        i32 ph = (i32)0;
        i32 cw = (i32)0;
        i32 ch = (i32)0;
        rectOf(gParentHwnd, &pw, &ph);
        rectOf(gChild, &cw, &ch);
        if ((cw != pw || ch != ph) && gMs - gWait < (i32)3000)
            {
            return;
            }
        Stdio.printf("  (parent client %dx%d, child client %dx%d after the resize)\n", pw, ph, cw, ch);
        ck(cw == pw && ch == ph, "/p: the child follows the parent's resize");
        // the parent goes: the child host ends by itself
        gHarness.closeWindow(gW1);
        gWait = gMs;
        gPhase = (i32)2;
        return;
        }
    if (gPhase == (i32)2)
        {
        if (!procDone(gProc, &gExit) && gMs - gWait < (i32)4000)
            {
            return;
            }
        ck(procDone(gProc, &gExit), "/p: the host exits when its parent window is destroyed");
        ck(gExit == (i32)0, "/p: with exit code 0");
        // the configure window: owned by the handle, the owner disabled until it closes
        gW2 = new UXWindow();
        gW2.open((u8*)"scrparent2", UXGeom.make((i32)60, (i32)60, (i32)400, (i32)300), new UXView());
        gHarness.addWindow(gW2);
        gParentHwnd = ((UXWin32Driver* ?)gDriver).windowNative(gW2.handle);
        u8 args[64];
        args[0] = (u8)'/';
        args[1] = (u8)'c';
        args[2] = (u8)':';
        uxDec((u64)(i64)gParentHwnd, &num[0], (i32)24);
        i32 i = (i32)0;
        while (num[i] != (u8)0)
            {
            args[3 + i] = num[i];
            i = i + (i32)1;
            }
        args[3 + i] = (u8)0;
        gProc2 = spawnHost(&args[0], &gProc);
        gWait = gMs;
        gPhase = (i32)3;
        return;
        }
    if (gPhase == (i32)3)
        {
        gSettings = FindWindowA((pointer)"UXWin32", (pointer)"Settings");
        // once it is on screen: the window exists before the host shows it
        if (!shown(gSettings) && gMs - gWait < (i32)4000)
            {
            return;
            }
        ck(gSettings != (pointer)0, "/c:<hwnd>: the settings window opened");
        ck(gSettings != (pointer)0 && GetWindow(gSettings, (u32)4) == gParentHwnd, "/c:<hwnd>: it is owned by the window given");
        ck(IsWindowEnabled(gParentHwnd) == (i32)0, "/c:<hwnd>: the owner takes no input while it is up");
        if (gSettings != (pointer)0)
            {
            PostMessageA(gSettings, (u32)$0010, (pointer)0, (pointer)0); // WM_CLOSE
            }
        gWait = gMs;
        gPhase = (i32)4;
        return;
        }
    if (gPhase == (i32)4)
        {
        if (!procDone(gProc, &gExit) && gMs - gWait < (i32)4000)
            {
            return;
            }
        ck(procDone(gProc, &gExit), "/c:<hwnd>: the host exits when its settings window closes");
        ck(gExit == (i32)0, "/c:<hwnd>: with exit code 0");
        ck(IsWindowEnabled(gParentHwnd) != (i32)0, "/c:<hwnd>: the owner takes input again");
        // the show mode: the cover, dismissed by a key
        gProc2 = spawnHost((u8*)"/s", &gProc);
        gWait = gMs;
        gPhase = (i32)5;
        return;
        }
    if (gPhase == (i32)5)
        {
        pointer cover = FindWindowA((pointer)"UXWin32", (pointer)"UXKit");
        // once it is on screen: the window exists before the cover is shown
        if (!shown(cover) && gMs - gWait < (i32)4000)
            {
            return;
            }
        ck(cover != (pointer)0, "/s: the cover window opened");
        ck(shown(cover), "/s: and is shown");
        if (cover != (pointer)0)
            {
            PostMessageA(cover, (u32)$0100, (pointer)32, (pointer)1); // WM_KEYDOWN, space
            }
        gWait = gMs;
        gPhase = (i32)6;
        return;
        }
    if (gPhase == (i32)6)
        {
        if (!procDone(gProc, &gExit) && gMs - gWait < (i32)4000)
            {
            return;
            }
        ck(procDone(gProc, &gExit), "/s: a key dismisses the cover and ends the host");
        ck(gExit == (i32)0, "/s: with exit code 0");
        gPhase = (i32)9;
        }
    if (gPhase == (i32)9)
        {
        Stdio.printf("%s: %d checks, %d failed (scr host, win32)\n", gFails == (i32)0 ? (u8*)"PASS" : (u8*)"FAIL", gChecks, gFails);
        gHarness.stop();
        }
    }

class HarnessDelegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        gHarness = app;
        app.setQuitsWhenLastWindowCloses(false);
        gW1 = new UXWindow();
        gW1.open((u8*)"scrparent", UXGeom.make((i32)40, (i32)40, (i32)400, (i32)300), new UXView());
        app.addWindow(gW1);
        gParentHwnd = ((UXWin32Driver* ?)gDriver).windowNative(gW1.handle);
        u8 args[64];
        args[0] = (u8)'/';
        args[1] = (u8)'p';
        args[2] = (u8)' ';
        u8 num[24];
        uxDec((u64)(i64)gParentHwnd, &num[0], (i32)24);
        i32 i = (i32)0;
        while (num[i] != (u8)0)
            {
            args[3 + i] = num[i];
            i = i + (i32)1;
            }
        args[3 + i] = (u8)0;
        gProc = spawnHost(&args[0], &gProc);
        app.everyTurn(&harnessTurn, (i32)30);
        return (i32)0;
        }
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc >= (i32)2 && argv[1] != (u8*)0 && argv[1][0] == (u8)'/')
        {
        return childMain(argc, argv);
        }
    GetModuleFileNameA((pointer)0, (pointer)&gExe[0], (i32)512);
    UXApplication* app = new UXApplication();
    UXWin32Driver* d = new UXWin32Driver();
    app.setDriver(d);
    app.setDelegate(new HarnessDelegate());
    app.run();
    return (i32)0;
    }
