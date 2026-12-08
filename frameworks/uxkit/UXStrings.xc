// UXStrings.xc — the app's text by key, per language (UXRSC-JSON.md §6): what a form's
// { "key": "pairing.title" } shows, and what code formats a warning that names a person with.
//
//   UXStrings.loadJSON((u8*)"en", englishData);          // { "pairing.title": "Pair a device", ... }
//   UXStrings.loadJSON((u8*)"de", germanData);
//   UXStrings.setLanguage((u8*)"de");
//   String* t = UXStrings.text((u8*)"pairing.title");
//   String* w = UXStrings.format1((u8*)"recipient.unencrypted", String.withCString("Dave"));
//   String* n = UXStrings.plural((u8*)"inbox.unread", count);   // { "one": "%d unread", "other": ... }
//
// A key the language lacks falls back to English, and a key neither has shows itself, so a missing
// string is visible rather than blank.  A strings file is JSON (comments allowed): each key maps to
// its text, or for a plural to an object of CLDR categories ("zero", "one", "two", "few", "many",
// "other"; "other" is required).  In the text, %1$@ .. %9$@ are the arguments by number, %@ the next
// one, %d the count (plural), %% a percent sign.
#import "Foundation.xc"
#import "JSON.xc"

Map* gUXStringTables;   // language -> Map of key -> String or Map (plural forms)
String* gUXStringsLang; // the current language; "en" when unset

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
