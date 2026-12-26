// test_docview_gem.xc — UXDocView on GEM (text blocks drawn by the toolkit): a document of many blocks
// is laid out in time that grows with it, not with its square; a picture that says it is 65,420 high
// does not wrap round over the blocks before it; and a document taller than a view can be ends at
// UX_DOC_HEIGHT_MOST, its last text block cut there and what follows left out.
#import <Stdio.xc>
#import "MonotonicClock.xc"
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXDocView.xc"
#import "UXBoot.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

class Controller : Object<UXApplicationDelegate>
    {
    UXWindow* win;
    UXView* content;

    UXDocView* show(String* html)
        {
        UXDocView* dv = new UXDocView();
        content.addSubview(dv, UXGeom.make((i16)8, (i16)8, (i16)400, (i16)100));
        dv.setDoc(UXDoc.fromHTML(html.cString(), (UXHTMLViewDelegate*)0), false);
        win.displayAll();
        return dv;
        }
    // every block shown stands below the one before it, and none past the document's end
    bool stacked(UXDocView* dv)
        {
        i32 y = (i32)0;
        for (u32 i = (u32)0; i < dv.blockViews.count(); i = i + (u32)1)
            {
            UXView* v = dv.viewOfBlock(i);
            if (v.isHidden())
                {
                continue;
                }
            UXRect f = v.frame();
            if ((i32)f.y < y || (i32)f.y + (i32)f.h > (i32)UX_DOC_HEIGHT_MOST)
                {
                Stdio.printf("    (block %u at %d, %d high; the one before ended at %d)\n", i, (i32)f.y, (i32)f.h, y);
                return false;
                }
            y = (i32)f.y + (i32)f.h;
            }
        return true;
        }

    i32 applicationDidStart(UXApplication* a)
        {
        content = new UXView();
        win = new UXWindow();
        a.addWindow(win);
        win.open("doc", UXGeom.make((i16)2, (i16)2, (i16)(a.screenWidth() - (i32)4), (i16)(a.screenHeight() - (i32)4)), content);
        win.tree.finalise();

        // 100 pictures between 101 text blocks
        String* many = new String();
        for (i32 i = (i32)0; i < (i32)100; i = i + (i32)1)
            {
            many.appendCString((u8*)"<p>Some words before the picture.</p><img src=\"cid:p@x\" width=\"40\" height=\"20\" alt=\"p\">");
            }
        many.appendCString((u8*)"<p>The end.</p>");
        i64 t0 = MonotonicClock.monotonicNanos();
        UXDocView* d1 = self.show(many);
        i64 ms = (MonotonicClock.monotonicNanos() - t0) / (i64)1000000;
        Stdio.printf("  (201 blocks laid out and shown in %d ms)\n", (i32)ms);
        ck(d1.blockViews.count() == (u32)201 && self.stacked(d1), "201 blocks, one under another");
        ck(ms < (i64)3000, "...laid out in time");

        // a picture that says it is 65,420 high
        UXDocView* d2 = self.show(String.withCString((u8*)"<p>First</p><img src=\"cid:p@x\" width=\"40\" height=\"65420\" alt=\"tall\"><p>After</p>"));
        ck(self.stacked(d2), "a picture 65,420 high does not wrap round over the block before it");
        ck((i32)d2.frame().h <= (i32)UX_DOC_HEIGHT_MOST && (i32)d2.frame().h > (i32)0, "...and the document keeps to its end");

        // a document taller than a view can be: one text block of 700 paragraphs (they make one block),
        // then a picture
        String* tall = new String();
        for (i32 i = (i32)0; i < (i32)700; i = i + (i32)1)
            {
            tall.appendCString((u8*)"<p>A paragraph long enough to take several lines at this width, so that hundreds of them make a document much taller than a view can be, which has to end somewhere.</p>");
            }
        tall.appendCString((u8*)"<img src=\"cid:p@x\" width=\"40\" height=\"20\" alt=\"after\">");
        UXDocView* d3 = self.show(tall);
        UXView* text = d3.viewOfBlock((u32)0);
        UXView* pic = d3.viewOfBlock((u32)1);
        Stdio.printf("  (a text block %d high wanted, %d given; the picture hidden %d; the document %d high)\n",
                     ((UXTextView*)text).contentHeight(), (i32)text.frame().h, pic.isHidden() ? (i32)1 : (i32)0, (i32)d3.frame().h);
        ck(d3.blockViews.count() == (u32)2 && ((UXTextView*)text).contentHeight() > (i32)UX_DOC_HEIGHT_MOST, "a text block taller than a document may be");
        ck(!text.isHidden() && (i32)text.frame().h == (i32)UX_DOC_HEIGHT_MOST, "...is cut at UX_DOC_HEIGHT_MOST");
        ck(pic.isHidden() && (i32)d3.frame().h == (i32)UX_DOC_HEIGHT_MOST, "...what follows is left out, and the document ends there");

        Stdio.printf(gFails == (i32)0 ? "PASS: UXDocView layout limits on GEM\n" : "FAIL: %d check(s)\n", gFails);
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
