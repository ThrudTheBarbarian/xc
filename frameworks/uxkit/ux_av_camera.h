/* ux_av_camera.h -- the camera (UXCamera) on AVFoundation, shared by the AppKit and iOS shims, which
 * each wrap these in their own names.  AVFoundation, CoreMedia and CoreVideo are loaded at run time
 * (dlopen, NSClassFromString, dlsym), so no app's link line changes; the headers are for declarations
 * only.  An app that opens the camera needs NSCameraUsageDescription in its Info.plist: without it the
 * system ends the app at the first access.  xcc writes it for an --emit-app bundle given
 * --uses-permission CAMERA="<the reason shown>".
 *
 * The device's video into an AVCaptureVideoDataOutput (BGRA, 640x480 where the camera takes the preset),
 * each frame scaled to at most 640 px a side and turned into RGBA -- upright for a portrait screen on
 * iOS -- on the camera's queue; the
 * toolkit hears of it on the main queue (1), and takes it, the next only after it took that one.
 * The user is asked the first time (the system's prompt); 2 refused, 3 no camera. */
#import <AVFoundation/AVFoundation.h> /* declarations only: the classes are looked up by name */
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

typedef void (*ux_av_camera_event_fn)(int what);
static ux_av_camera_event_fn g_av_cam_event;
static id g_av_cam_session;
static id g_av_cam_delegate;
static dispatch_queue_t g_av_cam_queue;
static unsigned char* g_av_cam_buf;
static int g_av_cam_cap, g_av_cam_w, g_av_cam_h, g_av_cam_facing;
static volatile int g_av_cam_pending;
static volatile int g_av_cam_gen;
static struct
    {
    CVImageBufferRef (*image)(CMSampleBufferRef);
    CVReturn (*lock)(CVPixelBufferRef, CVPixelBufferLockFlags);
    CVReturn (*unlock)(CVPixelBufferRef, CVPixelBufferLockFlags);
    void* (*base)(CVPixelBufferRef);
    size_t (*rowBytes)(CVPixelBufferRef);
    size_t (*width)(CVPixelBufferRef);
    size_t (*height)(CVPixelBufferRef);
    OSType (*format)(CVPixelBufferRef);
    } g_av_cv;

static int ux_av_camera_load(void)
    {
    if (g_av_cv.image)
        return 1;
    void* av = dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY);
    void* cm = dlopen("/System/Library/Frameworks/CoreMedia.framework/CoreMedia", RTLD_LAZY);
    void* cv = dlopen("/System/Library/Frameworks/CoreVideo.framework/CoreVideo", RTLD_LAZY);
    if (!av || !cm || !cv || !NSClassFromString(@"AVCaptureSession"))
        return 0;
    g_av_cv.lock = (CVReturn(*)(CVPixelBufferRef, CVPixelBufferLockFlags))dlsym(cv, "CVPixelBufferLockBaseAddress");
    g_av_cv.unlock = (CVReturn(*)(CVPixelBufferRef, CVPixelBufferLockFlags))dlsym(cv, "CVPixelBufferUnlockBaseAddress");
    g_av_cv.base = (void* (*)(CVPixelBufferRef))dlsym(cv, "CVPixelBufferGetBaseAddress");
    g_av_cv.rowBytes = (size_t(*)(CVPixelBufferRef))dlsym(cv, "CVPixelBufferGetBytesPerRow");
    g_av_cv.width = (size_t(*)(CVPixelBufferRef))dlsym(cv, "CVPixelBufferGetWidth");
    g_av_cv.height = (size_t(*)(CVPixelBufferRef))dlsym(cv, "CVPixelBufferGetHeight");
    g_av_cv.format = (OSType(*)(CVPixelBufferRef))dlsym(cv, "CVPixelBufferGetPixelFormatType");
    CVImageBufferRef (*img)(CMSampleBufferRef) = (CVImageBufferRef(*)(CMSampleBufferRef))dlsym(cm, "CMSampleBufferGetImageBuffer");
    if (!g_av_cv.lock || !g_av_cv.unlock || !g_av_cv.base || !g_av_cv.rowBytes || !g_av_cv.width || !g_av_cv.height
        || !g_av_cv.format || !img)
        return 0;
    g_av_cv.image = img;
    return 1;
    }
static void ux_av_camera_post(int what, int gen)
    {
    dispatch_async(dispatch_get_main_queue(), ^{
        static int told;
        if (getenv("UX_CAMERA_DEBUG") && told < 3)
            {
            told++;
            fprintf(stderr, "camera: on the main queue: event %d, gen %d/%d, hook %s\n", what, gen, g_av_cam_gen,
                    g_av_cam_event ? "set" : "NONE");
            }
        if (gen == g_av_cam_gen && g_av_cam_event)
            g_av_cam_event(what);
    });
    }

