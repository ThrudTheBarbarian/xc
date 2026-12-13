// UXHTMLText.xc — styled text (an AttributedString of UXTextStyle runs, what UXTextView edits) as HTML,
// and back: what a mail client sends as the text/html part of a message it composed, and what it shows
// in its editor when replying to one.
//
// Writing: each paragraph is a <div> (an empty one holds a <br>), or an <h1>-<h3> for a heading,
// aligned with text-align and indented with margin-left, or an <li>
// of a <ul> or <ol> when it is a list item (its marker is the list's to draw, so it is left out);
// paragraphs quoted to a depth sit in that many <blockquote type="cite">s.  Each run is escaped and
// wrapped in <b>, <i>, <u>, <s>, an <a href> for a link, and a <span> for its colour, size, font
// family (or a monospace face) and highlight.
// Reading takes the same and the common tags around it: b/strong, i/em, u, s/strike/del, a href,
// code/tt/pre, br, p/div/li and h1-h6 as paragraphs (h1-h3 as headings, h4-h6 bold), blockquote (one
// level deeper each), ul and ol (each item gets its marker, numbered in an ol), margin-left as an
// indent, span/font with color, background-color, font-size and font-family,
// entities by name and number; other tags are dropped and their text kept, and a <script>, <style> or
// <head> is dropped whole.  Nothing is fetched, nothing runs: the result is text with styles.
#import "UXTextStyle.xc"
#import "UXTextLayout.xc"
#import "AttributedString.xc"
#import "Range.xc"
#import "UXLibc.xc"

#define UX_HTML_INDENT_PX 40 // a paragraph indent step, as margin-left

// A growing byte buffer, for building text without copying it at every step.
class UXHTMLBuf : Object
    {
    u8* b;
    i32 n;
    i32 cap;
    void init(void)
        {
        cap = (i32)256;
        b = (u8*)malloc((u32)cap);
        n = (i32)0;
        b[0] = (u8)0;
        }
    void dealloc(void)
        {
        free((pointer)b);
        }
    void byte(u8 c)
        {
        if (n + (i32)2 > cap)
            {
            cap = cap * (i32)2;
            b = (u8*)realloc((pointer)b, (u32)cap);
            }
        b[n] = c;
        n = n + (i32)1;
        b[n] = (u8)0;
        }
    void add(u8* s)
        {
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            self.byte(s[i]);
            i = i + (i32)1;
            }
        }
    void addHex2(i32 v)
        {
        u8* hex = (u8*)"0123456789abcdef";
        self.byte(hex[(v >> (i32)4) & (i32)15]);
        self.byte(hex[v & (i32)15]);
        }
    void addInt(i32 v)
        {
        if (v < (i32)0)
            {
            self.byte((u8)45);
            v = (i32)0 - v;
            }
        if (v >= (i32)10)
            {
            self.addInt(v / (i32)10);
            }
        self.byte((u8)((i32)48 + v % (i32)10));
        }
    String* asString(void)
        {
        return String.withCString(b);
        }
    }

