//xtc-na: xt6502, m68k, wasm32, arm9 — the in-process transport needs threads and a monotonic clock (RunLoop)
// ipc_secret_hash.xc — `secret:` in an :ipc method's signature hash (#1605).
//
//   H1  a protocol that writes no `secret:` hashes as before: the expected
//       values are those xcc gave before `secret:` reached :ipc
//   H2  two protocols that differ only in one reply parameter's `secret:`
//       hash that method differently, and only that method
//   H3  a client built with the plain reply parameter is refused by a worker
//       built with the secret one (signatureMismatch), before anything is
//       sent
#import "Foundation.xc"
#import "IPC.xc"

enum Mood = {calm, cross};

class Point <SecureCodable>
    {
    i32 x;
    void encodeWithCoder(Coder* c) { c.encodeI32(x, "x"); }
    void initWithCoder(Coder* c) { x = c.decodeI32("x"); }
    }

protocol Plain :version(1.0) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    void put(Data* d, String* s, Point* p, Mood m, block reply void(Data* back, bool ok, Error* e));
    void note(String* s);
    void ping(block reply void(Error* e));
    }

protocol KeysP :version(1.0) :ipc
    {
    void fetch(u32 id, block reply void(Data* key, Error* e));
    void count(block reply void(u32 n, Error* e));
    }

protocol KeysS :version(1.0) :ipc
    {
    void fetch(u32 id, block reply void(secret: Data* key, Error* e));
    void count(block reply void(u32 n, Error* e));
    }

class KeysSImpl <KeysS>
    {
    void fetch(u32 id, block reply void(secret: Data* key, Error* e)) { reply(Data.withBytes((u8*)"k", 1), nil); }
    void count(block reply void(u32 n, Error* e)) { reply((u32)3, nil); }
    }

i32 main(void)
    {
    // H1
    IPCInterface* i = Plain.ipc();
    for (u32 k = 0; k < i.hashes.count(); k++)
        Stdio.printf("H1 %s %s\n", ((String*)i.methods.get(k)).cString(), ((String*)i.hashes.get(k)).cString());
    // H2
    IPCInterface* p = KeysP.ipc();
    IPCInterface* s = KeysS.ipc();
    for (u32 k = 0; k < p.hashes.count(); k++)
        Stdio.printf("H2 %s %s\n", ((String*)p.methods.get(k)).cString(),
                     ((String*)p.hashes.get(k)).equals((String*)s.hashes.get(k)) ? "same" : "differs");
    // H3: the secret worker served under the plain protocol's name
    s.name = p.name;
    IPC.serve(String.withCString("org.example.keys"), s, (Object*)new KeysSImpl(), nil);
    auto c = KeysP.connect(String.withCString("org.example.keys"), nil);
    auto f = c.fetchWait((u32)1, (u32)0);
    IPCError* fe = (IPCError* ?)(Object*)f.error;
    Stdio.printf("H3 fetch %s\n", fe != nil && fe.code() == IPCError.signatureMismatch() ? "signatureMismatch" : "not refused");
    return 0;
    }
