// UXQRScanner.xc — a view that reads a QR code with the camera: the preview fills it, with a frame
// where to hold the code; the first code read hands its payload (the raw bytes, binary-safe) to the
// owner, and the camera stops.  A pairing screen shows one and waits; the other device shows the code
// (UXQRView).
//
//   UXQRScanner* s = new UXQRScanner();
//   s.setOnScan(&ctl.scanned);     // void scanned(UXQRScanner* s, Data* payload)
//   s.setOnError(&ctl.noCamera);   // void noCamera(UXQRScanner* s, i32 why): UX_CAMERA_DENIED / _UNAVAILABLE
//   ... add it to a window, then s.start();
//
// Each frame is read by UXQRDecoder.  stop() ends it early (the user cancelled, the window closes).
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXCamera.xc"
#import "UXQRDecoder.xc"
#import "UXLibc.xc"

callback gScannerScan void(UXQRScanner* s, Data* payload);
callback gScannerError void(UXQRScanner* s, i32 why);

UXQRScanner* gScanner; // the one scanning (the camera is one at a time)

class UXQRScanner : UXView
    {
    UXCamera* cam;
    u8* shown; // the frame on screen: a copy of the camera's, in a buffer kept for the view's life
    i32 shownW;
    i32 shownH;
    bool running;
    i32 facing;
    i32 frames; // frames read since start (for a test, or a hint after a while with no code)

    void init(void)
        {
        super.init();
        cam = new UXCamera();
        shown = (u8*)0;
        shownW = (i32)0;
        shownH = (i32)0;
        running = false;
        facing = (i32)UX_CAMERA_BACK;
        frames = (i32)0;
        }
    void setOnScan(callback c void(UXQRScanner* s, Data* payload))
        {
        gScannerScan = c;
        }
    void setOnError(callback c void(UXQRScanner* s, i32 why))
        {
        gScannerError = c;
        }
    // UX_CAMERA_BACK (the default) or UX_CAMERA_FRONT; before start.
    void setFacing(i32 f)
        {
        facing = f;
        }
    bool isRunning(void)
        {
        return running;
        }
    i32 framesRead(void)
        {
        return frames;
        }
    // Open the camera and read until a code is found.  False (and the error callback with
    // UX_CAMERA_UNAVAILABLE) where this platform has no camera UXKit reaches.
    bool start(void)
        {
        if (running)
            {
            return true;
            }
        gScanner = self;
        frames = (i32)0;
        running = UXCamera.open(facing, &ux_qrscanner_event);
        if (!running)
            {
            gScanner = (UXQRScanner*)0;
            self.fail((i32)UX_CAMERA_UNAVAILABLE);
            }
        return running;
        }
    void stop(void)
        {
        if (!running)
            {
            return;
            }
        running = false;
        UXCamera.close();
        if (gScanner == self)
            {
            gScanner = (UXQRScanner*)0;
            }
        }
    void fail(i32 why)
        {
        callback c void(UXQRScanner* s, i32 why) = gScannerError;
        if (c)
            {
            c(self, why);
            }
        }
    // A camera event: a frame to read, or the camera refused.
    void cameraEvent(i32 what)
        {
        if (!running)
            {
            return;
            }
        if (what != (i32)UX_CAMERA_FRAME)
            {
            self.stop();
            self.fail(what);
            return;
            }
        if (!cam.takeFrame())
            {
            return;
            }
        frames = frames + (i32)1;
        // on screen: a copy in the view's own buffer, kept for its life (a backend may draw from the
        // buffer it was given; it sees new pixels in the same buffer by their bytes)
        i32 n = cam.width * cam.height * (i32)4;
        if (shown == (u8*)0)
            {
            shown = (u8*)malloc((u32)UX_CAMERA_MAX_BYTES);
            }
        if (n <= (i32)UX_CAMERA_MAX_BYTES)
            {
            ux_copy_bytes((pointer)shown, (pointer)cam.pixels, (u32)n);
            shownW = cam.width;
            shownH = cam.height;
            self.setNeedsDisplay();
            }
        Data* d = UXQRDecoder.decodeRGBA(cam.pixels, cam.width, cam.height);
        if (d == (Data*)0)
            {
            return;
            }
        self.stop();
        callback c void(UXQRScanner* s, Data* payload) = gScannerScan;
        if (c)
            {
            c(self, d);
            }
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)20, (i32)20, (i32)20);
        if (shown != (u8*)0 && shownW > (i32)0 && shownH > (i32)0)
            {
            // the frame filling the view, cropped to its shape (as a camera app shows it)
            i32 sw = shownW;
            i32 sh = shownH;
            i32 sx = (i32)0;
            i32 sy = (i32)0;
            if ((i32)b.w * shownH > (i32)b.h * shownW)
                {
                sh = shownW * (i32)b.h / ((i32)b.w > (i32)0 ? (i32)b.w : (i32)1);
                sy = (shownH - sh) / (i32)2;
                }
            else
                {
                sw = shownH * (i32)b.w / ((i32)b.h > (i32)0 ? (i32)b.h : (i32)1);
                sx = (shownW - sw) / (i32)2;
                }
            g.drawPixels(shown, shownW, shownH, (i32)UXPIX_RGBA, UXGeom.make((i16)sx, (i16)sy, (i16)sw, (i16)sh), b, (i32)255);
            }
        // where to hold the code: four corner marks round a centred square
        i32 side = ((i32)b.w < (i32)b.h ? (i32)b.w : (i32)b.h) * (i32)2 / (i32)3;
        i32 x0 = ((i32)b.w - side) / (i32)2;
        i32 y0 = ((i32)b.h - side) / (i32)2;
        i32 arm = side / (i32)6;
        i32 t = (i32)3;
        for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
            {
            i32 cx = (k & (i32)1) == (i32)0 ? x0 : x0 + side - t;
            i32 cy = (k & (i32)2) == (i32)0 ? y0 : y0 + side - t;
            i32 hx = (k & (i32)1) == (i32)0 ? x0 : x0 + side - arm;
            i32 vy = (k & (i32)2) == (i32)0 ? y0 : y0 + side - arm;
            g.fillRectRGB(UXGeom.make((i16)hx, (i16)cy, (i16)arm, (i16)t), (i32)255, (i32)255, (i32)255);
            g.fillRectRGB(UXGeom.make((i16)cx, (i16)vy, (i16)t, (i16)arm), (i32)255, (i32)255, (i32)255);
            }
        }
    }

void ux_qrscanner_event(i32 what)
    {
    if (gScanner != (UXQRScanner*)0)
        {
        gScanner.cameraEvent(what);
        }
    }
