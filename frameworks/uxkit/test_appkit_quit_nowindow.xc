// test_appkit_quit_nowindow.xc — an app that stays with no window (setQuitsWhenLastWindowCloses(false)) still ends
// when told to, in [NSApp run] (run_appkit_quit.sh runs it once per way, each against a time limit):
//   UX_QUIT_WAY=cmdq     Cmd-Q, through a menu item whose role is "quit"
//   UX_QUIT_WAY=quit     app.quit(0) with a window open
//   UX_QUIT_WAY=nowin    the last window closed (the app goes on), then app.quit(0)
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXMenu.xc"
#import <PlatformCore.xc>
void ux_ak_test_after(i32 ms, pointer fn);
i32 ux_ak_test_menu_press(i32 key, i32 cmd, i32 shift);
i32 ux_ak_test_should_close(i32 handle);

UXWindow* gWin;
String* gWay;
void picked(UXMenuItem* m)
    {
    }
void quitNow(void)
    {
    Stdio.printf("way: app.quit(0)\n");
    gApp.quit((i32)0);
    }
void pressCmdQ(void)
    {
    Stdio.printf("way: Cmd-Q\n");
    ux_ak_test_menu_press((i32)81, (i32)1, (i32)0); // Q
    }
void closeLast(void)
    {
    ux_ak_test_should_close(gWin.handle);
    ux_ak_test_after((i32)800, (pointer)&afterClose);
    }
void afterClose(void)
    {
    Stdio.printf("after the last window: open %d, running %d\n", gWin.isOpen() ? (i32)1 : (i32)0, gApp.isRunning() ? (i32)1 : (i32)0);
    quitNow();
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXMenuBar* bar = new UXMenuBar();
        UXMenu* m = bar.addMenu((u8*)"Mail");
        m.addItem((u8*)"Quit Mail", &picked).setRole((u8*)"quit");
        bar.install(app.screenW);
        app.menuBar = bar;
        gWin = new UXWindow();
        gWin.open((u8*)"Mail", UXGeom.make((i16)80, (i16)80, (i16)300, (i16)200), new UXView());
        app.addWindow(gWin);
        gWin.displayAll();
        if (gWay.equals(String.withCString((u8*)"cmdq")))
            {
            ux_ak_test_after((i32)800, (pointer)&pressCmdQ);
            }
        else if (gWay.equals(String.withCString((u8*)"nowin")))
            {
            ux_ak_test_after((i32)800, (pointer)&closeLast);
            }
        else
            {
            ux_ak_test_after((i32)800, (pointer)&quitNow);
            }
        return (i32)0;
        }
    }
void main(void)
    {
    gWay = Platform.env(String.withCString((u8*)"UX_QUIT_WAY"));
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    app.setQuitsWhenLastWindowCloses(false);
    Starter* s = new Starter();
    app.setDelegate(s);
    i32 rc = app.run();
    Stdio.printf("ENDED: run returned %d\n", rc);
    }
