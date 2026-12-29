// UXSpellCheck.xc — the local word list and checking behind the web spell checker (#1523): a word
// list fetched and cached through Foundation's Bundle (IndexedDB on the web), then checked in the
// wasm worker so no text leaves the device.  The dictionary is a plain UTF-8 word list, one word
// per line or whitespace separated, '#' starting a comment; the HTTP layer may deliver it compressed
// (content-encoding), and Bundle keeps the decoded bytes.
#import "Array.xc"
#import "Map.xc"
#import "String.xc"
#import "Number.xc"
#import "Range.xc"
#import "UXViewDriver.xc"

class UXWordList : Object
    {
    Map* words;             // lowercase word -> true
    Array<String>* list;    // the same words, for suggestions
    Map* extra;             // ignored and learned words -> true
    void init(void)
        {
        words = new Map();
        list = new Array();
        extra = new Map();
        }
    static bool letter(u8 c)
        {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z');
        }
    static bool tokenByte(u8 c)
        {
        return UXWordList.letter(c) || c == (u8)39 || c == (u8)45 || c >= (u8)128;
        }
    static bool space(u8 c)
        {
        return c == (u8)' ' || c == (u8)'\t' || c == (u8)'\n' || c == (u8)'\r';
        }
    // Lowercase ASCII into a NUL-terminated caller buffer (length checked by the caller).
    static void asciiLower(u8* out, u8* s, i32 n)
        {
        i32 i = (i32)0;
        while (i < n)
            {
            u8 c = s[i];
            if (c >= (u8)'A' && c <= (u8)'Z')
                {
                c = (u8)(c + (u8)32);
                }
            out[i] = c;
            i = i + (i32)1;
            }
        out[n] = (u8)0;
        }
    // A word for the list: trim apostrophes/hyphens at the ends, lowercase, ignore empty and very long.
    void addWord(u8* s, i32 n)
        {
        i32 a = (i32)0;
        i32 b = n;
        while (a < b && (s[a] == (u8)39 || s[a] == (u8)45)) { a = a + (i32)1; }
        while (b > a && (s[b - (i32)1] == (u8)39 || s[b - (i32)1] == (u8)45)) { b = b - (i32)1; }
        if (b - a <= (i32)0 || b - a > (i32)126) { return; }
        u8 buf[128];
        UXWordList.asciiLower(&buf[0], &s[a], b - a);
        String* k = String.withCString(&buf[0]);
        if (words.get((Hashable*)k) == (Object*)0)
            {
            words.set((Hashable*)k, (Object*)Number.withBool(true));
            list.add(k);
            }
        }
    void loadText(u8* bytes, i32 n)
        {
        i32 i = (i32)0;
        while (i < n)
            {
            u8 c = bytes[i];
            if (UXWordList.space(c))
                {
                i = i + (i32)1;
                continue;
                }
            if (c == (u8)'#')
                {
                while (i < n && bytes[i] != (u8)10) { i = i + (i32)1; }
                continue;
                }
            if (UXWordList.tokenByte(c))
                {
                i32 s = i;
                while (i < n && UXWordList.tokenByte(bytes[i])) { i = i + (i32)1; }
                self.addWord(&bytes[s], i - s);
                continue;
                }
            i = i + (i32)1;
            }
        }
    bool knownLower(u8* low)
        {
        String* k = String.withCString(low);
        return words.get((Hashable*)k) != (Object*)0 || extra.get((Hashable*)k) != (Object*)0;
        }
    bool hasWord(u8* s)
        {
        if (s == (u8*)0) { return false; }
        i32 n = (i32)0;
        while (s[n] != (u8)0) { n = n + (i32)1; }
        while (n > (i32)0 && (s[n - (i32)1] == (u8)39 || s[n - (i32)1] == (u8)45)) { n = n - (i32)1; }
        if (n <= (i32)0 || n > (i32)126) { return false; }
        u8 buf[128];
        UXWordList.asciiLower(&buf[0], s, n);
        return self.knownLower(&buf[0]);
        }
    // Add an ignored or learned word (not part of the fetched dictionary).
    void addExtra(u8* s)
        {
        if (s == (u8*)0) { return; }
        i32 n = (i32)0;
        while (s[n] != (u8)0) { n = n + (i32)1; }
        if (n <= (i32)0 || n > (i32)126) { return; }
        u8 buf[128];
        UXWordList.asciiLower(&buf[0], s, n);
        extra.set((Hashable*)String.withCString(&buf[0]), (Object*)Number.withBool(true));
        }
    // Every word not in the list, as byte ranges into text.  Tokens with non-ASCII bytes are left alone
    // (the word list is for Latin-script words), as are digits and symbols (not token bytes).
    Array<Range>* misspelled(String* text)
        {
        Array<Range>* out = new Array();
        if (text == (String*)0) { return out; }
        u8* p = text.cString();
        i32 n = (i32)text.byteLength();
        i32 i = (i32)0;
        while (i < n)
            {
            u8 c = p[i];
            if (!UXWordList.tokenByte(c))
                {
                i = i + (i32)1;
                continue;
                }
            i32 s = i;
            bool ascii = true;
            while (i < n && UXWordList.tokenByte(p[i]))
                {
                if (p[i] >= (u8)128) { ascii = false; }
                i = i + (i32)1;
                }
            i32 e = i;
            while (s < e && (p[s] == (u8)39 || p[s] == (u8)45)) { s = s + (i32)1; }
            while (e > s && (p[e - (i32)1] == (u8)39 || p[e - (i32)1] == (u8)45)) { e = e - (i32)1; }
            if (!ascii || e <= s || e - s > (i32)126)
                {
                continue;
                }
            u8 buf[128];
            UXWordList.asciiLower(&buf[0], &p[s], e - s);
            if (!self.knownLower(&buf[0]))
                {
                out.add(Range.make(s, e - s));
                }
            }
        return out;
        }
    static i32 distance(u8* a, i32 la, u8* b, i32 lb, i32 cap)
        {
        if (la - lb > cap || lb - la > cap) { return cap + (i32)1; }
        i32 d[130];
        for (i32 j = (i32)0; j <= lb; j = j + (i32)1) { d[j] = j; }
        for (i32 i = (i32)1; i <= la; i = i + (i32)1)
            {
            i32 prev = d[0];
            d[0] = i;
            i32 rowMin = d[0];
            for (i32 j = (i32)1; j <= lb; j = j + (i32)1)
                {
                i32 was = d[j];
                i32 cost = a[i - (i32)1] == b[j - (i32)1] ? (i32)0 : (i32)1;
                i32 v = prev + cost;
                if (d[j] + (i32)1 < v) { v = d[j] + (i32)1; }
                if (d[j - (i32)1] + (i32)1 < v) { v = d[j - (i32)1] + (i32)1; }
                d[j] = v;
                prev = was;
                if (v < rowMin) { rowMin = v; }
                }
            if (rowMin > cap) { return cap + (i32)1; }
            }
        return d[lb];
        }
    // Up to max words within edit distance 2, shortest distance first.  Scans the list: a
    // suggestion is asked for by an explicit action, not while typing.
    Array<String>* suggestions(u8* word, i32 max)
        {
        Array<String>* out = new Array();
        if (word == (u8*)0 || max <= (i32)0) { return out; }
        i32 n = (i32)0;
        while (word[n] != (u8)0) { n = n + (i32)1; }
        if (n <= (i32)0 || n > (i32)126) { return out; }
        u8 low[128];
        UXWordList.asciiLower(&low[0], word, n);
        Array* best = new Array();
        Array* dist = new Array();
        for (u32 k = (u32)0; k < list.count(); k = k + (u32)1)
            {
            String* cand = (String*)list.get(k);
            u8* cs = cand.cString();
            i32 cl = (i32)cand.byteLength();
            if (cl - n > (i32)2 || n - cl > (i32)2) { continue; }
            i32 d = UXWordList.distance(&low[0], n, cs, cl, (i32)2);
            if (d > (i32)2) { continue; }
            i32 at = (i32)0;
            while (at < (i32)best.count() && ((Number*)dist.get((u32)at)).asI32() <= d) { at = at + (i32)1; }
            best.insert((u32)at, (Object*)cand);
            dist.insert((u32)at, (Object*)Number.withI32(d));
            }
        i32 lim = (i32)best.count() < max ? (i32)best.count() : max;
        for (i32 i = (i32)0; i < lim; i = i + (i32)1)
            {
            out.add((String*)best.get((u32)i));
            }
        return out;
        }
    i32 wordCount(void)
        {
        return (i32)list.count();
        }
    }

