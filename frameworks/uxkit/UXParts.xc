// UXParts.xc — documents of rich text with live parts in them: the text is HTML where HTML can say it,
// and a part (a spreadsheet, a diagram, a rotating molecule) is a region the app fills with a view of
// its own, as a page's <video> is a region a player fills.
//
// In the HTML a part is an image with two attributes more:
//
//     <img src="cid:p1.preview@e3" width="480" height="240" alt="Spreadsheet"
//          data-e3-part="cid:p1@e3" data-e3-type="application/vnd.e3.cells">
//
// so any other mail app shows the picture the part had when the message was sent, and an app that
// knows the type (a UXPartKind registered for it) puts the live view in the same box, made from the
// part's source (the MIME part data-e3-part names).  An image every mail app shows is the fallback
// because it is the one embedding every mail app keeps: <object> and <iframe> are stripped by some.
//
//     UXParts.add((UXPartKind*)new CellsKind());                 // once, at start
//     UXDoc* d = UXDoc.fromHTML(html, provider);                    // a message's text/html and parts
//     ... d.blocks: text, parts (d.blockAt(i).part.view is the live view), images ...
//     d.preparePreviews();                                          // before sending: each part's picture
//     String* out = d.toHTML();  Array<UXDocMimePart>* ps = d.mimeParts();  String* plain = d.plainText();
//
// Every part type carries a version, "major.minor", as a parameter of its type:
// data-e3-type="application/vnd.e3.sheet; version=1.2", and the same Content-Type on its source part.
// A minor version only adds things (a reader ignores what it does not know, and keeps it when it edits);
// a major version is a new format.  A kind says the version it writes (partVersion) and whether it
// reads a version (partReads; by default, the same major).  A part its kind cannot read is shown as its
// picture and never made a view of; its source goes out as it came.  Written back, a part keeps its
// version, raised to its kind's when the kind has it in hand (same major, a higher minor).
//
// A part's source is whatever its kind keeps (a fence's text, a spreadsheet's file); UXKit only carries
// it.  The provider answers cid: references the same way an HTML view's does (UXHTMLViewDelegate).
//
// Parts can feed each other: a kind declares its ports (UXPartPort, partPorts) and answers values out of
// and into them (partOutput, partInput); the values, and how they flow, are the app's.  A document also
// carries data parts of its own, named by no image (UXDoc.setDataPart): a graph wiring parts, say.
#import "UXHTMLView.xc"
#import "UXHTMLText.xc"
#import "UXImage.xc"
#import "UXPngEncode.xc"
#import "Number.xc"

// A port a part's source declares: an output it offers (export) or an input it takes (import), so parts
// can feed each other.  UXKit only carries ports; what a type means and how values flow between parts
// is the app's.  The standard way to declare them is a line each in the source:
//
//     export <id> <type> <binding> ["label"]       e.g.  export totals table A1:C6 "Monthly spending"
//     import <id> <type> <mode> ["label"]          e.g.  import series_1 series|vector required "Revenue"
//
// a type may be a union (vector|series); an import's mode is required, optional or variadic.  A kind
// whose language declares ports another way answers partPorts itself.
class UXPartPort : Object
    {
    String* ident;   // unique within the part: [a-zA-Z_][a-zA-Z0-9_-]*
    bool isExport;   // true: an output (export); false: an input (import)
    String* type;    // "table", or a union "vector|series"
    String* mode;    // an import's "required", "optional" or "variadic"; "" for an export
    String* binding; // an export's part-specific source ("A1:C6", a variable); "" for an import
    String* label;   // shown to people; "" for none
    static UXPartPort* output(u8* ident, u8* type, u8* binding, u8* label)
        {
        UXPartPort* p = new UXPartPort();
        p.ident = String.withCString(ident);
        p.isExport = true;
        p.type = String.withCString(type);
        p.mode = String.withCString((u8*)"");
        p.binding = String.withCString(binding != (u8*)0 ? binding : (u8*)"");
        p.label = String.withCString(label != (u8*)0 ? label : (u8*)"");
        return p;
        }
    static UXPartPort* input(u8* ident, u8* type, u8* mode, u8* label)
        {
        UXPartPort* p = new UXPartPort();
        p.ident = String.withCString(ident);
        p.isExport = false;
        p.type = String.withCString(type);
        p.mode = String.withCString(mode != (u8*)0 ? mode : (u8*)"required");
        p.binding = String.withCString((u8*)"");
        p.label = String.withCString(label != (u8*)0 ? label : (u8*)"");
        return p;
        }
    // The types of a union, in order: "vector|series" is ["vector", "series"].
    Array<String>* types(void)
        {
        Array<String>* out = new Array();
        u8* t = type.cString();
        u32 n = type.byteLength();
        u32 a = (u32)0;
        for (u32 i = (u32)0; i <= n; i = i + (u32)1)
            {
            if (i == n || t[i] == (u8)124)
                {
                if (i > a)
                    {
                    out.add(String.withBytes(t + a, i - a));
                    }
                a = i + (u32)1;
                }
            }
        return out;
        }
    // Whether the port's type (or one of its union) is t, exactly; coercion between types is the app's.
    bool takes(u8* t)
        {
        String* want = String.withCString(t);
        Array<String>* ts = self.types();
        for (u32 i = (u32)0; i < ts.count(); i = i + (u32)1)
            {
            if (ts.get(i).equals(want))
                {
                return true;
                }
            }
        return false;
        }
    bool isVariadic(void)
        {
        return !isExport && mode.equals(String.withCString((u8*)"variadic"));
        }
    // The port as its standard line, without the newline.
    String* line(void)
        {
        String* o = String.withCString(isExport ? (u8*)"export " : (u8*)"import ");
        o.append(ident);
        o.appendCString((u8*)" ");
        o.append(type);
        o.appendCString((u8*)" ");
        o.append(isExport ? binding : mode);
        if (label.byteLength() > (u32)0)
            {
            o.appendCString((u8*)" \"");
            u8* l = label.cString();
            for (u32 i = (u32)0; i < label.byteLength(); i = i + (u32)1)
                {
                if (l[i] == (u8)34 || l[i] == (u8)92)
                    {
                    o.appendByte((u8)92);
                    }
                o.appendByte(l[i]);
                }
            o.appendCString((u8*)"\"");
            }
        return o;
        }
    }

