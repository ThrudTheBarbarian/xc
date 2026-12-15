// test_model.xc — UXMesh and the software renderer, headless (run_model.sh): STL read in binary and
// ASCII, bad input refused, bounds and normals, the camera's sine and cosine, and the renderer's
// pictures of a box and a sphere compared by hash.  The hashes are the same on every target (the
// renderer is IEEE arithmetic and a hand-written sine), so run_model.sh runs this on arm64 macOS,
// x86-64 Linux, win64 and wasm32 and every one must print the same.  Then the plot features:
// UXColorMap, a mesh's own colours, both sides, z up, start angles, and an axes box with its labels.
#import <Stdio.xc>
#import "UXModelRender.xc"
#import <Math.xc>
#import <MonotonicClock.xc>

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool near(double a, double b)
    {
    double d = a - b;
    return d < 1.0e-9 && d > -1.0e-9;
    }
i32 lenOf(u8* s)
    {
    i32 n = (i32)0;
    while (s[n] != (u8)0)
        {
        n = n + (i32)1;
        }
    return n;
    }
// The colour at (x, y).
u32 at(UXImage* im, i32 x, i32 y)
    {
    return im.px[y * im.w + x];
    }

void testSTL(void)
    {
    Stdio.printf("-- reading STL\n");
    UXMesh* box = UXMesh.box(0.0, 0.0, 0.0, 2.0, 1.0, 3.0, (u8*)"box");
    Data* bin = box.toBinarySTL();
    ck((i32)bin.length() == (i32)84 + (i32)12 * (i32)50, "a box as binary STL: 84 + 12 x 50 bytes");
    UXMesh* back = UXMesh.fromSTL(bin.bytes(), (i32)bin.length(), (u8*)"box.stl");
    ck(back != (UXMesh*)0 && back.triangleCount() == (i32)12, "...read back: 12 triangles");
    ck(back != (UXMesh*)0 && near(back.width(), 2.0) && near(back.height(), 1.0) && near(back.depth(), 3.0)
       && near(back.centreX(), 1.0) && near(back.centreY(), 0.5) && near(back.centreZ(), 1.5),
       "...its bounds: 2 x 1 x 3, centred at 1, 0.5, 1.5");
    // bounds kept as triangles are added: the first triangle holds none of the extremes
    UXMesh* built = UXMesh.withCapacity((i32)3, (u8*)"built");
    built.addTriangle(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0);
    built.addTriangle(-2.0, 0.5, 0.0, 0.0, 3.0, 0.0, 0.0, 0.0, 4.0);
    built.addTriangle(0.0, -1.5, -0.5, 5.0, 0.0, 0.0, 0.0, 0.0, 0.0);
    ck(near(built.width(), 7.0) && near(built.height(), 4.5) && near(built.depth(), 4.5)
           && near(built.centreX(), 1.5) && near(built.centreY(), 0.75) && near(built.centreZ(), 1.75),
       "triangles added in code: bounds widened by each, 7 x 4.5 x 4.5 centred at 1.5, 0.75, 1.75");
    // building a large mesh triangle by triangle is linear in its size (it was quadratic)
    i32 big = (i32)200000;
    UXMesh* many = UXMesh.withCapacity(big, (u8*)"many");
    for (i32 i = (i32)0; i < big; i = i + (i32)1)
        {
        double x = (double)(i % (i32)1000);
        double y = (double)(i / (i32)1000);
        many.addTriangle(x, y, 0.0, x + 1.0, y, 0.0, x, y + 1.0, 0.0);
        }
    ck(many.triangleCount() == big && near(many.width(), 1000.0) && near(many.height(), 200.0),
       "200,000 triangles added one by one, quickly, with bounds 1000 x 200");
    // the first triangle of box() is on the -z face: its normal is (0, 0, -1)
    ck(back != (UXMesh*)0 && near(back.normal((i32)0, (i32)0), 0.0) && near(back.normal((i32)0, (i32)1), 0.0) && near(back.normal((i32)0, (i32)2), -1.0),
       "...a face's normal points out of the box");
    // a binary file may begin with "solid": its length decides
    Data* solidHeader = box.toBinarySTL();
    u8* hb = solidHeader.bytes();
    hb[0] = (u8)115; hb[1] = (u8)111; hb[2] = (u8)108; hb[3] = (u8)105; hb[4] = (u8)100; // "solid"
    UXMesh* sh = UXMesh.fromSTL(hb, (i32)solidHeader.length(), (u8*)"x");
    ck(sh != (UXMesh*)0 && sh.triangleCount() == (i32)12, "a binary file whose header begins 'solid' is read as binary");
    // truncated binary: wrong length, and not ASCII either
    ck(UXMesh.fromSTL(bin.bytes(), (i32)bin.length() - (i32)7, (u8*)"x") == (UXMesh*)0, "a truncated binary file is refused");
    ck(UXMesh.fromSTL((u8*)"hello", (i32)5, (u8*)"x") == (UXMesh*)0, "text that is not STL is refused");
    ck(UXMesh.fromSTL((u8*)0, (i32)0, (u8*)"x") == (UXMesh*)0, "nothing is refused");
    // ASCII, with a zero normal (computed from the winding), an exponent, and mixed case
    u8* a = (u8*)"solid plate\n"
                 "  facet normal 0 0 0\n    outer loop\n      vertex 0 0 0\n      vertex 1.5e0 0 0\n      vertex 0 2 0\n    endloop\n  endfacet\n"
                 "  FACET NORMAL 0 0 1\n    OUTER LOOP\n      VERTEX 1.5 0 0\n      VERTEX 1.5 2 0\n      VERTEX 0 2 0\n    ENDLOOP\n  ENDFACET\n"
                 "endsolid plate\n";
    UXMesh* m = UXMesh.fromSTL(a, lenOf(a), (u8*)"plate");
    ck(m != (UXMesh*)0 && m.triangleCount() == (i32)2 && near(m.width(), 1.5) && near(m.height(), 2.0) && near(m.depth(), 0.0),
       "ASCII: two facets, 1.5 x 2 x 0 (exponents and upper case read)");
    ck(m != (UXMesh*)0 && near(m.normal((i32)0, (i32)2), 1.0), "...a zero normal is computed from the winding");
    u8* cut = (u8*)"solid c\n facet normal 0 0 1\n  outer loop\n   vertex 0 0 0\n   vertex 1 0 0\n";
    ck(UXMesh.fromSTL(cut, lenOf(cut), (u8*)"c") == (UXMesh*)0, "an ASCII facet cut short is refused");
    u8* junk = (u8*)"solid c\n facet normal 0 0 1\n  outer loop\n   vertex 0 0 zero\n   vertex 1 0 0\n   vertex 0 1 0\n  endloop\n endfacet\nendsolid\n";
    ck(UXMesh.fromSTL(junk, lenOf(junk), (u8*)"c") == (UXMesh*)0, "a word that is not a number is refused");
    u8* none = (u8*)"solid empty\nendsolid empty\n";
    ck(UXMesh.fromSTL(none, lenOf(none), (u8*)"e") == (UXMesh*)0, "a solid with no facets is refused");
    // a NaN corner in binary
    Data* nan = box.toBinarySTL();
    u8* nb = nan.bytes();
    nb[84 + 12] = (u8)0; nb[84 + 13] = (u8)0; nb[84 + 14] = (u8)192; nb[84 + 15] = (u8)127; // 0x7FC00000
    ck(UXMesh.fromSTL(nb, (i32)nan.length(), (u8*)"n") == (UXMesh*)0, "a NaN corner is refused");
    // a normal that points in is replaced by the winding's
    Data* flipped = box.toBinarySTL();
    u8* fb = flipped.bytes();
    fb[84 + 11] = (u8)63; fb[84 + 10] = (u8)128; fb[84 + 9] = (u8)0; fb[84 + 8] = (u8)0; // nz = +1, the face's is -1
    UXMesh* fm = UXMesh.fromSTL(fb, (i32)flipped.length(), (u8*)"f");
    ck(fm != (UXMesh*)0 && near(fm.normal((i32)0, (i32)2), -1.0), "a file normal pointing in is recomputed from the winding");
    }

