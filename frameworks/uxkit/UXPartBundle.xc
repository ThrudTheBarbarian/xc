// UXPartBundle.xc — kinds of part from signed bundles, third parties' as well as the app's: a bundle
// providing UXPartPlugin (UXPartPlugin.xc) is loaded with xc's Plugin, checked, and made a UXPartKind
// the app registers like any other.
//
//     bool ask(String* name, String* publisher, String* domain, String* keyId) { ... the user says ... }
//     UXPartKind* k = UXPartBundle.load(String.withCString("/path/to/dots"), &ask);
//     if (k == (UXPartKind*)0) ... UXPartBundle.lastError() says why ...
//     UXParts.add(k);
//
// On the web, where loading is asynchronous, UXPartBundle.loadAsync(where, &ask, &done) (natively it
// calls done at once).  Plugin checks the signature, the trust (the consent callback asked the first
// time), the platform's build and its files' hashes; this checks the bundle provides UXPartPlugin and
// was built against a major UXKit reads.  A separate file from UXParts.xc so that an app without
// bundles links none of Plugin's code.
//
// A bundle's part has a view the host makes (UXBundleView): it shows what the bundle draws into an RGBA
// buffer at the view's size, asked again whenever the source, a wired input or the size changes.  Its
// output values are Data (the bytes the app and the bundle agree on); an input value given as Data or
// String goes across as its bytes.
#import "UXParts.xc"
#import "Plugin.xc"
#import "UXPartPlugin.xc"

typedef void UXPartBundleDone_t(UXPartKind* kind, String* error);

String* gUXPartBundleError = (String*)0;
UXPartBundleDone_t* gUXPartBundleDone = (UXPartBundleDone_t*)0;
u32 gUXBundleViewSerial = (u32)0;

class UXPartBundle
    {
    // Why the last load was refused.
    static String* lastError(void)
        {
        return gUXPartBundleError != (String*)0 ? gUXPartBundleError : String.withCString((u8*)"");
        }
    // The UXPartPlugin major.minor this UXKit reads: a bundle of the same major (any minor) or older.
    static u32 versionMajor(void)
        {
        return UXPartPlugin.versionMajor();
        }
    static u32 versionMinor(void)
        {
        return UXPartPlugin.versionMinor();
        }
    // The bundle at path (a directory, or a URL Plugin fetches), as a kind; nil when it is refused.
    static UXPartKind* load(String* path, PluginConsent_t* consent)
        {
        gUXPartBundleError = (String*)0;
        Plugin* p = Plugin.load(path, consent);
        return UXPartBundle.adopt(p);
        }
    // The same, the web's way: done(kind, nil), or done(nil, why).  One load at a time: a second while
    // one is in flight is refused (done(nil, why) at once).
    static void loadAsync(String* where, PluginConsent_t* consent, UXPartBundleDone_t* done)
        {
        if (gUXPartBundleDone != (UXPartBundleDone_t*)0)
            {
            done((UXPartKind*)0, String.withCString((u8*)"another part bundle is loading"));
            return;
            }
        gUXPartBundleError = (String*)0;
        gUXPartBundleDone = done;
        Plugin.loadAsync(where, consent, &uxPartBundleLoaded);
        }
    static void loaded(Plugin* p)
        {
        UXPartBundleDone_t* done = gUXPartBundleDone;
        gUXPartBundleDone = (UXPartBundleDone_t*)0;
        UXPartKind* k = UXPartBundle.adopt(p);
        if (done != (UXPartBundleDone_t*)0)
            {
            done(k, k == (UXPartKind*)0 ? UXPartBundle.lastError() : (String*)0);
            }
        }
    static UXPartKind* fail(String* why)
        {
        gUXPartBundleError = why;
        return (UXPartKind*)0;
        }
    static UXPartKind* adopt(Plugin* p)
        {
        if (p == (Plugin*)0)
            {
            return UXPartBundle.fail(Plugin.lastError());
            }
        pointer t = p.table(String.withCString((u8*)"UXPartPlugin"));
        if (t == (pointer)0)
            {
            return UXPartBundle.fail(String.withCString((u8*)"the bundle provides no UXPartPlugin: it is no kind of part"));
            }
        UXPartPlugin.bind(t);
        u32 abi = UXPartPlugin.abi();
        u32 maj = abi >> (u32)16;
        u32 min = abi & (u32)65535;
        if (maj != UXPartPlugin.versionMajor())
            {
            return UXPartBundle.fail(String.withFormat(maj > UXPartPlugin.versionMajor()
                    ? "the bundle needs UXPartPlugin %u.%u, newer than this UXKit's %u.%u: a newer app reads it"
                    : "the bundle was built for UXPartPlugin %u.%u, which this UXKit (%u.%u) no longer reads",
                    maj, min, UXPartPlugin.versionMajor(), UXPartPlugin.versionMinor()));
            }
        UXBundleKind* k = new UXBundleKind();
        k.plugin = p;
        k.table = t;
        k.type = k.word((u32)UX_PLUGIN_TYPE);
        k.name = k.word((u32)UX_PLUGIN_NAME);
        if (k.type.byteLength() == (u32)0 || k.name.byteLength() == (u32)0)
            {
            return UXPartBundle.fail(String.withCString((u8*)"the bundle's kind gives no type or no name"));
            }
        k.version = k.word((u32)UX_PLUGIN_VERSION);
        if (k.version.byteLength() == (u32)0)
            {
            k.version = String.withCString((u8*)"1.0");
            }
        k.grammar = k.word((u32)UX_PLUGIN_GRAMMAR);
        k.grammarURL = k.word((u32)UX_PLUGIN_GRAMMAR_URL);
        k.icon = k.word((u32)UX_PLUGIN_ICON);
        k.summary = k.word((u32)UX_PLUGIN_SUMMARY);
        return (UXPartKind*)k;
        }
    }

