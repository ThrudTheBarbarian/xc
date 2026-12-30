// UXSaverView.m — the view of a macOS .saver bundle built by tools/build_saver.sh.
//
// The system's screen saver (legacyScreenSaver) loads a .saver bundle in its own sandboxed process:
// it cannot run the app's code, only read files and use the loopback network.  So the bundle's view
// is a client of UXScreenSaverHost.bridge(ident): the running app listens on 127.0.0.1 and writes
// "127.0.0.1:<port>\n" to ~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge; the view's
// worker thread finds that file (the bundle's Info.plist UXSaverBridge key names <ident>), connects,
// and on each -animateOneFrame asks for a frame at the view's pixel size (bounds x backing scale):
// 12 bytes "UXS1", width, height (little-endian u32), and reads back "UXF1", width, height and
// width*height RGBA bytes, row 0 the top (0x0 = black).  The picture is drawn scaled into the
// bounds, black behind it; without the app running, or while it reconnects, the view is black.
//
// Built as a bundle executable (-bundle -fobjc-arc -framework Cocoa -framework ScreenSaver) by
// tools/build_saver.sh, which compiles this one file into Contents/MacOS/UXSaverView; loaded by the
// system's screen saver or by a test harness (test_saver_view.m).
#import <Cocoa/Cocoa.h>
#import <ScreenSaver/ScreenSaver.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>
#include <pwd.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

static const uint32_t kUXSaverMaxPixels = 16384;

@class UXSaverView;

/* The worker thread: keeps the connection to the app and fetches frames when the view asks. */
@interface UXSaverWorker : NSObject
    {
    NSCondition* _cond;
    BOOL _want;
    BOOL _stopped;
    NSString* _ident;
    __weak UXSaverView* _view;
    }
- (instancetype)initWithView:(UXSaverView*)view ident:(NSString*)ident;
- (void)requestFrame;
- (void)stop;
- (void)run;
@end

@interface UXSaverView : ScreenSaverView
    {
    UXSaverWorker* _worker;
    CGImageRef _image;              /* the latest frame (NULL: black), guarded by @synchronized(self) */
    uint32_t _pixW;                 /* the pixel size asked for (atomic) */
    uint32_t _pixH;
    }
- (void)publishImage:(CGImageRef)image;
- (void)setPixelSize:(uint32_t)w height:(uint32_t)h;
- (uint32_t)pixelWidth;
- (uint32_t)pixelHeight;
@end

/* The home directory as the sandboxed process still sees it in getpwuid (NSHomeDirectory is the
 * container there); the view's read-only exception to "/" lets it read the bridge file. */
static NSString* ux_saver_home(void)
    {
    struct passwd* pw = getpwuid(getuid());
    if (pw && pw->pw_dir && pw->pw_dir[0])
        return [NSString stringWithUTF8String:pw->pw_dir];
    return NSHomeDirectory();
    }

/* "127.0.0.1:<port>" from the bridge file: -1 when the file is missing or malformed. */
static int ux_saver_read_bridge(NSString* ident)
    {
    NSString* path = [NSString stringWithFormat:@"%@/Library/Application Support/UXKit/ScreenSaver/%@.bridge", ux_saver_home(), ident];
    NSError* err = nil;
    NSString* s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&err];
    if (!s)
        return -1;
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange colon = [s rangeOfString:@":"];
    if (colon.location == NSNotFound)
        return -1;
    NSString* host = [s substringToIndex:colon.location];
    if (![host isEqualToString:@"127.0.0.1"])
        return -1;
    int port = [[s substringFromIndex:colon.location + 1] intValue];
    if (port <= 0 || port > 65535)
        return -1;
    return port;
    }

static int ux_saver_sendall(int fd, const void* buf, size_t n)
    {
    const unsigned char* p = (const unsigned char*)buf;
    while (n > 0)
        {
        ssize_t k = send(fd, p, n, 0);
        if (k < 0 && errno == EINTR)
            continue;
        if (k <= 0)
            return 0;
        p += k;
        n -= (size_t)k;
        }
    return 1;
    }

static int ux_saver_recvall(int fd, void* buf, size_t n)
    {
    unsigned char* p = (unsigned char*)buf;
    while (n > 0)
        {
        ssize_t k = recv(fd, p, n, 0);
        if (k < 0 && errno == EINTR)
            continue;
        if (k <= 0)
            return 0;
        p += k;
        n -= (size_t)k;
        }
    return 1;
    }

