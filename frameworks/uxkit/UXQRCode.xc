// UXQRCode.xc — a QR code for some bytes (ISO/IEC 18004): what a device-pairing or a safety-code
// screen shows for the other phone to scan.  Byte mode, versions 1 to 40, the four error-correction
// levels; the smallest version that holds the data at the level asked (raised as far as it fits), and
// the mask with the lowest penalty.  The result is a square of modules, dark or light, without the
// quiet zone (UXQRView draws one).
#import "UXLibc.xc"

#define UX_QR_L 0 // about 7% of the code may be lost and still read
#define UX_QR_M 1 // 15%
#define UX_QR_Q 2 // 25%
#define UX_QR_H 3 // 30%

class UXQRCode : Object
    {
    i32 version;
    i32 size;   // modules a side: 17 + 4 * version
    i32 ecl;    // the level it was made at (UX_QR_*)
    i32 mask;
    u8* mods;   // size * size: 1 dark
    u8* isFn;   // the function patterns, which the mask leaves alone

    void dealloc(void)
        {
        if (mods != (u8*)0)
            {
            free((pointer)mods);
            free((pointer)isFn);
            }
        }
    // Whether the module at column x, row y is dark (false outside the code).
    bool dark(i32 x, i32 y)
        {
        return x >= (i32)0 && y >= (i32)0 && x < size && y < size && mods[y * size + x] != (u8)0;
        }

    // A code for n bytes of data at level ecl or better, or 0 if they do not fit version 40.
    static UXQRCode* encode(u8* data, i32 n, i32 ecl)
        {
        i32 ver = (i32)1;
        while (ver <= (i32)40)
            {
            i32 cap = UXQRCode.dataCodewords(ver, ecl) * (i32)8;
            if (UXQRCode.bitsNeeded(n, ver) <= cap)
                {
                break;
                }
            ver = ver + (i32)1;
            }
        if (ver > (i32)40)
            {
            return (UXQRCode*)0;
            }
        // a higher level, where it still fits this version
        i32 lv = ecl;
        while (lv < (i32)UX_QR_H && UXQRCode.bitsNeeded(n, ver) <= UXQRCode.dataCodewords(ver, lv + (i32)1) * (i32)8)
            {
            lv = lv + (i32)1;
            }
        // the bit stream: mode 0100, the count, the bytes, the terminator, padding
        i32 dcw = UXQRCode.dataCodewords(ver, lv);
        u8* bits = (u8*)malloc((u32)(dcw * (i32)8 + (i32)16));
        i32 nb = (i32)0;
        nb = UXQRCode.put(bits, nb, (i32)4, (i32)4);
        nb = UXQRCode.put(bits, nb, n, ver < (i32)10 ? (i32)8 : (i32)16);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            nb = UXQRCode.put(bits, nb, (i32)data[i], (i32)8);
            }
        i32 capBits = dcw * (i32)8;
        i32 term = capBits - nb < (i32)4 ? capBits - nb : (i32)4;
        nb = UXQRCode.put(bits, nb, (i32)0, term);
        nb = UXQRCode.put(bits, nb, (i32)0, ((i32)8 - nb % (i32)8) % (i32)8);
        u8* dataCw = (u8*)malloc((u32)dcw);
        i32 k = (i32)0;
        while (k * (i32)8 < nb)
            {
            i32 v = (i32)0;
            for (i32 b = (i32)0; b < (i32)8; b = b + (i32)1)
                {
                v = (v << (i32)1) | (i32)bits[k * (i32)8 + b];
                }
            dataCw[k] = (u8)v;
            k = k + (i32)1;
            }
        i32 pad = (i32)0;
        while (k < dcw)
            {
            dataCw[k] = pad % (i32)2 == (i32)0 ? (u8)$EC : (u8)$11;
            pad = pad + (i32)1;
            k = k + (i32)1;
            }
        free((pointer)bits);
        u8* all = UXQRCode.withEcc(dataCw, ver, lv);
        free((pointer)dataCw);

        UXQRCode* q = new UXQRCode();
        q.version = ver;
        q.size = (i32)17 + (i32)4 * ver;
        q.ecl = lv;
        q.mods = (u8*)malloc((u32)(q.size * q.size));
        q.isFn = (u8*)malloc((u32)(q.size * q.size));
        for (i32 i = (i32)0; i < q.size * q.size; i = i + (i32)1)
            {
            q.mods[i] = (u8)0;
            q.isFn[i] = (u8)0;
            }
        q.drawFunctionPatterns();
        q.drawCodewords(all, UXQRCode.rawCodewords(ver));
        free((pointer)all);
        // the mask with the lowest penalty
        i32 best = (i32)0;
        i32 bestPen = (i32)$7FFFFFFF;
        for (i32 m = (i32)0; m < (i32)8; m = m + (i32)1)
            {
            q.applyMask(m);
            q.drawFormat(m);
            i32 p = q.penalty();
            if (p < bestPen)
                {
                bestPen = p;
                best = m;
                }
            q.applyMask(m); // undo (xor)
            }
        q.mask = best;
        q.applyMask(best);
        q.drawFormat(best);
        return q;
        }
    // A code for a C string.
    static UXQRCode* encodeText(u8* s, i32 ecl)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return UXQRCode.encode(s, n, ecl);
        }

    // ---- capacities ------------------------------------------------------------------------
    static i32 bitsNeeded(i32 n, i32 ver)
        {
        return (i32)4 + (ver < (i32)10 ? (i32)8 : (i32)16) + n * (i32)8;
        }
    // Codewords of data and ecc a version holds.
    static i32 rawCodewords(i32 ver)
        {
        i32 r = ((i32)16 * ver + (i32)128) * ver + (i32)64;
        if (ver >= (i32)2)
            {
            i32 na = ver / (i32)7 + (i32)2;
            r = r - ((i32)25 * na - (i32)10) * na + (i32)55;
            if (ver >= (i32)7)
                {
                r = r - (i32)36;
                }
            }
        return r / (i32)8;
        }
    static i32 dataCodewords(i32 ver, i32 ecl)
        {
        return UXQRCode.rawCodewords(ver) - UXQRCode.eccPerBlock(ver, ecl) * UXQRCode.blocks(ver, ecl);
        }
    static i32 eccPerBlock(i32 ver, i32 ecl)
        {
        // ECC codewords per block, by level then version (index 0 unused)
        u8* t = ecl == (i32)UX_QR_L ? (u8*)"\x00\x07\x0a\x0f\x14\x1a\x12\x14\x18\x1e\x12\x14\x18\x1a\x1e\x16\x18\x1c\x1e\x1c\x1c\x1c\x1c\x1e\x1e\x1a\x1c\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e"
                : ecl == (i32)UX_QR_M ? (u8*)"\x00\x0a\x10\x1a\x12\x18\x10\x12\x16\x16\x1a\x1e\x16\x16\x18\x18\x1c\x1c\x1a\x1a\x1a\x1a\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c\x1c"
                : ecl == (i32)UX_QR_Q ? (u8*)"\x00\x0d\x16\x12\x1a\x12\x18\x12\x16\x14\x18\x1c\x1a\x18\x14\x1e\x18\x1c\x1c\x1a\x1e\x1c\x1e\x1e\x1e\x1e\x1c\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e"
                                        : (u8*)"\x00\x11\x1c\x16\x10\x16\x1c\x1a\x1a\x18\x1c\x18\x1c\x16\x18\x18\x1e\x1c\x1c\x1a\x1c\x1e\x18\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e";
        return (i32)t[ver];
        }
    static i32 blocks(i32 ver, i32 ecl)
        {
        u8* t = ecl == (i32)UX_QR_L ? (u8*)"\x00\x01\x01\x01\x01\x01\x02\x02\x02\x02\x04\x04\x04\x04\x04\x06\x06\x06\x06\x07\x08\x08\x09\x09\x0a\x0c\x0c\x0c\x0d\x0e\x0f\x10\x11\x12\x13\x13\x14\x15\x16\x18\x19"
                : ecl == (i32)UX_QR_M ? (u8*)"\x00\x01\x01\x01\x02\x02\x04\x04\x04\x05\x05\x05\x08\x09\x09\x0a\x0a\x0b\x0d\x0e\x10\x11\x11\x12\x14\x15\x17\x19\x1a\x1c\x1d\x1f\x21\x23\x25\x26\x28\x2b\x2d\x2f\x31"
                : ecl == (i32)UX_QR_Q ? (u8*)"\x00\x01\x01\x02\x02\x04\x04\x06\x06\x08\x08\x08\x0a\x0c\x10\x0c\x11\x10\x12\x15\x14\x17\x17\x19\x1b\x1d\x22\x22\x23\x26\x28\x2b\x2d\x30\x33\x35\x38\x3b\x3e\x41\x44"
                                        : (u8*)"\x00\x01\x01\x02\x04\x04\x04\x05\x06\x08\x08\x0b\x0b\x10\x10\x12\x10\x13\x15\x19\x19\x19\x22\x1e\x20\x23\x25\x28\x2a\x2d\x30\x33\x36\x39\x3c\x3f\x42\x46\x4a\x4d\x51";
        return (i32)t[ver];
        }

    // ---- error correction ------------------------------------------------------------------
    // The data split into blocks, each followed by its Reed-Solomon codewords, interleaved.
    static u8* withEcc(u8* data, i32 ver, i32 ecl)
        {
        i32 nb = UXQRCode.blocks(ver, ecl);
        i32 ecc = UXQRCode.eccPerBlock(ver, ecl);
        i32 raw = UXQRCode.rawCodewords(ver);
        i32 nShort = nb - raw % nb;
        i32 shortLen = raw / nb; // data + ecc of a short block
        u8* gen = UXQRCode.rsDivisor(ecc);
        u8* blk = (u8*)malloc((u32)(nb * (shortLen + (i32)1)));
        i32 at = (i32)0;
        for (i32 b = (i32)0; b < nb; b = b + (i32)1)
            {
            i32 dl = shortLen - ecc + (b < nShort ? (i32)0 : (i32)1);
            u8* row = &blk[b * (shortLen + (i32)1)];
            for (i32 i = (i32)0; i < dl; i = i + (i32)1)
                {
                row[i] = data[at + i];
                }
            // the remainder, after the short blocks' padding position
            u8* rem = UXQRCode.rsRemainder(&data[at], dl, gen, ecc);
            i32 base = shortLen - ecc + (i32)1; // ecc starts at the same column in every block
            if (b < nShort)
                {
                row[shortLen - ecc] = (u8)0; // the gap a short block has
                }
            for (i32 i = (i32)0; i < ecc; i = i + (i32)1)
                {
                row[base + i] = rem[i];
                }
            free((pointer)rem);
            at = at + dl;
            }
        u8* out = (u8*)malloc((u32)raw);
        i32 o = (i32)0;
        for (i32 i = (i32)0; i <= shortLen; i = i + (i32)1)
            {
            for (i32 b = (i32)0; b < nb; b = b + (i32)1)
                {
                if (i != shortLen - ecc || b >= nShort)
                    {
                    out[o] = blk[b * (shortLen + (i32)1) + i];
                    o = o + (i32)1;
                    }
                }
            }
        free((pointer)blk);
        free((pointer)gen);
        return out;
        }
    static u8 gfMul(u8 x, u8 y)
        {
        i32 z = (i32)0;
        for (i32 i = (i32)7; i >= (i32)0; i = i - (i32)1)
            {
            z = (z << (i32)1) ^ ((z >> (i32)7) * (i32)$11D);
            z = z ^ ((((i32)y >> i) & (i32)1) * (i32)x);
            }
        return (u8)z;
        }
    static u8* rsDivisor(i32 degree)
        {
        u8* r = (u8*)malloc((u32)degree);
        for (i32 i = (i32)0; i < degree; i = i + (i32)1)
            {
            r[i] = (u8)0;
            }
        r[degree - (i32)1] = (u8)1;
        u8 root = (u8)1;
        for (i32 i = (i32)0; i < degree; i = i + (i32)1)
            {
            for (i32 j = (i32)0; j < degree; j = j + (i32)1)
                {
                r[j] = UXQRCode.gfMul(r[j], root);
                if (j + (i32)1 < degree)
                    {
                    r[j] = r[j] ^ r[j + (i32)1];
                    }
                }
            root = UXQRCode.gfMul(root, (u8)2);
            }
        return r;
        }
    static u8* rsRemainder(u8* data, i32 n, u8* div, i32 degree)
        {
        u8* r = (u8*)malloc((u32)degree);
        for (i32 i = (i32)0; i < degree; i = i + (i32)1)
            {
            r[i] = (u8)0;
            }
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            u8 f = data[i] ^ r[0];
            for (i32 j = (i32)0; j + (i32)1 < degree; j = j + (i32)1)
                {
                r[j] = r[j + (i32)1];
                }
            r[degree - (i32)1] = (u8)0;
            for (i32 j = (i32)0; j < degree; j = j + (i32)1)
                {
                r[j] = r[j] ^ UXQRCode.gfMul(div[j], f);
                }
            }
        return r;
        }
    static i32 put(u8* bits, i32 at, i32 v, i32 n)
        {
        for (i32 i = n - (i32)1; i >= (i32)0; i = i - (i32)1)
            {
            bits[at] = (u8)((v >> i) & (i32)1);
            at = at + (i32)1;
            }
        return at;
        }

    // ---- the modules -----------------------------------------------------------------------
    void setFn(i32 x, i32 y, bool d)
        {
        mods[y * size + x] = d ? (u8)1 : (u8)0;
        isFn[y * size + x] = (u8)1;
        }
    void drawFunctionPatterns(void)
        {
        for (i32 i = (i32)0; i < size; i = i + (i32)1)
            {
            self.setFn((i32)6, i, i % (i32)2 == (i32)0); // timing
            self.setFn(i, (i32)6, i % (i32)2 == (i32)0);
            }
        self.finder((i32)3, (i32)3);
        self.finder(size - (i32)4, (i32)3);
        self.finder((i32)3, size - (i32)4);
        // alignment patterns
        if (version > (i32)1)
            {
            i32 na = version / (i32)7 + (i32)2;
            i32 step = version == (i32)32 ? (i32)26 : ((version * (i32)4 + na * (i32)2 + (i32)1) / (na * (i32)2 - (i32)2)) * (i32)2;
            i32* pos = new i32[(u32)na];
            pos[0] = (i32)6;
            i32 p = size - (i32)7;
            for (i32 i = na - (i32)1; i >= (i32)1; i = i - (i32)1)
                {
                pos[i] = p;
                p = p - step;
                }
            for (i32 i = (i32)0; i < na; i = i + (i32)1)
                {
                for (i32 j = (i32)0; j < na; j = j + (i32)1)
                    {
                    if ((i == (i32)0 && j == (i32)0) || (i == (i32)0 && j == na - (i32)1) || (i == na - (i32)1 && j == (i32)0))
                        {
                        continue;
                        }
                    for (i32 dy = (i32)-2; dy <= (i32)2; dy = dy + (i32)1)
                        {
                        for (i32 dx = (i32)-2; dx <= (i32)2; dx = dx + (i32)1)
                            {
                            i32 dd = dx < (i32)0 ? (i32)0 - dx : dx;
                            i32 ee = dy < (i32)0 ? (i32)0 - dy : dy;
                            self.setFn(pos[i] + dx, pos[j] + dy, (dd > ee ? dd : ee) != (i32)1);
                            }
                        }
                    }
                }
            }
        self.drawFormat((i32)0); // reserves the format areas
        // version information (7 and up)
        if (version >= (i32)7)
            {
            i32 rem = version;
            for (i32 i = (i32)0; i < (i32)12; i = i + (i32)1)
                {
                rem = (rem << (i32)1) ^ ((rem >> (i32)11) * (i32)$1F25);
                }
            i32 bits = (version << (i32)12) | rem;
            for (i32 i = (i32)0; i < (i32)18; i = i + (i32)1)
                {
                bool bit = ((bits >> i) & (i32)1) != (i32)0;
                i32 a = size - (i32)11 + i % (i32)3;
                i32 b = i / (i32)3;
                self.setFn(a, b, bit);
                self.setFn(b, a, bit);
                }
            }
        }
    void finder(i32 cx, i32 cy)
        {
        for (i32 dy = (i32)-4; dy <= (i32)4; dy = dy + (i32)1)
            {
            for (i32 dx = (i32)-4; dx <= (i32)4; dx = dx + (i32)1)
                {
                i32 x = cx + dx;
                i32 y = cy + dy;
                if (x < (i32)0 || y < (i32)0 || x >= size || y >= size)
                    {
                    continue;
                    }
                i32 dd = dx < (i32)0 ? (i32)0 - dx : dx;
                i32 ee = dy < (i32)0 ? (i32)0 - dy : dy;
                i32 dist = dd > ee ? dd : ee;
                self.setFn(x, y, dist != (i32)2 && dist != (i32)4);
                }
            }
        }
    void drawFormat(i32 m)
        {
        // level bits: L 01, M 00, Q 11, H 10
        i32 lb = ecl == (i32)UX_QR_L ? (i32)1 : (ecl == (i32)UX_QR_M ? (i32)0 : (ecl == (i32)UX_QR_Q ? (i32)3 : (i32)2));
        i32 data = (lb << (i32)3) | m;
        i32 rem = data;
        for (i32 i = (i32)0; i < (i32)10; i = i + (i32)1)
            {
            rem = (rem << (i32)1) ^ ((rem >> (i32)9) * (i32)$537);
            }
        i32 bits = ((data << (i32)10) | rem) ^ (i32)$5412;
        for (i32 i = (i32)0; i <= (i32)5; i = i + (i32)1)
            {
            self.setFn((i32)8, i, ((bits >> i) & (i32)1) != (i32)0);
            }
        self.setFn((i32)8, (i32)7, ((bits >> (i32)6) & (i32)1) != (i32)0);
        self.setFn((i32)8, (i32)8, ((bits >> (i32)7) & (i32)1) != (i32)0);
        self.setFn((i32)7, (i32)8, ((bits >> (i32)8) & (i32)1) != (i32)0);
        for (i32 i = (i32)9; i < (i32)15; i = i + (i32)1)
            {
            self.setFn((i32)14 - i, (i32)8, ((bits >> i) & (i32)1) != (i32)0);
            }
        for (i32 i = (i32)0; i < (i32)8; i = i + (i32)1)
            {
            self.setFn(size - (i32)1 - i, (i32)8, ((bits >> i) & (i32)1) != (i32)0);
            }
        for (i32 i = (i32)8; i < (i32)15; i = i + (i32)1)
            {
            self.setFn((i32)8, size - (i32)15 + i, ((bits >> i) & (i32)1) != (i32)0);
            }
        self.setFn((i32)8, size - (i32)8, true); // the dark module
        }
    // The codewords in the zigzag, two columns at a time from the right, skipping the timing column.
    void drawCodewords(u8* cw, i32 n)
        {
        i32 i = (i32)0;
        i32 right = size - (i32)1;
        while (right >= (i32)1)
            {
            if (right == (i32)6)
                {
                right = (i32)5;
                }
            for (i32 vert = (i32)0; vert < size; vert = vert + (i32)1)
                {
                for (i32 j = (i32)0; j < (i32)2; j = j + (i32)1)
                    {
                    i32 x = right - j;
                    bool upward = ((right + (i32)1) & (i32)2) == (i32)0;
                    i32 y = upward ? size - (i32)1 - vert : vert;
                    if (isFn[y * size + x] == (u8)0 && i < n * (i32)8)
                        {
                        mods[y * size + x] = (u8)(((i32)cw[i >> (i32)3] >> ((i32)7 - (i & (i32)7))) & (i32)1);
                        i = i + (i32)1;
                        }
                    }
                }
            right = right - (i32)2;
            }
        }
    void applyMask(i32 m)
        {
        for (i32 y = (i32)0; y < size; y = y + (i32)1)
            {
            for (i32 x = (i32)0; x < size; x = x + (i32)1)
                {
                bool inv = false;
                if (m == (i32)0) { inv = (x + y) % (i32)2 == (i32)0; }
                else if (m == (i32)1) { inv = y % (i32)2 == (i32)0; }
                else if (m == (i32)2) { inv = x % (i32)3 == (i32)0; }
                else if (m == (i32)3) { inv = (x + y) % (i32)3 == (i32)0; }
                else if (m == (i32)4) { inv = (x / (i32)3 + y / (i32)2) % (i32)2 == (i32)0; }
                else if (m == (i32)5) { inv = x * y % (i32)2 + x * y % (i32)3 == (i32)0; }
                else if (m == (i32)6) { inv = (x * y % (i32)2 + x * y % (i32)3) % (i32)2 == (i32)0; }
                else { inv = ((x + y) % (i32)2 + x * y % (i32)3) % (i32)2 == (i32)0; }
                if (inv && isFn[y * size + x] == (u8)0)
                    {
                    mods[y * size + x] = mods[y * size + x] ^ (u8)1;
                    }
                }
            }
        }
    // The standard's penalty: runs, 2x2 blocks, finder-like patterns, and the dark/light balance.
    i32 penalty(void)
        {
        i32 p = (i32)0;
        for (i32 pass = (i32)0; pass < (i32)2; pass = pass + (i32)1)
            {
            for (i32 a = (i32)0; a < size; a = a + (i32)1)
                {
                i32 run = (i32)0;
                u8 last = (u8)2;
                i32 hist = (i32)0; // the last 11 modules as bits, for the finder-like pattern
                for (i32 b = (i32)0; b < size; b = b + (i32)1)
                    {
                    u8 c = pass == (i32)0 ? mods[a * size + b] : mods[b * size + a];
                    if (c == last)
                        {
                        run = run + (i32)1;
                        if (run == (i32)5)
                            {
                            p = p + (i32)3;
                            }
                        else if (run > (i32)5)
                            {
                            p = p + (i32)1;
                            }
                        }
                    else
                        {
                        run = (i32)1;
                        last = c;
                        }
                    hist = ((hist << (i32)1) | (i32)c) & (i32)$7FF;
                    if (b >= (i32)10 && (hist == (i32)$05D || hist == (i32)$5D0))
                        {
                        p = p + (i32)40;
                        }
                    }
                }
            }
        i32 darkN = (i32)0;
        for (i32 y = (i32)0; y < size; y = y + (i32)1)
            {
            for (i32 x = (i32)0; x < size; x = x + (i32)1)
                {
                u8 c = mods[y * size + x];
                darkN = darkN + (i32)c;
                if (x + (i32)1 < size && y + (i32)1 < size && c == mods[y * size + x + (i32)1] && c == mods[(y + (i32)1) * size + x] &&
                    c == mods[(y + (i32)1) * size + x + (i32)1])
                    {
                    p = p + (i32)3;
                    }
                }
            }
        i32 total = size * size;
        i32 dev = darkN * (i32)20 - total * (i32)10;
        dev = dev < (i32)0 ? (i32)0 - dev : dev;
        p = p + ((dev + total - (i32)1) / total - (i32)1) * (i32)10;
        return p;
        }
    }
