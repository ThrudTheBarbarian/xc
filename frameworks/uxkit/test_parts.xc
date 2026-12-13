// test_parts.xc — documents with live parts (UXParts, run_parts.sh): a message's HTML read into text,
// parts and images (each part's source and picture asked of the provider; upper-case tags, single
// quotes and entities read; a remote image dropped); written back as HTML whose part is an image any
// mail app shows, carrying the part's content id and type; its MIME parts (source, picture, image); its
// text/plain alternative; a part inserted from a registered kind with a fresh content id and the kind's
// size; an edited part's source and its new picture taken from its live view; ports read from a source's
// export and import lines (every mode, union types, labels) and written into one, a kind's own ports and
// values; a document-level data part (the graph) kept byte for byte through mimeParts and fromHTML.
#import <Stdio.xc>
#import "UXParts.xc"
#import "UXPng.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
Data* bytesOf(u8* s)
    {
    return Data.withBytes(s, (u32)UXHTMLText.len(s));
    }
// the message's MIME parts, as a mail store answers them
class Store : Object<UXHTMLViewDelegate>
    {
    i32 asked;
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        asked = asked + (i32)1;
        UXHTMLResource* r = new UXHTMLResource();
        if (String.withCString(url).equals(String.withCString((u8*)"cid:q4@x")))
            {
            r.bytes = bytesOf((u8*)"A1=North\nB1=120\n");
            r.mimeType = (u8*)"application/vnd.e3.cells";
            return r;
            }
        if (String.withCString(url).equals(String.withCString((u8*)"cid:q4.pic@x")) || String.withCString(url).equals(String.withCString((u8*)"cid:logo@x")))
            {
            r.bytes = UXPngEncode.encode(UXImage.make((i32)2, (i32)2));
            r.mimeType = (u8*)"image/png";
            return r;
            }
        return (UXHTMLResource*)0;
        }
    }
// a part kind for the test: its view keeps the source as text, and draws a picture of a known colour
class NoteView : UXView
    {
    String* words;
    }
class NoteKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.note";
        }
    u8* partName(void)
        {
        return (u8*)"Note";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        NoteView* v = new NoteView();
        v.words = String.withBytes(source.bytes(), source.length());
        return v;
        }
    Data* partSource(UXView* v)
        {
        NoteView* n = (NoteView*)v;
        return Data.withBytes(n.words.cString(), n.words.byteLength());
        }
    UXImage* partPreview(UXView* v, i32 w, i32 h)
        {
        UXImage* im = UXImage.make((i32)4, (i32)3);
        for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
            {
            im.px[i] = (u32)$FF3366CC;
            }
        return im;
        }
    Data* newPartSource(void)
        {
        return bytesOf((u8*)"a new note");
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)90;
        }
    u8* partVersion(void)
        {
        return (u8*)"1.2";
        }
    }

// a kind that says how a toolbar shows it: an icon name, a picture of its own and a summary
class PlotKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.plot";
        }
    u8* partName(void)
        {
        return (u8*)"Plot";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new NoteView();
        }
    u8* partIcon(void)
        {
        return (u8*)"chart";
        }
    UXImage* partIconImage(void)
        {
        return UXImage.make((i32)16, (i32)16);
        }
    u8* partSummary(void)
        {
        return (u8*)"Insert a plot";
        }
    }

// a store answering from a document's own MIME parts, as a received message's are read back
class PartsStore : Object<UXHTMLViewDelegate>
    {
    Array<UXDocMimePart>* parts;
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        for (u32 i = (u32)0; parts != (Array<UXDocMimePart>*)0 && i < parts.count(); i = i + (u32)1)
            {
            UXDocMimePart* m = parts.get(i);
            if (String.withFormat("cid:%s", m.cid.cString()).equals(String.withCString(url)))
                {
                UXHTMLResource* r = new UXHTMLResource();
                r.bytes = m.bytes;
                r.mimeType = m.type.copyCString();
                return r;
                }
            }
        return (UXHTMLResource*)0;
        }
    }
