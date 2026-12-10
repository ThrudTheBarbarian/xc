// UXPDF.xc — a picture saved as a one-page PDF, written by the toolkit itself.
//
//     UXPDF.writeImage(rgba, w, h, (u8*)"Safety codes", (u8*)"C:\\out\\codes.pdf");
//
// For a backend whose platform saves a PDF only through a printer that may not be there (Windows'
// "Microsoft Print to PDF" is an optional feature, and Wine has none): UXPrint.viewToPDF then gives
// the same file everywhere.  The page is A4 portrait; the picture keeps its aspect, scaled to fit inside
// half-inch margins, and is placed at the top left of that area as a printed page has it.  Pixels are
// composited onto white (a page has no alpha) and stored as 8-bit RGB, deflated (FlateDecode).
#import "Deflate.xc"
#import "Files.xc"

#define UX_PDF_PAGE_W 595 // A4 in points
#define UX_PDF_PAGE_H 842
#define UX_PDF_MARGIN 36

class UXPDF
    {
    // Write the w x h RGBA picture (R, G, B, A bytes, top row first) titled `title` (UTF-8, may be 0) as
    // a PDF at `path`.  true when the file was written.
    static bool writeImage(u8* rgba, i32 w, i32 h, u8* title, u8* path)
        {
        if (rgba == (u8*)0 || w <= (i32)0 || h <= (i32)0 || path == (u8*)0)
            {
            return false;
            }
        // the pixels as RGB on white, then zlib-wrapped deflate (RFC 1950)
        u32 n = (u32)w * (u32)h;
        u8* rgb = new u8[n * (u32)3];
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u32 a = (u32)rgba[i * (u32)4 + (u32)3];
            for (u32 c = (u32)0; c < (u32)3; c = c + (u32)1)
                {
                u32 v = (u32)rgba[i * (u32)4 + c];
                rgb[i * (u32)3 + c] = (u8)((v * a + (u32)255 * ((u32)255 - a) + (u32)127) / (u32)255);
                }
            }
        Data* z = Data.withCapacity(n + (u32)64);
        z.appendByte((u8)$78);
        z.appendByte((u8)$9C);
        CoderDeflate.deflate(rgb, n * (u32)3, (u8)6, z);
        u32 s1 = (u32)1;
        u32 s2 = (u32)0;
        for (u32 i = (u32)0; i < n * (u32)3; i = i + (u32)1)
            {
            s1 = (s1 + (u32)rgb[i]) % (u32)65521;
            s2 = (s2 + s1) % (u32)65521;
            }
        _coder_free((pointer)rgb); // a raw buffer: releasing it frees it
        u32 adler = (s2 << (u32)16) | s1;
        z.appendByte((u8)(adler >> (u32)24));
        z.appendByte((u8)((adler >> (u32)16) & (u32)255));
        z.appendByte((u8)((adler >> (u32)8) & (u32)255));
        z.appendByte((u8)(adler & (u32)255));

        // where it goes: fit inside the margins, keeping the aspect, at the area's top left
        i32 aw = (i32)UX_PDF_PAGE_W - (i32)2 * (i32)UX_PDF_MARGIN;
        i32 ah = (i32)UX_PDF_PAGE_H - (i32)2 * (i32)UX_PDF_MARGIN;
        i32 dw = aw;
        i32 dh = (i32)((i64)h * (i64)aw / (i64)w);
        if (dh > ah)
            {
            dh = ah;
            dw = (i32)((i64)w * (i64)ah / (i64)h);
            }
        if (dw < (i32)1)
            {
            dw = (i32)1;
            }
        if (dh < (i32)1)
            {
            dh = (i32)1;
            }
        i32 dx = (i32)UX_PDF_MARGIN;
        i32 dy = (i32)UX_PDF_PAGE_H - (i32)UX_PDF_MARGIN - dh; // PDF's origin is the bottom left

        Data* out = Data.withCapacity(z.length() + (u32)1024);
        u32 off[7];
        UXPDF.text(out, (u8*)"%PDF-1.4\n%");
        out.appendByte((u8)$E2); // four bytes over 127: the file is binary
        out.appendByte((u8)$E3);
        out.appendByte((u8)$CF);
        out.appendByte((u8)$D3);
        UXPDF.text(out, (u8*)"\n");
        off[1] = out.length();
        UXPDF.text(out, (u8*)"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");
        off[2] = out.length();
        UXPDF.text(out, (u8*)"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n");
        off[3] = out.length();
        UXPDF.text(out, (u8*)"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ");
        UXPDF.num(out, (i32)UX_PDF_PAGE_W);
        UXPDF.text(out, (u8*)" ");
        UXPDF.num(out, (i32)UX_PDF_PAGE_H);
        UXPDF.text(out, (u8*)"] /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>\nendobj\n");
        // the content: scale the unit square to the picture's place and draw it
        Data* c = Data.withCapacity((u32)64);
        UXPDF.text(c, (u8*)"q ");
        UXPDF.num(c, dw);
        UXPDF.text(c, (u8*)" 0 0 ");
        UXPDF.num(c, dh);
        UXPDF.text(c, (u8*)" ");
        UXPDF.num(c, dx);
        UXPDF.text(c, (u8*)" ");
        UXPDF.num(c, dy);
        UXPDF.text(c, (u8*)" cm /Im0 Do Q\n");
        off[4] = out.length();
        UXPDF.text(out, (u8*)"4 0 obj\n<< /Length ");
        UXPDF.num(out, (i32)c.length());
        UXPDF.text(out, (u8*)" >>\nstream\n");
        out.appendBytes(c.bytes(), c.length());
        UXPDF.text(out, (u8*)"endstream\nendobj\n");
        off[5] = out.length();
        UXPDF.text(out, (u8*)"5 0 obj\n<< /Type /XObject /Subtype /Image /Width ");
        UXPDF.num(out, w);
        UXPDF.text(out, (u8*)" /Height ");
        UXPDF.num(out, h);
        UXPDF.text(out, (u8*)" /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Length ");
        UXPDF.num(out, (i32)z.length());
        UXPDF.text(out, (u8*)" >>\nstream\n");
        out.appendBytes(z.bytes(), z.length());
        UXPDF.text(out, (u8*)"\nendstream\nendobj\n");
        // the title, as a UTF-16BE text string in hex (any script, no escaping)
        off[6] = out.length();
        UXPDF.text(out, (u8*)"6 0 obj\n<< /Producer (UXKit) /Title <FEFF");
        UXPDF.utf16Hex(out, title != (u8*)0 ? title : (u8*)"");
        UXPDF.text(out, (u8*)"> >>\nendobj\n");
        u32 xref = out.length();
        UXPDF.text(out, (u8*)"xref\n0 7\n0000000000 65535 f \n");
        for (i32 k = (i32)1; k <= (i32)6; k = k + (i32)1)
            {
            UXPDF.pad10(out, off[k]);
            UXPDF.text(out, (u8*)" 00000 n \n");
            }
        UXPDF.text(out, (u8*)"trailer\n<< /Size 7 /Root 1 0 R /Info 6 0 R >>\nstartxref\n");
        UXPDF.num(out, (i32)xref);
        UXPDF.text(out, (u8*)"\n%%EOF\n");
        return Files.writeData(String.withCString(path), out);
        }

    static void text(Data* d, u8* s)
        {
        u32 n = (u32)0;
        while (s[n] != (u8)0)
            {
            n = n + (u32)1;
            }
        d.appendBytes(s, n);
        }
    static void num(Data* d, i32 v)
        {
        if (v < (i32)0)
            {
            d.appendByte((u8)45);
            v = (i32)0 - v;
            }
        u8 buf[12];
        i32 k = (i32)0;
        buf[0] = (u8)48;
        if (v == (i32)0)
            {
            k = (i32)1;
            }
        while (v > (i32)0)
            {
            buf[k] = (u8)((i32)48 + v % (i32)10);
            v = v / (i32)10;
            k = k + (i32)1;
            }
        while (k > (i32)0)
            {
            k = k - (i32)1;
            d.appendByte(buf[k]);
            }
        }
    // a byte offset as the cross-reference table writes it: ten digits, zero-padded
    static void pad10(Data* d, u32 v)
        {
        u8 buf[10];
        for (i32 k = (i32)9; k >= (i32)0; k = k - (i32)1)
            {
            buf[k] = (u8)((u32)48 + v % (u32)10);
            v = v / (u32)10;
            }
        d.appendBytes(&buf[0], (u32)10);
        }
    static void hex16(Data* d, u32 u)
        {
        u8* digits = (u8*)"0123456789ABCDEF";
        for (i32 s = (i32)12; s >= (i32)0; s = s - (i32)4)
            {
            d.appendByte(digits[(u >> (u32)s) & (u32)15]);
            }
        }
    // UTF-8 to UTF-16BE code units in hex (a malformed byte stands for itself)
    static void utf16Hex(Data* d, u8* s)
        {
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            u32 b = (u32)s[i];
            u32 cp = b;
            i32 more = (i32)0;
            if (b >= (u32)$F0)
                {
                cp = b & (u32)7;
                more = (i32)3;
                }
            else if (b >= (u32)$E0)
                {
                cp = b & (u32)15;
                more = (i32)2;
                }
            else if (b >= (u32)$C0)
                {
                cp = b & (u32)31;
                more = (i32)1;
                }
            i = i + (i32)1;
            while (more > (i32)0 && s[i] != (u8)0 && ((u32)s[i] & (u32)$C0) == (u32)$80)
                {
                cp = (cp << (u32)6) | ((u32)s[i] & (u32)63);
                i = i + (i32)1;
                more = more - (i32)1;
                }
            if (cp >= (u32)$10000)
                {
                cp = cp - (u32)$10000;
                UXPDF.hex16(d, (u32)$D800 + (cp >> (u32)10));
                UXPDF.hex16(d, (u32)$DC00 + (cp & (u32)$3FF));
                }
            else
                {
                UXPDF.hex16(d, cp);
                }
            }
        }
    }
