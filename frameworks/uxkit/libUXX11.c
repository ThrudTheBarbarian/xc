/* libUXX11.c — the X11 host helper for UXScreenSaverHost: draw the screensaver's view into an
 * X11 window the program does not own (the xscreensaver hack, $XSCREENSAVER_WINDOW), and the
 * window side of the Xvfb test of it.  libUXGtk.c includes this file, so it is built with the
 * GTK library; the test can also compile it on its own.
 *
 * Xlib is loaded with dlopen at the first call (libX11.so.6, then libX11.so), so nothing links
 * -lX11 and the file builds where there is no X11.  The pixels arrive as the u32 0xAARRGGBB the
 * renderer makes (UXImage.px) and go out by XPutImage as 0x00RRGGBB (a 24-bit TrueColor visual,
 * Xvfb's and every desktop's default).
 *
 *   ux_x11_open(win, &w, &h)   watch the window (Expose, ConfigureNotify, DestroyNotify,
 *                              UnmapNotify); the handle is 0 when it cannot be opened
 *   ux_x11_size(hd, &w, &h)    its size now
 *   ux_x11_put(hd, px, w, h)   the whole picture; 0 when the window has gone
 *   ux_x11_next(hd, ms)        0 no event, 1 Expose, 2 ConfigureNotify, 3 destroyed or
 *                              unmapped, 4 a key or button press (a standalone --window-id run)
 *   ux_x11_close(hd)
 *
 * The test helpers make a plain top-level window on a connection of their own (the parent a
 * screensaver host would own), resize, unmap or destroy it, and read one pixel back. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <poll.h>

#define UX_EXPOSE 12
#define UX_CONFIGURE_NOTIFY 22
#define UX_DESTROY_NOTIFY 17
#define UX_UNMAP_NOTIFY 18
#define UX_KEY_PRESS 2
#define UX_BUTTON_PRESS 4
#define UX_EXPOSURE_MASK (1L << 15)
#define UX_STRUCTURE_NOTIFY_MASK (1L << 17)
#define UX_KEY_PRESS_MASK (1L << 0)
#define UX_BUTTON_PRESS_MASK (1L << 2)
#define UX_ZPIXMAP 2

typedef struct UX11Api
    {
    void* lib;
    void* (*open)(const char*);
    int (*close)(void*);
    int (*defaultScreen)(void*);
    void* (*defaultVisual)(void*, int);
    int (*defaultDepth)(void*, int);
    unsigned long (*defaultRootWindow)(void*);
    unsigned long (*createSimpleWindow)(void*, unsigned long, int, int, unsigned, unsigned, unsigned,
                                        unsigned long, unsigned long);
    int (*destroyWindow)(void*, unsigned long);
    int (*mapWindow)(void*, unsigned long);
    int (*unmapWindow)(void*, unsigned long);
    int (*resizeWindow)(void*, unsigned long, unsigned, unsigned);
    int (*storeName)(void*, unsigned long, const char*);
    int (*selectInput)(void*, unsigned long, long);
    int (*getWindowAttributes)(void*, unsigned long, void*);
    void* (*createGC)(void*, unsigned long, unsigned long, void*);
    int (*freeGC)(void*, void*);
    void* (*createImage)(void*, void*, unsigned, int, int, char*, unsigned, unsigned, int, int);
    int (*putImage)(void*, unsigned long, void*, void*, int, int, int, int, unsigned, unsigned);
    void* (*getImage)(void*, unsigned long, int, int, unsigned, unsigned, unsigned long, int);
    unsigned long (*getPixel)(void*, int, int);
    int (*xfree)(void*);
    int (*sync)(void*, int);
    int (*flush)(void*);
    int (*pending)(void*);
    int (*nextEvent)(void*, void*);
    int (*connectionNumber)(void*);
    void* (*setErrorHandler)(void*);
    } UX11Api;

static UX11Api X;
static int x11Tried = 0;
static int x11Err = 0;

static int x11ErrHandler(void* dpy, void* ev)
    {
    (void)dpy;
    (void)ev;
    x11Err = 1;
    return 0;
    }

static int x11Load(void)
    {
    if (x11Tried)
        return X.lib != NULL;
    x11Tried = 1;
    X.lib = dlopen("libX11.so.6", RTLD_LAZY);
    if (!X.lib)
        X.lib = dlopen("libX11.so", RTLD_LAZY);
    if (!X.lib)
        return 0;
#define UX_SYM(field, name) *(void**)(&X.field) = dlsym(X.lib, name); if (!X.field) return 0
    UX_SYM(open, "XOpenDisplay");
    UX_SYM(close, "XCloseDisplay");
    UX_SYM(defaultScreen, "XDefaultScreen");
    UX_SYM(defaultVisual, "XDefaultVisual");
    UX_SYM(defaultDepth, "XDefaultDepth");
    UX_SYM(defaultRootWindow, "XDefaultRootWindow");
    UX_SYM(createSimpleWindow, "XCreateSimpleWindow");
    UX_SYM(destroyWindow, "XDestroyWindow");
    UX_SYM(mapWindow, "XMapWindow");
    UX_SYM(unmapWindow, "XUnmapWindow");
    UX_SYM(resizeWindow, "XResizeWindow");
    UX_SYM(storeName, "XStoreName");
    UX_SYM(selectInput, "XSelectInput");
    UX_SYM(getWindowAttributes, "XGetWindowAttributes");
    UX_SYM(createGC, "XCreateGC");
    UX_SYM(freeGC, "XFreeGC");
    UX_SYM(createImage, "XCreateImage");
    UX_SYM(putImage, "XPutImage");
    UX_SYM(getImage, "XGetImage");
    UX_SYM(getPixel, "XGetPixel");
    UX_SYM(xfree, "XFree");
    UX_SYM(sync, "XSync");
    UX_SYM(flush, "XFlush");
    UX_SYM(pending, "XPending");
    UX_SYM(nextEvent, "XNextEvent");
    UX_SYM(connectionNumber, "XConnectionNumber");
    UX_SYM(setErrorHandler, "XSetErrorHandler");
#undef UX_SYM
    return 1;
    }

typedef struct UX11Win
    {
    void* dpy;
    unsigned long win;
    void* gc;
    void* img;
    unsigned* imgBuf; /* the XImage's pixels, ours: w * h of 0x00RRGGBB */
    int imgW;
    int imgH;
    int depth;
    } UX11Win;