// a kind that declares its ports its own way and answers values (a math part, say)
class SumKind : Object<UXPartKind>
    {
    String* lastPort;
    Object* lastValue;
    u8* partType(void)
        {
        return (u8*)"application/x-sum";
        }
    u8* partName(void)
        {
        return (u8*)"Sum";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new UXView();
        }
    u8* partGrammar(void)
        {
        return (u8*)"sum 2.1";
        }
    u8* partGrammarURL(void)
        {
        return (u8*)"https://example.com/sum-2.1";
        }
    Array<UXPartPort>* partPorts(Data* source)
        {
        Array<UXPartPort>* a = new Array();
        a.add(UXPartPort.input((u8*)"x", (u8*)"scalar", (u8*)"required", (u8*)"X"));
        a.add(UXPartPort.output((u8*)"total", (u8*)"scalar", (u8*)"x+1", (u8*)""));
        return a;
        }
    Object* partOutput(UXView* v, u8* port)
        {
        return (Object*)String.withFormat("value of %s", port);
        }
    void partInput(UXView* v, u8* port, Object* value)
        {
        lastPort = String.withCString(port);
        lastValue = value;
        }
    }
// a kind with none of that: the standard lines answer for it
class PlainKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/x-plain";
        }
    u8* partName(void)
        {
        return (u8*)"Plain";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new UXView();
        }
    }
String* textOf(Data* d)
    {
    return String.withBytes(d.bytes(), d.length());
    }
bool sameBytes(Data* a, Data* b)
    {
    if (a == (Data*)0 || b == (Data*)0 || a.length() != b.length())
        {
        return false;
        }
    for (u32 i = (u32)0; i < a.length(); i = i + (u32)1)
        {
        if (a.bytes()[i] != b.bytes()[i])
            {
            return false;
            }
        }
    return true;
    }
void testPorts(void)
    {
    Stdio.printf("-- ports\n");
    u8* src = (u8*)"Sales\nexport totals table A1:C6 \"Monthly \\\"spend\\\"\"\n  import rate scalar optional\n"
                   "import next series|vector variadic \"Add series\"\nexport broken table\nA1=3\n";
    Array<UXPartPort>* ps = UXParts.standardPorts(bytesOf(src));
    ck(ps.count() == (u32)3, "three port lines read; a line missing a field is no port");
    UXPartPort* p0 = ps.count() > (u32)0 ? ps.get((u32)0) : (UXPartPort*)0;
    ck(p0 != (UXPartPort*)0 && p0.isExport && p0.ident.equals(String.withCString((u8*)"totals")) && p0.type.equals(String.withCString((u8*)"table"))
       && p0.binding.equals(String.withCString((u8*)"A1:C6")) && p0.label.equals(String.withCString((u8*)"Monthly \"spend\"")),
       "an export: id, type, binding, and its label with escaped quotes");
    UXPartPort* p1 = ps.count() > (u32)1 ? ps.get((u32)1) : (UXPartPort*)0;
    ck(p1 != (UXPartPort*)0 && !p1.isExport && p1.mode.equals(String.withCString((u8*)"optional")) && p1.label.byteLength() == (u32)0,
       "an import indented, optional, with no label");
    UXPartPort* p2 = ps.count() > (u32)2 ? ps.get((u32)2) : (UXPartPort*)0;
    ck(p2 != (UXPartPort*)0 && p2.isVariadic() && p2.types().count() == (u32)2 && p2.takes((u8*)"series") && p2.takes((u8*)"vector") && !p2.takes((u8*)"table"),
       "a variadic import with a union type: series|vector");
    ck(p0 != (UXPartPort*)0 && p0.line().equals(String.withCString((u8*)"export totals table A1:C6 \"Monthly \\\"spend\\\"\"")),
       "a port written back as its standard line");

    Array<UXPartPort>* add = new Array();
    add.add(UXPartPort.output((u8*)"out_2", (u8*)"table", (u8*)"A1:B2", (u8*)"Q"));
    add.add(UXPartPort.input((u8*)"next", (u8*)"series", (u8*)"variadic", (u8*)""));
    Data* re = UXParts.withStandardPorts(bytesOf(src), add);
    ck(textOf(re).equals(String.withCString((u8*)"Sales\nexport totals table A1:C6 \"Monthly \\\"spend\\\"\"\n  import rate scalar optional\n"
                                                    "import next series|vector variadic \"Add series\"\nexport out_2 table A1:B2 \"Q\"\nexport broken table\nA1=3\n")),
       "a new export line written after the last port line; an id already declared is left out; the rest kept");
    Data* re2 = UXParts.withStandardPorts(bytesOf((u8*)"A1=3"), add);
    ck(textOf(re2).equals(String.withCString((u8*)"A1=3\nexport out_2 table A1:B2 \"Q\"\nimport next series variadic\n")),
       "a source with no ports and no final newline: the lines go at the end, each on its own");

    SumKind* sk = new SumKind();
    PlainKind* pk = new PlainKind();
    Array<UXPartPort>* own = UXParts.portsOf((UXPartKind*)sk, bytesOf(src));
    ck(own.count() == (u32)2 && own.get((u32)0).ident.equals(String.withCString((u8*)"x")), "a kind's own partPorts answers for it");
    ck(UXParts.portsOf((UXPartKind*)pk, bytesOf(src)).count() == (u32)3, "a kind without partPorts: the standard lines");
    Object* out = UXParts.outputOf((UXPartKind*)sk, new UXView(), (u8*)"total");
    ck(out != (Object*)0 && ((String*)out).equals(String.withCString((u8*)"value of total")), "an output port's value, opaque to UXKit");
    ck(UXParts.outputOf((UXPartKind*)pk, new UXView(), (u8*)"total") == (Object*)0, "...nil from a kind without partOutput");
    Object* v = (Object*)String.withCString((u8*)"42");
    ck(UXParts.inputTo((UXPartKind*)sk, new UXView(), (u8*)"x", v) && sk.lastPort.equals(String.withCString((u8*)"x")) && sk.lastValue == v,
       "a wired value delivered to an input port");
    ck(!UXParts.inputTo((UXPartKind*)pk, new UXView(), (u8*)"x", v), "...refused by a kind without partInput");
    ck(UXParts.grammarOf((UXPartKind*)sk).equals(String.withCString((u8*)"sum 2.1")) && UXParts.grammarURLOf((UXPartKind*)sk).equals(String.withCString((u8*)"https://example.com/sum-2.1"))
       && UXParts.grammarOf((UXPartKind*)pk) == (String*)0, "the part's language and its grammar's link; nil without");
    }
