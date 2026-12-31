// rt-freestanding.c — SOURCE for the object runtime of the self-hosted x86-64
// targets, BOTH Linux and Windows. It is compiled to assembly ONCE per target,
// by hand, and the .s files are checked in; a user compile never runs clang.
// Same arrangement as support/arm64/runtime/rt-macos.s, generated from rt.c.
//
// Regenerate after any edit with `python3 tools/regen-runtimes.py` (linux,
// glibc and win64; `--check` says whether the checked-in files still match).
// The recipes it runs:
//   clang -S -O1 -masm=intel -target x86_64-unknown-linux-gnu \
//         -fno-stack-protector -fomit-frame-pointer \
//         -fno-asynchronous-unwind-tables -fno-jump-tables \
//         -DXT_SINIT_C_INCLUDED=1 -DXT_NO_WEAK_SEAM=1 \
//         -o support/x86_64/runtime/rtgen-linux.s \
//         src/xtc/support-src/rt-freestanding.c
//   (then re-apply the hand-applied pieces the header of that file lists)
//   clang -S -O1 -masm=intel -target x86_64-windows-gnu -DXT_WIN64 \
//         -DXT_NO_WEAK_SEAM=1 \
//         -fno-stack-protector -fomit-frame-pointer \
//         -fno-asynchronous-unwind-tables -fno-jump-tables \
//         -o support/win64/runtime/rtgen-win64.s \
//         src/xtc/support-src/rt-freestanding.c
//   clang -S -O1 -masm=intel -target x86_64-unknown-linux-gnu -DXT_GLIBC=1 \
//         -DXT_NO_WEAK_SEAM=1 -fPIC -Wno-incompatible-library-redeclaration \
//         -fno-stack-protector -fomit-frame-pointer \
//         -fno-asynchronous-unwind-tables -fno-jump-tables \
//         -o support/x86_64/runtime/rtgen-glibc.s \
//         src/xtc/support-src/rt-freestanding.c
//   (the glibc build for -dynamic: no hand-applied pieces — xt-sinit.c is
//   compiled in, not appended — so a regeneration is the whole procedure;
//   prepend the header the file carries)
//
// One source, three builds: the object runtime, allocator, PRNG and clock are
// identical logic, and clang emits System V or Microsoft x64 register usage from
// the target triple. Only the OS primitives and the thread layer differ, and
// they are the only things #ifdef'd — everything else is shared.
//
// FREESTANDING: no #include at all, because there is no target libc on the build
// host to include from and none in the output. Linux reaches the kernel through
// the raw syscall stubs in sys-linux.s; Windows has no stable syscall ABI, so it
// goes through kernel32.dll, which the PE import table resolves.
//
// The layout constants are the SAME ONES rt.c defines, repeated here because
// the two runtimes are separate translation units with no shared header. If
// you change one, change the other — bug 027's "duplicated contract lists
// drift" is exactly this, and the refcount width is now in both.
#define XT_RC_BYTES 4
#define XT_STRIDE_OFF 0
#define XT_COUNT_OFF 8
#define XT_DEALLOC_OFF 16
#define XT_WEAKH_OFF 24
#define XT_MAGIC_OFF 32
#define XT_RC_OFF 36
#define XT_HDR (XT_RC_OFF + XT_RC_BYTES) /* 40 */
#define XT_RC_T uint32_t
#define XT_RC_DYING 0x80000000U

// Object header, matching every other backend: 40 bytes, magic 0x58544F42 at
// base, stride at +4, count at +12, destructor at +20, weak-list head at +28,
// u32 refcount at +36 (i.e. at obj-4) — see the layout note in rt.c.

typedef unsigned char uint8_t;
typedef unsigned short uint16_t;
typedef unsigned int uint32_t;
typedef unsigned long long uint64_t; // long is 32-bit under Windows LLP64
typedef long long int64_t;
typedef int int32_t; // the threading primitives' i32 contract
#define XT_RT_OWN_TYPES 1 // xt-sinit.c: the fixed-width types are defined here

// ─────────────────── the OS primitives, and only these ───────────────────
#ifdef XT_WIN64
// kernel32.dll. On x86-64 Windows there is a single calling convention, so no
// __stdcall decoration is needed and the names are undecorated.
extern void* GetStdHandle(uint32_t nStdHandle);
extern int WriteFile(void* h, const void* buf, uint32_t n, uint32_t* wrote, void* ovl);
extern void* VirtualAlloc(void* addr, uint64_t size, uint32_t type, uint32_t protect);
extern void GetSystemTimeAsFileTime(uint64_t* ft);
extern void Sleep(uint32_t ms);
extern uint32_t GetCurrentProcessId(void);

// POSIX getpid, which Windows spells GetCurrentProcessId. mingw's libc used to
// bridge the two, so this only became visible when the in-house path stopped
// falling back to mingw — there is no libc there to borrow from. Same reasoning
// as write() below: supply the name the xtc libraries and programs already call.
int getpid(void)
    {
    return (int)GetCurrentProcessId();
    }

// The xtc libraries call write(1, …) directly, so supply it rather than
// rewriting every call site.
long write(int fd, const void* buf, uint64_t count)
    {
    uint32_t wrote = 0;
    // STD_OUTPUT_HANDLE = -11, STD_ERROR_HANDLE = -12.
    WriteFile(GetStdHandle(fd == 2 ? (uint32_t)-12 : (uint32_t)-11),
              buf, (uint32_t)count, &wrote, 0);
    return (long)wrote;
    }
// MEM_COMMIT|MEM_RESERVE = 0x3000, PAGE_READWRITE = 4.
static void* xt_os_alloc(uint64_t bytes)
    {
    return VirtualAlloc(0, bytes, 0x3000, 4);
    }
// FILETIME counts 100ns ticks; the epoch differs from Unix's but every use here
// is a DIFFERENCE, so the offset cancels.
static double xt_now_secs(void)
    {
    uint64_t ft = 0;
    GetSystemTimeAsFileTime(&ft);
    return (double)ft * 1e-7;
    }
static void xt_os_sleep_ns(uint64_t ns)
    {
    Sleep((uint32_t)(ns / 1000000ULL));
    }
#elif defined(XT_GLIBC)
// ── glibc, dynamically linked (-dynamic) ──
// The OS primitives come from libc.so.6 like everything else. glibc owns %fs
// and the TLS block (ld.so set them up before _start), so nothing here may
// touch them — which is why this is a third configuration rather than the musl
// one with a different libc behind it. Still no #include: the typedefs above
// would clash with glibc's own, and libc's ABI is all this needs.
extern void* mmap(void* addr, uint64_t len, int prot, int flags, int fd, long off);
extern int munmap(void* addr, uint64_t len);
extern int clock_gettime(int clockid, void* ts);
extern int nanosleep(const void* req, void* rem);
extern long write(int fd, const void* buf, uint64_t count);
extern long read(int fd, void* buf, uint64_t count);
extern int open(const char* path, int flags, ...);
extern int close(int fd);
extern long lseek(int fd, long off, int whence);
extern int mkdir(const char* path, uint32_t mode);
extern int chmod(const char* path, uint32_t mode);
extern void exit(int code);
extern char* getenv(const char* name);
extern int* __errno_location(void);

static void* xt_os_alloc(uint64_t bytes)
    {
    // PROT_READ|PROT_WRITE = 3, MAP_PRIVATE|MAP_ANONYMOUS = 0x22
    void* p = mmap(0, bytes, 3, 0x22, -1, 0);
    return p == (void*)-1 ? 0 : p;
    }
static double xt_now_secs(void)
    {
    long ts[2];
    clock_gettime(1 /* CLOCK_MONOTONIC */, ts);
    return (double)ts[0] + (double)ts[1] * 1e-9;
    }
static void xt_os_sleep_ns(uint64_t ns)
    {
    long req[2];
    req[0] = (long)(ns / 1000000000ULL);
    req[1] = (long)(ns % 1000000000ULL);
    nanosleep(req, 0);
    }

// The raw-syscall contract rtfiles-linux.s is written against (sys-linux.s):
// a result, or -errno. Over libc, so the file runtime is shared unchanged.
static long xt_sys_ret(long r)
    {
    return r < 0 ? -(long)*__errno_location() : r;
    }
long _sys_read(long fd, void* buf, uint64_t n)    { return xt_sys_ret(read((int)fd, buf, n)); }
long _sys_open(const char* path, long flags, long mode)
    {
    return xt_sys_ret(open(path, (int)flags, (uint32_t)mode));
    }
long _sys_close(long fd)                          { return xt_sys_ret(close((int)fd)); }
long _sys_lseek(long fd, long off, long whence)   { return xt_sys_ret(lseek((int)fd, off, (int)whence)); }
long _sys_mkdir(const char* path, long mode)      { return xt_sys_ret(mkdir(path, (uint32_t)mode)); }
long _sys_chmod(const char* path, long mode)      { return xt_sys_ret(chmod(path, (uint32_t)mode)); }
// exit, not _exit: a C library in the same process (GTK, libGL) may have
// buffered stdio or atexit work that a raw exit_group would drop.
// It waits for a GPU opening on another thread first (#1283).
void _xtc_exit_wait(void);
void _sys_exit(long code)                         { _xtc_exit_wait(); exit((int)code); }

// PlatformCore's environment read (sys-linux.s defines it on musl).
static const char xt_empty[1] = {0};
const char* _xt_getenv(const char* name)
    {
    const char* v = name ? getenv(name) : 0;
    return v ? v : xt_empty;
    }
#else
// ── from sys-linux.s ──
extern long _sys_mmap(void* addr, uint64_t len, long prot, long flags, long fd, long off);
extern long _sys_clock_gettime(long clockid, void* ts);
extern long _sys_nanosleep(const void* req, void* rem);
extern long write(int fd, const void* buf, uint64_t count);

static void* xt_os_alloc(uint64_t bytes)
    {
    // PROT_READ|PROT_WRITE = 3, MAP_PRIVATE|MAP_ANONYMOUS = 0x22
    long p = _sys_mmap(0, bytes, 3, 0x22, -1, 0);
    if (p < 0 && p > -4096)
        return 0; // syscalls return -errno
    return (void*)p;
    }
// struct timespec is { long tv_sec; long tv_nsec; } on x86-64 Linux.
static double xt_now_secs(void)
    {
    long ts[2];
    _sys_clock_gettime(1 /* CLOCK_MONOTONIC */, ts);
    return (double)ts[0] + (double)ts[1] * 1e-9;
    }
static void xt_os_sleep_ns(uint64_t ns)
    {
    long req[2];
    req[0] = (long)(ns / 1000000000ULL);
    req[1] = (long)(ns % 1000000000ULL);
    _sys_nanosleep(req, 0);
    }
#endif
// ───────────────────── everything below is shared ─────────────────────

// ─────────────────────── the runtime's own locking ───────────────────────
// Defined with the threading primitives at the end of this file. Both are a
// single predictable load-and-branch until the program's first thread exists,
// so a single-threaded program pays almost nothing for them.
//
//   _xt_rt_lock    — the weak-reference intrusive list
//   _xt_alloc_lock — the allocator's arenas and free lists
//
// TWO locks, not one: an allocation while holding the weak lock would deadlock
// on a non-recursive spin lock, and separating them also keeps the common case
// (allocate on one thread, drop a weak reference on another) uncontended.
void _xt_rt_lock(void);
void _xt_rt_unlock(void);
void _xt_alloc_lock(void);
void _xt_alloc_unlock(void);

// ───────────────────────────── allocator ─────────────────────────────
// Neither target keeps an allocator of its own: Linux delegates to the libc
// pool's malloc (with a cache in front), win64 to kernel32's process heap.
// Both for the same reason — one heap per process, whatever image allocates.

#ifndef XT_WIN64
// On Linux/x86-64 the libc pool (musl) is ALWAYS in the link, so the xtc
// heap delegates to calloc/free: ONE heap for xtc `new`, library malloc and
// any whole-image override (mimalloc as a plain object — blewit's startup
// probe refuses a split heap, and it is right to: a split is cross-allocator
// free() waiting to happen). This restores the pre-in-house contract, where
// the clang-path stub mapped _xtc_* onto calloc. win64 uses the process heap
// instead (below).
extern void* calloc(uint64_t, uint64_t);
extern void free(void*);
extern void* malloc(uint64_t);
/* A LIFO cache of freed blocks in front of the libc heap, in 16-byte size
   classes. musl's mallocng costs about 90ns for an allocate/free pair, which
   arc_alloc pays two million times: 225ms of its 225ms total. A cache hit is a
   pop, a class stamp and the zeroing, and the benchmark drops to 25ms.

   Every block still COMES FROM malloc, so this is not a second heap: a
   whole-image malloc override still owns the memory, an overflowing class hands
   the block straight back with free(), and nothing here can free a pointer the
   libc pool did not hand out. What the cache changes is only WHEN a block goes
   back, not which allocator owns it.

   The class prefix is 8 bytes, not 16: the object header is 40, so payload =
   malloc + 8 + 40 is 16-aligned where the old malloc + 40 was only 8-aligned.

   Retention is bounded: XT_CLS_DEPTH blocks per class, so at worst
   64 * 16 * (1+2+...+64) = 2.1 MB sits in the cache. */
#define XT_CLS_GRAIN 16
#define XT_CLS_MAX 1024 /* blocks above this are not cached */
#define XT_NCLS (XT_CLS_MAX / XT_CLS_GRAIN)
#define XT_CLS_DEPTH 64
static void* xt_cache[XT_NCLS];
static uint32_t xt_cache_n[XT_NCLS];

void* _xt_calloc(uint64_t n)
    {
    uint64_t need = n + 8;
    if (need > XT_CLS_MAX)
        {
        uint8_t* big = (uint8_t*)calloc(1, need);
        if (!big)
            return 0;
        *(uint64_t*)big = (uint64_t)XT_NCLS; /* "came straight from calloc" */
        return big + 8;
        }
    uint64_t sz = (need + (XT_CLS_GRAIN - 1)) & ~(uint64_t)(XT_CLS_GRAIN - 1);
    uint64_t c = sz / XT_CLS_GRAIN - 1;
    /* The free-list link and the class stamp share the prefix: the link only
       exists while the block is ON the list, and the class is re-stamped below
       on every hand-out. */
    _xt_alloc_lock();
    void* p = xt_cache[c];
    if (p)
        {
        xt_cache[c] = *(void**)p;
        xt_cache_n[c]--;
        }
    _xt_alloc_unlock();
    if (!p)
        {
        p = malloc(sz); /* outside the lock: malloc has its own */
        if (!p)
            return 0;
        }
    *(uint64_t*)p = c;
    uint8_t* u = (uint8_t*)p + 8;
    for (uint64_t i = 0; i < n; i++)
        u[i] = 0; /* calloc semantics: ARC relies on ivars starting zeroed */
    return u;
    }

void _xt_free(void* q)
    {
    if (!q)
        return;
    uint8_t* p = (uint8_t*)q - 8;
    uint64_t c = *(uint64_t*)p;
    if (c >= XT_NCLS)
        {
        free(p); /* uncached size, or a stamp we do not recognise */
        return;
        }
    _xt_alloc_lock();
    if (xt_cache_n[c] >= XT_CLS_DEPTH)
        {
        _xt_alloc_unlock();
        free(p); /* class is full — give it back rather than hoard it */
        return;
        }
    *(void**)p = xt_cache[c];
    xt_cache[c] = p;
    xt_cache_n[c]++;
    _xt_alloc_unlock();
    }
#endif
#ifdef XT_WIN64
/* The PROCESS heap, kernel32's, and nothing of our own in front of it. A DLL
   built by `xcc -A win64 --emit-lib` carries this runtime too, so a per-image
   free list would give the program and each of its DLLs a heap of its own,
   and an object made in one image and released in another would go back to
   an allocator that never handed it out. GetProcessHeap() is the same heap
   in every image of the process, so any image may free what any other
   allocated. (rtgen-win64.s is hand-edited to match; see its header.) */
extern void* GetProcessHeap(void);
extern void* HeapAlloc(void* heap, uint32_t flags, uint64_t bytes);
extern int HeapFree(void* heap, uint32_t flags, void* p);
void* _xt_calloc(uint64_t n)
    {
    /* HEAP_ZERO_MEMORY: ARC relies on ivars starting zeroed. The 8-byte
       prefix keeps a payload 16-aligned after the 40-byte object header. */
    uint8_t* p = (uint8_t*)HeapAlloc(GetProcessHeap(), 8, n + 8);
    return p ? p + 8 : 0;
    }

void _xt_free(void* q)
    {
    if (q)
        HeapFree(GetProcessHeap(), 0, (uint8_t*)q - 8);
    }
#endif // XT_WIN64 (the process-heap allocator)

// ───────────────────────────── memset ─────────────────────────────
// The backend lowers XTIROpMemSet to a `call memset`, so one has to exist. A
// glibc program uses glibc's.
//
// `rep stosb` past a few words: every x86-64 since 2012 has the fast string
// fill (ERMSB), as quick as a vector loop on a large block. The byte loop it
// replaces was a tenth of a static compiler's time (the allocator zeroes every
// block through here). A short fill stays a loop, as `rep` costs a few dozen
// cycles to start; the destination is volatile so clang cannot recognise the
// loop as the memset idiom and emit a call to the function it is compiling.
#if !defined(XT_GLIBC)
void* memset(void* dst, int c, uint64_t n)
    {
    if (n < 32)
        {
        volatile uint8_t* p = (volatile uint8_t*)dst;
        for (uint64_t i = 0; i < n; i++)
            p[i] = (uint8_t)c;
        return dst;
        }
    // As its bytes (f3 aa): the in-house assemblers that read the .s know no
    // `rep` prefix, and this is the one instruction that needs it.
    void* d = dst;
    __asm__ volatile(".byte 0xf3, 0xaa  # rep stosb" : "+D"(d), "+c"(n) : "a"(c) : "memory");
    return dst;
    }
#endif

