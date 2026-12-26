// UXPrint.xc — printing: an HTML page, or a drawn view, to the platform's print dialog (or straight to
// a PDF file).
//
//     UXPrint.html(page, (u8*)"Re: The quarterly report", reader, &self.printed);  // ⌘P on a message
//     UXPrint.view(safetySheet, (u8*)"Safety codes", &self.printed);              // a drawn view
//     void printed(i32 result) { ... }   // 1 printed, 0 cancelled, -1 failed
//
// An HTML page is printed under the same rules as UXHTMLView: its policy first (nothing may load from
// anywhere but the message: cid: and data:), page script off, and the cid: parts asked of the same
// provider an HTML view uses (UXHTMLViewDelegate.htmlViewResource).  Printing never fetches anything
// remote.  The dialog is the platform's own (on macOS with Save as PDF).  A drawn view is printed as the
// picture its window shows of it, scaled to the page.
#import "UXHTMLView.xc"
#import "UXView.xc"
#import "UXImage.xc"
#import "Base64.xc"

class UXPrintJob : Object
    {
    i32 id;
    UXHTMLView* page; // unattached: builds the document and answers cid: parts from the provider
    callback done void(i32 result);
    }

Array* gUXPrintJobs = (Array*)0;
i32 gUXPrintNext = (i32)1;

