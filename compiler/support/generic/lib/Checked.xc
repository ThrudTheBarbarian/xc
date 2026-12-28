// Checked.xc — the subscript checks of -fbounds-check=light (arm64 macOS,
// x86-64, win64) and of -fbounds-check on x86-64 and win64, imported by the
// compiler into such a build. An out-of-range subscript is named by its site,
// its index and the extent, and the program stops with status 134, as an
// abort does. -fbounds-check on arm64 macOS links rt-checked's reporter
// instead (a backtrace with arguments, every frame kept for it).
//
// The compiler calls these before every subscript's address is used:
// _xt_check_bounds for a pointer (its heap block's header holds the count),
// _xt_check_bounds_n for a fixed-size array (a local or a global, whose count
// the compiler knows). Nothing here allocates or takes a lock, so a check is
// safe anywhere a subscript is, a par block's threads included.

#if ARCH_m68k || ARCH_wasm32
// TOS has no write(), and a wasm32 host imports none: the report goes out a
// byte at a time through _putc, where Stdio.error sends a diagnostic on
// those targets (#596, #621).
void _putc(u8 c);
#elif ARCH_6502
// The 6502 has one screen, which Stdio writes (#621).
#import "Stdio.xc"
#else
i32 write(i32 fd, u8* buf, i32 len);   // as Stdio declares it
#endif
#if ARCH_6502
// A 6502 program ends through DOSVEC (System.exit), not a host exit (#621).
#import "System.xc"
#else
void _xt_exit(i32 code);
#endif

// A failed check ends the program with status 134, as an abort does.
void _xt_check_abort(void)
{
#if ARCH_6502
    System.exit((i16)134);
#else
    _xt_exit((i32)134);
#endif
}

// The heap block header (rt.c, rt-freestanding.c): the magic at payload-8,
// next to the refcount; an array's element count at payload-32. A block of
// 64 KB and more is page-aligned and carries the second magic, with the same
// layout.
#define XT_CHECK_MAGIC $58544F42
#define XT_CHECK_MAGIC_ALIGNED $58544F43
#define XT_CHECK_MAGIC_OBJW $58544F4F

void _xt_check_put(u8* s)
{
#if ARCH_m68k || ARCH_wasm32
    for (u32 i = (u32)0; s[i] != (u8)0; i++)
        _putc(s[i]);
#elif ARCH_6502
    for (u32 i = (u32)0; s[i] != (u8)0; i++)
        Stdio.putChar(s[i]);
#else
    u64 n = (u64)0;
    while (s[n] != (u8)0)
        n = n + (u64)1;
    write((i32)2, s, (i32)n);
#endif
}

void _xt_check_putNum(u64 v)
{
    u8 buf[24];
    u32 at = (u32)23;
    buf[at] = (u8)0;
    if (v == (u64)0)
        {
        at = at - (u32)1;
        buf[at] = (u8)'0';
        }
    while (v != (u64)0)
        {
        at = at - (u32)1;
        buf[at] = (u8)((u64)'0' + v % (u64)10);
        v = v / (u64)10;
        }
    _xt_check_put(&buf[at]);
}

// size: 0, or the access's size in bytes, when count is the block's bytes
// rather than its elements (#1058): the report gives the elements of that size
// the block holds (the divide is here, in the trap, so the inlined check has
// none).
void _xt_check_trap(u8* site, u64 index, u64 count, bool known, u64 size)
{
    if (size != (u64)0)
        count = count / size;
    _xt_check_put("\n=== xcc: out-of-bounds access ===\n  at ");
    _xt_check_put(site != (u8*)0 ? site : "?");
    _xt_check_put("\n  index ");
    _xt_check_putNum(index);
    if (known)
        {
        _xt_check_put(", but the array holds ");
        _xt_check_putNum(count);
        _xt_check_put(count == (u64)1 ? " element\n" : " elements\n");
        }
    else
        _xt_check_put(" through a null pointer\n");
    _xt_check_put("  aborting\n");
    _xt_check_abort();
}

void _xt_check_cast_trap(u8* site)
{
    _xt_check_put("\n=== xcc: a pointer cast to a class is not an object ===\n  at ");
    _xt_check_put(site != (u8*)0 ? site : "?");
    _xt_check_put("\n  aborting\n");
    _xt_check_abort();
}

#if ARCH_arm64 || ARCH_x86_64 || ARCH_armv7
// The start of the class array an element pointer points into, or null
// (rt.c, rt-freestanding.c; #636 3b). Only the runtimes with the arena.
pointer _xtc_classarray_block(pointer p);
#define XT_CHECK_CLASSARRAY 1
#endif

