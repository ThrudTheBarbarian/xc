// test_part_bundle.xc — a kind of part from a signed bundle (UXPartBundle, run_part_bundle.sh): the
// dots bundle (test_part_bundle_dots.xc) loaded, registered through UXParts.add, inserted into a UXDoc
// and used there: its type, name, version, grammar and summary (asked twice, being long), its view's
// picture, its words, its ports, a value out of an output port and one into an input port, and the
// document written out with it.  The same on every target Plugin loads on (loadAsync: natively at once).
//     test_part_bundle <bundle dir or URL>              the checks; PASS at the end
//     test_part_bundle <bundle dir or URL> refused      prints "refused: <why>" (run_part_bundle.sh greps)
#import <Stdio.xc>
#import <Process.xc>
#import "UXPartBundle.xc"

i32 gFails = 0;
bool gRefused = false;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool yes(String* name, String* publisher, String* domain, String* keyId)
    {
    return true;
    }
bool same(String* s, u8* t)
    {
    return s != (String*)0 && s.equals(String.withCString(t));
    }
void loaded(UXPartKind* k, String* why)
    {
    if (gRefused)
        {
        Stdio.printf(k == (UXPartKind*)0 ? "refused: %s\n" : "loaded%s\n", k == (UXPartKind*)0 ? why.cString() : (u8*)"");
        return;
        }
    ck(k != (UXPartKind*)0, "the bundle loads as a kind of part");
    if (k == (UXPartKind*)0)
        {
        Stdio.printf("  (refused: %s)\nFAIL: %d check(s)\n", why.cString(), gFails);
        return;
        }
    UXParts.add(k);
    ck(UXParts.kindFor((u8*)"application/x-dots") == k, "registered through UXParts.add, found by its type");
    ck(same(String.withCString(k.partName()), (u8*)"Dots") && same(UXParts.versionOf(k), (u8*)"1.2"), "its name and the version it writes");
    ck(same(UXParts.grammarOf(k), (u8*)"dots 1.0") && UXParts.grammarURLOf(k) == (String*)0, "its language; no grammar link given, none");
    String* sum = UXParts.summaryOf(k);
    ck(sum != (String*)0 && sum.byteLength() > (u32)256 && sum.hasPrefix(String.withCString((u8*)"Insert a field of dots")),
       "a summary longer than the first buffer: asked again with room");
    ck(UXParts.iconOf(k).byteLength() == (u32)0, "no icon given: none");

    UXDoc* d = UXDoc.fromHTML((u8*)"<p>Before</p>", (UXHTMLViewDelegate*)0);
    UXDocPart* p = d.insertPart((u8*)"application/x-dots", d.count(), (i32)400);
    ck(p != (UXDocPart*)0 && p.height == (i32)100, "inserted into a document: the bundle's height for the width");
    ck(p != (UXDocPart*)0 && String.withBytes(p.source.bytes(), p.source.length()).equals(String.withCString((u8*)"dots 3")), "...with the bundle's new source");
    if (p == (UXDocPart*)0)
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        return;
        }
    UXView* v = k.makePartView(p.source, true);
    p.view = v;
    callback pv UXImage*(UXView* view, i32 w, i32 h) = &k.partPreview;
    UXImage* im = pv ? pv(v, (i32)8, (i32)4) : (UXImage*)0;
    ck(im != (UXImage*)0 && im.width() == (i32)8 && im.px[0] == (u32)0xFFFF0000, "its view's picture, drawn by the bundle (red)");
    Object* out = UXParts.outputOf(k, v, (u8*)"count");
    ck(out != (Object*)0 && ((Data*)out).length() == (u32)1 && ((Data*)out).bytes()[0] == (u8)51, "an output port's value: the bytes the bundle gives (\"3\")");
    ck(UXParts.outputOf(k, v, (u8*)"other") == (Object*)0, "...none from a port it does not have");
    ck(UXParts.inputTo(k, v, (u8*)"colour", (Object*)String.withCString((u8*)"blue")), "a value into an input port");
    im = pv ? pv(v, (i32)8, (i32)4) : (UXImage*)0;
    ck(im != (UXImage*)0 && im.px[0] == (u32)0xFF0000FF, "...and the picture follows it (blue)");
    Array<UXPartPort>* ps = p.ports();
    ck(ps.count() == (u32)2 && !ps.get((u32)0).isExport && same(ps.get((u32)0).label, (u8*)"Colour") && ps.get((u32)1).isExport,
       "its ports, as the bundle declares them");
    ck(d.plainText().hasPrefix(String.withCString((u8*)"Before")) && UXDocTest.has(d.plainText(), (u8*)"some dots"), "the document's words: the bundle's for its part");
    ck(UXDocTest.has(d.toHTML(), (u8*)"data-e3-type=\"application/x-dots; version=1.2\""), "written out: its type and version");
    Stdio.printf(gFails == (i32)0 ? "PASS: a part kind from a bundle\n" : "FAIL: %d check(s)\n", gFails);
    }
class UXDocTest
    {
    static bool has(String* s, u8* sub)
        {
        u8* a = s.cString();
        for (i32 i = (i32)0; a[i] != (u8)0; i = i + (i32)1)
            {
            i32 j = (i32)0;
            while (sub[j] != (u8)0 && a[i + j] == sub[j])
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
    }
i32 main(void)
    {
    String* where = Process.argumentCount() > (u32)1 ? Process.argument((u32)1) : Platform.env(String.withCString((u8*)"PLUGIN"));
    gRefused = Process.argumentCount() > (u32)2 && Process.argument((u32)2).equals(String.withCString((u8*)"refused"));
    Stdio.printf("-- a part kind from a bundle (UXPartPlugin %u.%u)\n", UXPartBundle.versionMajor(), UXPartBundle.versionMinor());
    UXPartBundle.loadAsync(where, &yes, &loaded);
    return 0;
    }
