// UXTextStyle.xc — how a span of rich text is drawn.  Rich text is a Foundation AttributedString;
// the attributes UXKit gives a meaning to are "bold", "italic", "underline" and "monospace" (Number
// booleans), "pen" (the colour pen, a Number; 1 = ink), "color" (a Number, 0xRRGGBB; none means the
// view's ink), "size" (the point size, a Number; 0 = the view's own), "strike" (a Number boolean),
// "link" (a String, the URL), "font" (a String, the font family; none means the view's), "background"
// (a Number, 0xRRGGBB, the highlight behind the text) and the paragraph attributes "alignment" (a
// Number, UX_ALIGN_*), "quote" (a Number, the block-quote depth, 0-7), "list" (a Number, UX_LIST_*: the
// paragraph is an item of a bulleted or numbered list, its marker the first bytes of its text),
// "heading" (a Number, 1-3: a heading of that level, shown bold and larger) and "indent" (a Number,
// 0-7: the paragraph indented that many steps, apart from any quote), which a text view applies to the
// whole paragraph.  This reads them as one value, for measuring and drawing a run, and sets them
// over a range.
#import "AttributedString.xc"
#import "Number.xc"

#define UX_LIST_NONE 0
#define UX_LIST_BULLET 1
#define UX_LIST_NUMBER 2
#define UX_QUOTE_MAX 7
#define UX_HEADING_MAX 3
#define UX_INDENT_MAX 7