class UXPrint
    {
    // Print html (UTF-8) titled `title`, its cid: parts from `res` (0 for none), through the platform's
    // print dialog; `done` hears the outcome (it may be 0).  false where this backend cannot print.
    static bool html(u8* html, u8* title, UXHTMLViewDelegate* res, callback done void(i32 result))
        {
        return UXPrint.htmlTo(html, title, res, done, (u8*)0);
        }
    // The same page saved as a PDF at `path`, with no dialog; true when it was written.
    static bool htmlToPDF(u8* html, u8* path, UXHTMLViewDelegate* res)
        {
        return path != (u8*)0 && UXPrint.htmlTo(html, (u8*)"", res, (callback void(i32 result))0, path);
        }
    // Print a view as its window draws it (it must be in an open window).
    static bool view(UXView* v, u8* title, callback done void(i32 result))
        {
        return UXPrint.viewTo(v, title, done, (u8*)0);
        }
    static bool viewToPDF(UXView* v, u8* path)
        {
        return path != (u8*)0 && UXPrint.viewTo(v, (u8*)"", (callback void(i32 result))0, path);
        }

    static UXPrintJob* start(callback done void(i32 result))
        {
        if (gUXPrintJobs == (Array*)0)
            {
            gUXPrintJobs = new Array();
            }
        UXPrintJob* j = new UXPrintJob();
        j.id = gUXPrintNext;
        gUXPrintNext = gUXPrintNext + (i32)1;
        j.done = done;
        gUXPrintJobs.add(j);
        return j;
        }
    static bool htmlTo(u8* html, u8* title, UXHTMLViewDelegate* res, callback done void(i32 result), u8* path)
        {
        callback f bool(i32 job, u8* doc, i32 n, u8* title, u8* pdfPath) = &gDriver.printHTML;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        UXPrintJob* j = UXPrint.start(done);
        j.page = new UXHTMLView();
        j.page.delegate = res;
        j.page.setHTML(html);
        bool ok = f(j.id, j.page.documentBytes(), j.page.documentLength(), title != (u8*)0 ? title : (u8*)"", path);
        if (!ok)
            {
            UXPrint.forget(j);
            }
        return ok;
        }
    static bool viewTo(UXView* v, u8* title, callback done void(i32 result), u8* path)
        {
        callback f bool(i32 job, u8* rgba, i32 w, i32 h, u8* title, u8* pdfPath) = &gDriver.printImage;
        if (!f || v == (UXView*)0) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        if (v.owner == (UXViewTree*)0 || v.owner.winHandle == (i32)0)
            {
            return false;
            }
        UXRect r = v.absoluteFrame();
        i32 w = (i32)r.w;
        i32 h = (i32)r.h;
        if (w <= (i32)0 || h <= (i32)0)
            {
            return false;
            }
        UXImage* im = UXImage.make(w, h);
        if (im == (UXImage*)0)
            {
            return false;
            }
        v.owner.flush(); // the pending display pass first: the picture shows what the screen will
        if (gDriver.windowSnapshot(v.owner.winHandle, (i32)r.x, (i32)r.y, w, h, im.px) == (i32)0)
            {
            return false;
            }
        // 0xAARRGGBB words to R, G, B, A bytes
        u8* rgba = (u8*)malloc((u32)(w * h * (i32)4));
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            u32 p = im.px[i];
            rgba[i * (i32)4] = (u8)((p >> (u32)16) & (u32)255);
            rgba[i * (i32)4 + (i32)1] = (u8)((p >> (u32)8) & (u32)255);
            rgba[i * (i32)4 + (i32)2] = (u8)(p & (u32)255);
            rgba[i * (i32)4 + (i32)3] = (u8)((p >> (u32)24) & (u32)255);
            }
        UXPrintJob* j = UXPrint.start(done);
        bool ok = f(j.id, rgba, w, h, title != (u8*)0 ? title : (u8*)"", path);
        free((pointer)rgba);
        if (!ok)
            {
            UXPrint.forget(j);
            }
        return ok;
        }
    static UXPrintJob* jobOf(i32 id)
        {
        if (gUXPrintJobs == (Array*)0)
            {
            return (UXPrintJob*)0;
            }
        for (u32 i = (u32)0; i < gUXPrintJobs.count(); i = i + (u32)1)
            {
            UXPrintJob* j = (UXPrintJob*)gUXPrintJobs.get(i);
            if (j.id == id)
                {
                return j;
                }
            }
        return (UXPrintJob*)0;
        }
    static void forget(UXPrintJob* j)
        {
        for (u32 i = (u32)0; gUXPrintJobs != (Array*)0 && i < gUXPrintJobs.count(); i = i + (u32)1)
            {
            if ((UXPrintJob*)gUXPrintJobs.get(i) == j)
                {
                gUXPrintJobs.removeAt(i);
                return;
                }
            }
        }
    // For a backend that cannot answer cid: requests while the page prints (WebKitGTK lays the page out
    // inside its print operation): the job's page with every cid: part the provider has inlined as a
    // data: URL, which the page's policy allows.  A part it does not have stays a cid: (and loads nothing).
    static Data* inlinedPage(i32 job)
        {
        UXPrintJob* j = UXPrint.jobOf(job);
        if (j == (UXPrintJob*)0 || j.page == (UXHTMLView*)0)
            {
            return (Data*)0;
            }
        u8* doc = j.page.documentBytes();
        i32 n = j.page.documentLength();
        Array* parts = j.page.nativeParts(doc);
        Data* out = Data.withCapacity((u32)n + (u32)1);
        out.appendBytes(doc, (u32)n);
        for (u32 k = (u32)0; k < parts.count(); k = k + (u32)1)
            {
            UXHTMLResource* r = (UXHTMLResource* ?)parts.get(k);
            if (r == (UXHTMLResource*)0 || r.url == (String*)0 || r.bytes == (Data*)0)
                {
                continue;
                }
            String* data = String.withCString((u8*)"data:").appending(String.withCString(r.mimeOrDefault()))
                               .appending(String.withCString((u8*)";base64,")).appending(Base64.encodeData(r.bytes));
            out = UXPrint.replaced(out, r.url.cString(), data.cString());
            }
        out.appendByte((u8)0);
        return out;
        }
    // d with every occurrence of `from` replaced by `to` (a new Data)
    static Data* replaced(Data* d, u8* from, u8* to)
        {
        i32 fl = UXHTMLView.lenOf(from);
        i32 tl = UXHTMLView.lenOf(to);
        u8* b = d.bytes();
        i32 n = (i32)d.length();
        Data* out = Data.withCapacity((u32)n);
        i32 i = (i32)0;
        while (i < n)
            {
            i32 m = (i32)0;
            while (m < fl && i + m < n && b[i + m] == from[m])
                {
                m = m + (i32)1;
                }
            if (fl > (i32)0 && m == fl)
                {
                out.appendBytes(to, (u32)tl);
                i = i + fl;
                }
            else
                {
                out.appendByte(b[i]);
                i = i + (i32)1;
                }
            }
        return out;
        }
    // For a backend: a cid: part the job's page names (its provider's), and the job's end.
    static UXHTMLResource* resource(i32 job, u8* url)
        {
        UXPrintJob* j = UXPrint.jobOf(job);
        return j != (UXPrintJob*)0 && j.page != (UXHTMLView*)0 ? j.page.nativeResource(url) : (UXHTMLResource*)0;
        }
    static void finished(i32 job, i32 result)
        {
        UXPrintJob* j = UXPrint.jobOf(job);
        if (j == (UXPrintJob*)0)
            {
            return;
            }
        UXPrint.forget(j);
        if (j.done)
            {
            j.done(result);
            }
        }
    }
