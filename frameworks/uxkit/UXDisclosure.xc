// UXDisclosure.xc — a disclosure control: "▸ Label", a toggle that shows or hides a group of views (a
// "Manual setup" section), its triangle pointing down while they show.  It is drawn on every backend,
// and is not a push button: a toggle that only reveals must never look like one that submits.
//
// Its targets are the views it shows and hides.  Toggled (a click, Space or Return), it shows or hides
// them, lays its form out again when it has one (UXRscInstance.relayout, so the views below close up or
// make room), and fires its action with the new state (isExpanded).  In a JSON form:
//
//     { "id": "manualToggle", "class": "UXDisclosure", "text": "Manual setup", "reveals": "manual" }
//
// "reveals" names a view (a stack, say) or several, separated by commas; "expanded": true starts it
// open.  A screen reader reads it as a button whose value is "expanded" or "collapsed".
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXEvent.xc"

class UXDisclosure : UXControl
    {
    bool expanded;
    Array* targets;                 // UXView@, the views it shows and hides
    callback onLayout void(void);   // the form laid out again on a toggle (UXRscInstance.relayout), when it has one

    void init(void)
        {
        super.init();
        expanded = false;
        targets = new Array();
        onLayout = (callback void(void))0;
        self.setAccessibilityRole((i32)UX_ROLE_BUTTON);
        self.setAccessibilityValue((u8*)"collapsed");
        }
    // drawn: no native control on any backend
    UXKind kind(void)
        {
        return UXKindView;
        }

    bool isExpanded(void)
        {
        return expanded;
        }
    // a view it shows and hides (as many as wanted)
    void addTarget(UXView* v)
        {
        if (v != (UXView*)0)
            {
            targets.add(v);
            v.setHidden(!expanded);
            }
        }
    // open or closed: its targets shown or hidden, the form laid out again; no action fired (the app's
    // own change, not the user's)
    void setExpanded(bool on)
        {
        expanded = on;
        for (u32 i = (u32)0; i < targets.count(); i = i + (u32)1)
            {
            UXView* v = (UXView* ?)targets.get(i);
            if (v != (UXView*)0)
                {
                v.setHidden(!on);
                }
            }
        self.setAccessibilityValue(on ? (u8*)"expanded" : (u8*)"collapsed");
        if (onLayout)
            {
            onLayout();
            }
        self.setNeedsDisplay();
        }
    // the user's toggle: the same, and then the action
    void toggle(void)
        {
        if (!self.isEnabled())
            {
            return;
            }
        self.setExpanded(!expanded);
        self.fire();
        }

    // the triangle (right when closed, down when open) and the label after it, in the text's colour
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 ink = self.isEnabled() ? (i32)1 : (i32)8;
        i16 cy = (i16)((i32)b.h / (i32)2);
        if (expanded)
            {
            g.fillTriangle((i16)2, (i16)((i32)cy - (i32)3), (i16)12, (i16)((i32)cy - (i32)3), (i16)7, (i16)((i32)cy + (i32)3), ink);
            }
        else
            {
            g.fillTriangle((i16)4, (i16)((i32)cy - (i32)5), (i16)10, cy, (i16)4, (i16)((i32)cy + (i32)5), ink);
            }
        g.drawText(title, (i16)18, (i16)(((i32)b.h - (i32)12) / (i32)2), ink, (i32)0);
        }

    void mouseDown(UXEvent* e)
        {
        self.toggle();
        }
    // Space or Return toggles it, as a click does
    void keyDown(UXEvent* e)
        {
        if (e.key == (u16)32 || e.key == (u16)13 || e.key == (u16)10)
            {
            self.toggle();
            }
        }
    bool acceptsFirstResponder(void)
        {
        return self.isEnabled();
        }
    }