// What a kind of part is: its MIME type, its name, and how to make its view from its source.
//
// The u8* a kind returns (partType, partName, partVersion, partIcon, partSummary) must outlive the call: a literal, or a
// String the kind keeps in a field.  The cString() of a String made in the method is freed with it
// when the method returns, and the caller is left holding a dangling pointer.
protocol UXPartKind
    {
    // "application/vnd.e3.cells"
    u8* partType(void);
    // "Spreadsheet": a part's alt text in the HTML, and the Insert menu's word for it
    u8* partName(void);
    // A view of the part made from its source: a viewer, or (editable) an editor.
    UXView* makePartView(Data* source, bool editable);
    // The source as the view holds it now (an editor's edits); without it, the source it was made with.
    optional Data* partSource(UXView* v);
    // The part's picture at w x h, for other mail apps; without it, the view as its window shows it.
    optional UXImage* partPreview(UXView* v, i32 w, i32 h);
    // A new part's source (Insert); without it, an empty one.
    optional Data* newPartSource(void);
    // The part as words, for the message's text/plain alternative; without it, the source if it is text.
    optional String* partText(Data* source);
    // The size a new part takes at a given width; without it, the width by two thirds of it.
    optional i32 partHeight(Data* source, i32 width);
    // The version this kind writes, "major.minor"; without it, "1.0".
    optional u8* partVersion(void);
    // Whether this kind reads a part of version v; without it, when v's major is partVersion's.
    optional bool partReads(u8* v);
    // The kind's icon, for a toolbar or a menu that offers it: a UXIcon name ("chart"); or, for a
    // picture of its own, partIconImage.  Without either, no icon: show its name.
    optional u8* partIcon(void);
    optional UXImage* partIconImage(void);
    // One line saying what inserting it does, for a menu or a tooltip ("Insert a plot"); without
    // it, none.
    optional u8* partSummary(void);
    // The part's language and its version, "e3plot 1.0", and where its published grammar is (a URL);
    // without them, none.
    optional u8* partGrammar(void);
    optional u8* partGrammarURL(void);
    // The ports a source declares (UXPartPort); without it, its standard export and import lines
    // (UXParts.standardPorts).
    optional Array<UXPartPort>* partPorts(Data* source);
    // An output port's value now, from the part's view: whatever the app's values are (UXKit carries
    // them, opaque).  nil: none yet.
    optional Object* partOutput(UXView* v, u8* port);
    // A wired value arriving at an input port of the part's view (nil: the wire is gone).
    optional void partInput(UXView* v, u8* port, Object* value);
    // The source with ports added (a sheet's new "export out_2 table A1:C6" line, a plot's new
    // "import series_3 ..."); without it, their standard lines are written in (UXParts.withStandardPorts).
    optional Data* partSourceWithPorts(Data* source, Array<UXPartPort>* added);
    // ---- containers: a part that arranges other parts (tabs, side by side, a grid) ----------------
    // The content ids of the parts it holds, in its order (a tab view's tabs).  The parts stay in the
    // document where they are, one after another, so the HTML, the MIME parts, their pictures and a
    // reader without this kind still have them in turn; a document view takes them out of its flow
    // and gives their views to the container's view to place.  A kind is a container when it has
    // both partChildren and partPlaceChildren.  A part is held by the first container (in the
    // document's order) that names it; a container is never held (nesting is refused: one named as a
    // child stays where it is); a text block or plain image is never a child; a content id that names
    // nothing, or a part twice, is passed over.
    optional Array<String>* partChildren(Data* source);
    // The container's view gets its children's views, in partChildren's order, each as big as it
    // asks to be at width (its frame 0,0 width x h, in the container's coordinates): it places them
    // in its own coordinates and hides the ones it does not show.  Returns its own height at width
    // (0: as partHeight says).  Called on every layout of the document.
    optional i32 partPlaceChildren(UXView* container, Array<UXView>* children, i32 width);
    // The child at index (in partChildren's order) shown: the keyboard or the ring went to it (a tab
    // chosen).  Without it, the container shows its children as it likes.
    optional void partRevealChild(UXView* container, i32 index);
    // Finding text inside a part (UXDocView.find, Edit > Find): every match of text in the part's view
    // highlighted, and how many there are; partFindShow makes match index (0-based) current, shown
    // and scrolled to inside the part; partFindClear takes the highlights away.  A part without them is
    // passed over by a find.
    optional i32 partFind(UXView* v, u8* text, bool matchCase);
    optional void partFindShow(UXView* v, i32 index);
    optional void partFindClear(UXView* v);
    // The source holding these children (content ids, in order) instead: a part moved in or out
    // (UXDocView.movePartIntoContainer).  Without it, the container's children are not edited.
    optional Data* partSourceWithChildren(Data* source, Array<String>* cids);
    }

// A registered kind as a toolbar or a "More..." menu offers it: its type, name, icon and summary.
class UXPartEntry : Object
    {
    UXPartKind* kind;
    String* type;
    String* name;
    String* icon;      // a UXIcon name, or empty
    UXImage* image;    // the kind's own picture, or nil
    String* summary;   // one line, or empty
    }

Array<Object>* gUXPartKinds = (Array<Object>*)0;

