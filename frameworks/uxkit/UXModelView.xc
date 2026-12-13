// UXModelView.xc — a view that shows a UXMesh in 3-D: orbit, zoom and pan it; shaded or wireframe.
//
//     UXModelView* mv = new UXModelView();
//     parent.addSubview(mv, UXGeom.make(0, 0, 400, 300));
//     mv.setMesh(UXMesh.fromSTL(bytes, len, (u8*)"bracket.stl"));
//     UXImage* preview = mv.snapshot();          // a picture, e.g. a part kind's partPreview
//
// THE KEYS AND THE POINTER.  Drag to orbit; Shift-drag, or drag with the second or middle button,
// to pan; the wheel, a pinch, + and − zoom; the arrow keys orbit; 0 puts the camera back.
//
// GL WHERE THERE IS ONE, THE SOFTWARE RENDERER EVERYWHERE ELSE.  Both draw the same picture: the
// camera, the lights and the colours are one set of numbers (UXModelRender.xc).  The view starts
// drawn by UXModelRenderer, and on a backend with GL it moves to GL at its first change in a window
// (a mesh, a style or a frame set).  The GL
// path is given the very same screen-space triangles and corner colours the software renderer
// computes, with the faces that look at the viewer sorted far to near, so it needs no depth buffer
// (some contexts have none) and differs from the reference only by the GPU's own edge sampling.
// A context too old for vertex arrays (GL 2) keeps the software renderer.
//
// snapshot() is always the software picture at the view's size, so it is the same on every backend
// and needs no window: what a part kind wants for its preview.  glFrame() is GL's own last frame.
//
// A PLOT.  A surface z = f(x, y) reads as a plot with its corners coloured by height, both sides
// drawn, z up, a corner view from above and an axes box:
//
//     m.colorByHeight(UXColorMap.viridis(), 2, zMin, zMax);   // UXMesh
//     mv.setMesh(m);
//     mv.setTwoSided(true);
//     mv.setUpAxis(2);
//     mv.setViewAngles(-135.0, 30.0);                          // degrees; 0 or resetCamera() comes back here
//     UXAxes3D* ax = new UXAxes3D();
//     ax.setLabel(0, (u8*)"x"); ax.addTick(0, 0.0, (u8*)"0"); ...
//     mv.setAxes(ax);
//
// The box's far faces and grid are part of the picture (snapshot() has them); the tick labels and
// axis names are text the view draws over it, beside the box's near edges, so renderAt() and the
// window show them and snapshot() does not.  A view with axes draws with the software renderer on
// every backend, so the text always lies over the picture it labels.
#import "UXView.xc"
#import "UXGL.xc"
#import "UXModelRender.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

