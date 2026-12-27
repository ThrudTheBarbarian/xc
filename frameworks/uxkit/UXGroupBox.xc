// UXGroupBox.xc — a titled frame around related controls (promoted out of the
// file panel, where it was born): the ST-dialog way of saying "these belong
// together".  Pure decoration: it draws a rule around its bounds with the
// title breaking the top edge, and the grouped controls sit on top of it as
// siblings on the canvas — the box neither contains nor lays out anything.
#import "UXView.xc"
#import "UXString.xc" // UXStr.keep: the strings it is given are its own copies
#import "UXGraphics.xc"
#import "UXGeometry.xc"

class UXGroupBox : UXView
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        }
    u8* title;
    void init(void)
        {
        super.init();
        title = (u8*)"";
        }
    UXKind kind(void)
        {
        return UXKindView;
        }
    void setTitle(u8* t)
        {
        // only drawRect reads it, so the previous copy can go
        u8* old = ownTitle;
        ownTitle = UXStr.keep(t);
        title = ownTitle;
        UXStr.drop(old);
        self.setNeedsDisplay();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 top = (i32)8;
        // 1px fills, not drawLine: the line stand-in on some graphics draws
        // verticals as degenerate slivers
        g.fillRect(UXGeom.make((i32)0, top, (i32)1, (i32)(b.h - top)), (i32)9);              // left
        g.fillRect(UXGeom.make((i32)(b.w - (i32)1), top, (i32)1, (i32)(b.h - top)), (i32)9); // right
        g.fillRect(UXGeom.make((i32)0, (i32)(b.h - (i32)1), b.w, (i32)1), (i32)9);           // bottom
        g.fillRect(UXGeom.make((i32)0, top, b.w, (i32)1), (i32)9);                           // top
        if (title != (u8*)0 && title[0] != (u8)0) // an untitled box is an unbroken frame
            {
            g.fillRect(UXGeom.make((i32)6, (i32)1, (i32)60, (i32)14), (i32)8); // gap for the title
            g.drawText(title, (i32)10, (i32)1, (i32)1, (i32)0);
            }
        }
    }
