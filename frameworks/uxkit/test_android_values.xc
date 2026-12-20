// test_android_values.xc — Android's native controls follow their models (the android-values gate).
// Once a native control exists, the app's changes to its model show in it on the next display: a
// check box, a slider, a progress bar and a popup.  A popup's new selection is not reported back
// as a pick (a Spinner reports programmatic selections too): its action does not fire.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXSlider.xc"
#import "UXProgressBar.xc"
#import "Progress.xc"
#import "UXPopUpButton.xc"
#import "UXTokenField.xc"
#import "UXTextView.xc"
#import "UXPasteboard.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_text_flags(i32 handle, i32 node);
extern void ux_and_test_screen_changed(i32 w, i32 h);
class SizeWatch : Object
    {
    i32 w;
    i32 h;
    i32 heard;
    void resized(Notification* n)
        {
        heard = heard + (i32)1;
        Number* nw = n.userInfo != (Map*)0 ? (Number* ?)n.userInfo.get(String.withCString((u8*)"width")) : (Number*)0;
        Number* nh = n.userInfo != (Map*)0 ? (Number* ?)n.userInfo.get(String.withCString((u8*)"height")) : (Number*)0;
        w = nw != (Number*)0 ? (i32)nw.asI64() : (i32)-1;
        h = nh != (Number*)0 ? (i32)nh.asI64() : (i32)-1;
        }
    }
SizeWatch* gSizeWatch;
extern i32 ux_and_test_native_value(i32 handle, i32 node);
extern i32 ux_and_test_focus(i32 handle, i32 node);
extern i32 ux_and_test_popup_count(i32 handle, i32 node);
extern i32 ux_and_test_control_text(i32 handle, i32 node, u8* out, i32 cap);
extern i32 ux_and_test_control_size(i32 handle, i32 node, i32* w, i32* h);

i32 gFails;
void ck(u8* what, bool ok)
    {
    if (ok)
        {
        Stdio.printf("  ok   %s\n", what);
        }
    else
        {
        Stdio.printf("  FAIL %s\n", what);
        gFails = gFails + (i32)1;
        }
    }
i32 gFired;
class Target : Object
    {
    void picked(UXControl* sender)
        {
        gFired = gFired + (i32)1;
        }
    }

UXWindow* gWin;
UXCheckbox* gCb;
UXSlider* gSl;
Progress* gProg;
UXProgressBar* gPg;
UXPopUpButton* gPop;
UXTokenField* gTo;
UXTextField* gSubj;
UXLabel* gLab;
UXButton* gBtn;
UXTextView* gTv;
Target* gT;

