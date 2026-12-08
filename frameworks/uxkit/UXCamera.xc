// UXCamera.xc — the device's camera as a stream of pictures: what a scanner reads a code from.  One
// camera at a time, the platform's own (AVFoundation, Camera2, the browser's getUserMedia...); the
// user is asked the first time, by the platform.  Frames come as RGBA, a few hundred pixels a side,
// as often as the app takes them: each UX_CAMERA_FRAME event says a new one is ready, and frame()
// takes it.  UXQRScanner is built on it.
#import "UXViewDriver.xc"
#import "UXLibc.xc"

#define UX_CAMERA_BACK 0  // the camera facing away from the user (the one that reads a code)
#define UX_CAMERA_FRONT 1

#define UX_CAMERA_FRAME 1       // a new frame is ready
#define UX_CAMERA_DENIED 2      // the user (or a policy) said no
#define UX_CAMERA_UNAVAILABLE 3 // no camera here, or this platform has none UXKit reaches
#define UX_CAMERA_MAX_BYTES 1228800 // 640 x 480 RGBA: the most a frame takes

callback gCameraEvent void(i32 what);

class UXCamera : Object
    {
    u8* pixels; // the newest frame taken, RGBA
    i32 width;
    i32 height;

    // Start the camera (UX_CAMERA_BACK or _FRONT); each event (UX_CAMERA_*) goes to onEvent.  False
    // where this platform has no camera UXKit reaches: no events follow.
    static bool open(i32 facing, callback onEvent void(i32 what))
        {
        callback f i32(i32 facing) = &gDriver.cameraOpen;
        if (!f)
            {
            return false;
            }
        gCameraEvent = onEvent;
        if (f(facing) == (i32)0)
            {
            gCameraEvent = (callback void(i32 what))0;
            return false;
            }
        return true;
        }
    // Stop it: no more events.
    static void close(void)
        {
        gCameraEvent = (callback void(i32 what))0;
        callback f void(void) = &gDriver.cameraClose;
        if (f)
            {
            f();
            }
        }
    void init(void)
        {
        pixels = (u8*)0;
        width = (i32)0;
        height = (i32)0;
        }
    // Take the newest frame into this object (pixels, width, height): false when there is none new.
    bool takeFrame(void)
        {
        callback f i32(u8* buf, i32 cap, i32* w, i32* h) = &gDriver.cameraFrame;
        if (!f)
            {
            return false;
            }
        if (pixels == (u8*)0)
            {
            pixels = (u8*)malloc((u32)UX_CAMERA_MAX_BYTES);
            }
        i32 w = (i32)0;
        i32 h = (i32)0;
        i32 n = f(pixels, (i32)UX_CAMERA_MAX_BYTES, &w, &h);
        if (n <= (i32)0 || w <= (i32)0 || h <= (i32)0)
            {
            return false;
            }
        width = w;
        height = h;
        return true;
        }
    }

// For a driver: a new frame, or the camera refused (UX_CAMERA_*).
void ux_camera_event(i32 what)
    {
    callback c void(i32 what) = gCameraEvent;
    if (c)
        {
        c(what);
        }
    }
