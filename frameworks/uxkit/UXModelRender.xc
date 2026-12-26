// UXModelRender.xc — how a UXMesh is seen (UXModelCamera, UXModelStyle) and the software renderer
// that draws it into a UXImage.  The renderer is the reference: UXModelView draws with GL where the
// backend has it, with the same camera, lights and colours, and with this everywhere else.
//
// THE SAME PIXELS ON EVERY TARGET.  Everything is IEEE double arithmetic with no library calls but
// square root (correctly rounded everywhere); sine and cosine are the polynomials below, not the C
// library's, whose last bits differ between platforms.  Corners are snapped to a 1/16-pixel grid
// and filled by integer edge functions with a top-left rule, so a pixel on a shared edge belongs to
// exactly one triangle.  So an image's bytes are a fixed function of the mesh, camera, style and
// size, and the tests compare them by hash across arm64, x86-64, win64 and wasm32.
//
// THE CAMERA.  The model's bounding box is centred and the camera looks at it from `distance`
// times its radius, turned by yaw (about the vertical axis) then pitch (about the horizontal);
// zoom divides the distance, pan moves the picture in fractions of the view.  Perspective, with a
// fixed lens.  y is up in model space, unless the camera's `up` says z (a surface z = f(x, y), a
// map with height): then the model is turned so z points up the screen, x right and y away.
// setAngles sets where the camera starts and where reset() puts it back.
//
// COLOURS AND BOTH SIDES.  A mesh with its own colours (UXMesh.setCornerColor ...) is drawn in
// them, lit and blended across each triangle, instead of the style's part colour.  A style with
// `twoSided` draws the faces that look away too, lit as if turned to the viewer: an open sheet
// such as a surface, seen from below.
//
// AXES.  A UXAxes3D draws a box round the model: the three faces of it farther from the eye, their
// edges and a grid at the app's ticks, behind the model.  axisLabels() says where each tick label
// and axis name goes on screen, next to the box's nearer edges, for the view to draw as text.
#import "UXMesh.xc"
#import "UXImage.xc"

#define UX_MODEL_PI 3.141592653589793

// Sine and cosine to double precision, the same on every target: the argument reduced to
// [-pi/2, pi/2] by the identities, then a degree-23 Taylor polynomial (error below 1e-16 there).
class UXModelMath
    {
    static double sinr(double x)
        {
        double tp = 2.0 * (double)UX_MODEL_PI;
        // to [-pi, pi]
        double k = x / tp;
        double kf = k >= 0.0 ? (double)(i64)(k + 0.5) : -(double)(i64)(-k + 0.5);
        double r = x - kf * tp;
        // to [-pi/2, pi/2]: sin(pi - r) = sin(r)
        double hp = (double)UX_MODEL_PI * 0.5;
        if (r > hp)
            {
            r = (double)UX_MODEL_PI - r;
            }
        else if (r < -hp)
            {
            r = -(double)UX_MODEL_PI - r;
            }
        double r2 = r * r;
        double term = r;
        double sum = r;
        for (i32 n = (i32)1; n <= (i32)11; n = n + (i32)1)
            {
            term = -term * r2 / (double)((i32)(2 * n) * (i32)(2 * n + 1));
            sum = sum + term;
            }
        return sum;
        }
    static double cosr(double x)
        {
        return UXModelMath.sinr(x + (double)UX_MODEL_PI * 0.5);
        }
    }

class UXModelCamera : Object
    {
    double yaw;      // radians about the vertical axis
    double pitch;    // radians about the horizontal axis, kept within ±89°
    double zoom;     // 1 = the whole model in view
    double panX;     // fractions of the view's half-size
    double panY;
    i32 up;          // the model's up axis: 1 y (the default), 2 z
    double homeYaw;  // where reset() puts the camera
    double homePitch;
    void init(void)
        {
        up = (i32)1;
        // a three-quarter view from above, front and right: how a part is usually first shown
        homeYaw = 0.6;
        homePitch = 0.45;
        self.reset();
        }
    // Where the camera starts and where reset() returns it: azimuth about the up axis and elevation
    // above the horizontal (positive looks down on the model), in radians; the elevation is kept
    // within ±89°.  Moves the camera there now.
    void setAngles(double azimuth, double elevation)
        {
        double lim = 89.0 * (double)UX_MODEL_PI / 180.0;
        homeYaw = azimuth;
        homePitch = elevation > lim ? lim : (elevation < -lim ? -lim : elevation);
        yaw = homeYaw;
        pitch = homePitch;
        }
    void reset(void)
        {
        yaw = homeYaw;
        pitch = homePitch;
        zoom = 1.0;
        panX = 0.0;
        panY = 0.0;
        }
    void orbit(double dyaw, double dpitch)
        {
        yaw = yaw + dyaw;
        pitch = pitch + dpitch;
        double lim = 89.0 * (double)UX_MODEL_PI / 180.0;
        pitch = pitch > lim ? lim : (pitch < -lim ? -lim : pitch);
        }
    void zoomBy(double f)
        {
        zoom = zoom * f;
        zoom = zoom < 0.1 ? 0.1 : (zoom > 40.0 ? 40.0 : zoom);
        }
    void pan(double dx, double dy)
        {
        panX = panX + dx;
        panY = panY + dy;
        }
    UXModelCamera* copy(void)
        {
        UXModelCamera* c = new UXModelCamera();
        c.yaw = yaw;
        c.pitch = pitch;
        c.zoom = zoom;
        c.panX = panX;
        c.panY = panY;
        c.up = up;
        c.homeYaw = homeYaw;
        c.homePitch = homePitch;
        return c;
        }
    }