// A raw pointer cast to a class: it must be null or a heap object, whose
// header carries the object magic; the class itself is then checked as a
// downcast from Object is.
void _xt_check_object(pointer ptr, u8* site)
{
    // One return and no merged values: the inliner takes a check whose only
    // call is the trap, so a check costs a compare where it is used.
    if (ptr != (pointer)0)
        {
        // A class instance (magic XTON, or XTOO once a weak reference has
        // pointed at it: they differ in bit 0) or an array block.
        u32 m = *(u32*)(pointer)((u8*)ptr - 8);
        if ((m | (u32)1) != (u32)XT_CHECK_MAGIC_OBJW)
            {
            if (m != (u32)XT_CHECK_MAGIC)
                {
#if XT_CHECK_CLASSARRAY
                // An element of a heap array of instances has no header of
                // its own; its array is found through the arena.
                if (_xtc_classarray_block(ptr) == (pointer)0)
#endif
                    _xt_check_cast_trap(site);
                }
            }
        }
}

void _xt_check_bounds_n(pointer ptr, u64 index, u64 count, u8* site)
{
    if (index >= count)
        _xt_check_trap(site, index, count, true, (u64)0);
}

#if XT_CHECK_FULL
// The runtime's table of array blocks (rt.c, rt-freestanding.c).
void _xtc_block_note(pointer p);
pointer _xtc_block_find(pointer p);

// A pointer with no header in front of it, in the debug build: if it points
// into a block a check has seen, check it there, as an index from the block's
// start in the block's own elements. A pointer it cannot place (on the stack,
// in a global, in memory C made, or into a block no check has seen) is not
// checked.
void _xt_check_interior(pointer ptr, u64 index, u8* site, u64 size)
{
#if XT_CHECK_CLASSARRAY
    // An element pointer into a heap array of instances (#636 3b): its array
    // comes from the arena, and the tag (arm64) goes.
    u8* s = (u8*)_xtc_classarray_block(ptr);
    if (s != (u8*)0)
        ptr = (pointer)((u64)ptr & (u64)$7FFF_FFFF_FFFF_FFFF);
    else
        s = (u8*)_xtc_block_find(ptr);
#else
    u8* s = (u8*)_xtc_block_find(ptr);
#endif
    if (s == (u8*)0)
        return;
    u8* h = s - 40;
    u32 magic = *(u32*)(pointer)(h + 32);
    u64 stride = *(u64*)(pointer)h;
    if ((magic | (u32)1) != (u32)XT_CHECK_MAGIC_ALIGNED || stride == (u64)0)
        return;
    u64 off = (u64)((u8*)ptr - s);
    u64 bytes = *(u64*)(pointer)(h + 8) * stride;
    // In bytes, from the block's start, for an access of a known size (#1058).
    if (size != (u64)0)
        {
        if (off >= bytes || index >= (bytes - off) / size)
            _xt_check_trap(site, index, off < bytes ? bytes - off : (u64)0, true, size);
        return;
        }
    if (off % stride != (u64)0)
        return;
    u64 at = off / stride + index;
    if (at >= *(u64*)(pointer)(h + 8))
        _xt_check_trap(site, at, *(u64*)(pointer)(h + 8), true, (u64)0);
}
#endif

// The bound a loop's checks on ptr compare against, computed once before the
// loop when nothing in it can change ptr's block header (the optimiser's
// bounds-hoist): the loop calls _xt_check_bounds only for an index at or past
// it. 0 for a null pointer, so every index goes to the check, which reports
// the null; a block's count; for any other pointer the most there is under
// -fbounds-check=light, which checks nothing there, and 0 in the debug build,
// whose check looks the pointer up.
// size: the access's element size (0: count elements); the bound is in those
// elements, so a u8 view of a u64 block reaches every byte (#1058).
u64 _xt_check_limit(pointer ptr, u64 size)
{
    u64 lim = (u64)0;
    if (ptr != (pointer)0)
        {
        u8* h = (u8*)ptr - 40;
        u32 magic = *(u32*)(pointer)(h + 32);
        if ((magic | (u32)1) == (u32)XT_CHECK_MAGIC_ALIGNED)
            {
#if XT_CHECK_FULL
            // Noted only when it holds a reference and a stride: a word that
            // reads as the magic above a stack array is no block, and noting
            // its stale "stride" claimed a huge span of the table (#1079).
            if (*(u32*)(pointer)(h + 36) != (u32)0 && *(u64*)(pointer)h != (u64)0)
                _xtc_block_note(ptr);
#endif
            lim = *(u64*)(pointer)(h + 8);
            u64 stride = *(u64*)(pointer)h;
            if (size != (u64)0 && size != stride)
                lim = lim * stride / size;
            }
#if XT_CHECK_FULL
#else
        else
            lim = (u64)0 - (u64)1;
#endif
        }
    return lim;
}

