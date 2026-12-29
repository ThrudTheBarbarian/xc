// test_x11hack.xc — the X11 xscreensaver hack host (UXScreenSaverHost on Linux/X11), one binary that
// plays both parts: the harness makes a parent X11 window (what xscreensaver owns) and starts the
// host with XSCREENSAVER_WINDOW set to it (or with -window-id <id>), the host draws the screensaver
// content into that window through UXScreenSaverHost, and the harness reads the pixels back, resizes
// the window and checks the host follows, then destroys or unmaps the window and checks the host
// exits 0.  Needs a display (Xvfb in the gate) and libUXGtk.so with libUXX11.c in it.
//   sh run_screensaver.sh x11
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXView.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXScreenSaver.xc"
u8* getenv(u8* name);
i32 setenv(u8* name, u8* value, i32 overwrite);
i32 fork(void);
i32 execv(u8* path, u8** argv);
i32 waitpid(i32 pid, i32* status, i32 options);
i32 usleep(u32 usec);
i32 _exit(i32 code);

// The parent window's Xlib side (libUXX11.c).
pointer ux_x11_parent_create(i32 w, i32 h, u64* id);
void ux_x11_parent_resize(pointer ph, i32 w, i32 h);
void ux_x11_parent_unmap(pointer ph);
void ux_x11_parent_destroy(pointer ph);
i32 ux_x11_parent_pixel(pointer ph, i32 x, i32 y, u32* out);

#define PIXEL_R 10
#define PIXEL_G 20
#define PIXEL_B 30
#define PIXEL ((PIXEL_R << 16) | (PIXEL_G << 8) | PIXEL_B)

class PaintView : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)PIXEL_R, (i32)PIXEL_G, (i32)PIXEL_B);
        }
    }

// The id as decimal digits in buf (at least 24 bytes).
void decId(u64 id, u8* buf)
    {
    u8 tmp[24];
    u32 n = 0;
    u64 v = id;
    if (v == 0)
        {
        tmp[n] = (u8)'0';
        n = 1;
        }
    while (v != 0 && n < 23)
        {
        tmp[n] = (u8)('0' + (v % 10));
        v = v / 10;
        n = n + 1;
        }
    for (u32 i = 0; i < n; i++)
        buf[i] = tmp[n - 1 - i];
    buf[n] = (u8)0;
    }

i32 childMain(i32 argc, u8** argv)
    {
    UXApplication* app = new UXApplication();
    UXScreenSaverHost* host = UXScreenSaverHost.parse(argc, argv);
    if (host == (UXScreenSaverHost*)0)
        {
        Stdio.printf("FAIL: parse found no host\n");
        return (i32)2;
        }
    if (host.mode() != (i32)UX_HOST_SHOW || host.parentWindow() == (pointer)0)
        {
        Stdio.printf("FAIL: mode %d parent %lx\n", host.mode(), (u64)host.parentWindow());
        return (i32)2;
        }
    host.setContentView(block make UXView* (i32 display) { return new PaintView(); });
    return host.run(app);
    }

i32 gFails;
i32 gChecks;

void ck(bool ok, u8* what)
    {
    gChecks = gChecks + (i32)1;
    if (!ok)
        {
        gFails = gFails + (i32)1;
        Stdio.printf("FAIL: %s\n", what);
        }
    }

// Starts the host: argv = {path, "child"} with XSCREENSAVER_WINDOW, or {path, "-window-id", id}.
i32 spawnHost(u8* path, u8* idstr, bool standalone)
    {
    i32 pid = fork();
    if (pid != (i32)0)
        {
        return pid;
        }
    u8* cargv[4];
    cargv[0] = path;
    if (standalone)
        {
        cargv[1] = (u8*)"-window-id";
        cargv[2] = idstr;
        cargv[3] = (u8*)0;
        setenv((u8*)"XSCREENSAVER_WINDOW", (u8*)"", (i32)1);
        }
    else
        {
        cargv[1] = (u8*)"child";
        cargv[2] = (u8*)0;
        cargv[3] = (u8*)0;
        setenv((u8*)"XSCREENSAVER_WINDOW", idstr, (i32)1);
        }
    execv(path, (u8**)&cargv[0]);
    _exit((i32)127);
    return (i32)0;
    }

