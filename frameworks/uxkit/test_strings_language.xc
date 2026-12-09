// test_strings_language.xc — UXStrings and the system's languages: the tags read from each platform's
// own list, and which loaded table useSystemLanguage picks for them.  No window: it runs anywhere.
#import <Stdio.xc>
#import "UXStrings.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool is(String* s, u8* want)
    {
    return s.equals(String.withCString(want));
    }
Array<String>* tags(u8* list, u8 sep)
    {
    Array<String>* a = new Array();
    UXStrings.addTags(a, list, sep);
    return a;
    }
void main(void)
    {
    // the names systems give, as tags
    Array<String>* a = tags((u8*)"de_DE.UTF-8@euro:fr_FR:de-DE:C:POSIX::en", (u8)58);
    ck(a.count() == (u32)3 && is((String*)a.get(0), "de-DE") && is((String*)a.get(1), "fr-FR") && is((String*)a.get(2), "en"),
       "a LANGUAGE list: codesets, modifiers, C, POSIX and repeats dropped; _ is -");
    Array<String>* b = tags((u8*)"en-GB,de", (u8)44);
    ck(b.count() == (u32)2 && is((String*)b.get(0), "en-GB") && is((String*)b.get(1), "de"), "a comma-separated list");

    // the system's own list, never empty
    Array<String>* sys = UXStrings.preferredLanguages();
    ck(sys.count() > (u32)0 && ((String*)sys.get(0)).byteLength() > (u32)0, "the system's languages: at least one");
    Stdio.printf("  (system: %s", ((String*)sys.get(0)).cString());
    for (u32 i = (u32)1; i < sys.count(); i = i + (u32)1)
        {
        Stdio.printf(", %s", ((String*)sys.get(i)).cString());
        }
    Stdio.printf(")\n");

    // a driver's list wins (Android and the web read theirs at boot)
    gUXSystemLanguages = String.withCString("fr-CA,de-AT");
    Array<String>* d = UXStrings.preferredLanguages();
    ck(d.count() == (u32)2 && is((String*)d.get(0), "fr-CA"), "a driver's list is used as given");

    // which table suits
    UXStrings.set((u8*)"en", (u8*)"hi", (u8*)"Hello");
    UXStrings.set((u8*)"de", (u8*)"hi", (u8*)"Hallo");
    UXStrings.set((u8*)"pt-BR", (u8*)"hi", (u8*)"Olá");
    UXStrings.set((u8*)"pt-PT", (u8*)"hi", (u8*)"Olá!");
    ck(is(UXStrings.bestLanguage(tags((u8*)"pt-PT,de", (u8)44)), "pt-PT"), "an exact match first");
    ck(is(UXStrings.bestLanguage(tags((u8*)"de-AT,pt-BR", (u8)44)), "de"), "...then a wanted language's base, before a later exact one");
    ck(is(UXStrings.bestLanguage(tags((u8*)"PT_br", (u8)44)), "pt-BR"), "case and _ don't matter");
    ck(is(UXStrings.bestLanguage(tags((u8*)"ja,pt-AO", (u8)44)), "pt-BR") || is(UXStrings.bestLanguage(tags((u8*)"ja,pt-AO", (u8)44)), "pt-PT"),
       "...then a table sharing the base language");
    ck(is(UXStrings.bestLanguage(tags((u8*)"ja,ko", (u8)44)), "en"), "...else English");
    gUXSystemLanguages = String.withCString("de-CH,en");
    ck(is(UXStrings.useSystemLanguage(), "de") && is(UXStrings.text((u8*)"hi"), "Hallo"), "useSystemLanguage shows the app in it");
    Stdio.printf(gFails == (i32)0 ? "PASS: UXStrings and the system's languages\n" : "FAIL: %d check(s)\n", gFails);
    }
