// test_leak.xc — does Xtg leak? Measure, do not assume.
//
// On the host (arm64 macOS) the measure is the default malloc zone's bytes currently in use,
// from malloc_zone_statistics.  The old measure probed where the next 16-byte malloc landed
// after a free: that reports which freed block the allocator hands back next, not bytes leaked,
// and on the host it read differently from run to run (0 most runs, then 32 KB or -48 KB when a
// magazine emptied or another freed 16-byte block sat on top).  Elsewhere the address probe is
// kept as a fallback.
//
// Each case warms up first (first-use buffers, caches), then runs CYCLES x WINDOWS of work in
// WINDOWS blocks, taking the heap's bytes in use before and after each block.  Growth that is a
// leak persists: every window grows.  A one-time allocation in a single window is not a leak
// (reported, not failed); a clean case is 0 bytes in every window.  Before the reported cases a
// silent pass over one case runs: the first block measured in a process takes a one-time
// allocation of its own (6 blocks, 336 bytes on the host), and the silent pass settles it.
#import <Stdio.xc>
#import <GEM>
#import "UXGem.xc"
#import "UXView.xc"
#import "UXViewTree.xc"
#import "UXTableView.xc"
#import "UXGemDriver.xc"

#define CYCLES 50
#define WINDOWS 3
#define WARM 5
#define ROWS 20
// Host macOS arm64: the default malloc zone's statistics.
#define UX_LEAK_ZONE_STATS (ARCH_arm64 && !OS_windows && !OS_linux && !OS_android && !OS_ios && !ARCH_wasm32)

// malloc/free come from UXLibc.xc (via UXViewTree). Declaring them again here is redundant —
// and an identical redeclaration of a VOID function crashes xtc outright (XTC-BUGS #17).
u8* gCells[ROWS];

class Row : UXView
    {
    UXKind kind(void)
        {
        return UXKindBox;
        }
    }

    class TableRows : Object<UXTableDataSource>
    {
    void init(void)
        {
        }
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)ROWS;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return gCells[row];
        }
    }

    // One unit of ordinary toolkit work: build a tree, hang views on it, drop it.
    // Everything here is ARC'd and should be reclaimed in full when it goes out of scope.
    void cycle(void)
    {
    UXViewTree* tree = new UXViewTree();
    UXView* root = new UXView();
    root.attachTo(tree, UXGeom.make((i32)0, (i32)0, (i32)150, (i32)100));

    for (u16 i = (u16)0; i < (u16)10; i++)
        {
        Row* r = new Row();
        root.addSubview(r, UXGeom.make((i32)0, (i32)((i32)i * (i32)10), (i32)100, (i32)10));
        }
    }

// The same, through the table — which allocates an Array per column, per row, and per cell.
void tableCycle(void)
    {
    UXViewTree* tree = new UXViewTree();
    UXTableView* t = new UXTableView();
    TableRows* d = new TableRows();
    t.attachTo(tree, UXGeom.make((i32)0, (i32)0, (i32)150, (i32)100));
    t.setRowHeight((i32)10);
    t.addColumn("A", (i32)80);
    t.addColumn("B", (i32)60);
    t.setDataSource(d);
    t.reloadData();
    }

#if UX_LEAK_ZONE_STATS
extern pointer malloc_default_zone(void);
extern void malloc_zone_statistics(pointer zone, pointer stats);

// Bytes currently allocated from the default zone.  malloc_statistics_t (sys/malloc/malloc.h):
// unsigned blocks_in_use; size_t size_in_use; size_t max_size_in_use; size_t size_allocated —
// on 64-bit: u32, 4 bytes of padding, then three u64s.
u64 heapInUse(void)
    {
    u64 stats[4];
    stats[0] = (u64)0;
    stats[1] = (u64)0;
    stats[2] = (u64)0;
    stats[3] = (u64)0;
    malloc_zone_statistics(malloc_default_zone(), (pointer)&stats[0]);
    return stats[1];
    }
#else
u64 heapInUse(void)
    {
    pointer p = malloc((u32)16);
    free(p);
    return (u64)p; // where the allocator's next small block lives
    }
#endif

i32 gLeaks;

// Warm up, then measure WINDOWS blocks of CYCLES.  A leak grows in every block; growth in some
// blocks only is a one-time step (a cache, a first buffer) and is reported but not failed.
void measure(u8* what, bool table, bool quiet)
    {
    for (i32 i = (i32)0; i < (i32)WARM; i++)
        {
        if (table)
            {
            tableCycle();
            }
        else
            {
            cycle();
            }
        }
    u64 start = heapInUse();
    u64 grew[WINDOWS];
    bool any = false;
    bool all = true;
    for (i32 w = (i32)0; w < (i32)WINDOWS; w++)
        {
        u64 before = heapInUse();
        for (i32 i = (i32)0; i < (i32)CYCLES; i++)
            {
            if (table)
                {
                tableCycle();
                }
            else
                {
                cycle();
                }
            }
        grew[w] = heapInUse() - before;
        if (grew[w] != (u64)0)
            {
            any = true;
            }
        if ((i64)grew[w] <= (i64)0)
            {
            all = false;
            }
        }
    u64 total = heapInUse() - start;
    if (quiet)
        {
        return;
        }
    Stdio.printf("%s\n", what);
    Stdio.printf("    heap grew %ld bytes over %ld cycles, in %ld windows of %ld\n",
                 (i64)total, (i64)(CYCLES * WINDOWS), (i64)WINDOWS, (i64)CYCLES);
    for (i32 w = (i32)0; w < (i32)WINDOWS; w++)
        {
        Stdio.printf("      window %ld: %ld bytes (%ld bytes/cycle)\n",
                     (i64)w, (i64)grew[w], (i64)grew[w] / (i64)CYCLES);
        }
    if (!any)
        {
        Stdio.printf("    0 bytes/cycle  -- CLEAN\n");
        }
    else if (all)
        {
        Stdio.printf("    %ld bytes/cycle  -- LEAK\n", (i64)total / (i64)(CYCLES * WINDOWS));
        gLeaks = gLeaks + (i32)1;
        }
    else
        {
        Stdio.printf("    growth in some windows only: a one-time step, not a leak\n");
        }
    }

void main(void)
    {
    gDriver = new UXGemDriver(); // select the backend (no gemd needed for tree ops)
    for (i32 i = (i32)0; i < (i32)ROWS; i++)
        {
        gCells[i] = "cell";
        }

    gLeaks = (i32)0;
    measure((u8*)"warm-up", false, true); // absorbs the process's first-measured-block allocation
    measure((u8*)"view tree + 10 views", false, false);
    measure((u8*)"table, 20 rows x 2 cols", true, false);

    if (gLeaks == (i32)0)
        {
        Stdio.printf("\nPASS: Xtg reclaims everything it allocates.\n");
        }
    else
        {
        Stdio.printf("\nFAIL: %ld case(s) grow in every window -- a leak.\n", (i64)gLeaks);
        }
    }