@interface UXAvCameraDelegate : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property int gen;
@end
@implementation UXAvCameraDelegate
- (void)captureOutput:(id)output didOutputSampleBuffer:(CMSampleBufferRef)sb fromConnection:(id)connection
    {
    (void)output;
    (void)connection;
    static int told;
    if (getenv("UX_CAMERA_DEBUG") && told < 3)
        {
        told++;
        CVPixelBufferRef q = (CVPixelBufferRef)g_av_cv.image(sb);
        OSType f = q ? g_av_cv.format(q) : 0;
        fprintf(stderr, "camera: a sample, format %c%c%c%c, pending %d, gen %d/%d, hook %s\n", (char)(f >> 24), (char)(f >> 16),
                (char)(f >> 8), (char)f, g_av_cam_pending, self.gen, g_av_cam_gen, g_av_cam_event ? "set" : "NONE");
        }
    if (g_av_cam_pending || self.gen != g_av_cam_gen)
        return;
    CVPixelBufferRef pb = (CVPixelBufferRef)g_av_cv.image(sb);
    if (!pb || g_av_cv.format(pb) != kCVPixelFormatType_32BGRA)
        return;
    g_av_cv.lock(pb, kCVPixelBufferLock_ReadOnly);
    const unsigned char* src = (const unsigned char*)g_av_cv.base(pb);
    int w = (int)g_av_cv.width(pb), h = (int)g_av_cv.height(pb);
    size_t rb = g_av_cv.rowBytes(pb);
#if TARGET_OS_IPHONE
    int turn = 1; /* the sensor is landscape; the screen is held upright */
#else
    int turn = 0;
#endif
    /* every k-th pixel, so the long side is at most 640: a camera may ignore the 640x480 preset (a
     * Mac's FaceTime camera gives 1920x1080), and a few hundred pixels a side read a code well */
    int longest = w > h ? w : h;
    int k = (longest + 639) / 640;
    if (k < 1)
        k = 1;
    int sw = w / k, sh = h / k;
    int ow = turn ? sh : sw, oh = turn ? sw : sh;
    int need = ow * oh * 4;
    if (src && need > 0)
        {
        if (need > g_av_cam_cap)
            {
            free(g_av_cam_buf);
            g_av_cam_buf = (unsigned char*)malloc((size_t)need);
            g_av_cam_cap = g_av_cam_buf ? need : 0;
            }
        if (g_av_cam_buf)
            {
            for (int oy = 0; oy < oh; oy++)
                for (int ox = 0; ox < ow; ox++)
                    {
                    /* turned a quarter clockwise: the output's (ox, oy) is the source's (oy, h-1-ox) */
                    int sx = (turn ? oy : ox) * k, sy = (turn ? sh - 1 - ox : oy) * k;
                    const unsigned char* p = src + (size_t)sy * rb + (size_t)sx * 4;
                    unsigned char* q = g_av_cam_buf + ((size_t)oy * ow + ox) * 4;
                    q[0] = p[2];
                    q[1] = p[1];
                    q[2] = p[0];
                    q[3] = 255;
                    }
            g_av_cam_w = ow;
            g_av_cam_h = oh;
            g_av_cam_pending = 1;
            ux_av_camera_post(1, self.gen);
            }
        }
    g_av_cv.unlock(pb, kCVPixelBufferLock_ReadOnly);
    }
@end

/* The camera facing as asked, else the default one; nil where there is none (a simulator). */
static id ux_av_camera_device(void)
    {
    Class D = NSClassFromString(@"AVCaptureDevice");
    id dev = nil;
#if TARGET_OS_IPHONE
    dev = [D defaultDeviceWithDeviceType:@"AVCaptureDeviceTypeBuiltInWideAngleCamera"
                               mediaType:@"vide"
                                position:(g_av_cam_facing == 1 ? AVCaptureDevicePositionFront : AVCaptureDevicePositionBack)];
#endif
    if (!dev)
        dev = [D defaultDeviceWithMediaType:@"vide"];
    return dev;
    }
