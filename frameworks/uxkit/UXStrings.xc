// UXStrings.xc — the app's text by key, per language (UXRSC-JSON.md §6): what a form's
// { "key": "pairing.title" } shows, and what code formats a warning that names a person with.
//
//   UXStrings.loadJSON((u8*)"en", englishData);          // { "pairing.title": "Pair a device", ... }
//   UXStrings.loadJSON((u8*)"de", germanData);
//   UXStrings.setLanguage((u8*)"de");
//   String* t = UXStrings.text((u8*)"pairing.title");
//   String* w = UXStrings.format1((u8*)"recipient.unencrypted", String.withCString("Dave"));
//   String* n = UXStrings.plural((u8*)"inbox.unread", count);   // { "one": "%d unread", "other": ... }
//   UXStrings.useSystemLanguage();   // or setLanguage: the user's own choice, from the tables loaded
//
// A key the language lacks falls back to English, and a key neither has shows itself, so a missing
// string is visible rather than blank.  A strings file is JSON (comments allowed): each key maps to
// its text, or for a plural to an object of CLDR categories ("zero", "one", "two", "few", "many",
// "other"; "other" is required).  In the text, %1$@ .. %9$@ are the arguments by number, %@ the next
// one, %d the count (plural), %% a percent sign.
#import "Foundation.xc"
#import "JSON.xc"
#import "Platform.xc"

Map* gUXStringTables;   // language -> Map of key -> String or Map (plural forms)
String* gUXStringsLang; // the current language; "en" when unset
String* gUXSystemLanguages; // the system's preferred languages, comma-separated, where a driver reads
                            // them at boot (Android: LocaleList; the web: navigator.languages)

#if OS_darwin
#import <CoreFoundation>
pointer CFLocaleCopyPreferredLanguages(void);
i64 CFArrayGetCount(pointer theArray);
pointer CFArrayGetValueAtIndex(pointer theArray, i64 idx);
u8 CFStringGetCString(pointer str, u8* buffer, i64 bufferSize, u32 encoding);
void CFRelease(pointer cf);
#elif OS_windows
i32 GetUserPreferredUILanguages(u32 flags, u32* count, u16* buffer, u32* size);
#endif

