// test_docview_gem.xc — UXDocView on GEM (text blocks drawn by the toolkit): a document of many blocks
// is laid out in time that grows with it, not with its square; a picture that says it is 65,420 high
// and a text block 37,000 points high never wrap round over the blocks before them: shown whole where
// views are 32-bit, cut at the document's end (32,000) on GEM, whose OBJECT is 16 bits.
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
        content.addSubview(dv, UXGeom.make((i32)8, (i32)8, (i32)400, (i32)100));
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
            if ((i32)f.y < y || (i32)f.y + (i32)f.h > dv.docEnd())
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
        win.open("doc", UXGeom.make((i32)2, (i32)2, (i32)(a.screenWidth() - (i32)4), (i32)(a.screenHeight() - (i32)4)), content);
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

        // A document ends at docEnd(): far away where views are 32-bit, at 32,000 on GEM, whose OBJECT is
        // 16 bits (the driver's coordinateLimit).  Either way nothing wraps round over what came before.
        UXDocView* d2 = self.show(String.withCString((u8*)"<p>First</p><img src=\"cid:p@x\" width=\"40\" height=\"65420\" alt=\"tall\"><p>After</p>"));
        i32 end = d2.docEnd();
        Stdio.printf("  (the document ends at %d)\n", end);
        ck(self.stacked(d2), "a picture 65,420 high does not wrap round over the block before it");
        if (end > (i32)70000)
            {
            ck((i32)d2.viewOfBlock((u32)1).frame().h == (i32)65420 && (i32)d2.viewOfBlock((u32)2).frame().y > (i32)65420,
               "...it stands whole, the block after it below it");
            }
        else
            {
            ck((i32)d2.frame().h <= end && d2.viewOfBlock((u32)1).isHidden(), "...past the end it is left out, and the document keeps to it");
            }

        // a text block of 700 paragraphs (they make one block), 37,000 points high, then a picture
        String* tall = new String();
        for (i32 i = (i32)0; i < (i32)700; i = i + (i32)1)
            {
            tall.appendCString((u8*)"<p>A paragraph long enough to take several lines at this width, so that hundreds of them make a document much taller than sixteen bits could hold.</p>");
            }
        tall.appendCString((u8*)"<img src=\"cid:p@x\" width=\"40\" height=\"20\" alt=\"after\">");
        UXDocView* d3 = self.show(tall);
        UXView* text = d3.viewOfBlock((u32)0);
        UXView* pic = d3.viewOfBlock((u32)1);
        i32 want = ((UXTextView*)text).contentHeight();
        Stdio.printf("  (a text block %d high wanted, %d given; the picture hidden %d; the document %d high)\n",
                     want, (i32)text.frame().h, pic.isHidden() ? (i32)1 : (i32)0, (i32)d3.frame().h);
        ck(want > (i32)32767, "a text block taller than 16 bits");
        if (end > want + (i32)100)
            {
            ck((i32)text.frame().h == want && !pic.isHidden() && (i32)pic.frame().y > want, "...is shown whole, the picture after it below it");
            }
        else
            {
            ck(!text.isHidden() && (i32)text.frame().h == end, "...is cut at the document's end");
            ck(pic.isHidden() && (i32)d3.frame().h == end, "...what follows is left out, and the document ends there");
            }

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