class UXParts
    {
    static void add(UXPartKind* k)
        {
        if (gUXPartKinds == (Array<Object>*)0)
            {
            gUXPartKinds = new Array();
            }
        gUXPartKinds.add((Object*)k);
        }
    // The kind registered for a MIME type, or nil.
    static UXPartKind* kindFor(u8* type)
        {
        if (type == (u8*)0 || gUXPartKinds == (Array<Object>*)0)
            {
            return (UXPartKind*)0;
            }
        String* want = UXParts.baseType(type); // its parameters (a version) are not part of the match
        for (u32 i = (u32)0; i < gUXPartKinds.count(); i = i + (u32)1)
            {
            UXPartKind* k = (UXPartKind* ?)gUXPartKinds.get(i);
            if (k != (UXPartKind*)0 && UXParts.baseType(k.partType()).equals(want))
                {
                return k;
                }
            }
        return (UXPartKind*)0;
        }
    // "application/vnd.e3.sheet; version=1.2" -> "application/vnd.e3.sheet" (lower case, trimmed)
    static String* baseType(u8* t)
        {
        i32 n = (i32)0;
        while (t[n] != (u8)0 && t[n] != (u8)59)
            {
            n = n + (i32)1;
            }
        while (n > (i32)0 && (t[n - (i32)1] == (u8)32 || t[n - (i32)1] == (u8)9))
            {
            n = n - (i32)1;
            }
        i32 s = (i32)0;
        while (s < n && (t[s] == (u8)32 || t[s] == (u8)9))
            {
            s = s + (i32)1;
            }
        u8* b = (u8*)malloc((u32)(n - s + (i32)1));
        for (i32 k = s; k < n; k = k + (i32)1)
            {
            b[k - s] = t[k] >= (u8)65 && t[k] <= (u8)90 ? t[k] + (u8)32 : t[k];
            }
        b[n - s] = (u8)0;
        String* r = String.withCString(b);
        free((pointer)b);
        return r;
        }
    // A parameter's value in a type ("version" in "...; version=1.2"), unquoted, or nil.
    static String* param(u8* t, u8* name)
        {
        i32 nl = UXHTMLText.len(name);
        i32 i = (i32)0;
        while (t[i] != (u8)0)
            {
            if (t[i] == (u8)59)
                {
                i32 k = i + (i32)1;
                while (t[k] == (u8)32 || t[k] == (u8)9)
                    {
                    k = k + (i32)1;
                    }
                i32 m = (i32)0;
                while (m < nl && (t[k + m] == name[m] || (t[k + m] >= (u8)65 && t[k + m] <= (u8)90 && t[k + m] + (u8)32 == name[m])))
                    {
                    m = m + (i32)1;
                    }
                if (m == nl && t[k + m] == (u8)61)
                    {
                    i32 v = k + m + (i32)1;
                    bool q = t[v] == (u8)34;
                    if (q)
                        {
                        v = v + (i32)1;
                        }
                    i32 e = v;
                    while (t[e] != (u8)0 && t[e] != (u8)59 && (q ? t[e] != (u8)34 : t[e] != (u8)32))
                        {
                        e = e + (i32)1;
                        }
                    return String.withBytes(t + v, (u32)(e - v));
                    }
                }
            i = i + (i32)1;
            }
        return (String*)0;
        }
    // "1.2" -> 1 and 2 (a missing minor is 0)
    static i32 major(u8* v)
        {
        i32 n = (i32)0;
        for (i32 k = (i32)0; v[k] >= (u8)48 && v[k] <= (u8)57; k = k + (i32)1)
            {
            n = n * (i32)10 + (i32)(v[k] - (u8)48);
            }
        return n;
        }
    static i32 minor(u8* v)
        {
        i32 k = (i32)0;
        while (v[k] != (u8)0 && v[k] != (u8)46)
            {
            k = k + (i32)1;
            }
        if (v[k] != (u8)46)
            {
            return (i32)0;
            }
        return UXParts.major(v + k + (i32)1);
        }
    // The version a kind writes ("1.0" when it does not say).
    static String* versionOf(UXPartKind* k)
        {
        callback f u8*(void) = &k.partVersion;
        u8* v = f ? f() : (u8*)0;
        return String.withCString(v != (u8*)0 ? v : (u8*)"1.0");
        }
    // Whether a kind reads version v: its partReads, else the same major as the version it writes.
    static bool kindReads(UXPartKind* k, u8* v)
        {
        callback f bool(u8* ver) = &k.partReads;
        if (f)
            {
            return f(v);
            }
        return UXParts.major(v) == UXParts.major(UXParts.versionOf(k).cString());
        }
    static u32 count(void)
        {
        return gUXPartKinds != (Array<Object>*)0 ? gUXPartKinds.count() : (u32)0;
        }
    // A kind's icon name ("" when it gives none), its own picture (nil when none), its summary ("").
    static String* iconOf(UXPartKind* k)
        {
        callback f u8*(void) = &k.partIcon;
        u8* v = f ? f() : (u8*)0;
        return String.withCString(v != (u8*)0 ? v : (u8*)"");
        }
    static UXImage* iconImageOf(UXPartKind* k)
        {
        callback f UXImage*(void) = &k.partIconImage;
        return f ? f() : (UXImage*)0;
        }
    static String* summaryOf(UXPartKind* k)
        {
        callback f u8*(void) = &k.partSummary;
        u8* v = f ? f() : (u8*)0;
        return String.withCString(v != (u8*)0 ? v : (u8*)"");
        }
    // Every registered kind, in the order added, as a toolbar or a "More..." menu offers them.
    static Array<UXPartEntry>* entries(void)
        {
        Array<UXPartEntry>* a = new Array();
        for (u32 i = (u32)0; i < UXParts.count(); i = i + (u32)1)
            {
            UXPartKind* k = UXParts.kindAt(i);
            if (k == (UXPartKind*)0)
                {
                continue;
                }
            UXPartEntry* e = new UXPartEntry();
            e.kind = k;
            e.type = String.withCString(k.partType());
            e.name = String.withCString(k.partName());
            e.icon = UXParts.iconOf(k);
            e.image = UXParts.iconImageOf(k);
            e.summary = UXParts.summaryOf(k);
            a.add(e);
            }
        return a;
        }
    static UXPartKind* kindAt(u32 i)
        {
        return (UXPartKind* ?)gUXPartKinds.get(i);
        }

    // ---- ports -----------------------------------------------------------------------------------
    // The kind's language, "e3plot 1.0", or nil; and its published grammar's URL, or nil (also when the
    // kind's method answers nil).
    static String* grammarOf(UXPartKind* k)
        {
        callback g u8*(void) = &k.partGrammar;
        u8* v = g ? g() : (u8*)0;
        return v != (u8*)0 ? String.withCString(v) : (String*)0;
        }
    static String* grammarURLOf(UXPartKind* k)
        {
        callback g u8*(void) = &k.partGrammarURL;
        u8* v = g ? g() : (u8*)0;
        return v != (u8*)0 ? String.withCString(v) : (String*)0;
        }
    // The ports a source of this kind declares: the kind's own answer, else its standard lines.
    static Array<UXPartPort>* portsOf(UXPartKind* k, Data* source)
        {
        if (k != (UXPartKind*)0)
            {
            callback f Array<UXPartPort>*(Data* src) = &k.partPorts;
            if (f)
                {
                Array<UXPartPort>* a = f(source);
                return a != (Array<UXPartPort>*)0 ? a : new Array();
                }
            }
        return UXParts.standardPorts(source);
        }
    // An output port's value now (nil when the kind gives none); and a wired value to an input port.
    static Object* outputOf(UXPartKind* k, UXView* v, u8* port)
        {
        callback f Object*(UXView* view, u8* p) = &k.partOutput;
        return f ? f(v, port) : (Object*)0;
        }
    static bool inputTo(UXPartKind* k, UXView* v, u8* port, Object* value)
        {
        callback f void(UXView* view, u8* p, Object* x) = &k.partInput;
        if (!f)
            {
            return false;
            }
        f(v, port, value);
        return true;
        }
    // The source with ports added: the kind's own rewrite, else their standard lines written in.
    static Data* sourceWithPorts(UXPartKind* k, Data* source, Array<UXPartPort>* added)
        {
        if (k != (UXPartKind*)0)
            {
            callback f Data*(Data* src, Array<UXPartPort>* a) = &k.partSourceWithPorts;
            if (f)
                {
                return f(source, added);
                }
            }
        return UXParts.withStandardPorts(source, added);
        }

    // The standard port lines in a source, in order: "export <id> <type> <binding> [\"label\"]" and
    // "import <id> <type> <mode> [\"label\"]", each on a line of its own (leading blanks allowed).
    // Other lines, and port lines missing a field, are not ports.
    static Array<UXPartPort>* standardPorts(Data* source)
        {
        Array<UXPartPort>* out = new Array();
        if (source == (Data*)0)
            {
            return out;
            }
        u8* b = source.bytes();
        u32 n = source.length();
        u32 i = (u32)0;
        while (i < n)
            {
            u32 e = i;
            while (e < n && b[e] != (u8)10)
                {
                e = e + (u32)1;
                }
            UXPartPort* p = UXParts.portLine(b, i, e);
            if (p != (UXPartPort*)0)
                {
                out.add(p);
                }
            i = e + (u32)1;
            }
        return out;
        }
    // The port the line [a, e) declares, or nil.
    static UXPartPort* portLine(u8* b, u32 a, u32 e)
        {
        u32 i = a;
        while (i < e && (b[i] == (u8)32 || b[i] == (u8)9))
            {
            i = i + (u32)1;
            }
        String* kw = UXParts.word(b, &i, e);
        if (kw == (String*)0)
            {
            return (UXPartPort*)0;
            }
        bool ex = kw.equals(String.withCString((u8*)"export"));
        if (!ex && !kw.equals(String.withCString((u8*)"import")))
            {
            return (UXPartPort*)0;
            }
        String* ident = UXParts.word(b, &i, e);
        String* type = UXParts.word(b, &i, e);
        String* third = UXParts.word(b, &i, e);
        if (ident == (String*)0 || type == (String*)0 || third == (String*)0)
            {
            return (UXPartPort*)0;
            }
        String* label = UXParts.quoted(b, &i, e);
        u8* lc = label != (String*)0 ? label.cString() : (u8*)"";
        return ex ? UXPartPort.output(ident.cString(), type.cString(), third.cString(), lc)
                  : UXPartPort.input(ident.cString(), type.cString(), third.cString(), lc);
        }
    // The next blank-separated word from *i before e (not a quoted label), or nil.
    static String* word(u8* b, u32* i, u32 e)
        {
        u32 a = *i;
        while (a < e && (b[a] == (u8)32 || b[a] == (u8)9 || b[a] == (u8)13))
            {
            a = a + (u32)1;
            }
        if (a >= e || b[a] == (u8)34)
            {
            *i = a;
            return (String*)0;
            }
        u32 z = a;
        while (z < e && b[z] != (u8)32 && b[z] != (u8)9 && b[z] != (u8)13)
            {
            z = z + (u32)1;
            }
        *i = z;
        return String.withBytes(b + a, z - a);
        }
    // A "quoted label" next from *i (\" and \\ escaped), or nil.
    static String* quoted(u8* b, u32* i, u32 e)
        {
        u32 a = *i;
        while (a < e && (b[a] == (u8)32 || b[a] == (u8)9))
            {
            a = a + (u32)1;
            }
        if (a >= e || b[a] != (u8)34)
            {
            return (String*)0;
            }
        String* o = String.withCString((u8*)"");
        u32 k = a + (u32)1;
        while (k < e && b[k] != (u8)34)
            {
            if (b[k] == (u8)92 && k + (u32)1 < e)
                {
                k = k + (u32)1;
                }
            o.appendByte(b[k]);
            k = k + (u32)1;
            }
        *i = k < e ? k + (u32)1 : e;
        return o;
        }
    // The source with each added port's standard line written in: after the last port line, else at the
    // end, each on a line of its own; a port whose id the source already declares is left out.  Every
    // other byte of the source is kept as it was.
    static Data* withStandardPorts(Data* source, Array<UXPartPort>* added)
        {
        Data* src = source != (Data*)0 ? source : Data.withCapacity((u32)0);
        u8* b = src.bytes();
        u32 n = src.length();
        Array<UXPartPort>* have = UXParts.standardPorts(src);
        // where the new lines go: after the newline that ends the last port line, else at the end
        u32 at = n;
        u32 i = (u32)0;
        while (i < n)
            {
            u32 e = i;
            while (e < n && b[e] != (u8)10)
                {
                e = e + (u32)1;
                }
            if (UXParts.portLine(b, i, e) != (UXPartPort*)0)
                {
                at = e < n ? e + (u32)1 : n;
                }
            i = e + (u32)1;
            }
        Data* out = Data.withCapacity(n + (u32)64);
        out.appendBytes(b, at);
        if (at > (u32)0 && b[at - (u32)1] != (u8)10)
            {
            out.appendByte((u8)10);
            }
        for (u32 k = (u32)0; added != (Array<UXPartPort>*)0 && k < added.count(); k = k + (u32)1)
            {
            UXPartPort* p = added.get(k);
            bool dup = false;
            for (u32 j = (u32)0; j < have.count(); j = j + (u32)1)
                {
                if (have.get(j).ident.equals(p.ident))
                    {
                    dup = true;
                    }
                }
            if (dup)
                {
                continue;
                }
            String* l = p.line();
            out.appendBytes(l.cString(), l.byteLength());
            out.appendByte((u8)10);
            have.add(p);
            }
        out.appendBytes(b + at, n - at);
        return out;
        }
    }