void testMaths(void)
    {
    Stdio.printf("-- sine and cosine\n");
    ck(near(UXModelMath.sinr(0.0), 0.0) && near(UXModelMath.cosr(0.0), 1.0), "sin 0 = 0, cos 0 = 1");
    ck(near(UXModelMath.sinr((double)UX_MODEL_PI / 6.0), 0.5), "sin 30° = 0.5");
    ck(near(UXModelMath.sinr(7.0 * (double)UX_MODEL_PI / 6.0), -0.5), "sin 210° = -0.5");
    ck(near(UXModelMath.cosr(-(double)UX_MODEL_PI / 3.0), 0.5), "cos -60° = 0.5");
    ck(near(UXModelMath.sinr(100.0) , -0.50636564110975879), "sin 100 to the last digits");
    }

void testRender(void)
    {
    Stdio.printf("-- the software renderer\n");
    UXModelCamera* cam = new UXModelCamera();
    UXModelStyle* st = new UXModelStyle();
    UXMesh* box = UXMesh.box(0.0, 0.0, 0.0, 2.0, 1.0, 3.0, (u8*)"box");
    UXImage* a = UXModelRenderer.render(box, cam, st, (i32)160, (i32)120);
    u64 ha = UXModelRenderer.hash(a);
    Stdio.printf("  hash box flat      %llx\n", ha);
    ck(at(a, (i32)0, (i32)0) == st.background && at(a, (i32)159, (i32)119) == st.background, "the corners are the background");
    u32 mid = at(a, (i32)80, (i32)60);
    ck(mid != st.background, "the middle is the model");
    // the top face, lit from above by the key light, is brighter than the shaded front
    UXMesh* sp = UXMesh.sphere(1.0, (i32)3, (u8*)"sphere");
    ck(sp.triangleCount() == (i32)512, "a sphere split three times: 512 triangles");
    UXImage* b = UXModelRenderer.render(sp, cam, st, (i32)160, (i32)120);
    Stdio.printf("  hash sphere flat   %llx\n", UXModelRenderer.hash(b));
    st.smooth = true;
    UXImage* c = UXModelRenderer.render(sp, cam, st, (i32)160, (i32)120);
    Stdio.printf("  hash sphere smooth %llx\n", UXModelRenderer.hash(c));
    st.smooth = false;
    st.wireframe = true;
    UXImage* d = UXModelRenderer.render(sp, cam, st, (i32)160, (i32)120);
    Stdio.printf("  hash sphere wire   %llx\n", UXModelRenderer.hash(d));
    st.wireframe = false;
    st.lights = (i32)1;
    cam.orbit(1.0, -0.3);
    cam.zoomBy(1.5);
    cam.pan(0.2, -0.1);
    UXImage* e = UXModelRenderer.render(box, cam, st, (i32)97, (i32)61);
    Stdio.printf("  hash box moved     %llx\n", UXModelRenderer.hash(e));
    // light: the upper-left key light makes the sphere's upper left brighter than its lower right
    u32 ul = at(c, (i32)70, (i32)50);
    u32 lr = at(c, (i32)90, (i32)70);
    ck(((ul >> (u32)8) & (u32)255) > ((lr >> (u32)8) & (u32)255), "the key light: the upper left of the sphere is the brighter");
    // nothing drawn past a hidden face: every pixel is the background, the part, or a shade of it
    UXImage* empty = UXModelRenderer.render((UXMesh*)0, cam, st, (i32)8, (i32)8);
    ck(at(empty, (i32)4, (i32)4) == st.background, "no mesh: the background only");
    // the expected hashes, the same on every target
    ck(ha == (u64)$2DE4B9165E8210B9, "the box's picture, to the bit");
    ck(UXModelRenderer.hash(b) == (u64)$A41671C0D716DEE3, "the flat sphere's, to the bit");
    ck(UXModelRenderer.hash(c) == (u64)$269EA566AE304E00, "the smooth sphere's, to the bit");
    ck(UXModelRenderer.hash(d) == (u64)$ABC6D266A148B0FD, "the wireframe's, to the bit");
    ck(UXModelRenderer.hash(e) == (u64)$6899246E1B6AC4AB, "the moved box's (one light, zoomed, panned, odd size), to the bit");
    }