// ───────────── _xt_fmt_f — the ONE fixed form the library calls ─────────────
// Stdio.xc calls this as _xt_fmt_f(buf, 96, "%.*f", prec, v) from emitFloat and
// nowhere else, so `fmt` and `size` are accepted and ignored; a general printf
// would be dead weight in every binary.
//
// It was called `snprintf` until #1177, which was a silent-wrong-answer bug
// rather than a naming quibble: squatting on the libc name meant a program that
// called snprintf normally got THIS instead, and since the format is ignored,
// snprintf(buf, 64, "hello", …) returned 1 and wrote "0". On x86-64 it also
// shadowed the real musl snprintf that the link already had available. The
// private name frees the public one — see support/x86_64/lib/Stdio.xc.
//
// Digits come out by repeated multiply-and-truncate rather than by scaling the
// whole fraction by 10^prec, which would overflow 64 bits well before the 18
// digits emitFloat asks for. That means this TRUNCATES where a real libc
// rounds — which is the right behaviour here, not a shortcut: emitFloat
// deliberately requests prec+8 digits and then cuts the string back to prec,
// because the cross-arch oracle expects truncation (%.3f of 3.566666 is
// "3.566"), so the extra digits absorb the difference.
int _xt_fmt_f(char* buf, uint32_t size, const char* fmt, int prec, double v)
    {
    (void)size;
    (void)fmt;
    char* p = buf;
    if (prec < 0)
        prec = 0;
    if (prec > 24)
        prec = 24; // more digits than a double carries
    if (v < 0.0)
        {
        *p++ = '-';
        v = -v;
        }

    int64_t ip = (int64_t)v; // truncates; v >= 0 here
    double frac = v - (double)ip;

    // Integer digits arrive least-significant first, so build them backwards.
    char tmp[24];
    int n = 0;
    do
        {
        tmp[n++] = (char)('0' + (int)(((uint64_t)ip) % 10ULL));
        ip = (int64_t)(((uint64_t)ip) / 10ULL);
        } while (ip != 0 && n < 24);
    while (n > 0)
        *p++ = tmp[--n];

    if (prec > 0)
        {
        *p++ = '.';
        for (int i = 0; i < prec; i++)
            {
            frac *= 10.0;
            int d = (int)frac;
            if (d > 9)
                d = 9; // rounding drift can reach 10
            if (d < 0)
                d = 0;
            *p++ = (char)('0' + d);
            frac -= (double)d;
            }
        }
    *p = 0; // NUL-terminate, as snprintf does
    return (int)(p - buf);
    }

// ───────────────────────── object runtime (per rt.c) ─────────────────────────
// The stack canary (the back ends' frames with a local array or a taken
// address): a random word stored between those locals and the saved registers
// on entry and compared on every return. Its low byte is zero, as glibc's is,
// so a string copy cannot write the whole of it back. The crt calls
// _xt_stack_guard_init before the constructors and main. The word comes from
// the kernel's getrandom (glibc's, or the raw syscall in a static Linux
// program), else from the CPU's RDRAND (win64, and any CPU where the kernel
// had none), and only where neither gives one from the cycle counter mixed
// with the stack's and the image's addresses (both randomised by the loader),
// which is weaker (#35).
// Hidden: clang otherwise reaches it through the GOT under -fPIC (the glibc
// build), and the in-house linker gives a local symbol no GOT entry.
__attribute__((visibility("hidden"))) uint64_t __xt_stack_guard;
#ifdef XT_GLIBC
extern long getrandom(void* buf, uint64_t n, unsigned int flags);
#endif
// A word from RDRAND, or 0 where the CPU has none (CPUID leaf 1, ECX bit 30)
// or it fails ten times. RDRAND writes 0 when it fails. Both instructions as
// bytes, as rdtsc below: an older in-house assembler has no mnemonics for them.
static uint64_t xt_rdrand(void)
    {
    uint32_t a, b, c, d;
    __asm__ volatile(".byte 0x0f, 0xa2" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(1), "c"(0));
    if (!(c & (1u << 30)))
        return 0;
    for (int k = 0; k < 10; k++)
        {
        uint64_t v;
        __asm__ volatile(".byte 0x48, 0x0f, 0xc7, 0xf0" : "=a"(v) : : "cc");
        if (v != 0)
            return v;
        }
    return 0;
    }
void _xt_stack_guard_init(void)
    {
    uint64_t g = 0;
#ifdef XT_GLIBC
    if (getrandom(&g, sizeof g, 0) != (long)sizeof g)
        g = 0;
#elif !defined(XT_WIN64)
    // A static Linux program: the kernel's getrandom (318), directly.
    long r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(318L), "D"(&g), "S"((uint64_t)sizeof g), "d"(0L) : "rcx", "r11", "memory");
    if (r != (long)sizeof g)
        g = 0;
#endif
    if (g == 0)
        g = xt_rdrand();
    if (g == 0)
        {
        uint32_t lo, hi;
        // rdtsc, as its bytes: an older in-house assembler (the one a
        // bootstrap stage builds this runtime with) has no mnemonic for it.
        __asm__ volatile(".byte 0x0f, 0x31" : "=a"(lo), "=d"(hi));
        uint64_t t = ((uint64_t)hi << 32) | lo;
        uint64_t s = (uint64_t)&g;
        uint64_t c = (uint64_t)&_xt_stack_guard_init;
        g = t * 0x9E3779B97F4A7C15ULL ^ (s << 17) ^ (s >> 13) ^ c * 0xC2B2AE3D27D4EB4FULL;
        g ^= g >> 31;
        g *= 0x94D049BB133111EBULL;
        g ^= g >> 29;
        }
    g &= ~(uint64_t)0xFF;
    if (g == 0)
        g = 0x5854434b53000000ULL;
    __xt_stack_guard = g;
    }
void _xt_exit(int32_t code);
void __xt_stack_fail(void)
    {
    static const char msg[] = "xcc: stack smashing detected (a local array was written past its end)\n";
    write(2, msg, sizeof msg - 1);
    _xt_exit(134);
    }
// count * stride must not wrap: a wrapped product is a SMALL block whose
// header still says `count`, so every bounds check trusts it and the program
// writes past the end (a `new T[n]` with n from input is the classic heap
// overflow). It stops the program, as an abort does; the margin keeps the
// header and an aligned block's pages from wrapping it too.
void _xt_exit(int32_t code);
static void xt_size_check(uint64_t count, uint64_t stride)
    {
    if (stride != 0 && count > (~(uint64_t)0 - ((uint64_t)1 << 20)) / stride)
        {
        static const char msg[] = "xcc: an allocation overflows its size\n";
        write(2, msg, sizeof msg - 1);
        _xt_exit(134);
        }
    }
void* _xtc_alloc(uint64_t count, uint64_t stride, void (*dealloc)(void*))
    {
    xt_size_check(count, stride);
    /* An allocation too large to satisfy returns NULL — it does not quietly
       become a small one. `b > (16UL << 20) -> b = 256` handed back a 256-byte
       block for any request over 16 MB and the caller wrote straight past it.
       A minimum block size is fine; a silent maximum is not.
       A count of 0 is stored as 0: raising it to 1 made freeing `new C[0]` run
       one dealloc and gave the empty array a `.length` of 1 (bug 472). */
    uint64_t b = count * stride;
    /* A MINIMUM, not a rounding-up. It was 256, which meant a 16-byte object
       asked calloc for 296 bytes and had all of them zeroed: arc_alloc's
       2M-object loop spent a third of its time on bytes nothing would read.
       The host allocators care too — musl's mallocng puts 296 bytes in a
       slower size class than 56. Measured on x86-64: arc_alloc 330ms -> 224ms.
       16 keeps the block comfortably aligned and non-degenerate without
       inventing a quarter of a kilobyte per object. */
#ifdef XT_WIN64
    /* win64 keeps 256. Not because it wants it: support/win64/runtime/
       rtgen-win64.s is STALE against this file in about seventy-five
       functions (bug 226), so it is not regenerated here and lowering the
       floor in the source would describe an artifact nobody rebuilt. Drop
       this branch when that file is regenerated and swept. */
    if (b < 256)
        b = 256;
#else
    if (b < 16)
        b = 16;
#endif
    uint8_t* p = (uint8_t*)_xt_calloc(b + XT_HDR);
    if (!p)
        return 0;
    *(uint32_t*)(p + XT_MAGIC_OFF) = 0x58544F42U;
    *(uint64_t*)(p + XT_STRIDE_OFF) = stride;
    *(uint64_t*)(p + XT_COUNT_OFF) = count;
    *(void (**)(void*))(p + XT_DEALLOC_OFF) = dealloc;
    *(void**)(p + XT_WEAKH_OFF) = 0;
    *(XT_RC_T*)(p + XT_RC_OFF) = 1;
    return p + XT_HDR;
    }
/* A heap array's element-dealloc slot, read and set (#1605): how a library
   makes an array whose elements are wiped when it is freed (Memory.xc's
   secret arrays), without reading the header itself, which a checked build
   would take for an access outside the array. As rt.c's. */
void* _xtc_dealloc_get(void* p)
    {
    return *(void**)((uint8_t*)p - XT_HDR + XT_DEALLOC_OFF);
    }
void _xtc_dealloc_set(void* p, void (*fn)(void*))
    {
    *(void (**)(void*))((uint8_t*)p - XT_HDR + XT_DEALLOC_OFF) = fn;
    }
/* A block's usable size in bytes (#1957): its count times its element size.
   As rt.c's. */
uint64_t _xtc_alloc_usable(void* p)
    {
    uint8_t* h = (uint8_t*)p - XT_HDR;
    return *(uint64_t*)(h + XT_COUNT_OFF) * *(uint64_t*)(h + XT_STRIDE_OFF);
    }
/* A class instance (`new C`): an 8-byte header, the magic and the refcount
   at payload-8 and payload-4 as in an array's. One element by definition (no
   count or stride); its dealloc is vtable header word XT_VT_DEALLOC; the head
   of its weak list, once a weak reference has pointed at it, lives in a side
   table, flagged by the second magic. As rt.c;
   private:docs/Design/compact-object-header.md. */
#define XT_MAGIC_OBJ 0x58544F4EU
#define XT_MAGIC_OBJW 0x58544F4FU
#define XT_OBJ_HDR 8
#define XT_VT_DEALLOC 3
#define XT_IS_OBJ(m) (((m) | 1U) == XT_MAGIC_OBJW)
#define XT_MAGIC_AT(o) (*(uint32_t*)((uint8_t*)(o) - 8))
void* _xtc_alloc_object(uint64_t size)
    {
    xt_size_check(1, size);
    uint8_t* p = (uint8_t*)_xt_calloc(size + XT_OBJ_HDR);
    if (!p)
        return 0;
    *(uint32_t*)p = XT_MAGIC_OBJ;
    *(XT_RC_T*)(p + 4) = 1;
    return p + XT_OBJ_HDR;
    }
/* One element is its own width, not eight — an 8x waste that also hit the
   (now removed) ceiling eight times sooner than the element count suggested. */
/* `simd:` — a PAGE-ALIGNED payload (par-blocks.md): a unified-memory GPU then
   wraps it in place, with no copy. The header still sits at payload-XT_HDR, so
   .length, release and the weak list read it as any block's; the allocator's
   own base is kept 8 bytes before the header, and a distinct magic marks the
   shape so _xtc_dealloc frees that base and not the header. 16 KB covers the
   16 KB pages of Apple Silicon as well as 4 KB ones. */
#define XT_MAGIC_ALIGNED 0x58544F43U
#define XT_PAGE 16384ULL
#ifdef XT_WIN64
/* On Windows a page-aligned block is a pagefile-backed section mapped twice
   (#798): the program's view, and a second view of the same pages that a
   GPU runtime copies a parked block back through while the program's view
   stays no-access, so no other thread sees the block half-copied and no
   driver writes into protected pages (#784). The first page holds the
   header at its end and, at its start, the twin magic, the section and the
   second view; the allocator base 8 bytes before the header is the first
   view with its low bit set. */
extern void* CreateFileMappingA(void* file, void* sa, uint32_t prot, uint32_t hi, uint32_t lo, const char* name);
extern void* MapViewOfFile(void* h, uint32_t access, uint32_t offhi, uint32_t offlo, uint64_t bytes);
extern int UnmapViewOfFile(void* p);
extern int CloseHandle(void* h);
#define XT_TWIN_MAGIC 0x4E495754U
static uint8_t* xt_twin_alloc(uint64_t total)
    {
    /* INVALID_HANDLE_VALUE: the pagefile; PAGE_READWRITE; FILE_MAP_READ|FILE_MAP_WRITE. */
    void* h = CreateFileMappingA((void*)(int64_t)-1, 0, 4, (uint32_t)(total >> 32), (uint32_t)total, 0);
    if (!h)
        return 0;
    uint8_t* v = (uint8_t*)MapViewOfFile(h, 6, 0, 0, total);
    uint8_t* a = v ? (uint8_t*)MapViewOfFile(h, 6, 0, 0, total) : 0;
    if (!a)
        {
        if (v)
            UnmapViewOfFile(v);
        CloseHandle(h);
        return 0;
        }
    *(uint32_t*)v = XT_TWIN_MAGIC;
    *(void**)(v + 8) = h;
    *(uint8_t**)(v + 16) = a;
    return v;
    }
static void xt_twin_free(uint8_t* v)
    {
    void* h = *(void**)(v + 8);
    uint8_t* a = *(uint8_t**)(v + 16);
    UnmapViewOfFile(a);
    UnmapViewOfFile(v);
    CloseHandle(h);
    }
/* The second view of the block whose payload is p, or 0 when p is no such
   block (a global, a cache-line block, a block on the heap). */
void* _xtc_simd_alias(void* p)
    {
    uint8_t* q = (uint8_t*)p;
    if (!q || ((uint64_t)q & (XT_PAGE - 1)) != 0 || *(uint32_t*)(q - XT_HDR + XT_MAGIC_OFF) != XT_MAGIC_ALIGNED)
        return 0;
    uint64_t raw = *(uint64_t*)(q - XT_HDR - 8);
    if (!(raw & 1))
        return 0;
    uint8_t* v = (uint8_t*)(raw & ~1ULL);
    if (*(uint32_t*)v != XT_TWIN_MAGIC)
        return 0;
    return *(uint8_t**)(v + 16) + (q - v);
    }
#endif
/* Every page-aligned block, so that a pointer INTO one can be traced to it:
   par's runtime sizes a captured pointer from the block it points into and
   shares the block with a unified-memory GPU in place (par-blocks.md §3), and
   a `simd:` pointer may be offset by arithmetic. A table of (payload, end)
   pairs sorted by payload, kept under the runtime lock; a lookup is a binary
   search. _xtc_simd_base gives the block's payload (0 outside every block),
   _xtc_simd_span the bytes from the pointer to the block's end (-1 outside).
   The same code as rt.c's, over this runtime's own allocator. */
static uint8_t** xt_simd_tab;
static uint8_t* xt_simd_flag;
static uint64_t xt_simd_n, xt_simd_cap;
#define XT_SIMD_WATCHED 1
#define XT_SIMD_ONDEV 2
/* The first entry whose payload is above p. */
static uint64_t xt_simd_find(const uint8_t* p)
    {
    uint64_t lo = 0, hi = xt_simd_n;
    while (lo < hi)
        {
        uint64_t m = (lo + hi) / 2;
        if (xt_simd_tab[2 * m] <= p)
            lo = m + 1;
        else
            hi = m;
        }
    return lo;
    }
// Always inlined: a second caller (_xtc_simd_register) must not change how
// clang compiles the allocator that has always inlined it.
static inline __attribute__((always_inline)) void xt_simd_reg(uint8_t* payload, uint64_t bytes)
    {
    _xt_rt_lock();
    if (xt_simd_n == xt_simd_cap)
        {
        uint64_t c = xt_simd_cap ? xt_simd_cap * 2 : 64;
        uint8_t** t = (uint8_t**)_xt_calloc(2 * c * sizeof(uint8_t*));
        uint8_t* g = (uint8_t*)_xt_calloc(c);
        if (!t || !g)
            {
            if (t) _xt_free(t);
            if (g) _xt_free(g);
            _xt_rt_unlock();
            return;
            }
        for (uint64_t k = 0; k < 2 * xt_simd_n; k++)
            t[k] = xt_simd_tab[k];
        for (uint64_t k = 0; k < xt_simd_n; k++)
            g[k] = xt_simd_flag[k];
        if (xt_simd_tab)
            _xt_free(xt_simd_tab);
        if (xt_simd_flag)
            _xt_free(xt_simd_flag);
        xt_simd_tab = t;
        xt_simd_flag = g;
        xt_simd_cap = c;
        }
    uint64_t i = xt_simd_find(payload);
    for (uint64_t k = xt_simd_n; k > i; k--)
        {
        xt_simd_tab[2 * k] = xt_simd_tab[2 * k - 2];
        xt_simd_tab[2 * k + 1] = xt_simd_tab[2 * k - 1];
        xt_simd_flag[k] = xt_simd_flag[k - 1];
        }
    xt_simd_tab[2 * i] = payload;
    xt_simd_tab[2 * i + 1] = payload + bytes;
    xt_simd_flag[i] = 0;
    xt_simd_n++;
    _xt_rt_unlock();
    }
/* Called when a registered page-aligned block is freed, with its payload and
   its length, before it leaves the registry and outside the runtime lock: a
   device runtime that keeps a buffer over the block's pages drops it there. */
void (*_xtc_simd_free_hook)(void* payload, unsigned long bytes) = 0;
int64_t _xtc_simd_span(void* p);
// Always inlined: a second caller (_xtc_simd_unregister) must not change
// the free path's code.
static inline __attribute__((always_inline)) void xt_simd_unreg(uint8_t* payload)
    {
    _xt_rt_lock();
    uint64_t i = xt_simd_find(payload);
    if (i > 0 && xt_simd_tab[2 * (i - 1)] == payload)
        {
        i--;
        for (uint64_t k = i; k + 1 < xt_simd_n; k++)
            {
            xt_simd_tab[2 * k] = xt_simd_tab[2 * k + 2];
            xt_simd_tab[2 * k + 1] = xt_simd_tab[2 * k + 3];
            xt_simd_flag[k] = xt_simd_flag[k + 1];
            }
        xt_simd_n--;
        }
    _xt_rt_unlock();
    }
// A global array the compiler gave pages of its own (its gpu-globals pass:
// numeric, 64 KB and more, on a 16 KB boundary and padded to whole pages),
// registered on the par runtime's first use of the registry so par's runtime shares
// and watches it as it does a heap block. bytes is the padded length.
void _xtc_simd_register(void* p, uint64_t bytes)
    {
    // Not on a 4 KB page (a layout the image writer did not keep), it is
    // left out: the watch protects whole pages, and one shared with a
    // neighbour would fault outside every block. The array is then copied.
    if (p != 0 && bytes != 0 && ((uint64_t)p & 4095) == 0 && (bytes & 4095) == 0)
        xt_simd_reg((uint8_t*)p, bytes);
    }
void* _xtc_simd_base(void* p)
    {
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    uint8_t* b = 0;
    if (i > 0 && (uint8_t*)p < xt_simd_tab[2 * (i - 1) + 1])
        b = xt_simd_tab[2 * (i - 1)];
    _xt_rt_unlock();
    return b;
    }
int64_t _xtc_simd_span(void* p)
    {
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    int64_t s = -1;
    if (i > 0 && (uint8_t*)p < xt_simd_tab[2 * (i - 1) + 1])
        s = (int64_t)(xt_simd_tab[2 * (i - 1) + 1] - (uint8_t*)p);
    _xt_rt_unlock();
    return s;
    }

/* Dirty tracking for a GPU runtime's resident copies (par-blocks.md §3,
   "resident data"). After an upload the runtime WATCHES the block: its pages
   are made read-only, and the first host write faults, which the handler
   absorbs — the block is marked written and made writable again — so a
   watched block that never faulted is one the host has not touched since,
   and need not be sent again. One fault per block per upload, from any code
   at all, with no compiler involvement. A fault anywhere else is not ours:
   on Windows the vectored handler passes it on; on Linux the action that was
   installed before is put back and the instruction re-run. The header
   (payload-40) is in the page before the payload and stays writable. Same
   contract as rt.c's. */
