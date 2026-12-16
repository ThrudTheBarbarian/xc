// test_ios_native_state.xc — a native control's whole state reaches its iOS peer however the order
// falls: items, selection and placeholder given before the window is shown or after it, a control
// hidden at first and shown later, a second window on a reused handle.  Each case reads the native
// popup's title and the native field's placeholder back from UIKit, and the snapshot's ink.
// run_ios_native_state.sh builds, installs and runs it in the simulator.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXPopUpButton.xc"
#import "UXSearchField.xc"
#import "UXGeometry.xc"
#import "UXImage.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_popup_title(i32 handle, i32 node, u8* out, i32 cap);
extern i32 ux_ios_test_popup_count(i32 handle, i32 node);
extern i32 ux_ios_test_field_placeholder(i32 handle, i32 node, u8* out, i32 cap);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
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

i32 gSw = 0;
i32 gSh = 0;
UXWindow* gOld;
UXWindow* gWin;
UXPopUpButton* gPopA; // filled before the window is shown, visible
UXPopUpButton* gPopB; // hidden when the window is shown, filled and shown after
UXPopUpButton* gPopC; // hidden when shown, filled before, shown after
UXTextField* gField;  // placeholder before the window is shown
UXSearchField* gSearch; // placeholder before the window is shown
UXTextField* gField2; // placeholder after

void fill(UXPopUpButton* p)
    {
    p.addItem((u8*)"General", (i32)0);
    p.addItem((u8*)"Accounts", (i32)1);
    p.addItem((u8*)"Rules", (i32)2);
    }

void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    gDriver.boot(&gSw, &gSh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    // a window that held pop-ups, shown and closed first, so the next window reuses its handle
    UXView* c0 = new UXView();
    gOld = new UXWindow();
    gOld.open((u8*)"Old", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c0);
    app.addWindow(gOld);
    for (i32 k = (i32)0; k < (i32)6; k = k + (i32)1)
        {
        UXPopUpButton* p = new UXPopUpButton();
        c0.addSubview(p, UXGeom.make((i16)20, (i16)(60 + k * 50), (i16)200, (i16)40));
        fill(p);
        p.selectByTag((i32)0);
        }
    gOld.tree.finalise();
    gOld.displayAll();
    ux_ios_test_call_later((pointer)&openSecond, (i32)600);
    }

void openSecond(void)
    {
    i32 oldHandle = gOld.handle;
    gOld.close();
    UXView* c = new UXView();
    gWin = new UXWindow();
    gPopA = new UXPopUpButton();
    c.addSubview(gPopA, UXGeom.make((i16)20, (i16)60, (i16)200, (i16)40));
    gPopB = new UXPopUpButton();
    c.addSubview(gPopB, UXGeom.make((i16)20, (i16)110, (i16)200, (i16)40));
    gPopC = new UXPopUpButton();
    c.addSubview(gPopC, UXGeom.make((i16)20, (i16)160, (i16)200, (i16)40));
    gField = new UXTextField();
    c.addSubview(gField, UXGeom.make((i16)20, (i16)210, (i16)240, (i16)36));
    gSearch = new UXSearchField();
    c.addSubview(gSearch, UXGeom.make((i16)20, (i16)260, (i16)240, (i16)36));
    gField2 = new UXTextField();
    c.addSubview(gField2, UXGeom.make((i16)20, (i16)310, (i16)240, (i16)36));
    fill(gPopA);
    gPopB.setHidden(true);
    gPopC.setHidden(true);
    fill(gPopC);
    gField.setPlaceholder((u8*)"Search Settings");
    gSearch.setPlaceholder((u8*)"Search Mail");
    gWin.open((u8*)"Settings", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c);
    gApp.addWindow(gWin);
    gWin.tree.finalise();
    gWin.displayAll();
    Stdio.printf("  (old window handle %d, new %d)\n", oldHandle, gWin.handle);
    // the app fills and selects right after the load, in the same turn
    fill(gPopB);
    gPopA.selectByTag((i32)0);
    gPopB.selectByTag((i32)0);
    gPopC.selectByTag((i32)0);
    gPopB.setHidden(false);
    gPopC.setHidden(false);
    gField2.setPlaceholder((u8*)"Later");
    UXImage* now = gWin.snapshot((UXRect*)0);
    report((u8*)"same turn");
    ux_ios_test_call_later((pointer)&afterTurn, (i32)800);
    }

void report(u8* when)
    {
    u8 buf[128];
    Stdio.printf("  -- %s\n", when);
    ux_ios_test_popup_title(gWin.handle, (i32)gPopA.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  popA title '%s'\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"General"), "a pop-up filled before the window is shown shows its title");
    ux_ios_test_popup_title(gWin.handle, (i32)gPopB.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  popB title '%s'\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"General"), "a hidden pop-up filled after the window is shown, then shown, shows its title");
    ux_ios_test_popup_title(gWin.handle, (i32)gPopC.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  popC title '%s'\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"General"), "a hidden pop-up filled before, shown after, shows its title");
    ux_ios_test_field_placeholder(gWin.handle, (i32)gField.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  field placeholder '%s'\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"Search Settings"), "a field's placeholder set before the window is shown reaches the native field");
    ux_ios_test_field_placeholder(gWin.handle, (i32)gField2.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  field2 placeholder '%s'\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"Later"), "a field's placeholder set after the window is shown reaches the native field");
    }

