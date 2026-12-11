// test_parts.xc — documents with live parts (UXParts, run_parts.sh): a message's HTML read into text,
// parts and images (each part's source and picture asked of the provider; upper-case tags, single
// quotes and entities read; a remote image dropped); written back as HTML whose part is an image any
// mail app shows, carrying the part's content id and type; its MIME parts (source, picture, image); its
// text/plain alternative; a part inserted from a registered kind with a fresh content id and the kind's
// size; an edited part's source and its new picture taken from its live view.
#import <Stdio.xc>
#import "UXParts.xc"
#import "UXPng.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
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
Data* bytesOf(u8* s)
    {
    return Data.withBytes(s, (u32)UXHTMLText.len(s));
    }
// the message's MIME parts, as a mail store answers them
class Store : Object<UXHTMLViewDelegate>
    {
    i32 asked;
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        asked = asked + (i32)1;
        UXHTMLResource* r = new UXHTMLResource();
        if (String.withCString(url).equals(String.withCString((u8*)"cid:q4@x")))
            {
            r.bytes = bytesOf((u8*)"A1=North\nB1=120\n");
            r.mimeType = (u8*)"application/vnd.e3.cells";
            return r;
            }
        if (String.withCString(url).equals(String.withCString((u8*)"cid:q4.pic@x")) || String.withCString(url).equals(String.withCString((u8*)"cid:logo@x")))
            {
            r.bytes = UXPngEncode.encode(UXImage.make((i32)2, (i32)2));
            r.mimeType = (u8*)"image/png";
            return r;
            }
        return (UXHTMLResource*)0;
        }
    }
// a part kind for the test: its view keeps the source as text, and draws a picture of a known colour
class NoteView : UXView
    {
    String* words;
    }
class NoteKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.note";
        }
    u8* partName(void)
        {
        return (u8*)"Note";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        NoteView* v = new NoteView();
        v.words = String.withBytes(source.bytes(), source.length());
        return v;
        }
    Data* partSource(UXView* v)
        {
        NoteView* n = (NoteView*)v;
        return Data.withBytes(n.words.cString(), n.words.byteLength());
        }
    UXImage* partPreview(UXView* v, i32 w, i32 h)
        {
        UXImage* im = UXImage.make((i32)4, (i32)3);
        for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
            {
            im.px[i] = (u32)$FF3366CC;
            }
        return im;
        }
    Data* newPartSource(void)
        {
        return bytesOf((u8*)"a new note");
        }
    i32 partHeight(Data* source, i32 width)
        {
        return (i32)90;
        }
    }