static uint64_t xt_simd_pages(uint64_t i)
    {
    return ((uint64_t)(xt_simd_tab[2 * i + 1] - xt_simd_tab[2 * i]) + XT_PAGE - 1) & ~(XT_PAGE - 1);
    }
#ifdef XT_WIN64
extern int VirtualProtect(void* addr, uint64_t size, uint32_t prot, uint32_t* old);
extern void* AddVectoredExceptionHandler(uint32_t first, void* handler);
static int xt_simd_protect(uint8_t* p, uint64_t n, int ro)
    {
    uint32_t old = 0;
    return VirtualProtect(p, n, ro == 2 ? 1u : (ro ? 2u : 4u), &old) ? 0 : -1;   /* PAGE_NOACCESS : PAGE_READONLY : PAGE_READWRITE */
    }
#else
/* The kernel's own sigaction, with a restorer of our own (the libc wrapper
   is what adds one; the glibc build goes through syscall() too, so one
   layout serves both). */
struct xt_ksa { void* handler; uint64_t flags; void* restorer; uint64_t mask; };
#ifdef XT_GLIBC
extern int mprotect(void* addr, uint64_t len, int prot);
extern long syscall(long n, ...);
static long xt_sys_mprotect(void* p, uint64_t n, long prot) { return mprotect(p, n, (int)prot); }
static long xt_sys_rt_sigaction(long sig, void* act, void* oact) { return syscall(13, sig, act, oact, (long)8); }
#else
extern long _sys_mprotect(void* addr, uint64_t len, long prot);
extern long _sys_rt_sigaction(long sig, void* act, void* oact, long setsize);
static long xt_sys_mprotect(void* p, uint64_t n, long prot) { return _sys_mprotect(p, n, prot); }
static long xt_sys_rt_sigaction(long sig, void* act, void* oact) { return _sys_rt_sigaction(sig, act, oact, 8); }
#endif
__asm__(".globl xt_sigrestore\n.type xt_sigrestore, @function\nxt_sigrestore:\n\tmov eax, 15\n\tsyscall\n");
extern void xt_sigrestore(void);
static struct xt_ksa xt_simd_old[2];
static int xt_simd_protect(uint8_t* p, uint64_t n, int ro)
    {
    return xt_sys_mprotect(p, n, ro == 2 ? 0 : (ro ? 1 : 3)) == 0 ? 0 : -1;   /* PROT_NONE : PROT_READ : PROT_READ|PROT_WRITE */
    }
#endif
static int xt_simd_installed;
/* 1 in a plain plugin image (xcplugin1_open sets it): the host owns the process's fault handlers, so the image never installs its own nor protects pages it could not fault back. */
static int xt_plain_plugin;
/* A write at a: when it is inside a watched block, the block is marked
   written and made writable, and 1 is returned; else 0. Inside a block that
   is no longer watched it is 1 too: another thread's write faulted first and
   made the pages writable under this lock, so this one is retried. Several
   CPU lanes writing an array a GPU run had watched all fault at once, and
   every one after the first was taken for a real access violation
   (0xC0000005 on Windows, 2026-10-26). */
/* A GPU runtime's resident outputs (#15): a block left on a device after a
   run is PARKED, its pages no-access, and any host access, read or write,
   faults into the hook the par runtime set (a callback's code and
   receiver), which copies it back, unparks it and answers 1. The state, the
   copy and every device call are the par runtime's; here there is only the
   flag and the call, made outside the lock. Same contract as rt.c's. */
static void* xt_simd_hook_code;
static void* xt_simd_hook_recv;
void _xtc_simd_on_fetch(void* code, void* recv)
    {
    xt_simd_hook_recv = recv;
    xt_simd_hook_code = code;
    }
/* write: whether the access was a write. Any fault inside a block is ours.
   A block that is no longer parked when the lock is taken was parked when
   the access faulted, and another thread has fetched it since: several CPU
   lanes reading a resident array all fault at once, the first copies it back,
   and the rest are retried. Watched pages are readable and unwatched ones
   read-write, so a retried read cannot fault again unless the block is parked
   again, which only the par runtime does around its own runs. Taking such a
   read for a real access violation killed the process (a par fixture on
   Windows, about 2% of runs under load). */
static int xt_simd_hit(uint8_t* a, int write)
    {
    int ours = 0;
    uint8_t* fb = 0;
    _xt_rt_lock();
    uint64_t i = xt_simd_find(a);
    if (i > 0 && a < xt_simd_tab[2 * (i - 1) + 1])
        {
        if (xt_simd_flag[i - 1] & XT_SIMD_ONDEV)
            {
            ours = 1;
            fb = xt_simd_tab[2 * (i - 1)];
            }
        else
            {
            ours = 1;
            if (write && (xt_simd_flag[i - 1] & XT_SIMD_WATCHED))
                {
                xt_simd_flag[i - 1] &= (uint8_t)~XT_SIMD_WATCHED;
                xt_simd_protect(xt_simd_tab[2 * (i - 1)], xt_simd_pages(i - 1), 0);
                }
            }
        }
    _xt_rt_unlock();
    if (fb && !(xt_simd_hook_code && ((int (*)(void*, void*, int))xt_simd_hook_code)(xt_simd_hook_recv, fb, 0)))
        ours = 0;
    return ours;
    }
#ifdef XT_WIN64
static long xt_simd_veh(void* ep)
    {
    uint8_t* rec = *(uint8_t**)ep;                     /* EXCEPTION_POINTERS.ExceptionRecord */
    if (*(uint32_t*)rec != 0xC0000005u)                /* EXCEPTION_ACCESS_VIOLATION */
        return 0;                                      /* EXCEPTION_CONTINUE_SEARCH */
    uint64_t* info = (uint64_t*)(rec + 32);            /* ExceptionInformation: 1 = a write, then the address */
    if (info[0] != 1 && info[0] != 0)                  /* a read or a write; not an execute */
        return 0;
    return xt_simd_hit((uint8_t*)info[1], info[0] == 1) ? -1 : 0;    /* EXCEPTION_CONTINUE_EXECUTION */
    }
static void xt_simd_install(void)
    {
    if (xt_plain_plugin || xt_simd_installed)
        return;
    AddVectoredExceptionHandler(1, (void*)&xt_simd_veh);
    xt_simd_installed = 1;
    }
#else
static void xt_simd_fault(int sig, void* si, void* uc)
    {
    (void)uc;
    uint8_t* a = *(uint8_t**)((uint8_t*)si + 16);     /* siginfo_t.si_addr */
    if (!xt_simd_hit(a, 1))
        xt_sys_rt_sigaction(sig, &xt_simd_old[sig == 11 ? 0 : 1], 0);
    }
static void xt_simd_install(void)
    {
    if (xt_plain_plugin || xt_simd_installed)
        return;
    struct xt_ksa sa;
    sa.handler = (void*)&xt_simd_fault;
    sa.flags = 4 | 0x40000000 | 0x04000000;            /* SA_SIGINFO | SA_NODEFER | SA_RESTORER */
    sa.restorer = (void*)&xt_sigrestore;
    sa.mask = 0;
    xt_sys_rt_sigaction(11, &sa, &xt_simd_old[0]);     /* SIGSEGV */
    xt_sys_rt_sigaction(7, &sa, &xt_simd_old[1]);      /* SIGBUS */
    xt_simd_installed = 1;
    }
#endif
/* Watch the block at payload p (its start): 1 when it is one and its pages
   could be protected, else 0. */
int _xtc_simd_watch(void* p)
    {
    int ok = 0;
    if (xt_plain_plugin)
        return 0;
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    /* A parked block stays no-access: it is the par runtime's to fetch. */
    if (i > 0 && xt_simd_tab[2 * (i - 1)] == (uint8_t*)p && !(xt_simd_flag[i - 1] & XT_SIMD_ONDEV))
        {
        xt_simd_install();
        if (xt_simd_protect((uint8_t*)p, xt_simd_pages(i - 1), 1) == 0)
            {
            xt_simd_flag[i - 1] |= XT_SIMD_WATCHED;
            ok = 1;
            }
        }
    _xt_rt_unlock();
    return ok;
    }
/* Park the block at payload p on a device (#15): no access until the hook
   copies it back. 1 when it is one and its pages could be protected. */
int _xtc_simd_park(void* p)
    {
    int ok = 0;
    if (xt_plain_plugin)
        return 0;
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    if (i > 0 && xt_simd_tab[2 * (i - 1)] == (uint8_t*)p)
        {
        xt_simd_install();
        if (xt_simd_protect((uint8_t*)p, xt_simd_pages(i - 1), 2) == 0)
            {
            xt_simd_flag[i - 1] = (uint8_t)((xt_simd_flag[i - 1] & ~XT_SIMD_WATCHED) | XT_SIMD_ONDEV);
            ok = 1;
            }
        }
    _xt_rt_unlock();
    return ok;
    }
/* Back on the host: read-write, not parked (the hook, once it has copied). */
void _xtc_simd_unpark(void* p)
    {
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    if (i > 0 && xt_simd_tab[2 * (i - 1)] == (uint8_t*)p && (xt_simd_flag[i - 1] & XT_SIMD_ONDEV))
        {
        xt_simd_protect((uint8_t*)p, xt_simd_pages(i - 1), 0);
        xt_simd_flag[i - 1] &= (uint8_t)~XT_SIMD_ONDEV;
        }
    _xt_rt_unlock();
    }
/* The block is about to be written by the runtime itself (a copy back): its
   pages are made writable and it reads as written until watched again. */
void _xtc_simd_unwatch(void* p)
    {
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    if (i > 0 && xt_simd_tab[2 * (i - 1)] == (uint8_t*)p && (xt_simd_flag[i - 1] & XT_SIMD_WATCHED))
        {
        xt_simd_flag[i - 1] &= (uint8_t)~XT_SIMD_WATCHED;
        xt_simd_protect((uint8_t*)p, xt_simd_pages(i - 1), 0);
        }
    _xt_rt_unlock();
    }
/* 0 when the block at p is watched and no write has faulted since; 1 when it
   has been written, is not watched, or is no block at all. */
int _xtc_simd_dirty(void* p)
    {
    int d = 1;
    _xt_rt_lock();
    uint64_t i = xt_simd_find((uint8_t*)p);
    if (i > 0 && xt_simd_tab[2 * (i - 1)] == (uint8_t*)p && (xt_simd_flag[i - 1] & XT_SIMD_WATCHED))
        d = 0;
    _xt_rt_unlock();
    return d;
    }
/* A page-aligned block. On Windows, `twin` asks for the second view a CUDA
   card copies a parked block back through (#798); only a block that may be
   parked needs one, and the section it takes costs a mapping per allocation
   and a fault per fresh page (#976). */
#ifdef XT_WIN64
/* Whether a page-aligned block gets the second view: only a process that may
   park a block on a CUDA card needs it (#976). Page-locking a section view
   costs the driver some 35 times what locking heap memory does (15 ms for a
   64 MB block, against 0.4), paid at every registration, so a process that
   never parks (residency off: a program with C in it, XC_PAR_RESIDENT=0, the
   xcd daemon) turns it off. Blocks made before then keep theirs. */
static int xt_twin_off;
void _xtc_twin_set(int on)
    {
    xt_twin_off = !on;
    }
#endif
static void* xt_alloc_aligned(uint64_t count, uint64_t stride, void (*dealloc)(void*), int twin_ok)
    {
    xt_size_check(count, stride);
    uint64_t b = count * stride;
    if (b < 16)
        b = 16;
    /* The payload is rounded up to whole pages too: a GPU wrapping it in
       place needs a page-multiple length. */
    b = (b + XT_PAGE - 1) & ~(XT_PAGE - 1);
    uint8_t* raw = 0;
    uint8_t* payload = 0;
#ifdef XT_WIN64
    uint8_t* twin = twin_ok && !xt_twin_off ? xt_twin_alloc(XT_PAGE + b) : 0;
    if (twin)
        {
        raw = (uint8_t*)((uint64_t)twin | 1);
        payload = twin + XT_PAGE;
        }
#endif
    if (!payload)
        {
        raw = (uint8_t*)_xt_calloc(b + XT_HDR + XT_PAGE + 8);
        if (!raw)
            return 0;
        payload = (uint8_t*)(((uint64_t)(raw + XT_HDR + 8) + XT_PAGE - 1) & ~(XT_PAGE - 1));
        }
    uint8_t* p = payload - XT_HDR;
    *(uint32_t*)(p + XT_MAGIC_OFF) = XT_MAGIC_ALIGNED;
    *(uint64_t*)(p + XT_STRIDE_OFF) = stride;
    *(uint64_t*)(p + XT_COUNT_OFF) = count;
    *(void (**)(void*))(p + XT_DEALLOC_OFF) = dealloc;
    *(void**)(p + XT_WEAKH_OFF) = 0;
    *(XT_RC_T*)(p + XT_RC_OFF) = 1;
    *(void**)(p - 8) = raw;
    xt_simd_reg(payload, count * stride);
    return payload;
    }
void* _xtc_alloc_aligned(uint64_t count, uint64_t stride, void (*dealloc)(void*))
    {
    return xt_alloc_aligned(count, stride, dealloc, 1);
    }
/* n bytes, page-aligned, never twinned: the C allocator's large blocks
   (CAlloc's _xcTake), which a GPU never parks. On Windows a block allocated
   per run, as xcd's buffers are, would otherwise map a section each time
   (#976). */
void* _xtc_alloc_pages(uint64_t n)
    {
    return xt_alloc_aligned(n, 1, 0, 0);
    }
/* A numeric array of XT_SIMD_FROM bytes or more is page-aligned without being
   asked (par-blocks.md §3, "auto-simd"): a par block that captures it is then
   sized from the block and shared with a unified-memory GPU in place, as a
   `simd:` array is. Below that the GPU is never chosen, and the alignment's
   waste (up to two pages) would be out of proportion. Pointer and string
   arrays are never GPU data and stay as they were. */
#define XT_SIMD_FROM 65536ULL
/* Below that, a numeric array of XT_LINE_FROM bytes or more starts on a
   64-byte cache line, so a vector loop's 64-byte loads do not split across
   two lines (the header puts plain data 40 bytes past the allocator's
   16-byte alignment). It has the page-aligned shape — magic
   XT_MAGIC_ALIGNED, the allocator's base 8 bytes before the header —
   without the registry, so _xtc_dealloc frees it by the same path. The same
   as rt.c's. */
#define XT_LINE_FROM 1024ULL
void* _xtc_alloc_line(uint64_t count, uint64_t stride)
    {
    xt_size_check(count, stride);
    uint8_t* raw = (uint8_t*)_xt_calloc(count * stride + XT_HDR + 64 + 8);
    if (!raw)
        return 0;
    uint8_t* payload = (uint8_t*)(((uint64_t)(raw + XT_HDR + 8) + 63) & ~(uint64_t)63);
    uint8_t* p = payload - XT_HDR;
    *(uint32_t*)(p + XT_MAGIC_OFF) = XT_MAGIC_ALIGNED;
    *(uint64_t*)(p + XT_STRIDE_OFF) = stride;
    *(uint64_t*)(p + XT_COUNT_OFF) = count;
    *(void (**)(void*))(p + XT_DEALLOC_OFF) = 0;
    *(void**)(p + XT_WEAKH_OFF) = 0;
    *(XT_RC_T*)(p + XT_RC_OFF) = 1;
    *(void**)(p - 8) = raw;
    return payload;
    }
#define XT_NEW_PRIM(n, st) ((n) * (st) >= XT_SIMD_FROM ? _xtc_alloc_aligned((n), (st), 0) : (n) * (st) >= XT_LINE_FROM ? _xtc_alloc_line((n), (st)) : _xtc_alloc((n), (st), 0))
void* _xtc_new_simd_u8(uint64_t n) { return _xtc_alloc_aligned(n, 1, 0); }
void* _xtc_new_simd_i8(uint64_t n) { return _xtc_alloc_aligned(n, 1, 0); }
void* _xtc_new_simd_bool(uint64_t n) { return _xtc_alloc_aligned(n, 1, 0); }
void* _xtc_new_simd_u16(uint64_t n) { return _xtc_alloc_aligned(n, 2, 0); }
void* _xtc_new_simd_i16(uint64_t n) { return _xtc_alloc_aligned(n, 2, 0); }
void* _xtc_new_simd_u32(uint64_t n) { return _xtc_alloc_aligned(n, 4, 0); }
void* _xtc_new_simd_i32(uint64_t n) { return _xtc_alloc_aligned(n, 4, 0); }
void* _xtc_new_simd_float(uint64_t n) { return _xtc_alloc_aligned(n, 4, 0); }
void* _xtc_new_simd_u64(uint64_t n) { return _xtc_alloc_aligned(n, 8, 0); }
void* _xtc_new_simd_i64(uint64_t n) { return _xtc_alloc_aligned(n, 8, 0); }
void* _xtc_new_simd_double(uint64_t n) { return _xtc_alloc_aligned(n, 8, 0); }
void* _xtc_new_simd_pointer(uint64_t n) { return _xtc_alloc_aligned(n, 8, 0); }
void* _xtc_new_simd_string(uint64_t n) { return _xtc_alloc_aligned(n, 8, 0); }

void* _xtc_new_u8(uint64_t n)
    {
    return XT_NEW_PRIM(n, 1);
    }
void* _xtc_new_i8(uint64_t n)
    {
    return XT_NEW_PRIM(n, 1);
    }
void* _xtc_new_u16(uint64_t n)
    {
    return XT_NEW_PRIM(n, 2);
    }
void* _xtc_new_i16(uint64_t n)
    {
    return XT_NEW_PRIM(n, 2);
    }
void* _xtc_new_u32(uint64_t n)
    {
    return XT_NEW_PRIM(n, 4);
    }
void* _xtc_new_i32(uint64_t n)
    {
    return XT_NEW_PRIM(n, 4);
    }
void* _xtc_new_pointer(uint64_t n)
    {
    return _xtc_alloc(n, 8, 0);
    }
void* _xtc_new_u64(uint64_t n)
    {
    return XT_NEW_PRIM(n, 8);
    }
void* _xtc_new_i64(uint64_t n)
    {
    return XT_NEW_PRIM(n, 8);
    }
void* _xtc_new_bool(uint64_t n)
    {
    return XT_NEW_PRIM(n, 1);
    }
void* _xtc_new_float(uint64_t n)
    {
    return XT_NEW_PRIM(n, 4);
    }
void* _xtc_new_double(uint64_t n)
    {
    return XT_NEW_PRIM(n, 8);
    }
void* _xtc_new_string(uint64_t n)
    {
    return _xtc_alloc(n, 8, 0);
    }