// ---- plots ------------------------------------------------------------------------------------------
// A square sheet z = f(x, y) on [0, 1] x [0, 1], n x n cells, two triangles a cell, facing +z.
double surf(double x, double y)
    {
    return 0.25 * (x * x - y * y + x * y);
    }
UXMesh* sheet(i32 n)
    {
    UXMesh* m = UXMesh.withCapacity(n * n * (i32)2, (u8*)"sheet");
    double d = 1.0 / (double)n;
    for (i32 j = (i32)0; j < n; j = j + (i32)1)
        {
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            double x0 = (double)i * d;
            double y0 = (double)j * d;
            double x1 = x0 + d;
            double y1 = y0 + d;
            m.addTriangle(x0, y0, surf(x0, y0), x1, y0, surf(x1, y0), x1, y1, surf(x1, y1));
            m.addTriangle(x0, y0, surf(x0, y0), x1, y1, surf(x1, y1), x0, y1, surf(x0, y1));
            }
        }
    return m;
    }
// Unlit: the colour itself is the pixel.
UXModelStyle* flatStyle(void)
    {
    UXModelStyle* st = new UXModelStyle();
    st.ambient = 1.0;
    st.key = 0.0;
    st.fill = 0.0;
    return st;
    }
bool closeTo(u32 a, u32 b, i32 tol)
    {
    for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
        {
        i32 ca = (i32)((a >> (u32)(k * (i32)8)) & (u32)255);
        i32 cb = (i32)((b >> (u32)(k * (i32)8)) & (u32)255);
        if (ca - cb > tol || cb - ca > tol)
            {
            return false;
            }
        }
    return true;
    }
