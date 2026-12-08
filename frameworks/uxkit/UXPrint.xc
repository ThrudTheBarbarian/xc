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