/* The XImage's data pointer: the fifth field (width, height, xoffset, format, data), at the
 * same offset on 32- and 64-bit.  XDestroyImage is a macro, so its two frees are done here. */
static char* x11ImageData(void* img)
    {
    return *(char**)((char*)img + 16);
    }

static void x11FreeImage(void* img)
    {
    if (img)
        {
        char* d = x11ImageData(img);
        if (d)
            X.xfree(d);
        X.xfree(img);
        }
    }

/* Lets go of the picture's XImage: the pixels are ours (imgBuf), the structure Xlib's. */
static void x11DropImage(UX11Win* x)
    {
    if (x->img)
        {
        *(char**)((char*)x->img + 16) = NULL;
        X.xfree(x->img);
        x->img = NULL;
        }
    if (x->imgBuf)
        {
        free(x->imgBuf);
        x->imgBuf = NULL;
        }
    x->imgW = 0;
    x->imgH = 0;
    }

void* ux_x11_open(unsigned long win, int* w, int* h)
    {
    if (!x11Load() || win == 0)
        return NULL;
    void* dpy = X.open(NULL);
    if (!dpy)
        return NULL;
    X.setErrorHandler((void*)x11ErrHandler);
    x11Err = 0;
    X.selectInput(dpy, win, UX_EXPOSURE_MASK | UX_STRUCTURE_NOTIFY_MASK | UX_KEY_PRESS_MASK | UX_BUTTON_PRESS_MASK);
    X.sync(dpy, 0);
    unsigned char attr[256];
    memset(attr, 0, sizeof attr);
    if (x11Err || !X.getWindowAttributes(dpy, win, attr))
        {
        X.close(dpy);
        return NULL;
        }
    UX11Win* x = (UX11Win*)calloc(1, sizeof(UX11Win));
    if (!x)
        {
        X.close(dpy);
        return NULL;
        }
    x->dpy = dpy;
    x->win = win;
    x->depth = ((int*)attr)[5];
    x->gc = X.createGC(dpy, win, 0, NULL);
    x11Err = 0;
    X.sync(dpy, 0);
    if (!x->gc || x11Err)
        {
        X.close(dpy);
        free(x);
        return NULL;
        }
    *w = ((int*)attr)[2];
    *h = ((int*)attr)[3];
    return x;
    }

void ux_x11_size(void* hd, int* w, int* h)
    {
    UX11Win* x = (UX11Win*)hd;
    if (!x)
        return;
    unsigned char attr[256];
    memset(attr, 0, sizeof attr);
    x11Err = 0;
    if (X.getWindowAttributes(x->dpy, x->win, attr) && !x11Err)
        {
        *w = ((int*)attr)[2];
        *h = ((int*)attr)[3];
        }
    }

int ux_x11_put(void* hd, const unsigned* px, int w, int hgt)
    {
    UX11Win* x = (UX11Win*)hd;
    if (!x || w <= 0 || hgt <= 0)
        return 0;
    if (!x->img || x->imgW != w || x->imgH != hgt)
        {
        x11DropImage(x);
        x->imgBuf = (unsigned*)calloc((size_t)w * (size_t)hgt, sizeof(unsigned));
        if (!x->imgBuf)
            return 0;
        int scr = X.defaultScreen(x->dpy);
        x->img = X.createImage(x->dpy, X.defaultVisual(x->dpy, scr), (unsigned)x->depth, UX_ZPIXMAP, 0,
                               (char*)x->imgBuf, (unsigned)w, (unsigned)hgt, 32, 0);
        if (!x->img)
            {
            free(x->imgBuf);
            x->imgBuf = NULL;
            return 0;
            }
        x->imgW = w;
        x->imgH = hgt;
        }
    unsigned* out = x->imgBuf;
    for (int i = 0; i < w * hgt; i++)
        {
        unsigned p = px[i];
        out[i] = ((p >> 16) & 255u) << 16 | ((p >> 8) & 255u) << 8 | (p & 255u);
        }
    x11Err = 0;
    X.putImage(x->dpy, x->win, x->gc, x->img, 0, 0, 0, 0, (unsigned)w, (unsigned)hgt);
    X.sync(x->dpy, 0);
    return x11Err ? 0 : 1;
    }