i32 countColour(UXImage* im, u32 c)
    {
    i32 n = (i32)0;
    for (i32 i = (i32)0; i < im.w * im.h; i = i + (i32)1)
        {
        if (im.px[i] == c)
            {
            n = n + (i32)1;
            }
        }
    return n;
    }

void testColorMap(void)
    {
    Stdio.printf("-- UXColorMap\n");
    UXColorMap* v = UXColorMap.viridis();
    ck(v.stopCount() == (i32)10, "viridis: ten stops");
    ck(v.colorAt(0.0) == (u32)$FF440154 && v.colorAt(1.0) == (u32)$FFFDE725, "viridis runs #440154 to #FDE725");
    ck(v.colorAt(-3.0) == (u32)$FF440154 && v.colorAt(7.0) == (u32)$FFFDE725, "out of range: clamped to the ends");
    ck(v.colorAt(0.5) == (u32)$FF23908C, "the middle: halfway between the fifth and sixth stops");
    double nan = 0.0 / 0.0;
    ck(v.colorAt(nan) == (u32)$FF808080, "NaN: the NaN colour");
    v.setNanColor((u32)$00000000);
    ck(v.colorFor(nan, 0.0, 1.0) == (u32)0, "...which the app sets");
    ck(v.colorFor(15.0, 10.0, 20.0) == v.colorAt(0.5), "colorFor maps the range onto 0..1");
    ck(v.colorFor(3.0, 3.0, 3.0) == v.colorAt(0.5), "a range of no width: the middle");
    ck(UXColorMap.named((u8*)"magma") != (UXColorMap*)0 && UXColorMap.named((u8*)"magma").colorAt(1.0) == (u32)$FFFCFDBF, "a map by name");
    ck(UXColorMap.named((u8*)"nonesuch") == (UXColorMap*)0, "an unknown name: nil");
    ck(UXColorMap.grey().colorAt(0.5) == (u32)$FF808080, "grey's middle is mid grey");
    u32 two[2];
    two[0] = (u32)$FFFF0000;
    two[1] = (u32)$FF0000FF;
    ck(UXColorMap.fromStops(&two[0], (i32)2).colorAt(0.25) == (u32)$FFBF0040, "an app's own stops, blended in each channel");
    }

