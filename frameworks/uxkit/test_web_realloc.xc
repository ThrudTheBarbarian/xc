// test_web_realloc.xc — UXLibc's realloc on wasm32, where it is UXKit's own over the generated
// allocator: it keeps a block's bytes, copies no more than the block holds, and reads the block's
// size where the allocator keeps it.  Run by run_web_realloc.sh under node.
#import <Stdio.xc>
#import "UXLibc.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

bool filled(u8* p, u32 n, u32 seed)
    {
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        if (p[i] != (u8)((i * (u32)7 + seed) & (u32)255))
            {
            return false;
            }
        }
    return true;
    }
void fill(u8* p, u32 n, u32 seed)
    {
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        p[i] = (u8)((i * (u32)7 + seed) & (u32)255);
        }
    }

void main(void)
    {
    u32 sizes[5];
    sizes[0] = (u32)1;
    sizes[1] = (u32)24;
    sizes[2] = (u32)1000;
    sizes[3] = (u32)70000;
    sizes[4] = (u32)300000;
    bool usableOK = true;
    bool keeps = true;
    bool shrinks = true;
    for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
        {
        u32 n = sizes[k];
        u8* p = (u8*)malloc(n);
        u32 u = ux_usable((pointer)p);
        // what the allocator gives: at least n, rounded up to 8 with 16 at the least
        if (u < n || u > n + (u32)24)
            {
            usableOK = false;
            }
        fill(p, n, k);
        u8* q = (u8*)realloc((pointer)p, n * (u32)2 + (u32)5);
        if (!filled(q, n, k))
            {
            keeps = false;
            }
        u8* r = (u8*)realloc((pointer)q, n / (u32)2 + (u32)1);
        if (!filled(r, n / (u32)2 + (u32)1, k))
            {
            shrinks = false;
            }
        free((pointer)r);
        }
    ck(usableOK, "a block's size is read where the allocator keeps it");
    ck(keeps, "growing keeps every byte (1 byte to 300 KB)");
    ck(shrinks, "shrinking keeps the bytes that fit");
    // many small blocks grown in turn: a copy past a block's end would break the heap's links
    u8* blocks[200];
    for (u32 i = (u32)0; i < (u32)200; i = i + (u32)1)
        {
        blocks[i] = (u8*)malloc((u32)16);
        fill(blocks[i], (u32)16, i);
        }
    bool intact = true;
    for (u32 i = (u32)0; i < (u32)200; i = i + (u32)2)
        {
        blocks[i] = (u8*)realloc((pointer)blocks[i], (u32)40);
        }
    for (u32 i = (u32)0; i < (u32)200; i = i + (u32)1)
        {
        if (!filled(blocks[i], (u32)16, i))
            {
            intact = false;
            }
        free((pointer)blocks[i]);
        }
    ck(intact, "growing small blocks leaves their neighbours alone");
    Stdio.printf(gFails == (i32)0 ? "PASS: realloc (wasm32)\n" : "FAIL: %d check(s)\n", gFails);
    }
