// test_htmltext.xc — UXHTMLText: styled text written as HTML (paragraphs as divs, alignment, bold,
// italic, underline, colour, size, monospace, escapes, empty paragraphs, runs of spaces) and HTML read
// back as styled text (the common tags, entities, white space, br, paragraphs, scripts dropped), and
// the round trips both ways.
#import <Stdio.xc>
#import "UXHTMLText.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
AttributedString* make(u8* s)
    {
    return AttributedString.withString(String.withCString(s));
    }
void main(void)
    {
    // writing
    AttributedString* as = make((u8*)"Hello bold world\nSecond");
    UXTextStyle.setBold(as, true, (i32)6, (i32)4);
    UXTextStyle.setItalic(as, true, (i32)11, (i32)5);
    UXTextStyle.setColor(as, (i32)$FF0000, (i32)11, (i32)5);
    UXTextStyle.setAlignment(as, (i32)UX_ALIGN_CENTER, (i32)17, (i32)6);
    String* h = UXHTMLText.fromAttributed(as, (i32)13);
    Stdio.printf("  [%s]\n", h.cString());
    ck(same(h.cString(), (u8*)"<div>Hello <b>bold</b> <i><span style=\"color:#ff0000\">world</span></i></div>\n<div style=\"text-align:center\">Second</div>\n"),
       "paragraphs as divs, bold, italic, colour and alignment");
    AttributedString* e = make((u8*)"a < b & \"c\"  d\n\nx");
    UXTextStyle.setMonospace(e, true, (i32)0, (i32)1);
    UXTextStyle.setSize(e, (i16)20, (i32)16, (i32)1);
    UXTextStyle.setUnderline(e, true, (i32)16, (i32)1);
    String* h2 = UXHTMLText.fromAttributed(e, (i32)13);
    Stdio.printf("  [%s]\n", h2.cString());
    ck(same(h2.cString(), (u8*)"<div><span style=\"font-family:monospace\">a</span> &lt; b &amp; &quot;c&quot; &nbsp;d</div>\n<div><br></div>\n<div><u><span style=\"font-size:20px\">x</span></u></div>\n"),
       "escapes, a run of spaces, an empty paragraph, monospace, size and underline");
    ck(same(UXHTMLText.fromAttributed(make((u8*)""), (i32)13).cString(), (u8*)"<div><br></div>\n"), "empty text: one empty paragraph");

    // reading
    AttributedString* r = UXHTMLText.toAttributed((u8*)"<html><head><title>T</title><style>p{}</style></head><body>\n<p>Hi   <b>there</b> &amp;\n <i style=\"color:#f00\">you</i></p><script>alert(1)</script><p style='text-align:center'>caf&#233; &euro;</p>line<br>two</body></html>");
    String* rt = r.text();
    Stdio.printf("  [%s]\n", rt.cString());
    ck(same(rt.cString(), (u8*)"Hi there & you\ncafé €\nline\ntwo"), "text: white space collapsed, entities, paragraphs and br as lines, head and script dropped");
    ck(UXTextStyle.at(r, (i32)3).bold && !UXTextStyle.at(r, (i32)0).bold, "bold where <b> was");
    UXTextStyle* you = UXTextStyle.at(r, (i32)11);
    ck(you.italic && you.color == (i32)$FF0000, "italic and #f00 as red");
    ck(UXTextStyle.at(r, (i32)15).alignment == (i32)UX_ALIGN_CENTER && UXTextStyle.at(r, (i32)0).alignment == (i32)UX_ALIGN_LEFT,
       "a centred paragraph");
    AttributedString* q = UXHTMLText.toAttributed((u8*)"<pre>a  b\n c</pre><font color=\"blue\" size=3>z</font><span style=\"font-size: 18px; font-family: Menlo\">m</span> 5 &lt 6 &bogus; x");
    String* qt = q.text();
    Stdio.printf("  [%s]\n", qt.cString());
    ck(same(qt.cString(), (u8*)"a  b\n c\nzm 5 &lt 6 &bogus; x"), "pre keeps its spaces and lines; an unknown entity stays as typed");
    ck(UXTextStyle.at(q, (i32)0).monospace && UXTextStyle.at(q, (i32)8).color == (i32)$0000FF, "pre is monospace; <font color> is read");
    UXTextStyle* m = UXTextStyle.at(q, (i32)9);
    ck(m.size == (i16)18 && m.monospace, "a span's font-size and a monospace family");

    // round trips
    AttributedString* back = UXHTMLText.toAttributed(h.cString());
    String* bt = back.text();
    ck(same(bt.cString(), (u8*)"Hello bold world\nSecond"), "HTML written, read back: the same text");
    ck(UXTextStyle.at(back, (i32)6).bold && UXTextStyle.at(back, (i32)12).italic && UXTextStyle.at(back, (i32)12).color == (i32)$FF0000 &&
       UXTextStyle.at(back, (i32)18).alignment == (i32)UX_ALIGN_CENTER && !UXTextStyle.at(back, (i32)0).bold,
       "...and the same styles");
    String* again = UXHTMLText.fromAttributed(back, (i32)13);
    ck(same(again.cString(), h.cString()), "...and writes the same HTML again");
    // more than 65,535 changes of style in one paragraph: read to the end (a 16-bit index never
    // ended), in time that grows with the length
    u32 reps = (u32)35000;
    u8* unit = (u8*)"<b>a</b>b";
    u8* many = (u8*)malloc(reps * (u32)9 + (u32)1);
    for (u32 i = (u32)0; i < reps * (u32)9; i++)
        {
        many[i] = unit[i % (u32)9];
        }
    many[reps * (u32)9] = (u8)0;
    AttributedString* ma = UXHTMLText.toAttributed(many);
    ck(ma.length() == (i32)(reps * (u32)2), "70,000 runs of alternating style are read whole");
    ck(UXTextStyle.at(ma, (i32)(reps * (u32)2 - (u32)2)).bold && !UXTextStyle.at(ma, (i32)(reps * (u32)2 - (u32)1)).bold,
       "...with the last run's style right");
    free((pointer)many);
    Stdio.printf(gFails == (i32)0 ? "PASS: HTML text\n" : "FAIL: %d check(s)\n", gFails);
    }
