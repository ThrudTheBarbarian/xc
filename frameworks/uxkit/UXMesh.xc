// UXMesh.xc — a triangle mesh read from STL (binary or ASCII): its triangles, a normal for each,
// and its bounds.  The model UXModelView draws; nothing here draws, so it is tested headless.
//
//     UXMesh* m = UXMesh.fromSTL(bytes, length, (u8*)"bracket.stl");   // nil: not an STL
//     m.triangleCount(); m.width(); m.height(); m.depth();
//
// BINARY OR ASCII.  A binary STL is an 80-byte header, a u32 count and 50 bytes a triangle, so
// its length says exactly what it is; that is checked FIRST, because a binary file is allowed to
// begin with the word "solid" too.  Anything else is read as ASCII ("solid … facet normal … outer
// loop / vertex x y z ×3 / endloop / endfacet … endsolid"), and refused if it has no complete
// facet or a facet is cut short.  A truncated binary file has the wrong length and is not ASCII
// either, so it is refused.
//
// NORMALS.  A file's own normal is kept when it is a unit-ish vector; a zero or missing one is
// computed from the triangle's winding (right-handed, counter-clockwise from outside), which is
// what every STL writer means.  computeNormals() recomputes them all.
//
// COLOURS.  A mesh may carry a colour for each triangle's corners (0xAARRGGBB), set a corner, a
// face or all at once; then those colours replace the view's part colour, still lit, blended
// across each triangle.  colorByHeight paints every corner from a UXColorMap by one coordinate,
// e.g. a surface z = f(x, y) by its height:
//
//     m.colorByHeight(UXColorMap.viridis(), 2, m.minZ, m.maxZ);
//
// A mesh with no colours draws exactly as before.
#import "Foundation.xc"
#import <Math.xc>
#import "UXColorMap.xc"

