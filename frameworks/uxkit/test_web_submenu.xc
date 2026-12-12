// test_web_submenu.xc — submenus on the web (UXMenu.addSubmenu), in headless Chrome's worker run loop
// (run_web_submenu.sh; tools/web_submenu.html plays the user): Message ▸ Snooze ▸ (with a second level,
// More ▸) and Remind Me ▸ in the page's menu bar, and a context menu with a submenu.  The page checks
// the nesting it drew (each submenu's entries in a drop of its own, the item marked as having a popup),
// a disabled nested item, and a submenu with nothing enabled shown disabled; it clicks a nested item, a
// second-level one and the item after the submenus, and opens the context menu's submenu and picks in
// it; the app checks each fired the right item.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

i32 gFails;
void ck(bool ok, u8* what)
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
u8 gFired[512];
i32 gFiredLen;
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        return (i32)0;
        }
    }
class Steps : Object
    {
    i32 step;
    i32 waited;
    UXWindow* win;
    UXMenu* ctx;
    void fired(UXMenuItem* s)
        {
        i32 i = (i32)0;
        if (gFiredLen > (i32)0 && gFiredLen < (i32)500)
            {
            gFired[gFiredLen] = (u8)'|';
            gFiredLen = gFiredLen + (i32)1;
            }
        while (s.title[i] != (u8)0 && gFiredLen < (i32)500)
            {
            gFired[gFiredLen] = s.title[i];
            gFiredLen = gFiredLen + (i32)1;
            i = i + (i32)1;
            }
        gFired[gFiredLen] = (u8)0;
        }
    void tick(void)
        {
        waited = waited + (i32)1;
        if (waited > (i32)100)
            {
            Stdio.printf("FAIL: step %d timed out (fired: %s)\n", step, &gFired[0]);
            step = (i32)100;
            gApp.stop();
            return;
            }
        if (step == (i32)1 && same(&gFired[0], (u8*)"Next Week|Custom|Archive"))
            {
            ck(true, (u8*)"the menu bar's clicks fired Next Week, Custom (a second level) and Archive (after the submenus)");
            gFiredLen = (i32)0;
            gFired[0] = (u8)0;
            ctx.popUp(win.handle, (i32)40, (i32)40);
            step = (i32)2;
            waited = (i32)0;
            Stdio.printf("STEP ctx\n");
            }
        else if (step == (i32)2 && same(&gFired[0], (u8*)"in 3 Days"))
            {
            ck(true, (u8*)"the context menu's nested pick fired in 3 Days");
            Stdio.printf(gFails == (i32)0 ? "PASS: submenus (web)\n" : "FAIL: %d check(s)\n", gFails);
            step = (i32)100;
            gApp.stop();
            }
        }
    }
Steps* gSteps;
void stepTurn(void)
    {
    if (gSteps != (Steps*)0 && gSteps.step < (i32)100)
        {
        gSteps.tick();
        }
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    Steps* st = new Steps();
    gFiredLen = (i32)0;
    gFired[0] = (u8)0;
    UXMenuBar* bar = new UXMenuBar();
    UXMenu* message = bar.addMenu((u8*)"Message");
    message.addItem((u8*)"Mark Read", &st.fired);
    UXMenu* snooze = message.addSubmenu((u8*)"Snooze");
    snooze.addItem((u8*)"Later Today", &st.fired);
    snooze.addItem((u8*)"Tomorrow Morning", &st.fired);
    UXMenuItem* weekend = snooze.addItem((u8*)"the Weekend", &st.fired);
    weekend.enabled = false;
    snooze.addSeparator();
    UXMenu* more = snooze.addSubmenu((u8*)"More");
    more.addItem((u8*)"Custom", &st.fired);
    snooze.addItem((u8*)"Next Week", &st.fired);
    UXMenu* remind = message.addSubmenu((u8*)"Remind Me");
    UXMenuItem* threeDays = remind.addItem((u8*)"3 Days", &st.fired);
    UXMenuItem* aWeek = remind.addItem((u8*)"a Week", &st.fired);
    message.addItem((u8*)"Archive", &st.fired);
    app.setMenuBar(bar);
    // nothing enabled in Remind Me: its item shows disabled
    bar.setItemEnabled(threeDays, false);
    bar.setItemEnabled(aWeek, false);
    UXWindow* win = new UXWindow();
    win.open((u8*)"Submenus", UXGeom.make((i16)0, (i16)0, (i16)640, (i16)480), new UXView());
    app.addWindow(win);
    st.win = win;
    st.ctx = new UXMenu();
    st.ctx.addItem((u8*)"Flag", &st.fired);
    UXMenu* later = st.ctx.addSubmenu((u8*)"Remind Me");
    later.addItem((u8*)"Tomorrow", &st.fired);
    later.addItem((u8*)"in 3 Days", &st.fired);
    st.ctx.addItem((u8*)"Delete", &st.fired);
    win.displayAll();
    st.step = (i32)1;
    Stdio.printf("STEP bar\n");
    gSteps = st;
    app.everyTurn(&stepTurn, (i32)50);
    app.setDelegate(new Starter());
    app.run();
    }
