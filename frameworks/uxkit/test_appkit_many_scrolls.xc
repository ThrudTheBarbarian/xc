// test_appkit_many_scrolls.xc — more scroll views than the AppKit shim used to keep: each native scroll
// view's document view draws its own content.  The shim kept the first 128 in a table of its own and
// every later one stayed empty; now the document view carries its scroll view.
#import <Stdio.xc>
#import "RunLoop.xc"
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXScrollView.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"

void fflush(pointer f);

#define N_SCROLLS 200

// a document's content: remembers that it was drawn
class Marker : UXView
    {
    bool drawn;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        drawn = true;
        g.fillRectRGB(self.bounds(), (i32)40, (i32)120, (i32)200);
        }
    }

class Ctl : Object<UXApplicationDelegate>
    {
    Array<Marker>* marks;
    UXApplication* app;
    UXWindow* win;
    i32 applicationDidStart(UXApplication* a)
        {
        app = a;
        win = new UXWindow();
        UXView* content = new UXView();
        a.addWindow(win);
        win.open((u8*)"ManyScrolls", UXGeom.make((i16)20, (i16)20, (i16)1000, (i16)720), content);
        marks = new Array();
        for (i32 i = (i32)0; i < (i32)N_SCROLLS; i = i + (i32)1)
            {
            UXScrollView* sv = new UXScrollView();
            content.addSubview(sv, UXGeom.make((i16)(10 + (i % 20) * 49), (i16)(10 + (i / 20) * 70), (i16)44, (i16)64));
            sv.setDocumentHeight((i32)200);
            Marker* m = new Marker();
            sv.document().addSubview(m, UXGeom.make((i16)2, (i16)2, (i16)30, (i16)30));
            marks.add(m);
            }
        win.displayAll();
        Ctl* me = self;
        RunLoop.main().after((u32)1500, block void(void) { me.check(); });
        return (i32)0;
        }
    void check()
        {
        i32 drawn = (i32)0;
        i32 firstMissing = (i32)-1;
        for (u32 i = (u32)0; i < marks.count(); i = i + (u32)1)
            {
            if (((Marker*)marks.get(i)).drawn)
                {
                drawn = drawn + (i32)1;
                }
            else if (firstMissing < (i32)0)
                {
                firstMissing = (i32)i;
                }
            }
        Stdio.printf("  (%d of %d scroll views drew their content; the first that did not: %d)\n", drawn, (i32)N_SCROLLS, firstMissing);
        Stdio.printf(drawn == (i32)N_SCROLLS ? "PASS: every scroll view draws its document (AppKit)\n" : "FAIL: 1 check(s)\n");
        fflush((pointer)0);
        app.stop();
        }
    }

void main(void)
    {
    UXApplication* app = new UXApplication();
    app.setDriver(new UXAppKitDriver()); // interactive: native scroll views, [NSApp run]
    app.setDelegate(new Ctl());
    app.run();
    }