class UXMesh : Object
    {
    u8* name;
    i32 count;   // triangles
    double* v;   // 9 a triangle: x0 y0 z0 x1 y1 z1 x2 y2 z2
    double* n;   // 3 a triangle: the face normal, unit length (0,0,0 for a degenerate one)
    double minX;
    double minY;
    double minZ;
    double maxX;
    double maxY;
    double maxZ;
    i32 cap;     // triangles the arrays hold
    u32* vc;     // 3 a triangle, 0xAARRGGBB, or nil: no colours of its own

    i32 triangleCount(void)
        {
        return count;
        }
    double width(void)
        {
        return count > (i32)0 ? maxX - minX : 0.0;
        }
    double height(void)
        {
        return count > (i32)0 ? maxY - minY : 0.0;
        }
    double depth(void)
        {
        return count > (i32)0 ? maxZ - minZ : 0.0;
        }
    double centreX(void)
        {
        return (minX + maxX) * 0.5;
        }
    double centreY(void)
        {
        return (minY + maxY) * 0.5;
        }
    double centreZ(void)
        {
        return (minZ + maxZ) * 0.5;
        }
    // Half the bounding box's diagonal: a sphere round the centre that holds the whole model.
    double radius(void)
        {
        double w = self.width();
        double h = self.height();
        double d = self.depth();
        return Math.sqrt(w * w + h * h + d * d) * 0.5;
        }
    // One triangle's corner c (0..2), axis a (0..2).
    double vertex(i32 t, i32 c, i32 a)
        {
        return v[t * (i32)9 + c * (i32)3 + a];
        }
    double normal(i32 t, i32 a)
        {
        return n[t * (i32)3 + a];
        }

    // ---- making one ---------------------------------------------------------------------------------
    static UXMesh* withCapacity(i32 triangles, u8* nm)
        {
        UXMesh* m = new UXMesh();
        m.name = nm != (u8*)0 ? nm : (u8*)"";
        m.count = (i32)0;
        i32 cap = triangles > (i32)0 ? triangles : (i32)1;
        m.v = new double[(u32)(cap * (i32)9)];
        m.n = new double[(u32)(cap * (i32)3)];
        m.cap = cap;
        return m;
        }
    // From code: a triangle with its corners counter-clockwise seen from outside.  Grows nothing:
    // make the mesh withCapacity the number of triangles first.
    void addTriangle(double x0, double y0, double z0, double x1, double y1, double z1, double x2, double y2, double z2)
        {
        i32 b = count * (i32)9;
        v[b] = x0;
        v[b + (i32)1] = y0;
        v[b + (i32)2] = z0;
        v[b + (i32)3] = x1;
        v[b + (i32)4] = y1;
        v[b + (i32)5] = z1;
        v[b + (i32)6] = x2;
        v[b + (i32)7] = y2;
        v[b + (i32)8] = z2;
        n[count * (i32)3] = 0.0;
        n[count * (i32)3 + (i32)1] = 0.0;
        n[count * (i32)3 + (i32)2] = 0.0;
        count = count + (i32)1;
        self.faceNormal(count - (i32)1);
        // The bounds grow by the three new corners alone, so building a mesh triangle by triangle stays
        // linear in its size (a full bound() pass per triangle made it quadratic).
        if (count == (i32)1)
            {
            minX = x0;
            minY = y0;
            minZ = z0;
            maxX = x0;
            maxY = y0;
            maxZ = z0;
            }
        self.widen(x0, y0, z0);
        self.widen(x1, y1, z1);
        self.widen(x2, y2, z2);
        }
    void widen(double x, double y, double z)
        {
        minX = x < minX ? x : minX;
        minY = y < minY ? y : minY;
        minZ = z < minZ ? z : minZ;
        maxX = x > maxX ? x : maxX;
        maxY = y > maxY ? y : maxY;
        maxZ = z > maxZ ? z : maxZ;
        }

    // ---- colours ----------------------------------------------------------------------------------
    bool hasColors(void)
        {
        return vc != (u32*)0;
        }
    // The colour of triangle t's corner k (0..2); 0 when the mesh has none.
    u32 cornerColor(i32 t, i32 k)
        {
        if (vc == (u32*)0 || t < (i32)0 || t >= count || k < (i32)0 || k > (i32)2)
            {
            return (u32)0;
            }
        return vc[t * (i32)3 + k];
        }
    // The first colour set gives every other corner the part colour's stand-in, opaque mid grey,
    // until it too is set.
    void ensureColors(void)
        {
        if (vc != (u32*)0)
            {
            return;
            }
        i32 c = cap > count ? cap : count;
        c = c > (i32)0 ? c : (i32)1;
        vc = new u32[(u32)(c * (i32)3)];
        for (i32 i = (i32)0; i < c * (i32)3; i = i + (i32)1)
            {
            vc[i] = (u32)$FF808080;
            }
        }
    void setCornerColor(i32 t, i32 k, u32 argb)
        {
        if (t < (i32)0 || t >= count || k < (i32)0 || k > (i32)2)
            {
            return;
            }
        self.ensureColors();
        vc[t * (i32)3 + k] = argb;
        }
    void setFaceColor(i32 t, u32 argb)
        {
        for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
            {
            self.setCornerColor(t, k, argb);
            }
        }
    // `n` corner colours in triangle order (corner 0, 1, 2 of triangle 0, then triangle 1 ...); at
    // most 3 x triangleCount() are used.
    void setCornerColors(u32* argb, i32 n)
        {
        if (argb == (u32*)0)
            {
            return;
            }
        i32 lim = n < count * (i32)3 ? n : count * (i32)3;
        for (i32 i = (i32)0; i < lim; i = i + (i32)1)
            {
            self.setCornerColor(i / (i32)3, i % (i32)3, argb[i]);
            }
        }
    // `n` face colours, one a triangle.
    void setFaceColors(u32* argb, i32 n)
        {
        if (argb == (u32*)0)
            {
            return;
            }
        i32 lim = n < count ? n : count;
        for (i32 t = (i32)0; t < lim; t = t + (i32)1)
            {
            self.setFaceColor(t, argb[t]);
            }
        }
    // Every corner coloured from `map` by its coordinate on `axis` (0 x, 1 y, 2 z), lo at the map's
    // first stop and hi at its last: a surface coloured by height, a part by depth.
    void colorByHeight(UXColorMap* map, i32 axis, double lo, double hi)
        {
        if (map == (UXColorMap*)0 || axis < (i32)0 || axis > (i32)2 || count == (i32)0)
            {
            return;
            }
        self.ensureColors();
        for (i32 i = (i32)0; i < count * (i32)3; i = i + (i32)1)
            {
            vc[i] = map.colorFor(v[i * (i32)3 + axis], lo, hi);
            }
        }
    void clearColors(void)
        {
        vc = (u32*)0;
        }

    // ---- reading STL ----------------------------------------------------------------------------------
    static UXMesh* fromSTL(u8* bytes, i32 len, u8* nm)
        {
        if (bytes == (u8*)0 || len <= (i32)0)
            {
            return (UXMesh*)0;
            }
        if (len >= (i32)84)
            {
            u32 tris = UXMesh.u32At(bytes, (i32)80);
            if (tris > (u32)0 && tris <= (u32)50000000 && (i64)len == (i64)84 + (i64)tris * (i64)50)
                {
                return UXMesh.fromBinary(bytes, (i32)tris, nm);
                }
            }
        return UXMesh.fromASCII(bytes, len, nm);
        }
    static u32 u32At(u8* p, i32 at)
        {
        return (u32)p[at] | ((u32)p[at + (i32)1] << (u32)8) | ((u32)p[at + (i32)2] << (u32)16) | ((u32)p[at + (i32)3] << (u32)24);
        }
    // An IEEE single, little-endian, as a double.
    static double f32At(u8* p, i32 at)
        {
        u32 bits = UXMesh.u32At(p, at);
        float f = (float)0;
        float* fp = (float*)&bits;
        f = *fp;
        return (double)f;
        }
    static UXMesh* fromBinary(u8* bytes, i32 tris, u8* nm)
        {
        UXMesh* m = UXMesh.withCapacity(tris, nm);
        for (i32 t = (i32)0; t < tris; t = t + (i32)1)
            {
            i32 at = (i32)84 + t * (i32)50;
            for (i32 k = (i32)0; k < (i32)9; k = k + (i32)1)
                {
                m.v[t * (i32)9 + k] = UXMesh.f32At(bytes, at + (i32)12 + k * (i32)4);
                }
            for (i32 a = (i32)0; a < (i32)3; a = a + (i32)1)
                {
                m.n[t * (i32)3 + a] = UXMesh.f32At(bytes, at + a * (i32)4);
                }
            if (!UXMesh.finite9(m.v, t * (i32)9))
                {
                return (UXMesh*)0; // NaN or infinite corners: not a model
                }
            }
        m.count = tris;
        m.keepOrComputeNormals();
        m.bound();
        return m;
        }
    static bool finite9(double* p, i32 at)
        {
        for (i32 k = (i32)0; k < (i32)9; k = k + (i32)1)
            {
            double x = p[at + k];
            if (x != x || x > 1.0e30 || x < -1.0e30)
                {
                return false;
                }
            }
        return true;
        }

    // ASCII: a hand-written reader, the same on every target (no strtod, whose rounding is the C
    // library's).  Words are separated by any white space; keywords are matched case-insensitively.
    static bool isSpace(u8 c)
        {
        return c == (u8)32 || c == (u8)9 || c == (u8)10 || c == (u8)13 || c == (u8)12 || c == (u8)11;
        }
    static i32 skipSpace(u8* p, i32 at, i32 len)
        {
        while (at < len && UXMesh.isSpace(p[at]))
            {
            at = at + (i32)1;
            }
        return at;
        }
    static i32 wordEnd(u8* p, i32 at, i32 len)
        {
        while (at < len && !UXMesh.isSpace(p[at]))
            {
            at = at + (i32)1;
            }
        return at;
        }
    static bool wordIs(u8* p, i32 at, i32 end, u8* w)
        {
        i32 i = (i32)0;
        while (at + i < end && w[i] != (u8)0)
            {
            u8 c = p[at + i];
            if (c >= (u8)65 && c <= (u8)90)
                {
                c = c + (u8)32;
                }
            if (c != w[i])
                {
                return false;
                }
            i = i + (i32)1;
            }
        return at + i == end && w[i] == (u8)0;
        }
    // A decimal number [sign] digits [. digits] [e [sign] digits] filling the word, or false.
    static bool number(u8* p, i32 at, i32 end, double* out)
        {
        i32 i = at;
        bool neg = false;
        if (i < end && (p[i] == (u8)45 || p[i] == (u8)43))
            {
            neg = p[i] == (u8)45;
            i = i + (i32)1;
            }
        double mant = 0.0;
        i32 digits = (i32)0;
        i32 scale = (i32)0;
        while (i < end && p[i] >= (u8)48 && p[i] <= (u8)57)
            {
            mant = mant * 10.0 + (double)(i32)(p[i] - (u8)48);
            digits = digits + (i32)1;
            i = i + (i32)1;
            }
        if (i < end && p[i] == (u8)46)
            {
            i = i + (i32)1;
            while (i < end && p[i] >= (u8)48 && p[i] <= (u8)57)
                {
                mant = mant * 10.0 + (double)(i32)(p[i] - (u8)48);
                scale = scale - (i32)1;
                digits = digits + (i32)1;
                i = i + (i32)1;
                }
            }
        if (digits == (i32)0)
            {
            return false;
            }
        if (i < end && (p[i] == (u8)101 || p[i] == (u8)69))
            {
            i = i + (i32)1;
            bool eneg = false;
            if (i < end && (p[i] == (u8)45 || p[i] == (u8)43))
                {
                eneg = p[i] == (u8)45;
                i = i + (i32)1;
                }
            i32 e = (i32)0;
            i32 ed = (i32)0;
            while (i < end && p[i] >= (u8)48 && p[i] <= (u8)57)
                {
                if (e < (i32)400)
                    {
                    e = e * (i32)10 + (i32)(p[i] - (u8)48);
                    }
                ed = ed + (i32)1;
                i = i + (i32)1;
                }
            if (ed == (i32)0)
                {
                return false;
                }
            scale = eneg ? scale - e : scale + e;
            }
        if (i != end || scale < (i32)-60 || scale > (i32)60)
            {
            return false;
            }
        double r = mant;
        if (scale > (i32)0)
            {
            for (i32 k = (i32)0; k < scale; k = k + (i32)1)
                {
                r = r * 10.0;
                }
            }
        else
            {
            double d = 1.0;
            for (i32 k = scale; k < (i32)0; k = k + (i32)1)
                {
                d = d * 10.0;
                }
            r = r / d;
            }
        *out = neg ? -r : r;
        return true;
        }
    static UXMesh* fromASCII(u8* p, i32 len, u8* nm)
        {
        i32 at = UXMesh.skipSpace(p, (i32)0, len);
        i32 e = UXMesh.wordEnd(p, at, len);
        if (!UXMesh.wordIs(p, at, e, (u8*)"solid"))
            {
            return (UXMesh*)0;
            }
        // count the facets first, so the arrays are made once
        i32 facets = (i32)0;
        for (i32 i = (i32)0; i + (i32)5 <= len; i = i + (i32)1)
            {
            if ((i == (i32)0 || UXMesh.isSpace(p[i - (i32)1])) && UXMesh.wordIs(p, i, UXMesh.wordEnd(p, i, len), (u8*)"facet"))
                {
                facets = facets + (i32)1;
                }
            }
        if (facets == (i32)0)
            {
            return (UXMesh*)0;
            }
        UXMesh* m = UXMesh.withCapacity(facets, nm);
        at = e;
        while (true)
            {
            at = UXMesh.skipSpace(p, at, len);
            if (at >= len)
                {
                break;
                }
            e = UXMesh.wordEnd(p, at, len);
            if (UXMesh.wordIs(p, at, e, (u8*)"endsolid"))
                {
                break;
                }
            if (!UXMesh.wordIs(p, at, e, (u8*)"facet"))
                {
                at = e; // the solid's name, or words between facets
                continue;
                }
            // facet normal nx ny nz
            double nv[3];
            at = UXMesh.skipSpace(p, e, len);
            e = UXMesh.wordEnd(p, at, len);
            if (!UXMesh.wordIs(p, at, e, (u8*)"normal"))
                {
                return (UXMesh*)0;
                }
            for (i32 a = (i32)0; a < (i32)3; a = a + (i32)1)
                {
                at = UXMesh.skipSpace(p, e, len);
                e = UXMesh.wordEnd(p, at, len);
                if (!UXMesh.number(p, at, e, &nv[a]))
                    {
                    return (UXMesh*)0;
                    }
                }
            // outer loop
            at = UXMesh.skipSpace(p, e, len);
            e = UXMesh.wordEnd(p, at, len);
            if (!UXMesh.wordIs(p, at, e, (u8*)"outer"))
                {
                return (UXMesh*)0;
                }
            at = UXMesh.skipSpace(p, e, len);
            e = UXMesh.wordEnd(p, at, len);
            if (!UXMesh.wordIs(p, at, e, (u8*)"loop"))
                {
                return (UXMesh*)0;
                }
            i32 t = m.count;
            for (i32 c = (i32)0; c < (i32)3; c = c + (i32)1)
                {
                at = UXMesh.skipSpace(p, e, len);
                e = UXMesh.wordEnd(p, at, len);
                if (!UXMesh.wordIs(p, at, e, (u8*)"vertex"))
                    {
                    return (UXMesh*)0;
                    }
                for (i32 a = (i32)0; a < (i32)3; a = a + (i32)1)
                    {
                    at = UXMesh.skipSpace(p, e, len);
                    e = UXMesh.wordEnd(p, at, len);
                    if (!UXMesh.number(p, at, e, &m.v[t * (i32)9 + c * (i32)3 + a]))
                        {
                        return (UXMesh*)0;
                        }
                    }
                }
            // endloop endfacet
            at = UXMesh.skipSpace(p, e, len);
            e = UXMesh.wordEnd(p, at, len);
            if (!UXMesh.wordIs(p, at, e, (u8*)"endloop"))
                {
                return (UXMesh*)0;
                }
            at = UXMesh.skipSpace(p, e, len);
            e = UXMesh.wordEnd(p, at, len);
            if (!UXMesh.wordIs(p, at, e, (u8*)"endfacet"))
                {
                return (UXMesh*)0;
                }
            m.n[t * (i32)3] = nv[0];
            m.n[t * (i32)3 + (i32)1] = nv[1];
            m.n[t * (i32)3 + (i32)2] = nv[2];
            m.count = t + (i32)1;
            at = e;
            }
        if (m.count == (i32)0)
            {
            return (UXMesh*)0;
            }
        m.keepOrComputeNormals();
        m.bound();
        return m;
        }

    // ---- normals and bounds ---------------------------------------------------------------------------
    // The triangle's own normal from its winding, unit length; a degenerate triangle gets (0,0,0).
    void faceNormal(i32 t)
        {
        i32 b = t * (i32)9;
        double ux = v[b + (i32)3] - v[b];
        double uy = v[b + (i32)4] - v[b + (i32)1];
        double uz = v[b + (i32)5] - v[b + (i32)2];
        double wx = v[b + (i32)6] - v[b];
        double wy = v[b + (i32)7] - v[b + (i32)1];
        double wz = v[b + (i32)8] - v[b + (i32)2];
        double nx = uy * wz - uz * wy;
        double ny = uz * wx - ux * wz;
        double nz = ux * wy - uy * wx;
        double l = Math.sqrt(nx * nx + ny * ny + nz * nz);
        if (l > 0.0)
            {
            nx = nx / l;
            ny = ny / l;
            nz = nz / l;
            }
        n[t * (i32)3] = nx;
        n[t * (i32)3 + (i32)1] = ny;
        n[t * (i32)3 + (i32)2] = nz;
        }
    // Every normal from its triangle's winding.
    void computeNormals(void)
        {
        for (i32 t = (i32)0; t < count; t = t + (i32)1)
            {
            self.faceNormal(t);
            }
        }
    // A file's normal is kept when it is close to unit length and on the winding's side; otherwise
    // (zero, garbage, or pointing in) it is computed.
    void keepOrComputeNormals(void)
        {
        for (i32 t = (i32)0; t < count; t = t + (i32)1)
            {
            double fx = n[t * (i32)3];
            double fy = n[t * (i32)3 + (i32)1];
            double fz = n[t * (i32)3 + (i32)2];
            double l2 = fx * fx + fy * fy + fz * fz;
            self.faceNormal(t);
            double cx = n[t * (i32)3];
            double cy = n[t * (i32)3 + (i32)1];
            double cz = n[t * (i32)3 + (i32)2];
            if (l2 > 0.81 && l2 < 1.21 && fx * cx + fy * cy + fz * cz > 0.0)
                {
                double l = Math.sqrt(l2);
                n[t * (i32)3] = fx / l;
                n[t * (i32)3 + (i32)1] = fy / l;
                n[t * (i32)3 + (i32)2] = fz / l;
                }
            }
        }
    void bound(void)
        {
        if (count == (i32)0)
            {
            minX = 0.0;
            minY = 0.0;
            minZ = 0.0;
            maxX = 0.0;
            maxY = 0.0;
            maxZ = 0.0;
            return;
            }
        minX = v[0];
        minY = v[1];
        minZ = v[2];
        maxX = v[0];
        maxY = v[1];
        maxZ = v[2];
        for (i32 i = (i32)0; i < count * (i32)3; i = i + (i32)1)
            {
            double x = v[i * (i32)3];
            double y = v[i * (i32)3 + (i32)1];
            double z = v[i * (i32)3 + (i32)2];
            minX = x < minX ? x : minX;
            minY = y < minY ? y : minY;
            minZ = z < minZ ? z : minZ;
            maxX = x > maxX ? x : maxX;
            maxY = y > maxY ? y : maxY;
            maxZ = z > maxZ ? z : maxZ;
            }
        }

    // ---- shapes for tests and examples ----------------------------------------------------------------
    // An axis-aligned box from (x0,y0,z0) to (x1,y1,z1): 12 triangles, wound outwards.
    static UXMesh* box(double x0, double y0, double z0, double x1, double y1, double z1, u8* nm)
        {
        UXMesh* m = UXMesh.withCapacity((i32)12, nm);
        // -z and +z
        m.addTriangle(x0, y0, z0, x0, y1, z0, x1, y1, z0);
        m.addTriangle(x0, y0, z0, x1, y1, z0, x1, y0, z0);
        m.addTriangle(x0, y0, z1, x1, y0, z1, x1, y1, z1);
        m.addTriangle(x0, y0, z1, x1, y1, z1, x0, y1, z1);
        // -y and +y
        m.addTriangle(x0, y0, z0, x1, y0, z0, x1, y0, z1);
        m.addTriangle(x0, y0, z0, x1, y0, z1, x0, y0, z1);
        m.addTriangle(x0, y1, z0, x0, y1, z1, x1, y1, z1);
        m.addTriangle(x0, y1, z0, x1, y1, z1, x1, y1, z0);
        // -x and +x
        m.addTriangle(x0, y0, z0, x0, y0, z1, x0, y1, z1);
        m.addTriangle(x0, y0, z0, x0, y1, z1, x0, y1, z0);
        m.addTriangle(x1, y0, z0, x1, y1, z0, x1, y1, z1);
        m.addTriangle(x1, y0, z0, x1, y1, z1, x1, y0, z1);
        return m;
        }
    // A sphere of `r` round the origin: an octahedron split `levels` times, each new corner pushed
    // out to the radius (8 * 4^levels triangles).  The same triangles on every target.
    static UXMesh* sphere(double r, i32 levels, u8* nm)
        {
        i32 tris = (i32)8;
        for (i32 l = (i32)0; l < levels; l = l + (i32)1)
            {
            tris = tris * (i32)4;
            }
        UXMesh* a = UXMesh.withCapacity((i32)8, nm);
        a.addTriangle(r, 0.0, 0.0, 0.0, r, 0.0, 0.0, 0.0, r);
        a.addTriangle(0.0, r, 0.0, -r, 0.0, 0.0, 0.0, 0.0, r);
        a.addTriangle(-r, 0.0, 0.0, 0.0, -r, 0.0, 0.0, 0.0, r);
        a.addTriangle(0.0, -r, 0.0, r, 0.0, 0.0, 0.0, 0.0, r);
        a.addTriangle(r, 0.0, 0.0, 0.0, 0.0, -r, 0.0, r, 0.0);
        a.addTriangle(0.0, r, 0.0, 0.0, 0.0, -r, -r, 0.0, 0.0);
        a.addTriangle(-r, 0.0, 0.0, 0.0, 0.0, -r, 0.0, -r, 0.0);
        a.addTriangle(0.0, -r, 0.0, 0.0, 0.0, -r, r, 0.0, 0.0);
        for (i32 l = (i32)0; l < levels; l = l + (i32)1)
            {
            UXMesh* b = UXMesh.withCapacity(a.count * (i32)4, nm);
            for (i32 t = (i32)0; t < a.count; t = t + (i32)1)
                {
                double p[18];
                for (i32 k = (i32)0; k < (i32)9; k = k + (i32)1)
                    {
                    p[k] = a.v[t * (i32)9 + k];
                    }
                // midpoints 01, 12, 20 pushed out to r
                for (i32 e = (i32)0; e < (i32)3; e = e + (i32)1)
                    {
                    i32 c0 = e * (i32)3;
                    i32 c1 = ((e + (i32)1) % (i32)3) * (i32)3;
                    double mx = (p[c0] + p[c1]) * 0.5;
                    double my = (p[c0 + (i32)1] + p[c1 + (i32)1]) * 0.5;
                    double mz = (p[c0 + (i32)2] + p[c1 + (i32)2]) * 0.5;
                    double s = r / Math.sqrt(mx * mx + my * my + mz * mz);
                    p[(i32)9 + e * (i32)3] = mx * s;
                    p[(i32)9 + e * (i32)3 + (i32)1] = my * s;
                    p[(i32)9 + e * (i32)3 + (i32)2] = mz * s;
                    }
                // corners 0,1,2 and midpoints m01=3, m12=4, m20=5 (in units of 3 doubles)
                b.tri6(p, (i32)0, (i32)3, (i32)5);
                b.tri6(p, (i32)3, (i32)1, (i32)4);
                b.tri6(p, (i32)5, (i32)4, (i32)2);
                b.tri6(p, (i32)3, (i32)4, (i32)5);
                }
            a = b;
            }
        return a;
        }
    void tri6(double* p, i32 i, i32 j, i32 k)
        {
        self.addTriangle(p[i * (i32)3], p[i * (i32)3 + (i32)1], p[i * (i32)3 + (i32)2],
                         p[j * (i32)3], p[j * (i32)3 + (i32)1], p[j * (i32)3 + (i32)2],
                         p[k * (i32)3], p[k * (i32)3 + (i32)1], p[k * (i32)3 + (i32)2]);
        }
    // The mesh as a binary STL (for tests, and an app that saves what it built).
    Data* toBinarySTL(void)
        {
        Data* d = Data.withCapacity((u32)(84 + count * (i32)50));
        for (i32 i = (i32)0; i < (i32)80; i = i + (i32)1)
            {
            d.appendByte((u8)0);
            }
        UXMesh.putU32(d, (u32)count);
        for (i32 t = (i32)0; t < count; t = t + (i32)1)
            {
            for (i32 a = (i32)0; a < (i32)3; a = a + (i32)1)
                {
                UXMesh.putF32(d, n[t * (i32)3 + a]);
                }
            for (i32 k = (i32)0; k < (i32)9; k = k + (i32)1)
                {
                UXMesh.putF32(d, v[t * (i32)9 + k]);
                }
            d.appendByte((u8)0);
            d.appendByte((u8)0);
            }
        return d;
        }
    static void putU32(Data* d, u32 x)
        {
        d.appendByte((u8)(x & (u32)255));
        d.appendByte((u8)((x >> (u32)8) & (u32)255));
        d.appendByte((u8)((x >> (u32)16) & (u32)255));
        d.appendByte((u8)((x >> (u32)24) & (u32)255));
        }
    static void putF32(Data* d, double x)
        {
        float f = (float)x;
        u32* up = (u32*)&f;
        UXMesh.putU32(d, *up);
        }
    }
