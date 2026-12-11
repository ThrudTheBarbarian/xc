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
#import "UXString.xc"

// The style the printed page starts with: a sans-serif face like the reader's, not the print engine's
// default serif.  Named fonts, not the system font: WebKit sets -apple-system and system-ui in Times
// when it prints to a PDF (the system font is not embedded), so the page names faces that print as
// themselves.
u8* gUXDocPrintStyle;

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
    // The CSS the printed page starts with.  By default 14px Helvetica Neue (Segoe UI, Roboto or Noto
    // Sans where it is missing); an app that shows its messages in another font sets that here, by
    // name: the system font (-apple-system, system-ui) prints in Times.
    static u8* style(void)
        {
        if (gUXDocPrintStyle == (u8*)0)
            {
            return (u8*)"html{font:14px 'Helvetica Neue',Helvetica,'Segoe UI',Roboto,'Noto Sans',Arial,sans-serif}";
            }
        return gUXDocPrintStyle;
        }
    // Copied; nil puts the default back.
    static void setStyle(u8* css)
        {
        u8* old = gUXDocPrintStyle;
        gUXDocPrintStyle = css != (u8*)0 ? UXStr.dup(css) : (u8*)0;
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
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
        String* html = String.withCString((u8*)"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>");
        html.append(String.withCString(UXDocPrint.style()));
        html.append(String.withCString((u8*)"</style></head><body>"));
        html.append(d.toHTML());
        html.append(String.withCString((u8*)"</body></html>"));
        if (path != (u8*)0)
            {
            return UXPrint.htmlTo(html.cString(), title, (UXHTMLViewDelegate*)gUXDocPrintRes, done, path);
            }
        return UXPrint.html(html.cString(), title, (UXHTMLViewDelegate*)gUXDocPrintRes, done);
        }
    }
