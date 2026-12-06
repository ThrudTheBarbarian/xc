// A static method has no self (#1015).
// xtc: error "Undefined identifier 'self'"
class K
    {
    u32 base;
    bool big(u32 v) { return v > base; }
    static bool check(u32 v) { return self.base > v; }
    }
i32 main(void)
{
    return K.check((u32)5) ? 1 : 0;
}
