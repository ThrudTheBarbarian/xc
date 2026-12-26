// UXQRDecoder.xc — the payload of a QR code in a picture (a camera frame, a screenshot): what a device-
// pairing screen reads off another phone.  Pure xc, so it runs where the platform has no detector of its
// own (Android, Windows, Linux, a browser without BarcodeDetector).
//
// The steps: a local threshold makes the picture black and white; the three finder patterns are found
// by their 1:1:3:1:1 runs, checked across and down; their places give the code's size and, with the
// alignment pattern where there is one, a perspective transform; the module grid is sampled through it;
// the format (and, from version 7, the version) information is read, corrected by its nearest valid
// value; the mask is taken off, the codewords read in their zigzag and split into their blocks, each
// corrected by Reed-Solomon (up to half its error-correction codewords); and the data segments
// (numeric, alphanumeric, byte; ECI skipped) give the payload's bytes.
#import "UXQRCode.xc"
#import "UXLibc.xc"
#import "Data.xc"
#import "UXImage.xc" // sizeOK: the picture sizes UXKit accepts

class UXQRFinder : Object
    {
    f64 x;
    f64 y;
    f64 module; // its estimated module size
    i32 count;  // how many scans found it
    }

class UXQRDecoder : Object
    {
    u8* bits;   // the thresholded picture: 1 dark
    i32 w;
    i32 h;

    // The payload of the first QR code found in a grey picture (w x h, one byte a pixel, 0 black), or 0.
    static Data* decodeGray(u8* gray, i32 w, i32 h)
        {
        if (gray == (u8*)0 || !UXImage.sizeOK(w, h))
            {
            return (Data*)0;
            }
        UXQRDecoder* d = new UXQRDecoder();
        d.w = w;
        d.h = h;
        d.bits = (u8*)malloc((u32)(w * h));
        if (d.bits == (u8*)0)
            {
            return (Data*)0;
            }
        d.threshold(gray);
        Data* r = d.find();
        if (r == (Data*)0)
            {
            // a light code on a dark ground: the same, inverted
            for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
                {
                d.bits[i] = d.bits[i] ^ (u8)1;
                }
            r = d.find();
            }
        free((pointer)d.bits);
        return r;
        }
    // The same from RGBA pixels (4 bytes a pixel, as a canvas or a camera gives them).
    static Data* decodeRGBA(u8* rgba, i32 w, i32 h)
        {
        if (rgba == (u8*)0 || !UXImage.sizeOK(w, h))
            {
            return (Data*)0;
            }
        u8* g = (u8*)malloc((u32)(w * h));
        if (g == (u8*)0)
            {
            return (Data*)0;
            }
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            i32 r = (i32)rgba[i * (i32)4];
            i32 gg = (i32)rgba[i * (i32)4 + (i32)1];
            i32 b = (i32)rgba[i * (i32)4 + (i32)2];
            g[i] = (u8)((r * (i32)77 + gg * (i32)150 + b * (i32)29) >> (i32)8);
            }
        Data* d = UXQRDecoder.decodeGray(g, w, h);
        free((pointer)g);
        return d;
        }

    // ---- black and white -------------------------------------------------------------------------
    // Each pixel against the mean of the square around it (an eighth of the picture's short side, at
    // least 15 px), a little below it so a flat light area stays light.
    void threshold(u8* gray)
        {
        i32 r = (w < h ? w : h) / (i32)16;
        r = r < (i32)7 ? (i32)7 : r;
        u32* sum = (u32*)malloc((u32)((w + (i32)1) * (h + (i32)1) * (i32)4));
        for (i32 x = (i32)0; x <= w; x = x + (i32)1)
            {
            sum[x] = (u32)0;
            }
        for (i32 y = (i32)1; y <= h; y = y + (i32)1)
            {
            u32 row = (u32)0;
            sum[y * (w + (i32)1)] = (u32)0;
            for (i32 x = (i32)1; x <= w; x = x + (i32)1)
                {
                row = row + (u32)gray[(y - (i32)1) * w + x - (i32)1];
                sum[y * (w + (i32)1) + x] = sum[(y - (i32)1) * (w + (i32)1) + x] + row;
                }
            }
        for (i32 y = (i32)0; y < h; y = y + (i32)1)
            {
            i32 y0 = y - r < (i32)0 ? (i32)0 : y - r;
            i32 y1 = y + r + (i32)1 > h ? h : y + r + (i32)1;
            for (i32 x = (i32)0; x < w; x = x + (i32)1)
                {
                i32 x0 = x - r < (i32)0 ? (i32)0 : x - r;
                i32 x1 = x + r + (i32)1 > w ? w : x + r + (i32)1;
                u32 s = sum[y1 * (w + (i32)1) + x1] - sum[y0 * (w + (i32)1) + x1] - sum[y1 * (w + (i32)1) + x0] + sum[y0 * (w + (i32)1) + x0];
                i32 n = (x1 - x0) * (y1 - y0);
                i32 mean = (i32)(s / (u32)n);
                bits[y * w + x] = (i32)gray[y * w + x] < mean - (i32)6 ? (u8)1 : (u8)0;
                }
            }
        free((pointer)sum);
        }
    bool dark(i32 x, i32 y)
        {
        return x >= (i32)0 && y >= (i32)0 && x < w && y < h && bits[y * w + x] != (u8)0;
        }

    // ---- the finder patterns ---------------------------------------------------------------------
    Data* find(void)
        {
        Array<UXQRFinder>* fs = new Array();
        i32 step = h / (i32)200;
        step = step < (i32)1 ? (i32)1 : step;
        i32 runs[5];
        for (i32 y = (i32)0; y < h; y = y + step)
            {
            for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
                {
                runs[k] = (i32)0;
                }
            i32 st = (i32)0; // which run we are in: 0 dark, 1 light, 2 dark, 3 light, 4 dark
            for (i32 x = (i32)0; x <= w; x = x + (i32)1)
                {
                bool dk = x < w && self.dark(x, y);
                if ((st % (i32)2 == (i32)0) == dk)
                    {
                    runs[st] = runs[st] + (i32)1;
                    continue;
                    }
                if (st == (i32)0 && runs[0] == (i32)0)
                    {
                    continue; // still in the light before the first dark run
                    }
                if (st < (i32)4)
                    {
                    st = st + (i32)1;
                    runs[st] = (i32)1;
                    continue;
                    }
                // five runs done
                if (UXQRDecoder.ratioOK(&runs[0]))
                    {
                    i32 total = runs[0] + runs[1] + runs[2] + runs[3] + runs[4];
                    f64 cx = (f64)(x - runs[4] - runs[3]) - (f64)runs[2] / (f64)2;
                    self.confirm(fs, cx, (f64)y, total);
                    }
                // slide by two runs: dark, light, dark becomes the start
                runs[0] = runs[2];
                runs[1] = runs[3];
                runs[2] = runs[4];
                runs[3] = (i32)1;
                runs[4] = (i32)0;
                st = (i32)3;
                }
            }
        return self.decodeFrom(fs);
        }
    static bool ratioOK(i32* r)
        {
        i32 total = r[0] + r[1] + r[2] + r[3] + r[4];
        if (total < (i32)7)
            {
            return false;
            }
        f64 m = (f64)total / (f64)7;
        // half a module either way for the 1-runs, a module and a half for the 3-run: looser lets a
        // checked pattern's 1:1:1:1:1 through (a tiled floor, a shirt behind the code)
        f64 tol = m * (f64)0.5;
        return UXQRDecoder.near((f64)r[0], m, tol) && UXQRDecoder.near((f64)r[1], m, tol) && UXQRDecoder.near((f64)r[2], m * (f64)3, tol * (f64)3) &&
               UXQRDecoder.near((f64)r[3], m, tol) && UXQRDecoder.near((f64)r[4], m, tol);
        }
    static bool near(f64 a, f64 b, f64 tol)
        {
        f64 d = a - b;
        return d < tol && d > (f64)0 - tol;
        }
    // The runs through (cx, cy) along a direction (dx, dy): the five runs' total and the centre's offset;
    // 0 if they are not a finder's.
    f64 crossCheck(f64 cx, f64 cy, i32 dx, i32 dy, f64* centre)
        {
        i32 x = (i32)cx;
        i32 y = (i32)cy;
        if (!self.dark(x, y))
            {
            return (f64)0;
            }
        i32 r[5];
        for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
            {
            r[k] = (i32)0;
            }
        // back from the centre: the middle run's first half, then light, then dark
        i32 i = (i32)0;
        while (self.dark(x - i * dx, y - i * dy))
            {
            r[2] = r[2] + (i32)1;
            i = i + (i32)1;
            }
        while (i < (i32)2000 && !self.dark(x - i * dx, y - i * dy) && x - i * dx >= (i32)0 && y - i * dy >= (i32)0)
            {
            r[1] = r[1] + (i32)1;
            i = i + (i32)1;
            }
        while (self.dark(x - i * dx, y - i * dy))
            {
            r[0] = r[0] + (i32)1;
            i = i + (i32)1;
            }
        i32 back = r[2];
        i = (i32)1;
        while (self.dark(x + i * dx, y + i * dy))
            {
            r[2] = r[2] + (i32)1;
            i = i + (i32)1;
            }
        while (i < (i32)2000 && !self.dark(x + i * dx, y + i * dy) && x + i * dx < w && y + i * dy < h)
            {
            r[3] = r[3] + (i32)1;
            i = i + (i32)1;
            }
        while (self.dark(x + i * dx, y + i * dy))
            {
            r[4] = r[4] + (i32)1;
            i = i + (i32)1;
            }
        if (!UXQRDecoder.ratioOK(&r[0]))
            {
            return (f64)0;
            }
        // the middle run's centre, from where it starts
        centre[0] = (f64)(r[2]) / (f64)2 - (f64)back;
        return (f64)(r[0] + r[1] + r[2] + r[3] + r[4]);
        }
    // The runs from (cx, cy) up-left and down-right: dark, light, dark each way, 1:1:3:1:1 with the
    // diagonal's longer modules.
    bool diagonalOK(f64 cx, f64 cy)
        {
        i32 x = (i32)cx;
        i32 y = (i32)cy;
        i32 r[5];
        for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
            {
            r[k] = (i32)0;
            }
        i32 i = (i32)0;
        while (self.dark(x - i, y - i) && i < (i32)1000)
            {
            r[2] = r[2] + (i32)1;
            i = i + (i32)1;
            }
        while (!self.dark(x - i, y - i) && x - i >= (i32)0 && y - i >= (i32)0 && r[1] < (i32)1000)
            {
            r[1] = r[1] + (i32)1;
            i = i + (i32)1;
            }
        while (self.dark(x - i, y - i) && r[0] < (i32)1000)
            {
            r[0] = r[0] + (i32)1;
            i = i + (i32)1;
            }
        i = (i32)1;
        while (self.dark(x + i, y + i) && i < (i32)1000)
            {
            r[2] = r[2] + (i32)1;
            i = i + (i32)1;
            }
        while (!self.dark(x + i, y + i) && x + i < w && y + i < h && r[3] < (i32)1000)
            {
            r[3] = r[3] + (i32)1;
            i = i + (i32)1;
            }
        while (self.dark(x + i, y + i) && r[4] < (i32)1000)
            {
            r[4] = r[4] + (i32)1;
            i = i + (i32)1;
            }
        // looser than across: a turned code's diagonal runs are uneven
        i32 total = r[0] + r[1] + r[2] + r[3] + r[4];
        if (total < (i32)7 || r[0] == (i32)0 || r[4] == (i32)0)
            {
            return false;
            }
        f64 m = (f64)total / (f64)7;
        return UXQRDecoder.near((f64)r[0], m, m) && UXQRDecoder.near((f64)r[1], m, m) && UXQRDecoder.near((f64)r[2], m * (f64)3, m * (f64)2) &&
               UXQRDecoder.near((f64)r[3], m, m) && UXQRDecoder.near((f64)r[4], m, m);
        }
    void confirm(Array<UXQRFinder>* fs, f64 cx, f64 cy, i32 total)
        {
        f64 off = (f64)0;
        f64 tv = self.crossCheck(cx, cy, (i32)0, (i32)1, &off);
        if (tv == (f64)0)
            {
            return;
            }
        f64 ny = cy + off;
        f64 th = self.crossCheck(cx, ny, (i32)1, (i32)0, &off);
        if (th == (f64)0)
            {
            return;
            }
        f64 nx = cx + off;
        // and once more down from the refined centre
        tv = self.crossCheck(nx, ny, (i32)0, (i32)1, &off);
        if (tv == (f64)0)
            {
            return;
            }
        ny = ny + off;
        // and across the diagonal, which a real finder passes (its rings are square) and a checked
        // pattern does not
        if (!self.diagonalOK(nx, ny))
            {
            return;
            }
        f64 m = (th + tv) / (f64)14;
        for (u16 k = (u16)0; k < fs.count(); k = k + (u16)1)
            {
            UXQRFinder* f = (UXQRFinder* ?)fs.get(k);
            f64 dx = f.x - nx;
            f64 dy = f.y - ny;
            if (dx * dx + dy * dy < m * m * (f64)9 && UXQRDecoder.near(f.module, m, m * (f64)0.6))
                {
                // the same pattern again: average it in
                f64 c = (f64)f.count;
                f.x = (f.x * c + nx) / (c + (f64)1);
                f.y = (f.y * c + ny) / (c + (f64)1);
                f.module = (f.module * c + m) / (c + (f64)1);
                f.count = f.count + (i32)1;
                return;
                }
            }
        UXQRFinder* nf = new UXQRFinder();
        nf.x = nx;
        nf.y = ny;
        nf.module = m;
        nf.count = (i32)1;
        fs.add(nf);
        }

    // ---- from three finders to the payload -------------------------------------------------------
    Data* decodeFrom(Array<UXQRFinder>* all)
        {
        // A real finder is seen on several scan lines; speckle in a noisy picture passes once.  The most
        // often seen first, one-line sightings only while there are too few others, and 12 at most, so
        // trying every three stays cheap (220 at most).
        Array<UXQRFinder>* fs = new Array();
        i32 multi = (i32)0;
        for (u16 k = (u16)0; k < all.count(); k = k + (u16)1)
            {
            if (((UXQRFinder* ?)all.get(k)).count >= (i32)2)
                {
                multi = multi + (i32)1;
                }
            }
        i32 minCount = multi >= (i32)3 ? (i32)2 : (i32)1;
        u8* taken = (u8*)malloc((u32)all.count() + (u32)1);
        for (u16 k = (u16)0; k < all.count(); k = k + (u16)1)
            {
            taken[k] = (u8)0;
            }
        while (fs.count() < (u16)12)
            {
            i32 best = (i32)-1;
            for (u16 k = (u16)0; k < all.count(); k = k + (u16)1)
                {
                UXQRFinder* f = (UXQRFinder* ?)all.get(k);
                if (taken[k] == (u8)0 && f.count >= minCount && (best < (i32)0 || f.count > ((UXQRFinder* ?)all.get((u16)best)).count))
                    {
                    best = (i32)k;
                    }
                }
            if (best < (i32)0)
                {
                break;
                }
            taken[best] = (u8)1;
            fs.add(all.get((u16)best));
            }
        free((pointer)taken);
        i32 n = (i32)fs.count();
        // every three of similar size that make a right angle, the most often seen first
        for (i32 a = (i32)0; a < n; a = a + (i32)1)
            {
            for (i32 b = a + (i32)1; b < n; b = b + (i32)1)
                {
                for (i32 c = b + (i32)1; c < n; c = c + (i32)1)
                    {
                    UXQRFinder* fa = (UXQRFinder* ?)fs.get((u16)a);
                    UXQRFinder* fb = (UXQRFinder* ?)fs.get((u16)b);
                    UXQRFinder* fc = (UXQRFinder* ?)fs.get((u16)c);
                    f64 mx = fa.module > fb.module ? fa.module : fb.module;
                    mx = fc.module > mx ? fc.module : mx;
                    f64 mn = fa.module < fb.module ? fa.module : fb.module;
                    mn = fc.module < mn ? fc.module : mn;
                    if (mx > mn * (f64)1.6)
                        {
                        continue;
                        }
                    Data* d = self.tryThree(fa, fb, fc);
                    if (d != (Data*)0)
                        {
                        return d;
                        }
                    }
                }
            }
        return (Data*)0;
        }
    static f64 dist(UXQRFinder* a, UXQRFinder* b)
        {
        f64 dx = a.x - b.x;
        f64 dy = a.y - b.y;
        return UXQRDecoder.sqrt(dx * dx + dy * dy);
        }
    static f64 sqrt(f64 v)
        {
        if (v <= (f64)0)
            {
            return (f64)0;
            }
        f64 r = v > (f64)1 ? v / (f64)2 : (f64)1;
        for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
            {
            r = (r + v / r) / (f64)2;
            }
        return r;
        }
    static i32 roundOf(f64 v)
        {
        return v >= (f64)0 ? (i32)(v + (f64)0.5) : (i32)0 - (i32)((f64)0.5 - v);
        }
    Data* tryThree(UXQRFinder* a, UXQRFinder* b, UXQRFinder* c)
        {
        // the top-left is opposite the longest side
        f64 ab = UXQRDecoder.dist(a, b);
        f64 bc = UXQRDecoder.dist(b, c);
        f64 ca = UXQRDecoder.dist(c, a);
        UXQRFinder* tl = c;
        UXQRFinder* p = a;
        UXQRFinder* q = b;
        if (bc >= ab && bc >= ca)
            {
            tl = a;
            p = b;
            q = c;
            }
        else if (ca >= ab && ca >= bc)
            {
            tl = b;
            p = c;
            q = a;
            }
        // the longest side's ends must be about sqrt(2) times the short sides: a right angle
        f64 s1 = UXQRDecoder.dist(tl, p);
        f64 s2 = UXQRDecoder.dist(tl, q);
        f64 hyp = UXQRDecoder.dist(p, q);
        if (s1 > s2 * (f64)1.5 || s2 > s1 * (f64)1.5)
            {
            return (Data*)0;
            }
        f64 hh = UXQRDecoder.sqrt(s1 * s1 + s2 * s2);
        if (!UXQRDecoder.near(hyp, hh, hh * (f64)0.2))
            {
            return (Data*)0;
            }
        // top-right and bottom-left by the turn: in picture coordinates (y down) top-left -> top-right ->
        // bottom-left turns clockwise, a positive cross product
        f64 cross = (p.x - tl.x) * (q.y - tl.y) - (p.y - tl.y) * (q.x - tl.x);
        UXQRFinder* tr = cross > (f64)0 ? p : q;
        UXQRFinder* bl = cross > (f64)0 ? q : p;
        f64 m = (tl.module + tr.module + bl.module) / (f64)3;
        // the size, from the finders' distance in modules (their centres are 3.5 modules in)
        i32 dim = UXQRDecoder.roundOf((UXQRDecoder.dist(tl, tr) + UXQRDecoder.dist(tl, bl)) / ((f64)2 * m)) + (i32)7;
        // to the nearest 17 + 4v
        i32 rem = (dim - (i32)17) % (i32)4;
        if (rem < (i32)0)
            {
            rem = rem + (i32)4;
            }
        if (rem == (i32)1)
            {
            dim = dim - (i32)1;
            }
        else if (rem == (i32)2)
            {
            dim = dim + (i32)2;
            }
        else if (rem == (i32)3)
            {
            dim = dim + (i32)1;
            }
        // one size either way too, for a size estimated a module off
        i32 tries[3];
        tries[0] = dim;
        tries[1] = dim + (i32)4;
        tries[2] = dim - (i32)4;
        for (i32 t = (i32)0; t < (i32)3; t = t + (i32)1)
            {
            i32 d = tries[t];
            if (d < (i32)21 || d > (i32)177)
                {
                continue;
                }
            Data* r = self.tryGrid(tl, tr, bl, d, m);
            if (r != (Data*)0)
                {
                return r;
                }
            }
        return (Data*)0;
        }

    // ---- the grid --------------------------------------------------------------------------------
    // A perspective transform from module coordinates to picture coordinates, through four points.
    f64 t[9];
    void setTransform(f64 u0, f64 v0, f64 x0, f64 y0, f64 u1, f64 v1, f64 x1, f64 y1, f64 u2, f64 v2, f64 x2, f64 y2, f64 u3, f64 v3, f64 x3,
                      f64 y3)
        {
        // square -> quad for the picture's corners, and square -> quad for the module corners, inverted
        f64 a[9];
        f64 b[9];
        UXQRDecoder.squareToQuad(x0, y0, x1, y1, x2, y2, x3, y3, &a[0]);
        UXQRDecoder.squareToQuad(u0, v0, u1, v1, u2, v2, u3, v3, &b[0]);
        f64 bi[9];
        UXQRDecoder.adjoint(&b[0], &bi[0]);
        UXQRDecoder.times(&bi[0], &a[0], &t[0]);
        }
    // (Heckbert's square to quadrilateral, as row vectors: [x y 1] * M.)
    static void squareToQuad(f64 x0, f64 y0, f64 x1, f64 y1, f64 x2, f64 y2, f64 x3, f64 y3, f64* m)
        {
        f64 dx3 = x0 - x1 + x2 - x3;
        f64 dy3 = y0 - y1 + y2 - y3;
        if (dx3 == (f64)0 && dy3 == (f64)0)
            {
            m[0] = x1 - x0; m[1] = y1 - y0; m[2] = (f64)0;
            m[3] = x2 - x1; m[4] = y2 - y1; m[5] = (f64)0;
            m[6] = x0; m[7] = y0; m[8] = (f64)1;
            return;
            }
        f64 dx1 = x1 - x2;
        f64 dx2 = x3 - x2;
        f64 dy1 = y1 - y2;
        f64 dy2 = y3 - y2;
        f64 den = dx1 * dy2 - dx2 * dy1;
        f64 a13 = (dx3 * dy2 - dx2 * dy3) / den;
        f64 a23 = (dx1 * dy3 - dx3 * dy1) / den;
        m[0] = x1 - x0 + a13 * x1; m[1] = y1 - y0 + a13 * y1; m[2] = a13;
        m[3] = x3 - x0 + a23 * x3; m[4] = y3 - y0 + a23 * y3; m[5] = a23;
        m[6] = x0; m[7] = y0; m[8] = (f64)1;
        }
    static void adjoint(f64* m, f64* r)
        {
        r[0] = m[4] * m[8] - m[5] * m[7]; r[1] = m[2] * m[7] - m[1] * m[8]; r[2] = m[1] * m[5] - m[2] * m[4];
        r[3] = m[5] * m[6] - m[3] * m[8]; r[4] = m[0] * m[8] - m[2] * m[6]; r[5] = m[2] * m[3] - m[0] * m[5];
        r[6] = m[3] * m[7] - m[4] * m[6]; r[7] = m[1] * m[6] - m[0] * m[7]; r[8] = m[0] * m[4] - m[1] * m[3];
        }
    static void times(f64* a, f64* b, f64* r)
        {
        for (i32 i = (i32)0; i < (i32)3; i = i + (i32)1)
            {
            for (i32 j = (i32)0; j < (i32)3; j = j + (i32)1)
                {
                r[i * (i32)3 + j] = a[i * (i32)3] * b[j] + a[i * (i32)3 + (i32)1] * b[(i32)3 + j] + a[i * (i32)3 + (i32)2] * b[(i32)6 + j];
                }
            }
        }
    bool sampleAt(f64 u, f64 v)
        {
        f64 den = t[2] * u + t[5] * v + t[8];
        f64 x = (t[0] * u + t[3] * v + t[6]) / den;
        f64 y = (t[1] * u + t[4] * v + t[7]) / den;
        return self.dark((i32)x, (i32)y);
        }
    void mapPoint(f64 u, f64 v, f64* xy)
        {
        f64 den = t[2] * u + t[5] * v + t[8];
        xy[0] = (t[0] * u + t[3] * v + t[6]) / den;
        xy[1] = (t[1] * u + t[4] * v + t[7]) / den;
        }
    // Candidates for the alignment pattern near where the grid puts it (a dark module ringed by light,
    // ringed by dark), searched in a few modules round it: up to 4, the nearest first; their count.
    i32 findAlignments(f64 ex, f64 ey, f64 m, f64* at)
        {
        i32 rad = (i32)(m * (f64)8) + (i32)2; // the parallelogram's guess drifts under perspective
        i32 mm = (i32)(m + (f64)0.5);
        mm = mm < (i32)1 ? (i32)1 : mm;
        f64 bd[4];
        i32 n = (i32)0;
        for (i32 dy = (i32)0 - rad; dy <= rad; dy = dy + (i32)1)
            {
            for (i32 dx = (i32)0 - rad; dx <= rad; dx = dx + (i32)1)
                {
                i32 x = (i32)ex + dx;
                i32 y = (i32)ey + dy;
                if (!self.dark(x, y))
                    {
                    continue;
                    }
                if (self.dark(x + mm, y) || self.dark(x - mm, y) || self.dark(x, y + mm) || self.dark(x, y - mm))
                    {
                    continue;
                    }
                if (!self.dark(x + (i32)2 * mm, y) || !self.dark(x - (i32)2 * mm, y) || !self.dark(x, y + (i32)2 * mm) || !self.dark(x, y - (i32)2 * mm))
                    {
                    continue;
                    }
                f64 d = (f64)(dx * dx + dy * dy);
                // not within a module of one already kept (the same pattern again)
                bool dup = false;
                for (i32 k = (i32)0; k < n; k = k + (i32)1)
                    {
                    f64 ox = at[k * (i32)2] - (f64)x;
                    f64 oy = at[k * (i32)2 + (i32)1] - (f64)y;
                    if (ox * ox + oy * oy < m * m * (f64)2)
                        {
                        dup = true;
                        if (d < bd[k])
                            {
                            bd[k] = d;
                            at[k * (i32)2] = (f64)x;
                            at[k * (i32)2 + (i32)1] = (f64)y;
                            }
                        }
                    }
                if (dup)
                    {
                    continue;
                    }
                // insert in order of distance, keeping 4
                i32 pos = n;
                while (pos > (i32)0 && bd[pos - (i32)1] > d)
                    {
                    pos = pos - (i32)1;
                    }
                if (pos >= (i32)4)
                    {
                    continue;
                    }
                i32 last = n < (i32)4 ? n : (i32)3;
                for (i32 k = last; k > pos; k = k - (i32)1)
                    {
                    bd[k] = bd[k - (i32)1];
                    at[k * (i32)2] = at[(k - (i32)1) * (i32)2];
                    at[k * (i32)2 + (i32)1] = at[(k - (i32)1) * (i32)2 + (i32)1];
                    }
                bd[pos] = d;
                at[pos * (i32)2] = (f64)x;
                at[pos * (i32)2 + (i32)1] = (f64)y;
                n = n < (i32)4 ? n + (i32)1 : (i32)4;
                }
            }
        return n;
        }
    Data* tryGrid(UXQRFinder* tl, UXQRFinder* tr, UXQRFinder* bl, i32 dim, f64 m)
        {
        f64 e = (f64)dim - (f64)3.5;
        // the fourth corner as a parallelogram would have it, first
        f64 brx = tr.x + bl.x - tl.x;
        f64 bry = tr.y + bl.y - tl.y;
        self.setTransform((f64)3.5, (f64)3.5, tl.x, tl.y, e, (f64)3.5, tr.x, tr.y, e, e, brx, bry, (f64)3.5, e, bl.x, bl.y);
        i32 ver = (dim - (i32)17) / (i32)4;
        if (ver >= (i32)2)
            {
            // the bottom-right alignment pattern, at 6.5 modules in from the far edges: each candidate
            // found near where the parallelogram puts it, tried in turn, then the parallelogram itself
            f64 g = (f64)dim - (f64)6.5;
            f64 ap[2];
            self.mapPoint(g, g, &ap[0]);
            f64 at[8];
            // the modules near that corner are about the size of the two finders beside it
            i32 na = self.findAlignments(ap[0], ap[1], (tr.module + bl.module) / (f64)2, &at[0]);
            for (i32 k = (i32)0; k < na; k = k + (i32)1)
                {
                self.setTransform((f64)3.5, (f64)3.5, tl.x, tl.y, e, (f64)3.5, tr.x, tr.y, g, g, at[k * (i32)2], at[k * (i32)2 + (i32)1],
                                  (f64)3.5, e, bl.x, bl.y);
                Data* r = self.sampleAndDecode(dim);
                if (r != (Data*)0)
                    {
                    return r;
                    }
                }
            self.setTransform((f64)3.5, (f64)3.5, tl.x, tl.y, e, (f64)3.5, tr.x, tr.y, e, e, brx, bry, (f64)3.5, e, bl.x, bl.y);
            }
        return self.sampleAndDecode(dim);
        }
    // The grid through the transform set, sampled at each module's centre, and read.
    Data* sampleAndDecode(i32 dim)
        {
        u8* mods = (u8*)malloc((u32)(dim * dim));
        for (i32 y = (i32)0; y < dim; y = y + (i32)1)
            {
            for (i32 x = (i32)0; x < dim; x = x + (i32)1)
                {
                mods[y * dim + x] = self.sampleAt((f64)x + (f64)0.5, (f64)y + (f64)0.5) ? (u8)1 : (u8)0;
                }
            }
        Data* r = UXQRDecoder.decodeModules(mods, dim);
        free((pointer)mods);
        return r;
        }

    // ---- from modules to bytes -------------------------------------------------------------------
    // The payload of a module grid (dim x dim, 1 dark), or 0.  Public: a scanner with a grid of its own
    // (or a test) can use it directly.
    static Data* decodeModules(u8* mods, i32 dim)
        {
        // the format: two copies, each corrected to the nearest of the 32 valid words
        i32 f1 = (i32)0;
        for (i32 i = (i32)0; i <= (i32)5; i = i + (i32)1)
            {
            f1 = f1 | ((i32)mods[i * dim + (i32)8] << i);
            }
        f1 = f1 | ((i32)mods[(i32)7 * dim + (i32)8] << (i32)6);
        f1 = f1 | ((i32)mods[(i32)8 * dim + (i32)8] << (i32)7);
        f1 = f1 | ((i32)mods[(i32)8 * dim + (i32)7] << (i32)8);
        for (i32 i = (i32)9; i < (i32)15; i = i + (i32)1)
            {
            f1 = f1 | ((i32)mods[(i32)8 * dim + (i32)14 - i] << i);
            }
        i32 f2 = (i32)0;
        for (i32 i = (i32)0; i < (i32)8; i = i + (i32)1)
            {
            f2 = f2 | ((i32)mods[(i32)8 * dim + dim - (i32)1 - i] << i);
            }
        for (i32 i = (i32)8; i < (i32)15; i = i + (i32)1)
            {
            f2 = f2 | ((i32)mods[(dim - (i32)15 + i) * dim + (i32)8] << i);
            }
        i32 fmt = UXQRDecoder.bestFormat(f1, f2);
        if (fmt < (i32)0)
            {
            return (Data*)0;
            }
        i32 lb = (fmt >> (i32)3) & (i32)3;
        i32 ecl = lb == (i32)1 ? (i32)UX_QR_L : (lb == (i32)0 ? (i32)UX_QR_M : (lb == (i32)3 ? (i32)UX_QR_Q : (i32)UX_QR_H));
        i32 mask = fmt & (i32)7;
        i32 ver = (dim - (i32)17) / (i32)4;
        if (ver >= (i32)7)
            {
            // the version information, from either corner, corrected
            i32 v1 = (i32)0;
            i32 v2 = (i32)0;
            for (i32 i = (i32)0; i < (i32)18; i = i + (i32)1)
                {
                i32 a = dim - (i32)11 + i % (i32)3;
                i32 b = i / (i32)3;
                v1 = v1 | ((i32)mods[b * dim + a] << i);
                v2 = v2 | ((i32)mods[a * dim + b] << i);
                }
            i32 vv = UXQRDecoder.bestVersion(v1, v2);
            if (vv < (i32)7 || (i32)17 + (i32)4 * vv != dim)
                {
                return (Data*)0;
                }
            }
        // the function patterns, as the encoder lays them out, and the mask taken off
        UXQRCode* q = new UXQRCode();
        q.version = ver;
        q.size = dim;
        q.ecl = ecl;
        q.mods = (u8*)malloc((u32)(dim * dim));
        q.isFn = (u8*)malloc((u32)(dim * dim));
        for (i32 i = (i32)0; i < dim * dim; i = i + (i32)1)
            {
            q.mods[i] = (u8)0;
            q.isFn[i] = (u8)0;
            }
        q.drawFunctionPatterns();
        for (i32 i = (i32)0; i < dim * dim; i = i + (i32)1)
            {
            q.mods[i] = mods[i];
            }
        q.applyMask(mask);
        // the codewords, in the encoder's zigzag
        i32 raw = UXQRCode.rawCodewords(ver);
        u8* cw = (u8*)malloc((u32)raw);
        for (i32 i = (i32)0; i < raw; i = i + (i32)1)
            {
            cw[i] = (u8)0;
            }
        i32 bit = (i32)0;
        i32 right = dim - (i32)1;
        while (right >= (i32)1)
            {
            if (right == (i32)6)
                {
                right = (i32)5;
                }
            for (i32 vert = (i32)0; vert < dim; vert = vert + (i32)1)
                {
                for (i32 j = (i32)0; j < (i32)2; j = j + (i32)1)
                    {
                    i32 x = right - j;
                    bool upward = ((right + (i32)1) & (i32)2) == (i32)0;
                    i32 y = upward ? dim - (i32)1 - vert : vert;
                    if (q.isFn[y * dim + x] == (u8)0 && bit < raw * (i32)8)
                        {
                        if (q.mods[y * dim + x] != (u8)0)
                            {
                            cw[bit >> (i32)3] = cw[bit >> (i32)3] | (u8)((i32)$80 >> (bit & (i32)7));
                            }
                        bit = bit + (i32)1;
                        }
                    }
                }
            right = right - (i32)2;
            }
        // the blocks, interleaved as the encoder writes them; each corrected
        i32 nb = UXQRCode.blocks(ver, ecl);
        i32 ecc = UXQRCode.eccPerBlock(ver, ecl);
        i32 nShort = nb - raw % nb;
        i32 shortLen = raw / nb;
        u8* blk = (u8*)malloc((u32)(nb * (shortLen + (i32)1)));
        i32 o = (i32)0;
        for (i32 i = (i32)0; i <= shortLen; i = i + (i32)1)
            {
            for (i32 b = (i32)0; b < nb; b = b + (i32)1)
                {
                if (i != shortLen - ecc || b >= nShort)
                    {
                    blk[b * (shortLen + (i32)1) + i] = cw[o];
                    o = o + (i32)1;
                    }
                }
            }
        free((pointer)cw);
        i32 dataLen = UXQRCode.dataCodewords(ver, ecl);
        u8* data = (u8*)malloc((u32)dataLen);
        i32 dn = (i32)0;
        bool ok = true;
        for (i32 b = (i32)0; b < nb && ok; b = b + (i32)1)
            {
            i32 dl = shortLen - ecc + (b < nShort ? (i32)0 : (i32)1);
            // the block as it was sent: its data, then its ecc (a short block has a gap at the data's end)
            u8* one = (u8*)malloc((u32)(dl + ecc));
            u8* row = &blk[b * (shortLen + (i32)1)];
            for (i32 i = (i32)0; i < dl; i = i + (i32)1)
                {
                one[i] = row[i];
                }
            for (i32 i = (i32)0; i < ecc; i = i + (i32)1)
                {
                one[dl + i] = row[shortLen - ecc + (i32)1 + i];
                }
            ok = UXQRDecoder.rsCorrect(one, dl + ecc, ecc);
            for (i32 i = (i32)0; i < dl && dn < dataLen; i = i + (i32)1)
                {
                data[dn] = one[i];
                dn = dn + (i32)1;
                }
            free((pointer)one);
            }
        free((pointer)blk);
        Data* r = ok ? UXQRDecoder.segments(data, dataLen, ver) : (Data*)0;
        free((pointer)data);
        return r;
        }
    static i32 popcount(i32 v)
        {
        i32 n = (i32)0;
        while (v != (i32)0)
            {
            n = n + (v & (i32)1);
            v = v >> (i32)1;
            }
        return n;
        }
    // The 5 format bits nearest either copy (at most 3 bits off), or -1.
    static i32 bestFormat(i32 a, i32 b)
        {
        i32 best = (i32)-1;
        i32 bestD = (i32)99;
        for (i32 data = (i32)0; data < (i32)32; data = data + (i32)1)
            {
            i32 rem = data;
            for (i32 i = (i32)0; i < (i32)10; i = i + (i32)1)
                {
                rem = (rem << (i32)1) ^ ((rem >> (i32)9) * (i32)$537);
                }
            i32 word = ((data << (i32)10) | rem) ^ (i32)$5412;
            i32 d1 = UXQRDecoder.popcount(word ^ a);
            i32 d2 = UXQRDecoder.popcount(word ^ b);
            i32 d = d1 < d2 ? d1 : d2;
            if (d < bestD)
                {
                bestD = d;
                best = data;
                }
            }
        return bestD <= (i32)3 ? best : (i32)-1;
        }
    static i32 bestVersion(i32 a, i32 b)
        {
        i32 best = (i32)-1;
        i32 bestD = (i32)99;
        for (i32 v = (i32)7; v <= (i32)40; v = v + (i32)1)
            {
            i32 rem = v;
            for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
                {
                rem = (rem << (i32)1) ^ ((rem >> (i32)11) * (i32)$1F25);
                }
            i32 word = (v << (i32)12) | rem;
            i32 d1 = UXQRDecoder.popcount(word ^ a);
            i32 d2 = UXQRDecoder.popcount(word ^ b);
            i32 d = d1 < d2 ? d1 : d2;
            if (d < bestD)
                {
                bestD = d;
                best = v;
                }
            }
        return bestD <= (i32)3 ? best : (i32)-1;
        }

    // ---- Reed-Solomon over GF(256), x^8+x^4+x^3+x^2+1, roots a^0..a^(ecc-1) ------------------------
    static u8 gfMul(u8 a, u8 b)
        {
        return UXQRCode.gfMul(a, b);
        }
    static u8 gfPow2(i32 e) // a^e
        {
        u8 r = (u8)1;
        i32 k = e % (i32)255;
        for (i32 i = (i32)0; i < k; i = i + (i32)1)
            {
            r = UXQRCode.gfMul(r, (u8)2);
            }
        return r;
        }
    static u8 gfInv(u8 a)
        {
        // a^254 = a^-1
        u8 r = (u8)1;
        u8 base = a;
        i32 e = (i32)254;
        while (e > (i32)0)
            {
            if ((e & (i32)1) != (i32)0)
                {
                r = UXQRCode.gfMul(r, base);
                }
            base = UXQRCode.gfMul(base, base);
            e = e >> (i32)1;
            }
        return r;
        }
    // Corrects the n codewords of a block in place (the last ecc are its check words): false when there
    // are more errors than it can correct.
    static bool rsCorrect(u8* c, i32 n, i32 ecc)
        {
        // syndromes: the block, as a polynomial with c[0] the highest power, at a^i
        u8 s[70];
        bool clean = true;
        for (i32 i = (i32)0; i < ecc; i = i + (i32)1)
            {
            u8 x = UXQRDecoder.gfPow2(i);
            u8 v = (u8)0;
            for (i32 j = (i32)0; j < n; j = j + (i32)1)
                {
                v = UXQRCode.gfMul(v, x) ^ c[j];
                }
            s[i] = v;
            if (v != (u8)0)
                {
                clean = false;
                }
            }
        if (clean)
            {
            return true;
            }
        // Berlekamp-Massey: the error locator
        u8 lam[70];
        u8 bb[70];
        u8 tt[70];
        for (i32 i = (i32)0; i < (i32)70; i = i + (i32)1)
            {
            lam[i] = (u8)0;
            bb[i] = (u8)0;
            }
        lam[0] = (u8)1;
        bb[0] = (u8)1;
        i32 L = (i32)0;
        i32 mm = (i32)1;
        u8 bd = (u8)1;
        for (i32 k = (i32)0; k < ecc; k = k + (i32)1)
            {
            u8 d = s[k];
            for (i32 i = (i32)1; i <= L; i = i + (i32)1)
                {
                d = d ^ UXQRCode.gfMul(lam[i], s[k - i]);
                }
            if (d == (u8)0)
                {
                mm = mm + (i32)1;
                continue;
                }
            u8 coef = UXQRCode.gfMul(d, UXQRDecoder.gfInv(bd));
            for (i32 i = (i32)0; i < (i32)70; i = i + (i32)1)
                {
                tt[i] = lam[i];
                }
            for (i32 i = (i32)0; i + mm < (i32)70; i = i + (i32)1)
                {
                lam[i + mm] = lam[i + mm] ^ UXQRCode.gfMul(coef, bb[i]);
                }
            if ((i32)2 * L <= k)
                {
                L = k + (i32)1 - L;
                for (i32 i = (i32)0; i < (i32)70; i = i + (i32)1)
                    {
                    bb[i] = tt[i];
                    }
                bd = d;
                mm = (i32)1;
                }
            else
                {
                mm = mm + (i32)1;
                }
            }
        if ((i32)2 * L > ecc)
            {
            return false;
            }
        // Chien search: the error positions (position p, counted from the end, has locator root a^-p)
        i32 pos[70];
        i32 ne = (i32)0;
        for (i32 p = (i32)0; p < n; p = p + (i32)1)
            {
            u8 xinv = UXQRDecoder.gfInv(UXQRDecoder.gfPow2(p));
            u8 v = (u8)0;
            for (i32 i = L; i >= (i32)0; i = i - (i32)1)
                {
                v = UXQRCode.gfMul(v, xinv) ^ lam[i];
                }
            if (v == (u8)0)
                {
                pos[ne] = p;
                ne = ne + (i32)1;
                }
            }
        if (ne != L)
            {
            return false;
            }
        // Forney: the error values.  Omega = S(x) * Lambda(x) mod x^ecc
        u8 om[70];
        for (i32 i = (i32)0; i < ecc; i = i + (i32)1)
            {
            u8 v = (u8)0;
            for (i32 j = (i32)0; j <= i && j <= L; j = j + (i32)1)
                {
                v = v ^ UXQRCode.gfMul(lam[j], s[i - j]);
                }
            om[i] = v;
            }
        for (i32 e = (i32)0; e < ne; e = e + (i32)1)
            {
            u8 x = UXQRDecoder.gfPow2(pos[e]);
            u8 xinv = UXQRDecoder.gfInv(x);
            // Omega(x^-1)
            u8 num = (u8)0;
            for (i32 i = ecc - (i32)1; i >= (i32)0; i = i - (i32)1)
                {
                num = UXQRCode.gfMul(num, xinv) ^ om[i];
                }
            // Lambda'(x^-1): the odd terms
            u8 den = (u8)0;
            for (i32 i = (i32)1; i <= L; i = i + (i32)2)
                {
                u8 term = lam[i];
                for (i32 k = (i32)0; k < i - (i32)1; k = k + (i32)1)
                    {
                    term = UXQRCode.gfMul(term, xinv);
                    }
                den = den ^ term;
                }
            if (den == (u8)0)
                {
                return false;
                }
            // with first root a^0: e = x * Omega(x^-1) / Lambda'(x^-1)
            u8 val = UXQRCode.gfMul(UXQRCode.gfMul(x, num), UXQRDecoder.gfInv(den));
            i32 at = n - (i32)1 - pos[e];
            c[at] = c[at] ^ val;
            }
        // and check: the syndromes are now zero
        for (i32 i = (i32)0; i < ecc; i = i + (i32)1)
            {
            u8 x = UXQRDecoder.gfPow2(i);
            u8 v = (u8)0;
            for (i32 j = (i32)0; j < n; j = j + (i32)1)
                {
                v = UXQRCode.gfMul(v, x) ^ c[j];
                }
            if (v != (u8)0)
                {
                return false;
                }
            }
        return true;
        }

    // ---- the data segments -----------------------------------------------------------------------
    static i32 take(u8* d, i32 len, i32* at, i32 n)
        {
        i32 v = (i32)0;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            i32 b = at[0];
            if (b >= len * (i32)8)
                {
                return (i32)-1;
                }
            v = (v << (i32)1) | (((i32)d[b >> (i32)3] >> ((i32)7 - (b & (i32)7))) & (i32)1);
            at[0] = b + (i32)1;
            }
        return v;
        }
    static Data* segments(u8* d, i32 len, i32 ver)
        {
        u8* out = (u8*)malloc((u32)(len * (i32)3 + (i32)8));
        i32 on = (i32)0;
        i32 at = (i32)0;
        u8* alnum = (u8*)"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";
        while (at + (i32)4 <= len * (i32)8)
            {
            i32 mode = UXQRDecoder.take(d, len, &at, (i32)4);
            if (mode <= (i32)0)
                {
                break; // the terminator
                }
            if (mode == (i32)7)
                {
                // an ECI designator: 1, 2 or 3 bytes, skipped
                i32 b = UXQRDecoder.take(d, len, &at, (i32)8);
                if ((b & (i32)$80) != (i32)0)
                    {
                    UXQRDecoder.take(d, len, &at, (b & (i32)$40) != (i32)0 ? (i32)16 : (i32)8);
                    }
                continue;
                }
            i32 cbits = (i32)0;
            if (mode == (i32)1)
                {
                cbits = ver < (i32)10 ? (i32)10 : (ver < (i32)27 ? (i32)12 : (i32)14);
                }
            else if (mode == (i32)2)
                {
                cbits = ver < (i32)10 ? (i32)9 : (ver < (i32)27 ? (i32)11 : (i32)13);
                }
            else if (mode == (i32)4)
                {
                cbits = ver < (i32)10 ? (i32)8 : (i32)16;
                }
            else
                {
                break; // kanji and the rest: not read
                }
            i32 count = UXQRDecoder.take(d, len, &at, cbits);
            if (count < (i32)0)
                {
                break;
                }
            // The bits the count says follow, which must be there: a count is not believed past the
            // end of the data (and so the output, at most 3 bytes for every 10 bits, stays in out).
            i32 need = (i32)8 * count;
            if (mode == (i32)1)
                {
                need = (i32)10 * (count / (i32)3) + (count % (i32)3 == (i32)2 ? (i32)7 : (count % (i32)3 == (i32)1 ? (i32)4 : (i32)0));
                }
            else if (mode == (i32)2)
                {
                need = (i32)11 * (count / (i32)2) + (i32)6 * (count % (i32)2);
                }
            if (need > len * (i32)8 - at)
                {
                free((pointer)out);
                return (Data*)0;
                }
            if (mode == (i32)4)
                {
                for (i32 i = (i32)0; i < count; i = i + (i32)1)
                    {
                    i32 b = UXQRDecoder.take(d, len, &at, (i32)8);
                    if (b < (i32)0)
                        {
                        free((pointer)out);
                        return (Data*)0;
                        }
                    out[on] = (u8)b;
                    on = on + (i32)1;
                    }
                }
            else if (mode == (i32)1)
                {
                i32 left = count;
                while (left >= (i32)3)
                    {
                    i32 v = UXQRDecoder.take(d, len, &at, (i32)10);
                    if (v < (i32)0 || v > (i32)999)
                        {
                        free((pointer)out);
                        return (Data*)0;
                        }
                    out[on] = (u8)((i32)48 + v / (i32)100);
                    out[on + (i32)1] = (u8)((i32)48 + (v / (i32)10) % (i32)10);
                    out[on + (i32)2] = (u8)((i32)48 + v % (i32)10);
                    on = on + (i32)3;
                    left = left - (i32)3;
                    }
                if (left == (i32)2)
                    {
                    i32 v = UXQRDecoder.take(d, len, &at, (i32)7);
                    if (v < (i32)0 || v > (i32)99)
                        {
                        free((pointer)out);
                        return (Data*)0;
                        }
                    out[on] = (u8)((i32)48 + v / (i32)10);
                    out[on + (i32)1] = (u8)((i32)48 + v % (i32)10);
                    on = on + (i32)2;
                    }
                else if (left == (i32)1)
                    {
                    i32 v = UXQRDecoder.take(d, len, &at, (i32)4);
                    if (v < (i32)0 || v > (i32)9)
                        {
                        free((pointer)out);
                        return (Data*)0;
                        }
                    out[on] = (u8)((i32)48 + v);
                    on = on + (i32)1;
                    }
                }
            else
                {
                i32 left = count;
                while (left >= (i32)2)
                    {
                    i32 v = UXQRDecoder.take(d, len, &at, (i32)11);
                    if (v < (i32)0 || v / (i32)45 >= (i32)45)
                        {
                        free((pointer)out);
                        return (Data*)0;
                        }
                    out[on] = alnum[v / (i32)45];
                    out[on + (i32)1] = alnum[v % (i32)45];
                    on = on + (i32)2;
                    left = left - (i32)2;
                    }
                if (left == (i32)1)
                    {
                    i32 v = UXQRDecoder.take(d, len, &at, (i32)6);
                    if (v < (i32)0 || v >= (i32)45)
                        {
                        free((pointer)out);
                        return (Data*)0;
                        }
                    out[on] = alnum[v];
                    on = on + (i32)1;
                    }
                }
            }
        Data* r = Data.withBytes(out, (u32)on);
        free((pointer)out);
        return r;
        }
    }
