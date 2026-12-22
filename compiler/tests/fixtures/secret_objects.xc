// secret_objects.xc — a Data or String stored into a `secret:` local moves
// its bytes into secret storage (#1605): by an initialiser (key) and by an
// assignment (pw), each through its class's _secretMark, which also wipes
// the buffer the bytes leave. A String that is not stored into a secret stays
// ordinary. "marks 110" is key, pw and the plain one; both old buffers read
// zero straight after the move.
//
//xtc-na: xt6502 — no secret arrays there (its heap is its own allocator)
#import "Stdio.xc"
#import "Data.xc"
u32 gDLeft;
u32 gSLeft;
u32 marks(void)
{
    u8 src[16];
    for (u32 i = 0; i < 16; i++)
        src[i] = (u8)(0xA0 + i);
    Data* plain = Data.withBytes(&src[0], 16);
    u8* oldD = plain.bytes();
    secret: Data* key = plain;               // the Data moves into secret storage
    // Read straight away: a later allocation may take the freed block.
    for (u32 i = 0; i < 16; i++)
        if (oldD[i] >= 0xA0) gDLeft++;
    u32 r = Data._isSecret(key) ? 1 : 0;
    secret: String* pw;
    String* s = String.withCString("hunter2hunter2");
    u8* oldS = s.cString();
    pw = s;                                  // the String moves too
    for (u32 i = 0; i < 14; i++)
        if (oldS[i] == (u8)'h' || oldS[i] == (u8)'u' || oldS[i] == (u8)'2') gSLeft++;
    r = r * 10 + (String._isSecret(pw) ? 1 : 0);
    String* other = String.withCString("plainplain");
    r = r * 10 + (String._isSecret(other) ? 1 : 0);
    return r;
}
i32 main(void)
{
    u32 r = marks();
    Stdio.printf("marks %u, old data left %u, old string left %u\n", r, gDLeft, gSLeft);
    return 0;
}