void testDataParts(void)
    {
    Stdio.printf("-- document-level data parts\n");
    UXDoc* d = UXDoc.fromHTML((u8*)"<p>Hi</p>", (UXHTMLViewDelegate*)new PartsStore());
    u8* g = (u8*)"e3graph 1.0\nwire p1@e3#out -> p2@e3#series_1\nfuture-keyword kept as is\n";
    d.setDataPart((u8*)"cid:<graph@e3>", (u8*)"application/vnd.e3.graph; version=1.0", bytesOf(g));
    UXDocMimePart* gp = d.dataPart((u8*)"graph@e3");
    ck(gp != (UXDocMimePart*)0 && gp.cid.equals(String.withCString((u8*)"graph@e3")) && gp.dataPart, "set, and found by its content id in any spelling");
    ck(!has(d.toHTML().cString(), (u8*)"graph@e3"), "the HTML names it nowhere");
    Array<UXDocMimePart>* ms = d.mimeParts();
    UXDocMimePart* last = ms.count() > (u32)0 ? ms.get(ms.count() - (u32)1) : (UXDocMimePart*)0;
    ck(last != (UXDocMimePart*)0 && last.dataPart && last.inlineDisposition && last.filename == (String*)0
       && last.type.equals(String.withCString((u8*)"application/vnd.e3.graph; version=1.0")) && sameBytes(last.bytes, bytesOf(g)),
       "in mimeParts: inline, no file name, its full type and its bytes exactly");
    // read back from those MIME parts, as a received message
    UXDoc.addDataPartId((u8*)"graph@e3");
    PartsStore* st = new PartsStore();
    st.parts = ms;
    UXDoc* back = UXDoc.fromHTML(d.toHTML().cString(), (UXHTMLViewDelegate*)st);
    UXDocMimePart* bg = back.dataPart((u8*)"graph@e3");
    ck(bg != (UXDocMimePart*)0 && sameBytes(bg.bytes, bytesOf(g)) && bg.type.equals(String.withCString((u8*)"application/vnd.e3.graph; version=1.0")),
       "read back from the message: the same bytes and type");
    Array<UXDocMimePart>* ms2 = back.mimeParts();
    ck(ms2.count() == ms.count() && sameBytes(ms2.get(ms2.count() - (u32)1).bytes, bytesOf(g)), "...and written out again unchanged");
    UXDoc* none = UXDoc.fromHTML((u8*)"<p>Hi</p>", (UXHTMLViewDelegate*)new PartsStore());
    ck(none.dataPart((u8*)"graph@e3") == (UXDocMimePart*)0, "a message without one has none");
    back.setDataPart((u8*)"graph@e3", (u8*)"", (Data*)0);
    ck(back.dataPart((u8*)"graph@e3") == (UXDocMimePart*)0 && back.mimeParts().count() == ms.count() - (u32)1, "set to nil: removed");
    }
