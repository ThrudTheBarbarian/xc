// shadowing_matrix.xc — #1575, #1586, #1587. A name declared in an inner
// block shadows the outer one of the same name, whatever the two are: a
// scalar, a borrowed pointer, an owned pointer, an array of scalars, an array
// of owned pointers or a class value. Every pair is here, with and without an
// assignment to the inner one in its block. The inner values are printed in
// the block and the outer ones after it, so a declaration that took over the
// other's ownership, slot or class shows as a wrong number or a crash.
// Generated; each case uses its own name.
#import "Foundation.xc"
class T { i32 id; }
class V { i32 a; i32 b; }
T* keep;
T* keep2;
i32 main(void)
    {
    keep = new T(); keep.id = 1;
    keep2 = new T(); keep2.id = 2;
    bool go = keep != nil;
    // scalar/scalar
    i32 x1 = 104;
    if (go) { i32 x1 = 1004;  Stdio.printf("scalar/scalar in %d\n", x1); }
    Stdio.printf("scalar/scalar out %d\n", x1);
    // scalar/scalar/assigned
    i32 x2 = 108;
    if (go) { i32 x2 = 1008; x2 = x2 + 1008; Stdio.printf("scalar/scalar/assigned in %d\n", x2); }
    Stdio.printf("scalar/scalar/assigned out %d\n", x2);
    // scalar/ptr
    i32 x3 = 112;
    if (go) { T* x3 = keep;  Stdio.printf("scalar/ptr in %d\n", x3.id); }
    Stdio.printf("scalar/ptr out %d\n", x3);
    // scalar/ptr/assigned
    i32 x4 = 116;
    if (go) { T* x4 = keep; x4 = keep2; Stdio.printf("scalar/ptr/assigned in %d\n", x4.id); }
    Stdio.printf("scalar/ptr/assigned out %d\n", x4);
    // scalar/owned
    i32 x5 = 120;
    if (go) { T* x5 = new T(); x5.id = 1020;  Stdio.printf("scalar/owned in %d\n", x5.id); }
    Stdio.printf("scalar/owned out %d\n", x5);
    // scalar/owned/assigned
    i32 x6 = 124;
    if (go) { T* x6 = new T(); x6.id = 1024; x6 = new T(); x6.id = 1074; Stdio.printf("scalar/owned/assigned in %d\n", x6.id); }
    Stdio.printf("scalar/owned/assigned out %d\n", x6);
    // scalar/arr
    i32 x7 = 128;
    if (go) { i32 x7[2]; x7[0] = 1028; x7[1] = 1029;  Stdio.printf("scalar/arr in %d %d\n", x7[0], x7[1]); }
    Stdio.printf("scalar/arr out %d\n", x7);
    // scalar/arr/assigned
    i32 x8 = 132;
    if (go) { i32 x8[2]; x8[0] = 1032; x8[1] = 1033; x8[0] = x8[1]; Stdio.printf("scalar/arr/assigned in %d %d\n", x8[0], x8[1]); }
    Stdio.printf("scalar/arr/assigned out %d\n", x8);
    // scalar/ownarr
    i32 x9 = 136;
    if (go) { T* x9[2]; x9[0] = new T(); x9[0].id = 1036; x9[1] = new T(); x9[1].id = 1037;  Stdio.printf("scalar/ownarr in %d %d\n", x9[0].id, x9[1].id); }
    Stdio.printf("scalar/ownarr out %d\n", x9);
    // scalar/ownarr/assigned
    i32 x10 = 140;
    if (go) { T* x10[2]; x10[0] = new T(); x10[0].id = 1040; x10[1] = new T(); x10[1].id = 1041; x10[0] = new T(); x10[0].id = 1100; Stdio.printf("scalar/ownarr/assigned in %d %d\n", x10[0].id, x10[1].id); }
    Stdio.printf("scalar/ownarr/assigned out %d\n", x10);
    // scalar/value
    i32 x11 = 144;
    if (go) { V x11; x11.a = 1044; x11.b = 1045;  Stdio.printf("scalar/value in %d %d\n", x11.a, x11.b); }
    Stdio.printf("scalar/value out %d\n", x11);
    // scalar/value/assigned
    i32 x12 = 148;
    if (go) { V x12; x12.a = 1048; x12.b = 1049; V w1048; w1048.a = 1118; w1048.b = 1119; x12 = w1048; Stdio.printf("scalar/value/assigned in %d %d\n", x12.a, x12.b); }
    Stdio.printf("scalar/value/assigned out %d\n", x12);
    // ptr/scalar
    T* x13 = keep;
    if (go) { i32 x13 = 1052;  Stdio.printf("ptr/scalar in %d\n", x13); }
    Stdio.printf("ptr/scalar out %d\n", x13.id);
    // ptr/scalar/assigned
    T* x14 = keep;
    if (go) { i32 x14 = 1056; x14 = x14 + 1056; Stdio.printf("ptr/scalar/assigned in %d\n", x14); }
    Stdio.printf("ptr/scalar/assigned out %d\n", x14.id);
    // ptr/ptr
    T* x15 = keep;
    if (go) { T* x15 = keep;  Stdio.printf("ptr/ptr in %d\n", x15.id); }
    Stdio.printf("ptr/ptr out %d\n", x15.id);
    // ptr/ptr/assigned
    T* x16 = keep;
    if (go) { T* x16 = keep; x16 = keep2; Stdio.printf("ptr/ptr/assigned in %d\n", x16.id); }
    Stdio.printf("ptr/ptr/assigned out %d\n", x16.id);
    // ptr/owned
    T* x17 = keep;
    if (go) { T* x17 = new T(); x17.id = 1068;  Stdio.printf("ptr/owned in %d\n", x17.id); }
    Stdio.printf("ptr/owned out %d\n", x17.id);
    // ptr/owned/assigned
    T* x18 = keep;
    if (go) { T* x18 = new T(); x18.id = 1072; x18 = new T(); x18.id = 1122; Stdio.printf("ptr/owned/assigned in %d\n", x18.id); }
    Stdio.printf("ptr/owned/assigned out %d\n", x18.id);
    // ptr/arr
    T* x19 = keep;
    if (go) { i32 x19[2]; x19[0] = 1076; x19[1] = 1077;  Stdio.printf("ptr/arr in %d %d\n", x19[0], x19[1]); }
    Stdio.printf("ptr/arr out %d\n", x19.id);
    // ptr/arr/assigned
    T* x20 = keep;
    if (go) { i32 x20[2]; x20[0] = 1080; x20[1] = 1081; x20[0] = x20[1]; Stdio.printf("ptr/arr/assigned in %d %d\n", x20[0], x20[1]); }
    Stdio.printf("ptr/arr/assigned out %d\n", x20.id);
    // ptr/ownarr
    T* x21 = keep;
    if (go) { T* x21[2]; x21[0] = new T(); x21[0].id = 1084; x21[1] = new T(); x21[1].id = 1085;  Stdio.printf("ptr/ownarr in %d %d\n", x21[0].id, x21[1].id); }
    Stdio.printf("ptr/ownarr out %d\n", x21.id);
    // ptr/ownarr/assigned
    T* x22 = keep;
    if (go) { T* x22[2]; x22[0] = new T(); x22[0].id = 1088; x22[1] = new T(); x22[1].id = 1089; x22[0] = new T(); x22[0].id = 1148; Stdio.printf("ptr/ownarr/assigned in %d %d\n", x22[0].id, x22[1].id); }
    Stdio.printf("ptr/ownarr/assigned out %d\n", x22.id);
    // ptr/value
    T* x23 = keep;
    if (go) { V x23; x23.a = 1092; x23.b = 1093;  Stdio.printf("ptr/value in %d %d\n", x23.a, x23.b); }
    Stdio.printf("ptr/value out %d\n", x23.id);
    // ptr/value/assigned
    T* x24 = keep;
    if (go) { V x24; x24.a = 1096; x24.b = 1097; V w1096; w1096.a = 1166; w1096.b = 1167; x24 = w1096; Stdio.printf("ptr/value/assigned in %d %d\n", x24.a, x24.b); }
    Stdio.printf("ptr/value/assigned out %d\n", x24.id);
    // owned/scalar
    T* x25 = new T(); x25.id = 200;
    if (go) { i32 x25 = 1100;  Stdio.printf("owned/scalar in %d\n", x25); }
    Stdio.printf("owned/scalar out %d\n", x25.id);
    // owned/scalar/assigned
    T* x26 = new T(); x26.id = 204;
    if (go) { i32 x26 = 1104; x26 = x26 + 1104; Stdio.printf("owned/scalar/assigned in %d\n", x26); }
    Stdio.printf("owned/scalar/assigned out %d\n", x26.id);
    // owned/ptr
    T* x27 = new T(); x27.id = 208;
    if (go) { T* x27 = keep;  Stdio.printf("owned/ptr in %d\n", x27.id); }
    Stdio.printf("owned/ptr out %d\n", x27.id);
    // owned/ptr/assigned
    T* x28 = new T(); x28.id = 212;
    if (go) { T* x28 = keep; x28 = keep2; Stdio.printf("owned/ptr/assigned in %d\n", x28.id); }
    Stdio.printf("owned/ptr/assigned out %d\n", x28.id);
    // owned/owned
    T* x29 = new T(); x29.id = 216;
    if (go) { T* x29 = new T(); x29.id = 1116;  Stdio.printf("owned/owned in %d\n", x29.id); }
    Stdio.printf("owned/owned out %d\n", x29.id);
    // owned/owned/assigned
    T* x30 = new T(); x30.id = 220;
    if (go) { T* x30 = new T(); x30.id = 1120; x30 = new T(); x30.id = 1170; Stdio.printf("owned/owned/assigned in %d\n", x30.id); }
    Stdio.printf("owned/owned/assigned out %d\n", x30.id);
    // owned/arr
    T* x31 = new T(); x31.id = 224;
    if (go) { i32 x31[2]; x31[0] = 1124; x31[1] = 1125;  Stdio.printf("owned/arr in %d %d\n", x31[0], x31[1]); }
    Stdio.printf("owned/arr out %d\n", x31.id);
    // owned/arr/assigned
    T* x32 = new T(); x32.id = 228;
    if (go) { i32 x32[2]; x32[0] = 1128; x32[1] = 1129; x32[0] = x32[1]; Stdio.printf("owned/arr/assigned in %d %d\n", x32[0], x32[1]); }
    Stdio.printf("owned/arr/assigned out %d\n", x32.id);
    // owned/ownarr
    T* x33 = new T(); x33.id = 232;
    if (go) { T* x33[2]; x33[0] = new T(); x33[0].id = 1132; x33[1] = new T(); x33[1].id = 1133;  Stdio.printf("owned/ownarr in %d %d\n", x33[0].id, x33[1].id); }
    Stdio.printf("owned/ownarr out %d\n", x33.id);
    // owned/ownarr/assigned
    T* x34 = new T(); x34.id = 236;
    if (go) { T* x34[2]; x34[0] = new T(); x34[0].id = 1136; x34[1] = new T(); x34[1].id = 1137; x34[0] = new T(); x34[0].id = 1196; Stdio.printf("owned/ownarr/assigned in %d %d\n", x34[0].id, x34[1].id); }
    Stdio.printf("owned/ownarr/assigned out %d\n", x34.id);
    // owned/value
    T* x35 = new T(); x35.id = 240;
    if (go) { V x35; x35.a = 1140; x35.b = 1141;  Stdio.printf("owned/value in %d %d\n", x35.a, x35.b); }
    Stdio.printf("owned/value out %d\n", x35.id);
    // owned/value/assigned
    T* x36 = new T(); x36.id = 244;
    if (go) { V x36; x36.a = 1144; x36.b = 1145; V w1144; w1144.a = 1214; w1144.b = 1215; x36 = w1144; Stdio.printf("owned/value/assigned in %d %d\n", x36.a, x36.b); }
    Stdio.printf("owned/value/assigned out %d\n", x36.id);
    // arr/scalar
    i32 x37[2]; x37[0] = 248; x37[1] = 249;
    if (go) { i32 x37 = 1148;  Stdio.printf("arr/scalar in %d\n", x37); }
    Stdio.printf("arr/scalar out %d %d\n", x37[0], x37[1]);
    // arr/scalar/assigned
    i32 x38[2]; x38[0] = 252; x38[1] = 253;
    if (go) { i32 x38 = 1152; x38 = x38 + 1152; Stdio.printf("arr/scalar/assigned in %d\n", x38); }
    Stdio.printf("arr/scalar/assigned out %d %d\n", x38[0], x38[1]);
    // arr/ptr
    i32 x39[2]; x39[0] = 256; x39[1] = 257;
    if (go) { T* x39 = keep;  Stdio.printf("arr/ptr in %d\n", x39.id); }
    Stdio.printf("arr/ptr out %d %d\n", x39[0], x39[1]);
    // arr/ptr/assigned
    i32 x40[2]; x40[0] = 260; x40[1] = 261;
    if (go) { T* x40 = keep; x40 = keep2; Stdio.printf("arr/ptr/assigned in %d\n", x40.id); }
    Stdio.printf("arr/ptr/assigned out %d %d\n", x40[0], x40[1]);
    // arr/owned
    i32 x41[2]; x41[0] = 264; x41[1] = 265;
    if (go) { T* x41 = new T(); x41.id = 1164;  Stdio.printf("arr/owned in %d\n", x41.id); }
    Stdio.printf("arr/owned out %d %d\n", x41[0], x41[1]);
    // arr/owned/assigned
    i32 x42[2]; x42[0] = 268; x42[1] = 269;
    if (go) { T* x42 = new T(); x42.id = 1168; x42 = new T(); x42.id = 1218; Stdio.printf("arr/owned/assigned in %d\n", x42.id); }
    Stdio.printf("arr/owned/assigned out %d %d\n", x42[0], x42[1]);
    // arr/ownarr
    i32 x43[2]; x43[0] = 272; x43[1] = 273;
    if (go) { T* x43[2]; x43[0] = new T(); x43[0].id = 1172; x43[1] = new T(); x43[1].id = 1173;  Stdio.printf("arr/ownarr in %d %d\n", x43[0].id, x43[1].id); }
    Stdio.printf("arr/ownarr out %d %d\n", x43[0], x43[1]);
    // arr/ownarr/assigned
    i32 x44[2]; x44[0] = 276; x44[1] = 277;
    if (go) { T* x44[2]; x44[0] = new T(); x44[0].id = 1176; x44[1] = new T(); x44[1].id = 1177; x44[0] = new T(); x44[0].id = 1236; Stdio.printf("arr/ownarr/assigned in %d %d\n", x44[0].id, x44[1].id); }
    Stdio.printf("arr/ownarr/assigned out %d %d\n", x44[0], x44[1]);
    // ownarr/scalar
    T* x45[2]; x45[0] = new T(); x45[0].id = 280; x45[1] = new T(); x45[1].id = 281;
    if (go) { i32 x45 = 1180;  Stdio.printf("ownarr/scalar in %d\n", x45); }
    Stdio.printf("ownarr/scalar out %d %d\n", x45[0].id, x45[1].id);
    // ownarr/scalar/assigned
    T* x46[2]; x46[0] = new T(); x46[0].id = 284; x46[1] = new T(); x46[1].id = 285;
    if (go) { i32 x46 = 1184; x46 = x46 + 1184; Stdio.printf("ownarr/scalar/assigned in %d\n", x46); }
    Stdio.printf("ownarr/scalar/assigned out %d %d\n", x46[0].id, x46[1].id);
    // ownarr/ptr
    T* x47[2]; x47[0] = new T(); x47[0].id = 288; x47[1] = new T(); x47[1].id = 289;
    if (go) { T* x47 = keep;  Stdio.printf("ownarr/ptr in %d\n", x47.id); }
    Stdio.printf("ownarr/ptr out %d %d\n", x47[0].id, x47[1].id);
    // ownarr/ptr/assigned
    T* x48[2]; x48[0] = new T(); x48[0].id = 292; x48[1] = new T(); x48[1].id = 293;
    if (go) { T* x48 = keep; x48 = keep2; Stdio.printf("ownarr/ptr/assigned in %d\n", x48.id); }
    Stdio.printf("ownarr/ptr/assigned out %d %d\n", x48[0].id, x48[1].id);
    // ownarr/owned
    T* x49[2]; x49[0] = new T(); x49[0].id = 296; x49[1] = new T(); x49[1].id = 297;
    if (go) { T* x49 = new T(); x49.id = 1196;  Stdio.printf("ownarr/owned in %d\n", x49.id); }
    Stdio.printf("ownarr/owned out %d %d\n", x49[0].id, x49[1].id);
    // ownarr/owned/assigned
    T* x50[2]; x50[0] = new T(); x50[0].id = 300; x50[1] = new T(); x50[1].id = 301;
    if (go) { T* x50 = new T(); x50.id = 1200; x50 = new T(); x50.id = 1250; Stdio.printf("ownarr/owned/assigned in %d\n", x50.id); }
    Stdio.printf("ownarr/owned/assigned out %d %d\n", x50[0].id, x50[1].id);
    // ownarr/arr
    T* x51[2]; x51[0] = new T(); x51[0].id = 304; x51[1] = new T(); x51[1].id = 305;
    if (go) { i32 x51[2]; x51[0] = 1204; x51[1] = 1205;  Stdio.printf("ownarr/arr in %d %d\n", x51[0], x51[1]); }
    Stdio.printf("ownarr/arr out %d %d\n", x51[0].id, x51[1].id);
    // ownarr/arr/assigned
    T* x52[2]; x52[0] = new T(); x52[0].id = 308; x52[1] = new T(); x52[1].id = 309;
    if (go) { i32 x52[2]; x52[0] = 1208; x52[1] = 1209; x52[0] = x52[1]; Stdio.printf("ownarr/arr/assigned in %d %d\n", x52[0], x52[1]); }
    Stdio.printf("ownarr/arr/assigned out %d %d\n", x52[0].id, x52[1].id);
    // value/scalar
    V x53; x53.a = 312; x53.b = 313;
    if (go) { i32 x53 = 1212;  Stdio.printf("value/scalar in %d\n", x53); }
    Stdio.printf("value/scalar out %d %d\n", x53.a, x53.b);
    // value/scalar/assigned
    V x54; x54.a = 316; x54.b = 317;
    if (go) { i32 x54 = 1216; x54 = x54 + 1216; Stdio.printf("value/scalar/assigned in %d\n", x54); }
    Stdio.printf("value/scalar/assigned out %d %d\n", x54.a, x54.b);
    // value/ptr
    V x55; x55.a = 320; x55.b = 321;
    if (go) { T* x55 = keep;  Stdio.printf("value/ptr in %d\n", x55.id); }
    Stdio.printf("value/ptr out %d %d\n", x55.a, x55.b);
    // value/ptr/assigned
    V x56; x56.a = 324; x56.b = 325;
    if (go) { T* x56 = keep; x56 = keep2; Stdio.printf("value/ptr/assigned in %d\n", x56.id); }
    Stdio.printf("value/ptr/assigned out %d %d\n", x56.a, x56.b);
    // value/owned
    V x57; x57.a = 328; x57.b = 329;
    if (go) { T* x57 = new T(); x57.id = 1228;  Stdio.printf("value/owned in %d\n", x57.id); }
    Stdio.printf("value/owned out %d %d\n", x57.a, x57.b);
    // value/owned/assigned
    V x58; x58.a = 332; x58.b = 333;
    if (go) { T* x58 = new T(); x58.id = 1232; x58 = new T(); x58.id = 1282; Stdio.printf("value/owned/assigned in %d\n", x58.id); }
    Stdio.printf("value/owned/assigned out %d %d\n", x58.a, x58.b);
    return 0;
    }