class UXModelStyle : Object
    {
    u32 background;   // 0xAARRGGBB
    u32 part;         // the model's colour
    u32 line;         // wireframe and edge colour
    bool wireframe;   // edges only
    bool smooth;      // Gouraud: normals averaged over each shared corner; else flat
    i32 lights;       // 1 or 2 directional lights
    bool twoSided;    // draw the faces that look away too (an open sheet)
    double ambient;   // 0..1
    double key;       // the first light's strength
    double fill;      // the second's
    void init(void)
        {
        background = (u32)$FFF2F2F2;
        part = (u32)$FF8AA4C8;
        line = (u32)$FF303030;
        wireframe = false;
        smooth = false;
        lights = (i32)2;
        ambient = 0.25;
        key = 0.7;
        fill = 0.3;
        }
    // The lights, in camera space (x right, y up, z towards the viewer), unit length: the key from
    // the upper left front, the fill from the right.
    static double keyX() { return -0.4082482904638631; }
    static double keyY() { return 0.4082482904638631; }
    static double keyZ() { return 0.8164965809277261; }
    static double fillX() { return 0.7071067811865476; }
    static double fillY() { return 0.0; }
    static double fillZ() { return 0.7071067811865476; }
    // Brightness for a camera-space normal: ambient plus each light's Lambert term, at most 1.
    double shade(double nx, double ny, double nz)
        {
        double k = nx * UXModelStyle.keyX() + ny * UXModelStyle.keyY() + nz * UXModelStyle.keyZ();
        double s = ambient + (k > 0.0 ? key * k : 0.0);
        if (lights >= (i32)2)
            {
            double f = nx * UXModelStyle.fillX() + ny * UXModelStyle.fillY() + nz * UXModelStyle.fillZ();
            s = s + (f > 0.0 ? fill * f : 0.0);
            }
        return s > 1.0 ? 1.0 : s;
        }
    static u32 lit(u32 c, double s)
        {
        u32 r = (u32)((double)((c >> (u32)16) & (u32)255) * s + 0.5);
        u32 g = (u32)((double)((c >> (u32)8) & (u32)255) * s + 0.5);
        u32 b = (u32)((double)(c & (u32)255) * s + 0.5);
        return (u32)$FF000000 | (r << (u32)16) | (g << (u32)8) | b;
        }
    }

// The camera applied to a mesh: its corners in camera space and on screen, for one view size.  The
// GL path uses the same numbers (it uploads the camera-space corners and the same projection).
class UXModelProjection : Object
    {
    double cx;      // the model's centre
    double cy;
    double cz;
    double r00;     // the rotation, rows
    double r01;
    double r02;
    double r10;
    double r11;
    double r12;
    double r20;
    double r21;
    double r22;
    double dist;    // the camera's distance from the centre
    double focal;   // screen pixels per unit at distance 1
    double ox;      // the screen centre, panned
    double oy;
    static UXModelProjection* make(UXMesh* m, UXModelCamera* cam, i32 w, i32 h)
        {
        return UXModelProjection.makeFor(m.centreX(), m.centreY(), m.centreZ(), m.radius(), cam, w, h);
        }
    // The mesh and, when it has bounds, the axes box both in view: centred on and sized to what
    // holds them.
    static UXModelProjection* makeWith(UXMesh* m, UXAxes3D* ax, UXModelCamera* cam, i32 w, i32 h)
        {
        if (ax == (UXAxes3D*)0)
            {
            return UXModelProjection.make(m, cam, w, h);
            }
        double b[6];
        ax.boxFor(m, &b[0]);
        double dx = b[1] - b[0];
        double dy = b[3] - b[2];
        double dz = b[5] - b[4];
        return UXModelProjection.makeFor((b[0] + b[1]) * 0.5, (b[2] + b[3]) * 0.5, (b[4] + b[5]) * 0.5,
                                         Math.sqrt(dx * dx + dy * dy + dz * dz) * 0.5, cam, w, h);
        }
    static UXModelProjection* makeFor(double ccx, double ccy, double ccz, double radius, UXModelCamera* cam, i32 w, i32 h)
        {
        UXModelProjection* p = new UXModelProjection();
        p.cx = ccx;
        p.cy = ccy;
        p.cz = ccz;
        double sy = UXModelMath.sinr(cam.yaw);
        double cyw = UXModelMath.cosr(cam.yaw);
        double sp = UXModelMath.sinr(cam.pitch);
        double cp = UXModelMath.cosr(cam.pitch);
        // R = Rx(pitch) * Ry(yaw)
        p.r00 = cyw;
        p.r01 = 0.0;
        p.r02 = sy;
        p.r10 = sp * sy;
        p.r11 = cp;
        p.r12 = -sp * cyw;
        p.r20 = -cp * sy;
        p.r21 = sp;
        p.r22 = cp * cyw;
        if (cam.up == (i32)2)
            {
            // z up: the model turned by (x, y, z) -> (x, z, -y) first, a proper rotation, so the
            // winding (and which faces look at the viewer) is kept
            double t0 = p.r01;
            double t1 = p.r11;
            double t2 = p.r21;
            p.r01 = -p.r02;
            p.r11 = -p.r12;
            p.r21 = -p.r22;
            p.r02 = t0;
            p.r12 = t1;
            p.r22 = t2;
            }
        double rad = radius > 0.0 ? radius : 1.0;
        // a lens of 2*atan(0.4) (about 44 degrees across the shorter side): the radius fills 0.9
        // of the half-view at zoom 1
        double lens = 0.4;
        p.dist = rad / (0.9 * lens) / cam.zoom + rad;
        i32 side = w < h ? w : h;
        p.focal = (double)side * 0.5 / lens;
        p.ox = (double)w * 0.5 + cam.panX * (double)w * 0.5;
        p.oy = (double)h * 0.5 - cam.panY * (double)h * 0.5;
        return p;
        }
    // Model to camera space (x right, y up, z towards the viewer, the centre at the origin).
    void toCamera(double x, double y, double z, double* out)
        {
        double dx = x - cx;
        double dy = y - cy;
        double dz = z - cz;
        out[0] = r00 * dx + r01 * dy + r02 * dz;
        out[1] = r10 * dx + r11 * dy + r12 * dz;
        out[2] = r20 * dx + r21 * dy + r22 * dz;
        }
    void normalToCamera(double x, double y, double z, double* out)
        {
        out[0] = r00 * x + r01 * y + r02 * z;
        out[1] = r10 * x + r11 * y + r12 * z;
        out[2] = r20 * x + r21 * y + r22 * z;
        }
    // Camera space to the screen (pixels, y down); the depth is the distance from the eye.
    void toScreen(double* c, double* out)
        {
        double depth = dist - c[2];
        double d = depth > 1.0e-9 ? depth : 1.0e-9;
        out[0] = ox + c[0] * focal / d;
        out[1] = oy - c[1] * focal / d;
        out[2] = depth;
        }
    // Model space straight to the screen.
    void project(double x, double y, double z, double* out)
        {
        double c[3];
        self.toCamera(x, y, z, &c[0]);
        self.toScreen(&c[0], out);
        }
    // The eye, in model space.
    void eye(double* out)
        {
        // camera space (0, 0, dist) back through the rotation (its transpose)
        out[0] = cx + r20 * dist;
        out[1] = cy + r21 * dist;
        out[2] = cz + r22 * dist;
        }
    }

