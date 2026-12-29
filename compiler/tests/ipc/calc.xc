// calc.xc — the protocol tests/ipc/macos.sh's worker serves and its client
// calls.
protocol Calc :version(1.4) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    void echo(String* s, block reply void(String* back, Error* e));
    void note(String* s);
    void notes(block reply void(i32 n, Error* e));
    void crash(block reply void(bool ok, Error* e));
    void pid(block reply void(i32 pid, Error* e));
    void digest(SharedBuffer* b, block reply void(u64 sum, u64 len, bool readOnly, Error* e));
    void keep(SharedBuffer* b, block reply void(u64 len, Error* e));
    void peek(u64 at, block reply void(u32 v, Error* e));
    void make(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e));
    void gone(block reply void(i32 n, Error* e));
    void caller(block reply void(i32 pid, u32 euid, Error* e));
#ifdef SEAL_PLAIN
    void seal(SharedBuffer* b, block reply void(SharedBuffer* out, u32 wasSecret, u32 wasReadOnly, Error* e));
#else
    void seal(secret: SharedBuffer* b, block reply void(secret: SharedBuffer* out, u32 wasSecret, u32 wasReadOnly, Error* e));
#endif
    void plainbuf(SharedBuffer* b, block reply void(u32 wasSecret, Error* e));
    void hold(secret: SharedBuffer* b, block reply void(u64 len, Error* e));
    void release(block reply void(u64 len, Error* e));
    }
