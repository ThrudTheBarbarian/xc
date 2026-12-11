// UXDocPrint.xc — printing a document of rich text with live parts (UXDoc): its text as text, each part
// as its picture, the way any other mail app shows it, through UXPrint's HTML printing (the platform's
// print dialog, or straight to a PDF).
//
//     UXDocPrint.print(dv.doc(), (u8*)"Re: Q4 figures", &self.printed);   // Print… on a message
//     UXDocPrint.toPDF(dv.doc(), (u8*)"/tmp/message.pdf");
//
// Before printing, each part with a live view has its picture made from it (preparePreviews), so the
// page shows the part as it is now.  The pictures and images come from the document's own MIME parts;
// nothing is fetched.
#import "UXParts.xc"
#import "UXPrint.xc"

// The document's MIME parts, answered to the print job's cid: requests.
class UXDocResources : Object<UXHTMLViewDelegate>
    {
    Array<UXDocMimePart>* parts;
    UXHTMLResource* htmlViewResource(UXHTMLView* v, u8* url)
        {
        if (url == (u8*)0 || !UXDoc.isCid(url) || parts == (Array<UXDocMimePart>*)0)
            {
            return (UXHTMLResource*)0;
            }
        String* want = String.withCString(url + (i32)4);
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            {
            UXDocMimePart* p = (UXDocMimePart*)parts.get(i);
            if (p.cid.equals(want))
                {
                UXHTMLResource* r = new UXHTMLResource();
                r.bytes = p.bytes;
                r.mimeType = p.type.cString();
                return r;
                }
            }
        return (UXHTMLResource*)0;
        }
    }

UXDocResources* gUXDocPrintRes = (UXDocResources*)0; // held while a job may still ask for parts

class UXDocPrint
    {
    // Print the document titled `title` through the platform's print dialog; `done` hears the outcome
    // (1 printed, 0 cancelled, -1 failed; it may be 0).  false where the backend cannot print HTML.
    static bool print(UXDoc* d, u8* title, callback done void(i32 result))
        {
        return UXDocPrint.printTo(d, title, done, (u8*)0);
        }
    // The document saved as a PDF at `path`, with no dialog.
    static bool toPDF(UXDoc* d, u8* path)
        {
        return path != (u8*)0 && UXDocPrint.printTo(d, (u8*)"", (callback void(i32 result))0, path);
        }
    static bool printTo(UXDoc* d, u8* title, callback done void(i32 result), u8* path)
        {
        if (d == (UXDoc*)0)
            {
            return false;
            }
        d.preparePreviews();
        gUXDocPrintRes = new UXDocResources();
        gUXDocPrintRes.parts = d.mimeParts();
        String* html = d.toHTML();
        if (path != (u8*)0)
            {
            return UXPrint.htmlTo(html.cString(), title, (UXHTMLViewDelegate*)gUXDocPrintRes, done, path);
            }
        return UXPrint.html(html.cString(), title, (UXHTMLViewDelegate*)gUXDocPrintRes, done);
        }
    }