void _xtc_weak_zero_for(void*);
/* The element count of a `new T[N]` allocation, read from the header the
   allocator wrote (count at base+XT_COUNT_OFF, payload at base+XT_HDR). The `.length` of a
   runtime-sized heap array — private:docs/bugs/045 remedy 1.

   NOT u16: that truncated every array over 65535 elements, and because
   for-in takes this same call it silently shortened ITERATION, not just a
   reported length (bug 234). u32 is what the front end types `.length` as on
   this target — the header field here is 64-bit, but the generated stub in
   main.m describes a narrower one, so 4 is the width both can honour. */
uint32_t _xtc_count(void* o)
    {
    return (uint32_t)*(uint64_t*)((uint8_t*)o - XT_HDR + XT_COUNT_OFF);
    }

#define XT_BTAB_CALLOC(n) _xt_calloc(n)
#define XT_BTAB_FREE(p) _xt_free(p)
/* -fbounds-check's table of array blocks (Checked.xc's checks, rt-checked.c's
   on macOS). A pointer into the middle of a block has no header in front of
   it, so a debug build's check finds the block here. Keyed by 64 KB granule,
   one slot each: a block notes every granule it spans (up to XT_BTAB_SPAN), a
   slot another block took since is a miss, and a miss is no check, never a
   wrong one. The table is made on the first note, so a program that is not
   checked never has one, and a block leaves it as it is freed
   (_xtc_dealloc), so it never names freed memory. Lock-free: every slot is
   one word, read and written whole. */
#define XT_BTAB_BITS 16
#define XT_BTAB_SPAN 4096
static uint64_t* xt_btab;
static uint64_t xt_btab_slot(uint64_t g){return (g*0x9E3779B97F4A7C15ULL)>>(64-XT_BTAB_BITS);}
static uint64_t xt_btab_bytes(uint8_t* o){uint8_t* h=o-XT_HDR;return *(uint64_t*)(h+XT_COUNT_OFF)**(uint64_t*)(h+XT_STRIDE_OFF);}
static void xt_btab_span(uint8_t* o,uint64_t* g0,uint64_t* g1){
    uint64_t a=(uint64_t)o,b=xt_btab_bytes(o);
    *g0=a>>16;*g1=(a+(b?b-1:0))>>16;if(*g1-*g0>=XT_BTAB_SPAN)*g1=*g0+XT_BTAB_SPAN-1;}
void _xtc_block_note(void* o){
    uint64_t* t=__atomic_load_n(&xt_btab,__ATOMIC_SEQ_CST);
    if(!t){uint64_t* n=(uint64_t*)XT_BTAB_CALLOC((uint64_t)8<<XT_BTAB_BITS);if(!n)return;uint64_t* e=0;
        if(__atomic_compare_exchange_n(&xt_btab,&e,n,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE))t=n;else{XT_BTAB_FREE(n);t=e;}}
    uint64_t a=(uint64_t)o,g0,g1;xt_btab_span((uint8_t*)o,&g0,&g1);
    if(__atomic_load_n(&t[xt_btab_slot(g0)],__ATOMIC_RELAXED)==a)return;   /* noted already */
    for(uint64_t g=g0;g<=g1;g++)__atomic_store_n(&t[xt_btab_slot(g)],a,__ATOMIC_RELAXED);}
/* The block p points into, or 0: one noted, live, whose bytes (or its end)
   hold p. */
void* _xtc_block_find(void* p){
    uint64_t* t=__atomic_load_n(&xt_btab,__ATOMIC_SEQ_CST);if(!t)return 0;
    uint64_t a=(uint64_t)p,s=__atomic_load_n(&t[xt_btab_slot(a>>16)],__ATOMIC_RELAXED);
    if(!s||s>a||a-s>xt_btab_bytes((uint8_t*)s))return 0;
    return (void*)s;}
static void xt_btab_forget(uint8_t* o){
    uint64_t* t=__atomic_load_n(&xt_btab,__ATOMIC_SEQ_CST);if(!t)return;
    uint64_t a=(uint64_t)o,g0,g1;xt_btab_span(o,&g0,&g1);
    for(uint64_t g=g0;g<=g1;g++){uint64_t e=a;__atomic_compare_exchange_n(&t[xt_btab_slot(g)],&e,0,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);}}

/* #636 3b: arrays of class instances. A glibc (dynamic, PIE) program keeps
   them in an arena at 0x10000000-0x70000000, below where the program, its heap
   and its libraries load, so the compiled retain/release can tell an arena
   pointer by its address: the compare against 0x10000 for sentinels becomes a
   compare against the arena's end, at no cost, and its stub sends an arena
   pointer here. A page map finds the block holding any address in O(1): a slab
   page holds blocks of one size class, a larger block spans whole pages, each
   mapped to its first. The block keeps the usual header, and _xtc_dealloc
   frees it back here. A static (musl) image is linked above the arena, so its
   brk heap grows past it (Elf64Defs.xc's ELF_VBASE); win64 reserves it at
   start-up, before the other allocators run. */
#ifdef XT_WIN64
/* Reserve (prot 0) or reserve and commit (prot 3); NULL becomes MAP_FAILED. */
extern int VirtualFree(void* addr, uint64_t size, uint32_t type);
extern uint64_t VirtualQuery(const void* addr, void* info, uint64_t len);
static void* xt_asys_map(void* a, uint64_t n, long prot, long fl)
    {
    (void)fl;
    void* r = VirtualAlloc(a, n, prot ? 0x3000u : 0x2000u, prot ? 4u : 1u);   /* MEM_(COMMIT|)RESERVE, PAGE_READWRITE : PAGE_NOACCESS */
    return r ? r : (void*)-1;
    }
static void xt_asys_unmap(void* a, uint64_t n) { (void)n; VirtualFree(a, 0, 0x8000u); }   /* MEM_RELEASE */
static int xt_acommit(void* p, uint64_t n) { return VirtualAlloc(p, n, 0x1000u, 4u) ? 0 : -1; }   /* MEM_COMMIT */
/* The largest free stretch of [lo, hi), at the 64 KB allocation granularity:
   the loader, the process heap or a DLL may already sit in part of it. */
static int xt_win_window(uint64_t lo, uint64_t hi, uint64_t* base, uint64_t* span)
    {
    uint64_t best = 0, bestAt = 0;
    for (uint64_t a = lo; a < hi; )
        {
        uint64_t mbi[6];   /* MEMORY_BASIC_INFORMATION: base, allocBase, protect+partition, size, state+protect, type */
        if (VirtualQuery((void*)a, mbi, sizeof mbi) == 0) break;
        uint64_t rb = mbi[0], rs = mbi[3];
        uint32_t state = (uint32_t)mbi[4];
        if (rs == 0) break;
        if (state == 0x10000u)   /* MEM_FREE */
            {
            uint64_t s = rb < lo ? lo : rb, e = rb + rs > hi ? hi : rb + rs;
            s = (s + 0xFFFFu) & ~(uint64_t)0xFFFFu;
            e &= ~(uint64_t)0xFFFFu;
            if (e > s && e - s > best) { best = e - s; bestAt = s; }
            }
        a = rb + rs;
        }
    if (best < ((uint64_t)16 << 20)) return 0;   /* under 16 MB: no arena */
    *base = bestAt; *span = best;
    return 1;
    }
#elif defined(XT_GLIBC)
static void* xt_asys_map(void* a, uint64_t n, long prot, long fl) { return mmap(a, n, (int)prot, (int)fl, -1, 0); }
static void xt_asys_unmap(void* a, uint64_t n) { munmap(a, n); }
static int xt_acommit(void* p, uint64_t n) { return (int)xt_sys_mprotect(p, n, 3); }
#else
extern long _sys_munmap(void* addr, uint64_t len);
/* The raw syscall answers -errno on failure; mmap's MAP_FAILED is -1. */
static void* xt_asys_map(void* a, uint64_t n, long prot, long fl)
    {
    long r = _sys_mmap(a, n, prot, fl, -1, 0);
    return (r < 0 && r > -4096) ? (void*)-1 : (void*)r;
    }
static void xt_asys_unmap(void* a, uint64_t n) { _sys_munmap(a, n); }
static int xt_acommit(void* p, uint64_t n) { return (int)xt_sys_mprotect(p, n, 3); }
#endif
/* The arena lies inside [0x10000000, 0x70000000): the back end's one compare
   sends every pointer below 0x70000000 here. Linux takes the whole range
   (nothing else is there: the program is PIE, or a static one is linked
   above it); Windows takes the largest free stretch of it. */
#define XT_ARENA_LO    ((uint64_t)0x10000000UL)
#define XT_ARENA_HI    ((uint64_t)0x70000000UL)
#define XT_ARENA_BASE  ((uint64_t)xt_arena)
#define XT_ARENA_SPAN  xt_aspan
#define XT_APAGE       4096UL
#define XT_ASLAB_MAX   2048UL
#define XT_NCLASS      8
#define XT_MAP_SLAB    0x80000000U
static uint8_t* xt_arena;static uint32_t* xt_amap;static uint64_t xt_atop;static uint64_t xt_aspan;
static void* xt_afree[XT_NCLASS];
typedef struct xt_run{struct xt_run* next;uint64_t pages;}xt_run;
static xt_run* xt_aruns;
static const char* xt_env(const char* name);
/* XC_CLASS_ARENA_LIMIT (bytes): a smaller arena, for the tests of an array
   larger than it (tests/driver/class-array-past-arena.sh); 0 when unset. */
static uint64_t xt_arena_cap(void){
    const char* s=xt_env("XC_CLASS_ARENA_LIMIT");uint64_t v=0;
    if(s)for(;*s>='0'&&*s<='9';s++)v=v*10+(uint64_t)(*s-'0');
    return (v+XT_APAGE-1)&~(uint64_t)(XT_APAGE-1);}
#ifndef XT_WIN64
/* Linux: the range at XT_ARENA_LO, or where something else already has part
   of it (an injected library, a sanitizer's shadow, a binary-instrumentation
   tool's own mappings), its longest free stretch, found 16 MB at a time.
   Every request is MAP_FIXED_NOREPLACE (0x100000): a taken address fails
   (EEXIST) instead of being placed elsewhere, as a plain hint would be, and a
   tool that refuses to let a hinted mapping overlap its own then has no cause
   to stop the program. A kernel before 4.17 ignores the flag and treats the
   address as a hint; a mapping that did not land where asked is undone and
   counts as taken, so the result is the same. */
#define XT_AGRAIN ((uint64_t)16<<20)
static int xt_amap_at(uint64_t at, uint64_t n){
    void* a=xt_asys_map((void*)at,n,0,0x104022);   /* PROT_NONE, PRIVATE|ANON|NORESERVE|FIXED_NOREPLACE */
    if(a==(void*)at)return 1;
    if(a!=(void*)-1)xt_asys_unmap(a,n);
    return 0;}
static int xt_linux_window(uint64_t* base, uint64_t* span){
    if(xt_amap_at(XT_ARENA_LO,XT_ARENA_HI-XT_ARENA_LO)){*base=XT_ARENA_LO;*span=XT_ARENA_HI-XT_ARENA_LO;return 1;}
    /* Probe each granule (and give it straight back), then take the longest
       free stretch in one mapping. Start-up, under the runtime lock. */
    uint64_t best=0,bestAt=0,run=0,runAt=0;
    for(uint64_t at=XT_ARENA_LO;at<XT_ARENA_HI;at+=XT_AGRAIN){
        if(xt_amap_at(at,XT_AGRAIN)){
            xt_asys_unmap((void*)at,XT_AGRAIN);
            if(!run)runAt=at;
            run+=XT_AGRAIN;
            if(run>best){best=run;bestAt=runAt;}}
        else run=0;}
    if(!best||!xt_amap_at(bestAt,best))return 0;
    *base=bestAt;*span=best;return 1;}
#endif
static int xt_arena_reserve(void){
    if(xt_arena)return 1;
    uint64_t base=XT_ARENA_LO,span=XT_ARENA_HI-XT_ARENA_LO;
    uint64_t cap=xt_arena_cap();
    void* a;
#ifdef XT_WIN64
    if(cap&&cap<span)span=cap;
    a=xt_asys_map((void*)base,span,0,0x4022);
    if(a!=(void*)base){
        if(a!=(void*)-1)xt_asys_unmap(a,span);
        if(!xt_win_window(XT_ARENA_LO,XT_ARENA_HI,&base,&span))return 0;
        if(cap&&cap<span)span=cap;
        a=xt_asys_map((void*)base,span,0,0);
        if(a!=(void*)base){if(a!=(void*)-1)xt_asys_unmap(a,span);return 0;}
        }
#else
    if(!xt_linux_window(&base,&span))return 0;
    /* A cap gives back the stretch's end. */
    if(cap&&cap<span){xt_asys_unmap((void*)(base+cap),span-cap);span=cap;}
    a=(void*)base;
#endif
    void* m=xt_asys_map(0,(span/XT_APAGE)*sizeof(uint32_t),3,0x22);
    if(m==(void*)-1){xt_asys_unmap(a,span);return 0;}
    /* The span and the map before the base: a lookup tests the base first. */
    xt_aspan=span;xt_amap=(uint32_t*)m;__atomic_store_n(&xt_arena,(uint8_t*)a,__ATOMIC_RELEASE);return 1;}
/* Reserved at start-up where other allocators could take the range first
   (win64's start code calls this); elsewhere at the first class array. */
void _xtc_arena_init(void){_xt_rt_lock();xt_arena_reserve();_xt_rt_unlock();}
static uint8_t* xt_apages(uint64_t n){
    for(xt_run**pp=&xt_aruns;*pp;pp=&(*pp)->next){xt_run*r=*pp;
        if(r->pages>=n){uint8_t*p=(uint8_t*)r;
            if(r->pages>n){xt_run*rest=(xt_run*)(p+n*XT_APAGE);rest->pages=r->pages-n;rest->next=r->next;*pp=rest;}
            else *pp=r->next;
            for(uint64_t i=0;i<n*XT_APAGE;i++)p[i]=0;return p;}}
    if(xt_atop+n>XT_ARENA_SPAN/XT_APAGE)return 0;
    uint8_t*p=xt_arena+xt_atop*XT_APAGE;
    if(xt_acommit(p,n*XT_APAGE))return 0;
    xt_atop+=n;return p;}
static int xt_aclass(uint64_t b){int c=0;uint64_t sz=16;while(sz<b){sz<<=1;c++;}return c;}
static void* xt_arena_alloc(uint64_t b){
    void* r=0;_xt_rt_lock();
    if(!xt_arena_reserve())goto out;
    if(b<=XT_ASLAB_MAX){int c=xt_aclass(b);uint64_t sz=(uint64_t)16<<c;
        if(!xt_afree[c]){uint8_t*pg=xt_apages(1);if(!pg)goto out;
            xt_amap[(pg-xt_arena)/XT_APAGE]=XT_MAP_SLAB|(uint32_t)sz;
            for(uint64_t o=XT_APAGE-sz;;o-=sz){*(void**)(pg+o)=xt_afree[c];xt_afree[c]=pg+o;if(!o)break;}}
        r=xt_afree[c];xt_afree[c]=*(void**)r;for(uint64_t i=0;i<sz;i++)((uint8_t*)r)[i]=0;}
    else{uint64_t n=(b+XT_APAGE-1)/XT_APAGE;uint8_t*p=xt_apages(n);if(!p)goto out;
        uint64_t first=(p-xt_arena)/XT_APAGE;for(uint64_t i=0;i<n;i++)xt_amap[first+i]=(uint32_t)(first+1);r=p;}
out:_xt_rt_unlock();return r;}
static uint8_t* xt_arena_owner(const void* p){
    uint64_t a=(uint64_t)p;
    if(!xt_arena||a<XT_ARENA_BASE||a>=XT_ARENA_BASE+XT_ARENA_SPAN)return 0;
    uint64_t pg=(a-XT_ARENA_BASE)/XT_APAGE;uint32_t e=xt_amap[pg];
    if(!e)return 0;
    if(e&XT_MAP_SLAB){uint64_t sz=e&~XT_MAP_SLAB,base=XT_ARENA_BASE+pg*XT_APAGE;return (uint8_t*)(base+((a-base)/sz)*sz);}
    return (uint8_t*)(XT_ARENA_BASE+(uint64_t)(e-1)*XT_APAGE);}
static void xt_arena_free(void* blk){
    _xt_rt_lock();
    uint64_t pg=((uint64_t)blk-XT_ARENA_BASE)/XT_APAGE;uint32_t e=xt_amap[pg];
    if(e&XT_MAP_SLAB){int c=xt_aclass(e&~XT_MAP_SLAB);*(void**)blk=xt_afree[c];xt_afree[c]=blk;}
    else{uint64_t n=1;while(pg+n<xt_atop&&xt_amap[pg+n]==e)n++;
        for(uint64_t i=0;i<n;i++)xt_amap[pg+i]=0;
        xt_run*r=(xt_run*)blk;r->pages=n;r->next=xt_aruns;xt_aruns=r;}
    _xt_rt_unlock();}
void* _xtc_alloc_classarray(uint64_t count,uint64_t stride,void(*dealloc)(void*)){
    xt_size_check(count,stride);
    uint64_t b=count*stride;if(b<16)b=16;
    uint8_t*p=(uint8_t*)xt_arena_alloc(b+XT_HDR);
    /* An array the arena cannot hold is an ordinary block: it works as any
       array does, and only a pointer to one of its elements is refused
       (_xtc_ca_elem_check). */
    if(!p)return _xtc_alloc(count,stride,dealloc);
    *(uint32_t*)(p+XT_MAGIC_OFF)=0x58544F42U;*(uint64_t*)(p+XT_STRIDE_OFF)=stride;
    *(uint64_t*)(p+XT_COUNT_OFF)=count;*(void(**)(void*))(p+XT_DEALLOC_OFF)=dealloc;
    *(void**)(p+XT_WEAKH_OFF)=0;*(XT_RC_T*)(p+XT_RC_OFF)=1;return p+XT_HDR;}
static uint8_t* xt_tagged_payload(void* p){uint8_t* b=xt_arena_owner(p);return b?b+XT_HDR:0;}
/* The start of the class array that p points into, or 0: for a checked
   build's checks (#636 3b). */
void* _xtc_classarray_block(void* p){return xt_tagged_payload(p);}
/* Before `&arr[i]` of an array of instances: the array must be in the arena,
   or a pointer to its element would count the wrong word. */
void _xtc_ca_elem_check(void* arr){
    if(!arr||xt_arena_owner(arr))return;
    static const char msg[]="xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n";
    write(2,msg,sizeof msg-1);_xt_exit(134);}
/* x86 knows an arena pointer by its address alone (below 0x70000000), so an
   ordinary object that some other allocator put there comes here too: it is
   counted as the inline code would, forward headers and all. */
void _xtc_retain_fwd(void* p);void _xtc_release_fwd(void* p);
void _xtc_retain_tagged(void* p){uint8_t* o=xt_tagged_payload(p);if(!o){_xtc_retain_fwd(p);return;}
    uint32_t* rc=(uint32_t*)(o-XT_RC_BYTES);
    if(__atomic_load_n(rc,__ATOMIC_RELAXED)==0)return;
    __atomic_fetch_add(rc,1,__ATOMIC_RELEASE);}