// Waits up to ms for the pixel to be the content colour.
bool waitPixel(pointer ph, i32 x, i32 y, i32 ms)
    {
    i32 waited = 0;
    while (waited <= ms)
        {
        u32 v = 0;
        if (ux_x11_parent_pixel(ph, x, y, &v) && v == PIXEL)
            {
            return true;
            }
        usleep((u32)20000);
        waited = waited + 20;
        }
    return false;
    }

// Waits up to ms for the host to exit with code 0.
bool waitExit(i32 pid, i32 ms)
    {
    i32 waited = 0;
    while (waited <= ms)
        {
        i32 st = 0;
        i32 r = waitpid(pid, &st, (i32)1); // WNOHANG
        if (r == pid)
            {
            return ((st >> 8) & 255) == 0;
            }
        usleep((u32)20000);
        waited = waited + 20;
        }
    return false;
    }

// One run: parent w x h, host draws, resize to w2 x h2, then end (destroy or unmap) and exit.
void runCase(u8* path, u8* label, i32 w, i32 h, i32 w2, i32 h2, bool standalone, bool unmapEnd)
    {
    pointer ph = (pointer)0;
    u64 id = 0;
    ph = ux_x11_parent_create(w, h, &id);
    if (ph == (pointer)0)
        {
        Stdio.printf("FAIL: %s cannot create the parent window\n", label);
        gFails = gFails + (i32)1;
        return;
        }
    u8 idbuf[24];
    decId(id, &idbuf[0]);
    i32 pid = spawnHost(path, &idbuf[0], standalone);
    if (pid <= (i32)0)
        {
        Stdio.printf("FAIL: %s cannot start the host\n", label);
        gFails = gFails + (i32)1;
        ux_x11_parent_destroy(ph);
        return;
        }
    ck(waitPixel(ph, w / 2, h / 2, 10000), "the host draws the content colour");
    // Resize the parent: the host follows it.
    ux_x11_parent_resize(ph, w2, h2);
    ck(waitPixel(ph, w2 - 8, h2 - 8, 5000), "the host follows the parent's resize");
    u32 v = 0;
    i32 ok = ux_x11_parent_pixel(ph, 2, 2, &v);
    ck(ok && v == PIXEL, "the resized window is still drawn at its top left");
    // End it: destroy or unmap; the host must exit 0.
    if (unmapEnd)
        {
        ux_x11_parent_unmap(ph);
        }
    else
        {
        ux_x11_parent_destroy(ph);
        ph = (pointer)0;
        }
    ck(waitExit(pid, 5000), "the host exits 0 when its window is destroyed or unmapped");
    if (ph != (pointer)0)
        {
        ux_x11_parent_destroy(ph);
        }
    Stdio.printf("  (%s)\n", label);
    }

i32 main(i32 argc, u8** argv)
    {
    u8* child = getenv((u8*)"UX_X11_TEST_CHILD");
    if (child != (u8*)0 && child[0] == (u8)'1')
        {
        return childMain(argc, argv);
        }
    if (argc < 1 || argv[0] == (u8*)0)
        {
        Stdio.printf("usage: test_x11hack\n");
        return (i32)2;
        }
    setenv((u8*)"UX_X11_TEST_CHILD", (u8*)"1", (i32)1);
    runCase(argv[0], (u8*)"XSCREENSAVER_WINDOW, destroyed", (i32)200, (i32)120, (i32)320, (i32)220, false, false);
    runCase(argv[0], (u8*)"XSCREENSAVER_WINDOW, unmapped", (i32)160, (i32)100, (i32)240, (i32)180, false, true);
    runCase(argv[0], (u8*)"-window-id, destroyed", (i32)180, (i32)140, (i32)260, (i32)200, true, false);
    Stdio.printf("%s: %d checks, %d failed (x11 hack)\n", gFails == (i32)0 ? "PASS" : "FAIL", gChecks, gFails);
    return gFails == (i32)0 ? (i32)0 : (i32)1;
    }
