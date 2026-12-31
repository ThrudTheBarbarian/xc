#include <sys/stat.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <signal.h>
#include <sys/mman.h>
#ifdef __APPLE__
#define XT_SYM(n) "_" n
#else
#define XT_SYM(n) n
#endif
/* An allocation too large to satisfy FAILS — it does not quietly become a
   small one. This used to read `if (b < 256 || b > (16UL<<20)) b = 256;`, so a
   request over 16 MB returned a 256-byte block and the caller wrote straight
   past it: a String growing past ~1 MB (its capacity doubling to 2 M elements,
   times the stride below) segfaulted in its own copy loop, a long way from the
   cause. A minimum block size is fine; a silent maximum is not. */
/* ── the object header, defined ONCE ──────────────────────────────────────
   [magic:4][stride:8][count:8][dealloc:8][weak_head:8][refcount:4] = 40 bytes,
   and `obj` points just past it. The refcount is LAST so it sits at a small
   fixed negative offset the back ends can spell inline (obj-4).

   The refcount is 32-bit ON THE HOSTS. It was 16-bit, and a u16 WRAPS at
   65,536 — bug 025 and bug 079 were both an object freed while still live
   because its count went round. 65,536 references is not a hypothetical
   ceiling: one String retained per lexer token reached it in an ordinary
   compile. The 6502 and arm9 keep 16 bits, where two bytes an object is a real
   cost and no program gets near the ceiling.

   Every consumer of these numbers derives them from here. They used to be
   spelled as literals in this file, in rt-freestanding.c, in rt-checked.c and
   inline in four back ends — the "duplicated contract lists drift" shape of
   bug 027. */
#define XT_RC_BYTES   4
/* The magic sits next to the refcount, at payload-8, so a class instance's
   8-byte header (magic + refcount) and an array's 40-byte one put it in the
   same place; the 8-byte fields are 8-aligned (2026-10-31,
   private:docs/Design/compact-object-header.md). */
#define XT_STRIDE_OFF 0
#define XT_COUNT_OFF  8
#define XT_DEALLOC_OFF 16
#define XT_WEAKH_OFF  24
#define XT_MAGIC_OFF  32
#define XT_RC_OFF     36
#define XT_HDR        (XT_RC_OFF + XT_RC_BYTES)          /* 40 */
#define XT_RC_T       uint32_t
#define XT_RC_DYING   0x80000000U   /* poison: a nested release cannot reach 0 */

/* A count of 0 is stored as 0. It used to be raised to 1, which made freeing
   `new C[0]` run one dealloc on an element that does not exist and gave the
   empty array a `.length` of 1 (bug 472). The block keeps its 16-byte minimum. */
/* count * stride must not wrap: a wrapped product is a SMALL block whose header
   still says `count`, so every bounds check trusts it and the program writes past
   the end (a `new T[n]` with n from input is the classic heap overflow). The
   margin keeps the header and an aligned block's pages from wrapping it too. */
static void xt_size_check(unsigned long count,unsigned long stride){
    if(stride&&count>(~0UL-(1UL<<20))/stride){fprintf(stderr,"xcc: an allocation of %lu x %lu bytes overflows\n",count,stride);abort();}}
void *_xtc_alloc(unsigned long count,unsigned long stride,void(*dealloc)(void*)){
    xt_size_check(count,stride);
    unsigned long b=count*stride;if(b<16)b=16;
    uint8_t*p=(uint8_t*)calloc(1,b+XT_HDR);
    if(!p){fprintf(stderr,"xcc: out of memory allocating %lu x %lu bytes\n",count,stride);abort();}
    *(uint32_t*)(p+XT_MAGIC_OFF)=0x58544F42U;*(unsigned long*)(p+XT_STRIDE_OFF)=stride;
    *(unsigned long*)(p+XT_COUNT_OFF)=count;*(void(**)(void*))(p+XT_DEALLOC_OFF)=dealloc;
    *(void**)(p+XT_WEAKH_OFF)=0;*(XT_RC_T*)(p+XT_RC_OFF)=1;return p+XT_HDR;}
/* A heap array's element-dealloc slot, read and set (#1605): how a library
   makes an array whose elements are wiped when it is freed (Memory.xc's
   secret arrays), without reading the header itself, which a checked build
   would take for an access outside the array. An aligned or line block has
   the same header before its payload. */
void *_xtc_dealloc_get(void *p){return *(void**)((uint8_t*)p-XT_HDR+XT_DEALLOC_OFF);}
void _xtc_dealloc_set(void *p,void(*fn)(void*)){*(void(**)(void*))((uint8_t*)p-XT_HDR+XT_DEALLOC_OFF)=fn;}
/* A block's usable size in bytes (#1957): its count times its element size,
   as _xtc_alloc made it, so code that grows a block itself (a realloc) never
   reads the header. */
size_t _xtc_alloc_usable(void *p){uint8_t *h=(uint8_t*)p-XT_HDR;return (size_t)*(unsigned long*)(h+XT_COUNT_OFF)*(size_t)*(unsigned long*)(h+XT_STRIDE_OFF);}
/* A class instance (`new C`) has an 8-byte header: the magic and the
   refcount, at payload-8 and payload-4 as in an array's header. It is one
   element by definition, so it has no count or stride; its dealloc is the
   vtable's header word XT_VT_DEALLOC (an instance's first word is its vtable
   pointer); and the head of its weak list, when a weak reference has ever
   pointed at it, lives in a side table, flagged by the second magic.
   private:docs/Design/compact-object-header.md. */
#define XT_MAGIC_OBJ  0x58544F4EU
#define XT_MAGIC_OBJW 0x58544F4FU   /* OBJ | 1: a weak reference has pointed here */
#define XT_OBJ_HDR    8
#define XT_VT_DEALLOC 3
#define XT_IS_OBJ(m)  (((m)|1U)==XT_MAGIC_OBJW)
#define XT_MAGIC_AT(o) (*(uint32_t*)((uint8_t*)(o)-8))
void *_xtc_alloc_object(unsigned long size){
    xt_size_check(1,size);
    uint8_t*p=(uint8_t*)calloc(1,size+XT_OBJ_HDR);
    if(!p){fprintf(stderr,"xcc: out of memory allocating %lu bytes\n",size);abort();}
    *(uint32_t*)p=XT_MAGIC_OBJ;*(XT_RC_T*)(p+4)=1;return p+XT_OBJ_HDR;}
/* One element is its own width, not eight. Every primitive array used to
   allocate 8 bytes per element — an 8x waste that also hit the (now removed)
   size ceiling eight times sooner than the element count suggested. */
void *_xtc_alloc_aligned(unsigned long count,unsigned long stride,void(*dealloc)(void*));
/* A numeric array of XT_SIMD_FROM bytes or more is page-aligned without being
   asked (par-blocks.md §3, "auto-simd"): a par block that captures it is then
   sized from the block and shared with a unified-memory GPU in place, as a
   `simd:` array is. Below that the GPU is never chosen, and the alignment's
   waste (up to two pages) would be out of proportion. Pointer and string
   arrays are never GPU data and stay as they were. */
#define XT_SIMD_FROM 65536UL
/* Below that, a numeric array of XT_LINE_FROM bytes or more starts on a
   64-byte cache line. calloc gives 16, and the header puts the data 40 past
   that, so a vector loop's 64-byte loads split across two lines for most
   placements (an AVX-512 sum ran at half speed on some runs: the stack and
   global arrays had the same fault). The block has the page-aligned shape —
   magic XT_MAGIC_ALIGNED, the allocator's base 8 bytes before the header —
   without the registry: it is never shared with a GPU, and _xtc_dealloc
   frees it by the same path. Smaller arrays keep the plain block, where the
   72 bytes of slack would be out of proportion. */
#define XT_LINE_FROM 1024UL
void *_xtc_alloc_line(unsigned long count,unsigned long stride);
#define XT_NEW_PRIM(n,st) ((n)*(st)>=XT_SIMD_FROM?_xtc_alloc_aligned((n),(st),0):(n)*(st)>=XT_LINE_FROM?_xtc_alloc_line((n),(st)):_xtc_alloc((n),(st),0))
void *_xtc_new_u8(unsigned long n){return XT_NEW_PRIM(n,1);}
void *_xtc_new_i8(unsigned long n){return XT_NEW_PRIM(n,1);}
void *_xtc_new_u16(unsigned long n){return XT_NEW_PRIM(n,2);}
void *_xtc_new_i16(unsigned long n){return XT_NEW_PRIM(n,2);}
void *_xtc_new_u32(unsigned long n){return XT_NEW_PRIM(n,4);}
void *_xtc_new_i32(unsigned long n){return XT_NEW_PRIM(n,4);}
void *_xtc_new_u64(unsigned long n){return XT_NEW_PRIM(n,8);}
void *_xtc_new_i64(unsigned long n){return XT_NEW_PRIM(n,8);}
void *_xtc_new_pointer(unsigned long n){return _xtc_alloc(n,8,0);}
void *_xtc_new_bool(unsigned long n){return XT_NEW_PRIM(n,1);}
void *_xtc_new_float(unsigned long n){return XT_NEW_PRIM(n,4);}
void *_xtc_new_double(unsigned long n){return XT_NEW_PRIM(n,8);}
void *_xtc_new_string(unsigned long n){return _xtc_alloc(n,8,0);}
/* `simd:` — a PAGE-ALIGNED payload (par-blocks.md): a unified-memory GPU wraps it
   in place, with no copy. The header still sits at payload-XT_HDR, so .length,
   release and the weak list read it as any block's; the allocator's own base is
   kept 8 bytes before the header, and a distinct magic marks the shape so
   _xtc_dealloc frees that base and not the header. 16 KB covers Apple Silicon's
   16 KB pages as well as 4 KB ones. */
