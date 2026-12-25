//xtc-na: xt6502, m68k, wasm32, arm9 — the in-process transport needs threads and a monotonic clock (RunLoop)
// ipc_secret.xc — `secret:` on :ipc parameters (#1605): an argument and a
// reply parameter declared `secret: Data*` cross the call through
// encodeSecret and decodeSecret. The worker's argument and the caller's
// reply each arrive in secret storage, and a plain argument stays plain,
// one whose text spells out a secret record among them. The frame a
// transport between processes sends is secret storage for a secret
// payload, and a frame that arrives holding a secret record decodes into
// secret storage, one holding only that text as a string does not.
#import "Foundation.xc"
#import "IPC.xc"

protocol Vault :version(1.0) :ipc
    {
    void open(secret: Data* sealed, u32 tag, block reply void(secret: Data* plain, u32 tagBack, Error* e));
    void label(Data* name, block reply void(Data* back, Error* e));
    void spell(String* text, block reply void(String* back, Error* e));
    }

u32 gSealedSecret;
u32 gNameSecret;
u32 gTextSecret;

class VaultImpl <Vault>
    {
    void open(secret: Data* sealed, u32 tag, block reply void(secret: Data* plain, u32 tagBack, Error* e))
        {
        gSealedSecret = Data._isSecret(sealed) ? 1 : 0;
        // "Decrypting": each byte xor 0x5A.
        u8 out[8];
        u32 n = declassify(sealed.length());
        for (u32 i = 0; i < n && i < 8; i++)
            out[i] = (u8)(declassify(sealed.bytes()[i]) ^ (u8)0x5A);
        secret: Data* p = Data.withBytes(&out[0], n);
        reply(p, tag + (u32)1, nil);
        }
    void label(Data* name, block reply void(Data* back, Error* e))
        {
        gNameSecret = Data._isSecret(name) ? 1 : 0;
        reply(name, nil);
        }
    void spell(String* text, block reply void(String* back, Error* e))
        {
        gTextSecret = String._isSecret(text) ? 1 : 0;
        reply(text, nil);
        }
    }

i32 main(void)
    {
    Vault.serve(String.withCString("org.example.vault"), new VaultImpl(), nil);
    auto vp = Vault.connect(String.withCString("org.example.vault"), nil);
    u8 raw[4] = { 0x1B, 0x18, 0x19, 0x7B };   // "ABC!" xor 0x5A
    secret: Data* sealed = Data.withBytes(&raw[0], 4);
    auto r = vp.openWait(sealed, (u32)7, (u32)0);
    if (r.error != nil)
        {
        Stdio.printf("open failed\n");
        return 1;
        }
    Stdio.printf("open: worker's argument secret %u, reply secret %u, tag %u, plain %s\n", gSealedSecret,
                 Data._isSecret(r.plain) ? 1 : 0, r.tagBack, declassify(r.plain).stringValue().cString());
    auto l = vp.labelWait(Data.withBytes((u8*)"box", 3), (u32)0);
    Stdio.printf("label: worker's argument secret %u, reply secret %u, back %s\n", gNameSecret,
                 Data._isSecret(l.back) ? 1 : 0, l.back.stringValue().cString());
    String* fake = String.withCString("{\"$class\":\"Data\",\"$secret\":true,\"$base64\":\"AAAA\"}");
    auto t = vp.spellWait(fake, (u32)0);
    Stdio.printf("spell: worker's argument secret %u, reply secret %u, same text %u\n", gTextSecret,
                 String._isSecret(t.back) ? 1 : 0, t.back.equals(fake) ? 1 : 0);
    // The wire frame.
    Data* plainP = IPCPayload.pack((Object*)new Vault_labelReply());
    Data* fr = IPCMessage.make(IPCMessage.reply(), (u64)1, (u32)0, plainP).encode();
    Vault_openReply* sr = new Vault_openReply();
    sr.plain = Data.withBytes((u8*)"k", 1);
    Data* secretP = IPCPayload.pack((Object*)sr);
    Data* fs = IPCMessage.make(IPCMessage.reply(), (u64)1, (u32)0, secretP).encode();
    Vault_spellReply* tr = new Vault_spellReply();
    tr.back = fake;
    Data* ft = IPCMessage.make(IPCMessage.reply(), (u64)1, (u32)0, IPCPayload.pack((Object*)tr)).encode();
    IPCError* why = nil;
    IPCMessage* ms = IPCMessage.decode(declassify(fs).bytes(), (u64)declassify(fs.length()), (u32)0, &why);
    IPCMessage* mt = IPCMessage.decode(ft.bytes(), (u64)ft.length(), (u32)0, &why);
    Stdio.printf("frame: plain %u, secret %u; decoded secret %u, decoded text %u\n", Data._isSecret(fr) ? 1 : 0,
                 Data._isSecret(fs) ? 1 : 0, Data._isSecret(ms.payload) ? 1 : 0, Data._isSecret(mt.payload) ? 1 : 0);
    return 0;
    }
