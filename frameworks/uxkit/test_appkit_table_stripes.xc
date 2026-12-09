// test_appkit_table_stripes.xc — a table's stripes on every other row, on AppKit
// (run_appkit_table_stripes.sh): on by default, off with setAlternatingRows(false) after the table is made,
// and off from a JSON form's "alternatingRows": false.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTableView.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_table_alternating(i32 handle, i32 node);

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
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Mailbox", UXGeom.make((i16)40, (i16)40, (i16)400, (i16)300), c);
    app.addWindow(w);
    UXTableView* list = new UXTableView();
    list.addColumn((u8*)"Subject", (i16)380);
    c.addSubview(list, UXGeom.make((i16)10, (i16)10, (i16)380, (i16)280));
    w.displayAll();
    i32 h = w.handle;
    ck(ux_ak_test_table_alternating(h, (i32)list.index) == (i32)1, "a table has stripes by default");
    list.setAlternatingRows(false);
    w.displayAll();
    ck(ux_ak_test_table_alternating(h, (i32)list.index) == (i32)0, "setAlternatingRows(false) takes them off a table already made");
    // a JSON form's table
    UXRscJson* cj = new UXRscJson();
    ck(cj.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Side\", \"owner\": \"Owner\", \"width\": 200, \"height\": 300, \"views\": [\n"
                                     "  { \"id\": \"side\", \"class\": \"UXTableView\", \"alternatingRows\": false, \"top\": 0, \"left\": 0, \"right\": 0, \"bottom\": 0 } ] } ] }"),
                  String.withCString("side.rsc.json")),
       "a form with \"alternatingRows\": false compiles");
    Data* b = UXRscWriter.write(cj.doc);
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Sidebar", UXGeom.make((i16)460, (i16)40, (i16)200, (i16)300), c2);
    app.addWindow(w2);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), c2);
    w2.displayAll();
    UXTableView* side = (UXTableView*)0;
    for (u32 i = (u32)0; i < ni.views.count(); i = i + (u32)1)
        {
        UXTableView* t = (UXTableView* ?)ni.views.get(i);
        if (t != (UXTableView*)0)
            {
            side = t;
            }
        }
    ck(side != (UXTableView*)0 && ux_ak_test_table_alternating(w2.handle, (i32)side.index) == (i32)0, "...and its table has none");
    Stdio.printf(gFails == (i32)0 ? "PASS: table stripes (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
