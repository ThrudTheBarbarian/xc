// test_model.xc — UXMesh and the software renderer, headless (run_model.sh): STL read in binary and
// ASCII, bad input refused, bounds and normals, the camera's sine and cosine, and the renderer's
// pictures of a box and a sphere compared by hash.  The hashes are the same on every target (the
// renderer is IEEE arithmetic and a hand-written sine), so run_model.sh runs this on arm64 macOS,
// x86-64 Linux, win64 and wasm32 and every one must print the same.
#import <Stdio.xc>
#import "UXModelRender.xc"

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

void main(void)
    {
    gFails = (i32)0;
    testSTL();
    testMaths();
    testRender();
    Stdio.printf(gFails == (i32)0 ? "PASS: UXMesh and the model renderer\n" : "FAIL: %d check(s)\n", gFails);
    }
