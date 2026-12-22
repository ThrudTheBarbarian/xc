// callback_name_is_type.xc — a `callback` or `block` header whose declared
// name is also a type's: `callback entry void(void)` beside a `struct entry`
// (arm9's libc declares one, and Thread.spawn names its callback so). A type
// follows the name, so it is the name, not the return type, which a '('
// follows.
#use Stdio
struct entry
    {
    i32 key;
    }
i32 keyOf(entry* e) { return e.key; }
class Counter
    {
    i32 _n;
    void bump(void) { _n = _n + 1; }
    i32 n(void) { return _n; }
    }
i32 twice(i32 x) { return x * 2; }
i32 viaBlock(i32 v)
    {
    block entry i32(i32) = block i32(i32 w) { return w + 1; };
    return entry(v);
    }
i32 main(void)
    {
    Counter* c = new Counter();
    callback entry void(void) = &c.bump;
    if (entry) { entry(); }
    if (entry) { entry(); }
    callback key i32(i32 x) = &twice;
    entry* e = new entry[1];
    if (key) { e[0].key = key(20) + viaBlock(1); }
    printf("count %d, key %d\n", c.n(), keyOf(e));
    return 0;
    }