static void ux_av_camera_start(int gen)
    {
    id dev = ux_av_camera_device();
    if (!dev)
        {
        ux_av_camera_post(3, gen);
        return;
        }
    NSError* err = nil;
    id input = [NSClassFromString(@"AVCaptureDeviceInput") deviceInputWithDevice:dev error:&err];
    id s = [NSClassFromString(@"AVCaptureSession") new];
    if (!input || !s || ![s canAddInput:input])
        {
        ux_av_camera_post(3, gen);
        return;
        }
    if ([s canSetSessionPreset:@"AVCaptureSessionPreset640x480"])
        [s setSessionPreset:@"AVCaptureSessionPreset640x480"];
    [s addInput:input];
    id out = [NSClassFromString(@"AVCaptureVideoDataOutput") new];
    [out setVideoSettings:@{ @"PixelFormatType" : @(kCVPixelFormatType_32BGRA) }]; /* kCVPixelBufferPixelFormatTypeKey */
    [out setAlwaysDiscardsLateVideoFrames:YES];
    UXAvCameraDelegate* d = [UXAvCameraDelegate new];
    d.gen = gen;
    [out setSampleBufferDelegate:d queue:g_av_cam_queue];
    if (![s canAddOutput:out])
        {
        ux_av_camera_post(3, gen);
        return;
        }
    [s addOutput:out];
    g_av_cam_session = s;
    g_av_cam_delegate = d;
    dispatch_async(g_av_cam_queue, ^{
        [s startRunning];
        if (getenv("UX_CAMERA_DEBUG"))
            fprintf(stderr, "camera: session running %d, outputs %lu, connections %lu\n", (int)[s isRunning],
                    (unsigned long)[[s outputs] count], (unsigned long)[[out connections] count]);
    });
    }
static void ux_av_camera_close(void)
    {
    g_av_cam_gen++;
    id s = g_av_cam_session;
    g_av_cam_session = nil;
    g_av_cam_delegate = nil;
    g_av_cam_pending = 0;
    if (s)
        dispatch_async(g_av_cam_queue, ^{
            [s stopRunning];
        });
    }
/* 1 when it is starting (the answer comes as events); 0 where AVFoundation is not there. */
static int ux_av_camera_open(int facing)
    {
    if (!ux_av_camera_load())
        return 0;
    ux_av_camera_close();
    g_av_cam_facing = facing;
    int gen = ++g_av_cam_gen;
    if (!g_av_cam_queue)
        g_av_cam_queue = dispatch_queue_create("uxkit.camera", DISPATCH_QUEUE_SERIAL);
    if (!ux_av_camera_device())
        {
        ux_av_camera_post(3, gen); /* no camera: nothing to ask the user about */
        return 1;
        }
    Class D = NSClassFromString(@"AVCaptureDevice");
    NSInteger st = [D authorizationStatusForMediaType:@"vide"];
    if (getenv("UX_CAMERA_DEBUG"))
        fprintf(stderr, "camera: device %s, authorization %ld (0 not asked, 2 denied, 3 allowed)\n",
                [[ux_av_camera_device() localizedName] UTF8String], (long)st);
    if (st == AVAuthorizationStatusAuthorized)
        ux_av_camera_start(gen);
    else if (st == AVAuthorizationStatusNotDetermined)
        [D requestAccessForMediaType:@"vide"
                   completionHandler:^(BOOL ok) {
                       if (getenv("UX_CAMERA_DEBUG"))
                           fprintf(stderr, "camera: the person answered %s\n", ok ? "allow" : "deny");
                       dispatch_async(dispatch_get_main_queue(), ^{
                           if (gen != g_av_cam_gen)
                               return;
                           if (ok)
                               ux_av_camera_start(gen);
                           else if (g_av_cam_event)
                               g_av_cam_event(2);
                       });
                   }];
    else
        ux_av_camera_post(2, gen);
    return 1;
    }
/* The newest frame as RGBA into buf (at most cap bytes), its size; its byte count, 0 for none new. */
static int ux_av_camera_frame(unsigned char* buf, int cap, int* w, int* h)
    {
    static int told;
    if (getenv("UX_CAMERA_DEBUG") && told < 3)
        {
        told++;
        fprintf(stderr, "camera: frame asked: pending %d, %dx%d, cap %d, buffer %s\n", g_av_cam_pending, g_av_cam_w, g_av_cam_h, cap,
                g_av_cam_buf ? "yes" : "NONE");
        }
    if (!g_av_cam_pending)
        return 0;
    int n = g_av_cam_w * g_av_cam_h * 4;
    if (n > cap || !g_av_cam_buf)
        {
        g_av_cam_pending = 0;
        return 0;
        }
    memcpy(buf, g_av_cam_buf, (size_t)n);
    *w = g_av_cam_w;
    *h = g_av_cam_h;
    g_av_cam_pending = 0;
    return n;
    }
