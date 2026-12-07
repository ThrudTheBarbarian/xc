// UXQRView.xc — a view showing a QR code (UXQRCode): dark modules on white, with the four-module quiet
// zone a reader needs, at a whole number of pixels a module so the edges stay sharp, centred in the
// view.  Set its text (or bytes) and, if wanted, the error-correction level; it redraws.
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXQRCode.xc"

class UXQRView : UXView
    {
    UXQRCode* code;
    i32 level;
    void init(void)
        {
        super.init();
        code = (UXQRCode*)0;
        level = (i32)UX_QR_M;
        }
    // The code for a C string (a link, a safety code), at the level set.
    void setText(u8* s)
        {
        code = UXQRCode.encodeText(s, level);
        self.setNeedsDisplay();
        }
    void setData(u8* data, i32 n)
        {
        code = UXQRCode.encode(data, n, level);
        self.setNeedsDisplay();
        }
    // UX_QR_L, _M (the default), _Q or _H; set it before the text.
    void setLevel(i32 l)
        {
        level = l;
        }
    UXQRCode* qrCode(void)
        {
        return code;
        }
    // Pixels a module at the view's size (0 when there is no code, or it does not fit).
    i32 moduleSize(void)
        {
        if (code == (UXQRCode*)0)
            {
            return (i32)0;
            }
        UXRect b = self.bounds();
        i32 side = (i32)b.w < (i32)b.h ? (i32)b.w : (i32)b.h;
        return side / (code.size + (i32)8);
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)255, (i32)255, (i32)255);
        i32 m = self.moduleSize();
        if (m <= (i32)0)
            {
            return;
            }
        i32 n = code.size;
        i32 ox = ((i32)b.w - n * m) / (i32)2;
        i32 oy = ((i32)b.h - n * m) / (i32)2;
        for (i32 y = (i32)0; y < n; y = y + (i32)1)
            {
            i32 x = (i32)0;
            while (x < n)
                {
                if (!code.dark(x, y))
                    {
                    x = x + (i32)1;
                    continue;
                    }
                i32 x1 = x;
                while (x1 < n && code.dark(x1, y))
                    {
                    x1 = x1 + (i32)1;
                    }
                // a run of dark modules as one rectangle
                g.fillRectRGB(UXGeom.make((i16)(ox + x * m), (i16)(oy + y * m), (i16)((x1 - x) * m), (i16)m), (i32)0, (i32)0, (i32)0);
                x = x1;
                }
            }
        }
    }
