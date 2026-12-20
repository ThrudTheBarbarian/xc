// test_foldview.xc — UXFoldView: header heights, expanded/collapsed geometry, animation interpolation,
// reduced motion, the layout callback, accessibility value and the user toggle firing the action.
#import <Stdio.xc>
#import "UXFoldView.xc"

i32 gFails;
void check(u8* what, i32 got, i32 want)
    {
    if (got == want)
        {
        Stdio.printf("  ok   %s = %d\n", what, (i16)got);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d (want %d)\n", what, (i16)got, (i16)want);
        gFails = gFails + (i32)1;
        }
    }
void checkTrue(u8* what, bool ok)
    {
    check(what, ok ? (i32)1 : (i32)0, (i32)1);
    }

class Watch : Object
    {
    i32 fired;
    i32 layout;
    void init(void)
        {
        fired = (i32)0;
        layout = (i32)0;
        }
    void onChanged(UXControl* sender)
        {
        fired = fired + (i32)1;
        }
    void onFoldLayout(void)
        {
        layout = layout + (i32)1;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    UXAccessibility.setReducedMotionOverride((i32)0);
    UXFoldView* f = new UXFoldView();
    f.setTitle((u8*)"Source spreadsheet");
    f.setPreview((u8*)"3 columns");
    f.setContentHeight((i32)100);
    check("default header 28", f.headerSize(), (i32)28);
    check("open by default: preferred height", f.preferredHeightFor((i32)200), (i32)128);
    checkTrue("content starts shown", !f.content.isHidden());
    checkTrue("title copied", UXStr.same(f.title, (u8*)"Source spreadsheet"));
    checkTrue("preview kept", UXStr.same(f.preview(), (u8*)"3 columns"));
    checkTrue("reads as expanded", UXStr.same(f.accValue, (u8*)"expanded"));
    checkTrue("role is a button", f.accRole == (i32)UX_ROLE_BUTTON);

    f.setExpanded(false);
    check("closed: preferred height", f.preferredHeightFor((i32)200), (i32)28);
    checkTrue("closed: content hidden", f.content.isHidden());
    checkTrue("reads as collapsed", UXStr.same(f.accValue, (u8*)"collapsed"));

    Watch* w = new Watch();
    f.onLayout = &w.onFoldLayout;
    f.setAction(&w.onChanged);
    f.setExpanded(true);
    checkTrue("programmatic setExpanded does not fire", w.fired == (i32)0);
    checkTrue("setExpanded ran the layout hook", w.layout > (i32)0);
    check("open height after setExpanded", f.preferredHeightFor((i32)200), (i32)128);

    // animation: from closed, synthetic time
    f.setExpanded(false);
    f.setAnimated(true);
    f.setDuration((i32)100);
    f.setEasing((i32)UX_EASE_LINEAR);
    i32 beforeLayout = w.layout;
    f.animateTo(true, (i32)1000);
    checkTrue("animating", f.isAnimating());
    f.tickAt((i32)1000);
    check("at start: body hidden", f.preferredHeightFor((i32)200), (i32)28);
    f.tickAt((i32)1050);
    i32 mid = f.preferredHeightFor((i32)200);
    checkTrue("halfway: height between", mid > (i32)28 && mid < (i32)128);
    checkTrue("each tick called onLayout", w.layout > beforeLayout);
    f.tickAt((i32)1100);
    check("at end: open height", f.preferredHeightFor((i32)200), (i32)128);
    checkTrue("no longer animating", !f.isAnimating());
    checkTrue("content shown at the end", !f.content.isHidden());

    // collapse animates back and hides the content at the end
    f.setExpanded(false);
    check("closed again", f.preferredHeightFor((i32)200), (i32)28);
    f.setExpanded(true);
    f.setDuration((i32)100);
    f.animateTo(false, (i32)2000);
    checkTrue("collapsing", f.isAnimating());
    f.tickAt((i32)2050);
    checkTrue("mid-collapse: content still shown", !f.content.isHidden());
    f.tickAt((i32)2100);
    check("collapsed at end", f.preferredHeightFor((i32)200), (i32)28);
    checkTrue("content hidden at the end", f.content.isHidden());

    // reduced motion jumps to the end state
    f.setExpanded(false);
    UXAccessibility.setReducedMotionOverride((i32)2);
    f.animateTo(true, (i32)3000);
    checkTrue("reduced motion: no animation", !f.isAnimating());
    check("reduced motion: already open", f.preferredHeightFor((i32)200), (i32)128);
    checkTrue("reduced motion: content shown", !f.content.isHidden());
    UXAccessibility.setReducedMotionOverride((i32)0);

    // user toggle fires the action; with reduced motion it lands at once
    UXAccessibility.setReducedMotionOverride((i32)2);
    w.fired = (i32)0;
    f.toggle();
    check("toggle fires once", w.fired, (i32)1);
    checkTrue("toggle collapsed it", !f.isExpanded() && f.content.isHidden());
    // keyboard Space toggles too
    UXEvent* e = new UXEvent();
    e.key = (u16)UX_KEY_SPACE;
    f.keyDown(e);
    check("Space toggles and fires", w.fired, (i32)2);
    checkTrue("Space opened it", f.isExpanded() && !f.content.isHidden());
    // Left/Right collapse and expand
    e.key = (u16)UX_KEY_LEFT;
    f.keyDown(e);
    checkTrue("Left closes an open fold", !f.isExpanded());
    e.key = (u16)UX_KEY_RIGHT;
    f.keyDown(e);
    checkTrue("Right opens a closed fold", f.isExpanded());
    UXAccessibility.setReducedMotionOverride((i32)0);

    // header height and preview setters
    f.setHeaderHeight((i32)40);
    check("header height set", f.headerSize(), (i32)40);
    check("preferred adds the new header", f.preferredHeightFor((i32)200), (i32)140);
    f.setHeaderHeight((i32)2);
    check("header height clamps low", f.headerSize(), (i32)12);
    f.setPreview((u8*)0);
    checkTrue("preview cleared", f.preview() == (u8*)0);
    checkTrue("accepts the keyboard", f.acceptsFirstResponder());

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXFoldView — folding geometry, animation, reduced motion, accessibility.\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
