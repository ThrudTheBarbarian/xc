// composite_resize_body.xc — a composite control lays its parts out again whenever its own size
// changes, however the change comes: setFrame from the app or from a form's layout rules, or the
// springs pass of a window resize.  Run by run_composite_resize.sh on the web driver under the node
// rig and on AppKit; test_ios_composite_resize.xc runs the same checks in the iOS simulator.
//
// Each composite is attached wide (584 points, a form laid out at its design width), then made
// narrow (374: a 390-point phone between margins of 8).  Before the fix a search field's border and
// typing field kept the wide width, so the border ran past the screen's edge.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXSearchField.xc"
#import "UXTokenField.xc"
#import "UXTabView.xc"
#import "UXSplitView.xc"
#import "UXGeometry.xc"

i32 gResizeFails = 0;
void resizeCk(bool ok, u8* what)
    {
    if (!ok)
        {
        gResizeFails = gResizeFails + (i32)1;
        }
    Stdio.printf("%s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    }
// The right edge of a part, in its composite's coordinates.
i32 rightOf(UXView* v)
    {
    UXRect f = v.frame();
    return (i32)f.x + (i32)f.w;
    }

void runResizeChecks(UXWindow* win, UXView* content)
    {
    // the search field: by setFrame (what a form's rules pass does)
    UXSearchField* sf = new UXSearchField();
    content.addSubview(sf, UXGeom.make((i16)8, (i16)8, (i16)584, (i16)28));
    resizeCk((i32)sf.chips.frame().w == (i32)584, "search field: its border layer starts as wide as it is");
    sf.setFrame(UXGeom.make((i16)8, (i16)8, (i16)374, (i16)28));
    resizeCk((i32)sf.chips.frame().w == (i32)374, "search field: setFrame narrower, the border layer follows");
    resizeCk(rightOf(sf.entry) <= (i32)374, "search field: the typing field stays inside it");
    sf.setFrame(UXGeom.make((i16)8, (i16)8, (i16)500, (i16)28));
    resizeCk((i32)sf.chips.frame().w == (i32)500, "search field: setFrame wider, the border layer follows");
    resizeCk(rightOf(sf.entry) > (i32)374, "search field: the typing field grows with it");

    // the search field: by the springs pass (left and right kept: the width flexes)
    UXView* box = new UXView();
    content.addSubview(box, UXGeom.make((i16)0, (i16)60, (i16)600, (i16)40));
    UXSearchField* sf2 = new UXSearchField();
    box.addSubview(sf2, UXGeom.make((i16)8, (i16)4, (i16)584, (i16)28));
    sf2.setAutoresizeMask((i32)(UX_ANCHOR_LEFT | UX_ANCHOR_RIGHT | UX_ANCHOR_TOP));
    box.setFrame(UXGeom.make((i16)0, (i16)60, (i16)390, (i16)40));
    box.resizeSubviews((i32)600, (i32)40, (i32)390, (i32)40);
    resizeCk((i32)sf2.frame().w == (i32)374, "search field: a window narrowed by 210 narrows it by 210");
    resizeCk((i32)sf2.chips.frame().w == (i32)374, "search field: and its border layer");

    // the token field
    UXTokenField* tf = new UXTokenField();
    content.addSubview(tf, UXGeom.make((i16)8, (i16)110, (i16)584, (i16)28));
    tf.setFrame(UXGeom.make((i16)8, (i16)110, (i16)374, (i16)28));
    resizeCk((i32)tf.chips.frame().w == (i32)374, "token field: setFrame narrower, its chips layer follows");
    resizeCk(rightOf(tf.entry) <= (i32)374, "token field: the typing field stays inside it");

    // the tab view
    UXTabView* tv = new UXTabView();
    content.addSubview(tv, UXGeom.make((i16)8, (i16)150, (i16)584, (i16)120));
    tv.addTab((u8*)"One", new UXView());
    tv.addTab((u8*)"Two", new UXView());
    tv.setFrame(UXGeom.make((i16)8, (i16)150, (i16)374, (i16)120));
    resizeCk(tv.strip != (UXSegmentedControl*)0 && (i32)tv.strip.frame().w == (i32)374, "tab view: setFrame narrower, the strip follows");
    UXView* page = tv.contentAt((i32)0);
    resizeCk(page != (UXView*)0 && (i32)page.frame().w == (i32)374, "tab view: and its pages");

    // the split view: the flexible pane keeps to the right edge
    UXSplitView* sp = new UXSplitView();
    content.addSubview(sp, UXGeom.make((i16)8, (i16)280, (i16)584, (i16)100));
    sp.setFrame(UXGeom.make((i16)8, (i16)280, (i16)374, (i16)100));
    resizeCk(sp.pane1 != (UXView*)0 && rightOf(sp.pane1) == (i32)374, "split view: setFrame narrower, the second pane ends at its edge");
    }