class UXHTMLText : Object
    {
    // ---- writing ---------------------------------------------------------------------------
    // as as HTML.  Text at baseSize, in the view's ink, is written without a size or a colour, so the
    // reader's own defaults show it.
    static String* fromAttributed(AttributedString* as, i32 baseSize)
        {
        UXHTMLBuf* o = new UXHTMLBuf();
        if (as == (AttributedString*)0)
            {
            return o.asString();
            }
        String* textStr = as.text(); // held while its bytes are read
        u8* text = textStr.cString();
        i32 len = as.length();
        i32 p = (i32)0;
        i32 depth = (i32)0;             // <blockquote>s open
        i32 inList = (i32)UX_LIST_NONE; // the <ul> or <ol> open
        while (p <= len)
            {
            i32 e = p;
            while (e < len && text[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            if (p == len && p > (i32)0 && text[p - (i32)1] != (u8)10)
                {
                break; // no empty paragraph after the last one
                }
            UXTextStyle* ps = UXTextStyle.at(as, p < len ? p : (len > (i32)0 ? len - (i32)1 : (i32)0));
            if (len == (i32)0)
                {
                ps = new UXTextStyle();
                }
            // a list item only while its marker is there
            i32 ml = ps.list != (i32)UX_LIST_NONE ? UXTextStyle.markerLength(text, p, e) : (i32)0;
            i32 kind = ml > (i32)0 ? ps.list : (i32)UX_LIST_NONE;
            if (inList != (i32)UX_LIST_NONE && (kind != inList || ps.quote != depth))
                {
                o.add(inList == (i32)UX_LIST_NUMBER ? (u8*)"</ol>\n" : (u8*)"</ul>\n");
                inList = (i32)UX_LIST_NONE;
                }
            while (depth > ps.quote)
                {
                o.add((u8*)"</blockquote>\n");
                depth = depth - (i32)1;
                }
            while (depth < ps.quote)
                {
                o.add((u8*)"<blockquote type=\"cite\">\n");
                depth = depth + (i32)1;
                }
            if (kind != (i32)UX_LIST_NONE && inList == (i32)UX_LIST_NONE)
                {
                o.add(kind == (i32)UX_LIST_NUMBER ? (u8*)"<ol>\n" : (u8*)"<ul>\n");
                inList = kind;
                }
            // a heading is an <h1>-<h3> (not in a list); alignment and indent go in its style
            i32 hl = kind == (i32)UX_LIST_NONE ? ps.heading : (i32)0;
            u8* tag = kind != (i32)UX_LIST_NONE ? (u8*)"li" : (hl == (i32)1 ? (u8*)"h1" : (hl == (i32)2 ? (u8*)"h2" : (hl == (i32)3 ? (u8*)"h3" : (u8*)"div")));
            o.byte((u8)60);
            o.add(tag);
            if (ps.alignment != (i32)UX_ALIGN_LEFT || ps.indent > (i32)0)
                {
                o.add((u8*)" style=\"");
                if (ps.alignment == (i32)UX_ALIGN_CENTER)
                    {
                    o.add((u8*)"text-align:center");
                    }
                else if (ps.alignment == (i32)UX_ALIGN_RIGHT)
                    {
                    o.add((u8*)"text-align:right");
                    }
                else if (ps.alignment == (i32)UX_ALIGN_JUSTIFY)
                    {
                    o.add((u8*)"text-align:justify");
                    }
                if (ps.indent > (i32)0)
                    {
                    if (ps.alignment != (i32)UX_ALIGN_LEFT)
                        {
                        o.byte((u8)59);
                        }
                    o.add((u8*)"margin-left:");
                    o.addInt(ps.indent * (i32)UX_HTML_INDENT_PX);
                    o.add((u8*)"px");
                    }
                o.byte((u8)34);
                }
            o.byte((u8)62);
            if (e == p + ml)
                {
                o.add((u8*)"<br>");
                }
            i32 i = p + ml;
            while (i < e)
                {
                i32 j = UXTextLayout.styleEnd(as, i, e);
                UXTextStyle* st = UXTextStyle.at(as, i);
                UXHTMLText.writeRun(o, text, p + ml, i, j, st, baseSize);
                i = j;
                }
            o.add((u8*)"</");
            o.add(tag);
            o.add((u8*)">\n");
            if (e >= len)
                {
                break;
                }
            p = e + (i32)1;
            }
        if (inList != (i32)UX_LIST_NONE)
            {
            o.add(inList == (i32)UX_LIST_NUMBER ? (u8*)"</ol>\n" : (u8*)"</ul>\n");
            }
        while (depth > (i32)0)
            {
            o.add((u8*)"</blockquote>\n");
            depth = depth - (i32)1;
            }
        return o.asString();
        }
    static void writeRun(UXHTMLBuf* o, u8* text, i32 para, i32 i, i32 j, UXTextStyle* st, i32 baseSize)
        {
        bool span = st.color >= (i32)0 || (st.size > (i16)0 && (i32)st.size != baseSize) || st.monospace ||
                    st.font != (String*)0 || st.background >= (i32)0;
        if (st.link != (String*)0)
            {
            o.add((u8*)"<a href=\"");
            u8* u = st.link.cString();
            for (i32 k = (i32)0; u[k] != (u8)0; k = k + (i32)1)
                {
                if (u[k] == (u8)34)
                    {
                    o.add((u8*)"&quot;");
                    }
                else if (u[k] == (u8)38)
                    {
                    o.add((u8*)"&amp;");
                    }
                else if (u[k] == (u8)60)
                    {
                    o.add((u8*)"&lt;");
                    }
                else
                    {
                    o.byte(u[k]);
                    }
                }
            o.add((u8*)"\">");
            }
        if (st.bold)
            {
            o.add((u8*)"<b>");
            }
        if (st.italic)
            {
            o.add((u8*)"<i>");
            }
        if (st.underline)
            {
            o.add((u8*)"<u>");
            }
        if (st.strike)
            {
            o.add((u8*)"<s>");
            }
        if (span)
            {
            o.add((u8*)"<span style=\"");
            bool sep = false;
            if (st.color >= (i32)0)
                {
                o.add((u8*)"color:#");
                o.addHex2((st.color >> (i32)16) & (i32)255);
                o.addHex2((st.color >> (i32)8) & (i32)255);
                o.addHex2(st.color & (i32)255);
                sep = true;
                }
            if (st.size > (i16)0 && (i32)st.size != baseSize)
                {
                if (sep)
                    {
                    o.byte((u8)59);
                    }
                o.add((u8*)"font-size:");
                o.addInt((i32)st.size);
                o.add((u8*)"px");
                sep = true;
                }
            if (st.monospace || st.font != (String*)0)
                {
                if (sep)
                    {
                    o.byte((u8)59);
                    }
                o.add((u8*)"font-family:");
                if (st.font != (String*)0)
                    {
                    // quoted in single quotes (the attribute's are double), any quote in it dropped
                    o.byte((u8)39);
                    u8* fn = st.font.cString();
                    for (i32 k = (i32)0; fn[k] != (u8)0; k = k + (i32)1)
                        {
                        if (fn[k] != (u8)39 && fn[k] != (u8)34 && fn[k] != (u8)60 && fn[k] != (u8)62 && fn[k] != (u8)59)
                            {
                            o.byte(fn[k]);
                            }
                        }
                    o.byte((u8)39);
                    if (st.monospace)
                        {
                        o.add((u8*)",monospace");
                        }
                    }
                else
                    {
                    o.add((u8*)"monospace");
                    }
                sep = true;
                }
            if (st.background >= (i32)0)
                {
                if (sep)
                    {
                    o.byte((u8)59);
                    }
                o.add((u8*)"background-color:#");
                o.addHex2((st.background >> (i32)16) & (i32)255);
                o.addHex2((st.background >> (i32)8) & (i32)255);
                o.addHex2(st.background & (i32)255);
                }
            o.add((u8*)"\">");
            }
        for (i32 k = i; k < j; k = k + (i32)1)
            {
            u8 c = text[k];
            if (c == (u8)38)
                {
                o.add((u8*)"&amp;");
                }
            else if (c == (u8)60)
                {
                o.add((u8*)"&lt;");
                }
            else if (c == (u8)62)
                {
                o.add((u8*)"&gt;");
                }
            else if (c == (u8)34)
                {
                o.add((u8*)"&quot;");
                }
            else if (c == (u8)32 && (k == para || text[k - (i32)1] == (u8)32))
                {
                o.add((u8*)"&nbsp;"); // a run of spaces, or one starting a line, keeps its width
                }
            else
                {
                o.byte(c);
                }
            }
        if (span)
            {
            o.add((u8*)"</span>");
            }
        if (st.strike)
            {
            o.add((u8*)"</s>");
            }
        if (st.underline)
            {
            o.add((u8*)"</u>");
            }
        if (st.italic)
            {
            o.add((u8*)"</i>");
            }
        if (st.bold)
            {
            o.add((u8*)"</b>");
            }
        if (st.link != (String*)0)
            {
            o.add((u8*)"</a>");
            }
        }

    // ---- reading ---------------------------------------------------------------------------
    // HTML as styled text.  Sizes in px or pt are kept; a size the HTML does not give is left to the
    // view's default.
    static AttributedString* toAttributed(u8* html)
        {
        UXHTMLBuf* text = new UXHTMLBuf();
        // the open styles, a stack: what each open tag set (a run takes the top of each)
        UXHTMLState* st = new UXHTMLState();
        Array<UXHTMLRun>* runs = new Array();
        i32 i = (i32)0;
        bool lastSpace = true; // collapse white space, as a browser does
        while (html[i] != (u8)0)
            {
            u8 c = html[i];
            if (c == (u8)60) // <
                {
                i32 end = i + (i32)1;
                while (html[end] != (u8)0 && html[end] != (u8)62)
                    {
                    end = end + (i32)1;
                    }
                if (html[i + (i32)1] == (u8)33) // <!-- --> or <!doctype>
                    {
                    if (html[i + (i32)2] == (u8)45 && html[i + (i32)3] == (u8)45)
                        {
                        i32 k = i + (i32)4;
                        while (html[k] != (u8)0 && !(html[k] == (u8)45 && html[k + (i32)1] == (u8)45 && html[k + (i32)2] == (u8)62))
                            {
                            k = k + (i32)1;
                            }
                        i = html[k] == (u8)0 ? k : k + (i32)3;
                        continue;
                        }
                    i = html[end] == (u8)0 ? end : end + (i32)1;
                    continue;
                    }
                bool closing = html[i + (i32)1] == (u8)47;
                i32 ns = closing ? i + (i32)2 : i + (i32)1;
                u8 name[12];
                i32 nl = (i32)0;
                while (nl < (i32)11 && UXHTMLText.isNameChar(html[ns + nl]))
                    {
                    u8 ch = html[ns + nl];
                    name[nl] = ch >= (u8)65 && ch <= (u8)90 ? ch + (u8)32 : ch;
                    nl = nl + (i32)1;
                    }
                name[nl] = (u8)0;
                u8* nm = &name[0];
                // dropped whole: script, style, head, title
                if (!closing && (UXHTMLText.same(nm, (u8*)"script") || UXHTMLText.same(nm, (u8*)"style") || UXHTMLText.same(nm, (u8*)"head") ||
                                 UXHTMLText.same(nm, (u8*)"title")))
                    {
                    i = UXHTMLText.skipTo(html, end, nm);
                    continue;
                    }
                bool para = UXHTMLText.same(nm, (u8*)"p") || UXHTMLText.same(nm, (u8*)"div") || UXHTMLText.same(nm, (u8*)"li") ||
                            UXHTMLText.same(nm, (u8*)"tr") || UXHTMLText.same(nm, (u8*)"blockquote") || UXHTMLText.same(nm, (u8*)"pre") ||
                            (nl == (i32)2 && name[0] == (u8)104 && name[1] >= (u8)49 && name[1] <= (u8)54);
                if (UXHTMLText.same(nm, (u8*)"br"))
                    {
                    UXHTMLText.addText(text, runs, st, (u8)10);
                    lastSpace = true;
                    }
                else if (para)
                    {
                    // a paragraph starts and ends on a line of its own
                    if (text.n > (i32)0 && text.b[text.n - (i32)1] != (u8)10)
                        {
                        UXHTMLText.addText(text, runs, st, (u8)10);
                        }
                    lastSpace = true;
                    }
                if (closing)
                    {
                    st.pop(nm);
                    }
                else if (html[end - (i32)1] != (u8)47 && !UXHTMLText.same(nm, (u8*)"br") && !UXHTMLText.same(nm, (u8*)"img") &&
                         !UXHTMLText.same(nm, (u8*)"hr") && !UXHTMLText.same(nm, (u8*)"meta") && !UXHTMLText.same(nm, (u8*)"link") &&
                         !UXHTMLText.same(nm, (u8*)"input"))
                    {
                    st.push(nm, html, ns + nl, end);
                    if (UXHTMLText.same(nm, (u8*)"li"))
                        {
                        String* mk = st.nextMarker();
                        if (mk != (String*)0)
                            {
                            u8* mb = mk.cString();
                            for (i32 q = (i32)0; mb[q] != (u8)0; q = q + (i32)1)
                                {
                                UXHTMLText.addText(text, runs, st, mb[q]);
                                }
                            lastSpace = true;
                            }
                        }
                    }
                i = html[end] == (u8)0 ? end : end + (i32)1;
                continue;
                }
            if (c == (u8)38) // &
                {
                i32 used = (i32)0;
                i32 cp = UXHTMLText.entity(html, i, &used);
                if (cp >= (i32)0)
                    {
                    UXHTMLText.addCodepoint(text, runs, st, cp);
                    lastSpace = cp == (i32)32;
                    i = i + used;
                    continue;
                    }
                }
            bool ws = c == (u8)32 || c == (u8)9 || c == (u8)10 || c == (u8)13;
            if (ws && !st.pre())
                {
                if (!lastSpace)
                    {
                    UXHTMLText.addText(text, runs, st, (u8)32);
                    }
                lastSpace = true;
                }
            else
                {
                UXHTMLText.addText(text, runs, st, c);
                lastSpace = false;
                }
            i = i + (i32)1;
            }
        // no trailing line break, as a paragraph's end leaves one
        while (text.n > (i32)0 && text.b[text.n - (i32)1] == (u8)10)
            {
            text.n = text.n - (i32)1;
            text.b[text.n] = (u8)0;
            }
        AttributedString* as = AttributedString.withString(text.asString());
        for (u16 k = (u16)0; k < runs.count(); k = k + (u16)1)
            {
            UXHTMLRun* r = (UXHTMLRun* ?)runs.get(k);
            i32 a = r.start;
            i32 b = r.end < text.n ? r.end : text.n;
            if (b <= a)
                {
                continue;
                }
            UXTextStyle* s = r.style;
            if (s.bold)
                {
                UXTextStyle.setBold(as, true, a, b - a);
                }
            if (s.italic)
                {
                UXTextStyle.setItalic(as, true, a, b - a);
                }
            if (s.underline)
                {
                UXTextStyle.setUnderline(as, true, a, b - a);
                }
            if (s.monospace)
                {
                UXTextStyle.setMonospace(as, true, a, b - a);
                }
            if (s.color >= (i32)0)
                {
                UXTextStyle.setColor(as, s.color, a, b - a);
                }
            if (s.size > (i16)0)
                {
                UXTextStyle.setSize(as, s.size, a, b - a);
                }
            if (s.alignment != (i32)UX_ALIGN_LEFT)
                {
                UXTextStyle.setAlignment(as, s.alignment, a, b - a);
                }
            if (s.strike)
                {
                UXTextStyle.setStrike(as, true, a, b - a);
                }
            if (s.quote > (i32)0)
                {
                UXTextStyle.setQuote(as, s.quote, a, b - a);
                }
            if (s.list != (i32)UX_LIST_NONE)
                {
                UXTextStyle.setList(as, s.list, a, b - a);
                }
            if (s.link != (String*)0)
                {
                UXTextStyle.setLink(as, s.link, a, b - a);
                }
            if (s.font != (String*)0)
                {
                UXTextStyle.setFont(as, s.font, a, b - a);
                }
            if (s.background >= (i32)0)
                {
                UXTextStyle.setBackground(as, s.background, a, b - a);
                }
            if (s.heading > (i32)0)
                {
                UXTextStyle.setHeading(as, s.heading, a, b - a);
                }
            if (s.indent > (i32)0)
                {
                UXTextStyle.setIndent(as, s.indent, a, b - a);
                }
            }
        return as;
        }

    // The text alone, as a text/plain part beside the HTML: styled text's own bytes.
    static String* plainText(AttributedString* as)
        {
        return as == (AttributedString*)0 ? String.withCString((u8*)"") : as.text();
        }

    // ---- reading's helpers -----------------------------------------------------------------
    static void addText(UXHTMLBuf* text, Array<UXHTMLRun>* runs, UXHTMLState* st, u8 c)
        {
        UXTextStyle* s = st.top();
        UXHTMLRun* last = runs.count() > (u16)0 ? (UXHTMLRun* ?)runs.get((u16)(runs.count() - (u16)1)) : (UXHTMLRun*)0;
        if (last == (UXHTMLRun*)0 || last.end != text.n || !last.style.sameAs(s))
            {
            last = new UXHTMLRun();
            last.start = text.n;
            last.style = s;
            runs.add(last);
            }
        text.byte(c);
        last.end = text.n;
        }
    static void addCodepoint(UXHTMLBuf* text, Array<UXHTMLRun>* runs, UXHTMLState* st, i32 cp)
        {
        if (cp == (i32)160)
            {
            cp = (i32)32; // a no-break space reads as a space
            }
        if (cp < (i32)128)
            {
            UXHTMLText.addText(text, runs, st, (u8)cp);
            }
        else if (cp < (i32)2048)
            {
            UXHTMLText.addText(text, runs, st, (u8)((i32)192 | (cp >> (i32)6)));
            UXHTMLText.addText(text, runs, st, (u8)((i32)128 | (cp & (i32)63)));
            }
        else if (cp < (i32)65536)
            {
            UXHTMLText.addText(text, runs, st, (u8)((i32)224 | (cp >> (i32)12)));
            UXHTMLText.addText(text, runs, st, (u8)((i32)128 | ((cp >> (i32)6) & (i32)63)));
            UXHTMLText.addText(text, runs, st, (u8)((i32)128 | (cp & (i32)63)));
            }
        else
            {
            UXHTMLText.addText(text, runs, st, (u8)((i32)240 | (cp >> (i32)18)));
            UXHTMLText.addText(text, runs, st, (u8)((i32)128 | ((cp >> (i32)12) & (i32)63)));
            UXHTMLText.addText(text, runs, st, (u8)((i32)128 | ((cp >> (i32)6) & (i32)63)));
            UXHTMLText.addText(text, runs, st, (u8)((i32)128 | (cp & (i32)63)));
            }
        }
    // An entity at html[i] ('&'): its code point, and how many bytes it took; -1 if it is not one.
    static i32 entity(u8* html, i32 i, i32* used)
        {
        i32 k = i + (i32)1;
        if (html[k] == (u8)35) // &#
            {
            k = k + (i32)1;
            i32 v = (i32)0;
            bool hex = html[k] == (u8)120 || html[k] == (u8)88;
            if (hex)
                {
                k = k + (i32)1;
                }
            i32 digits = (i32)0;
            while (true)
                {
                u8 c = html[k];
                i32 d = (i32)-1;
                if (c >= (u8)48 && c <= (u8)57)
                    {
                    d = (i32)c - (i32)48;
                    }
                else if (hex && c >= (u8)97 && c <= (u8)102)
                    {
                    d = (i32)c - (i32)87;
                    }
                else if (hex && c >= (u8)65 && c <= (u8)70)
                    {
                    d = (i32)c - (i32)55;
                    }
                if (d < (i32)0 || digits > (i32)7)
                    {
                    break;
                    }
                v = v * (hex ? (i32)16 : (i32)10) + d;
                digits = digits + (i32)1;
                k = k + (i32)1;
                }
            if (digits == (i32)0)
                {
                return (i32)-1;
                }
            if (html[k] == (u8)59)
                {
                k = k + (i32)1;
                }
            used[0] = k - i;
            return v > (i32)0 && v <= (i32)$10FFFF ? v : (i32)65533;
            }
        u8 nm[10];
        i32 n = (i32)0;
        while (n < (i32)9 && UXHTMLText.isNameChar(html[k + n]))
            {
            nm[n] = html[k + n];
            n = n + (i32)1;
            }
        nm[n] = (u8)0;
        if (html[k + n] != (u8)59)
            {
            return (i32)-1;
            }
        used[0] = n + (i32)2;
        u8* s = &nm[0];
        if (UXHTMLText.same(s, (u8*)"amp")) { return (i32)38; }
        if (UXHTMLText.same(s, (u8*)"lt")) { return (i32)60; }
        if (UXHTMLText.same(s, (u8*)"gt")) { return (i32)62; }
        if (UXHTMLText.same(s, (u8*)"quot")) { return (i32)34; }
        if (UXHTMLText.same(s, (u8*)"apos")) { return (i32)39; }
        if (UXHTMLText.same(s, (u8*)"nbsp")) { return (i32)160; }
        if (UXHTMLText.same(s, (u8*)"copy")) { return (i32)169; }
        if (UXHTMLText.same(s, (u8*)"reg")) { return (i32)174; }
        if (UXHTMLText.same(s, (u8*)"hellip")) { return (i32)8230; }
        if (UXHTMLText.same(s, (u8*)"mdash")) { return (i32)8212; }
        if (UXHTMLText.same(s, (u8*)"ndash")) { return (i32)8211; }
        if (UXHTMLText.same(s, (u8*)"lsquo")) { return (i32)8216; }
        if (UXHTMLText.same(s, (u8*)"rsquo")) { return (i32)8217; }
        if (UXHTMLText.same(s, (u8*)"ldquo")) { return (i32)8220; }
        if (UXHTMLText.same(s, (u8*)"rdquo")) { return (i32)8221; }
        if (UXHTMLText.same(s, (u8*)"euro")) { return (i32)8364; }
        if (UXHTMLText.same(s, (u8*)"pound")) { return (i32)163; }
        return (i32)-1; // unknown: the '&' stays as typed
        }
    // Past the end tag of `name`, from html[from]; the end of the text if it is not closed.
    static i32 skipTo(u8* html, i32 from, u8* name)
        {
        i32 k = from;
        i32 nl = UXHTMLText.len(name);
        while (html[k] != (u8)0)
            {
            if (html[k] == (u8)60 && html[k + (i32)1] == (u8)47)
                {
                bool m = true;
                for (i32 q = (i32)0; q < nl; q = q + (i32)1)
                    {
                    u8 c = html[k + (i32)2 + q];
                    c = c >= (u8)65 && c <= (u8)90 ? c + (u8)32 : c;
                    if (c != name[q])
                        {
                        m = false;
                        break;
                        }
                    }
                if (m)
                    {
                    while (html[k] != (u8)0 && html[k] != (u8)62)
                        {
                        k = k + (i32)1;
                        }
                    return html[k] == (u8)0 ? k : k + (i32)1;
                    }
                }
            k = k + (i32)1;
            }
        return k;
        }
    static bool isNameChar(u8 c)
        {
        return (c >= (u8)97 && c <= (u8)122) || (c >= (u8)65 && c <= (u8)90) || (c >= (u8)48 && c <= (u8)57);
        }
    static bool same(u8* a, u8* b)
        {
        i32 i = (i32)0;
        while (a[i] != (u8)0 && a[i] == b[i])
            {
            i = i + (i32)1;
            }
        return a[i] == b[i];
        }
    static i32 len(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    }

// A run of read text and its style.
class UXHTMLRun : Object
    {
    i32 start;
    i32 end;
    UXTextStyle* style;
    }

// The open tags while reading, each with the style it leaves in force.
class UXHTMLOpen : Object
    {
    u8 name[12];
    UXTextStyle* style;
    bool pre;
    i32 items; // an <ol>'s or <ul>'s items so far
    }
class UXHTMLState : Object
    {
    Array<UXHTMLOpen>* open;
    UXTextStyle* base;
    void init(void)
        {
        open = new Array();
        base = new UXTextStyle();
        }
    UXTextStyle* top(void)
        {
        return open.count() == (u16)0 ? base : ((UXHTMLOpen* ?)open.get((u16)(open.count() - (u16)1))).style;
        }
    bool pre(void)
        {
        return open.count() > (u16)0 && ((UXHTMLOpen* ?)open.get((u16)(open.count() - (u16)1))).pre;
        }
    // A tag opens: the style in force with what it adds; its attributes are html[a..e).
    void push(u8* nm, u8* html, i32 a, i32 e)
        {
        UXTextStyle* was = self.top();
        UXTextStyle* s = new UXTextStyle();
        s.bold = was.bold;
        s.italic = was.italic;
        s.underline = was.underline;
        s.monospace = was.monospace;
        s.color = was.color;
        s.size = was.size;
        s.alignment = was.alignment;
        s.strike = was.strike;
        s.quote = was.quote;
        s.list = was.list;
        s.link = was.link;
        s.font = was.font;
        s.background = was.background;
        s.heading = was.heading;
        s.indent = was.indent;
        UXHTMLOpen* o = new UXHTMLOpen();
        o.pre = self.pre();
        bool hTag = nm[0] == (u8)104 && nm[1] >= (u8)49 && nm[1] <= (u8)54 && nm[2] == (u8)0;
        if (hTag && nm[1] <= (u8)51)
            {
            s.heading = (i32)nm[1] - (i32)48; // h1-h3: a heading of that level
            }
        if (UXHTMLText.same(nm, (u8*)"b") || UXHTMLText.same(nm, (u8*)"strong") || (hTag && nm[1] > (u8)51))
            {
            s.bold = true; // h4-h6 read as bold text
            }
        if (UXHTMLText.same(nm, (u8*)"i") || UXHTMLText.same(nm, (u8*)"em"))
            {
            s.italic = true;
            }
        if (UXHTMLText.same(nm, (u8*)"a"))
            {
            String* href = UXHTMLState.hrefOf(html, a, e);
            if (href != (String*)0)
                {
                s.link = href;
                }
            else
                {
                s.underline = true; // an anchor with no address, shown as it was
                }
            }
        if (UXHTMLText.same(nm, (u8*)"u"))
            {
            s.underline = true;
            }
        if (UXHTMLText.same(nm, (u8*)"s") || UXHTMLText.same(nm, (u8*)"strike") || UXHTMLText.same(nm, (u8*)"del"))
            {
            s.strike = true;
            }
        if (UXHTMLText.same(nm, (u8*)"blockquote") && s.quote < (i32)UX_QUOTE_MAX)
            {
            s.quote = s.quote + (i32)1;
            }
        if (UXHTMLText.same(nm, (u8*)"ul"))
            {
            s.list = (i32)UX_LIST_BULLET;
            }
        if (UXHTMLText.same(nm, (u8*)"ol"))
            {
            s.list = (i32)UX_LIST_NUMBER;
            }
        if (UXHTMLText.same(nm, (u8*)"code") || UXHTMLText.same(nm, (u8*)"tt") || UXHTMLText.same(nm, (u8*)"pre"))
            {
            s.monospace = true;
            }
        if (UXHTMLText.same(nm, (u8*)"pre"))
            {
            o.pre = true;
            }
        if (UXHTMLText.same(nm, (u8*)"p") || UXHTMLText.same(nm, (u8*)"div") || UXHTMLText.same(nm, (u8*)"li") || hTag)
            {
            s.alignment = (i32)UX_ALIGN_LEFT; // a paragraph sets its own
            s.indent = (i32)0;
            if (!hTag || nm[1] > (u8)51)
                {
                s.heading = (i32)0;
                }
            }
        UXHTMLState.readAttrs(s, html, a, e);
        o.style = s;
        i32 k = (i32)0;
        while (nm[k] != (u8)0 && k < (i32)11)
            {
            o.name[k] = nm[k];
            k = k + (i32)1;
            }
        o.name[k] = (u8)0;
        open.add(o);
        }
    // An <li> opens: the marker its list gives it ("• ", or the next number in an <ol>); nil outside
    // a list.
    String* nextMarker(void)
        {
        i32 k = (i32)open.count() - (i32)1;
        while (k >= (i32)0)
            {
            UXHTMLOpen* o = (UXHTMLOpen* ?)open.get((u16)k);
            bool ol = UXHTMLText.same(&o.name[0], (u8*)"ol");
            if (ol || UXHTMLText.same(&o.name[0], (u8*)"ul"))
                {
                o.items = o.items + (i32)1;
                return UXTextStyle.marker(ol ? (i32)UX_LIST_NUMBER : (i32)UX_LIST_BULLET, o.items);
                }
            k = k - (i32)1;
            }
        return (String*)0;
        }
    // href="..." (or '...', or bare) in a tag's attributes html[a..e), &amp; read as &; nil without one.
    static String* hrefOf(u8* html, i32 a, i32 e)
        {
        i32 k = a;
        while (k + (i32)4 < e)
            {
            if (UXHTMLState.at(html, k, e, (u8*)"href") && (k == a || html[k - (i32)1] == (u8)32 || html[k - (i32)1] == (u8)9 || html[k - (i32)1] == (u8)10))
                {
                i32 q = k + (i32)4;
                while (q < e && html[q] == (u8)32)
                    {
                    q = q + (i32)1;
                    }
                if (q >= e || html[q] != (u8)61)
                    {
                    return (String*)0;
                    }
                q = q + (i32)1;
                while (q < e && html[q] == (u8)32)
                    {
                    q = q + (i32)1;
                    }
                u8 quote = q < e && (html[q] == (u8)34 || html[q] == (u8)39) ? html[q] : (u8)0;
                if (quote != (u8)0)
                    {
                    q = q + (i32)1;
                    }
                UXHTMLBuf* b = new UXHTMLBuf();
                while (q < e && (quote != (u8)0 ? html[q] != quote : (html[q] != (u8)32 && html[q] != (u8)62 && html[q] != (u8)47)))
                    {
                    if (html[q] == (u8)38 && UXHTMLState.at(html, q, e, (u8*)"&amp;"))
                        {
                        b.byte((u8)38);
                        q = q + (i32)5;
                        continue;
                        }
                    b.byte(html[q]);
                    q = q + (i32)1;
                    }
                return b.asString();
                }
            k = k + (i32)1;
            }
        return (String*)0;
        }
    // A tag closes: back to the nearest open one of that name (one left open inside it goes too).
    void pop(u8* nm)
        {
        i32 k = (i32)open.count() - (i32)1;
        while (k >= (i32)0)
            {
            UXHTMLOpen* o = (UXHTMLOpen* ?)open.get((u16)k);
            if (UXHTMLText.same(&o.name[0], nm))
                {
                while ((i32)open.count() > k)
                    {
                    open.removeAt((u32)((i32)open.count() - (i32)1));
                    }
                return;
                }
            k = k - (i32)1;
            }
        }
    // style="color:#...; font-size:...; font-family:...; text-align:...", <font color= size=>.
    static void readAttrs(UXTextStyle* s, u8* html, i32 a, i32 e)
        {
        i32 k = a;
        while (k < e)
            {
            if (UXHTMLState.at(html, k, e, (u8*)"color") && !UXHTMLState.at(html, k - (i32)1, e, (u8*)"-"))
                {
                i32 v = UXHTMLState.colorAt(html, k + (i32)5, e);
                if (v >= (i32)0)
                    {
                    s.color = v;
                    }
                }
            if (UXHTMLState.at(html, k, e, (u8*)"font-size"))
                {
                i32 q = k + (i32)9;
                while (q < e && (html[q] == (u8)58 || html[q] == (u8)32))
                    {
                    q = q + (i32)1;
                    }
                i32 v = (i32)0;
                while (q < e && html[q] >= (u8)48 && html[q] <= (u8)57)
                    {
                    v = v * (i32)10 + (i32)html[q] - (i32)48;
                    q = q + (i32)1;
                    }
                if (v > (i32)0 && v < (i32)200)
                    {
                    s.size = (i16)v;
                    }
                }
            if (UXHTMLState.at(html, k, e, (u8*)"background-color") || UXHTMLState.at(html, k, e, (u8*)"background:"))
                {
                i32 v = UXHTMLState.colorAt(html, k + (UXHTMLState.at(html, k, e, (u8*)"background-color") ? (i32)16 : (i32)10), e);
                if (v >= (i32)0)
                    {
                    s.background = v;
                    }
                }
            if (UXHTMLState.at(html, k, e, (u8*)"margin-left") || UXHTMLState.at(html, k, e, (u8*)"padding-left"))
                {
                i32 q = k + (UXHTMLState.at(html, k, e, (u8*)"margin-left") ? (i32)11 : (i32)12);
                while (q < e && (html[q] == (u8)58 || html[q] == (u8)32))
                    {
                    q = q + (i32)1;
                    }
                i32 v = (i32)0;
                while (q < e && html[q] >= (u8)48 && html[q] <= (u8)57)
                    {
                    v = v * (i32)10 + (i32)html[q] - (i32)48;
                    q = q + (i32)1;
                    }
                if (UXHTMLState.at(html, q, e, (u8*)"em"))
                    {
                    v = v * (i32)16; // an em as 16px
                    }
                i32 steps = (v + (i32)UX_HTML_INDENT_PX / (i32)2) / (i32)UX_HTML_INDENT_PX;
                if (v > (i32)0 && steps == (i32)0)
                    {
                    steps = (i32)1;
                    }
                s.indent = steps > (i32)UX_INDENT_MAX ? (i32)UX_INDENT_MAX : steps;
                }
            if (UXHTMLState.at(html, k, e, (u8*)"font-family") || UXHTMLState.at(html, k, e, (u8*)"face="))
                {
                // the first family named: quoted or not; monospace and its common faces as monospace
                i32 q = k + (UXHTMLState.at(html, k, e, (u8*)"face=") ? (i32)5 : (i32)11);
                while (q < e && (html[q] == (u8)58 || html[q] == (u8)32 || html[q] == (u8)34 || html[q] == (u8)39 || html[q] == (u8)38))
                    {
                    if (html[q] == (u8)38) // &quot; around a name
                        {
                        while (q < e && html[q] != (u8)59)
                            {
                            q = q + (i32)1;
                            }
                        }
                    q = q + (i32)1;
                    }
                i32 st = q;
                while (q < e && html[q] != (u8)44 && html[q] != (u8)59 && html[q] != (u8)34 && html[q] != (u8)39 && html[q] != (u8)38)
                    {
                    q = q + (i32)1;
                    }
                i32 en = q;
                while (en > st && html[en - (i32)1] == (u8)32)
                    {
                    en = en - (i32)1;
                    }
                // the generic monospace and the plain faces mail uses for code (Courier, Menlo, Monaco,
                // Consolas) as monospace; any other named family (Courier New among them) as itself
                if (UXHTMLState.named(html, st, en, (u8*)"monospace") || UXHTMLState.named(html, st, en, (u8*)"courier") ||
                    UXHTMLState.named(html, st, en, (u8*)"menlo") || UXHTMLState.named(html, st, en, (u8*)"monaco") ||
                    UXHTMLState.named(html, st, en, (u8*)"consolas") || UXHTMLState.named(html, st, en, (u8*)"ui-monospace"))
                    {
                    s.monospace = true;
                    }
                else if (en > st && !UXHTMLState.at(html, st, en, (u8*)"sans-serif") && !UXHTMLState.at(html, st, en, (u8*)"serif") &&
                         !UXHTMLState.at(html, st, en, (u8*)"-apple-system") && !UXHTMLState.at(html, st, en, (u8*)"system-ui") &&
                         !UXHTMLState.at(html, st, en, (u8*)"inherit"))
                    {
                    s.font = String.withBytes(html + st, (u32)(en - st));
                    }
                // a named family with monospace after it, as the writer puts a monospace run's
                i32 r = q;
                while (r < e && html[r] != (u8)59 && html[r] != (u8)34)
                    {
                    if (UXHTMLState.at(html, r, e, (u8*)"monospace"))
                        {
                        s.monospace = true;
                        }
                    r = r + (i32)1;
                    }
                k = q > k ? q - (i32)1 : k;
                }
            else if (UXHTMLState.at(html, k, e, (u8*)"monospace") || UXHTMLState.at(html, k, e, (u8*)"courier") ||
                UXHTMLState.at(html, k, e, (u8*)"menlo"))
                {
                s.monospace = true;
                }
            if (UXHTMLState.at(html, k, e, (u8*)"text-align"))
                {
                i32 q = k + (i32)10;
                while (q < e && (html[q] == (u8)58 || html[q] == (u8)32))
                    {
                    q = q + (i32)1;
                    }
                if (UXHTMLState.at(html, q, e, (u8*)"center"))
                    {
                    s.alignment = (i32)UX_ALIGN_CENTER;
                    }
                else if (UXHTMLState.at(html, q, e, (u8*)"right"))
                    {
                    s.alignment = (i32)UX_ALIGN_RIGHT;
                    }
                else if (UXHTMLState.at(html, q, e, (u8*)"justify"))
                    {
                    s.alignment = (i32)UX_ALIGN_JUSTIFY;
                    }
                }
            k = k + (i32)1;
            }
        }
    // Whether html[k..e) is the word w and nothing more, any case.
    static bool named(u8* html, i32 k, i32 e, u8* w)
        {
        i32 n = (i32)0;
        while (w[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return e - k == n && UXHTMLState.at(html, k, e, w);
        }
    static bool at(u8* html, i32 k, i32 e, u8* w)
        {
        if (k < (i32)0)
            {
            return false;
            }
        i32 i = (i32)0;
        while (w[i] != (u8)0)
            {
            if (k + i >= e)
                {
                return false;
                }
            u8 c = html[k + i];
            c = c >= (u8)65 && c <= (u8)90 ? c + (u8)32 : c;
            if (c != w[i])
                {
                return false;
                }
            i = i + (i32)1;
            }
        return true;
        }
    // After "color": ':' or '=', quotes, then #rgb, #rrggbb or a few names; -1 if none.
    static i32 colorAt(u8* html, i32 k, i32 e)
        {
        while (k < e && (html[k] == (u8)58 || html[k] == (u8)61 || html[k] == (u8)32 || html[k] == (u8)34 || html[k] == (u8)39))
            {
            k = k + (i32)1;
            }
        if (k < e && html[k] == (u8)35)
            {
            i32 v = (i32)0;
            i32 n = (i32)0;
            k = k + (i32)1;
            while (k < e && n < (i32)6)
                {
                u8 c = html[k];
                i32 d = (i32)-1;
                if (c >= (u8)48 && c <= (u8)57) { d = (i32)c - (i32)48; }
                else if (c >= (u8)97 && c <= (u8)102) { d = (i32)c - (i32)87; }
                else if (c >= (u8)65 && c <= (u8)70) { d = (i32)c - (i32)55; }
                if (d < (i32)0)
                    {
                    break;
                    }
                v = v * (i32)16 + d;
                n = n + (i32)1;
                k = k + (i32)1;
                }
            if (n == (i32)3)
                {
                i32 r = (v >> (i32)8) & (i32)15;
                i32 g = (v >> (i32)4) & (i32)15;
                i32 b = v & (i32)15;
                return (r * (i32)17 << (i32)16) | (g * (i32)17 << (i32)8) | (b * (i32)17);
                }
            return n == (i32)6 ? v : (i32)-1;
            }
        if (UXHTMLState.at(html, k, e, (u8*)"red")) { return (i32)$FF0000; }
        if (UXHTMLState.at(html, k, e, (u8*)"blue")) { return (i32)$0000FF; }
        if (UXHTMLState.at(html, k, e, (u8*)"green")) { return (i32)$008000; }
        if (UXHTMLState.at(html, k, e, (u8*)"black")) { return (i32)$000000; }
        if (UXHTMLState.at(html, k, e, (u8*)"gray") || UXHTMLState.at(html, k, e, (u8*)"grey")) { return (i32)$808080; }
        return (i32)-1;
        }
    }