void _xtc_dealloc(void* o);
void _xtc_release_tagged(void* p){uint8_t* o=xt_tagged_payload(p);if(!o){_xtc_release_fwd(p);return;}
    uint32_t* rc=(uint32_t*)(o-XT_RC_BYTES);
    if(__atomic_load_n(rc,__ATOMIC_RELAXED)==0)return;
    if(__atomic_fetch_sub(rc,1,__ATOMIC_ACQ_REL)==1)_xtc_dealloc(o);}
/* The inline retain is not a call: every register may be live across it. Its
   stub calls here with the pointer in rax, and this keeps every caller-saved
   register (System V: rax-r11 but rbx/rbp, and xmm0-xmm15; win64's are a
   subset) around the C retain. At entry rsp is 8 mod 16; nine pushes make it 0
   again. win64 passes the pointer in rcx, under 32 bytes of shadow space. */
#ifdef XT_WIN64
#define XT_RTR_CALL "sub rsp, 32\n mov rcx, rax\n call _xtc_retain_tagged\n add rsp, 32\n"
#else
#define XT_RTR_CALL "mov rdi, rax\n call _xtc_retain_tagged\n"
#endif
__attribute__((naked)) void _xtc_retain_tagged_regs(void){
    __asm__ volatile(
        "push rax\n push rcx\n push rdx\n push rsi\n push rdi\n push r8\n push r9\n push r10\n push r11\n"
        "sub rsp, 256\n"
        "movdqu xmmword ptr [rsp+0], xmm0\n"
        "movdqu xmmword ptr [rsp+16], xmm1\n"
        "movdqu xmmword ptr [rsp+32], xmm2\n"
        "movdqu xmmword ptr [rsp+48], xmm3\n"
        "movdqu xmmword ptr [rsp+64], xmm4\n"
        "movdqu xmmword ptr [rsp+80], xmm5\n"
        "movdqu xmmword ptr [rsp+96], xmm6\n"
        "movdqu xmmword ptr [rsp+112], xmm7\n"
        "movdqu xmmword ptr [rsp+128], xmm8\n"
        "movdqu xmmword ptr [rsp+144], xmm9\n"
        "movdqu xmmword ptr [rsp+160], xmm10\n"
        "movdqu xmmword ptr [rsp+176], xmm11\n"
        "movdqu xmmword ptr [rsp+192], xmm12\n"
        "movdqu xmmword ptr [rsp+208], xmm13\n"
        "movdqu xmmword ptr [rsp+224], xmm14\n"
        "movdqu xmmword ptr [rsp+240], xmm15\n"
        XT_RTR_CALL
        "movdqu xmm0, xmmword ptr [rsp+0]\n"
        "movdqu xmm1, xmmword ptr [rsp+16]\n"
        "movdqu xmm2, xmmword ptr [rsp+32]\n"
        "movdqu xmm3, xmmword ptr [rsp+48]\n"
        "movdqu xmm4, xmmword ptr [rsp+64]\n"
        "movdqu xmm5, xmmword ptr [rsp+80]\n"
        "movdqu xmm6, xmmword ptr [rsp+96]\n"
        "movdqu xmm7, xmmword ptr [rsp+112]\n"
        "movdqu xmm8, xmmword ptr [rsp+128]\n"
        "movdqu xmm9, xmmword ptr [rsp+144]\n"
        "movdqu xmm10, xmmword ptr [rsp+160]\n"
        "movdqu xmm11, xmmword ptr [rsp+176]\n"
        "movdqu xmm12, xmmword ptr [rsp+192]\n"
        "movdqu xmm13, xmmword ptr [rsp+208]\n"
        "movdqu xmm14, xmmword ptr [rsp+224]\n"
        "movdqu xmm15, xmmword ptr [rsp+240]\n"
        "add rsp, 256\n"
        "pop r11\n pop r10\n pop r9\n pop r8\n pop rdi\n pop rsi\n pop rdx\n pop rcx\n pop rax\n ret\n");}
int xt_cf_keep(void* o); /* -fcheck-freed (#2000), at the end of the file */
void _xtc_dealloc(void* o)
    {
    uint32_t m0 = XT_MAGIC_AT(o);
    if (XT_IS_OBJ(m0))
        {
        if (m0 == XT_MAGIC_OBJW)
            _xtc_weak_zero_for(o);
        void (*d)(void*) = (*(void (***)(void*))o)[XT_VT_DEALLOC];
        if (d)
            {
            *(XT_RC_T*)((uint8_t*)o - XT_RC_BYTES) = XT_RC_DYING;
            d(o);
            }
        if (xt_cf_keep(o))
            return;
        _xt_free((uint8_t*)o - XT_OBJ_HDR);
        return;
        }
    _xtc_weak_zero_for(o);
    xt_btab_forget((uint8_t*)o);
    uint8_t* base = (uint8_t*)o - XT_HDR;
    uint64_t stride = *(uint64_t*)(base + XT_STRIDE_OFF);
    uint64_t count = *(uint64_t*)(base + XT_COUNT_OFF);
    void (*d)(void*) = *(void (**)(void*))(base + XT_DEALLOC_OFF);
    /* A page-aligned block holds numbers, never objects, so its dealloc slot
       is free for a ONCE hook: a GPU runtime that pinned the block for its
       copies (ParCuda.pinned) stores the unpin there, and it is called once
       with the payload before the block goes. The block's header is not its
       allocator base either (see _xtc_alloc_aligned). */
    if (*(uint32_t*)(base + XT_MAGIC_OFF) == XT_MAGIC_ALIGNED)
        {
        if (d)
            d(o);
        /* Only a block on a page can be in the registry (a cache-line block
           of _xtc_alloc_line never is): the others skip the lock and search. */
        if (((uint64_t)o & (XT_PAGE - 1)) == 0)
            {
            _xtc_simd_unwatch(o);
            if (_xtc_simd_free_hook)
                {
                int64_t s = _xtc_simd_span(o);
                if (s > 0)
                    _xtc_simd_free_hook(o, (unsigned long)s);
                }
            xt_simd_unreg((uint8_t*)o);
            }
#ifdef XT_WIN64
        if (*(uint64_t*)(base - 8) & 1)
            {
            xt_twin_free((uint8_t*)(*(uint64_t*)(base - 8) & ~1ULL));
            return;
            }
#endif
        _xt_free(*(void**)(base - 8));
        return;
        }
    if (d)
        {
        // Mark the refcount as "in teardown" so a release inside the destructor
        // cannot re-enter this path.
        *(XT_RC_T*)((uint8_t*)o - XT_RC_BYTES) = XT_RC_DYING;
        for (uint64_t i = 0; i < count; i++)
            d((uint8_t*)o + i * stride);
        }
    if (xt_arena_owner(base) == base)   /* a class array (#636 3b) */
        {
        xt_arena_free(base);
        return;
        }
    _xt_free(base);
    }

#define _XT_WH(o) (*(void***)((uint8_t*)(o) - (XT_HDR - XT_WEAKH_OFF)))
// The intrusive list is the one piece of runtime state two threads can splice
// at once (private:docs/Design/threading.md §4.4), so every operation runs under the
// runtime lock. xt_weak_unreg is the unlocked body, so register can unlink and
// relink without dropping the lock in between.
static void xt_weak_unreg(void** slot)
    {
    void*** pp = (void***)slot[-2];
    if (!pp)
        return;
    /* Back-pointer invariant: *pprev == slot for a validly-linked slot. Stale
       union bytes can leave a non-null but bogus pprev; writing through it
       faults (bug 176). Verify before unlinking. */
    if (*pp != slot)
        {
        slot[-2] = 0;
        slot[-1] = 0;
        return;
        }
    void** nx = (void**)slot[-1];
    *pp = nx;
    if (nx)
        nx[-2] = (void*)pp;
    slot[-2] = 0;
    slot[-1] = 0;
    }
void _xtc_weak_unregister(void** slot)
    {
    _xt_rt_lock();
    xt_weak_unreg(slot);
    _xt_rt_unlock();
    }
/* An instance's weak-list head: a cell of its own (slot[-2] points at it, so
   it must not move when the table grows), found through an open-addressed
   table keyed by the object's address. Only objects a weak reference has
   pointed at are in it; all of it runs under the runtime lock. As rt.c. */
typedef struct
    {
    void* obj;
    void*** cell;
    } xt_wtab_e;
static xt_wtab_e* xt_wtab;
static uint64_t xt_wtab_cap, xt_wtab_n, xt_wtab_used;
#define XT_WTAB_DEAD ((void*)1)
static uint64_t xt_wtab_h(void* o)
    {
    uint64_t x = (uint64_t)o >> 3;
    x ^= x >> 17;
    x *= 0xed5ad4bbULL;
    x ^= x >> 11;
    return x;
    }
static xt_wtab_e* xt_wtab_find(void* o)
    {
    if (!xt_wtab_cap)
        return 0;
    uint64_t i = xt_wtab_h(o) & (xt_wtab_cap - 1);
    for (;;)
        {
        xt_wtab_e* e = &xt_wtab[i];
        if (e->obj == o)
            return e;
        if (!e->obj)
            return 0;
        i = (i + 1) & (xt_wtab_cap - 1);
        }
    }
static void xt_wtab_put(void* o, void*** cell);
static void xt_wtab_grow(void)
    {
    uint64_t oc = xt_wtab_cap;
    xt_wtab_e* old = xt_wtab;
    xt_wtab_cap = oc ? oc * 2 : 64;
    while (xt_wtab_n * 2 >= xt_wtab_cap)
        xt_wtab_cap *= 2;
    xt_wtab = (xt_wtab_e*)_xt_calloc(xt_wtab_cap * sizeof(xt_wtab_e));
    xt_wtab_n = 0;
    xt_wtab_used = 0;
    for (uint64_t i = 0; i < oc; i++)
        if (old[i].obj && old[i].obj != XT_WTAB_DEAD)
            xt_wtab_put(old[i].obj, old[i].cell);
    if (old)
        _xt_free(old);
    }
static void xt_wtab_put(void* o, void*** cell)
    {
    if ((xt_wtab_used + 1) * 2 > xt_wtab_cap)
        xt_wtab_grow();
    uint64_t i = xt_wtab_h(o) & (xt_wtab_cap - 1);
    while (xt_wtab[i].obj && xt_wtab[i].obj != XT_WTAB_DEAD)
        i = (i + 1) & (xt_wtab_cap - 1);
    if (!xt_wtab[i].obj)
        xt_wtab_used++;
    xt_wtab[i].obj = o;
    xt_wtab[i].cell = cell;
    xt_wtab_n++;
    }
/* Head cells from a free list carved from blocks of 512 (no allocation of
   its own per weakly referenced object). A free cell's word links the list.
   Under the lock. As rt.c. */
static void** xt_wcell_free;
static void*** xt_wcell_get(void)
    {
    if (!xt_wcell_free)
        {
        void** blk = (void**)_xt_calloc(512 * sizeof(void*));
        for (int i = 0; i < 511; i++)
            blk[i] = (void*)&blk[i + 1];
        blk[511] = 0;
        xt_wcell_free = blk;
        }
    void** c = xt_wcell_free;
    xt_wcell_free = (void**)*c;
    *c = 0;
    return (void***)c;
    }
static void xt_wcell_put(void*** c)
    {
    *(void**)c = (void*)xt_wcell_free;
    xt_wcell_free = (void**)c;
    }
/* The address of obj's weak-list head, or 0 when obj is not a block weak
   references can name. Under the lock. */
static void*** xt_weak_head(void* obj, int make)
    {
    uint32_t m = XT_MAGIC_AT(obj);
    if (m == 0x58544F42U)
        return (void***)&_XT_WH(obj);
    if (!XT_IS_OBJ(m))
        return 0;
    xt_wtab_e* e = m == XT_MAGIC_OBJW ? xt_wtab_find(obj) : 0;
    if (e)
        return e->cell;
    if (!make)
        return 0;
    void*** cell = xt_wcell_get();
    xt_wtab_put(obj, cell);
    XT_MAGIC_AT(obj) = XT_MAGIC_OBJW;
    return cell;
    }
/* An instance held inside another (a class-typed field held by value) or an
   element of an array of instances has an 8-byte header of its own that
   FORWARDS to its owner (#636): the distance back to the owner in bytes (u32
   at -8) and, where the count is, 0xC000C000. Any count from 0xC0000000 up is
   a forward, so the inline paths that add or subtract first can move it by a
   few while threads race, and the distance is apart from it. As rt.c. */
#define XT_RC_FWD 0xC000C000U
#define XT_RC_IS_FWD(c) (((c) >> 30) == 3U)
static uint8_t* xt_fwd_owner(uint8_t* p)
    {
    for (int i = 0; i < 256; i++)
        {
        uint32_t c = __atomic_load_n((uint32_t*)(p - XT_RC_BYTES), __ATOMIC_RELAXED);
        if (!XT_RC_IS_FWD(c))
            return p;
        p -= *(uint32_t*)(p - 8);
        }
    return p;
    }
void _xtc_fwd_init(void* p, void* owner)
    {
    uint8_t* q = (uint8_t*)p;
    *(uint32_t*)(q - 8) = (uint32_t)(q - (uint8_t*)owner);
    *(uint32_t*)(q - 4) = XT_RC_FWD;
    }
void _xtc_fwd_init_n(void* first, uint64_t count, uint64_t stride, void* owner)
    {
    for (uint64_t i = 0; i < count; i++)
        _xtc_fwd_init((uint8_t*)first + i * stride, owner);
    }
void _xtc_retain_fwd(void* p)
    {
    uint32_t* rc = (uint32_t*)(xt_fwd_owner((uint8_t*)p) - XT_RC_BYTES);
    if (__atomic_load_n(rc, __ATOMIC_RELAXED) == 0)
        return;   /* dying: as the inline retain */
    __atomic_fetch_add(rc, 1, __ATOMIC_RELEASE);
    }
void _xtc_release_fwd(void* p)
    {
    uint8_t* o = xt_fwd_owner((uint8_t*)p);
    uint32_t* rc = (uint32_t*)(o - XT_RC_BYTES);
    if (__atomic_load_n(rc, __ATOMIC_RELAXED) == 0)
        return;
    if (__atomic_fetch_sub(rc, 1, __ATOMIC_ACQ_REL) == 1)
        _xtc_dealloc(o);
    }
void _xtc_weak_register(void** slot, void* obj)
    {
    if (obj && xt_arena_owner(obj) && xt_arena_owner(obj) + XT_HDR != (uint8_t*)obj)
        obj = xt_tagged_payload(obj);   /* an element of an array of instances: its array's list (#636 3b) */
    if (obj && (uint64_t)obj >= 0x10000 && XT_RC_IS_FWD(*(uint32_t*)((uint8_t*)obj - XT_RC_BYTES)))
        obj = xt_fwd_owner((uint8_t*)obj);   /* an inner instance: its owner's list (#636) */
    _xt_rt_lock();
    xt_weak_unreg(slot);
    void*** hd = obj ? xt_weak_head(obj, 1) : 0;
    if (!hd)
        {
        _xt_rt_unlock();
        return;
        }
    void** nx = *hd;
    slot[-2] = (void*)hd;
    slot[-1] = (void*)nx;
    if (nx)
        nx[-2] = (void*)&slot[-1];
    *hd = slot;
    _xt_rt_unlock();
    }
void* _xtc_weak_load(void** slot)
    {
    return *slot;
    }
void _xtc_weak_zero_for(void* obj)
    {
    if (!obj)
        return;
    _xt_rt_lock();
    /* An instance's entry is found once and taken out as its slots are
       zeroed. As rt.c. */
    uint32_t m = XT_MAGIC_AT(obj);
    void*** hd = 0;
    xt_wtab_e* e = 0;
    if (m == XT_MAGIC_OBJW)
        {
        e = xt_wtab_find(obj);
        if (e)
            {
            hd = e->cell;
            e->obj = XT_WTAB_DEAD;
            e->cell = 0;
            xt_wtab_n--;
            }
        }
    else if (m == 0x58544F42U)
        hd = (void***)&_XT_WH(obj);
    if (hd)
        {
        void** s = *hd;
        while (s)
            {
            void** nx = (void**)s[-1];
            *s = 0;
            s[-2] = 0;
            s[-1] = 0;
            s = nx;
            }
        *hd = 0;
        if (e)
            xt_wcell_put(hd);
        }
    _xt_rt_unlock();
    }

// ── console: nothing here ──
// rt.c defines _putc and the _xtc_p* float printers because the macOS/arm9 paths
// need them. On x86-64 the xtc standard library provides both itself — Stdio.xc
// has its own _putc and does float formatting in emitFloat — so defining them
// here would be a duplicate symbol, which the linker now rejects outright rather
// than silently letting one win.

// ───────────────────────────── PRNG ─────────────────────────────
// The xtc libraries call srandom/random directly (they are declared as libc in
// Math.xc). With no libc we supply them: a 64-bit xorshift, masked to the
// 31-bit range POSIX random() promises so callers' modulo arithmetic behaves.
static uint64_t xt_rand_state = 1;
void srandom(uint32_t seed)
    {
    xt_rand_state = seed ? (uint64_t)seed : 1UL;
    }
long random(void)
    {
    uint64_t x = xt_rand_state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    xt_rand_state = x;
    return (long)((x >> 17) & 0x7FFFFFFFUL);
    }
void _xt_srand(uint32_t seed)
    {
    srandom(seed);
    }
uint32_t _xt_rand_u32(void)
    {
    return ((uint32_t)random() << 16) ^ (uint32_t)random();
    }
float _xt_rand_f(void)
    {
    return 0.5f + ((float)random() / 2147483648.0f) * 0.5f;
    }
double _xt_rand_d(void)
    {
    return 0.5 + ((double)random() / 2147483648.0) * 0.5;
    }

// ───────────────────────────── clock ─────────────────────────────
static double xt_clk_origin;
void _xt_clk_reset(void)
    {
    xt_clk_origin = xt_now_secs();
    }
uint32_t _xt_clk_ticks(void)
    {
    return (uint32_t)((xt_now_secs() - xt_clk_origin) * 1.0e6);
    }
void _xt_clk_delay(uint32_t jiffies)
    {
    xt_os_sleep_ns((uint64_t)((double)jiffies / 60.0 * 1.0e9));
    }

// ───────────────────────────── banks ─────────────────────────────
static void* xt_bank_regions[3][256];
void* _xtc_bank(uint8_t type, uint8_t idx)
    {
    if (type > 1)
        return 0;
    if (!xt_bank_regions[type][idx])
        xt_bank_regions[type][idx] = _xt_calloc(12288);
    return xt_bank_regions[type][idx];
    }

