//xtc-na: xt6502, m68k, wasm32, arm9 — the in-process transport needs threads and a monotonic clock (RunLoop)
// ipc_sharedbuffer.xc — SharedBuffer through the in-process transport
// (private:docs/Design/ipc.md §10).
//
//   S1  a buffer sent to the worker: the worker reads it, read-only, and the
//       sender's buffer is empty after the send
//   S2  a buffer in a reply: read-only for the client; copy() is writable
//       and leaves the received one as it was
//   S3  two buffers in one call, one of them empty
//   S4  a SharedBuffer archived outside an IPC message does not decode
#import "Foundation.xc"
#import "IPC.xc"

protocol Bulk :version(1.0) :ipc
    {
    void sum(SharedBuffer* b, block reply void(u64 total, u64 len, bool readOnly, Error* e));
    void fill(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e));
    void both(SharedBuffer* a, SharedBuffer* b, block reply void(u64 la, u64 lb, bool ra, Error* e));
    }

class BulkImpl <Bulk>
    {
    void sum(SharedBuffer* b, block reply void(u64 total, u64 len, bool readOnly, Error* e))
        {
        u64 t = (u64)0;
        u8* p = b.bytes();
        for (u64 i = (u64)0; i < b.length(); i++)
            t = t + (u64)p[i];
        reply(t, b.length(), b.isReadOnly(), nil);
        }
    void fill(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e))
        {
        SharedBuffer* b = SharedBuffer.withLength(n);
        u8* p = b.bytes();
        for (u64 i = (u64)0; i < n; i++)
            p[i] = v;
        reply(b, nil);
        }
    void both(SharedBuffer* a, SharedBuffer* b, block reply void(u64 la, u64 lb, bool ra, Error* e))
        {
        reply(a.length(), b.length(), a.isReadOnly(), nil);
        }
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

i32 main(void)
    {
    Bulk.serve(String.withCString("org.example.bulk"), new BulkImpl(), nil);
    auto bp = Bulk.connect(String.withCString("org.example.bulk"), nil);

    // S1
    u64 n = (u64)1048576;
    SharedBuffer* b = SharedBuffer.withLength(n);
    u8* p = b.bytes();
    u64 want = (u64)0;
    for (u64 i = (u64)0; i < n; i++)
        {
        p[i] = (u8)(i % (u64)251);
        want = want + (u64)p[i];
        }
    Stdio.printf("S1 writable before the send: %s\n", b.isReadOnly() ? "no" : "yes");
    auto r1 = bp.sumWait(b, (u32)0);
    Stdio.printf("S1 sum %lu (want %lu) of %lu bytes, read-only in the worker: %s (%s)\n",
                 r1.total, want, r1.len, r1.readOnly ? "yes" : "no", msg(r1.error));
    Stdio.printf("S1 after the send: length %lu, bytes %s\n", b.length(), b.bytes() == (u8*)0 ? "null" : "kept");

    // S2
    auto r2 = bp.fillWait((u64)100000, (u8)7, (u32)0);
    SharedBuffer* got = r2.b;
    Stdio.printf("S2 got %lu bytes, first %u last %u, read-only: %s (%s)\n", got.length(),
                 (u32)got.bytes()[0], (u32)got.bytes()[got.length() - (u64)1], got.isReadOnly() ? "yes" : "no", msg(r2.error));
    SharedBuffer* mine = got.copy();
    mine.bytes()[0] = (u8)9;
    Stdio.printf("S2 copy: writable %s, first %u; the received one still %u\n",
                 mine.isReadOnly() ? "no" : "yes", (u32)mine.bytes()[0], (u32)got.bytes()[0]);

    // S3
    SharedBuffer* a = SharedBuffer.withLength((u64)5000);
    SharedBuffer* e = SharedBuffer.withLength((u64)0);
    auto r3 = bp.bothWait(a, e, (u32)0);
    Stdio.printf("S3 lengths %lu and %lu, first read-only: %s (%s)\n", r3.la, r3.lb, r3.ra ? "yes" : "no", msg(r3.error));

    // S4
    SharedBuffer* loose = SharedBuffer.withLength((u64)16);
    Data* arch = Coder.archive((Object*)loose, (u8)0);
    Set* allowed = new Set();
    allowed.add((Hashable*)String.withCString("SharedBuffer"));
    try
        {
        Object* o = Coder.unarchiveStrict(arch, allowed, (CoderLimits*)0);
        Stdio.printf("S4 decoded: %s\n", o == nil ? "nil" : "an object");
        }
    catch (CoderError ce)
        {
        Stdio.printf("S4 %s\n", ce.message().cString());
        }
    return (i32)0;
    }
