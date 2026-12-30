// test_saver_view.m — the harness for the macOS .saver bridge (run_saver.sh): an ObjC program that
// starts the bridge app (test_saver_bridge.xc), loads the .saver bundle built by
// tools/build_saver.sh, instantiates its ScreenSaverView (UXSaverView.m) and renders its drawRect
// into bitmaps, checking what the view shows through the frames the app sends.  The paths come in
// the environment (so the gate can ship the directory to another Mac):
//
//   UX_SAVER_APP=<test_saver_bridge> UX_SAVER_BUNDLE=<out.saver> [UX_SAVER_IDENT=uxtest] test_saver_view
//
// black before the app runs; the probe picture once it serves; a moving bar (frames differ); the
// requested pixel size (the app's SIZE log; bounds x backing scale in a window); resize; the app
// going away (black); the app coming back (the picture again).  Never launches the system's screen
// saver: the system's real host is exercised only by installing ~/Library/Screen Savers by hand.
#import <Cocoa/Cocoa.h>
#import <ScreenSaver/ScreenSaver.h>
#include <pwd.h>
#include <unistd.h>
#include <stdio.h>

static int gChecks = 0;
static int gFails = 0;
static void ck(BOOL ok, NSString* what)
    {
    gChecks++;
    if (!ok)
        gFails++;
    printf("  %s %s\n", ok ? "ok  " : "FAIL", [what UTF8String]);
    fflush(stdout);
    }
static BOOL near3(NSBitmapImageRep* rep, int x, int y, int r, int g, int b, int tol)
    {
    NSInteger w = [rep pixelsWide], h = [rep pixelsHigh];
    if (x < 0 || y < 0 || x >= w || y >= h)
        return NO;
    const unsigned char* p = [rep bitmapData] + y * [rep bytesPerRow] + x * 4;
    int d = abs((int)p[0] - r) + abs((int)p[1] - g) + abs((int)p[2] - b);
    return d <= tol * 3;
    }
static BOOL nearBlack(NSBitmapImageRep* rep, int x, int y)
    {
    return near3(rep, x, y, 0, 0, 0, 30);
    }
static const unsigned char* pxAt(NSBitmapImageRep* rep, int x, int y)
    {
    NSInteger w = [rep pixelsWide], h = [rep pixelsHigh];
    if (x < 0 || y < 0 || x >= w || y >= h)
        return NULL;
    return [rep bitmapData] + y * [rep bytesPerRow] + x * 4;
    }
static void descPixel(NSBitmapImageRep* rep, int x, int y, char* out, size_t cap)
    {
    const unsigned char* p = pxAt(rep, x, y);
    if (!p)
        snprintf(out, cap, "(%d,%d) out of bounds", x, y);
    else
        snprintf(out, cap, "(%d,%d)=(%d,%d,%d)", x, y, p[0], p[1], p[2]);
    }
/* The view drawn into a w x h bitmap (top-left pixel (0,0)). */
static NSBitmapImageRep* renderView(NSView* v)
    {
    NSRect b = [v bounds];
    int w = (int)NSWidth(b), h = (int)NSHeight(b);
    if (w <= 0 || h <= 0)
        return nil;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:w * 4 bitsPerPixel:32];
    if (!rep)
        return nil;
    memset([rep bitmapData], 0, (size_t)w * (size_t)h * 4);
    NSGraphicsContext* ctx = nil;
    if ([v isFlipped])
        {
        NSGraphicsContext* base = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        CGContextRef cg = [base CGContext];
        CGContextTranslateCTM(cg, 0, h);
        CGContextScaleCTM(cg, 1, -1);
        ctx = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:YES];
        }
    else
        {
        ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        }
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    [v drawRect:b];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
    }
/* Where the 4-pixel black bar is on row y: its first x and its width (0 when none). */
static void barRow(NSBitmapImageRep* rep, int y, int* start, int* len)
    {
    NSInteger w = [rep pixelsWide];
    *start = -1;
    *len = 0;
    for (int x = 0; x < w; x++)
        {
        if (nearBlack(rep, x, y))
            {
            if (*start < 0)
                {
                *start = x;
                *len = 1;
                }
            else if (x == *start + *len)
                *len += 1;
            }
        }
    }
static BOOL pumpUntil(double secs, BOOL (^pred)(void))
    {
    NSDate* end = [NSDate dateWithTimeIntervalSinceNow:secs];
    while ([end timeIntervalSinceNow] > 0)
        {
        @autoreleasepool
            {
            if (pred())
                return YES;
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
            }
        }
    return pred();
    }