// ─────────────────────────── threading ───────────────────────────
// private:docs/Design/threading.md Phase 2, for the two freestanding x86-64 targets.
// Same `_xt_*` contract the macOS runtime implements over pthreads
// (support/arm64/runtime/xt-threads.c) — the xtc library classes in
// support/generic/lib/ are identical on every host; only these bodies differ.
//
// Windows gets it nearly free: kernel32 exports threads, SRW locks, condition
// variables, semaphores and TLS. Linux here has no libc at all, so a thread is
// a raw `clone` (the stub in sys-linux.s) and everything that blocks is a futex.

// A retain/release, an allocator push/pop, and the weak list are all shared
// mutable state once a second thread exists. `_xt_threads_active` gates the
// runtime's own locking so a single-threaded program pays a predictable
// load-and-branch instead of a lock.
int _xt_threads_active = 0;
int32_t _xt_threads_multi(void)
    {
    return (int32_t)_xt_threads_active;
    }

// The runtime lock is a test-and-set spinlock rather than an OS mutex: the
// regions it covers are a handful of instructions (a free-list push, a
// list splice), so a blocking primitive would cost more than the wait.
static volatile int xt_rt_spin = 0;
static void xt_spin_lock(volatile int* l)
    {
    while (__atomic_exchange_n(l, 1, __ATOMIC_ACQUIRE))
        {
        while (__atomic_load_n(l, __ATOMIC_RELAXED))
            {
            }
        }
    }
static void xt_spin_unlock(volatile int* l)
    {
    __atomic_store_n(l, 0, __ATOMIC_RELEASE);
    }
void _xt_rt_lock(void)
    {
    if (_xt_threads_active)
        xt_spin_lock(&xt_rt_spin);
    }
void _xt_rt_unlock(void)
    {
    if (_xt_threads_active)
        xt_spin_unlock(&xt_rt_spin);
    }

static volatile int xt_alloc_spin = 0;
void _xt_alloc_lock(void)
    {
    if (_xt_threads_active)
        xt_spin_lock(&xt_alloc_spin);
    }
void _xt_alloc_unlock(void)
    {
    if (_xt_threads_active)
        xt_spin_unlock(&xt_alloc_spin);
    }

#ifdef XT_WIN64
// ── Windows: kernel32 does all of it ──
extern void* CreateThread(void* sa, uint64_t stack, void* start, void* param,
                          uint32_t flags, uint32_t* tid);
extern uint32_t WaitForSingleObject(void* h, uint32_t ms);
extern int CloseHandle(void* h);
extern uint32_t GetCurrentThreadId(void);
extern void GetSystemInfo(void* si);
extern void InitializeSRWLock(void** lock);
extern void AcquireSRWLockExclusive(void** lock);
extern void ReleaseSRWLockExclusive(void** lock);
extern uint8_t TryAcquireSRWLockExclusive(void** lock);
extern void InitializeConditionVariable(void** cv);
extern int SleepConditionVariableSRW(void** cv, void** lock, uint32_t ms, uint32_t flags);
extern void WakeConditionVariable(void** cv);
extern void WakeAllConditionVariable(void** cv);
extern void* CreateSemaphoreA(void* sa, long initial, long maximum, const char* name);
extern int ReleaseSemaphore(void* h, long release, long* prev);
extern uint32_t TlsAlloc(void);
extern void* TlsGetValue(uint32_t idx);
extern int TlsSetValue(uint32_t idx, void* v);
extern void SwitchToThread(void);

void _xt_thread_exiting(void);
typedef struct
    {
    void* code;
    void* recv;
    } xt_start_t;

// CreateThread's start routine takes one pointer and returns a DWORD; the
// bound-method ABI is `code(recv)`, so this is the whole adaptation.
static uint32_t xt_thread_entry(void* p)
    {
    xt_start_t s = *(xt_start_t*)p;
    _xt_free(p);
    if (s.code)
        ((void (*)(void*))s.code)(s.recv);
    _xt_thread_exiting(); // per-thread teardown (xt-thread-exit.c)
    return 0;
    }

void* _xt_thread_create(void* code, void* recv)
    {
    if (!code)
        return 0;
#ifndef XT_WIN64
        // musl guards its allocator (and stdio, and every other lock) with
        // libc.need_locks, which only ITS pthread_create sets — our threads are a
        // raw clone, so without this the first two concurrent callocs race
        // mallocng's metadata and die in __malloc_allzerop. Set the whole
        // "threads exist" cluster before the first clone: threaded (byte 1),
        // need_locks (byte 3), threads_minus_1 (bytes 4..8). Never cleared — a
        // process that has threaded once stays locked, which is the safe side.
        {
        char* lc = _xt_libc_addr();
        lc[1] = 1;
        *(volatile signed char*)(lc + 3) = 1;
        *(int*)(lc + 4) = 1;
        }
#endif
    _xt_threads_active = 1;
    xt_start_t* s = (xt_start_t*)_xt_calloc(sizeof *s);
    if (!s)
        return 0;
    s->code = code;
    s->recv = recv;
    void* h = CreateThread(0, 0, (void*)xt_thread_entry, s, 0, 0);
    if (!h)
        {
        _xt_free(s);
        return 0;
        }
    return h;
    }
int32_t _xt_thread_join(void* h)
    {
    if (!h)
        return -1;
    WaitForSingleObject(h, 0xFFFFFFFFu); // INFINITE
    CloseHandle(h);
    return 0;
    }
void _xt_thread_detach(void* h)
    {
    if (h)
        CloseHandle(h);
    }
void _xt_thread_yield(void)
    {
    SwitchToThread();
    }
void _xt_thread_sleep_ms(uint32_t ms)
    {
    Sleep(ms);
    }
uint32_t _xt_thread_self_id(void)
    {
    return GetCurrentThreadId();
    }
int32_t _xt_thread_cpu_count(void)
    {
    // SYSTEM_INFO's dwNumberOfProcessors sits at offset 32 in the 64-bit
    // layout; the struct is 48 bytes. Reading the one field we want out of a
    // byte buffer avoids declaring the whole thing.
    uint8_t si[64];
    for (int i = 0; i < 64; i++)
        si[i] = 0;
    GetSystemInfo(si);
    uint32_t n = *(uint32_t*)(si + 32);
    return n ? (int32_t)n : 1;
    }

// SRWLock and CONDITION_VARIABLE are each one pointer-sized word, initialised
// by their Initialize* call — no destroy exists, so free is just a free.
void* _xt_mutex_new(void)
    {
    void** m = (void**)_xt_calloc(sizeof(void*));
    if (m)
        InitializeSRWLock(m);
    return m;
    }
void _xt_mutex_free(void* m)
    {
    _xt_free(m);
    }
void _xt_mutex_lock(void* m)
    {
    if (m)
        AcquireSRWLockExclusive((void**)m);
    }
void _xt_mutex_unlock(void* m)
    {
    if (m)
        ReleaseSRWLockExclusive((void**)m);
    }
int32_t _xt_mutex_trylock(void* m)
    {
    return m && TryAcquireSRWLockExclusive((void**)m) ? 1 : 0;
    }

void* _xt_cond_new(void)
    {
    void** c = (void**)_xt_calloc(sizeof(void*));
    if (c)
        InitializeConditionVariable(c);
    return c;
    }
void _xt_cond_free(void* c)
    {
    _xt_free(c);
    }
void _xt_cond_wait(void* c, void* m)
    {
    if (c && m)
        SleepConditionVariableSRW((void**)c, (void**)m, 0xFFFFFFFFu, 0);
    }
void _xt_cond_signal(void* c)
    {
    if (c)
        WakeConditionVariable((void**)c);
    }
void _xt_cond_broadcast(void* c)
    {
    if (c)
        WakeAllConditionVariable((void**)c);
    }

void* _xt_sem_new(int32_t initial)
    {
    return CreateSemaphoreA(0, initial < 0 ? 0 : initial, 0x7FFFFFFF, 0);
    }
void _xt_sem_free(void* s)
    {
    if (s)
        CloseHandle(s);
    }
void _xt_sem_wait(void* s)
    {
    if (s)
        WaitForSingleObject(s, 0xFFFFFFFFu);
    }
void _xt_sem_post(void* s)
    {
    if (s)
        ReleaseSemaphore(s, 1, 0);
    }
int32_t _xt_sem_trywait(void* s)
    {
    return s && WaitForSingleObject(s, 0) == 0 ? 1 : 0; // WAIT_OBJECT_0
    }

uint32_t _xt_tls_new(void)
    {
    return TlsAlloc();
    }
void _xt_tls_set(uint32_t k, void* v)
    {
    TlsSetValue(k, v);
    }
void* _xt_tls_get(uint32_t k)
    {
    return TlsGetValue(k);
    }

#elif defined(XT_GLIBC)
// ── glibc: pthreads, as support/generic/runtime/xt-threads.c does on macOS ──
// glibc's own threads, so its malloc, stdio and every C library in the process
// (GTK's included) see a thread they know about. The objects are opaque blocks
// of glibc's x86-64 sizes (pthread_mutex_t 40, pthread_cond_t 48, pthread_t 8),
// 8-aligned, because this file includes no headers.
typedef struct { uint64_t w[5]; } xt_pmutex_t;
typedef struct { uint64_t w[6]; } xt_pcond_t;
extern int pthread_create(uint64_t* t, const void* attr, void* (*fn)(void*), void* arg);
extern int pthread_join(uint64_t t, void** ret);
extern int pthread_detach(uint64_t t);
extern uint64_t pthread_self(void);
extern int pthread_mutex_init(xt_pmutex_t* m, const void* attr);
extern int pthread_mutex_destroy(xt_pmutex_t* m);
extern int pthread_mutex_lock(xt_pmutex_t* m);
extern int pthread_mutex_unlock(xt_pmutex_t* m);
extern int pthread_mutex_trylock(xt_pmutex_t* m);
extern int pthread_cond_init(xt_pcond_t* c, const void* attr);
extern int pthread_cond_destroy(xt_pcond_t* c);
extern int pthread_cond_wait(xt_pcond_t* c, xt_pmutex_t* m);
extern int pthread_cond_signal(xt_pcond_t* c);
extern int pthread_cond_broadcast(xt_pcond_t* c);
extern int pthread_key_create(uint32_t* k, void (*dtor)(void*));
extern int pthread_setspecific(uint32_t k, const void* v);
extern void* pthread_getspecific(uint32_t k);
extern int sched_yield(void);
extern long sysconf(int name);

typedef struct { void* code; void* recv; } xt_gstart_t;

void _xt_thread_exiting(void);
static void* xt_gthread_entry(void* p)
    {
    xt_gstart_t s = *(xt_gstart_t*)p;
    free(p);
    if (s.code)
        ((void (*)(void*))s.code)(s.recv);
    _xt_thread_exiting();
    return 0;
    }

void* _xt_thread_create(void* code, void* recv)
    {
    if (!code)
        return 0;
    // The runtime's spin locks switch on here, before a second thread exists.
    _xt_threads_active = 1;
    xt_gstart_t* s = (xt_gstart_t*)malloc(sizeof *s);
    uint64_t* h = (uint64_t*)malloc(sizeof *h);
    if (!s || !h)
        {
        free(s);
        free(h);
        return 0;
        }
    s->code = code;
    s->recv = recv;
    if (pthread_create(h, 0, xt_gthread_entry, s) != 0)
        {
        free(s);
        free(h);
        return 0;
        }
    return h;
    }
// Join frees the handle; the library class clears it, so a second join is -1.
int32_t _xt_thread_join(void* h)
    {
    if (!h)
        return -1;
    void* ret = 0;
    int rc = pthread_join(*(uint64_t*)h, &ret);
    free(h);
    return rc == 0 ? 0 : -1;
    }
void _xt_thread_detach(void* h)
    {
    if (!h)
        return;
    pthread_detach(*(uint64_t*)h);
    free(h);
    }
void _xt_thread_yield(void)
    {
    sched_yield();
    }
void _xt_thread_sleep_ms(uint32_t ms)
    {
    xt_os_sleep_ns((uint64_t)ms * 1000000ULL);
    }
uint32_t _xt_thread_self_id(void)
    {
    uint64_t t = pthread_self();
    return (uint32_t)((t >> 4) ^ (t >> 32));
    }
int32_t _xt_thread_cpu_count(void)
    {
    long n = sysconf(84 /* _SC_NPROCESSORS_ONLN */);
    return n > 0 ? (int32_t)n : 1;
    }

void* _xt_mutex_new(void)
    {
    xt_pmutex_t* m = (xt_pmutex_t*)malloc(sizeof *m);
    if (m && pthread_mutex_init(m, 0) != 0)
        {
        free(m);
        return 0;
        }
    return m;
    }
void _xt_mutex_free(void* m)
    {
    if (!m)
        return;
    pthread_mutex_destroy((xt_pmutex_t*)m);
    free(m);
    }
void _xt_mutex_lock(void* m)
    {
    if (m)
        pthread_mutex_lock((xt_pmutex_t*)m);
    }
void _xt_mutex_unlock(void* m)
    {
    if (m)
        pthread_mutex_unlock((xt_pmutex_t*)m);
    }
int32_t _xt_mutex_trylock(void* m)
    {
    return m && pthread_mutex_trylock((xt_pmutex_t*)m) == 0 ? 1 : 0;
    }

void* _xt_cond_new(void)
    {
    xt_pcond_t* c = (xt_pcond_t*)malloc(sizeof *c);
    if (c && pthread_cond_init(c, 0) != 0)
        {
        free(c);
        return 0;
        }
    return c;
    }
void _xt_cond_free(void* c)
    {
    if (!c)
        return;
    pthread_cond_destroy((xt_pcond_t*)c);
    free(c);
    }
void _xt_cond_wait(void* c, void* m)
    {
    if (c && m)
        pthread_cond_wait((xt_pcond_t*)c, (xt_pmutex_t*)m);
    }
void _xt_cond_signal(void* c)
    {
    if (c)
        pthread_cond_signal((xt_pcond_t*)c);
    }
void _xt_cond_broadcast(void* c)
    {
    if (c)
        pthread_cond_broadcast((xt_pcond_t*)c);
    }

// A counting semaphore over mutex + cond, the same as xt-threads.c.
typedef struct { xt_pmutex_t m; xt_pcond_t c; int32_t count; } xt_gsem_t;
void* _xt_sem_new(int32_t initial)
    {
    xt_gsem_t* s = (xt_gsem_t*)malloc(sizeof *s);
    if (!s)
        return 0;
    pthread_mutex_init(&s->m, 0);
    pthread_cond_init(&s->c, 0);
    s->count = initial < 0 ? 0 : initial;
    return s;
    }
void _xt_sem_free(void* p)
    {
    if (!p)
        return;
    xt_gsem_t* s = (xt_gsem_t*)p;
    pthread_cond_destroy(&s->c);
    pthread_mutex_destroy(&s->m);
    free(s);
    }
void _xt_sem_wait(void* p)
    {
    if (!p)
        return;
    xt_gsem_t* s = (xt_gsem_t*)p;
    pthread_mutex_lock(&s->m);
    while (s->count <= 0)
        pthread_cond_wait(&s->c, &s->m);
    s->count--;
    pthread_mutex_unlock(&s->m);
    }
int32_t _xt_sem_trywait(void* p)
    {
    if (!p)
        return 0;
    xt_gsem_t* s = (xt_gsem_t*)p;
    int32_t got = 0;
    pthread_mutex_lock(&s->m);
    if (s->count > 0)
        {
        s->count--;
        got = 1;
        }
    pthread_mutex_unlock(&s->m);
    return got;
    }
void _xt_sem_post(void* p)
    {
    if (!p)
        return;
    xt_gsem_t* s = (xt_gsem_t*)p;
    pthread_mutex_lock(&s->m);
    s->count++;
    pthread_cond_signal(&s->c);
    pthread_mutex_unlock(&s->m);
    }

uint32_t _xt_tls_new(void)
    {
    uint32_t k;
    return pthread_key_create(&k, 0) == 0 ? k : 0xFFFFFFFFu;
    }
void _xt_tls_set(uint32_t key, void* v)
    {
    if (key != 0xFFFFFFFFu)
        pthread_setspecific(key, v);
    }
void* _xt_tls_get(uint32_t key)
    {
    return key == 0xFFFFFFFFu ? 0 : pthread_getspecific(key);
    }

#else
// ── Linux: clone + futex, and nothing else ──
extern long _sys_futex(void* uaddr, long op, long val, const void* timeout,
                       void* uaddr2, long val3);
extern long _sys_gettid(void);
extern long _sys_sched_yield(void);
extern long _sys_sched_getaffinity(long pid, uint64_t setsize, void* mask);
extern long _sys_munmap(void* addr, uint64_t len);
// (stack_top, flags, ctid, entry, arg) → tid, or -errno. See sys-linux.s.
extern long _sys_clone_thread(void* stack_top, long flags, void* ctid,
                              void* entry, void* arg, void* tls);
extern long _sys_arch_prctl(long code, void* addr);
extern void* _xt_tcb_get(void); // sys-linux.s: `mov rax, fs:[0]`

#define XT_FUTEX_WAIT 0 // FUTEX_WAIT | FUTEX_PRIVATE_FLAG is 128|0; the
#define XT_FUTEX_WAKE 1 // shared (non-private) ops work across processes
                        // too, and cost nothing extra here.
static void xt_futex_wait(volatile int* addr, int expect)
    {
    _sys_futex((void*)addr, XT_FUTEX_WAIT, expect, 0, 0, 0);
    }
static void xt_futex_wake(volatile int* addr, int n)
    {
    _sys_futex((void*)addr, XT_FUTEX_WAKE, n, 0, 0, 0);
    }

// CLONE_VM|FS|FILES|SIGHAND|THREAD|SYSVSEM|PARENT_SETTID|CHILD_CLEARTID.
// The last two are the pair that makes join possible without a libc:
// PARENT_SETTID writes the new tid into our word before clone returns, and
// CHILD_CLEARTID zeroes that same word and futex-wakes it when the thread
// dies. So joining is "wait until that word reads zero" — and with only
// CHILD_CLEARTID the word starts at zero, so join returns immediately and the
// thread's work is silently unfinished.
// …plus CLONE_SETTLS, which is what gives each thread its own context block
// (see _xt_tls_get). The kernel points `fs` at it before the child's first
// instruction, so a thread-local read is a load rather than a lookup.
#define XT_CLONE_FLAGS 0x3D0F00L
#define XT_STACK_BYTES (1024UL * 1024UL)

// One handle per spawned thread: the tid word the kernel clears, plus the
// stack to reclaim. Kept in the thread's OWN stack mapping would be neater,
// but then join could not read it after the mapping went away.
typedef struct xt_thread_s
    {
    volatile int tid; // kernel zeroes + futex-wakes this on exit
    void* stack;
    uint64_t stackBytes;
    struct xt_thread_s* next; // reap list; see xt_reap_sweep
    void* tcb;                // this thread's context block
    } xt_thread_t;