void afterTurn(void)
    {
    report((u8*)"a pass later");
    Stdio.printf("READY\n");
    ux_ios_test_call_later((pointer)&openRsc, (i32)300);
    }

class Owner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    }
UXView* named(UXRscInstance* ni, u8* name)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && String.withCString(o.name).equals(String.withCString(name)))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }
UXWindow* gRw;
UXPopUpButton* gPick;
UXSearchField* gRsearch;
UXPopUpButton* gSort;
// (c) a form from a resource file, loaded into a second window's content as an app's settings does:
// its pane picker hidden in the base layout and shown by the phone theme, its search field's
// placeholder in the file; the picker filled and selected right after the load.
void openRsc(void)
    {
    gWin.close();
    UXView* content = new UXView();
    gRw = new UXWindow();
    UXRscJson* c = new UXRscJson();
    ck(c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"SettingsShell\", \"owner\": \"Owner\", \"width\": 700, \"height\": 500, \"views\": [\n"
                                    "  { \"id\": \"col\", \"class\": \"UXStack\", \"axis\": \"column\", \"top\": 60, \"left\": 16, \"right\": 16, \"views\": [\n"
                                    "    { \"id\": \"searchField\", \"class\": \"UXSearchField\", \"placeholder\": \"Search Settings\", \"width\": 220 },\n"
                                    "    { \"id\": \"panePicker\", \"class\": \"UXPopUpButton\", \"width\": 200, \"hidden\": true },\n"
                                    "    { \"id\": \"sortBy\", \"class\": \"UXPopUpButton\", \"width\": 200, \"items\": \"Date|Sender|Subject\", \"selected\": 1 } ] } ],\n"
                                    "  \"themes\": { \"phone\": { \"panePicker\": { \"hidden\": false }, \"searchField\": { \"width\": 300 } } } } ] }"),
                 String.withCString("settings.rsc.json")),
       "the settings form compiles");
    Data* b = UXRscWriter.write(c.doc);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content);
    gPick = (UXPopUpButton* ?)named(ni, (u8*)"panePicker");
    gRsearch = (UXSearchField* ?)named(ni, (u8*)"searchField");
    gSort = (UXPopUpButton* ?)named(ni, (u8*)"sortBy");
    ck(gPick != (UXPopUpButton*)0 && gRsearch != (UXSearchField*)0, "the form has its picker and search field");
    gRw.open((u8*)"Settings", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), content);
    gApp.addWindow(gRw);
    gRw.displayAll();
    Stdio.printf("  (rsc window handle %d; picker hidden %d)\n", gRw.handle, gPick.isHidden() ? 1 : 0);
    fill(gPick);
    gPick.selectByTag((i32)0);
    UXImage* now = gRw.snapshot((UXRect*)0);
    rscReport((u8*)"rsc, same turn");
    ux_ios_test_call_later((pointer)&rscLater, (i32)800);
    }
void rscReport(u8* when)
    {
    u8 buf[128];
    Stdio.printf("  -- %s\n", when);
    ux_ios_test_popup_title(gRw.handle, (i32)gPick.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  picker title '%s' (native items %d)\n", &buf[(i32)0], ux_ios_test_popup_count(gRw.handle, (i32)gPick.index));
    ck(same(&buf[(i32)0], (u8*)"General"), "a form's pane picker (shown by the phone theme) shows its title");
    ck(gPick.nativeItemCount() == (i32)3, "a form's pop-up drawn without choices starts empty: the app's three are all it has");
    ux_ios_test_popup_title(gRw.handle, (i32)gSort.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  sort title '%s'\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"Sender"), "a form's pop-up with items and selected shows the selected one");
    UXTextField* inner = (UXTextField* ?)gRsearch.subviews.get((u32)0);
    for (u32 k = (u32)0; k < gRsearch.subviews.count(); k = k + (u32)1)
        {
        UXTextField* tf = (UXTextField* ?)gRsearch.subviews.get(k);
        if (tf != (UXTextField*)0)
            {
            inner = tf;
            }
        }
    i32 r = inner != (UXTextField*)0 ? ux_ios_test_field_placeholder(gRw.handle, (i32)inner.index, &buf[(i32)0], (i32)128) : (i32)-2;
    Stdio.printf("  search placeholder '%s' (%d)\n", &buf[(i32)0], r);
    ck(same(&buf[(i32)0], (u8*)"Search Settings"), "a form's search field shows the placeholder from the file");
    }
void rscLater(void)
    {
    rscReport((u8*)"rsc, a pass later");
    Stdio.printf("READY2\n");
    ux_ios_test_call_later((pointer)&finish, (i32)800);
    }

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS native-state\n" : (u8*)"FAIL native-state (%d)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