void uxPartBundleLoaded(Plugin* p)
    {
    UXPartBundle.loaded(p);
    }

// A kind a bundle provides.  Every call binds the bundle's table first: UXPartPlugin is called through
// one binding, and several bundles may provide it.
class UXBundleKind : Object<UXPartKind>
    {
    Plugin* plugin;
    pointer table;
    String* type;
    String* name;
    String* version;
    String* grammar;
    String* grammarURL;
    String* icon;
    String* summary;

    void use(void)
        {
        UXPartPlugin.bind(table);
        }
    // a buffer-filling call's result as Data: asked with 256 bytes, then again with what it needed
    String* word(u32 what)
        {
        self.use();
        u8[256] b;
        u32 n = UXPartPlugin.info(what, &b[0], (u32)256);
        if (n <= (u32)256)
            {
            return String.withBytes(&b[0], n);
            }
        Data* d = Data.withLength(n);
        u32 m = UXPartPlugin.info(what, d.bytes(), n);
        return String.withBytes(d.bytes(), m < n ? m : n);
        }
    static Data* srcOf(Data* d)
        {
        return d != (Data*)0 ? d : Data.withCapacity((u32)0);
        }

    u8* partType(void)
        {
        return type.cString();
        }
    u8* partName(void)
        {
        return name.cString();
        }
    u8* partVersion(void)
        {
        return version.cString();
        }
    u8* partGrammar(void)
        {
        return grammar.byteLength() > (u32)0 ? grammar.cString() : (u8*)0;
        }
    u8* partGrammarURL(void)
        {
        return grammarURL.byteLength() > (u32)0 ? grammarURL.cString() : (u8*)0;
        }
    u8* partIcon(void)
        {
        return icon.byteLength() > (u32)0 ? icon.cString() : (u8*)0;
        }
    u8* partSummary(void)
        {
        return summary.byteLength() > (u32)0 ? summary.cString() : (u8*)0;
        }
    UXView* makePartView(Data* source, bool editable)
        {
        UXBundleView* v = new UXBundleView();
        gUXBundleViewSerial = gUXBundleViewSerial + (u32)1;
        v.ident = gUXBundleViewSerial;
        v.bundleKind = self;
        v.source = UXBundleKind.srcOf(source);
        self.use();
        UXPartPlugin.open(v.ident, v.source.bytes(), v.source.length());
        return (UXView*)v;
        }
    Data* partSource(UXView* v)
        {
        return ((UXBundleView*)v).source;
        }
    UXImage* partPreview(UXView* v, i32 w, i32 h)
        {
        Data* px = ((UXBundleView*)v).draw(w, h);
        if (px == (Data*)0)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make(w, h);
        u8* b = px.bytes();
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            u8* q = b + i * (i32)4;
            im.px[i] = ((u32)q[3] << (u32)24) | ((u32)q[0] << (u32)16) | ((u32)q[1] << (u32)8) | (u32)q[2];
            }
        return im;
        }
    Data* newPartSource(void)
        {
        self.use();
        u8[256] b;
        u32 n = UXPartPlugin.newSource(&b[0], (u32)256);
        if (n <= (u32)256)
            {
            return Data.withBytes(&b[0], n);
            }
        Data* d = Data.withLength(n);
        self.use();
        u32 m = UXPartPlugin.newSource(d.bytes(), n);
        d.setLength(m < n ? m : n);
        return d;
        }
    i32 partHeight(Data* source, i32 width)
        {
        Data* s = UXBundleKind.srcOf(source);
        self.use();
        i32 h = UXPartPlugin.height(s.bytes(), s.length(), width);
        return h > (i32)0 ? h : width * (i32)2 / (i32)3;
        }
    String* partText(Data* source)
        {
        Data* s = UXBundleKind.srcOf(source);
        Data* t = self.textCall(s, false);
        if (t == (Data*)0)
            {
            return String.withBytes(s.bytes(), s.length());
            }
        return String.withBytes(t.bytes(), t.length());
        }
    Array<UXPartPort>* partPorts(Data* source)
        {
        Data* s = UXBundleKind.srcOf(source);
        Data* lines = self.textCall(s, true);
        return UXParts.standardPorts(lines != (Data*)0 ? lines : s);
        }
    // text (ports false) or ports (true) of s; nil when the bundle gives none
    Data* textCall(Data* s, bool ports)
        {
        u32 cap = (u32)1024;
        for (u32 tries = (u32)0; tries < (u32)2; tries = tries + (u32)1)
            {
            Data* d = Data.withLength(cap);
            self.use();
            u32 n = ports ? UXPartPlugin.ports(s.bytes(), s.length(), d.bytes(), cap) : UXPartPlugin.text(s.bytes(), s.length(), d.bytes(), cap);
            if (n == (u32)0)
                {
                return (Data*)0;
                }
            if (n <= cap)
                {
                d.setLength(n);
                return d;
                }
            cap = n;
            }
        return (Data*)0;
        }
    Object* partOutput(UXView* v, u8* port)
        {
        u32 pn = (u32)UXHTMLText.len(port);
        u32 cap = (u32)1024;
        for (u32 tries = (u32)0; tries < (u32)2; tries = tries + (u32)1)
            {
            Data* d = Data.withLength(cap);
            self.use();
            u32 n = UXPartPlugin.output(((UXBundleView*)v).ident, port, pn, d.bytes(), cap);
            if (n == (u32)0)
                {
                return (Object*)0;
                }
            if (n <= cap)
                {
                d.setLength(n);
                return (Object*)d;
                }
            cap = n;
            }
        return (Object*)0;
        }
    void partInput(UXView* v, u8* port, Object* value)
        {
        Data* d = (Data*)0;
        if (value != (Object*)0)
            {
            String* cn = value.className();
            if (cn != (String*)0 && cn.equals(String.withCString((u8*)"Data")))
                {
                d = (Data*)value;
                }
            else if (cn != (String*)0 && cn.equals(String.withCString((u8*)"String")))
                {
                String* s = (String*)value;
                d = Data.withBytes(s.cString(), s.byteLength());
                }
            else
                {
                d = Data.withCapacity((u32)0);
                }
            }
        self.use();
        UXPartPlugin.input(((UXBundleView*)v).ident, port, (u32)UXHTMLText.len(port), d != (Data*)0 ? d.bytes() : (u8*)0, d != (Data*)0 ? d.length() : (u32)0);
        v.setNeedsDisplay();
        }
    }

