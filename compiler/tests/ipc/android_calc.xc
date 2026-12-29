// android_calc.xc — the protocol tests/ipc/android.sh's worker serves and
// its client calls: a small cross-process check of calls, errors, one-way
// notes, SharedBuffers (plain and secret) and an exit mid-call.
protocol AndroidCalc :version(1.0) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    void echo(String* s, block reply void(String* back, Error* e));
    void note(i32 v);
    void notes(block reply void(i32 n, Error* e));
    void digest(SharedBuffer* b, block reply void(u64 sum, u64 len, bool readOnly, Error* e));
    void make(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e));
    void seal(secret: SharedBuffer* b, block reply void(secret: SharedBuffer* out, u32 wasSecret, u32 wasReadOnly, Error* e));
    void plainbuf(SharedBuffer* b, block reply void(u32 wasSecret, Error* e));
    void crash(block reply void(bool ok, Error* e));
    }
