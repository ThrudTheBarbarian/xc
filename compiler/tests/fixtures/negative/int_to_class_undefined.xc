// An undefined name given to a class pointer is reported once, as undefined:
// the u8 it is typed with afterwards draws no second error (#897).
// xtc: error "Undefined identifier 'missing'"
// xtc: nowarn "does not convert to the class pointer"
class Box { u32 n; }
i32 main(void)
{
    Box* b = missing;
    return b == 0 ? 0 : 1;
}
