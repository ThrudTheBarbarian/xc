// test_win32_enabled.xc — enabled/disabled controls on Win32.
//
// A disabled control does not fire even when clicked squarely — UXControl.mouseDown checks
// isEnabled, the same neutral rule on every backend, riding on the driver's shadow-tree enabled
// state.  Click the button's CENTRE three times: enabled (fires), disabled (a real hit, ignored),
// enabled again (fires).  The count goes 1 -> 1 -> 2, so the disabled hit was dropped.
// Then views set disabled or hidden BEFORE they are in a tree (a text field, a button): the state is
// kept, read back, and applied on attach, and the disabled button drops a real hit there too.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGeometry.xc"

UXWindow* gWin;
UXButton* gBtn;
i32 gFired;

void clickView(UXView* v)
    {
    UXRect r = v.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventMouseDown;
    e.x = (i16)(r.x + r.w / (i16)2);
    e.y = (i16)(r.y + r.h / (i16)2);
    gWin.dispatchMouse(e);
    }
void clickBtn(void)
    {
    UXRect r = gBtn.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventMouseDown;
    e.x = (i16)(r.x + r.w / (i16)2);
    e.y = (i16)(r.y + r.h / (i16)2);
    gWin.dispatchMouse(e);
    }

class Controller : Object<UXApplicationDelegate>
    {
    void onClick(UXControl* c)
        {
        gFired = gFired + (i32)1;
        }

    i32 applicationDidStart(UXApplication* app)
        {
        gWin = new UXWindow();
        UXView* content = new UXView();
        gBtn = new UXButton();
        gBtn.setTitle((u8*)"Go");
        gBtn.setAction(&self.onClick);
        gWin.open((u8*)"En", UXGeom.make((i16)80, (i16)80, (i16)200, (i16)90), content);
        content.addSubview(gBtn, UXGeom.make((i16)10, (i16)10, (i16)60, (i16)20));
        app.addWindow(gWin);

        clickBtn();
        Stdio.printf("enabled  click -> fired=%d\n", gFired); // 1
        gBtn.setEnabled(false);
        clickBtn();
        Stdio.printf("disabled click -> fired=%d\n", gFired); // still 1
        gBtn.setEnabled(true);
        clickBtn();
        Stdio.printf("enabled  click -> fired=%d\n", gFired); // 2

        Stdio.printf(gFired == (i32)2 ? "PASS: a disabled control drops a real hit\n" : "FAIL\n");

        // set up before attach: no tree yet, so the state is kept until addSubview
        UXTextField* tf = new UXTextField();
        tf.setEnabled(false);
        UXButton* late = new UXButton();
        late.setTitle((u8*)"Late");
        late.setAction(&self.onClick);
        late.setEnabled(false);
        UXTextField* hid = new UXTextField();
        hid.setHidden(true);
        Stdio.printf("before attach: field enabled=%d, button enabled=%d, hidden field hidden=%d\n",
                     tf.isEnabled() ? 1 : 0, late.isEnabled() ? 1 : 0, hid.isHidden() ? 1 : 0); // 0 0 1
        content.addSubview(tf, UXGeom.make((i16)10, (i16)36, (i16)80, (i16)20));
        content.addSubview(late, UXGeom.make((i16)100, (i16)10, (i16)60, (i16)20));
        content.addSubview(hid, UXGeom.make((i16)100, (i16)36, (i16)80, (i16)20));
        Stdio.printf("after attach:  field enabled=%d, button enabled=%d, hidden field hidden=%d\n",
                     tf.isEnabled() ? 1 : 0, late.isEnabled() ? 1 : 0, hid.isHidden() ? 1 : 0); // 0 0 1
        i32 was = gFired;
        clickView(late);
        i32 afterDisabled = gFired - was;
        late.setEnabled(true);
        clickView(late);
        i32 afterEnabled = gFired - was;
        Stdio.printf("late button: fired=%d after a disabled click, %d after an enabled one\n", afterDisabled, afterEnabled); // 0 1
        bool ok = !tf.isEnabled() && hid.isHidden() && afterDisabled == (i32)0 && afterEnabled == (i32)1;
        Stdio.printf(ok ? "PASS: state set before attach is kept and applied on attach\n" : "FAIL: state set before attach\n");
        app.stop();
        return (i32)0;
        }
    }

    void
    main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(new Controller());
    app.run();
    }
