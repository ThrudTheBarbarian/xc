// test_ios_composite_resize.xc — a composite control follows its size on iOS.  First the shared
// checks (composite_resize_body.xc); then a phone form as an app's mailbox has it: a search field the
// phone theme stretches between margins of 8 (left 8, right 8, no width), in a form laid out at its
// design width and shown on the phone's narrower screen.  Its border layer, its native typing field
// and the snapshot's ink must all end 8 points short of the screen's right edge.
// run_ios_composite_resize.sh builds, installs and runs it in the simulator, and checks a real
// screenshot too.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "composite_resize_body.xc"
#import "UXImage.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern i32 ux_ios_test_control_frame(i32 handle, i32 node, i32* out);

i32 gSw = 0;
i32 gSh = 0;
UXWindow* gWin;
UXSearchField* gSearch;
UXTextField* gWide;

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

void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    gDriver.boot(&gSw, &gSh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    // the shared checks, in a window of their own
    UXView* c0 = new UXView();
    UXWindow* w0 = new UXWindow();
    w0.open((u8*)"Shared", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c0);
    app.addWindow(w0);
    runResizeChecks(w0, c0);
    w0.close();
    // the phone form
    UXView* content = new UXView();
    gWin = new UXWindow();
    UXRscJson* c = new UXRscJson();
    bool ok = c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Mailbox\", \"owner\": \"Owner\", \"width\": 700, \"height\": 500, \"views\": [\n"
                                           "  { \"id\": \"search\", \"class\": \"UXSearchField\", \"placeholder\": \"Search\", \"left\": 16, \"top\": 8, \"width\": 300 },\n"
                                           "  { \"id\": \"wide\", \"class\": \"UXTextField\", \"left\": 0, \"right\": 0, \"top\": 50 } ],\n"
                                           "  \"themes\": { \"phone\": { \"search\": { \"left\": 8, \"right\": 8, \"width\": null, \"top\": 8 } } } } ] }"),
                        String.withCString("mailbox.rsc.json"));
    resizeCk(ok, "the mailbox form compiles");
    // the window first, so its content has the screen's size when the form is loaded into it (an app's
    // window does this): the form is built at the size it was drawn at, then laid out by its rules
    gWin.open((u8*)"Mailbox", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), content);
    app.addWindow(gWin);
    Data* b = UXRscWriter.write(c.doc);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content);
    gSearch = (UXSearchField* ?)named(ni, (u8*)"search");
    gWide = (UXTextField* ?)named(ni, (u8*)"wide");
    resizeCk(gSearch != (UXSearchField*)0 && gWide != (UXTextField*)0, "the form has its search field and its wide field");
    gWin.displayAll();
    report((u8*)"same turn");
    ux_ios_test_call_later((pointer)&later, (i32)800);
    }

void report(u8* when)
    {
    Stdio.printf("  -- %s (screen %d x %d)\n", when, gSw, gSh);
    UXRect f = gSearch.absoluteFrame();
    i32 want = gSw - (i32)8;
    Stdio.printf("  search frame %d,%d %dx%d; border layer %d wide\n", (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, (i32)gSearch.chips.frame().w);
    resizeCk((i32)f.x == (i32)8 && (i32)f.x + (i32)f.w == want, "the search field spans 8 to 8 short of the right edge");
    resizeCk((i32)gSearch.chips.frame().w == (i32)f.w, "its border layer is as wide as it is");
    i32 nf[4];
    if (ux_ios_test_control_frame(gWin.handle, (i32)gSearch.entry.index, &nf[(i32)0]) != (i32)0)
        {
        Stdio.printf("  native typing field %d,%d %dx%d\n", nf[0], nf[1], nf[2], nf[3]);
        resizeCk(nf[0] + nf[2] <= want, "its native typing field ends inside it");
        }
    else
        {
        Stdio.printf("  (no native typing field)\n");
        }
    UXRect wf = gWide.absoluteFrame();
    resizeCk((i32)wf.x + (i32)wf.w == gSw, "the field with right 0 ends at the edge (as before)");
    // the snapshot's ink: the rightmost border pixel on the field's middle row
    UXImage* img = gWin.snapshot((UXRect*)0);
    if (img != (UXImage*)0)
        {
        i32 scale = img.width() / gSw;
        if (scale < (i32)1)
            {
            scale = (i32)1;
            }
        i32 y = ((i32)f.y + (i32)f.h / (i32)2) * scale;
        i32 last = (i32)-1;
        for (i32 x = (i32)0; x < img.width(); x = x + (i32)1)
            {
            UXColor* p = img.pixelAt(x, y);
            if (p != (UXColor*)0 && p.r < (i32)225 && p.g < (i32)225 && p.b < (i32)230)
                {
                last = x;
                }
            }
        i32 lastPt = (last + (i32)1) / scale;
        Stdio.printf("  snapshot: %d px wide (x%d); the border's last ink at %d px = %d pt (want %d)\n", img.width(), scale, last, lastPt, want);
        resizeCk(lastPt >= want - (i32)1 && lastPt <= want + (i32)1, "the snapshot's border ends 8 points short of the edge");
        }
    }
void later(void)
    {
    report((u8*)"a pass later");
    i32 nf[4];
    i32 cy = (i32)-1;
    if (ux_ios_test_control_frame(gWin.handle, (i32)gSearch.entry.index, &nf[(i32)0]) != (i32)0)
        {
        cy = nf[1] + nf[3] / (i32)2;
        }
    // the screen's width, the search field's middle row in the window (points), where its border must end
    Stdio.printf("READY %d %d %d\n", gSw, cy, gSw - (i32)8);
    ux_ios_test_call_later((pointer)&finish, (i32)1200);
    }
void finish(void)
    {
    Stdio.printf(gResizeFails == (i32)0 ? (u8*)"PASS composite-resize\n" : (u8*)"FAIL composite-resize (%d)\n", gResizeFails);
    ux_ios_quit(gResizeFails == (i32)0 ? (i32)0 : (i32)1);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