// A bundle part's view: the bundle's picture at the view's size.
class UXBundleView : UXView
    {
    u32 ident;
    UXBundleKind* bundleKind;
    Data* source;
    // the bundle's RGBA at w x h, or nil when it drew nothing
    Data* draw(i32 w, i32 h)
        {
        if (w < (i32)1 || h < (i32)1)
            {
            return (Data*)0;
            }
        Data* px = Data.withLength((u32)(w * h * (i32)4));
        bundleKind.use();
        if (UXPartPlugin.render(ident, w, h, px.bytes(), px.length()) == (u32)0)
            {
            return (Data*)0;
            }
        return px;
        }
    void drawRect(UXGraphics* g, UXRect d)
        {
        UXRect b = self.bounds();
        Data* px = self.draw((i32)b.w, (i32)b.h);
        if (px != (Data*)0)
            {
            g.drawPixels(px.bytes(), (i32)b.w, (i32)b.h, (i32)UXPIX_RGBA, b, b, (i32)255);
            }
        }
    // A new source (an app's edit through the bundle's own format): the bundle shows it.
    void setSource(Data* s)
        {
        source = UXBundleKind.srcOf(s);
        bundleKind.use();
        UXPartPlugin.open(ident, source.bytes(), source.length());
        self.setNeedsDisplay();
        }
    void dealloc(void)
        {
        if (bundleKind != (UXBundleKind*)0)
            {
            bundleKind.use();
            UXPartPlugin.close(ident);
            }
        }
    }