#define XT_MAGIC_ALIGNED 0x58544F43U
#define XT_PAGE 16384UL
/* Every page-aligned block, so that a pointer INTO one can be traced to it:
   par's runtime sizes a captured pointer from the block it points into and
   shares the block with a unified-memory GPU in place (par-blocks.md §3), and
   a `simd:` pointer may be offset by arithmetic. A table of (payload, end)
   pairs sorted by payload, kept under the runtime lock; a lookup is a binary
   search. _xtc_simd_base gives the block's payload (0 outside every block),
   _xtc_simd_span the bytes from the pointer to the block's end (-1 outside). */
void _xt_rt_lock(void); void _xt_rt_unlock(void);
static uint8_t **xt_simd_tab; static unsigned char *xt_simd_flag; static unsigned long xt_simd_n, xt_simd_cap;
#define XT_SIMD_WATCHED 1
/* Called when a registered page-aligned block is freed, with its payload and
   its length, before it leaves the registry and outside the runtime lock: a
   device runtime that keeps a buffer over the block's pages (Metal's no-copy
   buffer) drops it there, as such a buffer must not outlive its pages. */
void (*_xtc_simd_free_hook)(void *payload,unsigned long bytes)=0;
#define XT_SIMD_ONDEV 2
/* The first entry whose payload is above p. */
/* Android tags heap pointers in their top byte, which arm64 ignores on
   access; the kernel reports a fault's address without it and takes
   mprotect's without it. So the table is searched by the untagged address
   (the program's own pointers, tags and all, are what it stores and is asked
   for), and the system calls are given it untagged (#1547). The top byte is
   0 everywhere else. */
#if defined(__aarch64__)
#define XT_UNTAG(p) ((uint8_t*)((uintptr_t)(p)&0x00FFFFFFFFFFFFFFull))
#else
#define XT_UNTAG(p) ((uint8_t*)(p))
#endif
static unsigned long xt_simd_find(const uint8_t *p){unsigned long lo=0,hi=xt_simd_n;while(lo<hi){unsigned long m=(lo+hi)/2;if(XT_UNTAG(xt_simd_tab[2*m])<=XT_UNTAG(p))lo=m+1;else hi=m;}return lo;}
/* Always inlined: a second caller (_xtc_simd_register) must not change how
   clang compiles the allocator that has always inlined it. */
static inline __attribute__((always_inline)) void xt_simd_reg(uint8_t *payload,unsigned long bytes){_xt_rt_lock();
    if(xt_simd_n==xt_simd_cap){unsigned long c=xt_simd_cap?xt_simd_cap*2:64;uint8_t**t=(uint8_t**)calloc(2*c,sizeof(uint8_t*));unsigned char*g=(unsigned char*)calloc(c,1);if(!t||!g){free(t);free(g);_xt_rt_unlock();return;}
        for(unsigned long k=0;k<2*xt_simd_n;k++)t[k]=xt_simd_tab[k];for(unsigned long k=0;k<xt_simd_n;k++)g[k]=xt_simd_flag[k];free(xt_simd_tab);free(xt_simd_flag);xt_simd_tab=t;xt_simd_flag=g;xt_simd_cap=c;}
    unsigned long i=xt_simd_find(payload);for(unsigned long k=xt_simd_n;k>i;k--){xt_simd_tab[2*k]=xt_simd_tab[2*k-2];xt_simd_tab[2*k+1]=xt_simd_tab[2*k-1];xt_simd_flag[k]=xt_simd_flag[k-1];}
    xt_simd_tab[2*i]=payload;xt_simd_tab[2*i+1]=payload+bytes;xt_simd_flag[i]=0;xt_simd_n++;_xt_rt_unlock();}
/* Always inlined, as xt_simd_reg: a second caller (_xtc_simd_unregister)
   must not change the free path's code. */
static inline __attribute__((always_inline)) void xt_simd_unreg(uint8_t *payload){_xt_rt_lock();unsigned long i=xt_simd_find(payload);
    if(i>0&&xt_simd_tab[2*(i-1)]==payload){i--;for(unsigned long k=i;k+1<xt_simd_n;k++){xt_simd_tab[2*k]=xt_simd_tab[2*k+2];xt_simd_tab[2*k+1]=xt_simd_tab[2*k+3];xt_simd_flag[k]=xt_simd_flag[k+1];}xt_simd_n--;}
    _xt_rt_unlock();}
/* A global array the compiler gave pages of its own (its gpu-globals pass:
   numeric, 64 KB and more, on a 16 KB boundary and padded to whole pages),
   registered on the par runtime's first use of the registry so par's runtime shares
   and watches it as it does a heap block. bytes is the padded length.
   Not on a 4 KB page (a layout the image writer did not keep), it is left
   out: the watch protects whole pages, and one shared with a neighbour would
   fault outside every block. The array is then copied, as before. */
void _xtc_simd_register(void *p,unsigned long bytes){if(p&&bytes&&((unsigned long)p&4095UL)==0&&(bytes&4095UL)==0)xt_simd_reg((uint8_t*)p,bytes);}
void *_xtc_simd_base(void *p){_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);uint8_t*b=0;if(i>0&&(uint8_t*)p<xt_simd_tab[2*(i-1)+1])b=xt_simd_tab[2*(i-1)];_xt_rt_unlock();return b;}
long _xtc_simd_span(void *p){_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);long s=-1;if(i>0&&(uint8_t*)p<xt_simd_tab[2*(i-1)+1])s=(long)(xt_simd_tab[2*(i-1)+1]-(uint8_t*)p);_xt_rt_unlock();return s;}
/* Dirty tracking for a GPU runtime's resident copies (par-blocks.md §3,
   "resident data"). After an upload the runtime WATCHES the block: its pages
   are made read-only, and the first host write faults, which the handler
   absorbs — the block is marked written and made writable again — so a
   watched block that never faulted is one the host has not touched since,
   and need not be sent again. One fault per block per upload, from any code
   at all (a library, a memcpy), with no compiler involvement. A fault
   anywhere else is not ours: the action that was installed before is put
   back and the instruction re-run, so it lands where it always did. macOS
   reports a protection fault as SIGBUS, Linux as SIGSEGV; both are taken.
   The header (payload-40) is in the page before the payload and stays
   writable, so reference counts and the weak list are unaffected. */
static struct sigaction xt_simd_old[2]; static int xt_simd_installed;
/* 1 in a plain plugin image (xcplugin1_open sets it): the host owns the process's fault handlers, so the image never installs its own nor protects pages it could not fault back. */
static int xt_plain_plugin;
static unsigned long xt_simd_pages(unsigned long i){return ((unsigned long)(xt_simd_tab[2*i+1]-xt_simd_tab[2*i])+XT_PAGE-1)&~(XT_PAGE-1);}
/* A GPU runtime's resident outputs (#15): a block left on a device after a
   run is PARKED, its pages no-access, and any host access faults into the
   hook the par runtime set (a callback's code and receiver), which copies it
   back, unparks it and answers 1. The state, the copy and every device call
   are the par runtime's; here there is only the flag and the call, made
   outside the lock. */
static void *xt_simd_hook_code,*xt_simd_hook_recv;
void _xtc_simd_on_fetch(void *code,void *recv){xt_simd_hook_recv=recv;xt_simd_hook_code=code;}
static void xt_simd_fault(int sig,siginfo_t*si,void*uc){(void)uc;uint8_t*a=(uint8_t*)si->si_addr;int ours=0;uint8_t*fb=0;
    _xt_rt_lock();unsigned long i=xt_simd_find(a);
    /* Inside a block no longer watched: another thread's write faulted first
       and made it writable under this lock, so this one is retried (several
       CPU lanes writing an array a GPU run had watched, 2026-10-26). */
    if(i>0&&XT_UNTAG(a)<XT_UNTAG(xt_simd_tab[2*(i-1)+1])){ours=1;if(xt_simd_flag[i-1]&XT_SIMD_ONDEV)fb=xt_simd_tab[2*(i-1)];
        else if(xt_simd_flag[i-1]&XT_SIMD_WATCHED){xt_simd_flag[i-1]&=(unsigned char)~XT_SIMD_WATCHED;mprotect(XT_UNTAG(xt_simd_tab[2*(i-1)]),xt_simd_pages(i-1),PROT_READ|PROT_WRITE);}}
    _xt_rt_unlock();
    if(fb&&!(xt_simd_hook_code&&((int(*)(void*,void*,int))xt_simd_hook_code)(xt_simd_hook_recv,fb,0)))ours=0;
    if(!ours)sigaction(sig,&xt_simd_old[sig==SIGSEGV?0:1],0);}
/* Field by field, not a memset: the NDK's clang zeroes a struct with `movi`, which XAArm64Assembler does not take. */
static void xt_simd_install(void){if(xt_plain_plugin||xt_simd_installed){return;}{struct sigaction sa;sa.sa_sigaction=xt_simd_fault;sa.sa_flags=SA_SIGINFO|SA_NODEFER;sigemptyset(&sa.sa_mask);
#ifdef __linux__
        sa.sa_restorer=0;
#endif
        sigaction(SIGSEGV,&sa,&xt_simd_old[0]);sigaction(SIGBUS,&sa,&xt_simd_old[1]);xt_simd_installed=1;}}
/* Watch the block at payload p (its start): 1 when it is one and its pages
   could be protected, else 0. */
int _xtc_simd_watch(void *p){int ok=0;if(xt_plain_plugin)return 0;_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);
    /* A parked block stays no-access: it is the par runtime's to fetch. */
    if(i>0&&xt_simd_tab[2*(i-1)]==(uint8_t*)p&&!(xt_simd_flag[i-1]&XT_SIMD_ONDEV)){xt_simd_install();
        if(mprotect(XT_UNTAG(p),xt_simd_pages(i-1),PROT_READ)==0){xt_simd_flag[i-1]|=XT_SIMD_WATCHED;ok=1;}}
    _xt_rt_unlock();return ok;}
/* Park the block at payload p on a device (#15): no access until the hook
   copies it back. 1 when it is one and its pages could be protected. */