void main(void)
    {
    Store* store = new Store();
    u8* html = (u8*)"<p>Here are the <b>figures</b> &amp; notes:</p>\n"
                     "<IMG SRC='cid:q4.pic@x' WIDTH=480 height=\"240\" alt=\"Q4 &amp; more\" data-e3-part='cid:q4@x' data-e3-type=\"application/vnd.e3.cells\">\n"
                     "<p>and our logo <img src=\"cid:logo@x\" alt=\"logo\"> and a tracker <img src=\"https://example.com/t.gif\"></p>\n"
                     "<p>Bye</p>";
    UXDoc* d = UXDoc.fromHTML(html, (UXHTMLViewDelegate*)store);
    Stdio.printf("  (%u blocks)\n", d.count());
    ck(d.count() == (u32)5, "read: text, a part, text, an image, text");
    UXDocBlock* pb = d.count() > (u32)1 ? d.blockAt((u32)1) : (UXDocBlock*)0;
    ck(pb != (UXDocBlock*)0 && pb.kind == (i32)UX_DOC_PART, "the marked image is a part");
    UXDocPart* q4 = pb != (UXDocBlock*)0 ? pb.part : (UXDocPart*)0;
    ck(q4 != (UXDocPart*)0 && q4.cid.equals(String.withCString((u8*)"q4@x")) && q4.type.equals(String.withCString((u8*)"application/vnd.e3.cells")),
       "...its content id and type (upper-case tag, single quotes)");
    ck(q4 != (UXDocPart*)0 && q4.width == (i32)480 && q4.height == (i32)240 && q4.name.equals(String.withCString((u8*)"Q4 & more")),
       "...its box, and its alt text with the entity read");
    ck(q4 != (UXDocPart*)0 && has(String.withBytes(q4.source.bytes(), q4.source.length()).cString(), (u8*)"B1=120") && q4.preview != (Data*)0,
       "...its source and picture asked of the provider");
    UXDocBlock* ib = d.count() > (u32)3 ? d.blockAt((u32)3) : (UXDocBlock*)0;
    ck(ib != (UXDocBlock*)0 && ib.kind == (i32)UX_DOC_IMAGE && ib.part.cid.equals(String.withCString((u8*)"logo@x")) && ib.part.source.length() > (u32)8,
       "a plain cid: image is an image, with its bytes");
    ck(has(d.blockAt((u32)0).text.text().cString(), (u8*)"figures & notes") && !has(d.toHTML().cString(), (u8*)"example.com"),
       "text is read as styled text, and the remote image is dropped");

    String* out = d.toHTML();
    Stdio.printf("  (written: %s)\n", out.cString());
    ck(has(out.cString(), (u8*)"<img src=\"cid:q4.pic@x\" width=\"480\" height=\"240\" alt=\"Q4 &amp; more\" data-e3-part=\"cid:q4@x\" data-e3-type=\"application/vnd.e3.cells\">"),
       "written back: the part is an image any mail app shows, with its content id and type");
    ck(has(out.cString(), (u8*)"<img src=\"cid:logo@x\""), "...and the plain image as itself");
    UXDoc* again = UXDoc.fromHTML(out.cString(), (UXHTMLViewDelegate*)store);
    ck(again.count() == d.count() && again.toHTML().equals(out), "...which reads back to the same document");
    Array<UXDocMimePart>* ms = d.mimeParts();
    ck(ms.count() == (u32)3 && ((UXDocMimePart*)ms.get((u32)0)).cid.equals(String.withCString((u8*)"q4@x"))
       && ((UXDocMimePart*)ms.get((u32)1)).type.equals(String.withCString((u8*)"image/png")),
       "its MIME parts: the part's source, its picture, the image");
    String* plain = d.plainText();
    ck(has(plain.cString(), (u8*)"A1=North") && has(plain.cString(), (u8*)"Bye") && has(plain.cString(), (u8*)"[logo]"),
       "its text/plain: the text, the part's source as words, the image by name");

    UXParts.add((UXPartKind*)new NoteKind());
    ck(UXParts.kindFor((u8*)"application/vnd.e3.note") != (UXPartKind*)0 && UXParts.kindFor((u8*)"application/vnd.e3.cells") == (UXPartKind*)0,
       "a registered kind is found by its type, an unknown type is not");
    UXDocPart* np = d.insertPart((u8*)"application/vnd.e3.note", (u32)2, (i32)300);
    ck(np != (UXDocPart*)0 && d.count() == (u32)6 && d.blockAt((u32)2).part == np && np.height == (i32)90 && has(np.cid.cString(), (u8*)"@e3"),
       "a part inserted: the kind's new source and size, a fresh content id");
    ck(np != (UXDocPart*)0 && has(np.previewCid().cString(), (u8*)".preview@e3"), "...its picture's content id beside it");
    d.makeViews(true);
    ck(np != (UXDocPart*)0 && np.view != (UXView*)0 && q4.view == (UXView*)0, "views made for the parts a kind knows, none for the rest");
    ((NoteView*)np.view).words = String.withCString((u8*)"edited words");
    d.preparePreviews();
    UXImage* pic = np.preview != (Data*)0 ? UXPng.decode(np.preview.bytes(), (i32)np.preview.length()) : (UXImage*)0;
    ck(pic != (UXImage*)0 && pic.w == (i32)4 && pic.px[0] == (u32)$FF3366CC, "before sending: the part's picture from its live view");
    ck(has(d.plainText().cString(), (u8*)"edited words") && has(d.toHTML().cString(), np.cid.cString()), "...and its source as the editor has it");
    Stdio.printf(gFails == (i32)0 ? "PASS: documents with live parts\n" : "FAIL: %d check(s)\n", gFails);
    }