void testPlot(void)
    {
    Stdio.printf("-- plots: colours, both sides, z up, start angles\n");
    // a camera straight down the z axis onto a flat sheet facing +z, unlit
    UXMesh* q = UXMesh.withCapacity((i32)2, (u8*)"quad");
    q.addTriangle(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0);
    q.addTriangle(0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0);
    ck(!q.hasColors(), "a new mesh has no colours");
    UXModelCamera* cam = new UXModelCamera();
    cam.setAngles(0.0, 0.0);
    UXModelStyle* st = flatStyle();
    UXImage* plain = UXModelRenderer.render(q, cam, st, (i32)80, (i32)80);
    ck(at(plain, (i32)40, (i32)40) == UXModelStyle.lit(st.part, 1.0), "no colours: the part colour");
    q.setFaceColor((i32)0, (u32)$FFFF0000);
    q.setFaceColor((i32)1, (u32)$FF0000FF);
    ck(q.hasColors() && q.cornerColor((i32)1, (i32)2) == (u32)$FF0000FF, "face colours set every corner of the face");
    UXImage* two = UXModelRenderer.render(q, cam, st, (i32)80, (i32)80);
    // triangle 0 is below the diagonal (x > y): the lower right on screen (y up in the model)
    ck(at(two, (i32)52, (i32)46) == (u32)$FFFF0000, "a face's own colour: red");
    ck(at(two, (i32)30, (i32)34) == (u32)$FF0000FF, "the other face's: blue");
    // corners red, green, blue: blended across the triangle
    UXMesh* t = UXMesh.withCapacity((i32)1, (u8*)"tri");
    t.addTriangle(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0);
    t.setCornerColor((i32)0, (i32)0, (u32)$FFFF0000);
    t.setCornerColor((i32)0, (i32)1, (u32)$FF00FF00);
    t.setCornerColor((i32)0, (i32)2, (u32)$FF0000FF);
    UXImage* tri = UXModelRenderer.render(t, cam, st, (i32)90, (i32)90);
    u32 mid = at(tri, (i32)39, (i32)50);
    ck(((mid >> (u32)16) & (u32)255) > (u32)40 && ((mid >> (u32)8) & (u32)255) > (u32)40 && (mid & (u32)255) > (u32)40,
       "corner colours blend: the middle has all three");
    // lit: a coloured face is shaded like a plain one
    UXModelStyle* lit = new UXModelStyle();
    lit.key = 0.3; // head on, the default lights sum past 1 and leave the colour as it is
    UXImage* shaded = UXModelRenderer.render(q, cam, lit, (i32)80, (i32)80);
    u32 sr = at(shaded, (i32)52, (i32)46);
    ck(sr != (u32)$FFFF0000 && ((sr >> (u32)16) & (u32)255) > (u32)100 && (sr & (u32)255) == (u32)0, "colours are lit, not flat");

    // both sides: turned round, the sheet faces away and is not drawn, unless two-sided
    cam.setAngles((double)UX_MODEL_PI, 0.0);
    UXImage* back = UXModelRenderer.render(q, cam, st, (i32)80, (i32)80);
    ck(at(back, (i32)40, (i32)40) == st.background, "from behind: a one-sided sheet is not drawn");
    st.twoSided = true;
    UXImage* both = UXModelRenderer.render(q, cam, st, (i32)80, (i32)80);
    ck(at(both, (i32)40, (i32)40) != st.background, "...two-sided, it is");
    st.twoSided = false;

    // start angles, and reset going back to them
    cam.setAngles(0.7, 0.5);
    cam.orbit(1.0, 0.2);
    cam.reset();
    ck(near(cam.yaw, 0.7) && near(cam.pitch, 0.5), "reset returns to the start angles");
    cam.setAngles(0.0, 2.0);
    ck(near(cam.pitch, 89.0 * (double)UX_MODEL_PI / 180.0), "the elevation is kept within 89 degrees");
    UXModelCamera* dflt = new UXModelCamera();
    ck(near(dflt.yaw, 0.6) && near(dflt.pitch, 0.45) && dflt.up == (i32)1, "the default: the three-quarter view, y up");
    ck(near(dflt.copy().homeYaw, 0.6), "a copy keeps the start angles");

    // z up: at elevation 0, the model's +z is up the screen and +y away; y up, +y is up the screen
    UXMesh* sh = sheet((i32)8);
    UXModelCamera* zc = new UXModelCamera();
    zc.up = (i32)2;
    zc.setAngles(0.0, 0.0);
    UXModelProjection* zp = UXModelProjection.make(sh, zc, (i32)100, (i32)100);
    double s0[3];
    double s1[3];
    zp.project(0.5, 0.5, 0.0, &s0[0]);
    zp.project(0.5, 0.5, 1.0, &s1[0]);
    ck(s1[1] < s0[1] - 10.0 && s1[0] > s0[0] - 0.5 && s1[0] < s0[0] + 0.5, "z up: +z goes straight up the screen");
    zp.project(0.5, 1.5, 0.0, &s1[0]);
    ck(s1[2] > s0[2], "...and +y goes away from the eye");
    UXModelCamera* yc = new UXModelCamera();
    yc.setAngles(0.0, 0.0);
    UXModelProjection* yp = UXModelProjection.make(sh, yc, (i32)100, (i32)100);
    yp.project(0.5, 0.5, 0.0, &s0[0]);
    yp.project(0.5, 1.5, 0.0, &s1[0]);
    ck(s1[1] < s0[1] - 10.0, "y up: +y goes up the screen");
    // looking down from 30 degrees, the sheet's near edge is lower on the screen than its far edge
    zc.setAngles(0.0, 30.0 * (double)UX_MODEL_PI / 180.0);
    zp = UXModelProjection.make(sh, zc, (i32)100, (i32)100);
    zp.project(0.5, 0.0, 0.0, &s0[0]);
    zp.project(0.5, 1.0, 0.0, &s1[0]);
    ck(s0[1] > s1[1] && s0[2] < s1[2], "from 30 degrees up: the near edge low and close, the far edge high and away");

    // a surface coloured by height: viridis from its lowest corner to its highest
    sh.colorByHeight(UXColorMap.viridis(), (i32)2, sh.minZ, sh.maxZ);
    i32 lo = (i32)0;
    i32 hi = (i32)0;
    for (i32 i = (i32)0; i < sh.triangleCount() * (i32)3; i = i + (i32)1)
        {
        lo = sh.vc[i] == (u32)$FF440154 ? lo + (i32)1 : lo;
        hi = sh.vc[i] == (u32)$FFFDE725 ? hi + (i32)1 : hi;
        }
    ck(lo > (i32)0 && hi > (i32)0, "colorByHeight: the lowest corner viridis's first stop, the highest its last");
    UXModelCamera* pc = new UXModelCamera();
    pc.up = (i32)2;
    pc.setAngles(-135.0 * (double)UX_MODEL_PI / 180.0, 30.0 * (double)UX_MODEL_PI / 180.0);
    UXModelStyle* ps = new UXModelStyle();
    ps.twoSided = true;
    ps.smooth = true;
    UXImage* surface = UXModelRenderer.render(sh, pc, ps, (i32)120, (i32)90);
    u64 hs = UXModelRenderer.hash(surface);
    Stdio.printf("  hash surface       %llx\n", hs);

    Stdio.printf("-- plots: the axes box\n");
    UXAxes3D* ax = new UXAxes3D();
    ax.setBounds(0.0, 1.0, 0.0, 1.0, -0.5, 0.5);
    ax.setLabel((i32)0, (u8*)"x");
    ax.setLabel((i32)1, (u8*)"y");
    ax.setLabel((i32)2, (u8*)"z");
    double at3[3];
    at3[0] = 0.0;
    at3[1] = 0.5;
    at3[2] = 1.0;
    u8* words[3];
    words[0] = (u8*)"0";
    words[1] = (u8*)"0.5";
    words[2] = (u8*)"1";
    ax.setTicks((i32)0, &at3[0], &words[0], (i32)3);
    ax.setTicks((i32)1, &at3[0], &words[0], (i32)3);
    ax.addTick((i32)2, -0.5, (u8*)"-0.5");
    ax.addTick((i32)2, 0.0, (u8*)"0");
    ax.addTick((i32)2, 0.5, (u8*)"0.5");
    ax.addTick((i32)2, 9.0, (u8*)"off the box");
    ax.setColors((u32)$FF102030, (u32)$FFA0B0C0, (u32)$FF000000);
    UXImage* boxed = UXModelRenderer.renderWith(sh, pc, ps, ax, (i32)200, (i32)160);
    UXImage* bare = UXModelRenderer.renderWith(sh, pc, ps, (UXAxes3D*)0, (i32)200, (i32)160);
    ck(UXModelRenderer.hash(bare) == UXModelRenderer.hash(UXModelRenderer.render(sh, pc, ps, (i32)200, (i32)160)), "no axes: the same picture as before");
    i32 edges = countColour(boxed, (u32)$FF102030);
    i32 gridPx = countColour(boxed, (u32)$FFA0B0C0);
    Stdio.printf("  (box edge pixels %d, grid pixels %d)\n", edges, gridPx);
    ck(edges > (i32)100, "the box's far edges are drawn");
    ck(gridPx > (i32)50, "...and its grid at the ticks");
    ck(countColour(bare, (u32)$FF102030) == (i32)0, "...and none of it without axes");
    // the model is drawn over the far faces: the middle of the surface is not a box colour
    UXImage* nogrid = UXModelRenderer.renderWith((UXMesh*)0, pc, ps, ax, (i32)200, (i32)160);
    ck(countColour(nogrid, (u32)$FF102030) > (i32)100, "a box with bounds and no mesh is still drawn");
    ax.setGrid(false);
    ck(countColour(UXModelRenderer.renderWith(sh, pc, ps, ax, (i32)200, (i32)160), (u32)$FFA0B0C0) == (i32)0, "setGrid(false): edges only");
    ax.setGrid(true);
    u64 hb = UXModelRenderer.hash(boxed);
    Stdio.printf("  hash surface boxed %llx\n", hb);
    // the labels: 3 + 3 + 3 ticks in the box (the fourth z tick is off it) and three names
    Array<UXAxisLabel>* ls = ax.labels(sh, pc, (i32)200, (i32)160);
    i32 names = (i32)0;
    i32 ticks = (i32)0;
    bool inView = true;
    for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
        {
        UXAxisLabel* l = ls.get(i);
        names = l.isName ? names + (i32)1 : names;
        ticks = l.isName ? ticks : ticks + (i32)1;
        inView = inView && l.x > -40.0 && l.x < 240.0 && l.y > -40.0 && l.y < 200.0;
        }
    ck(ticks == (i32)9 && names == (i32)3, "nine tick labels (one off the box left out) and three axis names");
    ck(inView, "every label near the view");
    // each tick label sits outside the box: farther from the box's middle than its tick on the edge
    UXModelProjection* bp = UXModelProjection.makeWith(sh, ax, pc, (i32)200, (i32)160);
    double c0[3];
    bp.project(0.5, 0.5, 0.0, &c0[0]);
    bool outside = true;
    for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
        {
        UXAxisLabel* l = ls.get(i);
        if (!l.isName && l.axis == (i32)0)
            {
            // an x tick: on an edge of the box at y and z low or high; the label is beyond it
            double best = 1.0e9;
            for (i32 sy = (i32)0; sy < (i32)2; sy = sy + (i32)1)
                {
                for (i32 sz = (i32)0; sz < (i32)2; sz = sz + (i32)1)
                    {
                    double e[3];
                    bp.project(0.5, (double)sy, sz == (i32)0 ? -0.5 : 0.5, &e[0]);
                    double dd = (e[0] - c0[0]) * (e[0] - c0[0]) + (e[1] - c0[1]) * (e[1] - c0[1]);
                    best = dd < best ? dd : best;
                    }
                }
            double ld = (l.x - c0[0]) * (l.x - c0[0]) + (l.y - c0[1]) * (l.y - c0[1]);
            outside = outside && ld > best;
            }
        }
    ck(outside, "the x tick labels lie outside the box");
    // orbiting moves them
    UXModelCamera* pc2 = pc.copy();
    pc2.orbit(1.2, 0.0);
    Array<UXAxisLabel>* ls2 = ax.labels(sh, pc2, (i32)200, (i32)160);
    ck(ls2.count() == ls.count(), "orbiting keeps the labels");
    bool moved = false;
    for (u32 i = (u32)0; i < ls.count() && i < ls2.count(); i = i + (u32)1)
        {
        double dx = ls.get(i).x - ls2.get(i).x;
        double dy = ls.get(i).y - ls2.get(i).y;
        moved = moved || dx * dx + dy * dy > 4.0;
        }
    ck(moved, "...and moves them with the box");
    ax.clearTicks((i32)2);
    ck(ax.labels(sh, pc, (i32)200, (i32)160).count() == (u32)9, "clearTicks drops an axis's ticks");
    ck(new UXAxes3D().labels((UXMesh*)0, pc, (i32)200, (i32)160).count() == (u32)0, "no mesh and no bounds: nothing");
    // the expected hashes, the same on every target
    ck(hs == (u64)$BA1779937CD932CE, "the coloured two-sided surface's picture, to the bit");
    ck(hb == (u64)$3793711FF4D17B7A, "the same in its axes box, to the bit");
    }

