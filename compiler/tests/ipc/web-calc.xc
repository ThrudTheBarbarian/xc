// web-calc.xc — the protocol tests/ipc/web-node.sh's worker serves and its
// client calls: Calc's shape, with the caller's origin rather than a pid.
protocol WebCalc :version(1.0) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    void echo(String* s, block reply void(String* back, Error* e));
    void note(String* s);
    void notes(block reply void(i32 n, Error* e));
    void crash(block reply void(bool ok, Error* e));
    void digest(SharedBuffer* b, block reply void(u64 sum, u64 len, bool readOnly, Error* e));
    void make(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e));
    void gone(block reply void(i32 n, Error* e));
    void caller(block reply void(String* origin, i32 pid, u32 euid, Error* e));
    }
