// test_web_toolbar_live.xc — an inline UXToolbar and a UXFormatBar in the browser, driven by real clicks
// (run_web_toolbar_live.sh, tools/web_toolbar_live.html).  The app runs in the page's worker run loop and
// prints a STEP line for each click; the page plays the user with real mousedown and mouseup events on
// the canvas, so the web driver follows each press as a person's: the release reaches the bar only
// through trackMouse.  Checked: a click on the toolbar's first item (tag 0) and on a later one each
// fire the action once with that item's tag, inside a plain view inside a form view; a click on the
// format bar's Bold performs it once.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXToolbar.xc"
#import "UXTextView.xc"
#import "UXFormatBar.xc"
#import "UXGeometry.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

// a format bar that counts what its buttons perform
class CountingBar : UXFormatBar
    {
    i32 performed;
    i32 lastCmd;
    void perform(i32 cmd)
        {
        performed = performed + (i32)1;
        lastCmd = cmd;
        super.perform(cmd);
        }
    }

class Steps : Object
    {
    UXToolbar* tb;
    CountingBar* fb;
    i32 fired;
    i32 lastTag;
    i32 step;
    i32 waited;
    void onTool(UXControl* c)
        {
        fired = fired + (i32)1;
        lastTag = tb.clickedTag();
        }
    // a click at the centre of toolbar item i, in the canvas's coordinates
    void clickItem(i32 s, i32 i)
        {
        step = s;
        waited = (i32)0;
        UXRect a = tb.absoluteFrame();
        UXToolbarItem* it = tb.itemAt(i);
        Stdio.printf("STEP click %d %d\n", (i32)a.x + (i32)it.x + (i32)it.w / (i32)2, (i32)a.y + (i32)a.h / (i32)2);
        }
    void tick(void)
        {
        waited = waited + (i32)1;
        if (step == (i32)1 && (fired > (i32)0 || waited > (i32)60))
            {
            ck(fired == (i32)1 && lastTag == (i32)0, "a real click on the inline toolbar's first item (tag 0) fires it once, with tag 0");
            self.clickItem((i32)2, (i32)2);
            }
        else if (step == (i32)2 && (fired > (i32)1 || waited > (i32)60))
            {
            ck(fired == (i32)2 && lastTag == (i32)7, "...a real click on a later item fires it once more, with its tag");
            tb.setItemEnabled((i32)3, false); // Table, item 1: greyed out
            self.clickItem((i32)20, (i32)1);
            }
        else if (step == (i32)20 && (fired > (i32)2 || waited > (i32)40))
            {
            ck(fired == (i32)2 && lastTag == (i32)7, "a real click on an item greyed out with setItemEnabled fires nothing");
            tb.setItemEnabled((i32)3, true);
            step = (i32)3;
            waited = (i32)0;
            UXRect a = fb.absoluteFrame();
            UXFormatButton* b = fb.buttonFor((i32)UX_FMT_CMD_BOLD);
            Stdio.printf("STEP click %d %d\n", (i32)a.x + (i32)b.x + (i32)b.w / (i32)2, (i32)a.y + (i32)a.h / (i32)2);
            }
        else if (step == (i32)3 && (fb.performed > (i32)0 || waited > (i32)60))
            {
            ck(fb.performed == (i32)1 && fb.lastCmd == (i32)UX_FMT_CMD_BOLD, "a real click on the format bar's Bold performs it once");
            step = (i32)100;
            Stdio.printf(gFails == (i32)0 ? "PASS: an inline toolbar and a format bar answer real clicks (web)\n" : "FAIL: %d check(s)\n", gFails);
            }
        }
    }

class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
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
    UXWindow* win = new UXWindow();
    win.open((u8*)"Toolbar", UXGeom.make((i16)0, (i16)0, (i16)640, (i16)320), new UXView());
    app.addWindow(win);
    Steps* st = new Steps();
    UXView* form = new UXView();
    win.contentView.addSubview(form, UXGeom.make((i16)10, (i16)100, (i16)600, (i16)200));
    UXView* row = new UXView();
    form.addSubview(row, UXGeom.make((i16)8, (i16)72, (i16)400, (i16)26)); // the toolbar's top: canvas y 172
    st.tb = new UXToolbar();
    st.tb.setInline(true);
    st.tb.allowItem((u8*)"sheet", (u8*)"Spreadsheet", (u8*)"table", (i32)0, (i16)0);
    st.tb.allowItem((u8*)"table", (u8*)"Table", (u8*)"table", (i32)3, (i16)0);
    st.tb.allowItem((u8*)"chart", (u8*)"Chart", (u8*)"chart", (i32)7, (i16)0);
    st.tb.setDefaultItems((u8*)"sheet,table,chart,flex");
    st.tb.setAction(&st.onTool);
    row.addSubview(st.tb, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)26));
    UXTextView* tv = new UXTextView();
    form.addSubview(tv, UXGeom.make((i16)8, (i16)140, (i16)400, (i16)50));
    tv.setText((u8*)"hello world");
    st.fb = new CountingBar();
    form.addSubview(st.fb, UXGeom.make((i16)8, (i16)104, (i16)590, (i16)UX_FMT_HEIGHT));
    st.fb.setTarget(tv);
    win.tree.finalise();
    win.displayAll();
    st.clickItem((i32)1, (i32)0);
    gSteps = st;
    app.everyTurn(&stepTurn, (i32)50);
    app.setDelegate(new Starter());
    app.run();
    }
