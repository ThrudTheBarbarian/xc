//xtc-na: xt6502 — JSON is not available on xt6502
// foundation_json_source.xc — JSONSource: JSON people edit.  Comments (// and
// /* */) and trailing commas are read; each item's line is kept (a member's is
// its key's); the comments come back on writing, a Map's by key (so they
// follow a member that moved), an Array's by position; errors give the line;
// and plain JSON.parse still refuses comments.
#import "Foundation.xc"
#import "JSON.xc"
#import "Stdio.xc"

i32 gFails;
void check(u8* what, bool ok)
    {
    if (ok)
        Stdio.printf("  ok   %s\n", what);
    else
        {
        Stdio.printf("  FAIL %s\n", what);
        gFails = gFails + (i32)1;
        }
    }
String* S(u8* c)
    {
    return String.withCString(c);
    }
bool same(String* s, u8* want)
    {
    return s != 0 && s.equals(String.withCString(want));
    }

void main(void)
    {
    String* text = S("// a form\n{\n  \"form\": \"Pairing\",\n  /* the views,\n     top to bottom */\n  \"views\": [\n    { \"id\": \"title\", \"top\": 20 },\n    // the camera\n    { \"id\": \"scanner\", \"minHeight\": 240, },\n  ],\n  \"owner\": \"PairingController\", // trailing\n}\n");
    JSONSource* src = (JSONSource*)0;
    try
        {
        src = JSONSource.parse(text);
        }
    catch (JSONError e)
        {
        Stdio.printf("  (%s)\n", e.message().cString());
        }
    check("comments and trailing commas are read", src != 0);
    if (src == 0)
        {
        Stdio.printf("FAIL: %d\n", gFails);
        return;
        }
    Map* form = (Map*)src.value();
    Array* views = (Array*)form.get(S("views"));
    check("the value is the JSON's", same((String*)form.get(S("form")), "Pairing") && views.count() == (u32)2);
    check("a container's line", src.line((Object*)form) == (u32)2 && src.line((Object*)views) == (u32)6);
    check("a member's line is its key's", src.lineOfKey(form, S("views")) == (u32)6 && src.lineOfKey(form, S("owner")) == (u32)11);
    check("an element's line", src.lineOf((Object*)views, (u32)1) == (u32)9);
    check("the comment before a member", same(src.commentBeforeKey(form, S("views")), "/* the views,\n   top to bottom */"));
    check("the comment before an element", same(src.commentBefore((Object*)views, (u32)1), "// the camera"));
    check("no comment reads as empty", same(src.commentBeforeKey(form, S("form")), ""));
    check("a comment before a close", same(src.commentAtEnd((Object*)form), "// trailing"));
    check("the comment before the document", same(src.commentAtStart(), "// a form"));
    check("a line for something it did not read is 0", src.line((Object*)new Map()) == (u32)0);

    // change it and write it back: the comments follow
    Map* first = (Map*)views.get((u32)0);
    first.set(S("text"), (Object*)S("Pair a device"));
    form.remove(S("form"));
    form.set(S("form"), (Object*)S("Pairing2"));
    String* back = (String*)0;
    try
        {
        back = src.stringify((Object*)form);
        }
    catch (JSONError e)
        {
        }
    Stdio.printf("%s", back.cString());
    JSONSource* again = (JSONSource*)0;
    try
        {
        again = JSONSource.parse(back);
        }
    catch (JSONError e)
        {
        }
    check("what it writes reads back", again != 0);
    check("...with the comments where they were",
          again != 0 && same(again.commentBeforeKey((Map*)again.value(), S("views")), "/* the views,\n   top to bottom */") &&
          same(again.commentBefore((Object*)((Map*)again.value()).get(S("views")), (u32)1), "// the camera"));
    String* twice = (String*)0;
    try
        {
        twice = again.stringify(again.value());
        }
    catch (JSONError e)
        {
        }
    check("writing what was written changes nothing", twice != 0 && twice.equals(back));

    // errors give the line
    String* why = (String*)0;
    try
        {
        JSONSource.parse(S("{\n  \"a\": 1,\n  \"b\": ,\n}"));
        }
    catch (JSONError e)
        {
        why = e.message();
        }
    check("an error gives its line", why != 0 && why.hasPrefix(S("bad JSON at line 3:")));
    why = (String*)0;
    try
        {
        JSONSource.parse(S("{ \"a\": 1, /* never closed"));
        }
    catch (JSONError e)
        {
        why = e.message();
        }
    check("an unclosed comment is an error", why != 0);
    why = (String*)0;
    try
        {
        JSONSource.parse(S("{ \"a\": 1,\n\"a\": 2 }"));
        }
    catch (JSONError e)
        {
        why = e.message();
        }
    check("a key twice is an error", why != 0 && why.hasPrefix(S("bad JSON at line 2:")));

    // the plain reader is unchanged: no comments, no trailing commas, errors by byte
    why = (String*)0;
    try
        {
        JSON.parse(S("[1, 2, // c\n 3]"));
        }
    catch (JSONError e)
        {
        why = e.message();
        }
    check("JSON.parse still refuses a comment", why != 0 && why.hasPrefix(S("bad JSON at byte ")));
    why = (String*)0;
    try
        {
        JSON.parse(S("[1, 2,]"));
        }
    catch (JSONError e)
        {
        why = e.message();
        }
    check("...and a trailing comma", why != 0);
    if (gFails == (i32)0)
        Stdio.printf("PASS: JSONSource\n");
    else
        Stdio.printf("FAIL: %d\n", gFails);
    }