// size: the bytes the access reads or writes (its pointer's element size; 0
// when it is not a whole element). An access must end inside the block,
// counted in bytes: a u8 view of a u64 block reaches every byte, a u64 view of
// a u8 block only its whole elements (#1058). The fast path is still the one
// element compare; only an index past the count, or an element wider than
// the block's, is counted again in the access's elements.
void _xt_check_bounds(pointer ptr, u64 index, u8* site, u64 size)
{
    if (ptr == (pointer)0)
        _xt_check_trap(site, index, (u64)0, false, (u64)0);
    else
        {
        // Not a block's start (a pointer into a stack or global array, into
        // memory C made, or into the middle of a block): -fbounds-check=light
        // checks nothing, the debug build looks it up.
        u8* h = (u8*)ptr - 40;
        u32 magic = *(u32*)(pointer)(h + 32);
        // The two magics differ only in bit 0: one compare, and no merge.
        if ((magic | (u32)1) == (u32)XT_CHECK_MAGIC_ALIGNED)
            {
#if XT_CHECK_FULL
            // Noted only when it holds a reference and a stride: a word that
            // reads as the magic above a stack array is no block, and noting
            // its stale "stride" claimed a huge span of the table (#1079).
            if (*(u32*)(pointer)(h + 36) != (u32)0 && *(u64*)(pointer)h != (u64)0)
                _xtc_block_note(ptr);
#endif
            // Past the count, it is a block only if the header holds a stride
            // and a reference count as well: a stack array can sit just above
            // a word that reads as the magic (a register a deeper call saved),
            // with a zero after it where a live block's count of references is.
            // No merged values and few instructions, so the inliner still
            // takes the check: the count and the stride loaded once, the two
            // tests or'ed, and no divide (a divide brings its own zero check,
            // a call the inliner will not take).
            u64 count = *(u64*)(pointer)(h + 8);
            u64 stride = *(u64*)(pointer)h;
            if ((index >= count) | (size > stride))
                {
                if (*(u32*)(pointer)(h + 36) != (u32)0 && stride != (u64)0)
                    {
                    // In bytes: past the block's bytes, or ending past them
                    // (a size of 0 counts the block's own elements).
                    u64 sz = size != (u64)0 ? size : stride;
                    u64 bytes = count * stride;
                    if ((index >= bytes) | ((index + (u64)1) * sz > bytes))
                        _xt_check_trap(site, index, bytes, true, sz);
                    }
                }
            }
#if XT_CHECK_FULL
        else
            _xt_check_interior(ptr, index, site, size);
#endif
        }
}

#if XT_CHECK_FULL
// _xt_check_interior for an address formed and not used (#1999): up to and
// including the block's end.
void _xt_check_interior_end(pointer ptr, u64 index, u8* site, u64 size)
{
#if XT_CHECK_CLASSARRAY
    u8* s = (u8*)_xtc_classarray_block(ptr);
    if (s != (u8*)0)
        ptr = (pointer)((u64)ptr & (u64)$7FFF_FFFF_FFFF_FFFF);
    else
        s = (u8*)_xtc_block_find(ptr);
#else
    u8* s = (u8*)_xtc_block_find(ptr);
#endif
    if (s == (u8*)0)
        return;
    u8* h = s - 40;
    u32 magic = *(u32*)(pointer)(h + 32);
    u64 stride = *(u64*)(pointer)h;
    if ((magic | (u32)1) != (u32)XT_CHECK_MAGIC_ALIGNED || stride == (u64)0)
        return;
    u64 off = (u64)((u8*)ptr - s);
    u64 bytes = *(u64*)(pointer)(h + 8) * stride;
    if (size != (u64)0)
        {
        if (off > bytes || index > (bytes - off) / size)
            _xt_check_trap(site, index, off < bytes ? bytes - off : (u64)0, true, size);
        return;
        }
    if (off % stride != (u64)0)
        return;
    u64 at = off / stride + index;
    if (at > *(u64*)(pointer)(h + 8))
        _xt_check_trap(site, at, *(u64*)(pointer)(h + 8), true, (u64)0);
}
#endif

// An address formed and not used: `p + n` and `&p[n]` (#1999). It may be the
// block's end, one past its last element, which C allows (the usual end
// pointer, an empty range's start), and a null pointer plus nothing; anything
// further out stops the program as an access would. A read or a write
// through the address is checked as an access, by _xt_check_bounds.
void _xt_check_bounds_end(pointer ptr, u64 index, u8* site, u64 size)
{
    if (ptr == (pointer)0)
        {
        if (index != (u64)0)
            _xt_check_trap(site, index, (u64)0, false, (u64)0);
        }
    else
        {
        u8* h = (u8*)ptr - 40;
        u32 magic = *(u32*)(pointer)(h + 32);
        if ((magic | (u32)1) == (u32)XT_CHECK_MAGIC_ALIGNED)
            {
#if XT_CHECK_FULL
            if (*(u32*)(pointer)(h + 36) != (u32)0 && *(u64*)(pointer)h != (u64)0)
                _xtc_block_note(ptr);
#endif
            u64 count = *(u64*)(pointer)(h + 8);
            u64 stride = *(u64*)(pointer)h;
            if ((index > count) | (size > stride))
                {
                if (*(u32*)(pointer)(h + 36) != (u32)0 && stride != (u64)0)
                    {
                    u64 sz = size != (u64)0 ? size : stride;
                    u64 bytes = count * stride;
                    if ((index > bytes) | (index * sz > bytes))
                        _xt_check_trap(site, index, bytes, true, sz);
                    }
                }
            }
#if XT_CHECK_FULL
        else
            _xt_check_interior_end(ptr, index, site, size);
#endif
        }
}