static int ux_saver_connect(const char* host, int port)
    {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0)
        return -1;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    struct timeval tv;
    tv.tv_sec = 2;
    tv.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_port = htons((uint16_t)port);
    inet_pton(AF_INET, host, &a.sin_addr);
    if (connect(fd, (struct sockaddr*)&a, sizeof a) != 0)
        {
        close(fd);
        return -1;
        }
    return fd;
    }

static void ux_saver_free_bytes(void* info, const void* data, size_t size)
    {
    (void)info;
    (void)size;
    free((void*)data);
    }

static uint32_t ux_saver_u32le(const unsigned char* p)
    {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
    }

@implementation UXSaverWorker
- (instancetype)initWithView:(UXSaverView*)view ident:(NSString*)ident
    {
    self = [super init];
    if (self)
        {
        _cond = [[NSCondition alloc] init];
        _view = view;
        _ident = [ident copy];
        }
    return self;
    }
- (void)requestFrame
    {
    [_cond lock];
    _want = YES;
    [_cond signal];
    [_cond unlock];
    }
- (void)stop
    {
    [_cond lock];
    _stopped = YES;
    [_cond signal];
    [_cond unlock];
    }
- (void)ux_dispatchImage:(CGImageRef)image
    {
    if (image)
        CGImageRetain(image); /* the frame outlives the worker's own release until the main thread draws it */
    __weak UXSaverView* v = _view;
    dispatch_async(dispatch_get_main_queue(), ^{
        [v publishImage:image];
        if (image)
            CGImageRelease(image);
    });
    }