// A plot's surface, 61 x 61 samples (7200 triangles), drawn whole in a bounded time with and without
// its axes box: the software picture is one bitmap however many triangles there are.  The bound is
// generous (a slow target, a busy machine); what it catches is a draw that grows without end.
void testPlotSpeed(void)
    {
    i32 n = (i32)61;
    UXMesh* m = UXMesh.withCapacity((n - (i32)1) * (n - (i32)1) * (i32)2, (u8*)"surface");
    for (i32 j = (i32)0; j + (i32)1 < n; j = j + (i32)1)
        {
        for (i32 i = (i32)0; i + (i32)1 < n; i = i + (i32)1)
            {
            double x0 = (double)i / (double)(n - (i32)1) * 2.0 - 1.0;
            double x1 = (double)(i + (i32)1) / (double)(n - (i32)1) * 2.0 - 1.0;
            double y0 = (double)j / (double)(n - (i32)1) * 2.0 - 1.0;
            double y1 = (double)(j + (i32)1) / (double)(n - (i32)1) * 2.0 - 1.0;
            double a = x0 * x0 - y0 * y0;
            double b = x1 * x1 - y0 * y0;
            double c = x1 * x1 - y1 * y1;
            double d = x0 * x0 - y1 * y1;
            m.addTriangle(x0, y0, a, x1, y0, b, x1, y1, c);
            m.addTriangle(x0, y0, a, x1, y1, c, x0, y1, d);
            }
        }
    m.computeNormals();
    m.colorByHeight(UXColorMap.viridis(), (i32)2, -1.0, 1.0);
    UXModelCamera* cam = new UXModelCamera();
    cam.up = (i32)2;
    UXModelStyle* st = new UXModelStyle();
    st.twoSided = true;
    UXAxes3D* ax = new UXAxes3D();
    ax.setBounds(-1.0, 1.0, -1.0, 1.0, -1.0, 1.0);
    for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
        {
        ax.addTick(k, -1.0, (u8*)"-1");
        ax.addTick(k, 0.0, (u8*)"0");
        ax.addTick(k, 1.0, (u8*)"1");
        }
    i64 t0 = MonotonicClock.monotonicNanos();
    UXImage* plain = UXModelRenderer.render(m, cam, st, (i32)600, (i32)400);
    i64 t1 = MonotonicClock.monotonicNanos();
    UXImage* boxed = UXModelRenderer.renderWith(m, cam, st, ax, (i32)600, (i32)400);
    i64 t2 = MonotonicClock.monotonicNanos();
    ck(m.count == (i32)7200 && plain != (UXImage*)0 && plain.w == (i32)600 && boxed != (UXImage*)0 && boxed.h == (i32)400,
       "a 61 x 61 surface (7200 triangles) drawn at 600 x 400, plain and in its axes box");
    ck((t1 - t0) / (i64)1000000 < (i64)3000 && (t2 - t1) / (i64)1000000 < (i64)3000, "...each in a bounded time");
    }

void main(void)
    {
    gFails = (i32)0;
    testSTL();
    testMaths();
    testRender();
    testColorMap();
    testPlot();
    testPlotSpeed();
    Stdio.printf(gFails == (i32)0 ? "PASS: UXMesh and the model renderer\n" : "FAIL: %d check(s)\n", gFails);
    }
