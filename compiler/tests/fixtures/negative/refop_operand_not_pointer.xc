// `release` of a number, outside a class with a method of that name, is the
// reference operation on a value that is not a heap pointer: refused (#1902),
// not compiled as a count decrement before the value.
// xtc: error "`release` operand must be a heap pointer, got u32"
i32 main(void)
    {
    release((u32)7);
    return 0;
    }
