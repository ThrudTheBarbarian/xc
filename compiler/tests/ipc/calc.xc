// calc.xc — the protocol tests/ipc/macos.sh's worker serves and its client
// calls.
protocol Calc :version(1.2) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    void echo(String* s, block reply void(String* back, Error* e));
    void note(String* s);
    void notes(block reply void(i32 n, Error* e));
    void crash(block reply void(bool ok, Error* e));
    void pid(block reply void(i32 pid, Error* e));
    }