// The web's dictionary, in the worker: fetched and cached by Foundation's Bundle, checked here.
// Nothing about the text is sent anywhere; only the dictionary URL is fetched.
UXWordList* gUXSpellWords;
// The ignored and learned words the web page keeps for the dictionary's language (lowercase, in
// order, with a set so each is listed once): added to the word list whenever it is loaded.
Array* gUXSpellExtraList;
Map* gUXSpellExtraSeen;

class UXSpellCheck
    {

    // Ask Bundle to load lang's dictionary from url (version gives it its own cached copy).
    static void setWebDictionary(u8* lang, u8* url, u8* version)
        {
        gUXSpellWords = (UXWordList*)0;
        UXSpellCheck.webResetExtras();
        if (gDriver == (UXViewDriver*)0) { return; }
        callback f void(u8*, u8*, u8*) = &gDriver.spellWebStart;
        if (f) { f(lang, url, version); }
        }
    static bool webConfigured(void)
        {
        if (gDriver == (UXViewDriver*)0) { return false; }
        callback f i32(void) = &gDriver.spellWebConfigured;
        if (f)
            {
            return f() != (i32)0;
            }
        return false;
        }
    static i32 webStatus(void)
        {
        if (gDriver == (UXViewDriver*)0) { return (i32)0; }
        callback f i32(void) = &gDriver.spellWebStatus;
        return f ? f() : (i32)0;
        }
    static void webStateChanged(void)
        {
        gUXSpellWords = (UXWordList*)0;
        }
    // The parsed dictionary, loading its bytes through the driver once it is ready; null while
    // loading or when there is no local dictionary.
    static UXWordList* words(void)
        {
        if (gUXSpellWords != (UXWordList*)0)
            {
            return gUXSpellWords;
            }
        if (gDriver == (UXViewDriver*)0 || UXSpellCheck.webStatus() != (i32)1)
            {
            return (UXWordList*)0;
            }
        callback sz i32(void) = &gDriver.spellWebSize;
        callback rd i32(u8*, i32) = &gDriver.spellWebRead;
        if (!sz)
            {
            return (UXWordList*)0;
            }
        if (!rd)
            {
            return (UXWordList*)0;
            }
        i32 n = sz();
        if (n <= (i32)0 || n > (i32)64000000)
            {
            return (UXWordList*)0;
            }
        u8* b = new u8[(u32)(n + (i32)1)];
        i32 got = rd(&b[0], n);
        if (got < (i32)0)
            {
            delete b;
            return (UXWordList*)0;
            }
        b[got] = (u8)0;
        UXWordList* w = new UXWordList();
        w.loadText(&b[0], got);
        if (gUXSpellExtraList != (Array*)0)
            {
            for (u32 k = (u32)0; k < gUXSpellExtraList.count(); k = k + (u32)1)
                {
                w.addExtra(((String*)gUXSpellExtraList.get(k)).cString());
                }
            }
        delete b;
        gUXSpellWords = w;
        return w;
        }
    static Array<Range>* misspelled(String* text)
        {
        UXWordList* w = UXSpellCheck.words();
        if (w == (UXWordList*)0) { return (Array<Range>*)0; }
        return w.misspelled(text);
        }
    static Array<String>* suggestions(u8* word, i32 max)
        {
        UXWordList* w = UXSpellCheck.words();
        if (w == (UXWordList*)0) { return new Array(); }
        return w.suggestions(word, max);
        }
    static void ignoreWord(u8* w)
        {
        UXWordList* d = UXSpellCheck.words();
        if (d != (UXWordList*)0) { d.addExtra(w); }
        if (w != (u8*)0 && UXSpellCheck.webConfigured())
            {
            i32 n = (i32)0;
            while (w[n] != (u8)0) { n = n + (i32)1; }
            UXSpellCheck.addExtraWord(w, n, true);
            }
        }
    static void learnWord(u8* w)
        {
        UXWordList* d = UXSpellCheck.words();
        if (d != (UXWordList*)0) { d.addExtra(w); }
        if (w != (u8*)0 && UXSpellCheck.webConfigured())
            {
            i32 n = (i32)0;
            while (w[n] != (u8)0) { n = n + (i32)1; }
            UXSpellCheck.addExtraWord(w, n, true);
            }
        }
    static void ensureExtras(void)
        {
        if (gUXSpellExtraList == (Array*)0) { gUXSpellExtraList = new Array(); }
        if (gUXSpellExtraSeen == (Map*)0) { gUXSpellExtraSeen = new Map(); }
        }
    // A new dictionary's language: its ignored and learned words are its own.
    static void webResetExtras(void)
        {
        gUXSpellExtraList = new Array();
        gUXSpellExtraSeen = new Map();
        }
    // The page's saved words for this language arrived (UTF-8, one word per line; 0 none): honored
    // now, and kept for when the dictionary is parsed.
    static void webExtraLoaded(u8* bytes, i32 n)
        {
        if (bytes == (u8*)0 || n <= (i32)0) { return; }
        i32 i = (i32)0;
        while (i < n)
            {
            if (!UXWordList.tokenByte(bytes[i]))
                {
                i = i + (i32)1;
                continue;
                }
            i32 s = i;
            while (i < n && UXWordList.tokenByte(bytes[i])) { i = i + (i32)1; }
            UXSpellCheck.addExtraWord(&bytes[s], i - s, false);
            }
        }
    // One ignored or learned word: lowercase, trimmed, once; in the loaded word list, and saved to
    // the page when asked.
    static void addExtraWord(u8* s, i32 n, bool save)
        {
        i32 a = (i32)0;
        i32 b = n;
        while (a < b && (s[a] == (u8)39 || s[a] == (u8)45)) { a = a + (i32)1; }
        while (b > a && (s[b - (i32)1] == (u8)39 || s[b - (i32)1] == (u8)45)) { b = b - (i32)1; }
        if (b - a <= (i32)0 || b - a > (i32)126) { return; }
        i32 k = a;
        while (k < b)
            {
            if (s[k] >= (u8)128) { return; }
            k = k + (i32)1;
            }
        u8 buf[128];
        UXWordList.asciiLower(&buf[0], &s[a], b - a);
        String* key = String.withCString(&buf[0]);
        UXSpellCheck.ensureExtras();
        if (gUXSpellExtraSeen.get((Hashable*)key) != (Object*)0) { return; }
        gUXSpellExtraSeen.set((Hashable*)key, (Object*)Number.withBool(true));
        gUXSpellExtraList.add(key);
        if (gUXSpellWords != (UXWordList*)0)
            {
            gUXSpellWords.addExtra(&buf[0]);
            }
        if (save)
            {
            UXSpellCheck.webSaveExtras();
            }
        }
    static void webSaveExtras(void)
        {
        if (gDriver == (UXViewDriver*)0) { return; }
        callback f void(u8*, i32) = &gDriver.spellWebExtraSave;
        if (!f) { return; }
        UXSpellCheck.ensureExtras();
        if (gUXSpellExtraList.count() == (u32)0) { return; }
        String* all = String.withCString((u8*)"");
        for (u32 i = (u32)0; i < gUXSpellExtraList.count(); i = i + (u32)1)
            {
            all = all.appending((String*)gUXSpellExtraList.get(i)).appending(String.withCString((u8*)"\n"));
            }
        f(all.cString(), (i32)all.byteLength());
        }
    }