// ── the per-thread context block ─────────────────────────────────────────
// One pointer-sized slot per key, plus a self-pointer at offset 0 because that
// is where the `fs` register points and reading `fs:[0]` is how a thread finds
// its own block. Allocated per thread at spawn and handed to the kernel through
// CLONE_SETTLS; the process's first thread gets one lazily, via arch_prctl.
//
// This replaces a (tid, key) table walked under a spinlock — which capped the
// program at 64 threads, cost a scan per access, and left a dead thread's row
// behind forever. A slot read is now one instruction.
#define XT_TLS_KEYS 62 // TCB is one 512-byte block: self + 62 slots
typedef struct
    {
    void* self;
    void* slots[XT_TLS_KEYS];
    } xt_tcb_t;
// musl compatibility: `fs` points at this block, and musl members reach their
// per-thread state through __pthread_self() == fs:[0] == the block itself —
// errno_val at byte 52, locale at byte 168 (struct pthread, musl 1.2.5,
// sizeof 200). Two consequences, both load-bearing:
//   * TLS keys START AT 25 (xt_tls_next_key below), so our slots begin at
//     byte 208 — past musl's struct — and neither side can scribble on the
//     other. Keys 0-24 are simply never handed out.
//   * every tcb must carry a non-null LOCALE pointer at byte 168, aimed at
//     __libc's global_locale (byte 56 of the crt's __libc block): musl's
//     __lctrans_cur dereferences it on the first strerror/gettext, which is
//     how a static libpq link found all of this.
#define XT_MUSL_LOCALE_OFF 168
#define XT_MUSL_TSD_OFF 128
#define XT_MUSL_TSD_BYTES 1024 // PTHREAD_KEYS_MAX (128) pointers
#define XT_TLS_FIRST_KEY 25
// crt-linux.s owns __libc and __xt_tls_hdr; they are reached through these
// GETTERS rather than extern data because the generated .s must stay free of
// @GOTPCREL data references — the in-house assembler path has no GOT for .s
// source, and `-fno-pic`'s `mov r, offset sym` is a mnemonic form it does not
// parse either. A call is the one shape that is clean under every model.
extern char* _xt_libc_addr(void);    // &__libc; global_locale at +56
extern char* _xt_tls_hdr_addr(void); // &__xt_tls_hdr; [0..8)=R then image
// `tsd` (byte 128) backs pthread_{set,get}specific — mimalloc registers a
// thread-exit key and faulted on the NULL array. Spawned threads carry the
// array right after the tcb (one allocation); the main thread's is a static
// in the crt. Key DESTRUCTORS never run here — our threads are raw clone,
// not pthreads — so a library's per-thread state leaks at thread exit; a
// bounded pool makes that a non-issue, unbounded churn would not.
static void xt_tcb_musl_init(void* tcb, void* tsd)
    {
    *(void**)((char*)tcb + XT_MUSL_LOCALE_OFF) = (void*)(_xt_libc_addr() + 56);
    *(void**)((char*)tcb + XT_MUSL_TSD_OFF) = tsd;
    }
// Static local-exec TLS (mimalloc's __thread heap pointer): the linker fills
// __xt_tls_hdr — [0..8) = R, the 16-aligned per-thread block size (<= 240,
// a link-time hard error above that), then R image bytes. The block sits at
// [%fs - R, %fs), so every tcb needs R initialised bytes BELOW it. The crt
// copies the image under _xt_main_tcb (a 240-byte pad precedes it, in
// rtgen-linux.s); these two do the same for spawned threads. 248 = the pad a
// tcb allocation reserves; _xt_calloc's blocks are 16-aligned + 8-byte
// header, so tcb = raw + 248 is always 16-aligned, and free recovers the
// raw pointer with plain subtraction.
static void* _xt_tcb_alloc(void)
    {
    uint8_t* raw = (uint8_t*)_xt_calloc(256 + sizeof(xt_tcb_t) + XT_MUSL_TSD_BYTES);
    if (!raw)
        return 0;
    uint8_t* tcb = raw + 256; // calloc is 16-aligned, so the tcb is too
    char* hdr = _xt_tls_hdr_addr();
    uint64_t r = *(uint64_t*)hdr;
    uint8_t* blk = tcb - r;
    for (uint64_t i = 0; i < r; i++)
        blk[i] = (uint8_t)hdr[8 + i];
    xt_tcb_musl_init(tcb, tcb + sizeof(xt_tcb_t)); // tsd rides the same block
    return tcb;
    }
static void _xt_tcb_free(void* tcb)
    {
    if (tcb)
        _xt_free((uint8_t*)tcb - 256);
    }
static void xt_reap_sweep(void);
void _xt_thread_exiting(void);
typedef struct
    {
    void* code;
    void* recv;
    } xt_start_t;

// The clone stub calls this with the starter block; it must never return
// normally — the stub exits the thread when it does.
static void xt_thread_entry(void* p)
    {
    xt_start_t s = *(xt_start_t*)p;
    _xt_free(p);
    if (s.code)
        ((void (*)(void*))s.code)(s.recv);
    // The reason this seam exists at all: threads here are a raw `clone`, so
    // there is no pthread key and no destructor list an allocator could hook.
    _xt_thread_exiting();
    }

void* _xt_thread_create(void* code, void* recv)
    {
    if (!code)
        return 0;
#ifndef XT_WIN64
        // musl guards its allocator (and stdio, and every other lock) with
        // libc.need_locks, which only ITS pthread_create sets — our threads are a
        // raw clone, so without this the first two concurrent callocs race
        // mallocng's metadata and die in __malloc_allzerop. Set the whole
        // "threads exist" cluster before the first clone: threaded (byte 1),
        // need_locks (byte 3), threads_minus_1 (bytes 4..8). Never cleared — a
        // process that has threaded once stays locked, which is the safe side.
        {
        char* lc = _xt_libc_addr();
        lc[1] = 1;
        *(volatile signed char*)(lc + 3) = 1;
        *(int*)(lc + 4) = 1;
        }
#endif
    if (_xt_threads_active)
        xt_reap_sweep(); // return any detached-and-finished stacks
    _xt_threads_active = 1;
    void* stack = xt_os_alloc(XT_STACK_BYTES);
    if (!stack)
        return 0;
    xt_thread_t* h = (xt_thread_t*)_xt_calloc(sizeof *h);
    if (!h)
        return 0;
    h->stack = stack;
    h->stackBytes = XT_STACK_BYTES;
    xt_start_t* s = (xt_start_t*)_xt_calloc(sizeof *s);
    if (!s)
        return 0;
    s->code = code;
    s->recv = recv;
    xt_tcb_t* tcb = (xt_tcb_t*)_xt_tcb_alloc();
    if (!tcb)
        {
        _xt_free(s);
        _xt_free(h);
        return 0;
        }
    tcb->self = tcb; // `fs:[0]` reads this
    h->tcb = tcb;
    uint8_t* top = (uint8_t*)stack + XT_STACK_BYTES;
    top -= (uint64_t)top & 15UL; // 16-byte aligned
    long tid = _sys_clone_thread(top, XT_CLONE_FLAGS, (void*)&h->tid,
                                 (void*)xt_thread_entry, s, tcb);
    if (tid < 0)
        {
        _xt_free(s);
        _xt_tcb_free(tcb);
        _xt_free(h);
        return 0;
        }
    return h;
    }

int32_t _xt_thread_join(void* p)
    {
    if (!p)
        return -1;
    xt_thread_t* h = (xt_thread_t*)p;
    // The kernel writes 0 to h->tid and wakes it when the thread exits. Re-read
    // under the loop: a wake can be spurious, and the exit may have happened
    // before we ever waited.
    for (;;)
        {
        int t = __atomic_load_n(&h->tid, __ATOMIC_ACQUIRE);
        if (t == 0)
            break;
        xt_futex_wait(&h->tid, t);
        }
    if (h->stack)
        _sys_munmap(h->stack, h->stackBytes);
    if (h->tcb)
        _xt_tcb_free(h->tcb);
    _xt_free(h);
    return 0;
    }

// ── the reaper ───────────────────────────────────────────────────────────
// A detached thread's stack cannot be unmapped by the thread itself (it is
// standing on it) and there is no libc here to hang a thread-exit hook on. So
// detach hands the stack to a reap list instead, and the list is swept from
// somewhere the thread is provably gone: `h->tid` is the word the kernel
// ZEROES and futex-wakes when the thread dies (CLONE_CHILD_CLEARTID), so a
// zero there means the stack is nobody's and can be returned.
//
// Swept on every create and on every detach, which is where the memory
// pressure is: a program that detaches N threads over its life holds at most
// the stacks of those still RUNNING, instead of all N. A program that never
// detaches never touches any of this.
static xt_thread_t* xt_reap_head; // singly linked through ->next
static volatile int xt_reap_spin;

static void xt_reap_sweep(void)
    {
    xt_spin_lock(&xt_reap_spin);
    xt_thread_t** pp = &xt_reap_head;
    while (*pp)
        {
        xt_thread_t* h = *pp;
        if (__atomic_load_n(&h->tid, __ATOMIC_ACQUIRE) == 0)
            {
            *pp = h->next; // thread is gone: reclaim
            if (h->stack)
                _sys_munmap(h->stack, h->stackBytes);
            if (h->tcb)
                _xt_tcb_free(h->tcb);
            _xt_free(h);
            }
        else
            {
            pp = &h->next; // still running: leave it
            }
        }
    xt_spin_unlock(&xt_reap_spin);
    }

void _xt_thread_detach(void* p)
    {
    if (!p)
        return;
    xt_thread_t* h = (xt_thread_t*)p;
    // Already dead? Then this is the cheap path and nothing needs listing.
    if (__atomic_load_n(&h->tid, __ATOMIC_ACQUIRE) == 0)
        {
        if (h->stack)
            _sys_munmap(h->stack, h->stackBytes);
        if (h->tcb)
            _xt_tcb_free(h->tcb);
        _xt_free(h);
        return;
        }
    xt_spin_lock(&xt_reap_spin);
    h->next = xt_reap_head;
    xt_reap_head = h;
    xt_spin_unlock(&xt_reap_spin);
    xt_reap_sweep();
    }

void _xt_thread_yield(void)
    {
    _sys_sched_yield();
    }
void _xt_thread_sleep_ms(uint32_t ms)
    {
    xt_os_sleep_ns((uint64_t)ms * 1000000ULL);
    }
uint32_t _xt_thread_self_id(void)
    {
    return (uint32_t)_sys_gettid();
    }
// How many CPUs this process may run on. sched_getaffinity gives the honest
// answer (the cgroup/taskset-restricted set, not the machine's core count) and
// is one syscall with no libc behind it. A failure falls back to 1 rather than
// to a guess — a wrong LARGE number would size a thread pool wrongly.
int32_t _xt_thread_cpu_count(void)
    {
    uint64_t mask[16]; // 1024 CPUs' worth
    for (int i = 0; i < 16; i++)
        mask[i] = 0;
    long n = _sys_sched_getaffinity(0, sizeof mask, mask);
    if (n <= 0)
        return 1;
    int32_t cpus = 0;
    for (uint64_t i = 0; i < (uint64_t)n / 8 && i < 16; i++)
        for (int b = 0; b < 64; b++)
            if (mask[i] & (1ULL << b))
                cpus++;
    return cpus > 0 ? cpus : 1;
    }

// ── mutex: a 3-state futex lock (Drepper's) ──
//   0 = free, 1 = held with no waiters, 2 = held and someone is waiting.
// The uncontended paths are one CAS each and never enter the kernel.
typedef struct
    {
    volatile int state;
    } xt_mutex_t;

void* _xt_mutex_new(void)
    {
    return _xt_calloc(sizeof(xt_mutex_t));
    }
void _xt_mutex_free(void* m)
    {
    _xt_free(m);
    }

