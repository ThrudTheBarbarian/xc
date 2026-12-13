// UXBarButton.xc — the look of the buttons in a bar UXKit draws itself: UXFormatBar's, and an inline
// UXToolbar's (setInline).  One place for the colours, the band, a button's face when it is on,
// pressed or under the pointer, and the hairline between groups, so the two bars look the same side
// by side, in light and in dark.
//
// A button's face is the bar's height less 2 points above and below, less 1 point at each side;
// the hairline is 1 point wide, 4 points short of each edge.
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXViewDriver.xc" // uxIsDarkAppearance

#define UX_BAR_HEIGHT 26 // a bar's height
#define UX_BAR_BUTTON 28 // a glyph button's width
#define UX_BAR_GAP 8     // between groups, the hairline in its middle

class UXBarButton : Object
    {
    // The colours, as 0xRRGGBB, for the appearance in force.
    static i32 bandColor(void)
        {
        return uxIsDarkAppearance() ? (i32)0x2A2A2C : (i32)0xF2F2F4;
        }
    static i32 downColor(void) // on, or pressed
        {
        return uxIsDarkAppearance() ? (i32)0x4A4A50 : (i32)0xD4D6DC;
        }
    static i32 hoverColor(void) // under the pointer
        {
        return uxIsDarkAppearance() ? (i32)0x3A3A3E : (i32)0xE4E5EA;
        }
    static i32 lineColor(void)
        {
        return uxIsDarkAppearance() ? (i32)0x48484C : (i32)0xC8C8CE;
        }
    static i32 inkColor(bool enabled)
        {
        if (uxIsDarkAppearance())
            {
            return enabled ? (i32)0xF0F0F2 : (i32)0x707074;
            }
        return enabled ? (i32)0x1C1C1E : (i32)0xA8A8AE;
        }

    static void fill(UXGraphics* g, UXRect r, i32 rgb)
        {
        g.fillRectRGB(r, (rgb >> (i32)16) & (i32)255, (rgb >> (i32)8) & (i32)255, rgb & (i32)255);
        }
    // The bar's background, over all of b.
    static void drawBand(UXGraphics* g, UXRect b)
        {
        UXBarButton.fill(g, b, UXBarButton.bandColor());
        }
    // The face of a button x points in, w wide, in a bar h high: drawn when it is on or pressed (the
    // darker face) or under the pointer (the lighter one), and nothing otherwise.
    static void drawFace(UXGraphics* g, i32 x, i32 w, i32 h, bool on, bool pressed, bool hover)
        {
        if (!on && !pressed && !hover)
            {
            return;
            }
        UXRect r = UXGeom.make((i16)(x + (i32)1), (i16)2, (i16)(w - (i32)2), (i16)(h - (i32)4));
        UXBarButton.fill(g, r, on || pressed ? UXBarButton.downColor() : UXBarButton.hoverColor());
        }
    // The hairline between two groups, at x, in a bar h high.
    static void drawDivider(UXGraphics* g, i32 x, i32 h)
        {
        UXBarButton.fill(g, UXGeom.make((i16)x, (i16)4, (i16)1, (i16)(h - (i32)8)), UXBarButton.lineColor());
        }
    }