void finish(void)
    {
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void itemsSettled(void)
    {
    i32 h = gWin.handle;
    i32 n = ux_and_test_popup_count(h, (i32)gPop.index);
    Stdio.printf("  (native items after replacing them with two: %d, selected %d)\n", n, ux_and_test_native_value(h, (i32)gPop.index));
    ck((u8*)"items replaced after the first display reach the Spinner", n == (i32)2 && ux_and_test_native_value(h, (i32)gPop.index) == (i32)1);
    ck((u8*)"...without a pick reported", gFired == (i32)0);
    u8 lt[128];
    u8 bt[128];
    ux_and_test_control_text(h, (i32)gLab.index, &lt[(i32)0], (i32)128);
    ux_and_test_control_text(h, (i32)gBtn.index, &bt[(i32)0], (i32)128);
    Stdio.printf("  (label \"%s\", button \"%s\")\n", &lt[(i32)0], &bt[(i32)0]);
    ck((u8*)"a label's text set after it was made shows natively", String.withCString(&lt[(i32)0]).equals(String.withCString("The quarterly report")));
    ck((u8*)"...and a button's new title", String.withCString(&bt[(i32)0]).equals(String.withCString("Send, dave@example.com unencrypted")));
    i32 tw = (i32)0;
    i32 th = (i32)0;
    ux_and_test_control_size(h, (i32)gTv.index, &tw, &th);
    Stdio.printf("  (text view: native %dx%d)\n", tw, th);
    ck((u8*)"a control made with no size, given one, has it natively", tw == (i32)300 && th == (i32)120);
    // a window closed while the app still holds its views: changing them (a popover's labels after it
    // closed) neither shows nor ends the app
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Detail", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)200), c2);
    gApp.addWindow(w2);
    UXLabel* gone = new UXLabel();
    c2.addSubview(gone, UXGeom.make((i16)10, (i16)10, (i16)200, (i16)24));
    w2.displayAll();
    gApp.closeWindow(w2);
    UXLabel* late = new UXLabel();
    late.setText((u8*)"After the close");
    c2.addSubview(late, UXGeom.make((i16)10, (i16)40, (i16)200, (i16)24));
    gone.setText((u8*)"Changed after the close");
    w2.displayAll();
    w2.display();
    ck((u8*)"a closed window's views changed afterwards: nothing shows, and the app goes on", !w2.isOpen() && gWin.isOpen());
    // a token field's typed text, the focus then moved to another field: a token
    i32 f1 = ux_and_test_focus(h, (i32)gTo.entry.index);
    gTo.setEntry((u8*)"bob@example.net");
    i32 f2 = ux_and_test_focus(h, (i32)gSubj.index);
    Stdio.printf("  (focus taken: %d then %d; %d token(s), typed \"%s\")\n", f1, f2, gTo.tokenCount(), gTo.typedText());
    ck((u8*)"the focus leaving a token field makes what was typed a token", gTo.tokenCount() == (i32)1 && gTo.typedText()[0] == (u8)0);
    // a rotation without a restart (the manifest lists it as handled): the full-screen window follows the
    // new screen, and the app hears a resize with its new size
    i32 ow = (i32)0;
    i32 oh = (i32)0;
    gDriver.windowContentGeometry(gWin.handle, &ow, &oh);
    gSizeWatch = new SizeWatch();
    NotificationCenter.shared().addObserver((Object*)gSizeWatch, &gSizeWatch.resized, String.withCString(UXWindowDidResizeNotification), (Object*)0);
    ux_and_test_screen_changed(oh, ow);
    i32 nw = (i32)0;
    i32 nh = (i32)0;
    gDriver.windowContentGeometry(gWin.handle, &nw, &nh);
    Stdio.printf("  (rotated: %d x %d -> %d x %d; told %d x %d)\n", ow, oh, nw, nh, gSizeWatch.w, gSizeWatch.h);
    ck((u8*)"a rotation without a restart: the full-screen window takes the new size, and the app is told it",
       nw == oh && nh == ow && gSizeWatch.heard == (i32)1 && gSizeWatch.w == oh && gSizeWatch.h == ow);
    ux_and_test_screen_changed(ow, oh);
    gDriver.windowContentGeometry(gWin.handle, &nw, &nh);
    ck((u8*)"...and back", nw == ow && nh == oh && gSizeWatch.heard == (i32)2);
    // the clipboard: ClipboardManager's, both ways (before the night-mode switch below: Android lets an
    // app read the clipboard only while its window has the focus, which a configuration change takes away
    // for a moment)
    UXPasteboard.general().writeText((u8*)"x9-Bridge-Password");
    // clipboardText is optional on UXViewDriver (#1758): through its bound method.
    callback clipFn u8*(void) = &gDriver.clipboardText;
    u8* clip = (u8*)0;
    if (clipFn)
        clip = clipFn();
    ck((u8*)"UXPasteboard.general() is Android's clipboard: the text goes there and comes back",
       clip != (u8*)0 && String.withCString(clip).equals(String.withCString((u8*)"x9-Bridge-Password")));
    // the app's own appearance (UiModeManager on Android 12+): the app is dark, then the system's again
    // (setApplicationNightMode is the app's for good: it is put back to the system's before the end)
    gApp.setAppearance((i32)2);
    bool appDark = gApp.isDarkAppearance();
    gApp.setAppearance((i32)0);
    ck((u8*)"setAppearance(2): the app is dark; setAppearance(0): the system's again", appDark && gApp.appearance() == (i32)0);
    // a selectable label and a read-only field, set after they exist
    UXLabel* pwl = new UXLabel();
    pwl.setText((u8*)"x9-Bridge-Password");
    gWin.contentView.addSubview(pwl, UXGeom.make((i16)10, (i16)300, (i16)280, (i16)24));
    UXTextField* rof = new UXTextField();
    gWin.contentView.addSubview(rof, UXGeom.make((i16)10, (i16)330, (i16)280, (i16)40));
    gWin.displayAll();
    i32 roL0 = ux_and_test_text_flags(gWin.handle, (i32)pwl.index);
    i32 roF0 = ux_and_test_text_flags(gWin.handle, (i32)rof.index);
    pwl.setSelectable(true);
    rof.setEditable(false);
    gWin.displayAll();
    i32 roL1 = ux_and_test_text_flags(gWin.handle, (i32)pwl.index);
    i32 roF1 = ux_and_test_text_flags(gWin.handle, (i32)rof.index);
    rof.setEditable(true);
    gWin.displayAll();
    i32 roF2 = ux_and_test_text_flags(gWin.handle, (i32)rof.index);
    Stdio.printf("  (label %d -> %d; field %d -> %d -> %d)\n", roL0, roL1, roF0, roF1, roF2);
    ck((u8*)"setSelectable(true): the label's text selects; setEditable(false): the field is read-only, then editable again",
       roL0 == (i32)0 && roL1 == (i32)1 && (roF0 & (i32)2) != (i32)0 && roF1 == (i32)1 && (roF2 & (i32)2) != (i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: Android's native controls follow their models\n" : "FAIL: %d\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)500);
    }
void settled(void)
    {
    ck((u8*)"...and the new selection is not reported back as a pick", gFired == (i32)0);
    // the popup's items changed after it was first shown
    gPop.removeAllItems();
    gPop.addItem((u8*)"Never", (i32)0);
    gPop.addItem((u8*)"Always", (i32)1);
    gPop.selectItem((i32)1);
    // and a label's and a button's text, set after they were made
    gLab.setText((u8*)"The quarterly report");
    gBtn.setTitle((u8*)"Send, dave@example.com unencrypted");
    // and a text view made with no size, given one (a form laid out after its views were made)
    gTv.setFrame(UXGeom.make((i16)20, (i16)360, (i16)300, (i16)120));
    gWin.displayAll();
    ux_and_test_call_later((pointer)&itemsSettled, (i32)1200);
    }
void changed(void)
    {
    i32 h = gWin.handle;
    ck((u8*)"the app checking the box checks the CheckBox", ux_and_test_native_value(h, (i32)gCb.index) == (i32)1);
    ck((u8*)"the app moving the slider moves the SeekBar", ux_and_test_native_value(h, (i32)gSl.index) == (i32)70);
    ck((u8*)"progress advancing advances the ProgressBar", ux_and_test_native_value(h, (i32)gPg.index) == (i32)750);
    ck((u8*)"the app selecting an item selects it in the Spinner", ux_and_test_native_value(h, (i32)gPop.index) == (i32)2);
    ux_and_test_call_later((pointer)&settled, (i32)1200);
    }
void start(void)
    {
    i32 h = gWin.handle;
    ck((u8*)"the controls start at their models' values", ux_and_test_native_value(h, (i32)gCb.index) == (i32)0 &&
                                                          ux_and_test_native_value(h, (i32)gSl.index) == (i32)20 &&
                                                          ux_and_test_native_value(h, (i32)gPg.index) == (i32)250 &&
                                                          ux_and_test_native_value(h, (i32)gPop.index) == (i32)0);
    gFired = (i32)0;
    gCb.setChecked(true);
    gSl.setValue((i32)70);
    gProg.setCompletedUnitCount((i64)((i32)3));
    gPop.selectItem((i32)2);
    gWin.displayAll();
    ux_and_test_call_later((pointer)&changed, (i32)500);
    }
void testBody(void)
    {
    gFails = (i32)0;
    gFired = (i32)0;
    ux_and_test_watchdog((i32)60000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    // the driver reads the system's languages at boot (LocaleList)
    Array<String>* langs = UXStrings.preferredLanguages();
    Stdio.printf("  (languages: %s)\n", gUXSystemLanguages != (String*)0 ? gUXSystemLanguages.cString() : (u8*)"none");
    ck("the system's languages, read at boot", gUXSystemLanguages != (String*)0 && langs.count() > (u32)0 && ((String*)langs.get(0)).byteLength() >= (u32)2);
    gWin = new UXWindow();
    UXView* root = new UXView();
    gWin.open((u8*)"values", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), root);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    Stdio.printf("  (appearance: %s)\n", app.isDarkAppearance() ? (u8*)"dark" : (u8*)"light"); // the system's night mode
    app.addWindow(gWin);
    gT = new Target();
    gCb = new UXCheckbox();
    gCb.setTitle((u8*)"Wrap");
    root.addSubview(gCb, UXGeom.make((i16)20, (i16)80, (i16)200, (i16)40));
    gSl = new UXSlider();
    gSl.setRange((i32)0, (i32)100);
    gSl.setValue((i32)20);
    root.addSubview(gSl, UXGeom.make((i16)20, (i16)130, (i16)240, (i16)40));
    gProg = new Progress();
    gProg.setTotalUnitCount((i64)((i32)4));
    gProg.setCompletedUnitCount((i64)((i32)1));
    gPg = new UXProgressBar();
    gPg.setProgress(gProg);
    root.addSubview(gPg, UXGeom.make((i16)20, (i16)180, (i16)240, (i16)20));
    gPop = new UXPopUpButton();
    gPop.addItem((u8*)"One", (i32)1);
    gPop.addItem((u8*)"Two", (i32)2);
    gPop.addItem((u8*)"Three", (i32)3);
    gPop.selectItem((i32)0);
    gPop.setAction(&gT.picked);
    root.addSubview(gPop, UXGeom.make((i16)20, (i16)210, (i16)200, (i16)48));
    gTo = new UXTokenField();
    root.addSubview(gTo, UXGeom.make((i16)20, (i16)500, (i16)300, (i16)40));
    gSubj = new UXTextField();
    root.addSubview(gSubj, UXGeom.make((i16)20, (i16)550, (i16)300, (i16)40));
    gLab = new UXLabel();
    gLab.setText((u8*)"Loading...");
    root.addSubview(gLab, UXGeom.make((i16)20, (i16)270, (i16)300, (i16)24));
    gBtn = new UXButton();
    gBtn.setTitle((u8*)"Send");
    root.addSubview(gBtn, UXGeom.make((i16)20, (i16)300, (i16)300, (i16)48));
    gTv = new UXTextView();
    root.addSubview(gTv, UXGeom.make((i16)20, (i16)360, (i16)0, (i16)0));
    gWin.displayAll();
    ux_and_test_call_later((pointer)&start, (i32)1500);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