// a container kind for the test: its source is one "tab <content id>" line a child (no views made)
class BoxKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.box";
        }
    u8* partName(void)
        {
        return (u8*)"Box";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new UXView();
        }
    Array<String>* partChildren(Data* source)
        {
        Array<String>* out = new Array();
        String* text = String.withBytes(source.bytes(), source.length());
        u8* t = text.cString();
        i32 k = (i32)0;
        while (t[k] != (u8)0)
            {
            i32 e = k;
            while (t[e] != (u8)0 && t[e] != (u8)10)
                {
                e = e + (i32)1;
                }
            if (e - k > (i32)4)
                {
                out.add(String.withBytes(t + k + (i32)4, (u32)(e - k - (i32)4)));
                }
            k = t[e] == (u8)0 ? e : e + (i32)1;
            }
        return out;
        }
    i32 partPlaceChildren(UXView* container, Array<UXView>* children, i32 width)
        {
        return (i32)0;
        }
    Data* partSourceWithChildren(Data* source, Array<String>* cids)
        {
        String* s = String.withCString((u8*)"");
        for (u32 k = (u32)0; k < cids.count(); k = k + (u32)1)
            {
            s = s.appending(String.withFormat("tab %s\n", cids.get(k).cString()));
            }
        return bytesOf(s.cString());
        }
    }
// a kind with partChildren but no partPlaceChildren: no container
class HalfBoxKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.test.halfbox";
        }
    u8* partName(void)
        {
        return (u8*)"Half";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return new UXView();
        }
    Array<String>* partChildren(Data* source)
        {
        return new Array();
        }
    }
Data* boxSource(UXDocPart* a, UXDocPart* b)
    {
    String* s = String.withFormat("tab cid:%s\ntab <%s>\ntab %s\ntab gone@x\n", a.cid.cString(), b.cid.cString(), a.cid.cString());
    return bytesOf(s.cString());
    }
i32 childAt(UXDoc* d, u32 c, u32 n)
    {
    Array<Number>* k = d.childBlocks(c);
    return k != (Array<Number>*)0 && n < k.count() ? k.get(n).asI32() : (i32)-1;
    }