class UXTextStyle : Object
    {
    bool bold;
    bool italic;
    bool underline;
    bool monospace;
    i32 pen;
    i32 color; // 0xRRGGBB, or -1 for the view's ink
    i16 size;
    i32 alignment;
    bool strike;
    i32 quote;    // block-quote depth, 0 = none
    i32 list;     // UX_LIST_*
    String* link; // the URL, or nil
    String* font;   // the font family, or nil for the view's
    i32 background; // the highlight, 0xRRGGBB, or -1 for none
    i32 heading;    // 1-3 a heading of that level, 0 body text
    i32 indent;     // paragraph indent steps, 0-7
    void init(void)
        {
        bold = false;
        italic = false;
        underline = false;
        monospace = false;
        pen = (i32)1;
        color = (i32)-1;
        size = (i16)0;
        alignment = (i32)0;
        strike = false;
        quote = (i32)0;
        list = (i32)UX_LIST_NONE;
        link = (String*)0;
        font = (String*)0;
        background = (i32)-1;
        heading = (i32)0;
        indent = (i32)0;
        }
    // The style an attribute set describes; names it does not have keep their defaults.
    static UXTextStyle* of(Map* attrs)
        {
        UXTextStyle* s = new UXTextStyle();
        if (attrs == (Map*)0)
            {
            return s;
            }
        Number* b = (Number* ?)attrs.get(String.withCString((u8*)"bold"));
        if (b != (Number*)0)
            {
            s.bold = b.asBool();
            }
        Number* it = (Number* ?)attrs.get(String.withCString((u8*)"italic"));
        if (it != (Number*)0)
            {
            s.italic = it.asBool();
            }
        Number* u = (Number* ?)attrs.get(String.withCString((u8*)"underline"));
        if (u != (Number*)0)
            {
            s.underline = u.asBool();
            }
        Number* mo = (Number* ?)attrs.get(String.withCString((u8*)"monospace"));
        if (mo != (Number*)0)
            {
            s.monospace = mo.asBool();
            }
        Number* c = (Number* ?)attrs.get(String.withCString((u8*)"color"));
        if (c != (Number*)0)
            {
            i32 cv = c.value();
            s.color = cv;
            }
        Number* al = (Number* ?)attrs.get(String.withCString((u8*)"alignment"));
        if (al != (Number*)0)
            {
            i32 av = al.value();
            s.alignment = av;
            }
        Number* sk = (Number* ?)attrs.get(String.withCString((u8*)"strike"));
        if (sk != (Number*)0)
            {
            s.strike = sk.asBool();
            }
        Number* q = (Number* ?)attrs.get(String.withCString((u8*)"quote"));
        if (q != (Number*)0)
            {
            i32 qv = q.value();
            s.quote = qv < (i32)0 ? (i32)0 : (qv > (i32)UX_QUOTE_MAX ? (i32)UX_QUOTE_MAX : qv);
            }
        Number* li = (Number* ?)attrs.get(String.withCString((u8*)"list"));
        if (li != (Number*)0)
            {
            i32 lv = li.value();
            s.list = lv;
            }
        String* ln = (String* ?)attrs.get(String.withCString((u8*)"link"));
        if (ln != (String*)0)
            {
            s.link = ln;
            }
        String* fo = (String* ?)attrs.get(String.withCString((u8*)"font"));
        if (fo != (String*)0)
            {
            s.font = fo;
            }
        Number* bg = (Number* ?)attrs.get(String.withCString((u8*)"background"));
        if (bg != (Number*)0)
            {
            i32 bv = bg.value();
            s.background = bv;
            }
        Number* hd = (Number* ?)attrs.get(String.withCString((u8*)"heading"));
        if (hd != (Number*)0)
            {
            i32 hv = hd.value();
            s.heading = hv < (i32)0 ? (i32)0 : (hv > (i32)UX_HEADING_MAX ? (i32)UX_HEADING_MAX : hv);
            }
        Number* ind = (Number* ?)attrs.get(String.withCString((u8*)"indent"));
        if (ind != (Number*)0)
            {
            i32 iv = ind.value();
            s.indent = iv < (i32)0 ? (i32)0 : (iv > (i32)UX_INDENT_MAX ? (i32)UX_INDENT_MAX : iv);
            }
        Number* p = (Number* ?)attrs.get(String.withCString((u8*)"pen"));
        if (p != (Number*)0)
            {
            i32 pv = p.value();
            s.pen = pv;
            }
        Number* z = (Number* ?)attrs.get(String.withCString((u8*)"size"));
        if (z != (Number*)0)
            {
            i16 zv = z.value();
            s.size = zv;
            }
        return s;
        }
    // The style of the byte at `i`.
    static UXTextStyle* at(AttributedString* as, i32 i)
        {
        return UXTextStyle.of(as.attributesAt(i));
        }
    bool sameAs(UXTextStyle* o)
        {
        return o != (UXTextStyle*)0 && bold == o.bold && italic == o.italic && underline == o.underline &&
               monospace == o.monospace && pen == o.pen && color == o.color && size == o.size && alignment == o.alignment &&
               strike == o.strike && quote == o.quote && list == o.list && UXTextStyle.sameLink(link, o.link) &&
               UXTextStyle.sameLink(font, o.font) && background == o.background && heading == o.heading && indent == o.indent;
        }
    // A heading's size at a body size: level 1 nearly twice it, 2 about 1.4 times, 3 about 1.15 times.
    static i32 headingSize(i32 level, i32 body)
        {
        i32 b = body > (i32)0 ? body : (i32)13;
        if (level == (i32)1)
            {
            return (b * (i32)24 + (i32)6) / (i32)13;
            }
        if (level == (i32)2)
            {
            return (b * (i32)18 + (i32)6) / (i32)13;
            }
        if (level == (i32)3)
            {
            return (b * (i32)15 + (i32)6) / (i32)13;
            }
        return b;
        }
    // How it is shown: a heading's text bold and at its heading size unless it has a size of its own.
    UXTextStyle* shown(i32 body)
        {
        if (heading <= (i32)0)
            {
            return self;
            }
        UXTextStyle* s = self.copyStyle();
        s.bold = true;
        if (s.size <= (i16)0)
            {
            s.size = (i16)UXTextStyle.headingSize(heading, body);
            }
        return s;
        }
    UXTextStyle* copyStyle(void)
        {
        UXTextStyle* s = new UXTextStyle();
        s.bold = bold;
        s.italic = italic;
        s.underline = underline;
        s.monospace = monospace;
        s.pen = pen;
        s.color = color;
        s.size = size;
        s.alignment = alignment;
        s.strike = strike;
        s.quote = quote;
        s.list = list;
        s.link = link;
        s.font = font;
        s.background = background;
        s.heading = heading;
        s.indent = indent;
        return s;
        }
    // A list item's marker is the first bytes of its paragraph: "• " (U+2022 and a space) for a bullet,
    // "12. " for a numbered item.  The length of the one at p in text[p..e), or 0.
    static i32 markerLength(u8* text, i32 p, i32 e)
        {
        if (p + (i32)3 < e && text[p] == (u8)226 && text[p + (i32)1] == (u8)128 && text[p + (i32)2] == (u8)162 && text[p + (i32)3] == (u8)32)
            {
            return (i32)4;
            }
        i32 k = p;
        while (k < e && k - p < (i32)6 && text[k] >= (u8)48 && text[k] <= (u8)57)
            {
            k = k + (i32)1;
            }
        if (k > p && k + (i32)1 < e && text[k] == (u8)46 && text[k + (i32)1] == (u8)32)
            {
            return k + (i32)2 - p;
            }
        return (i32)0;
        }
    // UX_LIST_BULLET or UX_LIST_NUMBER, as the marker at p says; UX_LIST_NONE when there is none.
    static i32 markerKind(u8* text, i32 p, i32 e)
        {
        i32 n = UXTextStyle.markerLength(text, p, e);
        if (n == (i32)0)
            {
            return (i32)UX_LIST_NONE;
            }
        return text[p] == (u8)226 ? (i32)UX_LIST_BULLET : (i32)UX_LIST_NUMBER;
        }
    // The marker for an item: "• ", or "n. ".
    static String* marker(i32 kind, i32 n)
        {
        if (kind == (i32)UX_LIST_BULLET)
            {
            u8 bu[5];
            bu[0] = (u8)226; // U+2022, in UTF-8
            bu[1] = (u8)128;
            bu[2] = (u8)162;
            bu[3] = (u8)32;
            bu[4] = (u8)0;
            return String.withCString(&bu[0]);
            }
        u8 b[16];
        i32 k = (i32)15;
        b[k] = (u8)0;
        k = k - (i32)1;
        b[k] = (u8)32;
        k = k - (i32)1;
        b[k] = (u8)46;
        i32 v = n < (i32)1 ? (i32)1 : n;
        while (v > (i32)0 && k > (i32)0)
            {
            k = k - (i32)1;
            b[k] = (u8)((i32)48 + v % (i32)10);
            v = v / (i32)10;
            }
        return String.withCString(&b[k]);
        }
    static bool sameLink(String* a, String* b)
        {
        if (a == (String*)0 || b == (String*)0)
            {
            return a == (String*)0 && b == (String*)0;
            }
        return a.equals(b);
        }
    static void setStrike(AttributedString* as, bool v, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"strike"), Number.withBool(v), Range.make(start, len));
        }
    // depth 0 takes the attribute off
    static void setQuote(AttributedString* as, i32 depth, i32 start, i32 len)
        {
        if (depth <= (i32)0)
            {
            as.removeAttribute(String.withCString((u8*)"quote"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"quote"), Number.with(depth > (i32)UX_QUOTE_MAX ? (i32)UX_QUOTE_MAX : depth), Range.make(start, len));
        }
    // UX_LIST_NONE takes the attribute off
    static void setList(AttributedString* as, i32 kind, i32 start, i32 len)
        {
        if (kind == (i32)UX_LIST_NONE)
            {
            as.removeAttribute(String.withCString((u8*)"list"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"list"), Number.with(kind), Range.make(start, len));
        }
    // nil takes the link off
    static void setLink(AttributedString* as, String* url, i32 start, i32 len)
        {
        if (url == (String*)0)
            {
            as.removeAttribute(String.withCString((u8*)"link"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"link"), url, Range.make(start, len));
        }
    static void setBold(AttributedString* as, bool v, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"bold"), Number.withBool(v), Range.make(start, len));
        }
    static void setItalic(AttributedString* as, bool v, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"italic"), Number.withBool(v), Range.make(start, len));
        }
    static void setPen(AttributedString* as, i32 pen, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"pen"), Number.with(pen), Range.make(start, len));
        }
    static void setSize(AttributedString* as, i16 size, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"size"), Number.with(size), Range.make(start, len));
        }
    static void setUnderline(AttributedString* as, bool v, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"underline"), Number.withBool(v), Range.make(start, len));
        }
    static void setMonospace(AttributedString* as, bool v, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"monospace"), Number.withBool(v), Range.make(start, len));
        }
    // 0xRRGGBB; -1 takes the colour off, back to the view's ink
    static void setColor(AttributedString* as, i32 rgb, i32 start, i32 len)
        {
        if (rgb < (i32)0)
            {
            as.removeAttribute(String.withCString((u8*)"color"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"color"), Number.with(rgb), Range.make(start, len));
        }
    static void setAlignment(AttributedString* as, i32 align, i32 start, i32 len)
        {
        as.setAttribute(String.withCString((u8*)"alignment"), Number.with(align), Range.make(start, len));
        }
    // A font family (nil removes it), a highlight (-1 removes it), a heading level and an indent (0
    // removes either) over a range.
    static void setFont(AttributedString* as, String* family, i32 start, i32 len)
        {
        if (family == (String*)0)
            {
            as.removeAttribute(String.withCString((u8*)"font"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"font"), family, Range.make(start, len));
        }
    static void setBackground(AttributedString* as, i32 rgb, i32 start, i32 len)
        {
        if (rgb < (i32)0)
            {
            as.removeAttribute(String.withCString((u8*)"background"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"background"), Number.with(rgb), Range.make(start, len));
        }
    static void setHeading(AttributedString* as, i32 level, i32 start, i32 len)
        {
        if (level <= (i32)0)
            {
            as.removeAttribute(String.withCString((u8*)"heading"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"heading"), Number.with(level > (i32)UX_HEADING_MAX ? (i32)UX_HEADING_MAX : level), Range.make(start, len));
        }
    static void setIndent(AttributedString* as, i32 steps, i32 start, i32 len)
        {
        if (steps <= (i32)0)
            {
            as.removeAttribute(String.withCString((u8*)"indent"), Range.make(start, len));
            return;
            }
        as.setAttribute(String.withCString((u8*)"indent"), Number.with(steps > (i32)UX_INDENT_MAX ? (i32)UX_INDENT_MAX : steps), Range.make(start, len));
        }
    }