void _xt_mutex_lock(void* p)
    {
    if (!p)
        return;
    xt_mutex_t* m = (xt_mutex_t*)p;
    int c = 0;
    if (__atomic_compare_exchange_n(&m->state, &c, 1, 0,
                                    __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
        return;
    if (c != 2)
        c = __atomic_exchange_n(&m->state, 2, __ATOMIC_ACQUIRE);
    while (c != 0)
        {
        xt_futex_wait(&m->state, 2);
        c = __atomic_exchange_n(&m->state, 2, __ATOMIC_ACQUIRE);
        }
    }

void _xt_mutex_unlock(void* p)
    {
    if (!p)
        return;
    xt_mutex_t* m = (xt_mutex_t*)p;
    if (__atomic_fetch_sub(&m->state, 1, __ATOMIC_RELEASE) != 1)
        {
        __atomic_store_n(&m->state, 0, __ATOMIC_RELEASE);
        xt_futex_wake(&m->state, 1);
        }
    }

int32_t _xt_mutex_trylock(void* p)
    {
    if (!p)
        return 0;
    xt_mutex_t* m = (xt_mutex_t*)p;
    int c = 0;
    return __atomic_compare_exchange_n(&m->state, &c, 1, 0,
                                       __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)
               ? 1
               : 0;
    }

// ── condition variable over the same futex ──
// `seq` is bumped by every signal/broadcast; a waiter samples it before
// dropping the mutex and blocks only while it is unchanged, which is what
// closes the window between unlock and wait.
typedef struct
    {
    volatile int seq;
    } xt_cond_t;

void* _xt_cond_new(void)
    {
    return _xt_calloc(sizeof(xt_cond_t));
    }
void _xt_cond_free(void* c)
    {
    _xt_free(c);
    }

void _xt_cond_wait(void* cp, void* mp)
    {
    if (!cp || !mp)
        return;
    xt_cond_t* c = (xt_cond_t*)cp;
    int seq = __atomic_load_n(&c->seq, __ATOMIC_ACQUIRE);
    _xt_mutex_unlock(mp);
    xt_futex_wait(&c->seq, seq);
    _xt_mutex_lock(mp);
    }

void _xt_cond_signal(void* cp)
    {
    if (!cp)
        return;
    xt_cond_t* c = (xt_cond_t*)cp;
    __atomic_fetch_add(&c->seq, 1, __ATOMIC_RELEASE);
    xt_futex_wake(&c->seq, 1);
    }

void _xt_cond_broadcast(void* cp)
    {
    if (!cp)
        return;
    xt_cond_t* c = (xt_cond_t*)cp;
    __atomic_fetch_add(&c->seq, 1, __ATOMIC_RELEASE);
    xt_futex_wake(&c->seq, 0x7FFFFFFF);
    }

// ── counting semaphore, futex-backed ──
typedef struct
    {
    volatile int count;
    } xt_sem_t;

void* _xt_sem_new(int32_t initial)
    {
    xt_sem_t* s = (xt_sem_t*)_xt_calloc(sizeof *s);
    if (s)
        s->count = initial < 0 ? 0 : initial;
    return s;
    }
void _xt_sem_free(void* s)
    {
    _xt_free(s);
    }

void _xt_sem_wait(void* p)
    {
    if (!p)
        return;
    xt_sem_t* s = (xt_sem_t*)p;
    for (;;)
        {
        int c = __atomic_load_n(&s->count, __ATOMIC_ACQUIRE);
        if (c > 0)
            {
            if (__atomic_compare_exchange_n(&s->count, &c, c - 1, 0,
                                            __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
                return;
            continue; // lost the race; look again
            }
        xt_futex_wait(&s->count, 0);
        }
    }

int32_t _xt_sem_trywait(void* p)
    {
    if (!p)
        return 0;
    xt_sem_t* s = (xt_sem_t*)p;
    for (;;)
        {
        int c = __atomic_load_n(&s->count, __ATOMIC_ACQUIRE);
        if (c <= 0)
            return 0;
        if (__atomic_compare_exchange_n(&s->count, &c, c - 1, 0,
                                        __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
            return 1;
        }
    }

void _xt_sem_post(void* p)
    {
    if (!p)
        return;
    xt_sem_t* s = (xt_sem_t*)p;
    __atomic_fetch_add(&s->count, 1, __ATOMIC_RELEASE);
    xt_futex_wake(&s->count, 1);
    }

// ── thread-local storage, off the thread's own context block ─────────────
// A read is `fs:[0]` plus an index — no key lookup, no lock, no syscall, and no
// per-format TLS relocation, because the block is ordinary memory the kernel
// hands the thread a pointer to. The process's FIRST thread has no block until
// it asks for one: arch_prctl installs it lazily, which is safe because that
// thread is by definition alone when it runs this.
//
static uint32_t xt_tls_next_key = XT_TLS_FIRST_KEY; // 0-24 shadow musl's pthread struct
static volatile int xt_tls_keyspin;
// NOT static: crt-linux.s installs it as `fs` before main runs, which is what
// lets every later thread-local access be a plain load with no first-thread
// test. Zero-initialised like any other global, and its self-pointer is written
// by the crt.
xt_tcb_t _xt_main_tcb;

// Every thread has a block by the time any of this runs: the kernel gave the
// spawned ones theirs at clone, and the crt gave the first one its own before
// main. So this is a load, not a lookup — no key, no table, no lock, no
// syscall, and no per-format TLS relocation.
static xt_tcb_t* xt_tcb(void)
    {
    return (xt_tcb_t*)_xt_tcb_get();
    }

uint32_t _xt_tls_new(void)
    {
    xt_spin_lock(&xt_tls_keyspin);
    uint32_t k = xt_tls_next_key < (uint32_t)XT_TLS_KEYS ? xt_tls_next_key++ : 0xFFFFFFFFu;
    xt_spin_unlock(&xt_tls_keyspin);
    return k;
    }

void _xt_tls_set(uint32_t key, void* v)
    {
    if (key >= (uint32_t)XT_TLS_KEYS)
        return;
    xt_tcb()->slots[key] = v;
    }

void* _xt_tls_get(uint32_t key)
    {
    if (key >= (uint32_t)XT_TLS_KEYS)
        return 0;
    return xt_tcb()->slots[key];
    }
#endif // XT_WIN64

// ── exit waits for the GPU warm-up (#1283) ──
// par opens the GPU on a thread of its own while main goes on (#230). exit()
// must not run the atexit handlers while that thread is inside the driver:
// Mesa's Vulkan driver frees its cached process name in one, and the
// instance creation then compares against NULL. Par marks the opening with
// _xtc_warm_busy, and the paths that run exit() (main's return in the start
// code, _sys_exit) first call _xtc_exit_wait. The wait is bounded: a driver
// that never returns does not hold the process forever.
void _xt_thread_sleep_ms(uint32_t ms);
static int32_t xt_warm_busy;
void _xtc_warm_busy(int32_t on)
    {
    __atomic_store_n(&xt_warm_busy, on, __ATOMIC_SEQ_CST);
    }
// A drain at exit (#1322): par's deferred GPU runs finish, and an error one
// of them raised (a divide by zero in a GPU block) is reported, before the
// process ends, however it ends (main's return, _sys_exit, _xt_exit). Cleared
// before it runs: the drain may itself end the process (status 70), and that
// exit must not drain again.
static void* xt_exit_drain_code;
static void* xt_exit_drain_recv;
void _xtc_on_exit_drain(void* code, void* recv)
    {
    xt_exit_drain_recv = recv;
    xt_exit_drain_code = code;
    }
void _xtc_exit_wait(void)
    {
    void* c = xt_exit_drain_code;
    if (c)
        {
        xt_exit_drain_code = 0;
        ((void (*)(void*))c)(xt_exit_drain_recv);
        }
    for (int i = 0; i < 5000 && __atomic_load_n(&xt_warm_busy, __ATOMIC_SEQ_CST); i++)
        _xt_thread_sleep_ms(1);
    }

// ── atomics (shared) ──
// Sequentially consistent, matching the macOS runtime. These are the `Atomic`
// class's bodies; the ARC refcount is emitted inline by the backend instead.
int32_t _xt_atomic_load_i32(void* p)
    {
    return p ? __atomic_load_n((int32_t*)p, __ATOMIC_SEQ_CST) : 0;
    }
void _xt_atomic_store_i32(void* p, int32_t v)
    {
    if (p)
        __atomic_store_n((int32_t*)p, v, __ATOMIC_SEQ_CST);
    }
int32_t _xt_atomic_add_i32(void* p, int32_t d)
    {
    return p ? __atomic_add_fetch((int32_t*)p, d, __ATOMIC_SEQ_CST) : 0;
    }
int32_t _xt_atomic_xchg_i32(void* p, int32_t v)
    {
    return p ? __atomic_exchange_n((int32_t*)p, v, __ATOMIC_SEQ_CST) : 0;
    }
int32_t _xt_atomic_cas_i32(void* p, int32_t expected, int32_t desired)
    {
    if (!p)
        return 0;
    return __atomic_compare_exchange_n((int32_t*)p, &expected, desired, 0,
                                       __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)
               ? 1
               : 0;
    }
void* _xt_atomic_load_ptr(void* p)
    {
    return p ? __atomic_load_n((void**)p, __ATOMIC_SEQ_CST) : 0;
    }
void _xt_atomic_store_ptr(void* p, void* v)
    {
    if (p)
        __atomic_store_n((void**)p, v, __ATOMIC_SEQ_CST);
    }
int32_t _xt_atomic_cas_ptr(void* p, void* expected, void* desired)
    {
    if (!p)
        return 0;
    return __atomic_compare_exchange_n((void**)p, &expected, desired, 0,
                                       __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)
               ? 1
               : 0;
    }

// ── The race-free static-init once ───────────────────────────────────────────
// private:docs/Design/threading.md §9.5. Written entirely over the contract above, so
// the freestanding runtimes get it the same way the hosted ones do.
//
// NOTE for a future regeneration: rtgen-linux.s / rtgen-win64.s are generated
// from THIS file, and both carry `_xtc_sinit_run` as a manually APPENDED tail
// (a full `clang -S` of this file emits instructions the in-house assemblers do
// not all implement). So the BODY is generated with this include suppressed —
// the recipe at the top of this file needs `-DXT_SINIT_C_INCLUDED=1`, without
// which it does not compile at all: xt-sinit.c pulls <stdint.h>, whose LP64
// int64_t collides with the LLP64-safe typedefs above.
//
// If you ever do regenerate the body, expect a LARGE unrelated diff — the
// checked-in .s files came from an older clang, and a current one rewrites
// several hundred lines of register allocation that nothing has validated
// against the in-house assemblers. Prefer appending a single function, as the
// getpid tail in rtgen-win64.s does, over a wholesale regeneration.
// ───────────────────────── runtime SIMD dispatch ─────────────────────────
// A program built -msimd=auto carries each vectorised function three times:
// the SSE2 base, an AVX2 clone and an AVX-512 clone. Its load-time constructor
// hands this function a table of {slot, base, avx2, avx512} entries, and each
// slot (pointing at the base until now) is set to the variant this machine runs
// best (_xt_simd_select4). XC_SIMD=base|avx2|avx512 forces a level for one
// run; one the machine lacks falls back to the best it has, with a line on
// stderr, and never faults.
#ifdef XT_WIN64
extern uint32_t GetEnvironmentVariableA(const char* name, char* buf, uint32_t size);
static const char* xt_env(const char* name)
    {
    static char buf[32];
    uint32_t n = GetEnvironmentVariableA(name, buf, (uint32_t)sizeof buf);
    return (n > 0 && n < sizeof buf) ? buf : 0;
    }
#else
extern char* getenv(const char* name);
static const char* xt_env(const char* name)
    {
    return getenv(name);
    }
#endif

// AVX2 is usable only when the CPU has it AND the OS saves the ymm registers
// across context switches: cpuid.1:ECX OSXSAVE and AVX, then XCR0 bits 1-2,
// then cpuid.7:EBX AVX2. The avx2 copies may fuse multiply-adds (code under
// :goal(speed)), so FMA (cpuid.1:ECX bit 12) is part of the level: every AVX2
// CPU made has it, and one without would fault on vfmadd.
// The two instructions are spelled as bytes (cpuid = 0F A2, xgetbv = 0F 01 D0):
// the runtime is assembled by whichever compiler builds the next one, and an
// older assembler knows `.byte` but not these mnemonics.
//
// AVX-512, as xcc's 512-bit code uses it, is F + DQ + BW + VL (cpuid.7:EBX bits
// 16, 17, 30, 31), and the OS must save the opmask and zmm state too (XCR0
// bits 5-7). The answer is the level: 0 base, 1 avx2, 2 avx512.
static int xt_cpu_simd_level(void)
    {
    uint32_t a, b, c, d;
    __asm__ volatile(".byte 0x0f, 0xa2" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(1), "c"(0));
    if (!(c & (1u << 27)) || !(c & (1u << 28)) || !(c & (1u << 12)))
        return 0;
    uint32_t lo, hi;
    __asm__ volatile(".byte 0x0f, 0x01, 0xd0" : "=a"(lo), "=d"(hi) : "c"(0));
    if ((lo & 6u) != 6u)
        return 0;
    __asm__ volatile(".byte 0x0f, 0xa2" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(7), "c"(0));
    if (!(b & (1u << 5)))
        return 0;
    uint32_t v4 = (1u << 16) | (1u << 17) | (1u << 30) | (1u << 31);
    if ((b & v4) == v4 && (lo & 0xE0u) == 0xE0u)
        return 2;
    return 1;
    }

static int xt_streq(const char* a, const char* b)
    {
    while (*a && *a == *b)
        {
        a++;
        b++;
        }
    return *a == *b;
    }

// The level the dispatched functions run at: 0 base, 1 avx2, 2 avx512. Read
// by diagnostics; -1 until a dispatched program's constructor has run.
int32_t _xt_simd_level = -1;

// The level this machine runs, after XC_SIMD. Inlined into both selectors, so
// each stays one self-contained function in the generated runtimes.
static inline __attribute__((always_inline)) int xt_simd_pick(void)
    {
    int has = xt_cpu_simd_level();
    int lvl = has;
    const char* want = xt_env("XC_SIMD");
    if (want && xt_streq(want, "base"))
        lvl = 0;
    else if (want && xt_streq(want, "avx2"))
        {
        if (has >= 1)
            lvl = 1;
        else
            {
            static const char msg[] = "xc: XC_SIMD=avx2, but this machine has no usable AVX2; using base\n";
            write(2, msg, sizeof msg - 1);
            }
        }
    else if (want && xt_streq(want, "avx512") && has < 2)
        {
        static const char msg[] = "xc: XC_SIMD=avx512, but this machine has no usable AVX-512; using the best it has\n";
        write(2, msg, sizeof msg - 1);
        }
    return lvl;
    }

// The table an xcc before AVX-512 emits: {slot, base, avx2} per function. Kept
// so that a program built by an older compiler against this runtime still
// dispatches correctly, which is how the next compiler is bootstrapped.
void _xt_simd_select(void** table, uint32_t n)
    {
    int lvl = xt_simd_pick();
    if (lvl > 1)
        lvl = 1;
    _xt_simd_level = lvl;
    for (uint32_t i = 0; i < n; i++)
        {
        void** slot = (void**)table[3 * i];
        *slot = table[3 * i + 1 + lvl];
        }
    }

// The table xcc emits now: {slot, base, avx2, avx512} per function.
void _xt_simd_select4(void** table, uint32_t n)
    {
    int lvl = xt_simd_pick();
    _xt_simd_level = lvl;
    for (uint32_t i = 0; i < n; i++)
        {
        void** slot = (void**)table[4 * i];
        *slot = table[4 * i + 1 + lvl];
        }
    }

#include "../../../support/generic/runtime/xt-sinit.c"

// The per-thread teardown seam — see xt-thread-exit.c. This is the ONLY
// runtime that opts into the weak mi_thread_done call: mimalloc is wired for
// x86-64 only, and this path is the one that drives ld.lld.
// The weak-reference flavour of the seam assumed the x86-64 link ran through
// ld.lld ("only ever compiled on a linker that implements weak undefined
// symbols" — xt-thread-exit.c). The in-house link is the default now, and
// neither its ASSEMBLER path nor the self-hosted linker implements `.weak` /
// @GOTPCREL from .s source — so the seam compiles as a no-op here
// (XT_NO_WEAK_SEAM in the regen recipe). mimalloc still reclaims through the
// pthread key it registers (tsd is wired in the tcb); key DESTRUCTORS do not
// run on raw-clone threads, so a thread's heap leaks at exit — bounded for a
// pool, real for unbounded churn. Re-enable when the in-house/.port linkers
// learn weak-from-source.
#ifndef XT_NO_WEAK_SEAM
#define XT_THREAD_EXIT_MIMALLOC 1
#endif
#include "../../../support/generic/runtime/xt-thread-exit.c"

void _xt_exit(int32_t code);
// An integer divide or remainder by zero in an xc program (the compiler tests
// the divisor before the instruction): the site, then exit status 70.
//
// One error report, and the earliest (#1596, #1597): the first thread to
// report takes the report, and first drains par's deferred GPU runs, since a
// division by zero a pending block raised came before this one (the drain
// reports it, re-entering here on the same thread, and the process ends
// there). Any other thread that reports meanwhile, as the other lanes of a
// par block on the CPU do, waits for the process to end. As rt.c.
// The par runtime's hook (#1923): a lane of a CPU block that divides by zero
// records its site there and stops, and the block reports the trap a serial
// run meets first. It returns at once on a thread that runs no block.
static void* xt_dz_hook_code;
static void* xt_dz_hook_recv;
void _xt_div_zero(const char* site)
    {
    void* h = xt_dz_hook_code;
    if (h)
        ((void (*)(void*, const char*))h)(xt_dz_hook_recv, site);
    static uint32_t owner;
    uint32_t me = _xt_thread_self_id() + 1u, was = 0;
    if (!__atomic_compare_exchange_n(&owner, &was, me, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST) && was != me)
        for (;;)
            _xt_thread_sleep_ms(100);
    if (was == 0)
        {
        void* c = xt_exit_drain_code;
        if (c)
            {
            xt_exit_drain_code = 0;
            ((void (*)(void*))c)(xt_exit_drain_recv);
            }
        }
    static const char head[] = "xcc: ";
    static const char tail[] = ": integer division by zero\n";
    long n = 0;
    while (site[n])
        n++;
    write(2, head, sizeof head - 1);
    write(2, site, n);
    write(2, tail, sizeof tail - 1);
    _xt_exit(70);
    }

/* The free hook's setter (see _xtc_simd_free_hook), for a runtime written in
   xc. At the end of the file, so adding it renumbers none of the code above. */
void _xtc_simd_set_free_hook(void (*f)(void* payload, unsigned long bytes))
    {
    _xtc_simd_free_hook = f;
    }

/* A range registered with _xtc_simd_register that is going without the
   aligned free (a mapped file at its unmap): it leaves the registry as a
   freed block does, the write watch lifted and the free hook called first
   (outside the runtime lock), so a device buffer over it goes too. */
void _xtc_simd_unregister(void* p)
    {
    if (!p)
        return;
    _xtc_simd_unwatch(p);
    if (_xtc_simd_free_hook)
        {
        int64_t s = _xtc_simd_span(p);
        if (s > 0)
            _xtc_simd_free_hook(p, (unsigned long)s);
        }
    xt_simd_unreg((uint8_t*)p);
    }

// The divide-by-zero hook's setter (#1923), for the par runtime, which is xc.
// At the end of the file, so adding it renumbers none of the code above.
void _xtc_on_div_zero(void* code, void* recv)
    {
    xt_dz_hook_recv = recv;
    xt_dz_hook_code = code;
    }

/* -fcheck-freed (#2000): as rt.c. A freed object (one with a vtable: the
   8-byte header) is kept rather than given back, its payload poisoned and
   its header marked XTOD, on a bounded list whose oldest block is really
   freed when it is full; _xtc_check_live traps on such an object. The
   block's size comes from _xt_calloc's class stamp (or the C library's,
   for a large one). On win64 the process heap is not asked for it: the
   block is marked and kept, not poisoned, and the list is bounded by count.
   At the end of the file, so adding it renumbers none of the code above. */
#define XT_MAGIC_FREED 0x58544F44U /* "XTOD": not XT_IS_OBJ, so nothing treats it as live */
#define XT_CF_SLOTS 65536u
#ifndef XT_WIN64
extern uint64_t malloc_usable_size(void* p);
#endif
static int xt_cf_on;
static uint64_t xt_cf_cap;
static const char* xt_cf_rel; /* the release about to run */
static void* xt_cf_blk[XT_CF_SLOTS];
static const char* xt_cf_where[XT_CF_SLOTS];
static uint64_t xt_cf_len[XT_CF_SLOTS];
static uint32_t xt_cf_at;
static uint32_t xt_cf_lk;
static uint64_t xt_cf_held;
static void xt_cf_lock(void)
    {
    while (__atomic_exchange_n(&xt_cf_lk, 1u, __ATOMIC_ACQUIRE))
        _xt_thread_sleep_ms(0);
    }
static void xt_cf_unlock(void)
    {
    __atomic_store_n(&xt_cf_lk, 0u, __ATOMIC_RELEASE);
    }
void _xtc_freed_check_on(void)
    {
    const char* e = xt_env("XC_FREED_QUARANTINE");
    uint64_t mb = 0;
    while (e && *e >= '0' && *e <= '9')
        mb = mb * 10 + (uint64_t)(*e++ - '0');
    if (!e || mb == 0)
        mb = 64;
    xt_cf_cap = mb << 20;
    xt_cf_on = 1;
    }
void _xtc_check_live(void* o, const char* site, const char* cls);
static long xt_cf_strlen(const char* s);
/* Before a release: a freed object traps (released again), else the site is
   the one the next object to die is freed by. */
void _xtc_freed_site(void* o, const char* site)
    {
    /* A temporary's slot holds a poison word where nothing is pending (#2000):
       0x00000BADF00DF00D, never set on this path; 0x00000DEADF00DF00D, already
       released. */
    uint64_t u = (uint64_t)o;
    if (u == 0x00000BADF00DF00DULL || u == 0x00000DEADF00DF00DULL)
        {
        static const char a[] = "xcc: ";
        static const char b[] = ": release of an object that was ";
        static const char n[] = "never set on this path\n";
        static const char r[] = "already released\n";
        write(2, a, sizeof a - 1);
        write(2, site, xt_cf_strlen(site));
        write(2, b, sizeof b - 1);
        if (u == 0x00000BADF00DF00DULL)
            write(2, n, sizeof n - 1);
        else
            write(2, r, sizeof r - 1);
        _xt_exit(70);
        }
    if (xt_cf_on && o && XT_MAGIC_AT(o) == XT_MAGIC_FREED)
        _xtc_check_live(o, site, "object");
    xt_cf_rel = site;
    }
/* The payload bytes of a block _xt_calloc made (q is its header). */
static uint64_t xt_cf_bytes(uint8_t* q)
    {
#ifdef XT_WIN64
    (void)q;
    return 0;
#else
    uint64_t c = *(uint64_t*)(q - 8);
    uint64_t n = c < XT_NCLS ? (c + 1) * XT_CLS_GRAIN - 8 : malloc_usable_size(q - 8) - 8;
    return n > XT_OBJ_HDR ? n - XT_OBJ_HDR : 0;
#endif
    }
int xt_cf_keep(void* o)
    {
    if (!xt_cf_on)
        return 0;
    uint8_t* q = (uint8_t*)o - XT_OBJ_HDR;
    uint64_t n = xt_cf_bytes(q);
    if (n > xt_cf_cap / 4)
        return 0;
    uint8_t* u = (uint8_t*)o;
    for (uint64_t k = 0; k < n; k++)
        u[k] = 0xA5;
    *(uint32_t*)q = XT_MAGIC_FREED;
    void* out[8];
    int no = 0;
    xt_cf_lock();
    uint32_t i = xt_cf_at++ % XT_CF_SLOTS;
    if (xt_cf_blk[i])
        {
        out[no++] = xt_cf_blk[i];
        xt_cf_held -= xt_cf_len[i];
        }
    xt_cf_blk[i] = q;
    xt_cf_where[i] = xt_cf_rel;
    xt_cf_len[i] = n;
    xt_cf_held += n;
    xt_cf_rel = 0;
    for (uint32_t k = 1; xt_cf_held > xt_cf_cap && no < 8 && k < XT_CF_SLOTS; k++)
        {
        uint32_t j = (i + k) % XT_CF_SLOTS;
        if (xt_cf_blk[j])
            {
            out[no++] = xt_cf_blk[j];
            xt_cf_held -= xt_cf_len[j];
            xt_cf_blk[j] = 0;
            }
        }
    xt_cf_unlock();
    for (int k = 0; k < no; k++)
        _xt_free(out[k]);
    return 1;
    }
static long xt_cf_strlen(const char* s)
    {
    long n = 0;
    while (s && s[n])
        n++;
    return n;
    }
void _xtc_check_live(void* o, const char* site, const char* cls)
    {
    if (!o || !xt_cf_on || XT_MAGIC_AT(o) != XT_MAGIC_FREED)
        return;
    uint8_t* q = (uint8_t*)o - XT_OBJ_HDR;
    const char* w = 0;
    xt_cf_lock();
    for (uint32_t i = 0; i < XT_CF_SLOTS; i++)
        if (xt_cf_blk[i] == q)
            {
            w = xt_cf_where[i];
            break;
            }
    xt_cf_unlock();
    static const char a[] = "xcc: ";
    static const char b[] = ": use of a freed ";
    static const char c[] = " (freed by the release at ";
    static const char d[] = ")\n";
    write(2, a, sizeof a - 1);
    write(2, site, xt_cf_strlen(site));
    write(2, b, sizeof b - 1);
    write(2, cls, xt_cf_strlen(cls));
    if (w)
        {
        write(2, c, sizeof c - 1);
        write(2, w, xt_cf_strlen(w));
        write(2, d, sizeof d - 1);
        }
    else
        write(2, d + 1, 1);
    _xt_exit(70);
    }

/* Set from xcplugin1_open in a plain plugin image (plugin-abi.md §3). */
void _xtc_set_plain_plugin(int on){xt_plain_plugin=on;}
