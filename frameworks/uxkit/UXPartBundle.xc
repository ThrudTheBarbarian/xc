// UXPartBundle.xc — kinds of part from signed bundles, third parties' as well as the app's: a bundle
// providing UXPartPlugin (UXPartPlugin.xc) is loaded with xc's Plugin, checked, and made a UXPartKind
// the app registers like any other.
//
//     bool ask(String* name, String* publisher, String* domain, String* keyId) { ... the user says ... }
//     UXPartKind* k = UXPartBundle.load(String.withCString("/path/to/dots"), &ask);
//     if (k == (UXPartKind*)0) ... UXPartBundle.lastError() says why ...
//     UXParts.add(k);
//
// On the web, where loading is asynchronous, UXPartBundle.loadAsync(where, &ask, &done), or
// loadAsyncThen with a block (natively both call done at once); several loads may be in flight.
// Plugin checks the signature, the trust (the consent callback asked the first time), the platform's
// build and its files' hashes; this checks, from the signed manifest and before calling anything, that
// the bundle provides UXPartPlugin at a major UXKit reads.  Each bundle's kind calls through its own
// handle (UXPartPlugin.with), so the kinds of several bundles can be used together.  A separate file
// from UXParts.xc so that an app without bundles links none of Plugin's code.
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
    // The same, the web's way: done(kind, nil), or done(nil, why).  Any number may be in flight; each
    // load's done is called with its own result.
    static void loadAsync(String* where, PluginConsent_t* consent, UXPartBundleDone_t* done)
        {
        UXPartBundle.loadAsyncThen(where, consent, block void(UXPartKind* k, String* why) { done(k, why); });
        }
    // As loadAsync, with a block for done, so the caller can keep what it needs with each load.
    static void loadAsyncThen(String* where, PluginConsent_t* consent, block done void(UXPartKind*, String*))
        {
        Plugin.loadAsyncThen(where, consent, block void(Plugin* p) {
            UXPartKind* k = UXPartBundle.adopt(p);
            done(k, k == (UXPartKind*)0 ? UXPartBundle.lastError() : (String*)0);
            });
        }
    static UXPartKind* fail(String* why)
        {
        gUXPartBundleError = why;
        return (UXPartKind*)0;
        }
    // "major.minor" as major and minor; false when it is not that
    static bool parseVersion(String* v, u32* major, u32* minor)
        {
        u8* c = v.cString();
        u32 i = (u32)0;
        u32 a = (u32)0;
        u32 b = (u32)0;
        bool any = false;
        while (c[i] >= (u8)48 && c[i] <= (u8)57)
            {
            a = a * (u32)10 + (u32)(c[i] - (u8)48);
            i = i + (u32)1;
            any = true;
            }
        if (!any || c[i] != (u8)46)
            {
            return false;
            }
        i = i + (u32)1;
        any = false;
        while (c[i] >= (u8)48 && c[i] <= (u8)57)
            {
            b = b * (u32)10 + (u32)(c[i] - (u8)48);
            i = i + (u32)1;
            any = true;
            }
        if (!any || c[i] != (u8)0)
            {
            return false;
            }
        *major = a;
        *minor = b;
        return true;
        }
    static UXPartKind* adopt(Plugin* p)
        {
        gUXPartBundleError = (String*)0;
        if (p == (Plugin*)0)
            {
            return UXPartBundle.fail(Plugin.lastError());
            }
        // the version from the signed manifest, before anything of the bundle's is called
        String* proto = String.withCString((u8*)"UXPartPlugin");
        String* v = p.provides(proto);
        if (v == (String*)0)
            {
            return UXPartBundle.fail(String.withCString((u8*)"the bundle provides no UXPartPlugin: it is no kind of part"));
            }
        u32 maj = (u32)0;
        u32 min = (u32)0;
        if (!UXPartBundle.parseVersion(v, &maj, &min))
            {
            return UXPartBundle.fail(String.withFormat("the bundle gives UXPartPlugin version \"%s\", not major.minor", v.cString()));
            }
        if (maj != UXPartPlugin.versionMajor())
            {
            return UXPartBundle.fail(String.withFormat(maj > UXPartPlugin.versionMajor()
                    ? "the bundle needs UXPartPlugin %u.%u, newer than this UXKit's %u.%u: a newer app reads it"
                    : "the bundle was built for UXPartPlugin %u.%u, which this UXKit (%u.%u) no longer reads",
                    maj, min, UXPartPlugin.versionMajor(), UXPartPlugin.versionMinor()));
            }
        pointer t = p.table(proto);
        if (t == (pointer)0)
            {
            return UXPartBundle.fail(String.withCString((u8*)"the bundle provides no UXPartPlugin: it is no kind of part"));
            }
        UXBundleKind* k = new UXBundleKind();
        k.plugin = p;
        k.call = UXPartPlugin.with(t);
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

// A kind a bundle provides.  Its calls go through the bundle's own handle, so the kinds of several
// bundles are used together without rebinding.
class UXBundleKind : Object<UXPartKind>
    {
    Plugin* plugin;
    UXPartPluginHandle* call;
    String* type;
    String* name;
    String* version;
    String* grammar;
    String* grammarURL;
    String* icon;
    String* summary;

    // a buffer-filling call's result as Data: asked with 256 bytes, then again with what it needed
    String* word(u32 what)
        {
        u8[256] b;
        u32 n = call.info(what, &b[0], (u32)256);
        if (n <= (u32)256)
            {
            return String.withBytes(&b[0], n);
            }
        Data* d = Data.withLength(n);
        u32 m = call.info(what, d.bytes(), n);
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
        call.open(v.ident, v.source.bytes(), v.source.length());
        return (UXView*)v;
        }
    Data* partSource(UXView* v)
        {
        return ((UXBundleView*)v).source;
        }
    UXImage* partPreview(UXView* v, i32 w, i32 h)
        {
        if (!UXImage.sizeOK(w, h))
            {
            return (UXImage*)0;
            }
        Data* px = ((UXBundleView*)v).draw(w, h);
        // the plugin's answer is believed only as far as its length goes
        if (px == (Data*)0 || (u64)px.length() < (u64)w * (u64)h * (u64)4)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make(w, h);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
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
        u8[256] b;
        u32 n = call.newSource(&b[0], (u32)256);
        if (n <= (u32)256)
            {
            return Data.withBytes(&b[0], n);
            }
        Data* d = Data.withLength(n);
        u32 m = call.newSource(d.bytes(), n);
        d.setLength(m < n ? m : n);
        return d;
        }
    i32 partHeight(Data* source, i32 width)
        {
        Data* s = UXBundleKind.srcOf(source);
        i32 h = call.height(s.bytes(), s.length(), width);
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
                u32 n = ports ? call.ports(s.bytes(), s.length(), d.bytes(), cap) : call.text(s.bytes(), s.length(), d.bytes(), cap);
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
                u32 n = call.output(((UXBundleView*)v).ident, port, pn, d.bytes(), cap);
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
        call.input(((UXBundleView*)v).ident, port, (u32)UXHTMLText.len(port), d != (Data*)0 ? d.bytes() : (u8*)0, d != (Data*)0 ? d.length() : (u32)0);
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
        if (bundleKind.call.render(ident, w, h, px.bytes(), px.length()) == (u32)0)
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
        bundleKind.call.open(ident, source.bytes(), source.length());
        self.setNeedsDisplay();
        }
    void dealloc(void)
        {
        if (bundleKind != (UXBundleKind*)0)
            {
                bundleKind.call.close(ident);
            }
        }
    }