class UXModelView : UXGLView
    {
    UXMesh* mesh;
    UXModelCamera* camera;
    UXModelStyle* style;
    UXImage* picture;     // the software picture, at `picW` x `picH`
    i32 picW;
    i32 picH;
    bool stale;           // the picture or the GL frame needs drawing again
    bool glTried;
    bool glOn;
    u32 glProg;
    u32 glVao;
    u32 glVbo;
    i32 glAtPos;
    i32 glAtCol;
    i32 lastX;
    i32 lastY;
    bool panning;
    UXAxes3D* axes;
    // `callback` when the camera moves (an app saving the view, or keeping two views together)
    callback onCameraChange void(UXModelView* v);

    void init(void)
        {
        super.init();
        camera = new UXModelCamera();
        style = new UXModelStyle();
        stale = true;
        self.setAccessibilityRole((i32)UX_ROLE_IMAGE);
        self.setAccessibilityLabel((u8*)"3-D model, empty");
        }
    bool acceptsFirstResponder(void)
        {
        return true;
        }

    // ---- what it shows ----------------------------------------------------------------------------
    void setMesh(UXMesh* m)
        {
        mesh = m;
        camera.reset();
        self.describe();
        self.changed();
        }
    UXMesh* currentMesh(void)
        {
        return mesh;
        }
    UXModelCamera* currentCamera(void)
        {
        return camera;
        }
    UXModelStyle* currentStyle(void)
        {
        return style;
        }
    void setWireframe(bool on)
        {
        style.wireframe = on;
        self.changed();
        }
    void setSmooth(bool on)
        {
        style.smooth = on;
        self.changed();
        }
    // 1 or 2 lights.
    void setLights(i32 n)
        {
        style.lights = n < (i32)1 ? (i32)1 : (n > (i32)2 ? (i32)2 : n);
        self.changed();
        }
    void setBackgroundColour(u32 argb)
        {
        style.background = argb;
        self.changed();
        }
    void setPartColour(u32 argb)
        {
        style.part = argb;
        self.changed();
        }
    void setLineColour(u32 argb)
        {
        style.line = argb;
        self.changed();
        }
    void setCamera(UXModelCamera* c)
        {
        if (c != (UXModelCamera*)0)
            {
            camera = c.copy();
            self.changed();
            }
        }
    void resetCamera(void)
        {
        camera.reset();
        self.cameraMoved();
        }
    // Where the camera starts, and where resetCamera() and the 0 key put it back: azimuth about the
    // up axis and elevation above the horizontal, in degrees (positive looks down on the model;
    // kept within ±89).  The default is a three-quarter view from above, about 34 and 26.
    void setViewAngles(double azimuth, double elevation)
        {
        double k = (double)UX_MODEL_PI / 180.0;
        camera.setAngles(azimuth * k, elevation * k);
        self.cameraMoved();
        }
    // The model's up axis: 1 y (the default, as STL parts are drawn), 2 z (a surface z = f(x, y)).
    void setUpAxis(i32 axis)
        {
        camera.up = axis == (i32)2 ? (i32)2 : (i32)1;
        self.cameraMoved();
        }
    // Draw the faces that look away too, lit as if turned to the viewer: an open sheet seen from
    // either side.
    void setTwoSided(bool on)
        {
        style.twoSided = on;
        self.changed();
        }
    // An axes box round the model, or nil for none.  The view keeps the object: change its ticks and
    // call axesChanged().
    void setAxes(UXAxes3D* ax)
        {
        axes = ax;
        if (ax != (UXAxes3D*)0 && glOn)
            {
            // the labels are drawn over the picture: the software renderer draws it
            self.destroyGL();
            glOn = false;
            }
        glTried = ax != (UXAxes3D*)0 ? true : glOn;
        self.changed();
        }
    UXAxes3D* currentAxes(void)
        {
        return axes;
        }
    void axesChanged(void)
        {
        self.changed();
        }
    // Where the tick labels and axis names go at the view's size now (empty with no axes).
    Array<UXAxisLabel>* axisLabels(void)
        {
        UXRect b = self.bounds();
        return self.axisLabelsAt((i32)b.w, (i32)b.h);
        }
    Array<UXAxisLabel>* axisLabelsAt(i32 w, i32 h)
        {
        if (axes == (UXAxes3D*)0)
            {
            return new Array();
            }
        return axes.labels(mesh, camera, w, h);
        }
    // A label's box in the view (x, y, w, h), placed by its alignment.
    UXRect labelRect(UXAxisLabel* l)
        {
        i32 size = axes != (UXAxes3D*)0 ? axes.textSize : (i32)11;
        u8* t = l.text.cString();
        i32 tw = gDriver != (UXViewDriver*)0 ? gDriver.textWidth(t, size) : (i32)l.text.byteLength() * size * (i32)3 / (i32)5;
        i32 x = (i32)(l.x + (l.x >= 0.0 ? 0.5 : -0.5));
        i32 y = (i32)(l.y + (l.y >= 0.0 ? 0.5 : -0.5));
        x = l.alignH == (i32)0 ? x : (l.alignH == (i32)1 ? x - tw / (i32)2 : x - tw);
        y = l.alignV == (i32)0 ? y : (l.alignV == (i32)1 ? y - size / (i32)2 : y - size);
        return UXGeom.make((i16)x, (i16)y, (i16)tw, (i16)size);
        }

    // ---- reading it back ----------------------------------------------------------------------------
    // The software picture at the view's size (or 1 x 1 before it has one).
    UXImage* snapshot(void)
        {
        UXRect b = self.bounds();
        return self.snapshotAt((i32)b.w > (i32)0 ? (i32)b.w : (i32)1, (i32)b.h > (i32)0 ? (i32)b.h : (i32)1);
        }
    UXImage* snapshotAt(i32 w, i32 h)
        {
        return UXModelRenderer.renderWith(mesh, camera, style, axes, w, h);
        }
    // GL's last frame, at the drawable's size; nil where the view is not drawing with GL.
    UXImage* glFrame(void)
        {
        return glOn ? super.snapshot() : (UXImage*)0;
        }
    bool drawsWithGL(void)
        {
        return glOn;
        }

    // ---- drawing ------------------------------------------------------------------------------------
    // Under the window's content view all the way up: false while this view, or a view it is in, is
    // still being added (inside its attachTo, before its superview is set).
    bool placedInWindow(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0)
            {
            return false;
            }
        UXView* v = (UXView*)self;
        while (v.superview != (UXView*)0)
            {
            v = v.superview;
            }
        return (Object*)v == owner.viewAt((u16)0);
        }
    void changed(void)
        {
        stale = true;
        // GL once the view is in a window, and never from inside a draw or an attach: making the
        // context realizes the tree, which must not happen while a view (this one, or a part view
        // that builds this one in its attachTo) is half added.  Until then the software picture draws.
        if (!glTried && axes == (UXAxes3D*)0 && self.placedInWindow() && self.glKind() != (i32)UX_GL_NONE)
            {
            glTried = true;
            self.startGL();
            }
        if (glOn)
            {
            self.drawGL();
            }
        self.setNeedsDisplay();
        }
    void cameraMoved(void)
        {
        self.changed();
        if (onCameraChange)
            {
            onCameraChange(self);
            }
        }
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        self.changed();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 w = (i32)b.w;
        i32 h = (i32)b.h;
        if (w <= (i32)0 || h <= (i32)0)
            {
            return;
            }
        if (picture == (UXImage*)0 || stale || picW != w || picH != h)
            {
            picture = UXModelRenderer.renderWith(mesh, camera, style, axes, w, h);
            picW = w;
            picH = h;
            stale = false;
            }
        g.drawPixels((u8*)picture.px, w, h, (i32)UXPIX_ARGB32, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)h), b, (i32)255);
        if (axes != (UXAxes3D*)0)
            {
            Array<UXAxisLabel>* ls = axes.labels(mesh, camera, w, h);
            u32 tc = axes.textColor;
            for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
                {
                UXAxisLabel* l = ls.get(i);
                UXRect r = self.labelRect(l);
                g.drawTextRGBA(l.text.cString(), r.x, r.y, (i32)((tc >> (u32)16) & (u32)255), (i32)((tc >> (u32)8) & (u32)255),
                               (i32)(tc & (u32)255), (i32)((tc >> (u32)24) & (u32)255), axes.textSize);
                }
            }
        }

    // ---- GL -----------------------------------------------------------------------------------------
    void startGL(void)
        {
        if (owner == (UXViewTree*)0 || !self.makeGL())
            {
            return;
            }
#if OS_windows
        if (gDriver.glProc((u8*)"glGenVertexArrays") == (pointer)0)
            {
            self.destroyGL(); // GL 2 (Wine on macOS): the software renderer stays
            return;
            }
#endif
        if (!self.buildGL())
            {
                self.destroyGL();
            return;
            }
        glOn = true;
        self.drawGL();
        }
    u32 shader(u32 kind, u8* src)
        {
        u32 s = glCreateShader(kind);
        u8* srcs[1];
        srcs[0] = src;
        glShaderSource(s, (i32)1, &srcs[0], (i32*)0);
        glCompileShader(s);
        i32 ok = (i32)0;
        glGetShaderiv(s, (u32)$8B81, &ok); // GL_COMPILE_STATUS
        return ok != (i32)0 ? s : (u32)0;
        }
    bool buildGL(void)
        {
        bool es = self.glKind() == (i32)UX_GL_GLES3 || self.glKind() == (i32)UX_GL_WEBGL2;
        u8* vs = es ? (u8*)"#version 300 es\nin vec2 p;\nin vec4 c;\nout vec4 vc;\nvoid main(){vc=c;gl_Position=vec4(p,0.0,1.0);}\n"
                    : (u8*)"#version 150\nin vec2 p;\nin vec4 c;\nout vec4 vc;\nvoid main(){vc=c;gl_Position=vec4(p,0.0,1.0);}\n";
        u8* fs = es ? (u8*)"#version 300 es\nprecision mediump float;\nin vec4 vc;\nout vec4 o;\nvoid main(){o=vc;}\n"
                    : (u8*)"#version 150\nin vec4 vc;\nout vec4 o;\nvoid main(){o=vc;}\n";
        u32 v = self.shader((u32)$8B31, vs); // GL_VERTEX_SHADER
        u32 f = self.shader((u32)$8B30, fs); // GL_FRAGMENT_SHADER
        if (v == (u32)0 || f == (u32)0)
            {
            return false;
            }
        glProg = glCreateProgram();
        glAttachShader(glProg, v);
        glAttachShader(glProg, f);
        glLinkProgram(glProg);
        i32 linked = (i32)0;
        glGetProgramiv(glProg, (u32)$8B82, &linked); // GL_LINK_STATUS
        glDeleteShader(v);
        glDeleteShader(f);
        if (linked == (i32)0)
            {
            return false;
            }
        glGenVertexArrays((i32)1, &glVao);
        glGenBuffers((i32)1, &glVbo);
        glAtPos = glGetAttribLocation(glProg, (u8*)"p");
        glAtCol = glGetAttribLocation(glProg, (u8*)"c");
        return glAtPos >= (i32)0 && glAtCol >= (i32)0;
        }
    // The software renderer's triangles, as GL draws them: screen space to clip space, each corner
    // its colour, the faces that look at the viewer far to near (or the edges, for the wireframe).
    void drawGL(void)
        {
        i32 pw = (i32)0;
        i32 ph = (i32)0;
        if (!glOn || !self.drawableSize(&pw, &ph) || pw <= (i32)0 || ph <= (i32)0)
            {
            return;
            }
        u32 bg = style.background;
        glClearColor((float)((double)((bg >> (u32)16) & (u32)255) / 255.0), (float)((double)((bg >> (u32)8) & (u32)255) / 255.0),
                     (float)((double)(bg & (u32)255) / 255.0), (float)1.0);
        glClear((u32)$4000); // GL_COLOR_BUFFER_BIT
        UXModelGeometry* geo = UXModelGeometry.make(mesh, camera, style, pw, ph);
        if (geo.floats > (i32)0)
            {
            glUseProgram(glProg);
            glBindVertexArray(glVao);
            glBindBuffer((u32)$8892, glVbo); // GL_ARRAY_BUFFER
            glBufferData((u32)$8892, (i64)geo.floats * (i64)4, (pointer)geo.data, (u32)$88E8); // GL_DYNAMIC_DRAW
            glEnableVertexAttribArray((u32)glAtPos);
            glVertexAttribPointer((u32)glAtPos, (i32)2, (u32)$1406, (u8)0, (i32)24, (pointer)0); // GL_FLOAT
            glEnableVertexAttribArray((u32)glAtCol);
            glVertexAttribPointer((u32)glAtCol, (i32)4, (u32)$1406, (u8)0, (i32)24, (pointer)8);
            glDrawArrays(style.wireframe ? (u32)$0001 : (u32)$0004, (i32)0, geo.floats / (i32)6); // GL_LINES / GL_TRIANGLES
            }
        glFinish();
        self.presentGL();
        stale = false;
        }

    // ---- the pointer and the keys -------------------------------------------------------------------
    UXWindow* window(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return (UXWindow*)0;
            }
        return gApp.windowWithHandle(owner.winHandle);
        }
    void startDrag(UXEvent* e, bool pan)
        {
        UXWindow* w = self.window();
        if (w != (UXWindow*)0 && w.firstResponder != (UXResponder*)self)
            {
            w.makeFirstResponder((UXResponder*)self);
            }
        lastX = (i32)e.x;
        lastY = (i32)e.y;
        panning = pan;
        UXViewDriver* d = UXApplication.currentDriver();
        if (d != (UXViewDriver*)0 && d.dragTrackingIsModal())
            {
            i32 x = (i32)e.x;
            i32 y = (i32)e.y;
            while (d.trackDragStep(&x, &y) != (i32)0)
                {
                self.dragTo(x, y);
                UXApplication* app = UXApplication.shared();
                if (app != (UXApplication*)0)
                    {
                    app.displayIfNeeded();
                    }
                }
            }
        }
    void dragTo(i32 x, i32 y)
        {
        i32 dx = x - lastX;
        i32 dy = y - lastY;
        lastX = x;
        lastY = y;
        if (dx == (i32)0 && dy == (i32)0)
            {
            return;
            }
        if (panning)
            {
            UXRect b = self.bounds();
            double hw = (double)(b.w > (i16)0 ? (i32)b.w : (i32)1) * 0.5;
            double hh = (double)(b.h > (i16)0 ? (i32)b.h : (i32)1) * 0.5;
            camera.pan((double)dx / hw, -(double)dy / hh);
            }
        else
            {
            camera.orbit((double)dx * 0.01, (double)dy * 0.01);
            }
        self.cameraMoved();
        }
    void mouseDown(UXEvent* e)
        {
        self.startDrag(e, ((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0);
        }
    void rightMouseDown(UXEvent* e)
        {
        self.startDrag(e, true);
        }
    void otherMouseDown(UXEvent* e)
        {
        self.startDrag(e, true);
        }
    void mouseDragged(UXEvent* e)
        {
        self.dragTo((i32)e.x, (i32)e.y);
        }
    void scrollWheel(UXEvent* e)
        {
        i32 lines = e.a;
        double f = 1.0;
        for (i32 i = (i32)0; i < (lines > (i32)0 ? lines : -lines) && i < (i32)20; i = i + (i32)1)
            {
            f = f * 1.1;
            }
        camera.zoomBy(lines > (i32)0 ? f : 1.0 / f);
        self.cameraMoved();
        }
    void magnify(UXEvent* e)
        {
        camera.zoomBy(1.0 + (double)e.a / 1000.0);
        self.cameraMoved();
        }
    void keyDown(UXEvent* e)
        {
        u16 k = e.key;
        u16 ch = k & (u16)UX_KEY_ASCII;
        double step = 0.1;
        if (k == (u16)UX_KEY_LEFT)
            {
            camera.orbit(-step, 0.0);
            }
        else if (k == (u16)UX_KEY_RIGHT)
            {
            camera.orbit(step, 0.0);
            }
        else if (k == (u16)UX_KEY_UP)
            {
            camera.orbit(0.0, -step);
            }
        else if (k == (u16)UX_KEY_DOWN)
            {
            camera.orbit(0.0, step);
            }
        else if (ch == (u16)43 || ch == (u16)61) // + or =
            {
            camera.zoomBy(1.25);
            }
        else if (ch == (u16)45) // -
            {
            camera.zoomBy(0.8);
            }
        else if (ch == (u16)48) // 0
            {
            camera.reset();
            }
        else
            {
            super.keyDown(e);
            return;
            }
        self.cameraMoved();
        }

    // ---- accessibility ------------------------------------------------------------------------------
    // "bracket.stl, 1240 triangles, 40 × 12.5 × 8".
    void describe(void)
        {
        if (mesh == (UXMesh*)0)
            {
            self.setAccessibilityLabel((u8*)"3-D model, empty");
            return;
            }
        String* s = String.withCString(mesh.name != (u8*)0 && mesh.name[0] != (u8)0 ? mesh.name : (u8*)"3-D model");
        s.append(String.withCString((u8*)", "));
        s.append(UXModelView.whole(mesh.triangleCount()));
        s.append(String.withCString(mesh.triangleCount() == (i32)1 ? (u8*)" triangle, " : (u8*)" triangles, "));
        s.append(UXModelView.short(mesh.width()));
        s.append(String.withCString((u8*)" × "));
        s.append(UXModelView.short(mesh.height()));
        s.append(String.withCString((u8*)" × "));
        s.append(UXModelView.short(mesh.depth()));
        self.setAccessibilityLabel(s.cString());
        }
    static String* whole(i32 n)
        {
        u8 b[16];
        i32 i = (i32)15;
        b[i] = (u8)0;
        i32 v = n < (i32)0 ? -n : n;
        bool first = true;
        while (first || (v > (i32)0 && i > (i32)1))
            {
            first = false;
            i = i - (i32)1;
            b[i] = (u8)48 + (u8)(v % (i32)10);
            v = v / (i32)10;
            }
        if (n < (i32)0)
            {
            i = i - (i32)1;
            b[i] = (u8)45;
            }
        return String.withCString(&b[i]);
        }
    // A size to at most two decimals, trailing zeros dropped: 40, 12.5, 0.25.
    static String* short(double x)
        {
        i64 c = (i64)(x * 100.0 + (x >= 0.0 ? 0.5 : -0.5));
        i64 a = c < (i64)0 ? -c : c;
        String* s = UXModelView.whole((i32)(a / (i64)100));
        i64 frac = a % (i64)100;
        if (frac != (i64)0)
            {
            u8 d[4];
            d[0] = (u8)46;
            d[1] = (u8)48 + (u8)(frac / (i64)10);
            d[2] = (u8)48 + (u8)(frac % (i64)10);
            d[3] = (u8)0;
            if (d[2] == (u8)48)
                {
                d[2] = (u8)0;
                }
            s.append(String.withCString(&d[0]));
            }
        if (c < (i64)0)
            {
            String* m = String.withCString((u8*)"-");
            m.append(s);
            return m;
            }
        return s;
        }
    }

// The triangles (or edges) GL draws, built from the software renderer's numbers: each corner two
// floats of clip-space position and four of colour.
class UXModelGeometry : Object
    {
    float* data;
    i32 floats;
    static UXModelGeometry* make(UXMesh* m, UXModelCamera* cam, UXModelStyle* st, i32 w, i32 h)
        {
        UXModelGeometry* g = new UXModelGeometry();
        if (m == (UXMesh*)0 || m.count == (i32)0)
            {
            return g;
            }
        UXModelProjection* p = UXModelProjection.make(m, cam, w, h);
        i32 nv = m.count * (i32)3;
        double* sx = new double[(u32)nv];
        double* sy = new double[(u32)nv];
        double* sz = new double[(u32)nv];
        double c[3];
        double s[3];
        for (i32 i = (i32)0; i < nv; i = i + (i32)1)
            {
            p.toCamera(m.v[i * (i32)3], m.v[i * (i32)3 + (i32)1], m.v[i * (i32)3 + (i32)2], &c[0]);
            p.toScreen(&c[0], &s[0]);
            sx[i] = s[0];
            sy[i] = s[1];
            sz[i] = s[2];
            }
        double* vn = st.smooth ? UXModelRenderer.cornerNormals(m) : (double*)0;
        // the faces that look at the viewer, far to near (by their farthest corner, then index)
        i32* order = new i32[(u32)m.count];
        double* key = new double[(u32)m.count];
        i32 n = (i32)0;
        for (i32 t = (i32)0; t < m.count; t = t + (i32)1)
            {
            if (st.twoSided || UXModelRenderer.facing(sx, sy, t))
                {
                double z0 = sz[t * (i32)3];
                double z1 = sz[t * (i32)3 + (i32)1];
                double z2 = sz[t * (i32)3 + (i32)2];
                double far = z0 > z1 ? (z0 > z2 ? z0 : z2) : (z1 > z2 ? z1 : z2);
                order[n] = t;
                key[t] = far;
                n = n + (i32)1;
                }
            }
        UXModelGeometry.sortFarFirst(order, key, n);
        i32 per = st.wireframe ? (i32)6 : (i32)3; // corners a face: three edges' six ends, or three
        g.data = new float[(u32)(n * per * (i32)6 + (i32)1)];
        i32 at = (i32)0;
        for (i32 q = (i32)0; q < n; q = q + (i32)1)
            {
            i32 t = order[q];
            double flip = UXModelRenderer.facing(sx, sy, t) ? 1.0 : -1.0;
            for (i32 j = (i32)0; j < per; j = j + (i32)1)
                {
                // the wireframe's ends: 0 1, 1 2, 2 0
                i32 k = st.wireframe ? ((j / (i32)2 + j % (i32)2) % (i32)3) : j;
                i32 vi = t * (i32)3 + k;
                u32 col = st.line;
                if (!st.wireframe)
                    {
                    double nx = vn != (double*)0 ? vn[vi * (i32)3] : m.n[t * (i32)3];
                    double ny = vn != (double*)0 ? vn[vi * (i32)3 + (i32)1] : m.n[t * (i32)3 + (i32)1];
                    double nz = vn != (double*)0 ? vn[vi * (i32)3 + (i32)2] : m.n[t * (i32)3 + (i32)2];
                    p.normalToCamera(nx * flip, ny * flip, nz * flip, &c[0]);
                    col = UXModelStyle.lit(UXModelRenderer.cornerColour(m.vc, vi, st), st.shade(c[0], c[1], c[2]));
                    }
                g.data[at] = (float)(sx[vi] / (double)w * 2.0 - 1.0);
                g.data[at + (i32)1] = (float)(1.0 - sy[vi] / (double)h * 2.0);
                g.data[at + (i32)2] = (float)((double)((col >> (u32)16) & (u32)255) / 255.0);
                g.data[at + (i32)3] = (float)((double)((col >> (u32)8) & (u32)255) / 255.0);
                g.data[at + (i32)4] = (float)((double)(col & (u32)255) / 255.0);
                g.data[at + (i32)5] = (float)1.0;
                at = at + (i32)6;
                }
            }
        g.floats = at;
        return g;
        }
    // Insertion sort into runs, merged: stable, far (large) first, by index on ties.
    static void sortFarFirst(i32* a, double* key, i32 n)
        {
        i32* tmp = new i32[(u32)(n > (i32)0 ? n : (i32)1)];
        i32 width = (i32)1;
        while (width < n)
            {
            for (i32 lo = (i32)0; lo < n; lo = lo + width * (i32)2)
                {
                i32 mid = lo + width < n ? lo + width : n;
                i32 hi = lo + width * (i32)2 < n ? lo + width * (i32)2 : n;
                i32 i = lo;
                i32 j = mid;
                i32 k = lo;
                while (i < mid && j < hi)
                    {
                    if (key[a[j]] > key[a[i]])
                        {
                        tmp[k] = a[j];
                        j = j + (i32)1;
                        }
                    else
                        {
                        tmp[k] = a[i];
                        i = i + (i32)1;
                        }
                    k = k + (i32)1;
                    }
                while (i < mid)
                    {
                    tmp[k] = a[i];
                    i = i + (i32)1;
                    k = k + (i32)1;
                    }
                while (j < hi)
                    {
                    tmp[k] = a[j];
                    j = j + (i32)1;
                    k = k + (i32)1;
                    }
                }
            for (i32 x = (i32)0; x < n; x = x + (i32)1)
                {
                a[x] = tmp[x];
                }
            width = width * (i32)2;
            }
        }
    }