int ux_x11_next(void* hd, int timeoutMs)
    {
    UX11Win* x = (UX11Win*)hd;
    if (!x)
        return 3;
    char ev[256];
    for (;;)
        {
        if (x11Err)
            {
            x11Err = 0;
            return 3;
            }
        if (X.pending(x->dpy) > 0)
            {
            memset(ev, 0, sizeof ev);
            X.nextEvent(x->dpy, ev);
            int type = ((int*)ev)[0];
            if (type == UX_EXPOSE)
                return 1;
            if (type == UX_CONFIGURE_NOTIFY)
                return 2;
            if (type == UX_DESTROY_NOTIFY || type == UX_UNMAP_NOTIFY)
                return 3;
            if (type == UX_KEY_PRESS || type == UX_BUTTON_PRESS)
                return 4;
            continue;
            }
        if (timeoutMs <= 0)
            return 0;
        struct pollfd pfd;
        pfd.fd = X.connectionNumber(x->dpy);
        pfd.events = POLLIN;
        pfd.revents = 0;
        int r = poll(&pfd, 1, timeoutMs);
        if (r < 0)
            return 3;
        if (r == 0)
            return 0;
        X.flush(x->dpy);
        timeoutMs = 0; /* one wake: events that were not there now are left for the next call */
        if (X.pending(x->dpy) <= 0)
            return 0;
        }
    }

void ux_x11_close(void* hd)
    {
    UX11Win* x = (UX11Win*)hd;
    if (!x)
        return;
    x11DropImage(x);
    if (x->gc)
        X.freeGC(x->dpy, x->gc);
    X.close(x->dpy);
    free(x);
    }

/* ---- the test's parent window: a plain top-level window on its own connection ---- */

void* ux_x11_parent_create(int w, int h, unsigned long* id)
    {
    if (!x11Load() || w <= 0 || h <= 0)
        return NULL;
    UX11Win* x = (UX11Win*)calloc(1, sizeof(UX11Win));
    if (!x)
        return NULL;
    x->dpy = X.open(NULL);
    if (!x->dpy)
        {
        free(x);
        return NULL;
        }
    X.setErrorHandler((void*)x11ErrHandler);
    x11Err = 0;
    int scr = X.defaultScreen(x->dpy);
    x->depth = X.defaultDepth(x->dpy, scr);
    x->win = X.createSimpleWindow(x->dpy, X.defaultRootWindow(x->dpy), 0, 0, (unsigned)w, (unsigned)h, 0, 0, 0);
    if (x->win)
        {
        X.storeName(x->dpy, x->win, "ux_x11_parent");
        X.mapWindow(x->dpy, x->win);
        }
    X.sync(x->dpy, 0);
    if (x11Err || !x->win)
        {
        X.close(x->dpy);
        free(x);
        return NULL;
        }
    *id = x->win;
    return x;
    }

void ux_x11_parent_resize(void* ph, int w, int h)
    {
    UX11Win* x = (UX11Win*)ph;
    if (!x || !x->win)
        return;
    X.resizeWindow(x->dpy, x->win, (unsigned)w, (unsigned)h);
    X.sync(x->dpy, 0);
    }

void ux_x11_parent_unmap(void* ph)
    {
    UX11Win* x = (UX11Win*)ph;
    if (!x || !x->win)
        return;
    X.unmapWindow(x->dpy, x->win);
    X.sync(x->dpy, 0);
    }

void ux_x11_parent_destroy(void* ph)
    {
    UX11Win* x = (UX11Win*)ph;
    if (!x)
        return;
    if (x->win)
        {
        X.destroyWindow(x->dpy, x->win);
        X.sync(x->dpy, 0);
        }
    X.close(x->dpy);
    free(x);
    }

int ux_x11_parent_pixel(void* ph, int px, int py, unsigned* out)
    {
    UX11Win* x = (UX11Win*)ph;
    if (!x || !x->win)
        return 0;
    x11Err = 0;
    void* im = X.getImage(x->dpy, x->win, px, py, 1, 1, ~0UL, UX_ZPIXMAP);
    if (!im)
        return 0;
    unsigned long v = X.getPixel(im, 0, 0);
    x11FreeImage(im);
    *out = (unsigned)v;
    return 1;
    }
