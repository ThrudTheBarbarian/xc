// test_docview_pictures_go.xc — a document view shown one document after another lets the old one go:
// its block views and their pictures are freed, not kept by the window for as long as it lives.  The
// same document of three pictures (1,000 x 750 each, 3 MB of pixels apiece) is shown 200 times; every
// picture but the three on show must be freed, and so must the views that held them.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXDocView.xc"
#import "UXPng.xc"
#import "UXBoot.xc"

i32 gFails = 0;
i32 gPixelsGone = 0;
i32 gViewsGone = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void pixelsGone(u8* data)
    {
    gPixelsGone = gPixelsGone + 1;
    }

// A part's own view, counted when it is freed: a document's live part (the app made it, the document
// shows it) goes with the document too.
class CountedView : UXView
    {
    void dealloc(void)
        {
        gViewsGone = gViewsGone + 1;
        }
    }

class Controller : Object<UXApplicationDelegate>
    {
    UXWindow* win;
    UXView* content;
    Data* png;

    UXDoc* doc(void)
        {
        UXDoc* d = new UXDoc();
        for (i32 i = (i32)0; i < (i32)3; i = i + (i32)1)
            {
            UXDocBlock* b = new UXDocBlock();
            b.kind = (i32)UX_DOC_IMAGE;
            b.part = new UXDocPart();
            b.part.source = png;
            b.part.type = String.withCString((u8*)"image/png");
            b.part.width = (i32)200;
            b.part.height = (i32)150;
            d.blocks.add(b);
            }
        UXDocBlock* live = new UXDocBlock();
        live.kind = (i32)UX_DOC_PART;
        live.part = new UXDocPart();
        live.part.type = String.withCString((u8*)"application/x-test");
        live.part.width = (i32)200;
        live.part.height = (i32)40;
        live.part.view = new CountedView();
        d.blocks.add(live);
        return d;
        }

    i32 applicationDidStart(UXApplication* a)
        {
        content = new UXView();
        win = new UXWindow();
        a.addWindow(win);
        win.open("pictures", UXGeom.make((i32)2, (i32)2, (i32)600, (i32)500), content);
        win.tree.finalise();
        gUXPixelsGone = &pixelsGone; // after the driver set its own: this test counts the frees

        UXImage* im = UXImage.make((i32)1000, (i32)750);
        for (i32 i = (i32)0; i < (i32)(1000 * 750); i = i + (i32)1)
            {
            im.px[i] = (u32)$FF000000 | (u32)(i * 2654435761);
            }
        png = UXPng.encode(im);
        im = (UXImage*)0;
        i32 before = gPixelsGone;

        UXDocView* dv = new UXDocView();
        content.addSubview(dv, UXGeom.make((i32)8, (i32)8, (i32)500, (i32)400));
        for (i32 n = (i32)0; n < (i32)200; n = n + (i32)1)
            {
            dv.setDoc(self.doc(), false);
            win.displayAll();
            }
        i32 gone = gPixelsGone - before;
        Stdio.printf("  (600 pictures shown, %d freed; %d live part views of 200 freed; the window's tree has %u nodes)\n",
                     gone, gViewsGone, win.tree.length());
        ck(gone == (i32)597, "every picture but the three on show is freed");
        ck(gViewsGone == (i32)199, "...and every live part's view but the one on show");

        // an edited document keeps its old views for its undo history until it is left
        dv.setDoc(self.doc(), true);
        win.displayAll();
        dv.setDoc((UXDoc*)0, false);
        win.displayAll();
        Stdio.printf("  (after an edited document and then none: %d pictures freed, %d part views)\n", gPixelsGone - before, gViewsGone);
        ck(gPixelsGone - before == (i32)603 && gViewsGone == (i32)201, "an edited document's pictures go when another is shown");

        Stdio.printf(gFails == (i32)0 ? "PASS: a document view lets its old pictures go\n" : "FAIL: %d check(s)\n", gFails);
        a.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }
    gDriver = new UXGemDriver();
    UXApplication* app = new UXApplication();
    Controller* c = new Controller();
    app.setDelegate(c);
    app.run();
    }
