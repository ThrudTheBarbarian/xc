// test_ios_rsc_buttons.xc — a JSON form's buttons on iOS (run_ios_rsc_buttons.sh, the simulator): a row of
// buttons with no width takes UIKit's own width for each title (iOS draws them at 17 pt with the filled
// button's insets), so no title wraps mid-word.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_button_fits(i32 handle, i32 node, i32* width);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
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
UXWindow* gWin;
UXRscInstance* gNi;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void check(void)
    {
    u8* ids[5];
    ids[0] = (u8*)"archive";
    ids[1] = (u8*)"delete";
    ids[2] = (u8*)"unread";
    ids[3] = (u8*)"replyall";
    ids[4] = (u8*)"newmsg";
    bool all = true;
    for (i32 i = (i32)0; i < (i32)5; i = i + (i32)1)
        {
        UXView* b = named(gNi, ids[i]);
        i32 w = (i32)0;
        i32 fits = b != (UXView*)0 ? ux_ios_test_button_fits(gWin.handle, (i32)b.index, &w) : (i32)-1;
        Stdio.printf("  (%s: %d wide, %s)\n", ids[i], w, fits == (i32)1 ? (u8*)"fits" : (u8*)"WRAPS");
        all = all && fits == (i32)1;
        }
    ck(all, "every button is as wide as its title needs as iOS draws it");
    Stdio.printf(gFails == (i32)0 ? "PASS: form buttons (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Reader", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);
    UXRscJson* c = new UXRscJson();
    ck(c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Reader\", \"owner\": \"Owner\", \"width\": 390, \"height\": 600, \"views\": [\n"
                                    "  { \"id\": \"row1\", \"class\": \"UXStack\", \"axis\": \"row\", \"bottom\": 60, \"left\": 8, \"views\": [\n"
                                    "    { \"id\": \"archive\", \"class\": \"UXButton\", \"text\": \"Archive\" },\n"
                                    "    { \"id\": \"delete\", \"class\": \"UXButton\", \"text\": \"Delete\" },\n"
                                    "    { \"id\": \"unread\", \"class\": \"UXButton\", \"text\": \"Unread\" } ] },\n"
                                    "  { \"id\": \"row2\", \"class\": \"UXStack\", \"axis\": \"row\", \"bottom\": 10, \"left\": 8, \"views\": [\n"
                                    "    { \"id\": \"replyall\", \"class\": \"UXButton\", \"text\": \"Reply All\" },\n"
                                    "    { \"id\": \"newmsg\", \"class\": \"UXButton\", \"text\": \"New Message\" } ] } ] } ] }"),
                 String.withCString("reader.rsc.json")),
       "the form compiles");
    Data* b = UXRscWriter.write(c.doc);
    gNi = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE,
                          (UXDesignable*)new Owner(), content);
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&check, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