int _xtc_simd_park(void *p){int ok=0;if(xt_plain_plugin)return 0;_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);
    if(i>0&&xt_simd_tab[2*(i-1)]==(uint8_t*)p){xt_simd_install();
        if(mprotect(XT_UNTAG(p),xt_simd_pages(i-1),PROT_NONE)==0){xt_simd_flag[i-1]=(unsigned char)((xt_simd_flag[i-1]&~XT_SIMD_WATCHED)|XT_SIMD_ONDEV);ok=1;}}
    _xt_rt_unlock();return ok;}
/* Back on the host: read-write, not parked (the hook, once it has copied). */
void _xtc_simd_unpark(void *p){_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);
    if(i>0&&xt_simd_tab[2*(i-1)]==(uint8_t*)p&&(xt_simd_flag[i-1]&XT_SIMD_ONDEV)){mprotect(XT_UNTAG(p),xt_simd_pages(i-1),PROT_READ|PROT_WRITE);xt_simd_flag[i-1]&=(unsigned char)~XT_SIMD_ONDEV;}
    _xt_rt_unlock();}
/* The block is about to be written by the runtime itself (a copy back): its
   pages are made writable and it reads as written until watched again. */
void _xtc_simd_unwatch(void *p){_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);
    if(i>0&&xt_simd_tab[2*(i-1)]==(uint8_t*)p&&(xt_simd_flag[i-1]&XT_SIMD_WATCHED)){xt_simd_flag[i-1]&=(unsigned char)~XT_SIMD_WATCHED;mprotect(XT_UNTAG(p),xt_simd_pages(i-1),PROT_READ|PROT_WRITE);}
    _xt_rt_unlock();}
/* 0 when the block at p is watched and no write has faulted since; 1 when it
   has been written, is not watched, or is no block at all. */
int _xtc_simd_dirty(void *p){int d=1;_xt_rt_lock();unsigned long i=xt_simd_find((uint8_t*)p);
    if(i>0&&xt_simd_tab[2*(i-1)]==(uint8_t*)p&&(xt_simd_flag[i-1]&XT_SIMD_WATCHED))d=0;
    _xt_rt_unlock();return d;}
void *_xtc_alloc_aligned(unsigned long count,unsigned long stride,void(*dealloc)(void*)){
    xt_size_check(count,stride);
    /* The payload is rounded up to whole pages too: a GPU wrapping it in
       place (Metal's newBufferWithBytesNoCopy) needs a page-multiple length. */
    unsigned long b=count*stride;if(b<16)b=16;b=(b+XT_PAGE-1)&~(XT_PAGE-1);
    uint8_t*raw=(uint8_t*)calloc(1,b+XT_HDR+XT_PAGE+8);
    if(!raw){fprintf(stderr,"xcc: out of memory allocating %lu x %lu bytes\n",count,stride);abort();}
    uint8_t*payload=(uint8_t*)(((unsigned long)(raw+XT_HDR+8)+XT_PAGE-1)&~(XT_PAGE-1));uint8_t*p=payload-XT_HDR;
    *(uint32_t*)(p+XT_MAGIC_OFF)=XT_MAGIC_ALIGNED;*(unsigned long*)(p+XT_STRIDE_OFF)=stride;
    *(unsigned long*)(p+XT_COUNT_OFF)=count;*(void(**)(void*))(p+XT_DEALLOC_OFF)=dealloc;
    *(void**)(p+XT_WEAKH_OFF)=0;*(XT_RC_T*)(p+XT_RC_OFF)=1;*(void**)(p-8)=raw;xt_simd_reg(payload,count*stride);return payload;}
void *_xtc_alloc_line(unsigned long count,unsigned long stride){
    xt_size_check(count,stride);
    uint8_t*raw=(uint8_t*)calloc(1,count*stride+XT_HDR+64+8);
    if(!raw){fprintf(stderr,"xcc: out of memory allocating %lu x %lu bytes\n",count,stride);abort();}
    uint8_t*payload=(uint8_t*)(((unsigned long)(raw+XT_HDR+8)+63)&~63UL);uint8_t*p=payload-XT_HDR;
    *(uint32_t*)(p+XT_MAGIC_OFF)=XT_MAGIC_ALIGNED;*(unsigned long*)(p+XT_STRIDE_OFF)=stride;
    *(unsigned long*)(p+XT_COUNT_OFF)=count;*(void(**)(void*))(p+XT_DEALLOC_OFF)=0;
    *(void**)(p+XT_WEAKH_OFF)=0;*(XT_RC_T*)(p+XT_RC_OFF)=1;*(void**)(p-8)=raw;return payload;}
void *_xtc_new_simd_u8(unsigned long n){return _xtc_alloc_aligned(n,1,0);}
void *_xtc_new_simd_i8(unsigned long n){return _xtc_alloc_aligned(n,1,0);}
void *_xtc_new_simd_bool(unsigned long n){return _xtc_alloc_aligned(n,1,0);}
void *_xtc_new_simd_u16(unsigned long n){return _xtc_alloc_aligned(n,2,0);}
void *_xtc_new_simd_i16(unsigned long n){return _xtc_alloc_aligned(n,2,0);}
void *_xtc_new_simd_u32(unsigned long n){return _xtc_alloc_aligned(n,4,0);}
void *_xtc_new_simd_i32(unsigned long n){return _xtc_alloc_aligned(n,4,0);}
void *_xtc_new_simd_float(unsigned long n){return _xtc_alloc_aligned(n,4,0);}
void *_xtc_new_simd_u64(unsigned long n){return _xtc_alloc_aligned(n,8,0);}
void *_xtc_new_simd_i64(unsigned long n){return _xtc_alloc_aligned(n,8,0);}
void *_xtc_new_simd_double(unsigned long n){return _xtc_alloc_aligned(n,8,0);}
void *_xtc_new_simd_pointer(unsigned long n){return _xtc_alloc_aligned(n,8,0);}
void *_xtc_new_simd_string(unsigned long n){return _xtc_alloc_aligned(n,8,0);}
void _xtc_weak_zero_for(void*);
/* The element count of a `new T[N]` allocation, read from the header the
   allocator wrote (count at base+XT_COUNT_OFF, payload at base+XT_HDR). The `.length` of a
   runtime-sized heap array — private:docs/bugs/045 remedy 1.

   NOT u16: that truncated every array over 65535 elements, and for-in takes
   this same call, so it shortened ITERATION too and not merely a reported
   length (bug 234). The header field is `unsigned long` and is returned
   whole. */
#define XT_BTAB_CALLOC(n) calloc(1,(n))
#define XT_BTAB_FREE(p) free(p)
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
    uint64_t a=(uint64_t)(uintptr_t)o,b=xt_btab_bytes(o);
    *g0=a>>16;*g1=(a+(b?b-1:0))>>16;if(*g1-*g0>=XT_BTAB_SPAN)*g1=*g0+XT_BTAB_SPAN-1;}
void _xtc_block_note(void* o){
    uint64_t* t=__atomic_load_n(&xt_btab,__ATOMIC_SEQ_CST);
    if(!t){uint64_t* n=(uint64_t*)XT_BTAB_CALLOC((uint64_t)8<<XT_BTAB_BITS);if(!n)return;uint64_t* e=0;
        if(__atomic_compare_exchange_n(&xt_btab,&e,n,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE))t=n;else{XT_BTAB_FREE(n);t=e;}}
    uint64_t a=(uint64_t)(uintptr_t)o,g0,g1;xt_btab_span((uint8_t*)o,&g0,&g1);
    if(__atomic_load_n(&t[xt_btab_slot(g0)],__ATOMIC_RELAXED)==a)return;   /* noted already */
    for(uint64_t g=g0;g<=g1;g++)__atomic_store_n(&t[xt_btab_slot(g)],a,__ATOMIC_RELAXED);}
/* The block p points into, or 0: one noted, live, whose bytes (or its end)
   hold p. */
void* _xtc_block_find(void* p){
    uint64_t* t=__atomic_load_n(&xt_btab,__ATOMIC_SEQ_CST);if(!t)return 0;
    uint64_t a=(uint64_t)(uintptr_t)p,s=__atomic_load_n(&t[xt_btab_slot(a>>16)],__ATOMIC_RELAXED);
    if(!s||s>a||a-s>xt_btab_bytes((uint8_t*)(uintptr_t)s))return 0;
    return (void*)(uintptr_t)s;}
static void xt_btab_forget(uint8_t* o){
    uint64_t* t=__atomic_load_n(&xt_btab,__ATOMIC_SEQ_CST);if(!t)return;
    uint64_t a=(uint64_t)(uintptr_t)o,g0,g1;xt_btab_span(o,&g0,&g1);
    for(uint64_t g=g0;g<=g1;g++){uint64_t e=a;__atomic_compare_exchange_n(&t[xt_btab_slot(g)],&e,0,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);}}
unsigned long _xtc_count(void *o){return *(unsigned long*)((uint8_t*)o-XT_HDR+XT_COUNT_OFF);}
static uint8_t* xt_arena_owner(const void* p);static void xt_arena_free(void* blk);   /* the class-array arena (#636 3b), below */
int xt_cf_keep(void *o);   /* -fcheck-freed (#2000), at the end of the file */
void _xtc_dealloc(void *o){
    uint32_t m0=XT_MAGIC_AT(o);
    if(XT_IS_OBJ(m0)){
        if(m0==XT_MAGIC_OBJW)_xtc_weak_zero_for(o);
        void(*d)(void*)=(*(void(***)(void*))o)[XT_VT_DEALLOC];
        if(d){*(XT_RC_T*)((uint8_t*)o-XT_RC_BYTES)=XT_RC_DYING;d(o);}
        if(xt_cf_keep(o))return;
        free((uint8_t*)o-XT_OBJ_HDR);return;}
    _xtc_weak_zero_for(o);xt_btab_forget((uint8_t*)o);uint8_t*base=(uint8_t*)o-XT_HDR;
    unsigned long stride=*(unsigned long*)(base+XT_STRIDE_OFF);
    unsigned long count=*(unsigned long*)(base+XT_COUNT_OFF);
    void(*d)(void*)=*(void(**)(void*))(base+XT_DEALLOC_OFF);
    /* A page-aligned block holds numbers, never objects, so its dealloc slot
       is free for a ONCE hook: a GPU runtime that pinned the block for its
       copies (ParCuda.pinned) stores the unpin there, and it is called once
       with the payload before the block goes. The block's header is not its
       allocator base either (see _xtc_alloc_aligned). */
    if(*(uint32_t*)(base+XT_MAGIC_OFF)==XT_MAGIC_ALIGNED){if(d)d(o);
        /* Only a block on a page can be in the registry (a cache-line block
           of _xtc_alloc_line never is): the others skip the lock and search. */
        if(((unsigned long)o&(XT_PAGE-1))==0){_xtc_simd_unwatch(o);
            if(_xtc_simd_free_hook){long s=_xtc_simd_span(o);if(s>0)_xtc_simd_free_hook(o,(unsigned long)s);}
            xt_simd_unreg((uint8_t*)o);}free(*(void**)(base-8));return;}
    if(d){*(XT_RC_T*)((uint8_t*)o-XT_RC_BYTES)=XT_RC_DYING;for(unsigned long i=0;i<count;i++)d((uint8_t*)o+i*stride);}
    if(xt_arena_owner(base)==base){xt_arena_free(base);return;}   /* a class array (#636 3b) */
    free(base);}
