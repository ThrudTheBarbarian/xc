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
// fixed lens.  y is up in model space.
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
    void init(void)
        {
        self.reset();
        }
    // A three-quarter view from above, front and right: how a part is usually first shown.
    void reset(void)
        {
        yaw = 0.6;
        pitch = 0.45;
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
        UXModelProjection* p = new UXModelProjection();
        p.cx = m.centreX();
        p.cy = m.centreY();
        p.cz = m.centreZ();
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
        double rad = m.radius() > 0.0 ? m.radius() : 1.0;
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
    }

class UXModelRenderer
    {
    // The mesh seen through the camera, w x h, as a UXImage.
    static UXImage* render(UXMesh* m, UXModelCamera* cam, UXModelStyle* st, i32 w, i32 h)
        {
        UXImage* im = UXImage.make(w, h);
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            im.px[i] = st.background;
            }
        if (m == (UXMesh*)0 || m.count == (i32)0 || w <= (i32)0 || h <= (i32)0)
            {
            return im;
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
        // each corner's brightness: the face's (flat) or the corner's averaged normal (smooth)
        double* bright = new double[(u32)nv];
        double* vn = st.smooth ? UXModelRenderer.cornerNormals(m) : (double*)0;
        for (i32 t = (i32)0; t < m.count; t = t + (i32)1)
            {
            for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
                {
                double nx = vn != (double*)0 ? vn[(t * (i32)3 + k) * (i32)3] : m.n[t * (i32)3];
                double ny = vn != (double*)0 ? vn[(t * (i32)3 + k) * (i32)3 + (i32)1] : m.n[t * (i32)3 + (i32)1];
                double nz = vn != (double*)0 ? vn[(t * (i32)3 + k) * (i32)3 + (i32)2] : m.n[t * (i32)3 + (i32)2];
                p.normalToCamera(nx, ny, nz, &c[0]);
                bright[t * (i32)3 + k] = st.shade(c[0], c[1], c[2]);
                }
            }
        if (st.wireframe)
            {
            for (i32 t = (i32)0; t < m.count; t = t + (i32)1)
                {
                if (UXModelRenderer.facing(sx, sy, t))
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
            if (UXModelRenderer.facing(sx, sy, t))
                {
                UXModelRenderer.fill(im, zbuf, sx, sy, sz, bright, t * (i32)3, st);
                }
            }
        return im;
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
    static void fill(UXImage* im, double* zbuf, double* sx, double* sy, double* sz, double* bright, i32 a, UXModelStyle* st)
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
        bool flat = ba == bb1 && ba == bb2;
        u32 flatColour = UXModelStyle.lit(st.part, ba);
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
                im.px[at] = flat ? flatColour : UXModelStyle.lit(st.part, l0 * ba + l1 * bb1 + l2 * bb2);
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