class UXModelRenderer
    {
    // The mesh seen through the camera, w x h, as a UXImage.
    static UXImage* render(UXMesh* m, UXModelCamera* cam, UXModelStyle* st, i32 w, i32 h)
        {
        return UXModelRenderer.renderWith(m, cam, st, (UXAxes3D*)0, w, h);
        }
    // ... and an axes box round it (nil: none): its far faces, edges and grid, behind the model.
    static UXImage* renderWith(UXMesh* m, UXModelCamera* cam, UXModelStyle* st, UXAxes3D* ax, i32 w, i32 h)
        {
        UXImage* im = UXImage.make(w, h);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            im.px[i] = st.background;
            }
        bool empty = m == (UXMesh*)0 || m.count == (i32)0;
        if (w <= (i32)0 || h <= (i32)0 || (empty && (ax == (UXAxes3D*)0 || !ax.hasBounds)))
            {
            return im;
            }
        UXModelProjection* p = UXModelProjection.makeWith(m, ax, cam, w, h);
        if (ax != (UXAxes3D*)0)
            {
            ax.drawBack(im, p, m, cam);
            }
        if (empty)
            {
            return im;
            }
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
        // each corner's brightness: the face's (flat) or the corner's averaged normal (smooth),
        // turned to the viewer for a face that looks away (drawn only when two-sided)
        double* bright = new double[(u32)nv];
        double* vn = st.smooth ? UXModelRenderer.cornerNormals(m) : (double*)0;
        for (i32 t = (i32)0; t < m.count; t = t + (i32)1)
            {
            double flip = UXModelRenderer.facing(sx, sy, t) ? 1.0 : -1.0;
            for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
                {
                double nx = vn != (double*)0 ? vn[(t * (i32)3 + k) * (i32)3] : m.n[t * (i32)3];
                double ny = vn != (double*)0 ? vn[(t * (i32)3 + k) * (i32)3 + (i32)1] : m.n[t * (i32)3 + (i32)1];
                double nz = vn != (double*)0 ? vn[(t * (i32)3 + k) * (i32)3 + (i32)2] : m.n[t * (i32)3 + (i32)2];
                p.normalToCamera(nx * flip, ny * flip, nz * flip, &c[0]);
                bright[t * (i32)3 + k] = st.shade(c[0], c[1], c[2]);
                }
            }
        if (st.wireframe)
            {
            for (i32 t = (i32)0; t < m.count; t = t + (i32)1)
                {
                if (st.twoSided || UXModelRenderer.facing(sx, sy, t))
                    {
                    for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
                        {
                        i32 a = t * (i32)3 + k;
                        i32 b = t * (i32)3 + (k + (i32)1) % (i32)3;
                        UXModelRenderer.line(im, sx[a], sy[a], sx[b], sy[b], st.line);
                        }
                    }
                }
            return im;
            }
        double* zbuf = new double[(u32)(w * h)];
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            zbuf[i] = 1.0e300;
            }
        for (i32 t = (i32)0; t < m.count; t = t + (i32)1)
            {
            if (st.twoSided || UXModelRenderer.facing(sx, sy, t))
                {
                UXModelRenderer.fill(im, zbuf, sx, sy, sz, bright, m.vc, t * (i32)3, st);
                }
            }
        return im;
        }
    // A corner's colour: the mesh's own, else the style's part colour.
    static u32 cornerColour(u32* vc, i32 i, UXModelStyle* st)
        {
        return vc != (u32*)0 ? vc[i] : st.part;
        }
    // Three colours blended by l0..l2 in each channel, then lit by s.
    static u32 blendLit(u32 c0, u32 c1, u32 c2, double l0, double l1, double l2, double s)
        {
        u32 out = (u32)$FF000000;
        for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
            {
            u32 sh = (u32)(k * (i32)8);
            double v = ((double)((c0 >> sh) & (u32)255) * l0 + (double)((c1 >> sh) & (u32)255) * l1 + (double)((c2 >> sh) & (u32)255) * l2) * s + 0.5;
            u32 iv = v > 0.0 ? (u32)v : (u32)0;
            out = out | ((iv > (u32)255 ? (u32)255 : iv) << sh);
            }
        return out;
        }

    // Counter-clockwise on screen (y down, so the signed area is negative) = facing the viewer.
    static bool facing(double* sx, double* sy, i32 t)
        {
        i32 a = t * (i32)3;
        double area = (sx[a + (i32)1] - sx[a]) * (sy[a + (i32)2] - sy[a]) - (sy[a + (i32)1] - sy[a]) * (sx[a + (i32)2] - sx[a]);
        return area < 0.0;
        }

    // Each corner's normal averaged over every triangle that has that exact corner (by position),
    // weighted by face, unit length.  A hash of the position keys the sums.
    static double* cornerNormals(UXMesh* m)
        {
        i32 nv = m.count * (i32)3;
        double* out = new double[(u32)(nv * (i32)3)];
        Map* sums = new Map();
        for (i32 pass = (i32)0; pass < (i32)2; pass = pass + (i32)1)
            {
            for (i32 i = (i32)0; i < nv; i = i + (i32)1)
                {
                i32 t = i / (i32)3;
                String* key = UXModelRenderer.posKey(m, i);
                Data* acc = (Data* ?)sums.get((Hashable*)key);
                if (acc == (Data*)0)
                    {
                    acc = Data.withCapacity((u32)24);
                    double z[3];
                    z[0] = 0.0;
                    z[1] = 0.0;
                    z[2] = 0.0;
                    acc.appendBytes((u8*)&z[0], (u32)24);
                    sums.set((Hashable*)key, (Object*)acc);
                    }
                double* a = (double*)acc.bytes();
                if (pass == (i32)0)
                    {
                    a[0] = a[0] + m.n[t * (i32)3];
                    a[1] = a[1] + m.n[t * (i32)3 + (i32)1];
                    a[2] = a[2] + m.n[t * (i32)3 + (i32)2];
                    }
                else
                    {
                    double l = Math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);
                    double d = l > 0.0 ? l : 1.0;
                    out[i * (i32)3] = a[0] / d;
                    out[i * (i32)3 + (i32)1] = a[1] / d;
                    out[i * (i32)3 + (i32)2] = a[2] / d;
                    }
                }
            }
        return out;
        }
    static String* posKey(UXMesh* m, i32 i)
        {
        u64* bits = (u64*)&m.v[i * (i32)3];
        String* s = String.withCString((u8*)"");
        for (i32 a = (i32)0; a < (i32)3; a = a + (i32)1)
            {
            u64 b = bits[a];
            for (i32 k = (i32)0; k < (i32)16; k = k + (i32)1)
                {
                u8 nib = (u8)((b >> (u64)(60 - k * (i32)4)) & (u64)15);
                u8 ch[2];
                ch[0] = nib < (u8)10 ? (u8)48 + nib : (u8)87 + nib;
                ch[1] = (u8)0;
                s.append(String.withCString(&ch[0]));
                }
            }
        return s;
        }

    // A triangle, z-buffered, its brightness interpolated (flat when its corners agree).  Corners on
    // a 1/16-pixel grid; a pixel is drawn when its centre is inside, with the top-left rule on edges.
    static void fill(UXImage* im, double* zbuf, double* sx, double* sy, double* sz, double* bright, u32* vc, i32 a, UXModelStyle* st)
        {
        i64 x0 = UXModelRenderer.snap(sx[a]);
        i64 y0 = UXModelRenderer.snap(sy[a]);
        i64 x1 = UXModelRenderer.snap(sx[a + (i32)1]);
        i64 y1 = UXModelRenderer.snap(sy[a + (i32)1]);
        i64 x2 = UXModelRenderer.snap(sx[a + (i32)2]);
        i64 y2 = UXModelRenderer.snap(sy[a + (i32)2]);
        // counter-clockwise on screen means negative area with y down: swap two to make it positive
        i64 area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
        i32 b1 = a + (i32)1;
        i32 b2 = a + (i32)2;
        if (area < (i64)0)
            {
            i64 tx = x1;
            i64 ty = y1;
            x1 = x2;
            y1 = y2;
            x2 = tx;
            y2 = ty;
            b1 = a + (i32)2;
            b2 = a + (i32)1;
            area = -area;
            }
        if (area == (i64)0)
            {
            return;
            }
        i64 minx = x0 < x1 ? (x0 < x2 ? x0 : x2) : (x1 < x2 ? x1 : x2);
        i64 maxx = x0 > x1 ? (x0 > x2 ? x0 : x2) : (x1 > x2 ? x1 : x2);
        i64 miny = y0 < y1 ? (y0 < y2 ? y0 : y2) : (y1 < y2 ? y1 : y2);
        i64 maxy = y0 > y1 ? (y0 > y2 ? y0 : y2) : (y1 > y2 ? y1 : y2);
        i32 px0 = (i32)(minx >> (i64)4);
        i32 px1 = (i32)((maxx + (i64)15) >> (i64)4);
        i32 py0 = (i32)(miny >> (i64)4);
        i32 py1 = (i32)((maxy + (i64)15) >> (i64)4);
        px0 = px0 < (i32)0 ? (i32)0 : px0;
        py0 = py0 < (i32)0 ? (i32)0 : py0;
        px1 = px1 > im.w - (i32)1 ? im.w - (i32)1 : px1;
        py1 = py1 > im.h - (i32)1 ? im.h - (i32)1 : py1;
        double za = sz[a];
        double z1 = sz[b1];
        double z2 = sz[b2];
        double ba = bright[a];
        double bb1 = bright[b1];
        double bb2 = bright[b2];
        u32 ca = UXModelRenderer.cornerColour(vc, a, st);
        u32 cb1 = UXModelRenderer.cornerColour(vc, b1, st);
        u32 cb2 = UXModelRenderer.cornerColour(vc, b2, st);
        bool oneColour = ca == cb1 && ca == cb2;
        bool flat = ba == bb1 && ba == bb2 && oneColour;
        u32 flatColour = UXModelStyle.lit(ca, ba);
        // top-left rule: an edge that is a top or left edge includes its pixels, others exclude
        i64 bias0 = UXModelRenderer.topLeft(x1, y1, x2, y2) ? (i64)0 : (i64)-1;
        i64 bias1 = UXModelRenderer.topLeft(x2, y2, x0, y0) ? (i64)0 : (i64)-1;
        i64 bias2 = UXModelRenderer.topLeft(x0, y0, x1, y1) ? (i64)0 : (i64)-1;
        double inv = 1.0 / (double)area;
        for (i32 py = py0; py <= py1; py = py + (i32)1)
            {
            i64 cy = (i64)py * (i64)16 + (i64)8;
            for (i32 px = px0; px <= px1; px = px + (i32)1)
                {
                i64 cx = (i64)px * (i64)16 + (i64)8;
                i64 w0 = (x2 - x1) * (cy - y1) - (y2 - y1) * (cx - x1);
                i64 w1 = (x0 - x2) * (cy - y2) - (y0 - y2) * (cx - x2);
                i64 w2 = (x1 - x0) * (cy - y0) - (y1 - y0) * (cx - x0);
                if (w0 + bias0 < (i64)0 || w1 + bias1 < (i64)0 || w2 + bias2 < (i64)0)
                    {
                    continue;
                    }
                double l0 = (double)w0 * inv;
                double l1 = (double)w1 * inv;
                double l2 = (double)w2 * inv;
                double z = l0 * za + l1 * z1 + l2 * z2;
                i32 at = py * im.w + px;
                if (z >= zbuf[at])
                    {
                    continue;
                    }
                zbuf[at] = z;
                if (flat)
                    {
                    im.px[at] = flatColour;
                    }
                else if (oneColour)
                    {
                    im.px[at] = UXModelStyle.lit(ca, l0 * ba + l1 * bb1 + l2 * bb2);
                    }
                else
                    {
                    im.px[at] = UXModelRenderer.blendLit(ca, cb1, cb2, l0, l1, l2, l0 * ba + l1 * bb1 + l2 * bb2);
                    }
                }
            }
        }
    static i64 snap(double v)
        {
        double f = v * 16.0;
        double lim = 1.0e12;
        f = f > lim ? lim : (f < -lim ? -lim : f);
        return f >= 0.0 ? (i64)(f + 0.5) : -(i64)(-f + 0.5);
        }
    // With y down and the triangle's area positive: a top edge is horizontal and runs left (dx < 0),
    // a left edge runs up (dy < 0).
    static bool topLeft(i64 ax, i64 ay, i64 bx, i64 by)
        {
        i64 dx = bx - ax;
        i64 dy = by - ay;
        return (dy == (i64)0 && dx < (i64)0) || dy < (i64)0;
        }
    // A one-pixel line, Bresenham, between screen points (no depth: the wireframe of the faces
    // that look at the viewer).
    static void line(UXImage* im, double ax, double ay, double bx, double by, u32 colour)
        {
        i32 x0 = (i32)(UXModelRenderer.snap(ax) >> (i64)4);
        i32 y0 = (i32)(UXModelRenderer.snap(ay) >> (i64)4);
        i32 x1 = (i32)(UXModelRenderer.snap(bx) >> (i64)4);
        i32 y1 = (i32)(UXModelRenderer.snap(by) >> (i64)4);
        i32 dx = x1 > x0 ? x1 - x0 : x0 - x1;
        i32 dy = y1 > y0 ? y0 - y1 : y1 - y0;
        i32 stepx = x0 < x1 ? (i32)1 : (i32)-1;
        i32 stepy = y0 < y1 ? (i32)1 : (i32)-1;
        i32 err = dx + dy;
        i32 guard = (i32)0;
        while (guard < (i32)100000)
            {
            if (x0 >= (i32)0 && y0 >= (i32)0 && x0 < im.w && y0 < im.h)
                {
                im.px[y0 * im.w + x0] = colour;
                }
            if (x0 == x1 && y0 == y1)
                {
                break;
                }
            i32 e2 = err * (i32)2;
            if (e2 >= dy)
                {
                err = err + dy;
                x0 = x0 + stepx;
                }
            if (e2 <= dx)
                {
                err = err + dx;
                y0 = y0 + stepy;
                }
            guard = guard + (i32)1;
            }
        }

    // FNV-1a over the pixels, for tests: the same image gives the same number on every target.
    static u64 hash(UXImage* im)
        {
        u64 h = (u64)14695981039346656037;
        for (i32 i = (i32)0; i < im.w * im.h; i = i + (i32)1)
            {
            u32 p = im.px[i];
            for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
                {
                h = (h ^ (u64)((p >> (u32)(k * (i32)8)) & (u32)255)) * (u64)1099511628211;
                }
            }
        return h;
        }
    }