#define _XT_WH(o) (*(void***)((uint8_t*)(o)-(XT_HDR-XT_WEAKH_OFF)))
/* The weak-reference intrusive list (private:docs/Design/weak-refs-intrusive.md) is the
   one piece of runtime state two xtc threads can mutate at once: registering,
   unregistering and dealloc-time zeroing all splice the same per-object chain.
   private:docs/Design/threading.md §4.4 calls this out as the thread-safety item the
   atomic refcount does NOT cover, so every list operation takes the runtime
   lock. _xt_rt_lock/unlock are a no-op until the first thread is spawned, so a
   single-threaded program pays one load and a branch, not a mutex. */
void _xt_rt_lock(void); void _xt_rt_unlock(void);
/* The intrusive weak chain keeps a back-pointer invariant: for a validly-linked
   slot, *(slot[-2]) == slot — pprev is &weak_head or &prev->next, and both hold
   `slot`. Stale bytes in a REUSED union member (a callback stored where a double
   / string / return address last sat) can leave slot[-2] non-null but BOGUS;
   the old code wrote *pp=nx straight through it and faulted in code (a return
   address unlinked as a chain node: bug 176). Verify the back-pointer first —
   a mismatch means the slot was never really linked here, so clear and bail. */
static void xt_weak_unreg(void **slot){void ***pp=(void***)slot[-2];if(!pp)return;if(*pp!=slot){slot[-2]=0;slot[-1]=0;return;}void **nx=(void**)slot[-1];*pp=nx;if(nx)nx[-2]=(void*)pp;slot[-2]=0;slot[-1]=0;}
void _xtc_weak_unregister(void **slot){_xt_rt_lock();xt_weak_unreg(slot);_xt_rt_unlock();}
/* An instance's weak-list head: a cell of its own (so slot[-2], which points
   at the head, stays valid when the table grows), found through an
   open-addressed table keyed by the object's address. Only objects a weak
   reference has pointed at are in it; all of it is under the runtime lock. */
typedef struct{void *obj;void ***cell;}xt_wtab_e;
static xt_wtab_e *xt_wtab;static unsigned long xt_wtab_cap,xt_wtab_n,xt_wtab_used;
#define XT_WTAB_DEAD ((void*)1)
static unsigned long xt_wtab_h(void *o){unsigned long x=(unsigned long)o>>3;x^=x>>17;x*=0xed5ad4bbUL;x^=x>>11;return x;}
static xt_wtab_e *xt_wtab_find(void *o){if(!xt_wtab_cap)return 0;unsigned long i=xt_wtab_h(o)&(xt_wtab_cap-1);
    for(;;){xt_wtab_e*e=&xt_wtab[i];if(e->obj==o)return e;if(!e->obj)return 0;i=(i+1)&(xt_wtab_cap-1);}}
static void xt_wtab_put(void *o,void ***cell);
static void xt_wtab_grow(void){unsigned long oc=xt_wtab_cap;xt_wtab_e*old=xt_wtab;
    xt_wtab_cap=oc?oc*2:64;while(xt_wtab_n*2>=xt_wtab_cap)xt_wtab_cap*=2;
    xt_wtab=(xt_wtab_e*)calloc(xt_wtab_cap,sizeof(xt_wtab_e));
    if(!xt_wtab){fprintf(stderr,"xcc: out of memory (weak references)\n");abort();}
    xt_wtab_n=0;xt_wtab_used=0;
    for(unsigned long i=0;i<oc;i++)if(old[i].obj&&old[i].obj!=XT_WTAB_DEAD)xt_wtab_put(old[i].obj,old[i].cell);free(old);}
static void xt_wtab_put(void *o,void ***cell){if((xt_wtab_used+1)*2>xt_wtab_cap)xt_wtab_grow();
    unsigned long i=xt_wtab_h(o)&(xt_wtab_cap-1);while(xt_wtab[i].obj&&xt_wtab[i].obj!=XT_WTAB_DEAD)i=(i+1)&(xt_wtab_cap-1);
    if(!xt_wtab[i].obj)xt_wtab_used++;xt_wtab[i].obj=o;xt_wtab[i].cell=cell;xt_wtab_n++;}
/* Head cells come from a free list, carved from blocks of 512, so a weakly
   referenced object costs no malloc and free of its own (weak_churn on a Pi 5:
   a calloc and a free each object's life were most of the side table's cost).
   A free cell's one word links the list. Under the lock. */
static void **xt_wcell_free;
static void ***xt_wcell_get(void){
    if(!xt_wcell_free){void **blk=(void**)calloc(512,sizeof(void*));
        if(!blk){fprintf(stderr,"xcc: out of memory (weak references)\n");abort();}
        for(int i=0;i<511;i++)blk[i]=(void*)&blk[i+1];blk[511]=0;xt_wcell_free=blk;}
    void **c=xt_wcell_free;xt_wcell_free=(void**)*c;*c=0;return (void***)c;}
static void xt_wcell_put(void ***c){*(void**)c=(void*)xt_wcell_free;xt_wcell_free=(void**)c;}
/* The address of obj's weak-list head, or 0 when obj is not a heap object
   (a stack instance, memory C made). Under the lock. */
static void ***xt_weak_head(void *obj,int make){
    uint32_t m=XT_MAGIC_AT(obj);
    if(m==0x58544F42U||m==XT_MAGIC_ALIGNED)return (void***)&_XT_WH(obj);
    if(!XT_IS_OBJ(m))return 0;
    xt_wtab_e*e=m==XT_MAGIC_OBJW?xt_wtab_find(obj):0;
    if(e)return e->cell;
    if(!make)return 0;
    void ***cell=xt_wcell_get();
    xt_wtab_put(obj,cell);XT_MAGIC_AT(obj)=XT_MAGIC_OBJW;return cell;}
/* An instance held inside another (a class-typed field held by value) or an
   element of an array of instances has an 8-byte header of its own that
   FORWARDS to its owner (#636): the distance back to the owner in bytes (u32
   at -8) and, where the count is, 0xC000C000. Any count from 0xC0000000 up is
   a forward, a range no live count reaches (an immortal one is 0x40000000, a
   dying one 0x80000000); the x86-64 inline paths, which add or subtract first
   and look after, can move it by a few while threads race and it stays in the
   range, and the distance is apart from it, so such a move never changes
   where it points. The same word, written natively, is 0xC000 in the 16-bit
   count at -2 of every other target, little- or big-endian, so one header
   (two stores the compiler writes) serves them all. The owner is
   the enclosing instance (which may forward again: a chain to the outermost
   one) or the array block. Retain and release through one retain and release
   the outermost owner, so a pointer to an inner instance keeps all of it
   alive. The compiler fills the headers through _xtc_fwd_init /
   _xtc_fwd_init_n as the owner is made. */
#define XT_RC_FWD     0xC000C000U
#define XT_RC_IS_FWD(c) (((c)>>30)==3U)
static uint8_t* xt_fwd_owner(uint8_t* p){
    for(int i=0;i<256;i++){uint32_t c=__atomic_load_n((uint32_t*)(p-XT_RC_BYTES),__ATOMIC_RELAXED);
        if(!XT_RC_IS_FWD(c))return p;p-=*(uint32_t*)(p-8);}
    return p;}
void _xtc_fwd_init(void* p,void* owner){uint8_t* q=(uint8_t*)p;
    *(uint32_t*)(q-8)=(uint32_t)(q-(uint8_t*)owner);*(uint32_t*)(q-4)=XT_RC_FWD;}
void _xtc_fwd_init_n(void* first,unsigned long count,unsigned long stride,void* owner){
    for(unsigned long i=0;i<count;i++)_xtc_fwd_init((uint8_t*)first+i*stride,owner);}
void _xtc_retain_fwd(void* p){uint32_t* rc=(uint32_t*)(xt_fwd_owner((uint8_t*)p)-XT_RC_BYTES);
    if(__atomic_load_n(rc,__ATOMIC_RELAXED)==0)return;          /* dying: as the inline retain */
    __atomic_fetch_add(rc,1,__ATOMIC_RELEASE);}
void _xtc_release_fwd(void* p){uint8_t* o=xt_fwd_owner((uint8_t*)p);uint32_t* rc=(uint32_t*)(o-XT_RC_BYTES);
    if(__atomic_load_n(rc,__ATOMIC_RELAXED)==0)return;
    if(__atomic_fetch_sub(rc,1,__ATOMIC_ACQ_REL)==1)_xtc_dealloc(o);}
/* #636 3b: arrays of class instances live in an ARENA, one reserved range, so
   a pointer into one (&arr[i], i >= 1, which carries bit 63 as a tag) finds
   its block in O(1) through a page map: a slab page holds blocks of one size
   class (the block is page + (off / size) * size), and a larger block spans
   whole pages, each mapped to its first. The block keeps the usual 40-byte
   header and magic, so everything that reads a header sees an ordinary block;
   _xtc_dealloc knows an arena block by its address and frees it back here. */
