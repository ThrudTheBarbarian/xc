// UXRichText.xc — draw styled text (a Foundation AttributedString, styled by UXTextStyle) into a
// rectangle: wrapped to its width, each run in its own weight, slant, underline, face, size and colour,
// lines cut off at the bottom.  A table cell's styled value (attributedValueForCell) draws through it,
// and so can any view that wants a few lines of mixed text without a text view.
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXTextStyle.xc"
#import "UXTextLayout.xc"
#import "AttributedString.xc"
#import "Range.xc"
#import "UXLibc.xc"

class UXRichText : Object
    {
    // A line's height: its tallest run plus a little leading.
    static i32 lineHeight(AttributedString* as, Range* ln, i32 baseSize)
        {
        i32 big = baseSize;
        for (i32 i = ln.loc; i < ln.loc + ln.len; i = UXTextLayout.styleEnd(as, i, ln.loc + ln.len))
            {
            UXTextStyle* st = UXTextStyle.at(as, i);
            if ((i32)st.size > big)
                {
                big = (i32)st.size;
                }
            }
        return big + (i32)5;
        }
    // The height the text takes at this width (for a row that sizes to its content).
    static i32 heightIn(AttributedString* as, i16 width, i32 baseSize)
        {
        if (as == (AttributedString*)0 || as.length() == (i32)0)
            {
            return (i32)0;
            }
        Array<Range>* lines = UXTextLayout.wrapAttr(as, width > (i16)8 ? width : (i16)8, baseSize);
        i32 h = (i32)0;
        for (u16 k = (u16)0; k < lines.count(); k = k + (u16)1)
            {
            h = h + UXRichText.lineHeight(as, (Range* ?)lines.get(k), baseSize);
            }
        return h;
        }
    // Draw as into r.  Text with no colour of its own is drawn in ink (0xRRGGBB); text with no size
    // of its own at baseSize.
    static void draw(UXGraphics* g, AttributedString* as, UXRect r, i32 baseSize, i32 ink)
        {
        if (as == (AttributedString*)0 || as.length() == (i32)0)
            {
            return;
            }
        String* textStr = as.text(); // held while its bytes are read
        u8* text = textStr.cString();
        Array<Range>* lines = UXTextLayout.wrapAttr(as, r.w > (i16)8 ? r.w : (i16)8, baseSize);
        i32 y = (i32)r.y;
        for (u16 k = (u16)0; k < lines.count(); k = k + (u16)1)
            {
            Range* ln = (Range* ?)lines.get(k);
            i32 lh = UXRichText.lineHeight(as, ln, baseSize);
            if (y + lh > (i32)r.y + (i32)r.h)
                {
                return; // the next line would not fit
                }
            i32 x = (i32)r.x;
            i32 i = ln.loc;
            while (i < ln.loc + ln.len)
                {
                i32 j = UXTextLayout.styleEnd(as, i, ln.loc + ln.len);
                UXTextStyle* st = UXTextStyle.at(as, i);
                i32 n = j - i;
                u8* piece = (u8*)malloc((u32)n + (u32)1);
                for (i32 q = (i32)0; q < n; q = q + (i32)1)
                    {
                    piece[q] = text[i + q] == (u8)10 ? (u8)32 : text[i + q];
                    }
                piece[n] = (u8)0;
                i32 sz = st.size > (i16)0 ? (i32)st.size : baseSize;
                i32 rgb = st.color >= (i32)0 ? st.color : ink;
                g.drawTextFontRGBA(piece, (i16)x, (i16)(y + lh - sz - (i32)3), st.monospace ? (u8*)"monospace" : (u8*)"", sz,
                                   st.bold ? (i32)UXWEIGHT_BOLD : (i32)UXWEIGHT_NORMAL, st.italic,
                                   (rgb >> (i32)16) & (i32)255, (rgb >> (i32)8) & (i32)255, rgb & (i32)255, (i32)255);
                i32 w = UXTextLayout.spanWidthAttr(as, i, j, baseSize);
                if (st.underline)
                    {
                    g.fillRectRGB(UXGeom.make((i16)x, (i16)(y + lh - (i32)3), (i16)w, (i16)1),
                                  (rgb >> (i32)16) & (i32)255, (rgb >> (i32)8) & (i32)255, rgb & (i32)255);
                    }
                free((pointer)piece);
                x = x + w;
                i = j;
                }
            y = y + lh;
            }
        }
    }
