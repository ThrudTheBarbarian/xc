// test_host.xc — the parts of Xtg that are PURE LOGIC, tested on the HOST.
//
// While gemd is mid-build (and qemu will not boot), nothing that touches the AES can be
// run at all.  But UXGeom and UXStr need neither, and they are exactly where a silent
// error hides: an off-by-one in a rect union yields a damage rect that is subtly too
// SMALL, which shows up months later as "sometimes it doesn't repaint".
//
// UXGeom.unite is also precisely where the struct-ternary miscompile bit (XTC-BUGS §10),
// which is the whole argument for testing it rather than reading it.
//
//   xtc -A arm64 test_host.xc -o test_host && ./test_host
#import <Stdio.xc>
#import "UXGeometry.xc"
#import "UXString.xc"

i32 gFail;

void ck(u8* what, bool ok)
    {
    if (!ok)
        {
        gFail = gFail + (i32)1;
        Stdio.printf("  FAIL  %s\n", what);
        }
    else
        {
        Stdio.printf("  ok    %s\n", what);
        }
    }

void ckRect(u8* what, UXRect r, i32 x, i32 y, i32 w, i32 h)
    {
    bool ok = r.x == x && r.y == y && r.w == w && r.h == h;
    if (!ok)
        {
        gFail = gFail + (i32)1;
        Stdio.printf("  FAIL  %s: got %d,%d %dx%d  want %d,%d %dx%d\n",
                     what, r.x, r.y, r.w, r.h, x, y, w, h);
        }
    else
        {
        Stdio.printf("  ok    %s\n", what);
        }
    }

bool streq(u8* a, u8* b)
    {
    u16 i = (u16)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (u16)1;
        }
    return a[i] == b[i];
    }