// One tick on an axis: where (model units) and what it says.
class UXAxisTick : Object
    {
    double at;
    String* text;
    }

// A label UXAxes3D places: a tick's value or an axis's name, at a screen point, aligned there.
class UXAxisLabel : Object
    {
    String* text;
    i32 axis;      // 0 x, 1 y, 2 z
    bool isName;   // the axis's name, not a tick
    double x;      // the anchor, in view pixels
    double y;
    i32 alignH;    // where the text sits against x: 0 starts there, 1 centred on it, 2 ends there
    i32 alignV;    // ... against y: 0 its top there, 1 centred, 2 its bottom there
    }

// A box round a model with three labelled axes, the app's ticks on each.
//
//     UXAxes3D* ax = new UXAxes3D();
//     ax.setBounds(0, 10, 0, 10, -1, 1);           // or none: the mesh's own bounds
//     ax.setLabel(0, (u8*)"x"); ax.addTick(0, 0.0, (u8*)"0"); ax.addTick(0, 5.0, (u8*)"5") ...
//     modelView.setAxes(ax);
//
// Axes 0, 1, 2 are the model's x, y and z, whichever is up.  The ticks are the app's: their places
// and their words (a date, a unit), so nothing here formats a number.  The box's three faces
// farther from the eye are drawn with their edges and a grid line at each tick, behind the model;
// each axis's tick labels and name go beside the box edge along that axis that is nearest the
// viewer and lowest on screen (for the up axis, leftmost), outside the box, so they stay readable
// as the camera orbits.
class UXAxes3D : Object
    {
    bool hasBounds;
    double b0;    // minX maxX minY maxY minZ maxZ
    double b1;
    double b2;
    double b3;
    double b4;
    double b5;
    String* name0;
    String* name1;
    String* name2;
    Array<UXAxisTick>* ticks0;
    Array<UXAxisTick>* ticks1;
    Array<UXAxisTick>* ticks2;
    bool grid;          // grid lines at the ticks on the far faces
    u32 boxColor;       // 0xAARRGGBB: the far faces' edges
    u32 gridColor;
    u32 textColor;
    i32 textSize;

    void init(void)
        {
        ticks0 = new Array();
        ticks1 = new Array();
        ticks2 = new Array();
        grid = true;
        boxColor = (u32)$FF808080;
        gridColor = (u32)$FFC8C8C8;
        textColor = (u32)$FF303030;
        textSize = (i32)11;
        }

    // ---- what it shows ----------------------------------------------------------------------------
    void setBounds(double x0, double x1, double y0, double y1, double z0, double z1)
        {
        b0 = x0 < x1 ? x0 : x1;
        b1 = x0 < x1 ? x1 : x0;
        b2 = y0 < y1 ? y0 : y1;
        b3 = y0 < y1 ? y1 : y0;
        b4 = z0 < z1 ? z0 : z1;
        b5 = z0 < z1 ? z1 : z0;
        hasBounds = true;
        }
    // Back to the mesh's own bounds.
    void clearBounds(void)
        {
        hasBounds = false;
        }
    void setLabel(i32 axis, u8* text)
        {
        String* s = text != (u8*)0 ? String.withCString(text) : (String*)0;
        if (axis == (i32)0)
            {
            name0 = s;
            }
        else if (axis == (i32)1)
            {
            name1 = s;
            }
        else if (axis == (i32)2)
            {
            name2 = s;
            }
        }
    String* label(i32 axis)
        {
        return axis == (i32)0 ? name0 : (axis == (i32)1 ? name1 : (axis == (i32)2 ? name2 : (String*)0));
        }
    Array<UXAxisTick>* ticks(i32 axis)
        {
        return axis == (i32)0 ? ticks0 : (axis == (i32)1 ? ticks1 : (axis == (i32)2 ? ticks2 : (Array<UXAxisTick>*)0));
        }
    void addTick(i32 axis, double at, u8* text)
        {
        Array<UXAxisTick>* a = self.ticks(axis);
        if (a == (Array<UXAxisTick>*)0)
            {
            return;
            }
        UXAxisTick* t = new UXAxisTick();
        t.at = at;
        t.text = String.withCString(text != (u8*)0 ? text : (u8*)"");
        a.add(t);
        }
    // `n` ticks at once: their places and their words (a nil word list: no words, grid lines only).
    void setTicks(i32 axis, double* at, u8** text, i32 n)
        {
        self.clearTicks(axis);
        for (i32 i = (i32)0; i < n && at != (double*)0; i = i + (i32)1)
            {
            self.addTick(axis, at[i], text != (u8**)0 ? text[i] : (u8*)"");
            }
        }
    void clearTicks(i32 axis)
        {
        if (axis == (i32)0)
            {
            ticks0 = new Array();
            }
        else if (axis == (i32)1)
            {
            ticks1 = new Array();
            }
        else if (axis == (i32)2)
            {
            ticks2 = new Array();
            }
        }
    void setGrid(bool on)
        {
        grid = on;
        }
    void setColors(u32 box, u32 gridLines, u32 text)
        {
        boxColor = box;
        gridColor = gridLines;
        textColor = text;
        }
    void setTextSize(i32 points)
        {
        textSize = points > (i32)4 ? points : (i32)4;
        }

    // ---- geometry ---------------------------------------------------------------------------------
    // The box: its own bounds, else the mesh's (all zero for neither), as minX maxX minY maxY minZ maxZ.
    void boxFor(UXMesh* m, double* out)
        {
        if (hasBounds)
            {
            out[0] = b0;
            out[1] = b1;
            out[2] = b2;
            out[3] = b3;
            out[4] = b4;
            out[5] = b5;
            return;
            }
        bool has = m != (UXMesh*)0 && m.count > (i32)0;
        out[0] = has ? m.minX : 0.0;
        out[1] = has ? m.maxX : 0.0;
        out[2] = has ? m.minY : 0.0;
        out[3] = has ? m.maxY : 0.0;
        out[4] = has ? m.minZ : 0.0;
        out[5] = has ? m.maxZ : 0.0;
        }
    // Whether the box's face on `axis` at side `side` (0 low, 1 high) is one of the far three: the
    // eye is on its inner side.
    static bool farFace(double* bx, double* eye, i32 axis, i32 side)
        {
        return side == (i32)0 ? eye[axis] > bx[axis * (i32)2] : eye[axis] < bx[axis * (i32)2 + (i32)1];
        }
    // A model point on the box: each axis at its low or high side, or at `t` for the axis `free`.
    static void point(double* bx, i32 free, double t, i32 axisA, i32 sideA, i32 axisB, i32 sideB, double* out)
        {
        out[free] = t;
        out[axisA] = bx[axisA * (i32)2 + sideA];
        out[axisB] = bx[axisB * (i32)2 + sideB];
        }
    static void segment(UXImage* im, UXModelProjection* p, double* a, double* b, u32 colour)
        {
        double sa[3];
        double sb[3];
        p.project(a[0], a[1], a[2], &sa[0]);
        p.project(b[0], b[1], b[2], &sb[0]);
        UXModelRenderer.line(im, sa[0], sa[1], sb[0], sb[1], colour);
        }
    // The far faces: grid lines at each tick of the face's two axes, then its edges over them.
    void drawBack(UXImage* im, UXModelProjection* p, UXMesh* m, UXModelCamera* cam)
        {
        double bx[6];
        self.boxFor(m, &bx[0]);
        double eye[3];
        p.eye(&eye[0]);
        double a[3];
        double b[3];
        for (i32 pass = (i32)0; pass < (i32)2; pass = pass + (i32)1)
            {
            for (i32 ax = (i32)0; ax < (i32)3; ax = ax + (i32)1)
                {
                for (i32 side = (i32)0; side < (i32)2; side = side + (i32)1)
                    {
                    if (!UXAxes3D.farFace(&bx[0], &eye[0], ax, side))
                        {
                        continue;
                        }
                    i32 u = (ax + (i32)1) % (i32)3;
                    i32 v = (ax + (i32)2) % (i32)3;
                    if (pass == (i32)0 && grid)
                        {
                        // lines across the face at u's ticks (running along v), and at v's
                        for (i32 q = (i32)0; q < (i32)2; q = q + (i32)1)
                            {
                            i32 along = q == (i32)0 ? v : u;
                            i32 at = q == (i32)0 ? u : v;
                            Array<UXAxisTick>* ts = self.ticks(at);
                            for (u32 i = (u32)0; i < ts.count(); i = i + (u32)1)
                                {
                                double t = ts.get(i).at;
                                if (t < bx[at * (i32)2] || t > bx[at * (i32)2 + (i32)1])
                                    {
                                    continue;
                                    }
                                UXAxes3D.point(&bx[0], at, t, ax, side, along, (i32)0, &a[0]);
                                UXAxes3D.point(&bx[0], at, t, ax, side, along, (i32)1, &b[0]);
                                UXAxes3D.segment(im, p, &a[0], &b[0], gridColor);
                                }
                            }
                        }
                    if (pass == (i32)1)
                        {
                        // the face's four edges: along u at v low and high, along v at u low and high
                        for (i32 e = (i32)0; e < (i32)4; e = e + (i32)1)
                            {
                            i32 along = e < (i32)2 ? u : v;
                            i32 other = e < (i32)2 ? v : u;
                            i32 os = e % (i32)2;
                            UXAxes3D.point(&bx[0], along, bx[along * (i32)2], ax, side, other, os, &a[0]);
                            UXAxes3D.point(&bx[0], along, bx[along * (i32)2 + (i32)1], ax, side, other, os, &b[0]);
                            UXAxes3D.segment(im, p, &a[0], &b[0], boxColor);
                            }
                        }
                    }
                }
            }
        }

    // Where each tick label and axis name goes for this mesh, camera and view size.
    Array<UXAxisLabel>* labels(UXMesh* m, UXModelCamera* cam, i32 w, i32 h)
        {
        Array<UXAxisLabel>* out = new Array();
        if (w <= (i32)0 || h <= (i32)0 || ((m == (UXMesh*)0 || m.count == (i32)0) && !hasBounds))
            {
            return out;
            }
        UXModelProjection* p = UXModelProjection.makeWith(m, self, cam, w, h);
        double bx[6];
        self.boxFor(m, &bx[0]);
        double eye[3];
        p.eye(&eye[0]);
        double centre[3];
        p.project((bx[0] + bx[1]) * 0.5, (bx[2] + bx[3]) * 0.5, (bx[4] + bx[5]) * 0.5, &centre[0]);
        i32 upAxis = cam.up == (i32)2 ? (i32)2 : (i32)1;
        double pa[3];
        double pb[3];
        double sa[3];
        double sb[3];
        for (i32 ax = (i32)0; ax < (i32)3; ax = ax + (i32)1)
            {
            i32 u = (ax + (i32)1) % (i32)3;
            i32 v = (ax + (i32)2) % (i32)3;
            // of the four edges along this axis, the best: one between a far face and a near one
            // (on the outline), lowest on screen, or leftmost for the up axis
            i32 bestSu = (i32)-1;
            i32 bestSv = (i32)0;
            double bestScore = 0.0;
            bool bestOutline = false;
            for (i32 su = (i32)0; su < (i32)2; su = su + (i32)1)
                {
                for (i32 sv = (i32)0; sv < (i32)2; sv = sv + (i32)1)
                    {
                    bool fu = UXAxes3D.farFace(&bx[0], &eye[0], u, su);
                    bool fv = UXAxes3D.farFace(&bx[0], &eye[0], v, sv);
                    bool outline = fu != fv;
                    UXAxes3D.point(&bx[0], ax, (bx[ax * (i32)2] + bx[ax * (i32)2 + (i32)1]) * 0.5, u, su, v, sv, &pa[0]);
                    p.project(pa[0], pa[1], pa[2], &sa[0]);
                    double score = ax == upAxis ? -sa[0] : sa[1];
                    if (bestSu < (i32)0 || (outline && !bestOutline) || (outline == bestOutline && score > bestScore))
                        {
                        bestSu = su;
                        bestSv = sv;
                        bestScore = score;
                        bestOutline = outline;
                        }
                    }
                }
            // the labels go outward from the box's middle, past the edge
            UXAxes3D.point(&bx[0], ax, bx[ax * (i32)2], u, bestSu, v, bestSv, &pa[0]);
            UXAxes3D.point(&bx[0], ax, bx[ax * (i32)2 + (i32)1], u, bestSu, v, bestSv, &pb[0]);
            p.project(pa[0], pa[1], pa[2], &sa[0]);
            p.project(pb[0], pb[1], pb[2], &sb[0]);
            double mx = (sa[0] + sb[0]) * 0.5;
            double my = (sa[1] + sb[1]) * 0.5;
            double dx = mx - centre[0];
            double dy = my - centre[1];
            // keep only the part across the edge's own direction, so labels sit beside it
            double ex = sb[0] - sa[0];
            double ey = sb[1] - sa[1];
            double el = Math.sqrt(ex * ex + ey * ey);
            if (el > 1.0e-9)
                {
                ex = ex / el;
                ey = ey / el;
                double along = dx * ex + dy * ey;
                dx = dx - along * ex;
                dy = dy - along * ey;
                }
            double dl = Math.sqrt(dx * dx + dy * dy);
            if (dl < 1.0e-9)
                {
                dx = ax == upAxis ? -1.0 : 0.0;
                dy = ax == upAxis ? 0.0 : 1.0;
                dl = 1.0;
                }
            dx = dx / dl;
            dy = dy / dl;
            i32 alH = dx < -0.38 ? (i32)2 : (dx > 0.38 ? (i32)0 : (i32)1);
            i32 alV = dy > 0.38 ? (i32)0 : (dy < -0.38 ? (i32)2 : (i32)1);
            double gap = (double)textSize * 0.6 + 2.0;
            Array<UXAxisTick>* ts = self.ticks(ax);
            for (u32 i = (u32)0; i < ts.count(); i = i + (u32)1)
                {
                UXAxisTick* t = ts.get(i);
                if (t.text == (String*)0 || t.text.byteLength() == (u32)0 || t.at < bx[ax * (i32)2] || t.at > bx[ax * (i32)2 + (i32)1])
                    {
                    continue;
                    }
                UXAxes3D.point(&bx[0], ax, t.at, u, bestSu, v, bestSv, &pa[0]);
                p.project(pa[0], pa[1], pa[2], &sa[0]);
                UXAxisLabel* l = new UXAxisLabel();
                l.text = t.text;
                l.axis = ax;
                l.x = sa[0] + dx * gap;
                l.y = sa[1] + dy * gap;
                l.alignH = alH;
                l.alignV = alV;
                out.add(l);
                }
            String* nm = self.label(ax);
            if (nm != (String*)0 && nm.byteLength() > (u32)0)
                {
                UXAxisLabel* l = new UXAxisLabel();
                l.text = nm;
                l.axis = ax;
                l.isName = true;
                double far = gap + (double)textSize * 2.6;
                l.x = mx + dx * far;
                l.y = my + dy * far;
                l.alignH = alH;
                l.alignV = alV;
                out.add(l);
                }
            }
        return out;
        }
    }