// containers (UXPartKind.partChildren): which parts a container holds, kept in turn in the document
void testContainers(void)
    {
    UXParts.add((UXPartKind*)new BoxKind());
    UXParts.add((UXPartKind*)new HalfBoxKind());
    UXDoc* d = new UXDoc();
    d.addText(AttributedString.withString(String.withCString((u8*)"Before")));
    UXDocPart* a = d.insertPart((u8*)"application/vnd.e3.note", d.count(), (i32)300);
    UXDocPart* b = d.insertPart((u8*)"application/vnd.e3.note", d.count(), (i32)300);
    UXDocPart* c = d.insertPart((u8*)"application/vnd.e3.note", d.count(), (i32)300);
    d.addText(AttributedString.withString(String.withCString((u8*)"After")));
    UXDocPart* box = d.insertPart((u8*)"application/vnd.test.box", (u32)1, (i32)300);
    box.source = boxSource(a, b); // a ("cid:"), b (angle brackets), a again, and an id that names nothing
    // blocks: 0 Before, 1 box, 2 a, 3 b, 4 c, 5 After
    Array<String>* ids = d.childIds((u32)1);
    ck(d.isContainer((u32)1) && ids != (Array<String>*)0 && ids.count() == (u32)3 && ids.get((u32)0).equals(a.cid) && ids.get((u32)1).equals(b.cid),
       "a container's ids: bare, each once, in its order");
    ck(d.containerOf((u32)2) == (i32)1 && d.containerOf((u32)3) == (i32)1 && d.containerOf((u32)4) < (i32)0 && d.containerOf((u32)0) < (i32)0 && d.containerOf((u32)1) < (i32)0,
       "containerOf: its two parts held; another part, a text block and the container itself in the flow");
    ck(d.childBlocks((u32)1).count() == (u32)2 && childAt(d, (u32)1, (u32)0) == (i32)2 && childAt(d, (u32)1, (u32)1) == (i32)3,
       "childBlocks: the parts that exist, once each; a missing id passed over");
    ck(d.childBlocks((u32)2) == (Array<Number>*)0 && !d.isContainer((u32)0), "no container: no children");
    UXDocPart* half = d.insertPart((u8*)"application/vnd.test.halfbox", d.count(), (i32)300);
    ck(!d.isContainer(d.count() - (u32)1), "a kind with partChildren but no partPlaceChildren: no container");
    // nesting refused: a container named by another stays in the flow, as its own container
    UXDocPart* inner = d.insertPart((u8*)"application/vnd.test.box", d.count(), (i32)300);
    inner.source = bytesOf(String.withFormat("tab %s\n", c.cid.cString()).cString());
    String* outerSrc = String.withFormat("tab %s\ntab %s\ntab %s\n", a.cid.cString(), b.cid.cString(), inner.cid.cString());
    box.source = bytesOf(outerSrc.cString());
    u32 ii = d.count() - (u32)1;
    ck(d.containerOf(ii) < (i32)0 && d.isContainer(ii) && d.containerOf((u32)4) == (i32)ii && d.childBlocks((u32)1).count() == (u32)2,
       "a container named as a child: refused, it stays in the flow and holds its own");
    // the first container to name a part holds it
    String* both = String.withFormat("tab %s\ntab %s\n", c.cid.cString(), a.cid.cString());
    inner.source = bytesOf(both.cString());
    ck(d.containerOf((u32)2) == (i32)1 && d.containerOf((u32)4) == (i32)ii, "two containers naming a part: the first in the document holds it");
    // its children rewritten through its kind
    Array<String>* only = new Array();
    only.add(b.cid);
    ck(d.setChildren((u32)1, only) && d.containerOf((u32)2) == (i32)ii && d.containerOf((u32)3) == (i32)1 && box.view == (UXView*)0,
       "setChildren: the kind rewrites its source (a part it let go is held by the next container naming it); the old view is dropped");
    ck(!d.setChildren(ii - (u32)1, only), "setChildren on a block that is no container: false");
    // the document stays in turn: the HTML and MIME parts have every part, and the container still
    // holds its parts when the message is read back
    box.source = boxSource(a, b);
    String* html = d.toHTML();
    Array<UXDocMimePart>* ms = d.mimeParts();
    PartsStore* st = new PartsStore();
    st.parts = ms;
    UXDoc* back = UXDoc.fromHTML(html.cString(), (UXHTMLViewDelegate*)st);
    i32 bb = back.blockOfCid(box.cid.cString());
    i32 ba = back.blockOfCid(a.cid.cString());
    i32 bbp = back.blockOfCid(b.cid.cString());
    ck(bb >= (i32)0 && ba == bb + (i32)1 && bbp == bb + (i32)2 && back.containerOf((u32)ba) == bb && back.containerOf((u32)bbp) == bb,
       "read back from its HTML and MIME parts: the container, its parts after it in turn, still held");
    u32 sources = (u32)0;
    for (u32 i = (u32)0; i < ms.count(); i = i + (u32)1)
        {
        if (ms.get(i).cid.equals(a.cid) || ms.get(i).cid.equals(b.cid) || ms.get(i).cid.equals(box.cid))
            {
            sources = sources + (u32)1;
            }
        }
    ck(sources == (u32)3, "...each of the three has its own MIME part");
    ck(half != (UXDocPart*)0, "(the half kind's part inserted)");
    }
