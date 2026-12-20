// test_spellcheck.xc — the local word list behind web spelling: parsing, case folding, misspelled
// byte ranges, suggestions, ignored/learned words.
#import <Stdio.xc>
#import "UXSpellCheck.xc"

i32 gFails;
void check(u8* what, i32 got, i32 want)
    {
    if (got == want)
        {
        Stdio.printf("  ok   %s = %d\n", what, (i16)got);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d (want %d)\n", what, (i16)got, (i16)want);
        gFails = gFails + (i32)1;
        }
    }
void checkTrue(u8* what, bool ok)
    {
    check(what, ok ? (i32)1 : (i32)0, (i32)1);
    }

void main(void)
    {
    gFails = (i32)0;
    UXWordList* w = new UXWordList();
    w.loadText((u8*)"# a small list\nthe\nquick brown fox\r\njumps over the lazy dog\ncan't well-known\n", (i32)77);
    check("words parsed", w.wordCount(), (i32)10);
    checkTrue("has the", w.hasWord((u8*)"the"));
    checkTrue("case forms", w.hasWord((u8*)"QuIcK"));
    checkTrue("apostrophe word", w.hasWord((u8*)"can't"));
    checkTrue("hyphen word", w.hasWord((u8*)"well-known"));
    checkTrue("not a word", !w.hasWord((u8*)"teh"));
    String* text = String.withCString((u8*)"Teh quikc brown fox, can't jumps! 42 zzz");
    Array<Range>* rs = w.misspelled(text);
    check("three misspellings", (i32)rs.count(), (i32)3);
    Range* r0 = (Range*)rs.get((u32)0);
    check("first starts at 0", r0.loc, (i32)0);
    check("first is 3 bytes", r0.len, (i32)3);
    Range* r1 = (Range*)rs.get((u32)1);
    check("second starts at 4", r1.loc, (i32)4);
    check("second is quikc", r1.len, (i32)5);
    Range* r2 = (Range*)rs.get((u32)2);
    check("third is zzz at 37", r2.loc, (i32)37);
    check("digits are not a word", r2.len, (i32)3);
    Array<String>* sug = w.suggestions((u8*)"teh", (i32)5);
    checkTrue("suggests the", sug.count() > (u32)0 && ((String*)sug.get((u32)0)).equals(String.withCString((u8*)"the")));
    Array<String>* sug2 = w.suggestions((u8*)"quikc", (i32)5);
    checkTrue("suggests quick", sug2.count() > (u32)0 && ((String*)sug2.get((u32)0)).equals(String.withCString((u8*)"quick")));
    // ignored and learned words are not marked
    w.addExtra((u8*)"Teh");
    Array<Range>* rs2 = w.misspelled(text);
    check("ignoring Teh leaves two", (i32)rs2.count(), (i32)2);
    w.addExtra((u8*)"zzz");
    check("learned zzz leaves one", (i32)w.misspelled(text).count(), (i32)1);
    // non-ASCII tokens are left alone
    String* u = String.withCString((u8*)"naïve café");
    check("non-ASCII left alone", (i32)w.misspelled(u).count(), (i32)0);
    // empty text
    Array<Range>* rem = w.misspelled(String.withCString((u8*)""));
    check("empty text", (i32)rem.count(), (i32)0);
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXWordList — parsing, misspellings, suggestions, ignored words.\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
