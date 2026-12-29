//xtc-na: xt6502, m68k, wasm32, arm9 — the in-process transport needs threads and a monotonic clock (RunLoop)
// ipc_secret_sharedbuffer.xc — `secret: SharedBuffer*` on :ipc parameters
// (#1605): an argument and a reply parameter declared `secret:
// SharedBuffer*` cross the call through encodeSecretBuffer, and the
// receiver's buffer is secret storage (SharedBuffer._isSecret) and
// read-only. A plain SharedBuffer* parameter stays plain. The frame a
// transport between processes sends is secret storage for a secret
// payload, and a frame that arrives holding a secret SharedBuffer record
// decodes into secret storage.
#import "Foundation.xc"
#import "IPC.xc"

protocol VaultBuf :version(1.0) :ipc
    {
    void seal(secret: SharedBuffer* b, u32 tag, block reply void(secret: SharedBuffer* out, u32 tagBack, Error* e));
    void label(SharedBuffer* name, block reply void(SharedBuffer* back, Error* e));
    void len(secret: SharedBuffer* b, block reply void(u64 n, Error* e));
    void deny(secret: SharedBuffer* b, block reply void(secret: SharedBuffer* out, Error* e));
    }

// Public facts about a buffer, read where the sema sees a plain one.
u64 plainLen(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u64)0 : b.length();
    }
bool plainReadOnly(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? false : b.isReadOnly();
    }
bool plainNil(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0;
    }
u8* plainBytes(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u8*)0 : b.bytes();
    }

u32 gSealSecret;
u32 gSealReadOnly;
u32 gLabelSecret;

class VaultBufImpl <VaultBuf>
    {
    void seal(secret: SharedBuffer* b, u32 tag, block reply void(secret: SharedBuffer* out, u32 tagBack, Error* e))
        {
        gSealSecret = SharedBuffer._isSecret(b) ? 1 : 0;
        gSealReadOnly = plainReadOnly(b) ? 1 : 0;
        u64 n = plainLen(b);
        secret: SharedBuffer* o = SharedBuffer.withLength(n);
        u8* p = plainBytes(o);
        u8* q = plainBytes(b);
        for (u64 i = (u64)0; i < n; i++)
            p[i] = (u8)(q[i] ^ (u8)0x5A);
        reply(o, tag + (u32)1, nil);
        }
    void label(SharedBuffer* name, block reply void(SharedBuffer* back, Error* e))
        {
        gLabelSecret = SharedBuffer._isSecret(name) ? 1 : 0;
        reply(name, nil);
        }
    void len(secret: SharedBuffer* b, block reply void(u64 n, Error* e))
        {
        reply(plainLen(b), nil);
        }
    void deny(secret: SharedBuffer* b, block reply void(secret: SharedBuffer* out, Error* e))
        {
        reply((SharedBuffer*)0, (Error*)IPCError.withC(IPCError.remote(), "denied"));
        }
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

i32 main(void)
    {
    VaultBuf.serve(String.withCString("org.example.vaultbuf"), new VaultBufImpl(), nil);
    auto vb = VaultBuf.connect(String.withCString("org.example.vaultbuf"), nil);

    u8 raw[4] = { 0x1B, 0x18, 0x19, 0x7B };   // "ABC!" xor 0x5A
    secret: SharedBuffer* sealed = SharedBuffer.withLength((u64)4);
    u8* sp = plainBytes(sealed);
    for (u32 i = (u32)0; i < (u32)4; i++)
        sp[i] = raw[i];
    Stdio.printf("sealed: secret %u, read-only %u\n", SharedBuffer._isSecret(sealed) ? 1 : 0,
                 plainReadOnly(sealed) ? 1 : 0);
    auto r = vb.sealWait(sealed, (u32)7, (u32)0);
    if (r.error != nil)
        {
        Stdio.printf("seal failed: %s\n", r.error.message().cString());
        return 1;
        }
    Stdio.printf("seal: worker's argument secret %u, read-only %u; reply secret %u, read-only %u, tag %u\n",
                 gSealSecret, gSealReadOnly, SharedBuffer._isSecret(r.out) ? 1 : 0,
                 plainReadOnly(r.out) ? 1 : 0, r.tagBack);
    u64 n = plainLen(r.out);
    u8* q = plainBytes(r.out);
    bool ok = n == (u64)4;
    for (u64 i = (u64)0; i < n && i < (u64)4; i++)
        if ((u8)(q[i] ^ (u8)0x5A) != raw[i])
            ok = false;
    Stdio.printf("seal: reply %lu bytes, plaintext %s\n", n, ok ? "ABC!" : "wrong");
    Stdio.printf("sealed after the send: length %lu, bytes %s\n", plainLen(sealed),
                 plainNil(sealed) ? "null" : plainBytes(sealed) == (u8*)0 ? "null" : "kept");
    SharedBuffer* cp = r.out.copy();
    Stdio.printf("copy: secret %u, writable %u\n", SharedBuffer._isSecret(cp) ? 1 : 0, plainReadOnly(cp) ? 0 : 1);
    plainBytes(cp)[0] = (u8)9;
    Stdio.printf("copy: first %u, received still %u\n", (u32)plainBytes(cp)[0], (u32)plainBytes(r.out)[0]);

    SharedBuffer* box = SharedBuffer.withLength((u64)3);
    box.bytes()[0] = (u8)'b';
    box.bytes()[1] = (u8)'o';
    box.bytes()[2] = (u8)'x';
    auto l = vb.labelWait(box, (u32)0);
    Stdio.printf("label: plain before the send %u, worker's argument secret %u, reply secret %u, back %s\n",
                 SharedBuffer._isSecret(box) ? 1 : 0, gLabelSecret, SharedBuffer._isSecret(l.back) ? 1 : 0,
                 plainLen(l.back) == (u64)3 ? "box" : "wrong");

    auto z = vb.lenWait((SharedBuffer*)0, (u32)0);
    Stdio.printf("nil: length %lu (%s)\n", z.n, msg(z.error));
    auto d = vb.denyWait(SharedBuffer.withLength((u64)1), (u32)0);
    Stdio.printf("error: %s, out %s\n", msg(d.error), plainNil(d.out) ? "nil" : "kept");

    // The wire frame.
    VaultBuf_sealReply* sr = new VaultBuf_sealReply();
    secret: SharedBuffer* sb = SharedBuffer.withLength((u64)2);
    plainBytes(sb)[0] = (u8)1;
    sr.out = sb;
    sr.tagBack = (u32)1;
    Data* sp2 = IPCPayload.pack((Object*)sr);
    VaultBuf_labelReply* lr = new VaultBuf_labelReply();
    lr.back = SharedBuffer.withLength((u64)2);
    Data* pp = IPCPayload.pack((Object*)lr);
    Data* fp = IPCMessage.make(IPCMessage.reply(), (u64)1, (u32)0, pp).encode();
    Data* fs = IPCMessage.make(IPCMessage.reply(), (u64)1, (u32)0, sp2).encode();
    IPCError* why = nil;
    IPCMessage* dm = IPCMessage.decode(declassify(fs).bytes(), (u64)declassify(fs.length()), (u32)0, &why);
    Stdio.printf("frame: plain %u, secret %u; decoded secret payload %u\n", Data._isSecret(fp) ? 1 : 0,
                 Data._isSecret(fs) ? 1 : 0, Data._isSecret(dm.payload) ? 1 : 0);
    return 0;
    }