class UXStrings : Object
    {
    static Map* tables(void)
        {
        if (gUXStringTables == (Map*)0)
            {
            gUXStringTables = new Map();
            }
        return gUXStringTables;
        }
    // Add (or replace) a language's table from a strings file.  False, with nothing changed, for text
    // that is not a JSON object.
    static bool loadJSON(u8* lang, Data* data)
        {
        Map* m = (Map*)0;
        try
            {
            m = (Map* ?)JSONSource.parseData(data).value();
            }
        catch (JSONError e)
            {
            return false;
            }
        if (m == (Map*)0)
            {
            return false;
            }
        UXStrings.tables().set(String.withCString(lang), (Object*)m);
        return true;
        }
    // Add one string (a test, or an app building its table in code).
    static void set(u8* lang, u8* key, u8* text)
        {
        String* l = String.withCString(lang);
        Map* t = (Map* ?)UXStrings.tables().get(l);
        if (t == (Map*)0)
            {
            t = new Map();
            UXStrings.tables().set(l, (Object*)t);
            }
        t.set(String.withCString(key), (Object*)String.withCString(text));
        }
    static void setLanguage(u8* lang)
        {
        gUXStringsLang = String.withCString(lang);
        }
    static String* language(void)
        {
        return gUXStringsLang != (String*)0 ? gUXStringsLang : String.withCString("en");
        }

    // ---- the system's languages -----------------------------------------------------------------
    // The user's preferred languages, most preferred first, as BCP 47 tags ("en-GB", "de"): NSLocale's
    // list on macOS and iOS, GetUserPreferredUILanguages on Windows, LocaleList on Android,
    // navigator.languages on the web, and LANGUAGE then LC_ALL / LC_MESSAGES / LANG elsewhere (GTK).
    // Never empty: "en" when the system says nothing.
    static Array<String>* preferredLanguages(void)
        {
        Array<String>* out = new Array();
        bool fromDriver = gUXSystemLanguages != (String*)0;
        if (fromDriver)
            {
            UXStrings.addTags(out, gUXSystemLanguages.cString(), (u8)44);
            }
        if (!fromDriver)
            {
#if OS_darwin
            pointer arr = CFLocaleCopyPreferredLanguages();
            if (arr != (pointer)0)
                {
                u8* buf = new u8[(u32)64];
                i64 n = CFArrayGetCount(arr);
                for (i64 i = (i64)0; i < n; i = i + (i64)1)
                    {
                    if (CFStringGetCString(CFArrayGetValueAtIndex(arr, i), buf, (i64)64, (u32)0x08000100) != (u8)0)
                        {
                        UXStrings.addTags(out, buf, (u8)44);
                        }
                    }
                delete buf;
                CFRelease(arr);
                }
#elif OS_windows
            u32 num = (u32)0;
            u32 size = (u32)0;
            if (GetUserPreferredUILanguages((u32)8, &num, (u16*)0, &size) != (i32)0 && size > (u32)0) // MUI_LANGUAGE_NAME
                {
                u16* w = new u16[size];
                if (GetUserPreferredUILanguages((u32)8, &num, w, &size) != (i32)0)
                    {
                    // a list of NUL-terminated names; the tags are ASCII
                    u8* b = new u8[size + (u32)1];
                    for (u32 i = (u32)0; i < size; i = i + (u32)1)
                        {
                        u16 c = w[i];
                        b[i] = c == (u16)0 ? (u8)44 : (c < (u16)128 ? (u8)c : (u8)63);
                        }
                    b[size] = (u8)0;
                    UXStrings.addTags(out, b, (u8)44);
                    delete b;
                    }
                delete w;
                }
#else
            UXStrings.addTags(out, Platform.env(String.withCString("LANGUAGE")).cString(), (u8)58);
            String* l = Platform.env(String.withCString("LC_ALL"));
            if (l.byteLength() == (u32)0)
                {
                l = Platform.env(String.withCString("LC_MESSAGES"));
                }
            if (l.byteLength() == (u32)0)
                {
                l = Platform.env(String.withCString("LANG"));
                }
            UXStrings.addTags(out, l.cString(), (u8)58);
#endif
            }
        if (out.count() == (u32)0)
            {
            out.add(String.withCString("en"));
            }
        return out;
        }
    // Adds each name in a list separated by `sep`, as a tag: "de_DE.UTF-8@euro" is "de-DE"; "C",
    // "POSIX" and repeats are left out.
    static void addTags(Array<String>* out, u8* list, u8 sep)
        {
        if (list == (u8*)0)
            {
            return;
            }
        u8* t = new u8[(u32)64];
        i32 i = (i32)0;
        while (true)
            {
            i32 n = (i32)0;
            bool cut = false; // past a '.' or '@': the codeset or modifier, not part of the tag
            while (list[i] != (u8)0 && list[i] != sep)
                {
                u8 c = list[i];
                if (c == (u8)46 || c == (u8)64)
                    {
                    cut = true;
                    }
                if (!cut && n < (i32)63 && c != (u8)32)
                    {
                    t[n] = c == (u8)95 ? (u8)45 : c;
                    n = n + (i32)1;
                    }
                i = i + (i32)1;
                }
            t[n] = (u8)0;
            String* tag = String.withCString(t);
            bool skip = n == (i32)0 || tag.equals(String.withCString("C")) || tag.equals(String.withCString("POSIX"));
            for (u32 j = (u32)0; !skip && j < out.count(); j = j + (u32)1)
                {
                skip = UXStrings.sameTag((String*)out.get(j), tag);
                }
            if (!skip)
                {
                out.add(tag);
                }
            if (list[i] == (u8)0)
                {
                break;
                }
            i = i + (i32)1;
            }
        delete t;
        }
    // Tags compared ignoring case, with '_' and '-' the same.
    static bool sameTag(String* a, String* b)
        {
        u8* x = a.cString();
        u8* y = b.cString();
        i32 i = (i32)0;
        while (true)
            {
            u8 c = x[i] >= (u8)65 && x[i] <= (u8)90 ? x[i] + (u8)32 : (x[i] == (u8)95 ? (u8)45 : x[i]);
            u8 d = y[i] >= (u8)65 && y[i] <= (u8)90 ? y[i] + (u8)32 : (y[i] == (u8)95 ? (u8)45 : y[i]);
            if (c != d)
                {
                return false;
                }
            if (c == (u8)0)
                {
                return true;
                }
            i = i + (i32)1;
            }
        return false;
        }
    // A tag's language alone: "de" for "de-AT".
    static String* baseOf(String* tag)
        {
        u8* x = tag.cString();
        i32 n = (i32)0;
        while (x[n] != (u8)0 && x[n] != (u8)45 && x[n] != (u8)95)
            {
            n = n + (i32)1;
            }
        u8* b = new u8[(u32)(n + (i32)1)];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            b[i] = x[i];
            }
        b[n] = (u8)0;
        String* r = String.withCString(b);
        delete b;
        return r;
        }
    // Of the languages loaded, the one that best suits `wanted` (most preferred first): the first
    // wanted language a table has exactly, or whose base language a table is ("de" for "de-AT"); then
    // the first one sharing a base language with a table ("de-DE" for "de-AT"); else "en".
    static String* bestLanguage(Array<String>* wanted)
        {
        Array* have = UXStrings.tables().allKeys();
        for (u32 i = (u32)0; i < wanted.count(); i = i + (u32)1)
            {
            String* w = (String*)wanted.get(i);
            String* wb = UXStrings.baseOf(w);
            for (u32 j = (u32)0; j < have.count(); j = j + (u32)1)
                {
                if (UXStrings.sameTag((String*)have.get(j), w))
                    {
                    return (String*)have.get(j);
                    }
                }
            for (u32 j = (u32)0; j < have.count(); j = j + (u32)1)
                {
                if (UXStrings.sameTag((String*)have.get(j), wb))
                    {
                    return (String*)have.get(j);
                    }
                }
            }
        for (u32 i = (u32)0; i < wanted.count(); i = i + (u32)1)
            {
            String* wb = UXStrings.baseOf((String*)wanted.get(i));
            for (u32 j = (u32)0; j < have.count(); j = j + (u32)1)
                {
                if (UXStrings.sameTag(UXStrings.baseOf((String*)have.get(j)), wb))
                    {
                    return (String*)have.get(j);
                    }
                }
            }
        return String.withCString("en");
        }
    // Shows the app in the system's language, as near as the loaded tables come (bestLanguage of
    // preferredLanguages); returns the language chosen.  Load the tables first.
    static String* useSystemLanguage(void)
        {
        String* l = UXStrings.bestLanguage(UXStrings.preferredLanguages());
        gUXStringsLang = l;
        return l;
        }
    // The entry for a key: the current language's, else English's, else 0.
    static Object* entry(u8* key)
        {
        String* k = String.withCString(key);
        Map* t = (Map* ?)UXStrings.tables().get(UXStrings.language());
        Object* v = t != (Map*)0 ? t.get(k) : (Object*)0;
        if (v == (Object*)0)
            {
            Map* en = (Map* ?)UXStrings.tables().get(String.withCString("en"));
            v = en != (Map*)0 ? en.get(k) : (Object*)0;
            }
        return v;
        }
    // A key's text (the key itself when no table has it).
    static String* text(u8* key)
        {
        Object* v = UXStrings.entry(key);
        String* s = (String* ?)v;
        if (s != (String*)0)
            {
            return s;
            }
        Map* forms = (Map* ?)v;
        if (forms != (Map*)0)
            {
            String* other = (String* ?)forms.get(String.withCString("other"));
            if (other != (String*)0)
                {
                return other;
                }
            }
        return String.withCString(key);
        }
    // A key's text with its arguments put in.
    static String* format(u8* key, Array<String>* args)
        {
        return UXStrings.substitute(UXStrings.text(key), args, (i32)0);
        }
    static String* format1(u8* key, String* a)
        {
        Array<String>* args = new Array();
        args.add(a);
        return UXStrings.format(key, args);
        }
    static String* format2(u8* key, String* a, String* b)
        {
        Array<String>* args = new Array();
        args.add(a);
        args.add(b);
        return UXStrings.format(key, args);
        }
    // A plural: the form the language's rule picks for `count`, with %d the count and the arguments.
    static String* plural(u8* key, i32 count)
        {
        return UXStrings.pluralWith(key, count, new Array());
        }
    static String* pluralWith(u8* key, i32 count, Array<String>* args)
        {
        Object* v = UXStrings.entry(key);
        Map* forms = (Map* ?)v;
        String* pattern = (String* ?)v;
        if (forms != (Map*)0)
            {
            String* cat = UXStrings.category(UXStrings.language(), count);
            pattern = (String* ?)forms.get(cat);
            if (pattern == (String*)0)
                {
                pattern = (String* ?)forms.get(String.withCString("other"));
                }
            }
        if (pattern == (String*)0)
            {
            pattern = String.withCString(key);
            }
        return UXStrings.substitute(pattern, args, count);
        }
    // The CLDR plural category for a whole number: the common rules (one/other for English, German,
    // Dutch, the Nordic languages, Spanish, Italian...; French's 0 and 1 are both one; none for
    // Chinese, Japanese, Korean; Slavic one/few/many for Russian, Ukrainian, Polish, Czech).
    static String* category(String* lang, i32 n)
        {
        u8* l = lang.cString();
        i32 a = n < (i32)0 ? (i32)0 - n : n;
        bool fr = l[0] == (u8)102 && l[1] == (u8)114;                       // fr
        bool none = (l[0] == (u8)122 && l[1] == (u8)104) || (l[0] == (u8)106 && l[1] == (u8)97) ||
                    (l[0] == (u8)107 && l[1] == (u8)111);                    // zh ja ko
        bool eastSlavic = (l[0] == (u8)114 && l[1] == (u8)117) || (l[0] == (u8)117 && l[1] == (u8)107); // ru uk
        bool pl = l[0] == (u8)112 && l[1] == (u8)108;
        bool cs = (l[0] == (u8)99 && l[1] == (u8)115) || (l[0] == (u8)115 && l[1] == (u8)107); // cs sk
        if (none)
            {
            return String.withCString("other");
            }
        if (fr)
            {
            return String.withCString(a <= (i32)1 ? (u8*)"one" : (u8*)"other");
            }
        if (eastSlavic || pl)
            {
            i32 m10 = a % (i32)10;
            i32 m100 = a % (i32)100;
            if (eastSlavic && m10 == (i32)1 && m100 != (i32)11)
                {
                return String.withCString("one");
                }
            if (pl && a == (i32)1)
                {
                return String.withCString("one");
                }
            if (m10 >= (i32)2 && m10 <= (i32)4 && (m100 < (i32)12 || m100 > (i32)14))
                {
                return String.withCString("few");
                }
            return String.withCString("many");
            }
        if (cs)
            {
            if (a == (i32)1)
                {
                return String.withCString("one");
                }
            return String.withCString(a >= (i32)2 && a <= (i32)4 ? (u8*)"few" : (u8*)"other");
            }
        return String.withCString(a == (i32)1 ? (u8*)"one" : (u8*)"other");
        }
    // %1$@ .. %9$@ by number, %@ the next argument, %d the count, %% a percent sign.
    static String* substitute(String* pattern, Array<String>* args, i32 count)
        {
        String* out = String.withCString("");
        u8* p = pattern.cString();
        u32 n = pattern.byteLength();
        u32 next = (u32)0;
        u32 i = (u32)0;
        while (i < n)
            {
            u8 c = p[i];
            if (c != (u8)37 || i + (u32)1 >= n)
                {
                out.appendByte(c);
                i = i + (u32)1;
                continue;
                }
            u8 d = p[i + (u32)1];
            if (d == (u8)37)
                {
                out.appendByte((u8)37);
                i = i + (u32)2;
                }
            else if (d == (u8)64)
                {
                if (next < args.count())
                    {
                    out.append((String* ?)args.get(next));
                    }
                next = next + (u32)1;
                i = i + (u32)2;
                }
            else if (d == (u8)100)
                {
                out.append(String.withI64((i64)count));
                i = i + (u32)2;
                }
            else if (d >= (u8)49 && d <= (u8)57 && i + (u32)3 < n && p[i + (u32)2] == (u8)36 && p[i + (u32)3] == (u8)64)
                {
                u32 k = (u32)(d - (u8)49);
                if (k < args.count())
                    {
                    out.append((String* ?)args.get(k));
                    }
                i = i + (u32)4;
                }
            else
                {
                out.appendByte(c);
                i = i + (u32)1;
                }
            }
        return out;
        }
    }
