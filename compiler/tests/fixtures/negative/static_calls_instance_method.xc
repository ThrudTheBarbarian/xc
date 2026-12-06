// A static method cannot call an instance method by its bare name: it has no
// instance to call it on (#1015).
// xtc: error "'big' is an instance method of K, and a static method has no instance: make the method static, or call it on an instance"
class K
    {
    u32 base;
    bool big(u32 v) { return v > base; }
    static bool check(u32 v) { return big(v); }
    }
i32 main(void)
{
    return K.check((u32)5) ? 1 : 0;
}