- (void)run
    {
    int fd = -1;
    BOOL hadImage = NO;
    for (;;)
        {
        [_cond lock];
        BOOL stopped = _stopped;
        [_cond unlock];
        if (stopped)
            break;
        if (fd < 0)
            {
            if (hadImage)
                {
                hadImage = NO;
                [self ux_dispatchImage:NULL];
                }
            int port = ux_saver_read_bridge(_ident);
            if (port > 0)
                fd = ux_saver_connect("127.0.0.1", port);
            if (fd < 0)
                {
                [_cond lock];
                if (!_stopped)
                    [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
                [_cond unlock];
                continue;
                }
            }
        [_cond lock];
        if (!_stopped && !_want)
            [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        stopped = _stopped;
        BOOL want = _want;
        _want = NO;
        [_cond unlock];
        if (stopped)
            break;
        if (!want)
            continue;
        __weak UXSaverView* v = _view;
        UXSaverView* view = v;
        uint32_t w = view ? [view pixelWidth] : 0;
        uint32_t h = view ? [view pixelHeight] : 0;
        if (w == 0 || h == 0)
            continue;
        unsigned char req[12];
        memcpy(req, "UXS1", 4);
        req[4] = (unsigned char)(w & 255);
        req[5] = (unsigned char)((w >> 8) & 255);
        req[6] = (unsigned char)((w >> 16) & 255);
        req[7] = (unsigned char)((w >> 24) & 255);
        req[8] = (unsigned char)(h & 255);
        req[9] = (unsigned char)((h >> 8) & 255);
        req[10] = (unsigned char)((h >> 16) & 255);
        req[11] = (unsigned char)((h >> 24) & 255);
        unsigned char hd[12];
        if (!ux_saver_sendall(fd, req, 12) || !ux_saver_recvall(fd, hd, 12) || memcmp(hd, "UXF1", 4) != 0)
            {
            close(fd);
            fd = -1;
            continue;
            }
        uint32_t fw = ux_saver_u32le(hd + 4);
        uint32_t fh = ux_saver_u32le(hd + 8);
        if (fw == 0 || fh == 0)
            {
            if (hadImage)
                {
                hadImage = NO;
                [self ux_dispatchImage:NULL];
                }
            continue;
            }
        if (fw > kUXSaverMaxPixels || fh > kUXSaverMaxPixels)
            {
            close(fd);
            fd = -1;
            continue;
            }
        size_t np = (size_t)fw * (size_t)fh;
        unsigned char* px = (unsigned char*)malloc(np * 4);
        if (!px)
            {
            close(fd);
            fd = -1;
            continue;
            }
        if (!ux_saver_recvall(fd, px, np * 4))
            {
            free(px);
            close(fd);
            fd = -1;
            continue;
            }
        CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, px, np * 4, ux_saver_free_bytes);
        if (!dp)
            {
            free(px);
            continue;
            }
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGImageRef im = cs ? CGImageCreate(fw, fh, 8, 32, fw * 4, cs,
            kCGImageAlphaNoneSkipLast | kCGBitmapByteOrderDefault, dp, NULL, false, kCGRenderingIntentDefault) : NULL;
        if (cs)
            CGColorSpaceRelease(cs);
        CGDataProviderRelease(dp); /* the image retains it; the provider frees px */
        if (!im)
            continue;
        hadImage = YES;
        [self ux_dispatchImage:im];
        CGImageRelease(im);
        }
    if (fd >= 0)
        close(fd);
    }
@end

@implementation UXSaverView
+ (BOOL)performGammaFade
    {
    return YES;
    }
- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)isPreview
    {
    self = [super initWithFrame:frame isPreview:isPreview];
    if (self)
        {
        [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [self setAnimationTimeInterval:1.0 / 20.0];
        _pixW = 0;
        _pixH = 0;
        NSString* ident = [[NSBundle bundleForClass:[self class]] objectForInfoDictionaryKey:@"UXSaverBridge"];
        if (![ident isKindOfClass:[NSString class]] || [ident length] == 0)
            ident = nil;
        if (ident)
            {
            _worker = [[UXSaverWorker alloc] initWithView:self ident:ident];
            [NSThread detachNewThreadSelector:@selector(run) toTarget:_worker withObject:nil];
            }
        [self ux_updatePixelSize];
        }
    return self;
    }
- (void)dealloc
    {
    [_worker stop];
    _worker = nil;
    if (_image)
        CGImageRelease(_image);
    }
/* The pixel size asked for: bounds x the window's backing scale (1 without a window). */
- (void)ux_updatePixelSize
    {
    NSRect b = [self bounds];
    CGFloat scale = 1.0;
    NSWindow* win = [self window];
    if (win)
        scale = [win backingScaleFactor];
    if (scale < 1.0)
        scale = 1.0;
    double wd = (double)NSWidth(b) * (double)scale;
    double hd = (double)NSHeight(b) * (double)scale;
    uint32_t w = wd < 1 ? 1 : (wd > kUXSaverMaxPixels ? kUXSaverMaxPixels : (uint32_t)(wd + 0.5));
    uint32_t h = hd < 1 ? 1 : (hd > kUXSaverMaxPixels ? kUXSaverMaxPixels : (uint32_t)(hd + 0.5));
    [self setPixelSize:w height:h];
    }
- (void)setPixelSize:(uint32_t)w height:(uint32_t)h
    {
    @synchronized(self)
        {
        if (_pixW == w && _pixH == h)
            return;
        _pixW = w;
        _pixH = h;
        }
    [_worker requestFrame];
    }
- (uint32_t)pixelWidth
    {
    @synchronized(self)
        {
        return _pixW;
        }
    }
- (uint32_t)pixelHeight
    {
    @synchronized(self)
        {
        return _pixH;
        }
    }
- (void)setFrameSize:(NSSize)newSize
    {
    [super setFrameSize:newSize];
    [self ux_updatePixelSize];
    }
- (void)viewDidMoveToWindow
    {
    [super viewDidMoveToWindow];
    [self ux_updatePixelSize];
    }
- (void)viewDidChangeBackingProperties
    {
    [super viewDidChangeBackingProperties];
    [self ux_updatePixelSize];
    }
- (void)startAnimation
    {
    [super startAnimation];
    [self ux_updatePixelSize];
    [_worker requestFrame];
    }
- (void)animateOneFrame
    {
    [self ux_updatePixelSize];
    [_worker requestFrame];
    }
/* Called on the main thread with the worker's latest frame (NULL: black). */
- (void)publishImage:(CGImageRef)image
    {
    @synchronized(self)
        {
        if (image)
            CGImageRetain(image);
        if (_image)
            CGImageRelease(_image);
        _image = image;
        }
    [self setNeedsDisplay:YES];
    }
- (void)drawRect:(NSRect)rect
    {
    (void)rect;
    NSRect b = [self bounds];
    CGImageRef img = NULL;
    @synchronized(self)
        {
        img = _image;
        if (img)
            CGImageRetain(img);
        }
    [[NSColor blackColor] setFill];
    NSRectFill(b);
    if (img)
        {
        CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
        if (ctx)
            {
            CGContextSaveGState(ctx);
            if ([self isFlipped])
                {
                CGContextTranslateCTM(ctx, 0, NSHeight(b));
                CGContextScaleCTM(ctx, 1, -1);
                }
            CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
            CGContextDrawImage(ctx, NSMakeRect(0, 0, NSWidth(b), NSHeight(b)), img);
            CGContextRestoreGState(ctx);
            }
        CGImageRelease(img);
        }
    }
- (BOOL)hasConfigureSheet
    {
    return NO;
    }
- (NSWindow*)configureSheet
    {
    return nil;
    }
@end
