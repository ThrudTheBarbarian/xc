// qr_y4m.xc -- a clip for a fake camera (Chrome's --use-file-for-fake-video-capture): 640x480, a few
// frames of a QR code holding 64 binary bytes (i*37+11), turned a little and off centre as a hand holds
// it, in YUV4MPEG2 (4:2:0, grey): UX_QR_Y4M=<out.y4m> qr_y4m.  With UX_QR_RAW=<out> instead, the code
// alone, upright, 12 px a module with its quiet zone, as an 8-byte header (width, height, u32
// little-endian) and a byte a pixel: a poster for the Android emulator's virtual scene.
#import <Stdio.xc>
#import "UXQRCode.xc"
#import "UXLibc.xc"
#import "Files.xc"
#import "PlatformCore.xc"

void main(void)
    {
    String* out = Platform.env(String.withCString((u8*)"UX_QR_Y4M"));
    u8 pay[64];
    for (i32 i = (i32)0; i < (i32)64; i = i + (i32)1)
        {
        pay[i] = (u8)((i * (i32)37 + (i32)11) & (i32)255);
        }
    UXQRCode* q = UXQRCode.encode(&pay[0], (i32)64, (i32)UX_QR_Q);
    String* raw = Platform.env(String.withCString((u8*)"UX_QR_RAW"));
    if (raw.byteLength() > (u32)0)
        {
        i32 side = (q.size + (i32)8) * (i32)12;
        Data* r = Data.withCapacity((u32)(side * side + (i32)8));
        u8 hd[8];
        hd[0] = (u8)(side & (i32)255); hd[1] = (u8)(side >> (i32)8); hd[2] = (u8)0; hd[3] = (u8)0;
        hd[4] = hd[0]; hd[5] = hd[1]; hd[6] = (u8)0; hd[7] = (u8)0;
        r.appendBytes(&hd[0], (u32)8);
        for (i32 y = (i32)0; y < side; y = y + (i32)1)
            {
            for (i32 x = (i32)0; x < side; x = x + (i32)1)
                {
                r.appendByte(q.dark(x / (i32)12 - (i32)4, y / (i32)12 - (i32)4) ? (u8)0 : (u8)255);
                }
            }
        Files.writeData(raw, r);
        return;
        }
    i32 w = (i32)640;
    i32 h = (i32)480;
    Data* d = Data.withCapacity((u32)(w * h * (i32)3 / (i32)2 * (i32)4 + (i32)200));
    u8* hdr = (u8*)"YUV4MPEG2 W640 H480 F10:1 Ip A1:1 C420jpeg\n";
    d.appendBytes(hdr, (u32)43);
    // turned about 6 degrees (cos 0.9945, sin 0.1045), 7 px a module, centred a little right and down
    f64 cs = (f64)0.9945;
    f64 sn = (f64)0.1045;
    f64 px = (f64)7;
    f64 half = (f64)q.size / (f64)2;
    for (i32 f = (i32)0; f < (i32)4; f = f + (i32)1)
        {
        d.appendBytes((u8*)"FRAME\n", (u32)6);
        for (i32 y = (i32)0; y < h; y = y + (i32)1)
            {
            for (i32 x = (i32)0; x < w; x = x + (i32)1)
                {
                f64 dx = (f64)(x - (i32)340);
                f64 dy = (f64)(y - (i32)250);
                f64 u = (dx * cs + dy * sn) / px + half;
                f64 v = ((f64)0 - dx * sn + dy * cs) / px + half;
                i32 mx = (i32)(u >= (f64)0 ? u : u - (f64)1);
                i32 my = (i32)(v >= (f64)0 ? v : v - (f64)1);
                // a grey wall round a white card with the code on it
                bool card = u > (f64)-6 && v > (f64)-6 && u < (f64)q.size + (f64)6 && v < (f64)q.size + (f64)6;
                i32 val = card ? (q.dark(mx, my) ? (i32)40 : (i32)220) : (i32)120 + ((x / (i32)16 + y / (i32)16) % (i32)2) * (i32)20;
                d.appendByte((u8)val);
                }
            }
        for (i32 i = (i32)0; i < w * h / (i32)2; i = i + (i32)1)
            {
            d.appendByte((u8)128);
            }
        }
    Files.writeData(out, d);
    Stdio.printf("wrote %d bytes\n", (i32)d.length());
    }