void main(void)
    {
    gFail = (i32)0;

    Stdio.printf("UXGeom.unite — the damage rect (XTC-BUGS §10 bit here):\n");
    ckRect("disjoint, b right+below",
           UXGeom.unite(UXGeom.make((i32)10, (i32)10, (i32)5, (i32)5),
                        UXGeom.make((i32)20, (i32)20, (i32)5, (i32)5)),
           (i32)10, (i32)10, (i32)15, (i32)15);
    ckRect("b contained in a",
           UXGeom.unite(UXGeom.make((i32)0, (i32)0, (i32)100, (i32)100),
                        UXGeom.make((i32)10, (i32)10, (i32)5, (i32)5)),
           (i32)0, (i32)0, (i32)100, (i32)100);
    ckRect("EMPTY a is ignored (or every union snaps to 0,0)",
           UXGeom.unite(UXGeom.zero(),
                        UXGeom.make((i32)12, (i32)38, (i32)40, (i32)20)),
           (i32)12, (i32)38, (i32)40, (i32)20);
    ckRect("EMPTY b is ignored",
           UXGeom.unite(UXGeom.make((i32)12, (i32)38, (i32)40, (i32)20), UXGeom.zero()),
           (i32)12, (i32)38, (i32)40, (i32)20);
    ckRect("a is b",
           UXGeom.unite(UXGeom.make((i32)3, (i32)4, (i32)5, (i32)6),
                        UXGeom.make((i32)3, (i32)4, (i32)5, (i32)6)),
           (i32)3, (i32)4, (i32)5, (i32)6);
    ckRect("b left+above a (union must grow LEFT)",
           UXGeom.unite(UXGeom.make((i32)20, (i32)20, (i32)5, (i32)5),
                        UXGeom.make((i32)10, (i32)10, (i32)5, (i32)5)),
           (i32)10, (i32)10, (i32)15, (i32)15);

    Stdio.printf("UXGeom.intersects — the drawRect skip (a false NO = a view never repaints):\n");
    ck("touching edges do NOT intersect",
       !UXGeom.intersects(UXGeom.make((i32)0, (i32)0, (i32)10, (i32)10),
                          UXGeom.make((i32)10, (i32)0, (i32)10, (i32)10)));
    ck("one pixel of overlap DOES",
       UXGeom.intersects(UXGeom.make((i32)0, (i32)0, (i32)10, (i32)10),
                         UXGeom.make((i32)9, (i32)9, (i32)10, (i32)10)));
    ck("fully separate does not",
       !UXGeom.intersects(UXGeom.make((i32)0, (i32)0, (i32)5, (i32)5),
                          UXGeom.make((i32)50, (i32)50, (i32)5, (i32)5)));

    Stdio.printf("UXGeom.contains:\n");
    ck("top-left corner is inside", UXGeom.contains(UXGeom.make((i32)10, (i32)10, (i32)5, (i32)5), (i32)10, (i32)10));
    ck("bottom-right corner is OUT", !UXGeom.contains(UXGeom.make((i32)10, (i32)10, (i32)5, (i32)5), (i32)15, (i32)15));

    Stdio.printf("UXStr:\n");
    ck("fromInt(0)", streq(UXStr.fromInt((i32)0), "0"));
    ck("fromInt(42)", streq(UXStr.fromInt((i32)42), "42"));
    ck("fromInt(-7)", streq(UXStr.fromInt((i32)-7), "-7"));
    ck("fromInt(32767)", streq(UXStr.fromInt((i32)32767), "32767"));
    ck("fromHex(0)", streq(UXStr.fromHex((u32)0), "0"));
    ck("fromHex(0x1f)", streq(UXStr.fromHex((u32)31), "1f"));
    ck("fromHex(0xdead)", streq(UXStr.fromHex((u32)57005), "dead"));
    ck("cat with sep", streq(UXStr.cat("a", (u8)124, "b"), "a|b"));
    ck("cat: empty lhs takes NO separator", streq(UXStr.cat("", (u8)124, "b"), "b"));
    ck("append", streq(UXStr.append("obj ", "9"), "obj 9"));
    ck("len", UXStr.len("hello") == (u32)5);

    // Texts of 64 KB and more: lengths are not counted in 16 bits (65,535 bytes wrapped the size
    // to 0 and 65,536 never ended).
    u32 sizes[3];
    sizes[0] = (u32)65535;
    sizes[1] = (u32)65536;
    sizes[2] = (u32)200000;
    for (u32 j = (u32)0; j < (u32)3; j++)
        {
        u32 n = sizes[j];
        u8* big = (u8*)malloc(n + (u32)1);
        for (u32 i = (u32)0; i < n; i++)
            {
            big[i] = (u8)(97 + i % (u32)26);
            }
        big[n] = (u8)0;
        ck("len of a long text", UXStr.len(big) == n);
        u8* copy = UXStr.keep(big);
        ck("keep a long text", UXStr.len(copy) == n && UXStr.same(copy, big));
        u8* both = UXStr.cat(big, (u8)32, big);
        ck("cat two long texts", UXStr.len(both) == n + n + (u32)1 && both[n] == (u8)32 && both[n + n] == big[n - (u32)1]);
        UXStr.drop(both);
        UXStr.drop(copy);
        free((pointer)big);
        }

    // Coordinates past 16 bits (UXKit 1.2): a long document's blocks stand at 70,000 and below.
    Stdio.printf("UXGeom past 16 bits:\n");
    UXRect far = UXGeom.make(0, 70000, 400, 50000);
    ck("a rect keeps y 70,000 and h 50,000", far.y == 70000 && far.h == 50000);
    UXRect near = UXGeom.make(0, 0, 400, 100);
    UXRect both = UXGeom.unite(near, far);
    ck("unite reaches 120,000", both.y == 0 && both.h == 120000);
    ck("intersects: far apart", !UXGeom.intersects(near, far));
    ck("contains a point at 100,000", UXGeom.contains(far, 10, 100000));

    if (gFail == (i32)0)
        {
        Stdio.printf("PASS: %s\n", "all host checks");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFail);
        }
    }