void main(void)
    {
    Store* store = new Store();
    u8* html = (u8*)"<p>Here are the <b>figures</b> &amp; notes:</p>\n"
                     "<IMG SRC='cid:q4.pic@x' WIDTH=480 height=\"240\" alt=\"Q4 &amp; more\" data-e3-part='cid:q4@x' data-e3-type=\"application/vnd.e3.cells\">\n"
                     "<p>and our logo <img src=\"cid:logo@x\" alt=\"logo\"> and a tracker <img src=\"https://example.com/t.gif\"></p>\n"
                     "<p>Bye</p>";
    UXDoc* d = UXDoc.fromHTML(html, (UXHTMLViewDelegate*)store);
    Stdio.printf("  (%u blocks)\n", d.count());
    ck(d.count() == (u32)5, "read: text, a part, text, an image, text");
    UXDocBlock* pb = d.count() > (u32)1 ? d.blockAt((u32)1) : (UXDocBlock*)0;
    ck(pb != (UXDocBlock*)0 && pb.kind == (i32)UX_DOC_PART, "the marked image is a part");
    UXDocPart* q4 = pb != (UXDocBlock*)0 ? pb.part : (UXDocPart*)0;
    ck(q4 != (UXDocPart*)0 && q4.cid.equals(String.withCString((u8*)"q4@x")) && q4.type.equals(String.withCString((u8*)"application/vnd.e3.cells")),
       "...its content id and type (upper-case tag, single quotes)");
    ck(q4 != (UXDocPart*)0 && q4.width == (i32)480 && q4.height == (i32)240 && q4.name.equals(String.withCString((u8*)"Q4 & more")),
       "...its box, and its alt text with the entity read");
    ck(q4 != (UXDocPart*)0 && has(String.withBytes(q4.source.bytes(), q4.source.length()).cString(), (u8*)"B1=120") && q4.preview != (Data*)0,
       "...its source and picture asked of the provider");
    UXDocBlock* ib = d.count() > (u32)3 ? d.blockAt((u32)3) : (UXDocBlock*)0;
    ck(ib != (UXDocBlock*)0 && ib.kind == (i32)UX_DOC_IMAGE && ib.part.cid.equals(String.withCString((u8*)"logo@x")) && ib.part.source.length() > (u32)8,
       "a plain cid: image is an image, with its bytes");
    ck(has(d.blockAt((u32)0).text.text().cString(), (u8*)"figures & notes") && !has(d.toHTML().cString(), (u8*)"example.com"),
       "text is read as styled text, and the remote image is dropped");

    String* out = d.toHTML();
    Stdio.printf("  (written: %s)\n", out.cString());
    ck(has(out.cString(), (u8*)"<img src=\"cid:q4.pic@x\" width=\"2\" height=\"2\" alt=\"Q4 &amp; more\" data-e3-part=\"cid:q4@x\" data-e3-type=\"application/vnd.e3.cells; version=1.0\">"),
       "written back: the part is an image any mail app shows (its picture's own size), with its content id and type");
    ck(has(out.cString(), (u8*)"<img src=\"cid:logo@x\""), "...and the plain image as itself");
    UXDoc* again = UXDoc.fromHTML(out.cString(), (UXHTMLViewDelegate*)store);
    ck(again.count() == d.count() && again.toHTML().equals(out), "...which reads back to the same document");
    Array<UXDocMimePart>* ms = d.mimeParts();
    ck(ms.count() == (u32)3 && ((UXDocMimePart*)ms.get((u32)0)).cid.equals(String.withCString((u8*)"q4@x"))
       && ((UXDocMimePart*)ms.get((u32)1)).type.equals(String.withCString((u8*)"image/png")),
       "its MIME parts: the part's source, its picture, the image");
    String* plain = d.plainText();
    ck(has(plain.cString(), (u8*)"A1=North") && has(plain.cString(), (u8*)"Bye") && has(plain.cString(), (u8*)"[logo]"),
       "its text/plain: the text, the part's source as words, the image by name");

    UXParts.add((UXPartKind*)new NoteKind());
    ck(UXParts.kindFor((u8*)"application/vnd.e3.note") != (UXPartKind*)0 && UXParts.kindFor((u8*)"application/vnd.e3.cells") == (UXPartKind*)0,
       "a registered kind is found by its type, an unknown type is not");
    UXDocPart* np = d.insertPart((u8*)"application/vnd.e3.note", (u32)2, (i32)300);
    ck(np != (UXDocPart*)0 && d.count() == (u32)6 && d.blockAt((u32)2).part == np && np.height == (i32)90 && has(np.cid.cString(), (u8*)"@e3"),
       "a part inserted: the kind's new source and size, a fresh content id");
    ck(np != (UXDocPart*)0 && has(np.previewCid().cString(), (u8*)".preview@e3"), "...its picture's content id beside it");
    d.makeViews(true);
    ck(np != (UXDocPart*)0 && np.view != (UXView*)0 && q4.view == (UXView*)0, "views made for the parts a kind knows, none for the rest");
    ((NoteView*)np.view).words = String.withCString((u8*)"edited words");
    d.preparePreviews();
    UXImage* pic = np.preview != (Data*)0 ? UXPng.decode(np.preview.bytes(), (i32)np.preview.length()) : (UXImage*)0;
    ck(pic != (UXImage*)0 && pic.w == (i32)4 && pic.px[0] == (u32)$FF3366CC, "before sending: the part's picture from its live view");
    ck(has(d.plainText().cString(), (u8*)"edited words") && has(d.toHTML().cString(), np.cid.cString()), "...and its source as the editor has it");
    // the picture's own aspect in the HTML: a 300x130 picture in a 470x240 box is written 300x130; a
    // picture wider than its box is narrowed to the box, its aspect kept
    UXDoc* ad = new UXDoc();
    UXDocPart* ap = ad.insertPart((u8*)"application/vnd.e3.note", (u32)0, (i32)470);
    ap.height = (i32)240;
    ap.preview = UXPngEncode.encode(UXImage.make((i32)300, (i32)130));
    ck(has(ad.toHTML().cString(), (u8*)"width=\"300\" height=\"130\""), "a picture smaller than its box: the img has the picture's size");
    ap.preview = UXPngEncode.encode(UXImage.make((i32)940, (i32)200));
    ck(has(ad.toHTML().cString(), (u8*)"width=\"470\" height=\"100\""), "...wider than its box: narrowed to the box, its aspect kept");
    ck(ap.width == (i32)470 && ap.height == (i32)240, "...and the part keeps its box for its live view");
    // a part with a source of the app's own: a saved part, or one pasted from another document
    Data* kept = bytesOf((u8*)"kept words");
    UXDocPart* wp = ad.insertPartWithSource((u8*)"application/vnd.e3.note", kept, (u32)0, (i32)300);
    ck(wp != (UXDocPart*)0 && sameBytes(wp.source, kept) && wp.source != kept && ad.blockAt((u32)0).part == wp,
       "a part inserted with its own source: a copy of it, not the kind's new one");
    ck(wp != (UXDocPart*)0 && !wp.cid.equals(ap.cid) && has(wp.cid.cString(), (u8*)"@e3") && wp.height == (i32)90,
       "...a fresh content id, the kind's size for that source");
    UXDocPart* dp = ad.insertPartWithSource((u8*)"application/vnd.e3.note", (Data*)0, (u32)0, (i32)300);
    ck(dp != (UXDocPart*)0 && has(String.withBytes(dp.source.bytes(), dp.source.length()).cString(), (u8*)"a new note"),
       "...no source: the kind's new one");
    ck(ad.insertPartWithSource((u8*)"application/vnd.e3.none", kept, (u32)0, (i32)300) == (UXDocPart*)0, "...an unknown type: nil");
    // received, a part's box is its picture's; a live view of it is as tall as its kind says, if taller
    UXDoc* rd = UXDoc.fromHTML((u8*)"<img src=\"cid:r1.p@x\" width=\"300\" height=\"60\" data-e3-part=\"cid:r1@x\" data-e3-type=\"application/vnd.e3.note\">"
                                     "<img src=\"cid:r2.p@x\" width=\"300\" height=\"120\" data-e3-part=\"cid:r2@x\" data-e3-type=\"application/vnd.e3.note\">"
                                     "<img src=\"cid:r3.p@x\" width=\"300\" height=\"60\" data-e3-part=\"cid:r3@x\" data-e3-type=\"application/vnd.e3.unknown\">",
                               (UXHTMLViewDelegate*)store);
    rd.makeViews(false);
    ck(rd.blockAt((u32)0).part.height == (i32)90 && rd.blockAt((u32)1).part.height == (i32)120 && rd.blockAt((u32)2).part.height == (i32)60,
       "a live view's box: its kind's height when taller than the picture's, else the picture's; no kind: the picture's");
    // versions
    ck(UXParts.baseType((u8*)" Application/vnd.e3.note ; version=1.3").equals(String.withCString((u8*)"application/vnd.e3.note"))
       && UXParts.param((u8*)"application/vnd.e3.note; version=\"1.3\"", (u8*)"version").equals(String.withCString((u8*)"1.3")),
       "versions: a type's base and its version parameter (quoted or not)");
    ck(UXParts.kindFor((u8*)"application/vnd.e3.note; version=7.1") != (UXPartKind*)0, "a kind is found by its base type, whatever the version");
    ck(np.version.equals(String.withCString((u8*)"1.2")) && has(d.toHTML().cString(), (u8*)"data-e3-type=\"application/vnd.e3.note; version=1.2\""),
       "a new part has its kind's version, written in its type");
    u8* vh = (u8*)"<img src=\"cid:a.p@x\" data-e3-part=\"cid:a@x\" data-e3-type=\"application/vnd.e3.note; version=1.3\">"
                   "<img src=\"cid:b.p@x\" data-e3-part=\"cid:b@x\" data-e3-type=\"application/vnd.e3.note; version=1.0\">"
                   "<img src=\"cid:c.p@x\" data-e3-part=\"cid:c@x\" data-e3-type=\"application/vnd.e3.note; version=2.0\">"
                   "<img src=\"cid:d.p@x\" data-e3-part=\"cid:d@x\" data-e3-type=\"application/vnd.e3.note\">";
    UXDoc* vd = UXDoc.fromHTML(vh, (UXHTMLViewDelegate*)store);
    vd.makeViews(true);
    UXDocPart* va = vd.blockAt((u32)0).part;
    UXDocPart* vb = vd.blockAt((u32)1).part;
    UXDocPart* vc = vd.blockAt((u32)2).part;
    UXDocPart* vdd = vd.blockAt((u32)3).part;
    ck(va.type.equals(String.withCString((u8*)"application/vnd.e3.note")) && va.version.equals(String.withCString((u8*)"1.3")) && vdd.version.equals(String.withCString((u8*)"1.0")),
       "read: the base type and the version (none written: 1.0)");
    ck(va.readable() && vb.readable() && !vc.readable(), "the kind (1.2) reads 1.3 and 1.0, the same major, not 2.0");
    ck(va.view != (UXView*)0 && vc.view == (UXView*)0, "...so a view is made of the 1.3 part, never of the 2.0 one");
    String* vo = vd.toHTML();
    Stdio.printf("  (written: %s)\n", vo.cString());
    ck(has(vo.cString(), (u8*)"version=1.3") && has(vo.cString(), (u8*)"cid:b@x\" data-e3-type=\"application/vnd.e3.note; version=1.2"),
       "written: a newer minor keeps its version, an older one is raised to the kind's");
    ck(has(vo.cString(), (u8*)"version=2.0"), "...and the part it cannot read keeps its own");
    Array<UXDocMimePart>* vm = vd.mimeParts();
    UXDocMimePart* cm = (UXDocMimePart*)0;
    for (u32 k = (u32)0; k < vm.count(); k = k + (u32)1)
        {
        if (((UXDocMimePart*)vm.get(k)).cid.equals(String.withCString((u8*)"c@x")))
            {
            cm = (UXDocMimePart*)vm.get(k);
            }
        }
    ck(cm != (UXDocMimePart*)0 && cm.type.equals(String.withCString((u8*)"application/vnd.e3.note; version=2.0")) && cm.bytes == vc.source,
       "its MIME part: the same versioned type, and the source as it came");
    // the kinds as a toolbar or a More... menu offers them
    UXParts.add((UXPartKind*)new PlotKind());
    Array<UXPartEntry>* es = UXParts.entries();
    UXPartEntry* note = (UXPartEntry*)0;
    UXPartEntry* plot = (UXPartEntry*)0;
    for (u32 i = (u32)0; i < es.count(); i = i + (u32)1)
        {
        UXPartEntry* e = (UXPartEntry*)es.get(i);
        if (e.type.equals(String.withCString((u8*)"application/vnd.e3.note")))
            {
            note = e;
            }
        if (e.type.equals(String.withCString((u8*)"application/vnd.e3.plot")))
            {
            plot = e;
            }
        }
    ck(es.count() == UXParts.count(), "entries: one for every registered kind");
    ck(plot != (UXPartEntry*)0 && plot.name.equals(String.withCString((u8*)"Plot")) && plot.icon.equals(String.withCString((u8*)"chart"))
       && plot.image != (UXImage*)0 && plot.image.w == (i32)16 && plot.summary.equals(String.withCString((u8*)"Insert a plot")),
       "a kind that gives an icon, a picture and a summary: all three listed");
    ck(note != (UXPartEntry*)0 && note.icon.byteLength() == (u32)0 && note.image == (UXImage*)0 && note.summary.byteLength() == (u32)0,
       "a kind that gives none: no icon, no picture, no summary (show its name)");
    testPorts();
    testDataParts();
    testContainers();
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts\n" : "FAIL: %d check(s)\n", gFails);
    }