int main(int argc, char** argv)
    {
    @autoreleasepool
        {
        setvbuf(stdout, NULL, _IONBF, 0);
        (void)argc;
        (void)argv;
        const char* eApp = getenv("UX_SAVER_APP");
        const char* eBundle = getenv("UX_SAVER_BUNDLE");
        const char* eIdent = getenv("UX_SAVER_IDENT");
        if (!eApp || !eBundle)
            {
            fprintf(stderr, "usage: UX_SAVER_APP=<app-binary> UX_SAVER_BUNDLE=<out.saver> [UX_SAVER_IDENT=uxtest] test_saver_view\n");
            return 2;
            }
        NSString* appBin = [NSString stringWithUTF8String:eApp];
        NSString* saverPath = [NSString stringWithUTF8String:eBundle];
        NSString* ident = eIdent && eIdent[0] ? [NSString stringWithUTF8String:eIdent] : @"uxtest";
        [NSApplication sharedApplication];
        NSString* home = nil;
        struct passwd* pw = getpwuid(getuid());
        if (pw && pw->pw_dir)
            home = [NSString stringWithUTF8String:pw->pw_dir];
        if (!home)
            home = NSHomeDirectory();
        NSString* bridgePath = [NSString stringWithFormat:@"%@/Library/Application Support/UXKit/ScreenSaver/%@.bridge", home, ident];
        NSString* logPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"uxsaver-%d.log", (int)getpid()]];
        [[NSFileManager defaultManager] removeItemAtPath:bridgePath error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:logPath error:nil];

        __block NSTask* app = nil;
        NSTask* (^launchApp)(void) = ^NSTask* {
            NSTask* t = [[NSTask alloc] init];
            t.launchPath = appBin;
            t.arguments = @[ident];
            if (![[NSFileManager defaultManager] fileExistsAtPath:logPath])
                [[NSFileManager defaultManager] createFileAtPath:logPath contents:nil attributes:nil];
            NSFileHandle* fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
            [fh seekToEndOfFile];
            t.standardOutput = fh;
            t.standardError = fh;
            [t launch];
            return t;
        };
        NSString* (^appLog)(void) = ^NSString* {
            return [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
        };
        void (^stopApp)(void) = ^{
            if (app && [app isRunning])
                {
                [app terminate];
                [app waitUntilExit];
                }
            app = nil;
        };

        // ---- the bundle and its view -------------------------------------------------------
        NSBundle* bundle = [NSBundle bundleWithPath:saverPath];
        ck(bundle != nil, [NSString stringWithFormat:@"load the bundle %@", saverPath]);
        NSError* err = nil;
        BOOL loaded = bundle && [bundle loadAndReturnError:&err];
        ck(loaded, [NSString stringWithFormat:@"bundle executable loads (%@)", err ? [err localizedDescription] : @"ok"]);
        if (!loaded)
            {
            printf("FAIL: %d check(s)\n", gFails);
            return 1;
            }
        Class pc = [bundle principalClass];
        ck(pc != Nil && [pc isSubclassOfClass:[ScreenSaverView class]], @"principal class is a ScreenSaverView");
        NSString* bid = [bundle objectForInfoDictionaryKey:@"UXSaverBridge"];
        ck([bid isEqualToString:ident], [NSString stringWithFormat:@"Info.plist UXSaverBridge is %@ (%@)", ident, bid]);
        ScreenSaverView* v = nil;
        if (pc != Nil)
            v = [[pc alloc] initWithFrame:NSMakeRect(0, 0, 320, 200) isPreview:NO];
        ck([v isKindOfClass:[ScreenSaverView class]], @"the view is a ScreenSaverView");
        if (!v)
            {
            printf("FAIL: %d check(s)\n", gFails);
            return 1;
            }
        printf("  view isFlipped=%d animationTimeInterval=%.3f\n", (int)[v isFlipped], (double)[v animationTimeInterval]);
        ck(fabs([v animationTimeInterval] - 0.05) < 0.001, @"animationTimeInterval is 1/20 s");
        ck(![v hasConfigureSheet], @"hasConfigureSheet is NO");

        // ---- with no app running: black ----------------------------------------------------
        [v animateOneFrame];
        NSBitmapImageRep* rep = renderView(v);
        ck(rep != nil && nearBlack(rep, 4, 4) && nearBlack(rep, 160, 100) && nearBlack(rep, 316, 196),
           @"black before the app runs");

        // ---- the app runs: the probe picture -----------------------------------------------
        app = launchApp();
        BOOL up = pumpUntil(10.0, ^BOOL {
            NSString* s = [NSString stringWithContentsOfFile:bridgePath encoding:NSUTF8StringEncoding error:nil];
            return s && [s length] > 0;
        });
        ck(up, [NSString stringWithFormat:@"the app writes the bridge file (%@)", bridgePath]);
        NSString* bridgeText = [NSString stringWithContentsOfFile:bridgePath encoding:NSUTF8StringEncoding error:nil];
        printf("  bridge file: %s\n", bridgeText ? [[bridgeText stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]] UTF8String] : "(none)");
        ck([bridgeText hasPrefix:@"127.0.0.1:"], @"the bridge file names a loopback address");
        BOOL got = pumpUntil(10.0, ^BOOL {
            @autoreleasepool
                {
                [v animateOneFrame];
                NSBitmapImageRep* r = renderView(v);
                return r && near3(r, 4, 4, 250, 10, 10, 24);
                }
        });
        ck(got, @"the view shows the app's frame (top-left red)");
        rep = renderView(v);
        char d[64];
        descPixel(rep, 4, 4, d, sizeof d);
        ck(near3(rep, 4, 4, 250, 10, 10, 24), [NSString stringWithFormat:@"top-left 8x8 red %s", d]);
        descPixel(rep, 316, 196, d, sizeof d);
        ck(near3(rep, 316, 196, 10, 20, 250, 24), [NSString stringWithFormat:@"bottom-right 8x8 blue %s", d]);
        descPixel(rep, 84, 100, d, sizeof d);
        ck(near3(rep, 84, 100, 250, 10, 200, 24), [NSString stringWithFormat:@"centre magenta %s", d]);
        descPixel(rep, 40, 25, d, sizeof d);
        ck(near3(rep, 40, 25, 10, 200, 30, 24), [NSString stringWithFormat:@"ground green %s", d]);
        int bx = -1, bl = 0;
        barRow(rep, 10, &bx, &bl);
        printf("  bar at x=%d width=%d\n", bx, bl);
        ck(bl == 4 && bx >= 160 && bx <= 316, @"a 4-pixel bar in the right half (the frame is 320x200 pixels)");
        ck([appLog() rangeOfString:@"SIZE 320 200"].location != NSNotFound, @"the app rendered at 320x200 (its SIZE log)");
        // animation: the next frame's bar is somewhere else
        [v animateOneFrame];
        BOOL moved = pumpUntil(5.0, ^BOOL {
            @autoreleasepool
                {
                NSBitmapImageRep* r = renderView(v);
                int s2 = -1, l2 = 0;
                if (!r || !near3(r, 4, 4, 250, 10, 10, 24))
                    return NO;
                barRow(r, 10, &s2, &l2);
                return l2 == 4 && s2 != bx;
                }
        });
        ck(moved, @"the next frame moves the bar (frames differ)");

        // ---- resize: the view asks at the new pixel size -----------------------------------
        [v setFrameSize:NSMakeSize(400, 300)];
        BOOL resized = pumpUntil(8.0, ^BOOL {
            @autoreleasepool
                {
                [v animateOneFrame];
                NSBitmapImageRep* r = renderView(v);
                if (!r || !near3(r, 4, 4, 250, 10, 10, 24) || !near3(r, 396, 296, 10, 20, 250, 24))
                    return NO;
                int s2 = -1, l2 = 0;
                barRow(r, 10, &s2, &l2);
                /* a new 400x300 frame has the bar 4 pixels wide in the right half; a stretched
                   old 320x200 frame shows it wider */
                return l2 == 4 && s2 >= 200 && s2 <= 392
                    && [appLog() rangeOfString:@"SIZE 400 300"].location != NSNotFound;
                }
        });
        ck(resized, @"after the resize the view shows a new frame at 400x300 (4-pixel bar, SIZE log)");
        rep = renderView(v);
        descPixel(rep, 396, 296, d, sizeof d);
        ck(near3(rep, 396, 296, 10, 20, 250, 24), [NSString stringWithFormat:@"400x300 bottom-right blue %s", d]);
        descPixel(rep, 104, 150, d, sizeof d);
        ck(near3(rep, 104, 150, 250, 10, 200, 24), [NSString stringWithFormat:@"400x300 centre magenta %s", d]);
        descPixel(rep, 50, 37, d, sizeof d);
        ck(near3(rep, 50, 37, 10, 200, 30, 24), [NSString stringWithFormat:@"400x300 ground green %s", d]);
        ck([appLog() rangeOfString:@"SIZE 400 300"].location != NSNotFound, @"the app rendered at 400x300 (its SIZE log)");
        // back to 320x200
        [v setFrameSize:NSMakeSize(320, 200)];

        // ---- in a window: the pixel size follows the backing scale -------------------------
        NSWindow* win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200)
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        win.releasedWhenClosed = NO;
        CGFloat scale = 1.0;
        if (win)
            {
            [win setContentView:v];
            /* place the (unshown) window on a Retina screen if there is one, so the scale is 2 */
            NSScreen* hi = nil;
            for (NSScreen* s in [NSScreen screens])
                {
                if (!hi || [s backingScaleFactor] > [hi backingScaleFactor])
                    hi = s;
                }
            if (hi)
                [win setFrameOrigin:NSMakePoint(NSMinX([hi frame]) + 50, NSMinY([hi frame]) + 50)];
            scale = [win backingScaleFactor];
            if (scale < 1.0)
                scale = 1.0;
            printf("  window backingScaleFactor=%.0f\n", (double)scale);
            }
        if (win && scale > 1.0)
            {
            NSString* want = [NSString stringWithFormat:@"SIZE %d %d", (int)(320 * scale), (int)(200 * scale)];
            /* the pixels arrive at 320*scale wide and are drawn into 320 points: the 8-pixel
               corner blocks cover 8/scale points */
            int rp = (int)(3.0 / scale);
            int bxp = 320 - rp - 1;
            int byp = 200 - rp - 1;
            BOOL scaled = pumpUntil(8.0, ^BOOL {
                @autoreleasepool
                    {
                    [v animateOneFrame];
                    NSBitmapImageRep* r = renderView(v);
                    if (!r)
                        return NO;
                    return near3(r, bxp, byp, 10, 20, 250, 24)
                        && [appLog() rangeOfString:want].location != NSNotFound;
                    }
            });
            ck(scaled, [NSString stringWithFormat:@"in a window the view asks at %@ (bounds x backing scale)", want]);
            rep = renderView(v);
            descPixel(rep, rp, rp, d, sizeof d);
            ck(near3(rep, rp, rp, 250, 10, 10, 24), [NSString stringWithFormat:@"windowed top-left red %s", d]);
            descPixel(rep, bxp, byp, d, sizeof d);
            ck(near3(rep, bxp, byp, 10, 20, 250, 24), [NSString stringWithFormat:@"windowed bottom-right blue %s", d]);
            descPixel(rep, 40, 25, d, sizeof d);
            ck(near3(rep, 40, 25, 10, 200, 30, 24), [NSString stringWithFormat:@"windowed ground green %s", d]);
            }
        else
            {
            printf("  note: no Retina backing scale here (main screen %.0f); window scale check skipped\n",
                   (double)[[NSScreen mainScreen] backingScaleFactor]);
            }
        if (win)
            {
            NSView* empty = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
            [win setContentView:empty];
            [win close];
            win = nil;
            }
        [v setFrameSize:NSMakeSize(320, 200)];

        // ---- the app goes away: black ------------------------------------------------------
        stopApp();
        [[NSFileManager defaultManager] removeItemAtPath:bridgePath error:nil];
        BOOL wentBlack = pumpUntil(6.0, ^BOOL {
            @autoreleasepool
                {
                [v animateOneFrame];
                NSBitmapImageRep* r = renderView(v);
                return r && nearBlack(r, 4, 4) && nearBlack(r, 160, 100) && nearBlack(r, 316, 196);
                }
        });
        ck(wentBlack, @"when the app ends the view goes black");

        // ---- the app comes back: the picture again ----------------------------------------
        app = launchApp();
        BOOL up2 = pumpUntil(10.0, ^BOOL {
            NSString* s = [NSString stringWithContentsOfFile:bridgePath encoding:NSUTF8StringEncoding error:nil];
            return s && [s length] > 0;
        });
        ck(up2, @"the restarted app writes the bridge file again");
        BOOL back = pumpUntil(12.0, ^BOOL {
            @autoreleasepool
                {
                [v animateOneFrame];
                NSBitmapImageRep* r = renderView(v);
                return r && near3(r, 4, 4, 250, 10, 10, 24) && near3(r, 316, 196, 10, 20, 250, 24);
                }
        });
        ck(back, @"the view reconnects and shows the picture again");
        rep = renderView(v);
        descPixel(rep, 316, 196, d, sizeof d);
        ck(near3(rep, 316, 196, 10, 20, 250, 24), [NSString stringWithFormat:@"reconnected bottom-right blue %s", d]);
        descPixel(rep, 40, 25, d, sizeof d);
        ck(near3(rep, 40, 25, 10, 200, 30, 24), [NSString stringWithFormat:@"reconnected ground green %s", d]);

        stopApp();
        [[NSFileManager defaultManager] removeItemAtPath:bridgePath error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:logPath error:nil];
        printf("%s: %d checks, %d failed (saver view)\n", gFails == 0 ? "PASS" : "FAIL", gChecks, gFails);
        return gFails == 0 ? 0 : 1;
        }
    }
