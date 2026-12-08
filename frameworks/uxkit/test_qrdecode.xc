// test_qrdecode.xc — UXQRDecoder against UXQRCode: module grids straight from the encoder (every level,
// small and large versions, binary and text payloads), grids with modules damaged (corrected), and
// rendered pictures: upright, rotated, in perspective, with noise, light on dark, small; and a picture
// with no code in it.  Each must give back the bytes it was made from.
#import <Stdio.xc>
#import "UXQRCode.xc"
#import "UXQRDecoder.xc"
#import "UXLibc.xc"
#import "Files.xc"
#import "PlatformCore.xc"

i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool sameBytes(Data* d, u8* b, i32 n)
    {
    if (d == (Data*)0 || (i32)d.length() != n)
        {
        return false;
        }
    u8* x = d.bytes();
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        if (x[i] != b[i])
            {
            return false;
            }
        }
    return true;
    }
u32 gSeed = (u32)12345;
bool gChecked = false; // render's ground outside the code's card: a checked pattern (a tiled floor)
i32 rnd(i32 n)
    {
    gSeed = gSeed * (u32)1103515245 + (u32)12345;
    return (i32)((gSeed >> (u32)16) % (u32)n);
    }
f64 sinD(f64 deg) // a sine good enough for a test's rotation (Taylor, after reduction)
    {
    f64 x = deg * (f64)3.14159265358979 / (f64)180;
    f64 r = x;
    f64 term = x;
    for (i32 i = (i32)1; i < (i32)12; i = i + (i32)1)
        {
        term = (f64)0 - term * x * x / (f64)((i32)2 * i * ((i32)2 * i + (i32)1));
        r = r + term;
        }
    return r;
    }
// The code drawn into a w x h grey picture: module (mx, my) of the code (quiet zone 4) at the picture
// point the transform gives; inverse mapped, so each pixel asks which module it shows.  The transform is
// a rotation by deg about the centre, a scale of s pixels a module, and a perspective tilt (0 none).
u8* render(UXQRCode* q, i32 w, i32 h, f64 s, f64 deg, f64 tilt, i32 noise, bool invert)
    {
    u8* g = (u8*)malloc((u32)(w * h));
    f64 sn = sinD(deg);
    f64 cs = sinD(deg + (f64)90);
    f64 full = (f64)(q.size + (i32)8);
    for (i32 y = (i32)0; y < h; y = y + (i32)1)
        {
        for (i32 x = (i32)0; x < w; x = x + (i32)1)
            {
            // to the centre, undo the tilt (a vertical-depth division), undo the rotation, then modules
            f64 px = (f64)x - (f64)w / (f64)2;
            f64 py = (f64)y - (f64)h / (f64)2;
            f64 k = (f64)1 + tilt * py / (f64)h;
            px = px * k;
            py = py * k;
            f64 rx = px * cs + py * sn;
            f64 ry = (f64)0 - px * sn + py * cs;
            f64 u = rx / s + full / (f64)2;
            f64 v = ry / s + full / (f64)2;
            i32 mx = (i32)(u >= (f64)0 ? u : u - (f64)1) - (i32)4;
            i32 my = (i32)(v >= (f64)0 ? v : v - (f64)1) - (i32)4;
            bool dk = q.dark(mx, my);
            if (invert)
                {
                dk = !dk && u >= (f64)0 && v >= (f64)0 && u < full && v < full;
                }
            i32 val = dk ? (i32)35 : (i32)225;
            if (gChecked && (u < (f64)0 || v < (f64)0 || u >= full || v >= full))
                {
                val = ((x / (i32)16 + y / (i32)16) % (i32)2) == (i32)0 ? (i32)120 : (i32)140;
                }
            if (noise > (i32)0)
                {
                val = val + rnd((i32)2 * noise + (i32)1) - noise;
                }
            g[y * w + x] = (u8)(val < (i32)0 ? (i32)0 : (val > (i32)255 ? (i32)255 : val));
            }
        }
    return g;
    }
bool viaPicture(UXQRCode* q, u8* payload, i32 n, i32 w, i32 h, f64 s, f64 deg, f64 tilt, i32 noise, bool invert)
    {
    u8* g = render(q, w, h, s, deg, tilt, noise, invert);
    Data* d = UXQRDecoder.decodeGray(g, w, h);
    free((pointer)g);
    return sameBytes(d, payload, n);
    }
// UX_QR_FILE=<picture> UX_QR_WANT=<text>: the payload of a picture made elsewhere (the gate's other
// generator), checked against the text; instead of the checks below.
bool fromFile(String* path, String* want)
    {
    Data* all = Files.readData(path);
    if (all == (Data*)0 || all.length() < (u32)8)
        {
        return false;
        }
    u8* h = all.bytes();
    i32 w = (i32)h[0] | ((i32)h[1] << 8) | ((i32)h[2] << 16);
    i32 ht = (i32)h[4] | ((i32)h[5] << 8) | ((i32)h[6] << 16);
    if ((i32)all.length() < (i32)8 + w * ht)
        {
        return false;
        }
    Data* got = UXQRDecoder.decodeGray(&h[8], w, ht);
    return sameBytes(got, want.cString(), (i32)want.byteLength());
    }