/* Where the arena lies is the kernel's choice: an element pointer is known by
   its tag, not its address, so nothing in compiled code depends on it. It is
   as large as the process may reserve, from 1 TB down to 1 GB: an iOS app has
   far less address space than a Mac one. */
#define XT_ARENA_BASE  ((uintptr_t)xt_arena)
#define XT_ARENA_SPAN  xt_aspan
#if defined(__APPLE__) && defined(__aarch64__)
#define XT_APAGE       16384UL          /* Apple Silicon's page; mprotect wants it */
#define XT_NORESERVE   0
#else
/* Linux and Android arm64 kernels page at 4, 16 or 64 KB (a Pi 5, Android 15,
   some servers): 64 KB is a multiple of all three, so the arena's mprotect
   always covers whole kernel pages. Small arrays share slab pages; only one
   above XT_ASLAB_MAX rounds up to it. */
#define XT_APAGE       65536UL
#define XT_NORESERVE   MAP_NORESERVE
#endif
#define XT_ASLAB_MAX   2048UL
#define XT_NCLASS      8
#define XT_MAP_SLAB    0x80000000U
#define XT_TAG         ((uintptr_t)1<<63)
/* Android and arm64 Linux use no tag. Android's allocator already tags every
   heap pointer in its top byte (0xB4: bit 63 set), and arm64 Linux does with
   memory tagging switched on, so bit 63 could not tell an element from an
   ordinary object there. The arena lies below 4 GB instead, where nothing
   else these PIE images allocate does: compiled code sends any pointer below
   4 GB here (null, small values, the arena) and keeps every heap object
   inline, and an element pointer is its plain address. */
