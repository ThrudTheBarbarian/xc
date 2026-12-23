//xtc-na: xt6502, m68k, arm9, wasm32, win64, arm64, ios, android, arm64-linux — the squat uses Linux's mmap flags, and the arena's range is x86-64 Linux's
// class_array_arena_taken.xc — the class-array arena when something already
// has the start of its range (an injected library, a sanitizer, a
// binary-instrumentation tool): the runtime must take the longest free
// stretch of [0x10000000, 0x70000000) instead of going without an arena,
// where `&cells[i]` would be refused. The first 64 MB of the range is mapped
// here before the first class array (the arena is reserved at that first
// array), then elements are made and reached through their addresses.
#import "Stdio.xc"

pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);

class Cell : Object
    {
    u32 v;
    u32 pad[3];
    }

void bump(Cell* c) { c.v = c.v + (u32)1; }

i32 main(void)
    {
    // PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE
    pointer squat = mmap((pointer)$10000000, (u64)$4000000, 0, $100022, -1, (i64)0);
    Stdio.printf("squatted: %s\n", squat == (pointer)$10000000 ? "yes" : "no");
    Cell* cells = new Cell[1000];
    for (u32 i = (u32)0; i < (u32)1000; i = i + (u32)1)
        {
        cells[i].v = i;
        bump(&cells[i]);
        }
    u64 s = (u64)0;
    for (u32 i = (u32)0; i < (u32)1000; i = i + (u32)1)
        s = s + (u64)cells[i].v;
    Stdio.printf("sum %lu\n", s);
    return s == (u64)500500 ? 0 : 1;
    }