// One part of a document: its content id, its type, its source and picture, its box, and its live view
// once one is made.
class UXDocPart : Object
    {
    String* cid;     // "p1.3f2a@e3" (no "cid:")
    String* type;    // "application/vnd.e3.cells" (its base type: no parameters)
    String* version; // "1.2": what it was sent as, or its kind's for a new part
    String* name;    // the alt text: the kind's name, or what the message said
    Data* source;
    Data* preview;   // PNG
    String* previewId; // its picture's content id as the message gave it (nil: made from cid)
    i32 width;
    i32 height;
    bool heightAsked; // its live view asked for this height (UXDocView.partWantsHeight): it stands
    UXView* view;    // made by its kind (UXDoc.makeViews), nil until then or when no kind knows the type
    // the picture's content id: the message's, else the part's with ".preview" before its "@"
    String* previewCid(void)
        {
        if (previewId != (String*)0)
            {
            return previewId;
            }
        u8* c = cid.cString();
        i32 at = (i32)-1;
        for (i32 k = (i32)0; c[k] != (u8)0; k = k + (i32)1)
            {
            if (c[k] == (u8)64)
                {
                at = k;
                }
            }
        if (at < (i32)0)
            {
            return cid.appending(String.withCString((u8*)".preview"));
            }
        return String.withBytes(c, (u32)at).appending(String.withCString((u8*)".preview")).appending(String.withCString(c + at));
        }
    UXPartKind* kind(void)
        {
        return UXParts.kindFor(type.cString());
        }
    // Whether a kind here reads it (so a view may be made of it).
    bool readable(void)
        {
        UXPartKind* k = self.kind();
        return k != (UXPartKind*)0 && UXParts.kindReads(k, self.versionText());
        }
    u8* versionText(void)
        {
        return version != (String*)0 ? version.cString() : (u8*)"1.0";
        }
    // The version it is written as: its own, raised to its kind's when the kind has it in hand (it read
    // it, the same major, a higher minor).
    String* writtenVersion(void)
        {
        UXPartKind* k = self.kind();
        String* v = String.withCString(self.versionText());
        if (k == (UXPartKind*)0 || view == (UXView*)0 || !self.readable())
            {
            return v;
            }
        String* kv = UXParts.versionOf(k);
        if (UXParts.major(kv.cString()) == UXParts.major(v.cString()) && UXParts.minor(kv.cString()) > UXParts.minor(v.cString()))
            {
            return kv;
            }
        return v;
        }
    // Its type as written, with its version: "application/vnd.e3.sheet; version=1.2".
    String* fullType(void)
        {
        return String.withFormat("%s; version=%s", type.cString(), self.writtenVersion().cString());
        }
    // the source as it is now: an editor's, else the one it came with
    Data* currentSource(void)
        {
        UXPartKind* k = self.kind();
        if (k != (UXPartKind*)0 && view != (UXView*)0)
            {
            callback f Data*(UXView* v) = &k.partSource;
            if (f)
                {
                Data* d = f(view);
                if (d != (Data*)0)
                    {
                    return d;
                    }
                }
            }
        return source;
        }
    // The ports the part's current source declares (its kind's answer, else the standard lines).
    Array<UXPartPort>* ports(void)
        {
        return UXParts.portsOf(self.kind(), self.currentSource());
        }
    }

#define UX_DOC_TEXT 0
#define UX_DOC_PART 1
#define UX_DOC_IMAGE 2

// A run of the document: styled text, a part, or a plain image (an <img src="cid:..."> that is no part).
class UXDocBlock : Object
    {
    i32 kind;                // UX_DOC_*
    AttributedString* text;  // UX_DOC_TEXT
    UXDocPart* part;         // UX_DOC_PART, and UX_DOC_IMAGE (its source the image's bytes, type its MIME type)
    }

// A MIME part a document needs beside its HTML: a part's source or picture, or an image.
// A MIME part of the message: its content id, its Content-Type and its bytes, and how to write it.
// Every part UXKit gives is inline (Content-Disposition: inline) and has no file name, so other mail
// apps never list it as an attachment.  dataPart marks a document-level data part (UXDoc.setDataPart):
// carried with the message but named by no image in the HTML.
class UXDocMimePart : Object
    {
    String* cid;
    String* type;
    Data* bytes;
    bool dataPart;          // a document-level data part, not one the HTML shows
    bool inlineDisposition; // Content-Disposition: inline (always, from UXKit)
    String* filename;       // nil: no name or filename parameter
    static UXDocMimePart* make(String* cid, String* type, Data* bytes)
        {
        UXDocMimePart* p = new UXDocMimePart();
        p.cid = cid;
        p.type = type;
        p.bytes = bytes;
        p.dataPart = false;
        p.inlineDisposition = true;
        p.filename = (String*)0;
        return p;
        }
    }

// The content ids of document-level data parts the app knows ("graph@e3"): fromHTML asks the provider
// for each, since no image in the HTML names them.
Array<String>* gUXDocDataIds = (Array<String>*)0;

i32 gUXDocSerial = (i32)0;