#if defined(__aarch64__) && !defined(__APPLE__)
#define XT_LOW_ARENA 1
#else
#define XT_LOW_ARENA 0
#endif
static uint8_t* xt_arena;static uint32_t* xt_amap;static uintptr_t xt_atop;static uintptr_t xt_aspan;
static void* xt_afree[XT_NCLASS];
typedef struct xt_run{struct xt_run* next;uintptr_t pages;}xt_run;
static xt_run* xt_aruns;
static int xt_arena_reserve(void){
    if(xt_arena)return 1;
    /* XC_CLASS_ARENA_LIMIT (bytes): a smaller arena, for the tests of an array
       larger than it (tests/driver/class-array-past-arena.sh). */
    const char* lim=getenv("XC_CLASS_ARENA_LIMIT");
    uintptr_t cap=lim?(uintptr_t)strtoull(lim,0,10):0;
    cap=(cap+XT_APAGE-1)&~(uintptr_t)(XT_APAGE-1);
#if XT_LOW_ARENA
    /* Below 4 GB: up to 2 GB, at one of three hints, kept only where it landed
       wholly under 4 GB. */
    static const uintptr_t xt_hints[3]={0x10000000UL,0x40000000UL,0x80000000UL};
    for(uintptr_t span=cap?cap:(uintptr_t)1<<31;span>=(cap?cap:(uintptr_t)1<<26);span>>=1)
      for(int h=0;h<3;h++){
        void* a=mmap((void*)xt_hints[h],span,PROT_NONE,MAP_PRIVATE|MAP_ANON|XT_NORESERVE,-1,0);
        if(a==MAP_FAILED)continue;
        if((uintptr_t)a<0x10000UL||(uintptr_t)a+span>((uintptr_t)1<<32)){munmap(a,span);continue;}
#else
    for(uintptr_t span=cap?cap:(uintptr_t)1<<40;span>=(cap?cap:(uintptr_t)1<<30);span>>=1){
        void* a=mmap(0,span,PROT_NONE,MAP_PRIVATE|MAP_ANON|XT_NORESERVE,-1,0);
        if(a==MAP_FAILED)continue;
#endif
        void* m=mmap(0,(span/XT_APAGE)*sizeof(uint32_t),PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON|XT_NORESERVE,-1,0);
        if(m==MAP_FAILED){munmap(a,span);continue;}
        /* The span and the map before the base: a lookup tests the base first. */
        xt_aspan=span;xt_amap=(uint32_t*)m;__atomic_store_n(&xt_arena,(uint8_t*)a,__ATOMIC_RELEASE);return 1;}
    return 0;}
static uint8_t* xt_apages(uintptr_t n){
    for(xt_run**pp=&xt_aruns;*pp;pp=&(*pp)->next){xt_run*r=*pp;
        if(r->pages>=n){uint8_t*p=(uint8_t*)r;
            if(r->pages>n){xt_run*rest=(xt_run*)(p+n*XT_APAGE);rest->pages=r->pages-n;rest->next=r->next;*pp=rest;}
            else *pp=r->next;
            memset(p,0,n*XT_APAGE);return p;}}
    if(xt_atop+n>XT_ARENA_SPAN/XT_APAGE)return 0;
    uint8_t*p=xt_arena+xt_atop*XT_APAGE;
    if(mprotect(XT_UNTAG(p),n*XT_APAGE,PROT_READ|PROT_WRITE))return 0;
    xt_atop+=n;return p;}
static int xt_aclass(size_t b){int c=0;size_t sz=16;while(sz<b){sz<<=1;c++;}return c;}
static void* xt_arena_alloc(size_t b){
    void* r=0;_xt_rt_lock();
    if(!xt_arena_reserve())goto out;
    if(b<=XT_ASLAB_MAX){int c=xt_aclass(b);size_t sz=(size_t)16<<c;
        if(!xt_afree[c]){uint8_t*pg=xt_apages(1);if(!pg)goto out;
            xt_amap[(pg-xt_arena)/XT_APAGE]=XT_MAP_SLAB|(uint32_t)sz;
            for(size_t o=XT_APAGE-sz;;o-=sz){*(void**)(pg+o)=xt_afree[c];xt_afree[c]=pg+o;if(!o)break;}}
        r=xt_afree[c];xt_afree[c]=*(void**)r;memset(r,0,sz);}
    else{uintptr_t n=(b+XT_APAGE-1)/XT_APAGE;uint8_t*p=xt_apages(n);if(!p)goto out;
        uintptr_t first=(p-xt_arena)/XT_APAGE;for(uintptr_t i=0;i<n;i++)xt_amap[first+i]=(uint32_t)(first+1);r=p;}
out:_xt_rt_unlock();return r;}
/* The block holding p (tagged or not), or 0. No lock: a block holding p
   cannot be freed while p is held. */
static uint8_t* xt_arena_owner(const void* p){
    uintptr_t a=(uintptr_t)p&~XT_TAG;
    if(!xt_arena||a<XT_ARENA_BASE||a>=XT_ARENA_BASE+XT_ARENA_SPAN)return 0;
    uintptr_t pg=(a-XT_ARENA_BASE)/XT_APAGE;uint32_t e=xt_amap[pg];
    if(!e)return 0;
    if(e&XT_MAP_SLAB){uintptr_t sz=e&~XT_MAP_SLAB,base=XT_ARENA_BASE+pg*XT_APAGE;return (uint8_t*)(base+((a-base)/sz)*sz);}
    return (uint8_t*)(XT_ARENA_BASE+(uintptr_t)(e-1)*XT_APAGE);}
static void xt_arena_free(void* blk){
    _xt_rt_lock();
    uintptr_t pg=((uintptr_t)blk-XT_ARENA_BASE)/XT_APAGE;uint32_t e=xt_amap[pg];
    if(e&XT_MAP_SLAB){int c=xt_aclass(e&~XT_MAP_SLAB);*(void**)blk=xt_afree[c];xt_afree[c]=blk;}
    else{uintptr_t n=1;while(pg+n<xt_atop&&xt_amap[pg+n]==e)n++;
        for(uintptr_t i=0;i<n;i++)xt_amap[pg+i]=0;
        xt_run*r=(xt_run*)blk;r->pages=n;r->next=xt_aruns;xt_aruns=r;}
    _xt_rt_unlock();}
/* `new C[n]` of a class: an arena block with the usual header. An array the
   arena cannot hold (larger than what is left of it, or no arena at all) is an
   ordinary block: it works as any array does, and only a pointer to one of
   its elements is refused, by _xtc_ca_elem_check. */
void *_xtc_alloc_classarray(unsigned long count,unsigned long stride,void(*dealloc)(void*)){
    xt_size_check(count,stride);
    unsigned long b=count*stride;if(b<16)b=16;
    uint8_t*p=(uint8_t*)xt_arena_alloc(b+XT_HDR);
    if(!p)return _xtc_alloc(count,stride,dealloc);
    *(uint32_t*)(p+XT_MAGIC_OFF)=0x58544F42U;*(unsigned long*)(p+XT_STRIDE_OFF)=stride;
    *(unsigned long*)(p+XT_COUNT_OFF)=count;*(void(**)(void*))(p+XT_DEALLOC_OFF)=dealloc;
    *(void**)(p+XT_WEAKH_OFF)=0;*(XT_RC_T*)(p+XT_RC_OFF)=1;return p+XT_HDR;}
/* Before `&arr[i]` of an array of instances: the array must be in the arena,
   or a pointer to its element would count the wrong word. */
void _xtc_ca_elem_check(void* arr){
    if(!arr||xt_arena_owner(arr))return;
    fprintf(stderr,"xcc: a pointer into this array of instances is not supported: the array is larger than the class-array arena\n");
    abort();}
/* A tagged pointer (an element of a class array): its block is counted. */
static uint8_t* xt_tagged_payload(void* p){uint8_t* b=xt_arena_owner(p);return b?b+XT_HDR:0;}
/* The start of the class array that p (an element pointer, tagged or not)
   points into, or 0: for a checked build's checks (#636 3b). */
void* _xtc_classarray_block(void* p){return xt_tagged_payload(p);}
/* Without the tag (XT_LOW_ARENA) these are reached by every pointer below
   4 GB: a small value is left alone, and an object outside the arena is
   counted as the inline code would count it (its forward walk included). */
void _xtc_retain_tagged(void* p){
#if XT_LOW_ARENA
    if((uintptr_t)p<0x10000UL)return;
    uint8_t* o=xt_tagged_payload(p);if(!o){_xtc_retain_fwd(p);return;}
#else
    uint8_t* o=xt_tagged_payload(p);if(!o)return;
#endif
    uint32_t* rc=(uint32_t*)(o-XT_RC_BYTES);
    if(__atomic_load_n(rc,__ATOMIC_RELAXED)==0)return;
    __atomic_fetch_add(rc,1,__ATOMIC_RELEASE);}
void _xtc_release_tagged(void* p){
#if XT_LOW_ARENA
    if((uintptr_t)p<0x10000UL)return;
    uint8_t* o=xt_tagged_payload(p);if(!o){_xtc_release_fwd(p);return;}
#else
    uint8_t* o=xt_tagged_payload(p);if(!o)return;
#endif
    uint32_t* rc=(uint32_t*)(o-XT_RC_BYTES);
    if(__atomic_load_n(rc,__ATOMIC_RELAXED)==0)return;
    if(__atomic_fetch_sub(rc,1,__ATOMIC_ACQ_REL)==1)_xtc_dealloc(o);}
#if defined(__aarch64__)
/* The inline retain is not a call: every register may be live across it. Its
   cold tagged path (one per site) saves x0 and x30, moves the pointer into x0
   and comes here; this saves every other caller-saved register, the integer
   ones and the SIMD/FP ones, around the C retain. The pointer travels in x0,
   not x16: with the runtime in a dylib the call goes through a stub, and a
   stub may use x16 and x17 (#636 3b). The retain's own x15-x17 are scratch. */
__attribute__((naked)) void _xtc_retain_tagged_regs(void){
    __asm__ volatile(
        "stp x29, x30, [sp, #-96]!\n mov x29, sp\n"
        "stp x0, x1, [sp, #16]\n stp x2, x3, [sp, #32]\n stp x4, x5, [sp, #48]\n stp x6, x7, [sp, #64]\n stp x8, x9, [sp, #80]\n"
        "stp x10, x11, [sp, #-96]!\n stp x12, x13, [sp, #16]\n stp x14, x15, [sp, #32]\n stp x16, x17, [sp, #48]\n str x18, [sp, #64]\n"
        "stp q0, q1, [sp, #-128]!\n stp q2, q3, [sp, #32]\n stp q4, q5, [sp, #64]\n stp q6, q7, [sp, #96]\n"
        "stp q16, q17, [sp, #-256]!\n stp q18, q19, [sp, #32]\n stp q20, q21, [sp, #64]\n stp q22, q23, [sp, #96]\n"
        "stp q24, q25, [sp, #128]\n stp q26, q27, [sp, #160]\n stp q28, q29, [sp, #192]\n stp q30, q31, [sp, #224]\n"
        "bl " XT_SYM("_xtc_retain_tagged") "\n"
        "ldp q24, q25, [sp, #128]\n ldp q26, q27, [sp, #160]\n ldp q28, q29, [sp, #192]\n ldp q30, q31, [sp, #224]\n"
        "ldp q18, q19, [sp, #32]\n ldp q20, q21, [sp, #64]\n ldp q22, q23, [sp, #96]\n ldp q16, q17, [sp], #256\n"
        "ldp q2, q3, [sp, #32]\n ldp q4, q5, [sp, #64]\n ldp q6, q7, [sp, #96]\n ldp q0, q1, [sp], #128\n"
        "ldp x12, x13, [sp, #16]\n ldp x14, x15, [sp, #32]\n ldp x16, x17, [sp, #48]\n ldr x18, [sp, #64]\n ldp x10, x11, [sp], #96\n"
        "ldp x0, x1, [sp, #16]\n ldp x2, x3, [sp, #32]\n ldp x4, x5, [sp, #48]\n ldp x6, x7, [sp, #64]\n ldp x8, x9, [sp, #80]\n"
        "ldp x29, x30, [sp], #96\n ret\n");}
#endif
void _xtc_weak_register(void **slot,void *obj){
#if XT_LOW_ARENA
    if(obj&&xt_arena_owner(obj))obj=xt_tagged_payload(obj);   /* an element of a class array, known by address: its block's list (#636 3b) */
#else
    if(obj&&((uintptr_t)obj&XT_TAG))obj=xt_tagged_payload(obj);   /* an element of a class array: its block's list (#636 3b) */
#endif
    if(obj&&(uintptr_t)obj>=0x10000&&XT_RC_IS_FWD(*(uint32_t*)((uint8_t*)obj-XT_RC_BYTES)))obj=xt_fwd_owner((uint8_t*)obj);   /* an inner instance: its owner's list (#636) */
    _xt_rt_lock();xt_weak_unreg(slot);void ***hd=obj?xt_weak_head(obj,1):0;if(!hd){_xt_rt_unlock();return;}void **nx=*hd;slot[-2]=(void*)hd;slot[-1]=(void*)nx;if(nx)nx[-2]=(void*)&slot[-1];*hd=slot;_xt_rt_unlock();}
void *_xtc_weak_load(void **slot){return *slot;}
/* Zero every weak slot naming obj. An instance's entry is found once and
   taken out as its slots are zeroed. */
static void xt_weak_zero_list(void ***hd){void **s=*hd;while(s){void **nx=(void**)s[-1];*s=0;s[-2]=0;s[-1]=0;s=nx;}*hd=0;}
void _xtc_weak_zero_for(void *obj){if(!obj)return;_xt_rt_lock();
    uint32_t m=XT_MAGIC_AT(obj);
    if(m==XT_MAGIC_OBJW){xt_wtab_e*e=xt_wtab_find(obj);
        if(e){void ***hd=e->cell;e->obj=XT_WTAB_DEAD;e->cell=0;xt_wtab_n--;xt_weak_zero_list(hd);xt_wcell_put(hd);}}
    else if(m==0x58544F42U||m==XT_MAGIC_ALIGNED)xt_weak_zero_list((void***)&_XT_WH(obj));
    _xt_rt_unlock();}
/* `write` comes from <unistd.h>, included below with the file helpers. It used
   to be declared here by hand, which made the header's own declaration a
   redefinition and stopped this file compiling on its own — inconvenient,
   since support/arm64/runtime/rt-macos.s is GENERATED from it. */
#include <unistd.h>
#include <errno.h>
void _putc(uint8_t c){char b=(char)c;write(1,&b,1);}
static void _emit(const char*b){unsigned long n=0;while(b[n])n++;write(1,b,n);}
static void _xtc_truncf(double v,uint8_t p){char b[64];snprintf(b,sizeof b,"%.*f",(int)(p+1),v);unsigned long L=0;while(b[L])L++;if(L)b[L-1]=0;_emit(b);}
void _xtc_pf(float f){char b[64];snprintf(b,sizeof b,"%.6f",(double)f);_emit(b);}
void _xtc_pd(double d){char b[64];snprintf(b,sizeof b,"%.10f",d);_emit(b);}
void _xtc_pfp(float f,uint8_t p){if(!p){char b[64];snprintf(b,sizeof b,"%.6f",(double)f);_emit(b);}else _xtc_truncf((double)f,p);}
void _xtc_pdp(double d,uint8_t p){if(!p){char b[64];snprintf(b,sizeof b,"%.10f",d);_emit(b);}else _xtc_truncf(d,p);}
float _xm_sqrtf(float x){return sqrtf(x);} double _xm_sqrt(double x){return sqrt(x);}
float _xm_sinf(float x){return sinf(x);} double _xm_sin(double x){return sin(x);}
float _xm_cosf(float x){return cosf(x);} double _xm_cos(double x){return cos(x);}
float _xm_tanf(float x){return tanf(x);} double _xm_tan(double x){return tan(x);}
float _xm_atanf(float x){return atanf(x);} double _xm_atan(double x){return atan(x);}
float _xm_lnf(float x){return logf(x);} double _xm_ln(double x){return log(x);}
float _xm_expf(float x){return expf(x);} double _xm_exp(double x){return exp(x);}
float _xm_powf(float a,float b){return powf(a,b);} double _xm_pow(double a,double b){return pow(a,b);}
// The rest of Math's functions (#1469), the platform's libm with its IEEE /
// Annex F edge behaviour. isNaN, isFinite and the exact roundings (floor,
// ceil, round, trunc) are in Math.xc: clang turns those into frint
// instructions, and they need no library.
float _xm_asinf(float x){return asinf(x);} double _xm_asin(double x){return asin(x);}
float _xm_acosf(float x){return acosf(x);} double _xm_acos(double x){return acos(x);}
float _xm_atan2f(float y,float x){return atan2f(y,x);} double _xm_atan2(double y,double x){return atan2(y,x);}
float _xm_sinhf(float x){return sinhf(x);} double _xm_sinh(double x){return sinh(x);}
float _xm_coshf(float x){return coshf(x);} double _xm_cosh(double x){return cosh(x);}
float _xm_tanhf(float x){return tanhf(x);} double _xm_tanh(double x){return tanh(x);}
float _xm_log10f(float x){return log10f(x);} double _xm_log10(double x){return log10(x);}
float _xm_log2f(float x){return log2f(x);} double _xm_log2(double x){return log2(x);}
float _xm_hypotf(float x,float y){return hypotf(x,y);} double _xm_hypot(double x,double y){return hypot(x,y);}
float _xm_cbrtf(float x){return cbrtf(x);} double _xm_cbrt(double x){return cbrt(x);}
float _xm_fmodf(float x,float y){return fmodf(x,y);} double _xm_fmod(double x,double y){return fmod(x,y);}
// ── Time / PRNG (ported from support/arm64/runtime/libxt.c) ──
#include <time.h>
static int xt_rand_seeded=0;
static void xt_rand_init(void){if(!xt_rand_seeded){srandom(1u);xt_rand_seeded=1;}}
void _xt_srand(uint32_t seed){srandom(seed);xt_rand_seeded=1;}
uint32_t _xt_rand_u32(void){xt_rand_init();return ((uint32_t)random()<<16)^(uint32_t)random();}
float _xt_rand_f(void){xt_rand_init();return 0.5f+((float)random()/((float)RAND_MAX+1.0f))*0.5f;}
double _xt_rand_d(void){xt_rand_init();return 0.5+((double)random()/((double)RAND_MAX+1.0))*0.5;}
static double xt_clk_origin;
static double xt_now_secs(void){struct timespec ts;clock_gettime(CLOCK_MONOTONIC,&ts);return (double)ts.tv_sec+(double)ts.tv_nsec*1e-9;}
void _xt_clk_reset(void){xt_clk_origin=xt_now_secs();}
uint32_t _xt_clk_ticks(void){return (uint32_t)((xt_now_secs()-xt_clk_origin)*1.0e6);}
void _xt_clk_delay(uint32_t jiffies){double s=(double)jiffies/60.0;struct timespec req;req.tv_sec=(time_t)s;req.tv_nsec=(long)((s-(double)req.tv_sec)*1.0e9);nanosleep(&req,(struct timespec*)0);}
// ── bank regions (from arm64StubSourceEx) ──
static void *_xtc_bank_regions[3][256]={{0}};
void *_xtc_bank(uint8_t type,uint8_t idx){if(type>1)return 0;if(!_xtc_bank_regions[type][idx])_xtc_bank_regions[type][idx]=calloc(1,12288);return _xtc_bank_regions[type][idx];}
// ── Files, argv, exit (self-hosting M4; mirrored in support/arm64/runtime/libxt.c) ──
// A compiler written in xtc has to open its input and see its command line.
// Files are integer HANDLES so no xtc declaration names a host FILE*.
//
// NOTE the argv globals are filled by crt-macos.s, NOT by a constructor: the
// self-hosted link path has no __mod_init_func processing, so a constructor here
// would silently never run. The clang path's libxt.c does use a constructor,
// because there the crt is libSystem's.
#include <unistd.h>
#define XT_MAX_FILES 8
static FILE *xt_files[XT_MAX_FILES];
// The table is shared by every thread: a program's own threads, and the par
// runtime's warm-up, which reads the program's settings while main goes on
// (#1709). A slot is claimed by compare-and-swap and given up by exchange, and
// each call reads its handle once, so two threads never share a slot and a
// close on one thread never leaves another with a null FILE*.
static FILE *xt_file_get(int32_t h){return (h<0||h>=XT_MAX_FILES)?0:__atomic_load_n(&xt_files[h],__ATOMIC_SEQ_CST);}
int32_t _xt_file_open(const char *path,const char *mode){FILE*f=fopen(path,mode);if(!f)return -1;
    for(int i=0;i<XT_MAX_FILES;i++){FILE*e=0;if(__atomic_compare_exchange_n(&xt_files[i],&e,f,0,__ATOMIC_ACQ_REL,__ATOMIC_RELAXED))return i;}
    fclose(f);return -1;}
// A read that fails is -1, not 0: fopen opens a directory on macOS and fread
// then reads nothing with the error set, which looked like an empty file
// (Files.readText gave "" where Linux gives null, #476).
int32_t _xt_file_read(int32_t h,uint8_t *buf,uint32_t n){FILE*f=xt_file_get(h);if(!f)return -1;size_t got=fread(buf,1,(size_t)n,f);if(got==0&&ferror(f))return -1;return (int32_t)got;}
int32_t _xt_file_write(int32_t h,const uint8_t *buf,uint32_t n){FILE*f=xt_file_get(h);if(!f)return -1;return (int32_t)fwrite(buf,1,(size_t)n,f);}
void _xt_file_close(int32_t h){if(h<0||h>=XT_MAX_FILES)return;FILE*f=__atomic_exchange_n(&xt_files[h],(FILE*)0,__ATOMIC_ACQ_REL);if(f)fclose(f);}
int32_t _xt_file_size(const char *path){FILE*f=fopen(path,"rb");if(!f)return -1;if(fseek(f,0,SEEK_END)!=0){fclose(f);return -1;}long n=ftell(f);fclose(f);return (n<0)?-1:(int32_t)n;}
int32_t _xt_file_exists(const char *path){FILE*f=fopen(path,"rb");if(!f)return 0;fclose(f);return 1;}

// The environment, read-only. A shipped compiler has to find things a user
// names by convention rather than by flag — the signing-key cache under
// $HOME/.xcc first among them — and without this the xtc driver had no way to
// ask, so the path had to be passed on every command line.
//
// Read-only on purpose: setting a variable in a process that is about to write
// a file helps nobody, and the surface stays one function.
const char *_xt_getenv(const char *name){ const char *v = getenv(name); return v ? v : ""; }

// Create a directory (and tolerate one that already exists). The signing-key
// cache lives under $HOME/.xcc, which on a fresh machine is not there yet — and
// a compiler that can generate a key but not the directory to put it in has
// only moved the failure.
int32_t _xt_mkdir(const char *path){
    if (mkdir(path, 0700) == 0) return 1;
    return (errno == EEXIST) ? 1 : 0;
}


// Mark a file executable (0755). The clang-path runtime (support/arm64/runtime/
// libxt.c) carries the same primitive: the two runtimes are alternative bodies
// for ONE contract, so a name added to either has to be added to both, or the
// self-hosted link fails to resolve it while the clang link succeeds.
#include <sys/stat.h>
int32_t _xt_file_chmod_exec(const char *path){return chmod(path,0755)==0?1:0;}
// The globals are STATIC and reached through _xt_set_args, which crt-macos.s
// calls with the (argc, argv) the LC_MAIN entry was handed. A non-static global
// would be interposable, so clang addresses it through the GOT — and the
// in-house assembler has no GOT relocation. Static keeps it adrp/add direct.
static int    xt_argc_v;
static char **xt_argv_v;
/* The stack canary (the back ends' frames with a local array or a taken
   address): a random word stored between those locals and the saved registers
   on entry and compared on every return. Its low byte is zero, as glibc's is,
   so a string copy cannot write the whole of it back. Every crt calls
   _xt_stack_guard_init first, before _xt_set_args (which must leave argc and
   argv alone: the crt used to rely on x0/x1 surviving it). */
/* Hidden: clang otherwise reaches it through the GOT, and the in-house linker
   gives a local symbol no GOT entry (rt-checked.c's __xt_ms_fns, the same). */
__attribute__((visibility("hidden"))) unsigned long __xt_stack_guard;
void _xt_stack_guard_init(void){unsigned long g=0;arc4random_buf(&g,sizeof g);g&=~0xFFUL;if(!g)g=0x5854434b53000000UL;__xt_stack_guard=g;}
void __xt_stack_fail(void){fprintf(stderr,"xcc: stack smashing detected (a local array was written past its end)\n");abort();}
void _xt_set_args(int argc,char **argv){xt_argc_v=argc;xt_argv_v=argv;}
int32_t _xt_argc(void){return (int32_t)xt_argc_v;}
const char *_xt_argv(int32_t i){static const char*empty="";if(i<0||i>=xt_argc_v||!xt_argv_v)return empty;return xt_argv_v[i];}
/* A drain at exit (#1322): par's deferred GPU runs finish, and an error one
   of them raised (a divide by zero in a GPU block) is reported, before the
   process ends, however it ends. Cleared before it runs: the drain may itself
   end the process (status 70), and that exit must not drain again. */
static void *xt_exit_drain_code,*xt_exit_drain_recv;
void _xtc_on_exit_drain(void *code,void *recv){xt_exit_drain_recv=recv;xt_exit_drain_code=code;}
static void xt_exit_drain(void){void*c=xt_exit_drain_code;if(!c)return;xt_exit_drain_code=0;((void(*)(void*))c)(xt_exit_drain_recv);}
void _xt_exit(int32_t code){xt_exit_drain();fflush(NULL);_exit((int)code);}
/* exit waits for the GPU warm-up (#1283): par opens the GPU on a thread of its
   own (#230), and exit() must not run the atexit handlers while that thread is
   inside the driver (Mesa's Vulkan frees its process name in one). Par marks
   the opening; the start code waits after main returns, bounded at 5 s. */
static int32_t xt_warm_busy;
void _xtc_warm_busy(int32_t on){__atomic_store_n(&xt_warm_busy,on,__ATOMIC_SEQ_CST);}
void _xtc_exit_wait(void){xt_exit_drain();for(int i=0;i<5000&&__atomic_load_n(&xt_warm_busy,__ATOMIC_SEQ_CST);i++)usleep(1000);}

// Case-sensitive existence test. macOS filesystems are case-PRESERVING but
// case-insensitive, so a plain fopen("Sort.xc") happily opens a file actually
// named sort.xc — and the preprocessor would then import the user's own source
// as the "Sort library". Listing the directory and comparing the name byte for
// byte is the only way to ask the real question.
#include <dirent.h>
int32_t _xt_file_exists_exact(const char *path){
    const char *slash=strrchr(path,'/');
    const char *name=slash?slash+1:path;
    char dir[1024];
    if(slash){size_t n=(size_t)(slash-path);if(n>=sizeof dir)return 0;memcpy(dir,path,n);dir[n]=0;if(n==0){dir[0]='/';dir[1]=0;}}
    else {dir[0]='.';dir[1]=0;}
    DIR *d=opendir(dir);
    if(!d)return 0;
    struct dirent *e;
    int32_t found=0;
    while((e=readdir(d))!=0){if(strcmp(e->d_name,name)==0){found=1;break;}}
    closedir(d);
    return found;
}


// ── Threading (private:docs/Design/threading.md Phase 2) ──
// The bodies are shared verbatim with the clang-path runtime; see the header of
// the included file for why the include path differs between the two.
#include "../../../support/generic/runtime/xt-threads.c"

// ── Float dispatch (--simd=auto) ──
// The level the dispatched functions run at, picked once at load: 0 base
// (ARMv8.0), 1 fp16 (FEAT_FP16 half arithmetic); -1 until a dispatched
// program's constructor has run. XC_SIMD=base|fp16 forces a level for one run;
// asking for fp16 on a machine without it falls back to base, with a line on
// stderr, and never faults. macOS answers through hw.optional.arm.FEAT_FP16,
// Linux and Android through AT_HWCAP's FPHP and ASIMDHP bits. The table holds
// {slot, base, fp16} per function, as the code generator emits it.
#ifdef __APPLE__
#include <sys/sysctl.h>
#else
#include <sys/auxv.h>
#endif
int32_t _xt_simd_level = -1;
static int xt_cpu_fp16(void){
#ifdef __APPLE__
    int v = 0; size_t n = sizeof v;
    return sysctlbyname("hw.optional.arm.FEAT_FP16", &v, &n, 0, 0) == 0 && v;
#else
    unsigned long h = getauxval(16);                  /* AT_HWCAP */
    return (h & (1UL << 9)) && (h & (1UL << 10));     /* HWCAP_FPHP, HWCAP_ASIMDHP */
#endif
}
/* FEAT_DIT, data independent timing (#1040, rule 6): a `:constantTime`
   function's prologue sets PSTATE.DIT where this byte says the CPU has it
   (writing DIT without the feature faults), and its epilogue puts the
   caller's back. Every arm64 crt calls _xt_dit_init at start, after the
   stack guard. Hidden, as __xt_stack_guard is. */
#if defined(__aarch64__)
__attribute__((visibility("hidden"))) unsigned char __xt_has_dit;
void _xt_dit_init(void){
#ifdef __APPLE__
    int v = 0; size_t n = sizeof v;
    if (sysctlbyname("hw.optional.arm.FEAT_DIT", &v, &n, 0, 0) == 0 && v) __xt_has_dit = 1;
#else
    if (getauxval(16) & (1UL << 24)) __xt_has_dit = 1;  /* AT_HWCAP, HWCAP_DIT */
#endif
}
#endif
void _xt_simd_select(void **table, uint32_t n){
    int has = xt_cpu_fp16(), lvl = has;
    const char *want = getenv("XC_SIMD");
    if (want && strcmp(want, "base") == 0) lvl = 0;
    else if (want && strcmp(want, "fp16") == 0 && !has)
        fputs("xc: XC_SIMD=fp16, but this machine has no FP16 arithmetic; using base\n", stderr);
    _xt_simd_level = lvl;
    for (uint32_t i = 0; i < n; i++) *(void **)table[3 * i] = table[3 * i + 1 + lvl];
}

// An integer divide or remainder by zero in an xc program (the compiler tests
// the divisor before the instruction): the site, then exit status 70.
/* One error report, and the earliest (#1596, #1597). The first thread to
   report takes the report, and first drains par's deferred GPU runs: a
   division by zero a pending block raised came before this one, so the drain
   reports it (re-entering here on the same thread) and the process ends
   there. Any other thread that reports meanwhile, as the other lanes of a par
   block on the CPU do, waits for the process to end. */
uint32_t _xt_thread_self_id(void);
static uint32_t xt_dz_owner;
/* The par runtime's hook (#1923): a lane of a CPU block that divides by zero
   records its site there and stops, and the block reports the trap a serial
   run meets first. It returns at once on a thread that runs no block. */
static void *xt_dz_hook_code,*xt_dz_hook_recv;
void _xt_div_zero(const char *site){{void*h=xt_dz_hook_code;if(h)((void(*)(void*,const char*))h)(xt_dz_hook_recv,site);}uint32_t me=_xt_thread_self_id()+1u,was=0;if(!__atomic_compare_exchange_n(&xt_dz_owner,&was,me,0,__ATOMIC_SEQ_CST,__ATOMIC_SEQ_CST)&&was!=me){for(;;)usleep(100000);}if(was==0)xt_exit_drain();fflush(NULL);fprintf(stderr,"xcc: %s: integer division by zero\n",site);_exit(70);}

/* The free hook's setter (see _xtc_simd_free_hook), for a runtime written in
   xc. At the end of the file, so adding it renumbers none of the code above. */
void _xtc_simd_set_free_hook(void (*f)(void *payload,unsigned long bytes)){_xtc_simd_free_hook=f;}

/* A range registered with _xtc_simd_register that is going without the
   aligned free (a mapped file at its unmap): it leaves the registry as a
   freed block does, the write watch lifted and the free hook called first
   (outside the runtime lock), so a device buffer over it goes too. */
void _xtc_simd_unregister(void *p){if(!p)return;_xtc_simd_unwatch(p);
    if(_xtc_simd_free_hook){long s=_xtc_simd_span(p);if(s>0)_xtc_simd_free_hook(p,(unsigned long)s);}
    xt_simd_unreg((uint8_t*)p);}

/* The divide-by-zero hook's setter (#1923), for the par runtime, which is xc.
   At the end of the file, so adding it renumbers none of the code above. */
void _xtc_on_div_zero(void *code,void *recv){xt_dz_hook_recv=recv;xt_dz_hook_code=code;}

/* -fcheck-freed (#2000): a test build's main turns this on first. A freed
   object (one with a vtable: the 8-byte header) is then kept rather than
   given back, its payload poisoned and its header marked XTOD, on a bounded
   list (XC_FREED_QUARANTINE megabytes, 64 by default) whose oldest block is
   really freed when it is full. Every use the compiler checks calls
   _xtc_check_live, which traps on such an object: the class, where it was
   used, and the release that freed it (_xtc_freed_site, which the compiler
   calls before each release in such a build, and which traps on a release of
   a freed object). At the end of the file, so
   adding it renumbers none of the code above. */
#ifdef __APPLE__
#include <malloc/malloc.h>
#define XT_CF_USABLE(b) malloc_size(b)
#else
#include <malloc.h>
#define XT_CF_USABLE(b) malloc_usable_size(b)
#endif
#define XT_MAGIC_FREED 0x58544F44U   /* "XTOD": not XT_IS_OBJ, so nothing treats it as live */
#define XT_CF_SLOTS 65536u
static int xt_cf_on;
static size_t xt_cf_cap;
static const char *xt_cf_rel;        /* the release about to run */
static void *xt_cf_blk[XT_CF_SLOTS];
static const char *xt_cf_where[XT_CF_SLOTS];
static size_t xt_cf_len[XT_CF_SLOTS];
static uint32_t xt_cf_at,xt_cf_lk;
static size_t xt_cf_held;
static void xt_cf_lock(void){while(__atomic_exchange_n(&xt_cf_lk,1u,__ATOMIC_ACQUIRE))usleep(1);}
static void xt_cf_unlock(void){__atomic_store_n(&xt_cf_lk,0u,__ATOMIC_RELEASE);}
void _xtc_freed_check_on(void){
    const char *e=getenv("XC_FREED_QUARANTINE");unsigned long mb=e&&*e?strtoul(e,0,10):64;
    xt_cf_cap=(size_t)(mb?mb:1)<<20;xt_cf_on=1;}
void _xtc_check_live(void *o,const char *site,const char *cls);
/* Before a release: a freed object traps (released again), else the site is
   the one the next object to die is freed by. A temporary's slot holds a
   poison word where nothing is pending (#2000): 0x00000BADF00DF00D, never set
   on this path; 0x00000DEADF00DF00D, already released. */
void _xtc_freed_site(void *o,const char *site){
    uintptr_t u=(uintptr_t)o;
    if(u==(uintptr_t)0x00000BADF00DF00DULL||u==(uintptr_t)0x00000DEADF00DF00DULL){
        fflush(NULL);
        fprintf(stderr,"xcc: %s: release of an object that was %s\n",site,
                u==(uintptr_t)0x00000BADF00DF00DULL?"never set on this path":"already released");
        _exit(70);}
    if(xt_cf_on&&o&&XT_MAGIC_AT(o)==XT_MAGIC_FREED)_xtc_check_live(o,site,"object");
    xt_cf_rel=site;}
int xt_cf_keep(void *o){
    if(!xt_cf_on)return 0;
    uint8_t *b=(uint8_t*)o-XT_OBJ_HDR;size_t n=XT_CF_USABLE(b);
    if(n<=XT_OBJ_HDR||n>xt_cf_cap/4)return 0;
    memset(o,0xA5,n-XT_OBJ_HDR);*(uint32_t*)b=XT_MAGIC_FREED;
    void *out[8];int no=0;
    xt_cf_lock();
    uint32_t i=xt_cf_at++%XT_CF_SLOTS;
    if(xt_cf_blk[i]){out[no++]=xt_cf_blk[i];xt_cf_held-=xt_cf_len[i];}
    xt_cf_blk[i]=b;xt_cf_where[i]=xt_cf_rel;xt_cf_len[i]=n;xt_cf_held+=n;xt_cf_rel=0;
    /* Over the cap: the oldest go (a few at a time; the next keep goes on). */
    for(uint32_t k=1;xt_cf_held>xt_cf_cap&&no<8&&k<XT_CF_SLOTS;k++){
        uint32_t j=(i+k)%XT_CF_SLOTS;
        if(xt_cf_blk[j]){out[no++]=xt_cf_blk[j];xt_cf_held-=xt_cf_len[j];xt_cf_blk[j]=0;}}
    xt_cf_unlock();
    for(int k=0;k<no;k++)free(out[k]);
    return 1;}
void _xtc_check_live(void *o,const char *site,const char *cls){
    if(!o||!xt_cf_on||XT_MAGIC_AT(o)!=XT_MAGIC_FREED)return;
    uint8_t *b=(uint8_t*)o-XT_OBJ_HDR;const char *w=0;
    xt_cf_lock();for(uint32_t i=0;i<XT_CF_SLOTS;i++)if(xt_cf_blk[i]==b){w=xt_cf_where[i];break;}xt_cf_unlock();
    fflush(NULL);
    if(w)fprintf(stderr,"xcc: %s: use of a freed %s (freed by the release at %s)\n",site,cls,w);
    else fprintf(stderr,"xcc: %s: use of a freed %s\n",site,cls);
    _exit(70);}

/* Set from xcplugin1_open in a plain plugin image (plugin-abi.md §3). */
void _xtc_set_plain_plugin(int on){xt_plain_plugin=on;}
