// UXBanner.xc — a strip across a window that can't be missed: a sign at the left and a sentence or two,
// wrapped to the width, on a tint that says how serious it is.  A compose window puts one above the
// recipients ("Dave will receive this unencrypted, so anyone who sees his copy can read it"); a viewer
// above a message that failed its checks.  Size it with preferredHeight for its width.
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXTextLayout.xc"
#import "UXPainter.xc"
#import "UXLibc.xc"
#import "Range.xc"

#define UX_BANNER_INFO 0    // blue: worth knowing
#define UX_BANNER_WARNING 1 // amber: think before going on
#define UX_BANNER_DANGER 2  // red: this will go wrong, or is not safe
#define UX_BANNER_TEXT 13

class UXBanner : UXView
    {
    String* text;
    i32 level;
    void init(void)
        {
        super.init();
        text = String.withCString((u8*)"");
        level = (i32)UX_BANNER_WARNING;
        accRole = (i32)UX_ROLE_ALERT; // a screen reader reads it out when it appears or changes
        }
    u8* accessibilityText(void)
        {
        return accLabel != (u8*)0 ? accLabel : text.cString();
        }
    void setText(u8* s)
        {
        text = String.withCString(s != (u8*)0 ? s : (u8*)"");
        self.setNeedsDisplay();
        }
    // UX_BANNER_INFO, _WARNING (the default) or _DANGER.
    void setLevel(i32 l)
        {
        level = l;
        self.setNeedsDisplay();
        }
    i32 preferredHeightFor(i32 w)
        {
        return self.preferredHeight(w);
        }
    // The height the strip needs at width w: its text wrapped, with room above and below.
    i32 preferredHeight(i32 w)
        {
        Array<Range>* lines = UXTextLayout.wrapFont(text.cString(), (i16)(w - (i32)44), (i32)UX_BANNER_TEXT);
        i32 n = (i32)lines.count() > (i32)0 ? (i32)lines.count() : (i32)1;
        return n * (i32)18 + (i32)14;
        }
    // The tint, the edge and the ink of a level, as 0xRRGGBB.
    static i32 tintOf(i32 l)
        {
        if (l == (i32)UX_BANNER_DANGER) { return (i32)$FDE7E6; }
        if (l == (i32)UX_BANNER_INFO) { return (i32)$E5F0FD; }
        return (i32)$FFF4D6;
        }
    static i32 edgeOf(i32 l)
        {
        if (l == (i32)UX_BANNER_DANGER) { return (i32)$D93025; }
        if (l == (i32)UX_BANNER_INFO) { return (i32)$1A73E8; }
        return (i32)$E3A008;
        }
    static i32 inkOf(i32 l)
        {
        if (l == (i32)UX_BANNER_DANGER) { return (i32)$8C1D18; }
        if (l == (i32)UX_BANNER_INFO) { return (i32)$174EA6; }
        return (i32)$6B4E00;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 t = UXBanner.tintOf(level);
        i32 e = UXBanner.edgeOf(level);
        i32 k = UXBanner.inkOf(level);
        g.fillRectRGB(b, (t >> (i32)16) & (i32)255, (t >> (i32)8) & (i32)255, t & (i32)255);
        // a bar down the left edge, in the level's colour
        g.fillRectRGB(UXGeom.make((i16)0, (i16)0, (i16)4, b.h), (e >> (i32)16) & (i32)255, (e >> (i32)8) & (i32)255, e & (i32)255);
        // the sign: a disc with "!" (danger, warning) or "i" (info)
        i32 cx = (i32)20;
        i32 cy = (i32)16;
        UXPainter.fillRoundRectRGB(g, UXGeom.make((i16)(cx - (i32)8), (i16)(cy - (i32)8), (i16)16, (i16)16), (i32)8,
                                   (e >> (i32)16) & (i32)255, (e >> (i32)8) & (i32)255, e & (i32)255);
        if (level == (i32)UX_BANNER_INFO)
            {
            g.fillRectRGB(UXGeom.make((i16)(cx - (i32)1), (i16)(cy - (i32)5), (i16)2, (i16)2), (i32)255, (i32)255, (i32)255);
            g.fillRectRGB(UXGeom.make((i16)(cx - (i32)1), (i16)(cy - (i32)2), (i16)2, (i16)7), (i32)255, (i32)255, (i32)255);
            }
        else
            {
            g.fillRectRGB(UXGeom.make((i16)(cx - (i32)1), (i16)(cy - (i32)5), (i16)2, (i16)7), (i32)255, (i32)255, (i32)255);
            g.fillRectRGB(UXGeom.make((i16)(cx - (i32)1), (i16)(cy + (i32)3), (i16)2, (i16)2), (i32)255, (i32)255, (i32)255);
            }
        u8* s = text.cString();
        Array<Range>* lines = UXTextLayout.wrapFont(s, (i16)((i32)b.w - (i32)44), (i32)UX_BANNER_TEXT);
        i32 y = (i32)7;
        for (u16 i = (u16)0; i < lines.count(); i = i + (u16)1)
            {
            Range* ln = (Range* ?)lines.get(i);
            u8* piece = (u8*)malloc((u32)ln.len + (u32)1);
            for (i32 q = (i32)0; q < ln.len; q = q + (i32)1)
                {
                piece[q] = s[ln.loc + q];
                }
            piece[ln.len] = (u8)0;
            g.drawTextFontRGBA(piece, (i16)36, (i16)y, (u8*)"", (i32)UX_BANNER_TEXT, (i32)UXWEIGHT_SEMIBOLD, false,
                               (k >> (i32)16) & (i32)255, (k >> (i32)8) & (i32)255, k & (i32)255, (i32)255);
            free((pointer)piece);
            y = y + (i32)18;
            }
        }
    }