class UXDoc : Object
    {
    Array<UXDocBlock>* blocks;
    Array<UXDocMimePart>* dataParts; // document-level data parts, in the order they were set
    i32 baseSize;     // text at this size is written without a size (UXHTMLText.fromAttributed); 0: none
    String* cidHost;  // the part after "@" in new content ids
    Array<Number>* heldNow; // while it is laid out: for each block -2 a container, -1 in the flow, else its container
    u32 holding;
    void init(void)
        {
        blocks = new Array();
        dataParts = new Array();
        baseSize = (i32)0;
        cidHost = String.withCString((u8*)"e3");
        }
    u32 count(void)
        {
        return blocks.count();
        }
    UXDocBlock* blockAt(u32 i)
        {
        return (UXDocBlock*)blocks.get(i);
        }
    void addText(AttributedString* as)
        {
        UXDocBlock* b = new UXDocBlock();
        b.kind = (i32)UX_DOC_TEXT;
        b.text = as;
        blocks.add(b);
        }
    // A new part of a registered kind at block index at (count(): at the end), its source the kind's
    // new one, w wide; it gets a fresh content id.  nil when no kind has the type.
    UXDocPart* insertPart(u8* type, u32 at, i32 w)
        {
        return self.insertPartWithSource(type, (Data*)0, at, w);
        }
    // The same with the given source (copied) in place of the kind's new one: a saved part, or one
    // pasted or dragged from another document.  It still gets a fresh content id, which the caller
    // reads from the result to rewire anything that named the old one.  nil source: the kind's new one.
    UXDocPart* insertPartWithSource(u8* type, Data* source, u32 at, i32 w)
        {
        UXPartKind* k = UXParts.kindFor(type);
        if (k == (UXPartKind*)0)
            {
            return (UXDocPart*)0;
            }
        UXDocPart* p = new UXDocPart();
        p.cid = self.newCid();
        p.type = UXParts.baseType(type);
        p.version = UXParts.versionOf(k);
        p.name = String.withCString(k.partName());
        if (source != (Data*)0)
            {
            p.source = Data.withBytes(source.bytes(), source.length());
            }
        else
            {
            callback ns Data*(void) = &k.newPartSource;
            p.source = ns ? ns() : Data.withCapacity((u32)0);
            }
        p.width = w;
        callback ph i32(Data* s, i32 width) = &k.partHeight;
        p.height = ph ? ph(p.source, w) : w * (i32)2 / (i32)3;
        UXDocBlock* b = new UXDocBlock();
        b.kind = (i32)UX_DOC_PART;
        b.part = p;
        if (at >= blocks.count())
            {
            blocks.add(b);
            }
        else
            {
            blocks.insert(at, b);
            }
        return p;
        }
    // ---- document-level data parts ------------------------------------------------------------------
    // Data that travels with the document but is no block and no picture: a graph wiring parts together,
    // say.  Each is a MIME part (its content id, its type with any parameters, its bytes) that mimeParts
    // gives, inline and without a file name; its bytes are opaque to UXKit and kept exactly.
    //
    //     UXDoc.addDataPartId((u8*)"graph@e3");                 // once: fromHTML asks the provider for it
    //     d.setDataPart((u8*)"graph@e3", (u8*)"application/vnd.e3.graph; version=1.0", bytes);
    //     UXDocMimePart* g = d.dataPart((u8*)"graph@e3");       // nil when the message had none
    static void addDataPartId(u8* cid)
        {
        if (gUXDocDataIds == (Array<String>*)0)
            {
            gUXDocDataIds = new Array();
            }
        String* c = UXDoc.bareCid(cid);
        for (u32 i = (u32)0; i < gUXDocDataIds.count(); i = i + (u32)1)
            {
            if (gUXDocDataIds.get(i).equals(c))
                {
                return;
                }
            }
        gUXDocDataIds.add(c);
        }
    // "cid:<graph@e3>", "<graph@e3>" and "graph@e3" all as "graph@e3"
    static String* bareCid(u8* cid)
        {
        u8* c = cid != (u8*)0 ? cid : (u8*)"";
        if (UXDoc.isCid(c))
            {
            c = c + (i32)4;
            }
        u32 n = (u32)0;
        while (c[n] != (u8)0)
            {
            n = n + (u32)1;
            }
        if (n >= (u32)2 && c[0] == (u8)60 && c[n - (u32)1] == (u8)62)
            {
            return String.withBytes(c + (i32)1, n - (u32)2);
            }
        return String.withCString(c);
        }
    // Set (or replace) a data part; nil bytes removes it.
    void setDataPart(u8* cid, u8* type, Data* bytes)
        {
        String* c = UXDoc.bareCid(cid);
        for (u32 i = (u32)0; i < dataParts.count(); i = i + (u32)1)
            {
            if (dataParts.get(i).cid.equals(c))
                {
                if (bytes == (Data*)0)
                    {
                    dataParts.removeAt(i);
                    }
                else
                    {
                    dataParts.get(i).type = String.withCString(type);
                    dataParts.get(i).bytes = bytes;
                    }
                return;
                }
            }
        if (bytes != (Data*)0)
            {
            UXDocMimePart* p = UXDocMimePart.make(c, String.withCString(type), bytes);
            p.dataPart = true;
            dataParts.add(p);
            }
        }
    UXDocMimePart* dataPart(u8* cid)
        {
        String* c = UXDoc.bareCid(cid);
        for (u32 i = (u32)0; i < dataParts.count(); i = i + (u32)1)
            {
            if (dataParts.get(i).cid.equals(c))
                {
                return dataParts.get(i);
                }
            }
        return (UXDocMimePart*)0;
        }
    String* newCid(void)
        {
        gUXDocSerial = gUXDocSerial + (i32)1;
        // unique within a message (the serial), and unlikely to meet another message's (the address)
        return String.withFormat("p%d.%x@%s", gUXDocSerial, (u32)((u64)(pointer)self >> (u64)4), cidHost.cString());
        }

    // ---- reading ---------------------------------------------------------------------------------
    // A message's HTML as a document: text between the images, each part image a part (its source and
    // picture asked of the provider), each other cid: image an image.  Remote images are dropped, as
    // nothing is fetched.
    static UXDoc* fromHTML(u8* html, UXHTMLViewDelegate* provider)
        {
        UXDoc* d = new UXDoc();
        if (html == (u8*)0)
            {
            return d;
            }
        i32 n = UXHTMLText.len(html);
        i32 from = (i32)0; // start of the text not yet taken
        i32 i = (i32)0;
        while (i < n)
            {
            if (html[i] == (u8)60 && i + (i32)4 < n && UXDoc.lower(html[i + (i32)1]) == (u8)105 && UXDoc.lower(html[i + (i32)2]) == (u8)109
                && UXDoc.lower(html[i + (i32)3]) == (u8)103 && !UXHTMLText.isNameChar(html[i + (i32)4])) // "<img"
                {
                i32 e = i;
                u8 q = (u8)0;
                while (e < n && (html[e] != (u8)62 || q != (u8)0)) // to the tag's ">", outside quotes
                    {
                    if (q == (u8)0 && (html[e] == (u8)34 || html[e] == (u8)39))
                        {
                        q = html[e];
                        }
                    else if (q != (u8)0 && html[e] == q)
                        {
                        q = (u8)0;
                        }
                    e = e + (i32)1;
                    }
                String* src = UXDoc.attr(html, i, e, (u8*)"src");
                String* part = UXDoc.attr(html, i, e, (u8*)"data-e3-part");
                bool cidSrc = src != (String*)0 && UXDoc.isCid(src.cString());
                if (part != (String*)0 || cidSrc)
                    {
                    d.takeText(html, from, i);
                    UXDocPart* p = new UXDocPart();
                    UXDocBlock* b = new UXDocBlock();
                    b.part = p;
                    String* alt = UXDoc.attr(html, i, e, (u8*)"alt");
                    p.name = alt != (String*)0 ? alt : String.withCString((u8*)"");
                    p.width = UXDoc.attrInt(html, i, e, (u8*)"width");
                    p.height = UXDoc.attrInt(html, i, e, (u8*)"height");
                    UXHTMLResource* pic = cidSrc ? UXDoc.ask(provider, src.cString()) : (UXHTMLResource*)0;
                    if (part != (String*)0 && UXDoc.isCid(part.cString()))
                        {
                        b.kind = (i32)UX_DOC_PART;
                        p.cid = String.withCString(part.cString() + (i32)4);
                        String* t = UXDoc.attr(html, i, e, (u8*)"data-e3-type");
                        p.type = UXParts.baseType(t != (String*)0 ? t.cString() : (u8*)"application/octet-stream");
                        String* ver = t != (String*)0 ? UXParts.param(t.cString(), (u8*)"version") : (String*)0;
                        p.version = ver != (String*)0 ? ver : String.withCString((u8*)"1.0");
                        UXHTMLResource* s = UXDoc.ask(provider, part.cString());
                        p.source = s != (UXHTMLResource*)0 ? s.bytes : Data.withCapacity((u32)0);
                        p.preview = pic != (UXHTMLResource*)0 ? pic.bytes : (Data*)0;
                        p.previewId = cidSrc ? String.withCString(src.cString() + (i32)4) : (String*)0;
                        }
                    else
                        {
                        b.kind = (i32)UX_DOC_IMAGE;
                        p.cid = String.withCString(src.cString() + (i32)4);
                        p.type = String.withCString(pic != (UXHTMLResource*)0 && pic.mimeType != (u8*)0 ? pic.mimeType : (u8*)"image/png");
                        p.source = pic != (UXHTMLResource*)0 ? pic.bytes : Data.withCapacity((u32)0);
                        }
                    d.blocks.add(b);
                    from = e + (i32)1;
                    }
                i = e;
                }
            i = i + (i32)1;
            }
        d.takeText(html, from, n);
        // the document-level data parts the app knows, which no image names
        for (u32 k = (u32)0; gUXDocDataIds != (Array<String>*)0 && k < gUXDocDataIds.count(); k = k + (u32)1)
            {
            String* id = gUXDocDataIds.get(k);
            UXHTMLResource* r = UXDoc.ask(provider, String.withFormat("cid:%s", id.cString()).cString());
            if (r != (UXHTMLResource*)0 && r.bytes != (Data*)0)
                {
                d.setDataPart(id.cString(), r.mimeType != (u8*)0 ? r.mimeType : (u8*)"application/octet-stream", r.bytes);
                }
            }
        return d;
        }
    // the HTML in [a, b) as a text block, unless it holds no words
    void takeText(u8* html, i32 a, i32 b)
        {
        if (b <= a)
            {
            return;
            }
        u8* chunk = (u8*)malloc((u32)(b - a + (i32)1));
        for (i32 k = (i32)0; k < b - a; k = k + (i32)1)
            {
            chunk[k] = html[a + k];
            }
        chunk[b - a] = (u8)0;
        AttributedString* as = UXHTMLText.toAttributed(chunk);
        free((pointer)chunk);
        String* t = as.text();
        u8* s = t.cString();
        bool words = false;
        for (i32 k = (i32)0; s[k] != (u8)0; k = k + (i32)1)
            {
            if (s[k] != (u8)32 && s[k] != (u8)10 && s[k] != (u8)13 && s[k] != (u8)9)
                {
                words = true;
                break;
                }
            }
        if (words)
            {
            self.addText(as);
            }
        }
    static UXHTMLResource* ask(UXHTMLViewDelegate* provider, u8* url)
        {
        if (provider == (UXHTMLViewDelegate*)0)
            {
            return (UXHTMLResource*)0;
            }
        callback f UXHTMLResource*(UXHTMLView* v, u8* u) = &provider.htmlViewResource;
        if (!f)
            {
            return (UXHTMLResource*)0;
            }
        return f((UXHTMLView*)0, url);
        }
    static bool isCid(u8* s)
        {
        return s != (u8*)0 && UXDoc.lower(s[0]) == (u8)99 && UXDoc.lower(s[1]) == (u8)105 && UXDoc.lower(s[2]) == (u8)100 && s[3] == (u8)58;
        }
    static u8 lower(u8 c)
        {
        return c >= (u8)65 && c <= (u8)90 ? c + (u8)32 : c;
        }
    // The value of attribute name in the tag html[a, e) (entities &amp; &quot; &lt; &gt; &#39; read), or nil.
    static String* attr(u8* html, i32 a, i32 e, u8* name)
        {
        i32 nl = UXHTMLText.len(name);
        i32 k = a + (i32)1;
        while (k < e)
            {
            // an attribute starts after white space
            if (html[k] == (u8)32 || html[k] == (u8)9 || html[k] == (u8)10 || html[k] == (u8)13)
                {
                i32 s = k + (i32)1;
                i32 m = (i32)0;
                while (m < nl && s + m < e && UXDoc.lower(html[s + m]) == name[m])
                    {
                    m = m + (i32)1;
                    }
                i32 v = s + m;
                if (m == nl && v < e && (html[v] == (u8)61 || html[v] == (u8)32))
                    {
                    while (v < e && html[v] == (u8)32)
                        {
                        v = v + (i32)1;
                        }
                    if (v < e && html[v] == (u8)61)
                        {
                        v = v + (i32)1;
                        while (v < e && html[v] == (u8)32)
                            {
                            v = v + (i32)1;
                            }
                        u8 q = v < e ? html[v] : (u8)0;
                        i32 vs = v;
                        i32 ve = v;
                        if (q == (u8)34 || q == (u8)39)
                            {
                            vs = v + (i32)1;
                            ve = vs;
                            while (ve < e && html[ve] != q)
                                {
                                ve = ve + (i32)1;
                                }
                            }
                        else
                            {
                            while (ve < e && html[ve] != (u8)32 && html[ve] != (u8)62 && html[ve] != (u8)47)
                                {
                                ve = ve + (i32)1;
                                }
                            }
                        return UXDoc.unescape(html, vs, ve);
                        }
                    }
                }
            k = k + (i32)1;
            }
        return (String*)0;
        }
    static i32 attrInt(u8* html, i32 a, i32 e, u8* name)
        {
        String* s = UXDoc.attr(html, a, e, name);
        if (s == (String*)0)
            {
            return (i32)0;
            }
        u8* c = s.cString();
        i32 v = (i32)0;
        for (i32 k = (i32)0; c[k] >= (u8)48 && c[k] <= (u8)57; k = k + (i32)1)
            {
            v = v * (i32)10 + (i32)(c[k] - (u8)48);
            if (v > (i32)UX_COORD_MAX)
                {
                return (i32)UX_COORD_MAX; // a size no view can have; more digits would wrap
                }
            }
        return v;
        }
    static void utf8Into(UXHTMLBuf* o, i32 cp)
        {
        if (cp < (i32)$80)
            {
            o.byte((u8)cp);
            }
        else if (cp < (i32)$800)
            {
            o.byte((u8)((i32)$C0 | (cp >> (i32)6)));
            o.byte((u8)((i32)$80 | (cp & (i32)63)));
            }
        else if (cp < (i32)$10000)
            {
            o.byte((u8)((i32)$E0 | (cp >> (i32)12)));
            o.byte((u8)((i32)$80 | ((cp >> (i32)6) & (i32)63)));
            o.byte((u8)((i32)$80 | (cp & (i32)63)));
            }
        else
            {
            o.byte((u8)((i32)$F0 | (cp >> (i32)18)));
            o.byte((u8)((i32)$80 | ((cp >> (i32)12) & (i32)63)));
            o.byte((u8)((i32)$80 | ((cp >> (i32)6) & (i32)63)));
            o.byte((u8)((i32)$80 | (cp & (i32)63)));
            }
        }
    static String* unescape(u8* html, i32 a, i32 b)
        {
        UXHTMLBuf* o = new UXHTMLBuf();
        i32 k = a;
        while (k < b)
            {
            if (html[k] == (u8)38)
                {
                i32 used = (i32)0;
                i32 cp = UXHTMLText.entity(html, k, &used);
                if (cp >= (i32)0 && used > (i32)0)
                    {
                    UXDoc.utf8Into(o, cp);
                    k = k + used;
                    continue;
                    }
                }
            o.byte(html[k]);
            k = k + (i32)1;
            }
        return o.asString();
        }

    // ---- writing ---------------------------------------------------------------------------------
    // Each part's picture made from its live view (its kind's partPreview, else the view as its window
    // shows it), where it has one; a part without a view keeps the picture it came with.
    void preparePreviews(void)
        {
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = self.blockAt(i);
            if (b.kind != (i32)UX_DOC_PART || b.part.view == (UXView*)0)
                {
                continue;
                }
            UXDocPart* p = b.part;
            UXImage* im = (UXImage*)0;
            UXPartKind* k = p.kind();
            if (k != (UXPartKind*)0)
                {
                callback f UXImage*(UXView* v, i32 w, i32 h) = &k.partPreview;
                if (f)
                    {
                    im = f(p.view, p.width, p.height);
                    }
                }
            if (im == (UXImage*)0)
                {
                // drawn offscreen at its own size: whole even when scrolled out of sight or covered
                UXRect vf = p.view.frame();
                im = p.view.renderAt((i32)vf.w > (i32)0 ? (i32)vf.w : p.width, (i32)vf.h > (i32)0 ? (i32)vf.h : p.height);
                }
            if (im == (UXImage*)0)
                {
                im = UXDoc.snapshot(p.view);
                }
            if (im != (UXImage*)0)
                {
                p.preview = UXPngEncode.encode(im);
                }
            }
        }
    // A view as its window shows it, or nil (not in an open window, or a backend with no snapshot).
    static UXImage* snapshot(UXView* v)
        {
        if (v == (UXView*)0 || v.owner == (UXViewTree*)0 || v.owner.winHandle == (i32)0 || gDriver == (UXViewDriver*)0)
            {
            return (UXImage*)0;
            }
        UXRect r = v.absoluteFrame();
        if ((i32)r.w <= (i32)0 || (i32)r.h <= (i32)0)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make((i32)r.w, (i32)r.h);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        v.owner.flush(); // the pending display pass first: the picture shows what the screen will
        if (gDriver.windowSnapshot(v.owner.winHandle, (i32)r.x, (i32)r.y, (i32)r.w, (i32)r.h, im.px) == (i32)0)
            {
            return (UXImage*)0;
            }
        return im;
        }
    // The document as HTML: text as UXHTMLText writes it, each part and image as its <img>.
    String* toHTML(void)
        {
        UXHTMLBuf* o = new UXHTMLBuf();
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = self.blockAt(i);
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                o.add(UXHTMLText.fromAttributed(b.text, baseSize).cString());
                continue;
                }
            UXDocPart* p = b.part;
            o.add((u8*)"<div><img src=\"cid:");
            UXDoc.escapeInto(o, b.kind == (i32)UX_DOC_PART ? p.previewCid().cString() : p.cid.cString());
            o.add((u8*)"\"");
            // the picture's own aspect, so other mail apps do not stretch it: its size, made narrower to fit
            // the part's box when it is wider (a picture cropped to what the part shows is smaller than
            // the box the live view takes)
            i32 iw = p.width;
            i32 ih = p.height;
            i32 pw = (i32)0;
            i32 ph = (i32)0;
            if (b.kind == (i32)UX_DOC_PART && UXDoc.pngSize(p.preview, &pw, &ph))
                {
                iw = pw;
                ih = ph;
                if (p.width > (i32)0 && iw > p.width)
                    {
                    ih = (i32)((i64)ih * (i64)p.width / (i64)iw);
                    iw = p.width;
                    }
                }
            if (iw > (i32)0 && ih > (i32)0)
                {
                o.add(String.withFormat(" width=\"%d\" height=\"%d\"", iw, ih).cString());
                }
            o.add((u8*)" alt=\"");
            UXDoc.escapeInto(o, p.name != (String*)0 ? p.name.cString() : (u8*)"");
            o.add((u8*)"\"");
            if (b.kind == (i32)UX_DOC_PART)
                {
                o.add((u8*)" data-e3-part=\"cid:");
                UXDoc.escapeInto(o, p.cid.cString());
                o.add((u8*)"\" data-e3-type=\"");
                UXDoc.escapeInto(o, p.fullType().cString());
                o.add((u8*)"\"");
                }
            o.add((u8*)"></div>");
            }
        return o.asString();
        }
    // The MIME parts the HTML names: each part's source (its type) and picture (image/png), each image;
    // then the document-level data parts (dataPart set).  All inline, none with a file name.
    Array<UXDocMimePart>* mimeParts(void)
        {
        Array<UXDocMimePart>* out = new Array();
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = self.blockAt(i);
            if (b.kind == (i32)UX_DOC_PART)
                {
                out.add(UXDocMimePart.make(b.part.cid, b.part.fullType(), b.part.currentSource()));
                if (b.part.preview != (Data*)0)
                    {
                    out.add(UXDocMimePart.make(b.part.previewCid(), String.withCString((u8*)"image/png"), b.part.preview));
                    }
                }
            else if (b.kind == (i32)UX_DOC_IMAGE)
                {
                out.add(UXDocMimePart.make(b.part.cid, b.part.type, b.part.source));
                }
            }
        for (u32 k = (u32)0; k < dataParts.count(); k = k + (u32)1)
            {
            out.add(dataParts.get(k));
            }
        return out;
        }
    // The document as words, for the text/plain alternative: the text, and each part as its words
    // (its kind's partText, else its source when that is text, else its name in brackets).
    String* plainText(void)
        {
        UXHTMLBuf* o = new UXHTMLBuf();
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = self.blockAt(i);
            if (i > (u32)0)
                {
                o.add((u8*)"\n\n");
                }
            if (b.kind == (i32)UX_DOC_TEXT)
                {
                o.add(b.text.text().cString());
                continue;
                }
            String* words = (String*)0;
            UXPartKind* k = b.kind == (i32)UX_DOC_PART ? b.part.kind() : (UXPartKind*)0;
            Data* src = b.kind == (i32)UX_DOC_PART ? b.part.currentSource() : (Data*)0;
            if (k != (UXPartKind*)0)
                {
                callback f String*(Data* s) = &k.partText;
                if (f)
                    {
                    words = f(src);
                    }
                }
            if (words == (String*)0 && src != (Data*)0 && UXDoc.isText(src))
                {
                words = String.withBytes(src.bytes(), src.length());
                }
            if (words == (String*)0)
                {
                words = String.withFormat("[%s]", b.part.name != (String*)0 ? b.part.name.cString() : (u8*)"");
                }
            o.add(words.cString());
            }
        return o.asString();
        }
    // A PNG's size from its header (IHDR, right after the signature), or false when it is not a PNG.
    static bool pngSize(Data* d, i32* w, i32* h)
        {
        if (d == (Data*)0 || d.length() < (u32)24)
            {
            return false;
            }
        u8* b = d.bytes();
        if (b[0] != (u8)$89 || b[1] != (u8)80 || b[2] != (u8)78 || b[3] != (u8)71 || b[12] != (u8)73 || b[13] != (u8)72 || b[14] != (u8)68 || b[15] != (u8)82)
            {
            return false;
            }
        w[0] = ((i32)b[16] << (i32)24) | ((i32)b[17] << (i32)16) | ((i32)b[18] << (i32)8) | (i32)b[19];
        h[0] = ((i32)b[20] << (i32)24) | ((i32)b[21] << (i32)16) | ((i32)b[22] << (i32)8) | (i32)b[23];
        return w[0] > (i32)0 && h[0] > (i32)0;
        }
    // valid UTF-8 with no control characters but tab and line breaks
    static bool isText(Data* d)
        {
        u8* p = d.bytes();
        u32 n = d.length();
        u32 i = (u32)0;
        while (i < n)
            {
            u8 c = p[i];
            if (c < (u8)32 && c != (u8)9 && c != (u8)10 && c != (u8)13)
                {
                return false;
                }
            u32 more = c < (u8)$80 ? (u32)0 : c >= (u8)$F0 ? (u32)3 : c >= (u8)$E0 ? (u32)2 : c >= (u8)$C0 ? (u32)1 : (u32)9;
            if (more == (u32)9 || i + more >= n + (u32)1)
                {
                return false;
                }
            for (u32 k = (u32)1; k <= more; k = k + (u32)1)
                {
                if (i + k >= n || (p[i + k] & (u8)$C0) != (u8)$80)
                    {
                    return false;
                    }
                }
            i = i + more + (u32)1;
            }
        return true;
        }
    static void escapeInto(UXHTMLBuf* o, u8* s)
        {
        for (i32 k = (i32)0; s[k] != (u8)0; k = k + (i32)1)
            {
            u8 c = s[k];
            if (c == (u8)38)
                {
                o.add((u8*)"&amp;");
                }
            else if (c == (u8)34)
                {
                o.add((u8*)"&quot;");
                }
            else if (c == (u8)60)
                {
                o.add((u8*)"&lt;");
                }
            else if (c == (u8)62)
                {
                o.add((u8*)"&gt;");
                }
            else
                {
                o.byte(c);
                }
            }
        }

    // ---- containers ------------------------------------------------------------------------------
    // Whether the part at block i is a container (UXPartKind.partChildren): its kind here reads it
    // and has partChildren and partPlaceChildren, and its source names a list (perhaps empty).
    bool isContainer(u32 i)
        {
        if (heldNow != (Array<Number>*)0 && i < heldNow.count())
            {
            return heldNow.get(i).asI32() == (i32)-2;
            }
        return self.childIds(i) != (Array<String>*)0;
        }
    // The content ids the container at block i names (bare: no "cid:", no angle brackets), in its
    // order, each once; nil when block i is no container.
    Array<String>* childIds(u32 i)
        {
        if (i >= blocks.count() || self.blockAt(i).kind != (i32)UX_DOC_PART || !self.blockAt(i).part.readable())
            {
            return (Array<String>*)0;
            }
        UXDocPart* p = self.blockAt(i).part;
        UXPartKind* k = p.kind();
        callback ch Array<String>*(Data* src) = &k.partChildren;
        callback pl i32(UXView* c, Array<UXView>* kids, i32 width) = &k.partPlaceChildren;
        if (!ch)
            {
            return (Array<String>*)0;
            }
        if (!pl)
            {
            return (Array<String>*)0;
            }
        Array<String>* named = ch(p.currentSource());
        if (named == (Array<String>*)0)
            {
            return (Array<String>*)0;
            }
        Array<String>* out = new Array();
        for (u32 n = (u32)0; n < named.count(); n = n + (u32)1)
            {
            String* c = UXDoc.bareCid(named.get(n).cString());
            bool seen = c.byteLength() == (u32)0;
            for (u32 m = (u32)0; m < out.count() && !seen; m = m + (u32)1)
                {
                seen = out.get(m).equals(c);
                }
            if (!seen)
                {
                out.add(c);
                }
            }
        return out;
        }
    // The block of the part whose content id is cid ("cid:" and angle brackets allowed), or -1.
    i32 blockOfCid(u8* cid)
        {
        String* c = UXDoc.bareCid(cid);
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = self.blockAt(i);
            if (b.kind == (i32)UX_DOC_PART && b.part.cid != (String*)0 && b.part.cid.equals(c))
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }
    // Between these two containerOf and isContainer answer from one look at every part: a layout asks
    // for each block, and each answer read every container's source again.  The blocks stay as they are.
    void holdStart(void)
        {
        holding = holding + (u32)1;
        if (holding > (u32)1)
            {
            return;
            }
        Map* by = new Map(); // content id -> the first container that names it
        Array<Number>* held = new Array();
        for (u32 j = (u32)0; j < blocks.count(); j = j + (u32)1)
            {
            Array<String>* ids = self.childIds(j);
            held.add(Number.withI32(ids != (Array<String>*)0 ? (i32)-2 : (i32)-1));
            for (u32 n = (u32)0; ids != (Array<String>*)0 && n < ids.count(); n = n + (u32)1)
                {
                if (by.get((Hashable*)ids.get(n)) == (Object*)0)
                    {
                    by.set((Hashable*)ids.get(n), (Object*)Number.withI32((i32)j));
                    }
                }
            }
        for (u32 j = (u32)0; j < blocks.count(); j = j + (u32)1)
            {
            UXDocBlock* b = self.blockAt(j);
            if (b.kind != (i32)UX_DOC_PART || b.part.cid == (String*)0 || held.get(j).asI32() == (i32)-2)
                {
                continue;
                }
            Number* c = (Number*)by.get((Hashable*)b.part.cid);
            if (c != (Number*)0)
                {
                held.replaceAt(j, c);
                }
            }
        heldNow = held;
        }
    void holdEnd(void)
        {
        holding = holding > (u32)0 ? holding - (u32)1 : (u32)0;
        if (holding == (u32)0)
            {
            heldNow = (Array<Number>*)0;
            }
        }
    // The block of the container holding the part at block i, or -1: in the flow (a text block, an
    // image, a container, or a part no container names).
    i32 containerOf(u32 i)
        {
        if (heldNow != (Array<Number>*)0 && i < heldNow.count())
            {
            i32 c = heldNow.get(i).asI32();
            return c < (i32)0 ? (i32)-1 : c;
            }
        if (i >= blocks.count() || self.blockAt(i).kind != (i32)UX_DOC_PART || self.blockAt(i).part.cid == (String*)0 || self.isContainer(i))
            {
            return (i32)-1;
            }
        String* mine = self.blockAt(i).part.cid;
        for (u32 j = (u32)0; j < blocks.count(); j = j + (u32)1)
            {
            if (j == i)
                {
                continue;
                }
            Array<String>* ids = self.childIds(j);
            for (u32 n = (u32)0; ids != (Array<String>*)0 && n < ids.count(); n = n + (u32)1)
                {
                if (ids.get(n).equals(mine))
                    {
                    return (i32)j;
                    }
                }
            }
        return (i32)-1;
        }
    // The blocks the container at block c holds, in its order: each a part it names that exists, is
    // no container, and no earlier container holds.  Empty for a container that holds none; nil for a
    // block that is no container.
    Array<Number>* childBlocks(u32 c)
        {
        Array<String>* ids = self.childIds(c);
        if (ids == (Array<String>*)0)
            {
            return (Array<Number>*)0;
            }
        Array<Number>* out = new Array();
        for (u32 n = (u32)0; n < ids.count(); n = n + (u32)1)
            {
            i32 b = self.blockOfCid(ids.get(n).cString());
            if (b >= (i32)0 && self.containerOf((u32)b) == (i32)c)
                {
                out.add(Number.withI32(b));
                }
            }
        return out;
        }
    // The container at block c given these children (content ids, in order): its source rewritten by
    // its kind (partSourceWithChildren).  The view made from the old source is dropped (the caller
    // makes one from the new: UXDocView does).  false when block c is no container or its kind cannot
    // rewrite its children.
    bool setChildren(u32 c, Array<String>* cids)
        {
        if (!self.isContainer(c))
            {
            return false;
            }
        UXDocPart* p = self.blockAt(c).part;
        UXPartKind* k = p.kind();
        callback rw Data*(Data* src, Array<String>* ids) = &k.partSourceWithChildren;
        if (!rw)
            {
            return false;
            }
        Data* now = rw(p.currentSource(), cids);
        if (now == (Data*)0)
            {
            return false;
            }
        p.source = now;
        p.view = (UXView*)0;
        return true;
        }

    // ---- views -----------------------------------------------------------------------------------
    // Each part's live view, made by its kind (editable: editors), where a kind knows its type.
    void makeViews(bool editable)
        {
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            UXDocBlock* b = self.blockAt(i);
            if (b.kind != (i32)UX_DOC_PART || b.part.view != (UXView*)0)
                {
                continue;
                }
            UXPartKind* k = b.part.kind();
            if (k != (UXPartKind*)0 && b.part.readable()) // never a view of a source it cannot read
                {
                b.part.view = k.makePartView(b.part.source, editable);
                // the live view's box: as tall as its kind says at the box's width, if that is taller
                // than the picture's (a received part's box is its picture's; the view may show more)
                callback ph i32(Data* src, i32 width) = &k.partHeight;
                if (ph && b.part.width > (i32)0)
                    {
                    i32 want = ph(b.part.source, b.part.width);
                    if (want > b.part.height)
                        {
                        b.part.height = want;
                        }
                    }
                }
            }
        }
    }