void main(void)
    {
    String* file = Platform.env(String.withCString((u8*)"UX_QR_FILE"));
    if (file.byteLength() > (u32)0)
        {
        String* want = Platform.env(String.withCString((u8*)"UX_QR_WANT"));
        Stdio.printf("%s\n", fromFile(file, want) ? (u8*)"PASS: read back" : (u8*)"FAIL: not read back");
        return;
        }
    // a pairing payload: 64 binary bytes
    u8 pay[64];
    for (i32 i = (i32)0; i < (i32)64; i = i + (i32)1)
        {
        pay[i] = (u8)((i * (i32)37 + (i32)11) & (i32)255);
        }
    i32 lv[4];
    lv[0] = (i32)UX_QR_L; lv[1] = (i32)UX_QR_M; lv[2] = (i32)UX_QR_Q; lv[3] = (i32)UX_QR_H;
    bool allGrid = true;
    for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
        {
        UXQRCode* q = UXQRCode.encode(&pay[0], (i32)64, lv[k]);
        allGrid = allGrid && sameBytes(UXQRDecoder.decodeModules(q.mods, q.size), &pay[0], (i32)64);
        }
    ck(allGrid, "64 binary bytes, every level, straight from the encoder's grid", (i32)0);
    u8 big[1200];
    for (i32 i = (i32)0; i < (i32)1200; i = i + (i32)1)
        {
        big[i] = (u8)rnd((i32)256);
        }
    UXQRCode* qb = UXQRCode.encode(&big[0], (i32)1200, (i32)UX_QR_M);
    ck(sameBytes(UXQRDecoder.decodeModules(qb.mods, qb.size), &big[0], (i32)1200), "1200 bytes (a large version, many blocks)", qb.version);
    // damage: flip modules that are not function patterns, a few per block's worth
    UXQRCode* qd = UXQRCode.encode(&pay[0], (i32)64, (i32)UX_QR_Q);
    i32 flipped = (i32)0;
    for (i32 i = (i32)0; i < (i32)60 && flipped < (i32)24; i = i + (i32)1)
        {
        i32 at = rnd(qd.size * qd.size);
        if (qd.isFn[at] == (u8)0)
            {
            qd.mods[at] = qd.mods[at] ^ (u8)1;
            flipped = flipped + (i32)1;
            }
        }
    ck(sameBytes(UXQRDecoder.decodeModules(qd.mods, qd.size), &pay[0], (i32)64), "24 modules flipped at Q: corrected", flipped);
    UXQRCode* qt = UXQRCode.encodeText((u8*)"e3pair:v1:6Q2Z9A7B-KX4M-PL8R-TW3E-YH5N", (i32)UX_QR_M);
    ck(sameBytes(UXQRDecoder.decodeModules(qt.mods, qt.size), (u8*)"e3pair:v1:6Q2Z9A7B-KX4M-PL8R-TW3E-YH5N", (i32)38), "a text payload", qt.version);

    // pictures
    UXQRCode* q = UXQRCode.encode(&pay[0], (i32)64, (i32)UX_QR_Q);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)400, (i32)400, (f64)7, (f64)0, (f64)0, (i32)0, false), "a picture, upright, 7 px a module", q.version);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)480, (i32)480, (f64)6, (f64)17, (f64)0, (i32)0, false), "rotated 17 degrees", (i32)17);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)480, (i32)480, (f64)6, (f64)90, (f64)0, (i32)0, false), "rotated a quarter turn", (i32)90);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)480, (i32)480, (f64)6, (f64)200, (f64)0, (i32)0, false), "upside down and a bit", (i32)200);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)480, (i32)480, (f64)6, (f64)8, (f64)0.35, (i32)0, false), "in perspective (tilted away)", (i32)35);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)480, (i32)480, (f64)6, (f64)5, (f64)0, (i32)60, false), "with noise", (i32)60);
    ck(viaPicture(q, &pay[0], (i32)64, (i32)400, (i32)400, (f64)7, (f64)0, (f64)0, (i32)0, true), "light on dark", (i32)0);
    gChecked = true;
    ck(viaPicture(q, &pay[0], (i32)64, (i32)640, (i32)480, (f64)7, (f64)6, (f64)0, (i32)0, false), "on a checked ground (no false finders)", (i32)0);
    gChecked = false;
    ck(viaPicture(q, &pay[0], (i32)64, (i32)180, (i32)180, (f64)3, (f64)0, (f64)0, (i32)0, false), "small: 3 px a module", (i32)3);
    ck(viaPicture(qb, &big[0], (i32)1200, (i32)900, (i32)900, (f64)5, (f64)3, (f64)0, (i32)20, false), "the large version in a picture", qb.version);
    u8* blank = (u8*)malloc((u32)(300 * 300));
    for (i32 i = (i32)0; i < (i32)90000; i = i + (i32)1)
        {
        blank[i] = (u8)(rnd((i32)256));
        }
    ck(UXQRDecoder.decodeGray(blank, (i32)300, (i32)300) == (Data*)0, "no code in the picture: nothing", (i32)0);
    free((pointer)blank);
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: QR codes read back\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
