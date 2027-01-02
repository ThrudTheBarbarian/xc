// ParDevice.xc — where each `par` block runs, for the targets with a GPU
// runtime (ParMetal.xc on macOS, ParCuda.xc on Windows): the choice between
// the CPU and the GPU, the record auto keeps, XC_PAR_REPORT, and the reading
// of a kernel's header line,
//   // xcpar size=<bytes> lo=<off> hi=<off> buf=<off>:<own-ivar>:<elem-bytes>…
//            glob=<name>:<elem-bytes>… red=<off>:<bytes>[:<stride>]…
// which says where the block object keeps lo, hi, each captured array, each
// global it uses and each reduction. The GPU runtimes share all of it, and
// differ only in how they compile a kernel, move the data and launch.
//
// From 0.73 auto's choices are KEPT, in the program's own settings store
// (Settings.standard(<program name>)), so the measuring is paid once per
// machine rather than on every run. Two tables:
//
//   par.<block> = cpu | gpu | auto | <N>     the user's: read, never written;
//   par = …                                  <N> runs the block on the GPU from
//                                            N items up. `par` is every block.
//   par.learned.<hw>.<block>.<code> = <cpuUpTo>,<gpuFrom>
//                                            auto's: the largest size the CPU
//                                            won at and the smallest the GPU
//                                            won at (-1: none yet).
//
//   par.defer.<gpu>.<block>.<code>.<api>.b<band> = wait | defer
//                                            auto's: whether the block's GPU
//                                            runs defer on that interface
//                                            (#1692), or its periods each way
//                                            and how many were timed.
//
// <hw> hashes the GPU (interface, name, ids) and the CPU (model, threads), so
// a different GPU learns afresh and the old one's entries wait for it; <code>
// hashes the block's GPU version, so a changed block learns afresh. A size
// outside the learned bounds is decided without measuring; one between them
// is measured (sizes within a factor of two count as one) and narrows them.
// The order (owner 2026-10-31): XC_PAR, then the user's settings (par.<block>,
// then par), then the program's Par.device, then the block's :device, then
// auto: the learned table, then measuring.
#import "Settings.xc"
#import "Process.xc"
// The compiler version, which keys the learned-choice cache below so a new
// release re-learns (a changed code generator can move the CPU/GPU crossover).
// A plain source constant, NOT a predefined macro: the self-host differentials
// build the port compiler without a version define, and a predefine would then
// differ from the reference and break lib-diff on every par library. Bumped
// with VERSION each release (release-checklist). A re-issue of a version
// changes it too: 0.85's re-issue generates different code (and kernels), so
// its learned choices, and the xcd daemons it works with, are its own.
#define PAR_CACHE_VER "1.1"
#if !ARCH_wasm32
// Wall-clock epoch seconds, stamped into each learned record so a future
// `xcc --par-forget-before <date>` can prune by age. Monotonic clocks (what
// the timing path uses) cannot date a record; time() can, and is in every
// native C library. wasm32 has no C library and does not keep the cache.
i64 time(pointer t);
#endif
// memcpy and memset: the C library's, or on wasm32 (which has none) a byte at
// a time; one file declares them for the runtime and for programs (#1526).
#import "CMem.xc"
#if !ARCH_wasm32
// The tensor expression each thread's kernel computes (siteSet).
#import "ThreadLocal.xc"
#endif
// The par runtime's own classes it takes (ParChunk, ParHead). In a program
// Par.xc imports this file through its device runtimes, before declaring
// them, and this import is then a no-op: the unit has them already. Read on
// its own (the sema, ast and IR differentials read every library file so),
// it brings them itself. An undeclared ParChunk* used to read as void*
// (#1755).
#import "Par.xc"
// The GPU here is across a bus (CUDA, or a discrete Vulkan card): every
// array a block uses is copied there and back around a run. Set by the
// device runtimes when they start; a unified-memory GPU (Metal, an
// integrated Vulkan GPU) leaves it false.
bool gParGpuDiscrete;

// CUDA's driver beside Vulkan: on Windows, and on Linux in a dynamically
// linked program, the one that can load libcuda.so.1 (Par.xc and ParTiles.xc
// spell the same condition out, as they can be read before this file).
#if (OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)) && !PAR_CPU_ONLY
#define PAR_CUDA 1
#endif
#if OS_windows
i32 QueryPerformanceCounter(i64* count);
i32 QueryPerformanceFrequency(i64* perSecond);
i32 GlobalMemoryStatusEx(pointer status);
pointer memset(pointer dst, i32 c, u64 n);
#elif ARCH_x86_64 || OS_linux || ARCH_wasm32 || OS_android
// Linux's monotonic clock (on wasm32, the loader's, in the same form).
struct _ParTimespec { i64 sec; i64 nsec; }
i32 clock_gettime(i32 clock, pointer ts);
#if !ARCH_wasm32
i32 sysinfo(pointer info);
pointer memset(pointer dst, i32 c, u64 n);
#endif
#elif ARCH_armv7
// XTOS: libc's gettimeofday, newlib's 64-bit seconds and microseconds (#718).
struct _ParTimeval { i64 sec; i32 usec; i32 pad; }
i32 gettimeofday(pointer tv, pointer tz);
#else
// Darwin's monotonic clock, in nanoseconds, and the CPU's model for the
// hardware key.
u64 clock_gettime_nsec_np(i32 clock);
i32 sysctlbyname(u8* name, pointer oldp, u64* oldlenp, pointer newp, u64 newlen);
#endif

// Each block seen so far: the device it was set to (0 auto, 1 CPU, 2 GPU)
// and, for auto, what each device took. A block is its name (the parName()
// string) and its source (slotOf): blocks the compiler writes, such as the
// kernels of tensor expressions, share a few names, and each is measured,
// learned and kept apart (its learned record's key holds its source too).
// Arrays of a record per block hold PAR_SLOTS records; those with several
// per block, a multiple of it. A block past them all takes the last record,
// which runs every block it holds on the CPU with nothing measured (choose).
#define PAR_SLOTS 256
u8* gParBlock[256];
u8* gParBlockSrc[256];       // its source (slotOf); null for a name alone (setDevice)
i64 gParOneUpTo[256];   // one CPU thread for runs of up to this many items (-1 none)
i32 gParSet[256];
i64 gParGpuUs[256];
i64 gParCpuUs[256];
u32 gParGpuRuns[256];    // runs so far on each device: the first is a warm-up
u32 gParCpuRuns[256];
// The names the report gives a tensor expression's blocks (ParDevice.shown):
// a block's last site, and each site and block name with the text made of
// the two.
u8* gParSlotSite[256];   // a block's last site, for a report from another thread (a GPU's completion)
u8* gParShownSite[32];
u8* gParShownName[32];
String* gParShownText[32];
u32 gParShown;
u32 gParBlocks;
i32 gParAll;            // Par.device("par", …): every block without its own
// The kept choices (see the top): the user's setting per block (0 unread, 1
// cpu, 2 gpu, 3 auto, 4 from gParUserN items up, 5 none), the learned bounds
// (-1 none) and whether they were read, the size being measured, the last size.
i32 gParUser[256];
i64 gParUserN[256];
i64 gParCpuUpTo[256];
i64 gParGpuFrom[256];
// The tile queue's two sets (par-tiles-and-devices.md step 3): "gpus" is
// every GPU worker, "all" is those and the CPU pool. Measured after the
// CPU and the one GPU, learned as the size each wins from.
i64 gParGpusUs[256];
i64 gParAllUs[256];
u32 gParGpusRuns[256];
u32 gParAllRuns[256];
i64 gParGpusFrom[256];
i64 gParAllFrom[256];
u32 gParGpuWorkers;     // GPU workers in the default set (ParTiles tells)
// The third queue set (2026-10-17): the GPUs on other machines alone (xcd),
// where one is far faster than this machine's own (an integrated GPU beside
// a remote RTX: "GPUs" let the slow one hold the fast one back).
i64 gParRemUs[256];
u32 gParRemRuns[256];
i64 gParRemFrom[256];
// The CPU on one thread (issue 9): a bandwidth-bound block can be faster on
// one thread than on all of them (saxpy on a Pi 5: 24.5 ms against 30.7).
// Auto times it after the CPU's own timed run; the CPU's figure is the better
// of the two, and gParCpuOne says the one thread won (saved as `,one` in the
// learned record). gParOneNow: the run in progress is that one-thread run.
i64 gParCpu1Us[256];
bool gParCpuOne[256];
bool gParOneNow[256];
bool gParRateKept[256];          // noteCpuRate has looked at block i this run (#230)
u32 gParRemoteWorkers;  // remote GPU workers in the default set (ParTiles tells)
// Measurements in progress, kept across processes of the program: up to four
// size bands a block, each the size measured and the four candidates' times.
i64 gParProgN[1024];
i64 gParProgUs[5120];   // five candidates an entry: cpu, gpu, gpus, all, remote
i64 gParProgCpu1[1024];  // and the one-thread run's, which the record carries last
u32 gParProgCount[256];
bool gParLearned[256];
// A block's two GPU kernels (#6): which one auto keeps per block and device
// (0 not known, 1 plain, 2 trips), which one a measuring run is timing (0
// none), and the two times (-1 not yet; [i*2] plain, [i*2+1] trips). The
// slot of the block being run, for wantsTrips, which sees only its source.
u32 gParVarKept[256];
u32 gParVarNow[256];
i64 gParVarUs[512];
bool gParVarRead[256];
// Whether a block's GPU runs defer (#1692), learned per block and device as
// the kernel above is: 0 not known, 1 wait, 2 defer; the host's blocked time
// each way ([i*2] waiting, [i*2+1] deferred; -1 not yet); the way the block's
// next run is timed (0 not timing, 1 waiting, 2 deferred). What is timed is
// the block's period: the host's time from one GPU run of the block to its
// next, everything the program did in between included (the read of the
// result, other blocks, the drain). A deferred run's own time cannot show
// what deferring gains, which is the host going on meanwhile, and splitting
// the drain's wait among the runs it ends puts the gain on whichever ends
// last. Kept per block and the interface the run went through (gParRanApi),
// so one block learns on CUDA and on Vulkan apart.
#define PAR_DEFER_TRIES 4
// A deferred way's window goes on past PAR_DEFER_TRIES periods until a drain
// has landed in it, up to this many (a block whose runs never drain until the
// program ends has no drain to wait for).
#define PAR_DEFER_SPAN 64
// A kept choice is timed again after this many of the block's runs at that
// size.
#define PAR_DEFER_RECHECK 1024
// A process starts one trial, and another only once this many GPU runs have
// passed since its last one ended: a short run (a benchmark, a test) stays
// close to the back ends' defaults, and a long one still learns its blocks.
#define PAR_DEFER_TRIAL_GAP 256
// A way other than the back end's default is kept only when its mean period
// is at least this much shorter (in percent): a near tie on a busy machine
// keeps the default.
#define PAR_DEFER_MARGIN 5
// [(block*3 + interface)*PAR_DEFER_BANDS + size band]: interface 0 Metal (or
// the only one), 1 CUDA, 2 Vulkan; the band from the run's items (deferBand).
#define PAR_DEFER_BANDS 8
u32 gParDefKept[6144];
i64 gParDefUs[12288];
u32 gParDefNow[6144];
bool gParDefRead[6144];
u32 gParDefSeen[6144];
u32 gParDefCnt[12288];   // timed runs so far each way ([k*2] waiting, [k*2+1] deferred)
u32 gParDefDrainAt[12288];// gParDefDrains when that way's window began
u32 gParDefKeptRuns[6144];// runs since the choice was kept (PAR_DEFER_RECHECK)
u32 gParDefDflt[6144];  // the back end's default way there (1 wait, 2 defer; 0 not seen)
u32 gParDefTrialsRun;   // trials this process has started
u32 gParDefSinceTrial;  // GPU runs since its last trial ended (PAR_DEFER_TRIAL_GAP)
u32 gParDefBand[256];    // the band of the block's run starting now
u32 gParDefLastBand[256];// and of its last one
u32 gParDefDrains;      // drains that have ended at least one run, so far
i64 gParDefLast[256];    // when the block's last GPU run started (0: none to time from)
// One block is timed at a time (gParDefTrial: its entry + 1, 0 none): a
// block's way changes the others' periods (a waiting run drains the deferred
// runs before it), so each is timed with the rest in their kept or default
// ways. gParDefSkips: the samples others dropped meanwhile; a block that
// stops running lets the next go after PAR_DEFER_HOLD of them.
u32 gParDefTrial;
u32 gParDefSkips;
#define PAR_DEFER_HOLD 64
bool gParDefLastWay[256];// whether it deferred
u32 gParDefLastApi[256]; // and the interface it went through
i32 gParRunSlot = (i32)-1;
bool gParProbed[256];    // XC_PAR_PROBE: the block's first run was the sweep
i64 gParMeasN[256];
i64 gParLastN[256];
bool gParMeasuring[256]; // this run is one auto measures (not decided by a setting or the bounds)
// A run the learned bounds gave to a split set (3 the GPUs, 4 all devices),
// and that set's runs and best time so far in this process (keepSet).
bool gParBounded[256];
u32 gParSetRuns[256];
i64 gParSetBest[256];
// A split set about to win has the best single device timed once more first
// (decide): 0 not yet, 1 that run is next, 2 done.
u32 gParRecheck[256];
// A GPU choice the learned bounds make is watched (ranOnGpu, choose): auto
// measured each candidate once, and a GPU won on one quiet run, or a CPU
// timed while the machine was busy, is otherwise kept for good. Each GPU run
// the bounds decide adds its whole time (buffers shared or copied, the
// launch, the wait, the results back) to gParWatchUs, and its items to
// gParWatchN, over gParWatchRuns runs, per block and size band (watchBand:
// sizes within a factor of four; the first run of a process left out: it
// makes the block's buffers). A run then goes to the CPU instead
// (gParWatchCpu) when, in its band, the GPU's time a run is no longer
// clearly under the CPU's, when the CPU's time is not known, or when the GPU
// time spent since the band's last check is gParWatchGap times the CPU's (so
// the checks cost at most about 1/gParWatchGap of it: 32 at first, doubled
// at each check the GPU wins, to PAR_WATCH_GAP_MAX). The CPU's time is the
// record's (gParRecCpuUs at gParRecCpuN items, scaled by items), or the last
// check's. The check times the CPU as auto would choose to run it: on all
// its threads, and then on one (gParWatchStage; not a matrix product, which
// picks its own threads), the better kept: where the threads took under a
// millisecond (where one thread can be faster, and its run costs little),
// beat the GPU (the CPU is learned, and how many threads it takes matters),
// or where one thread, even as many times slower as there are threads,
// costs no more than twice the GPU time spent since the last check (a busy
// machine slows the threads' run most). A check the CPU wins learns the
// CPU up to the band's largest run, and one thread there if one won.
#define PAR_WATCH_MIN 8
#define PAR_WATCH_GAP_MAX 4096
#define PAR_WATCH_BANDS 16
bool gParWatch[256];     // this run is a GPU run the bounds chose
bool gParWatchCpu[256];  // this run is the CPU's check
u32 gParWatchStage[256]; // 1: the threads' run is timed, the one-thread run is next
i64 gParWatchCpuUs[256]; // the threads' run: its time and items
i64 gParWatchCpuN[256];
bool gParWatchSeen[256]; // a watched run has been made in this process
i64 gParWatchUs[4096];   // [block * PAR_WATCH_BANDS + band]
i64 gParWatchN[4096];
i64 gParWatchMaxN[4096];
u32 gParWatchRuns[4096];
i64 gParWatchGap[256];
// The times a learned record carries (`,cpu=<us>:<n>` and `,gpu=<us>:<n>`):
// what each device took at the size measured (-1 not known).
i64 gParRecCpuUs[256];
i64 gParRecCpuN[256];
i64 gParRecGpuUs[256];
i64 gParRecGpuN[256];
// A block the program's last process ran only once while auto measured it: its
// candidates' first runs are then their timings (warmTime), since a warm-up
// would be all such a program ever runs. Read from the settings once, and
// kept there by noteRun.
bool gParOnce[256];
bool gParOnceRead[256];
u32 gParProcRuns[256];   // measured runs of the block in this process
// Warm measurement of a GPU candidate (warmTime below), per block and
// candidate: 0 the GPU (through CUDA on Windows), 1 the GPU through Vulkan,
// 2 the GPUs set, 3 the all-devices set, 4 the remote set.
// The fastest worker's rate on the tile queue's last run of the block, in
// items per us scaled by 1024: the next run sizes its tiles so each is worth
// well over the queue's fixed cost per tile (ParTiles).
i64 gParTileRate[256];
u32 gParWarmRuns[1280];
i64 gParWarmBusy[1280];  // the candidate's run time so far, us
i64 gParWarmFirst[1280]; // wall at its first run
i64 gParWarmPrev[1280];  // the run before this one, or -1
#if PAR_CUDA
// Windows and Linux reach an NVIDIA GPU two ways, CUDA and Vulkan, and auto measures
// both: per block, the interface kept (0 none yet, 1 CUDA, 2 Vulkan), the
// runs on each and what each took (-1 not yet, -2 the block cannot run
// there), and the interface the current GPU run uses.
i32 gParApi[256];
u32 gParCudaRuns[256];
u32 gParVkRuns[256];
i64 gParCudaUs[256];
i64 gParVkUs[256];
i32 gParRanApi;
// The kernel each interface ran while auto chose between them (#6), [i*2]
// CUDA and [i*2+1] Vulkan: true the trips variant.
bool gParApiTrips[512];
#endif
bool gParLastTrips;     // the kernel wantsTrips last chose
// hasTripsVariant's answers: source, kind (| 128 for native) and answer,
// the oldest replaced once full.
#define PAR_TV_SLOTS 64
pointer gParTvSrc[PAR_TV_SLOTS];
u8 gParTvKind[PAR_TV_SLOTS];
bool gParTvHas[PAR_TV_SLOTS];
u32 gParTvN;
u32 gParTvNext;
i32 gParTvLock;

// Why a GPU interface did not take a block, held while another one still may
// (CUDA, then Vulkan): said only if the block then runs on the CPU, so that a
// block Vulkan runs is not reported as staying on the CPU for want of CUDA.
bool gParHolding;
u8* gParHeld[2];
u32 gParHeldN;

// A kernel's header line, read, and the run planned over [lo, hi): one item
// per thread, unless the range is huge — or the block has reductions, whose
// per-thread partials the host folds: then at most 65536 threads, each
// taking a run of items.
void _xt_div_zero(u8* site);   // the runtime's: prints the site, exits 70

class ParLayout : Object
    {
    i64 size;
    i64 bufOff[16];
    i64 bufLen[16];
    i64 bufIvar[16];      // the captured array's index among the block's ivars
    i64 bufElem[16];      // bytes per element
    i64 globElem[16];
    i64 tiles;            // how many tiles the last run was cut into (0: one shot)
    u32 nbuf;
    u8 globName[1024];    // each global's name, as the header names it, 64 bytes apart
    pointer globPtr[16];
    i64 globLen[16];
    // 1: the kernel overwrites the whole global, so nothing need be copied to
    // the device before it runs; it still comes back (gpuWritesAll, bug 645).
    i64 globOut[16];
    // 1: the body only reads the global / buffer k, so it is not copied back.
    i64 globIn[16];
    i64 bufIn[16];
    // 1: the kernel overwrites the whole captured array k, so nothing need be
    // copied to the device before it runs; it still comes back
    // (gpuWritesAllOwn, as globOut for a global).
    i64 bufOut[16];
    // The elements work item i touches in buffer / global k, from the header's
    // fp= / gfp= words: [fpK*i + fpLo, fpK*i + fpHi), when known (fp = 1);
    // else the whole buffer (par-tiles-and-devices.md step 1).
    i64 bufFp[16];
    i64 bufFpK[16];
    i64 bufFpLo[16];
    i64 bufFpHi[16];
    // fpcap= (#1445): every access to buffer k is behind `index < bound`,
    // bound the field at this byte offset of the block's object (and this
    // width): its footprint ends at bound elements. Width 0: none.
    i64 bufCapOff[16];
    i64 bufCapW[16];
    // 1: every iteration touches captured array k across its footprint (the
    // header's whole=<k>), so where the runtime knows no block for it, its
    // length is the footprint's over the run's range.
    i64 bufWhole[16];
    i64 bufFrW[16];     // a grid's rows (fpr=, #776): its width, 0 for none
    i64 bufFrK[16];     // and the elements in each row
    // The run's range, which the devices' tiles index: a worker's layout is
    // made over [0, n), and a whole= length comes from this one.
    i64 runLo;
    i64 runHi;
    // 1: the body writes every element of the global in its range (the
    // raw gpuWritesAll, whatever the range), so a tile's slice of it need
    // not be uploaded when the footprint is contiguous (k = 1).
    i64 globAll[16];
    i64 globFp[16];
    i64 globFpK[16];
    i64 globFpLo[16];
    i64 globFpHi[16];
    u32 nglob;
    i64 redOff[16];
    i64 redSize[16];
    i64 redStride[16];  // bytes per thread's partial: redSize, or a 32-bit slot for a narrow one
    u32 nred;
    i64 n;
    i64 per;
    i64 threads;
    // The kernel reduces on the device (header word `devred`, bug 645): each
    // workgroup of 256 threads combines its threads' values and writes one
    // partial, so the host folds `nparts` = workgroups, not threads, and the
    // block plans as one without reductions — one item per thread.
    i64 devred;     // 1: the kernel reduced on the device
    i64 nparts;
    // And when the header also says `devlast`, the LAST workgroup to finish
    // folds every workgroup's partial on the device and leaves the result in
    // slot 0, so one partial comes back instead of `nparts` (bug 645). The
    // buffers are still `nparts` long: every workgroup writes its own first.
    i64 devlast;
    // 1: the kernel's header says `dz=<file>`: it has an integer divide whose
    // divisor can be zero, and its LAST buffer holds its flag words (dzc=
    // below). The host reads them after the wait and stops the program with
    // the language's error (ParDevice.divZero), naming <file>, which stays in
    // the header's text: dzName points into it, dzNameLen bytes. A kernel
    // with no `dzc=` (an older xcc's) has one word, zeroed before the
    // dispatch, that an item sets to (line << 12) | column.
    i64 dz;
    u8* dzName;
    i64 dzNameLen;
    // …and `dzc=<c0>.<c1>…`: one flag word a site, filled with 0xFFFFFFFF;
    // a thread's first divide by zero lowers its site's word to the low 32
    // bits of the thread's first item (a thread runs its items in order), and
    // the site whose word is lowest is named, with code c<k>: the first a
    // serial run meets (#1926). dzCodes points into the header.
    u8* dzCodes;
    i64 dzCodesLen;
    i64 dzN;
    // 1: the kernel's header says `goff`: its workgroups write their partials
    // from the slot the span's fourth word names, so a run can be split over
    // several dispatches, each told the groups the earlier ones took, and
    // still have one item a thread past one dispatch's limit (issue #12).
    i64 goff;
    // Items a thread a device reduction asks for instead of plan's own choice
    // (0: plan's), from the runtime's measurement of two settings (issue #13).
    i64 wantPer;
    // 1: the kernel's header says `tree`: an accuracy-goal float + or *
    // reduction, combined in the fixed order (#2118). One item a thread, so
    // each workgroup of 256 is one 256-item group of the range, and the fold
    // takes the workgroups' partials 256 at a time, level by level.
    i64 tree;
    // 1: the kernel takes the block object and its range as launch parameters
    // (header word `byval`, bug 645), so they are not copied to the device.
    i64 byval;
    i64 nback;
    // The static cost model (par-auto-parallelisation.md): `ops` compute ops
    // per item and `hasLoop` whether the item body has a nested loop. With
    // bytesPerItem (from the footprints) these give the arithmetic intensity
    // the runtime uses to prune a hopeless device and seed the partition.
    i64 ops;
    i64 hasLoop;
    // merge=<n>,…: bit n set when the n-th reduction may be folded on a node
    // before the coordinator folds it (the order cannot change its bits).
    // Read for a daemon that merges partials; the coordinator folds them all.
    u32 mergeMask;
    // At most this many threads in one launch, or 0 for no cap beyond plan's
    // own. A Vulkan dispatch is guaranteed 65535 workgroups in x and no more
    // (the Raspberry Pi 5's V3D allows just that): 2^22 threads in groups of
    // 64 are 65536, which it silently does not run.
    i64 maxThreads;
    // The array reductions (header words `arr=<off>:<bytes>:<tg>`, Metal
    // only): where the block object keeps each array's pointer, its bytes,
    // and 1 when the kernel updates a threadgroup copy of it (arrTg: any
    // does), which the run launches as whole threadgroups. The GPU updates
    // the array in place with atomics, so such a block runs on one device:
    // never as tiles (ParTiles.runLocked).
    i64 arrOff[16];
    i64 arrLen[16];
    // An array reduction over 1- or 2-byte elements (header word `arrw=<off>:
    // <bytes><s|u>`, #143 3f): its kernel works on a 32-bit copy, which the
    // run widens from the array (signed elements sign-extended) and narrows
    // back into it (arrIn / arrOut). 0: the array goes as it is.
    i64 arrW[16];
    bool arrS[16];
    // arrw= words met before their arr= (the header puts them first): offset,
    // bytes and sign, applied when the arr= word comes.
    i64 pendOff[16];
    i64 pendW[16];
    bool pendS[16];
    u32 npend;
    i64 arrTg;
    u32 narr;
    // 1: the kernel writes f4 elements, two to a byte (header word `pairs=`):
    // each thread takes an even number of items, so a run that starts on the
    // block's parity (Par._runOwned) gives every thread whole bytes.
    i64 pairs;
    // A row block's GPU kernel over the rows' bounding box (header word
    // `xgrid=<K>`, #16): each GPU thread takes one element of a row of K,
    // so a run of items [lo, hi) is K times as many threads, over
    // [lo * K, hi * K) (spanLo/spanHi). 0: one thread an item.
    i64 xgrid;

    // The range a GPU kernel walks for items [lo, hi): the items, or their
    // rows' elements in a grid kernel (xgrid).
    i64 spanLo(i64 lo)
        {
        return xgrid > (i64)0 ? lo * xgrid : lo;
        }
    i64 spanHi(i64 hi)
        {
        return xgrid > (i64)0 ? hi * xgrid : hi;
        }

    // The memory a GPU gets for array reduction i, host the array: the array
    // itself, or a 32-bit copy of a narrow one (arrW), arrLen bytes.
    pointer arrIn(u32 i, pointer host)
        {
        if (arrW[i] == (i64)0 || host == (pointer)0)
            return host;
        i64 elems = arrLen[i] / (i64)4;
        // new, not malloc: the wasm32 loader has no C allocator.
        u32* wide = (u32*)new u8[(u32)arrLen[i]];
        if (wide == (u32*)0)
            return (pointer)0;
        for (i64 e = (i64)0; e < elems; e = e + (i64)1)
            {
            if (arrW[i] == (i64)1)
                wide[e] = arrS[i] ? (u32)(i32)((i8*)host)[e] : (u32)((u8*)host)[e];
            else
                wide[e] = arrS[i] ? (u32)(i32)((i16*)host)[e] : (u32)((u16*)host)[e];
            }
        return (pointer)wide;
        }
    // The run's result back into array reduction i: a narrow one's copy
    // narrowed into host (the low bits are the narrow operation's result:
    // + | & ^ wrap alike, and a min or max is one of the values), then freed.
    void arrOut(u32 i, pointer host, pointer wide)
        {
        if (arrW[i] == (i64)0 || wide == host || wide == (pointer)0)
            return;
        arrNarrow(i, host, wide);
        u8* gone = (u8*)wide;
        delete gone;
        }
    // The narrowing alone, from 32-bit elements at src (a mapping a runtime
    // reads straight from) into host.
    void arrNarrow(u32 i, pointer host, pointer src)
        {
        i64 elems = arrLen[i] / (i64)4;
        for (i64 e = (i64)0; e < elems; e = e + (i64)1)
            {
            u32 v = ((u32*)src)[e];
            if (arrW[i] == (i64)1)
                ((u8*)host)[e] = (u8)v;
            else
                ((u16*)host)[e] = (u16)v;
            }
        }
    // A copy arrIn made, dropped unread (a run that did not happen).
    void arrDrop(u32 i, pointer host, pointer wide)
        {
        if (arrW[i] != (i64)0 && wide != host && wide != (pointer)0)
            {
            u8* gone = (u8*)wide;
            delete gone;
            }
        }

    void plan(i64 lo, i64 hi)
        {
        n = spanHi(hi) - spanLo(lo);
        per = (i64)1;
        bool hostFold = nred > (u32)0 && devred == (i64)0;
        i64 most = hostFold ? (i64)65536 : (i64)1 << (i64)22;
        // A threadgroup copy of an array is filled and folded once per
        // threadgroup: fewer threads, each taking a run of items, keep that
        // cost down.
        if (arrTg != (i64)0 && most > (i64)1 << (i64)18)
            most = (i64)1 << (i64)18;
        // A block whose items loop inside (an escape loop: items of very
        // different cost) runs one item a thread up to what the device allows
        // in one launch (a Vulkan dispatch: 65535 workgroups of the kernel's
        // size), so its threads stay balanced (issue #14). mandel_deep, 16M
        // items: 9.7% faster on the Pi's V3D, 5.3% on a Radeon 610M, 2.8% on
        // an RTX 5070. A block without an inner loop keeps 2^22 threads: md5
        // was 15% and saxpy 26% slower on the V3D with more. A host-folded
        // reduction keeps its own cap: each thread is a partial the host folds.
        // A device reduction that can be split over dispatches (goff) has no
        // such cap: one item a thread whatever the size, each workgroup's
        // partial in a slot of its own (issue #12).
        if (maxThreads > (i64)0 && hasLoop != (i64)0 && !hostFold && devred != (i64)0 && goff != (i64)0)
            most = n;
        else if (maxThreads > (i64)0 && hasLoop != (i64)0 && !hostFold)
            most = maxThreads;
        else if (maxThreads > (i64)0 && most > maxThreads)
            most = maxThreads;
        if (n > most)
            per = (n + most - (i64)1) / most;
        // The fixed order (#2118): one item a thread, whatever the size.
        if (tree != (i64)0 && devred != (i64)0 && pairs == (i64)0)
            per = (i64)1;
        // A device reduction run as one dispatch: no more items a thread
        // than asked, nor more workgroups than one dispatch takes.
        else if (wantPer > (i64)0 && devred != (i64)0)
            {
            per = wantPer;
            if (maxThreads > (i64)0 && (n + per - (i64)1) / per > maxThreads)
                per = (n + maxThreads - (i64)1) / maxThreads;
            }
        // f4 writes: an even number of items a thread, each thread's first
        // on the run's parity; the last thread ends where the run ends.
        if (pairs != (i64)0 && (per & (i64)1) != (i64)0)
            per = per + (i64)1;
        threads = (n + per - (i64)1) / per;
        nparts = devred != (i64)0 ? (threads + (i64)255) / (i64)256 : threads;
        nback = devlast != (i64)0 ? (i64)1 : nparts;
        }

    // Each thread's partials, at parts[i] + thread * redStride[i], folded into
    // the block in thread order with its own merge(), so an integer result is
    // the CPU's exactly. One chunk carries them into merge(), which only
    // reads them: no allocation per thread.
    void fold(ParChunk* proto, u8** parts)
        {
        foldN(proto, parts, nback);
        }
    // The same over `count` partials each: a worker on another machine
    // folds by its own layout's count, which its kernel form may set
    // differently (device-side reduction or not), and says so with the tile.
    void foldN(ParChunk* proto, u8** parts, i64 count)
        {
        if (nred == (u32)0)
            return;
        // A fixed-order kernel's partials (#2118), the workgroups' in range
        // order, as a host folds them (WebGPU): by the tree.
        if (tree != (i64)0 && count > (i64)1)
            {
            foldTree(proto, parts, count);
            return;
            }
        ParChunk* c = proto.copyChunk();
        // The block's bytes (its object, for a generated block; its record,
        // for one the IR outliner made).
        u8* cb = c.objBytes();
        for (i64 t = (i64)0; t < count; t = t + (i64)1)
            {
            for (u32 i = (u32)0; i < nred; i = i + (u32)1)
                memcpy((pointer)(cb + redOff[i]), (pointer)(parts[i] + t * redStride[i]), (u64)redSize[i]);
            proto.merge(c);
            }
        }

    // A fixed-order block's tile run on a GPU (#2118 part 3), its kernel's
    // workgroup partials not folded on the device (one a 256-item group,
    // from the tile's first item lo, a multiple of 256 from the range's
    // start): each group's values into the block's group values (treeGroup),
    // then the tile's value folded as any other's, for a block a tile of
    // which does not take the tree. The tile's chunk, marked as taking it.
    ParChunk* treeTile(ParChunk* proto, u8** parts, i64 lo)
        {
        ParChunk* c = proto.copyChunk();
        ParChunk* g = proto.copyChunk();
        u8* gb = g.objBytes();
        for (i64 k = (i64)0; k < nparts; k = k + (i64)1)
            {
            for (u32 r = (u32)0; r < nred; r = r + (u32)1)
                memcpy((pointer)(gb + redOff[r]), (pointer)(parts[r] + k * redStride[r]), (u64)redSize[r]);
            c.treeGroup(lo + k * (i64)256, g);
            }
        // The tile's value in group order, as a CPU run's (runTree) is: the
        // value a block uses when a tile of it does not take the tree, and
        // the one a remote tile's check compares with the CPU's.
        for (i64 k = (i64)0; k < nparts; k = k + (i64)1)
            {
            for (u32 r = (u32)0; r < nred; r = r + (u32)1)
                memcpy((pointer)(gb + redOff[r]), (pointer)(parts[r] + k * redStride[r]), (u64)redSize[r]);
            c.merge(g);
            }
        c.treeBegin();
        return c;
        }

    // The fixed order's fold of `count` partials (#2118), in place: while
    // more than one is left, each 256 of them combined by the stride-halving
    // tree (slot i with slot i + s, s = 128 down to 1) into slot b, level by
    // level, as the CPU and the device folds do; then into the block. Two
    // partials combine through the block's own merge(), on two scratch
    // chunks. A slot past the count is the identity, which leaves a value as
    // it is, so it is skipped.
    void foldTree(ParChunk* proto, u8** parts, i64 count)
        {
        ParChunk* a = proto.copyChunk();
        ParChunk* b = proto.copyChunk();
        u8* ab = a.objBytes();
        u8* bb = b.objBytes();
        i64 left = count;
        while (left > (i64)1)
            {
            i64 m = (left + (i64)255) / (i64)256;
            for (i64 g = (i64)0; g < m; g = g + (i64)1)
                {
                i64 base = g * (i64)256;
                for (i64 sw = (i64)128; sw >= (i64)1; sw = sw / (i64)2)
                    for (i64 i = (i64)0; i < sw; i = i + (i64)1)
                        {
                        i64 x = base + i;
                        i64 y = base + i + sw;
                        if (y >= left)
                            continue;
                        for (u32 r = (u32)0; r < nred; r = r + (u32)1)
                            {
                            memcpy((pointer)(ab + redOff[r]), (pointer)(parts[r] + x * redStride[r]), (u64)redSize[r]);
                            memcpy((pointer)(bb + redOff[r]), (pointer)(parts[r] + y * redStride[r]), (u64)redSize[r]);
                            }
                        a.merge(b);
                        for (u32 r = (u32)0; r < nred; r = r + (u32)1)
                            memcpy((pointer)(parts[r] + x * redStride[r]), (pointer)(ab + redOff[r]), (u64)redSize[r]);
                        }
                if (g != (i64)0)
                    for (u32 r = (u32)0; r < nred; r = r + (u32)1)
                        memcpy((pointer)(parts[r] + g * redStride[r]), (pointer)(parts[r] + base * redStride[r]), (u64)redSize[r]);
                }
            left = m;
            }
        for (u32 r = (u32)0; r < nred; r = r + (u32)1)
            memcpy((pointer)(ab + redOff[r]), (pointer)(parts[r]), (u64)redSize[r]);
        proto.merge(a);
        }
    }

#if ARCH_arm64 || ARCH_x86_64 || OS_windows
// The program's global arrays with pages of their own (the optimiser's
// gpu-globals pass defines this, registering each), registered the first
// time anything asks the registry: no load-time constructor to lose in a
// link from objects, and none at all in a program without a par block.
void __xt_gpu_globals(void);
bool gParGlobalsDone;
// A program that links this runtime from libRuntime (2026-11-03) has its own
// __xt_gpu_globals for its own arrays, which the library cannot name: the
// program's main hands over its address first (the gpu-globals pass makes
// that call). A plain function address, not a callback (which carries a
// context too).
typedef void parGlobalsFn_t(void);
pointer gParProgramGlobals;
void parRegisterGlobals(pointer fn)
{
    gParProgramGlobals = fn;
}
void parGlobals(void)
{
    if (!gParGlobalsDone)
        {
        gParGlobalsDone = true;
        __xt_gpu_globals();
        pointer g = gParProgramGlobals;
        if (g != (pointer)0)
            ((parGlobalsFn_t*)g)();
        }
}
// The start of the page-aligned heap block p points into, or 0 (rt.c).
pointer _xtc_simd_base(pointer p);
// Resident data (par-blocks.md §3): the runtime watches a block's pages
// (read-only, the first host write faulting and absorbed).
i32 _xtc_simd_watch(pointer p);
void _xtc_simd_unwatch(pointer p);
i32 _xtc_simd_dirty(pointer p);
// Resident blocks (#15, XC_PAR_RESIDENT=1): after a single-shot run on one
// device, an output the run wrote whole may stay on the device instead of
// being copied back. The device keeps the only current copy and the block is
// parked (rt-freestanding.c, rt.c): its pages no-access, so any host access
// faults into ParResidentFetch.fetch, which has the device copy it back,
// unparks it and lets the access run again. A block passed to a system call
// or a C library while parked makes the call fail (write() gets EFAULT)
// instead of faulting here: Par.sync(p) first, or leave this off.
i32 _xtc_simd_park(pointer p);
void _xtc_simd_unpark(pointer p);
void _xtc_simd_on_fetch(pointer code, pointer recv);
#if OS_windows
// The second view of a page-aligned block on Windows (#798), or 0: the CUDA
// driver registers and copies the block there (ParCuda's parCuView) while the
// program's view is parked.
pointer _xtc_simd_alias(pointer p);
// Whether a page-aligned block made from now on gets that second view (#976).
void _xtc_twin_set(i32 on);
#endif
i32 _xt_atomic_cas_i32(pointer slot, i32 expected, i32 desired);
void _xt_atomic_store_i32(pointer slot, i32 v);
u32 _xt_thread_self_id(void);
void _xt_thread_yield(void);
void abort(void);
#endif
#if ARCH_wasm32
u32 _xt_thread_self_id(void);           // the loader's (the module's __tid)
#endif
// A device that can keep a block resident (ParCuda): it copies the block in
// its slot back into host, whose pages are still no-access (a DMA into pinned
// pages is not stopped by their protection, and no other thread sees the
// block half-copied), and is told when the block is back.
class ParResidentOwner
    {
    bool fetchBack(u32 slot, pointer host, i64 bytes)
        {
        return false;
        }
    void fetchedBack(u32 slot, pointer host)
        {
        }
    }
// A block's sliced form (#146) keeps a written field on the device in a
// staging block of its own, and parks the array of structs it came from
// until that field is put back: a parked array's fault, or a run binding it
// whole, has ParSlice (Par.xc) put back every field of it kept so.
class ParSliceFlush
    {
    bool flush(pointer aos)
        {
        return false;
        }
    }

#define PAR_SLICE_AOS 16
pointer gParSliceAos[PAR_SLICE_AOS];   // the arrays of structs parked for kept fields
Object* gParSliceFlusher;
// The resident blocks, any device's: the host block, the device keeping it,
// its slot there and its size.
#define PAR_RES 64
pointer gParResHost[PAR_RES];
Object* gParResOwner[PAR_RES];
u32 gParResSlot[PAR_RES];
i64 gParResBytes[PAR_RES];
i32 gParResLock;               // 1 while a fetch, or a run starting or ending, holds it
// XC_PAR_RESIDENT_SLOW_MS (tests): each fetch waits this long inside the lock
// first, so CPU lanes reading a kept block all fault while it is fetched.
// -1 until read (where a block is kept: a fault handler reads no settings).
i32 gParResSlowMs = (i32)-1;
void _xt_thread_sleep_ms(u32 ms);
u32 gParResRunTid;             // the thread inside a single-shot device run, plus one; 0 when none
i32 gParResOn;                 // XC_PAR_RESIDENT: 0 not read yet, 1 on, 2 off, 3 learned per block
Object* gParResFetcher;        // the fault hook's receiver, kept reachable
u32 gParResBlock[PAR_RES];     // the block (ParDevice.slotOf) whose run left entry i resident
// Eviction (#1800): when a device allocation fails, the kept block used
// longest ago goes back to the host first. gParResUse is when each entry was
// last kept or bound (gParResClock's count); a run starts at gParResRunFrom,
// and nothing it has bound since is given back. XC_PAR_DEVICE_CAP (tests):
// the bytes par's single-device slots may hold on a device, -1 until read.
u64 gParResUse[PAR_RES];
u64 gParResClock;
u64 gParResRunFrom;
i64 gParResCap = (i64)-1;
// Residency learned per block (#15, mode 3): on by default in a program that
// is all xc (the driver marks it, Par.markPure), off elsewhere. A block's
// outputs are kept on the device until the host touches one between runs;
// from then on that block copies back after every run, in this process and
// (the settings store) the next.
bool gParPure;
u8 gParResLearn[256];           // per block: 0 not known yet, 1 kept, 2 copied back
// A chain's links (#862): Par.chainNext marks this thread's next run as
// one, Par.run takes the mark (chainTake). A link's outputs stay on the GPU
// whatever the block learned, and are kept for no block (PAR_RES_CHAIN): a
// host access after the chain fetches them and teaches nothing, since the
// compiler saw that the host does nothing between the chain's blocks. A link
// is not waited for. A run in a chain (a link, or the run after one) is not
// cut into tiles.
#define PAR_RES_CHAIN 4294967295
u32 gParChainTid;                      // the thread whose next run is a link, + 1
bool gParRunLink;                      // the run under way is a link
bool gParRunInChain;                   // ...or follows one
bool gParChainOpen;                    // the last run was a link
u32 gParChainEpoch;                    // which chain this is: a new chain's first link moves it
// auto places a chain as one unit, by its first block (the head): the
// blocks after it run where it runs, through the same interface, and are not
// measured on their own. A unit is the head's run and the runs after it up
// to the head's next run or the chain's end; while auto measures the head,
// the head's own time is held back (gParChainHeld) and the unit's whole time
// goes in its place, so a chain that loses overall runs on the CPU.
bool gParChainFirst;                   // the run under way is a new chain's first
i32 gParChainHead = (i32)-1;           // the head's slot in the chain open now
ParChunk* gParChainProto;              // the head's block, for the unit's report
i32 gParChainDev;                      // the device the head chose for this unit
i32 gParChainApi;                      // ...and the GPU interface it tried first
i64 gParChainT0;                       // when the unit began
bool gParChainMeasuring;               // auto was measuring the head this unit
u32 gParChainHeld;                     // the head's report held: 0 none, 1 the CPU, 2 a GPU
ParLayout* gParChainHeldL;
i64 gParChainHeldTook;
i64 gParChainHeldGpu;
i32 gParChainHeldApi;
bool gParChainHeldTrips;
bool gParChainClosing;                 // the held report is being made now
bool gParResTouched[256];       // the host touched the block's resident output since its last run

// Deferred GPU completion (#1322): a GPU run whose every array the GPU shares
// in place commits and returns without waiting, so a chain of GPU blocks runs
// back to back. Its arrays' pages are parked until it is done: the host's
// next touch, Par.sync, a run that cannot defer, the depth below, or the
// process's end waits for the pending runs (deferDrain), in commit order.
#define PAR_DEFER_DEPTH 3
#define PAR_DEFER_HOSTS 48
Object* gParDefEnt[PAR_DEFER_DEPTH];   // the pending runs (ParDeferred), oldest first
u32 gParDefN;
pointer gParDefHost[PAR_DEFER_HOSTS];  // the blocks parked for them
u32 gParDefHostN;
i32 gParDefOn;                         // 0 not read yet, 1 on, 2 off (XC_PAR_DEFER=0), 3 asked for (XC_PAR_DEFER=1)
i32 gParDefLock;
Object* gParDefExit;                   // the drain at exit, once
// A GPU runtime's own work at the process's end, after the drain: the CUDA
// runtime releases the primary contexts it retained (ParCuda.xc).
typedef void ParAtExit_t(void);
ParAtExit_t* gParAtExitGpu;

// Device-only blocks (#774): memory only a GPU addresses, taken from another
// library (a DLPack tensor in CUDA memory) without a copy. A host range
// stands for each: reserved, parked and never filled, in the registry so a
// par block binds it like any block, and resident with the device memory as
// its only copy. A run on that device binds the device memory itself; any
// host access (an element read, memcpy, a C function) faults into a
// run-time error that names the device.
#define PAR_EXT 32
pointer gParExtHost[PAR_EXT];          // the range's first byte, or null
i64 gParExtBytes[PAR_EXT];             // its length, whole pages
u64 gParExtDev[PAR_EXT];               // the device memory it stands for
i32 gParExtOrd[PAR_EXT];               // the CUDA device
pointer gParExtMap[PAR_EXT];           // the mapping: one readable page, then the range
u64 gParExtMapLen[PAR_EXT];
Object* gParExtOwner;                  // their residency owner (ParExternalOwner)
#if OS_windows
pointer VirtualAlloc(pointer addr, u64 size, u32 type, u32 protect);
i32 VirtualProtect(pointer addr, u64 size, u32 protect, u32* old);
i32 VirtualFree(pointer addr, u64 size, u32 type);
#elif ARCH_x86_64 && OS_unix
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
i32 munmap(pointer addr, u64 len);
i32 mprotect(pointer addr, u64 len, i32 prot);
#endif
#if OS_windows || (ARCH_x86_64 && OS_unix)
void _xtc_simd_register(pointer p, u64 bytes);
void _xtc_simd_unregister(pointer p);
i32 write(i32 fd, u8* buf, i32 len);
void _xt_exit(i32 code);
#endif
// WebGPU's matrix kernels (ParWebGpu's ParWebGpuMM, #1363): here, where every
// target has it, so ParWebGpu.xc defines no global of its own.
Object* gParWebGpuMM;
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
void _xtc_on_exit_drain(pointer code, pointer recv);
#endif
i32 gParResActive;             // par dispatches running, any thread: their faults are the runtime's
// A block's generation (ParDevice.generation): the watch is one flag per block,
// and a second device re-watching after its own upload would make the first
// device's stale copy look current. So each copy records the generation it
// was made at, and the generation moves on every write the watch catches
// and every write the runtime makes itself (a copy back, a kernel writing a
// pinned block in place, which no page fault sees).
#define PAR_DEV_GENS 64
pointer gParDevGenHost[PAR_DEV_GENS];
i64 gParDevGen[PAR_DEV_GENS];
u32 gParDevGens;
i64 gParDevGenClock;
i64 gParDevGenNext(void)
{
    gParDevGenClock = gParDevGenClock + (i64)1;
    return gParDevGenClock;
}

// A page-aligned heap block's once hook (rt-freestanding.c, _xtc_dealloc)
// is shared by every GPU runtime that holds the block (CUDA registers it,
// Vulkan imports it in place): each names what to drop when it goes, and the
// one hook the header carries calls them all.
typedef void parFreeHook_t(pointer payload);
#define PAR_DEV_FREE_HOOKS 6
// A capture's length meaning "checked at the call site" (bufferOverlap).
#define PAR_LEN_CHECKED_AT_CALL (0 - 2)
parFreeHook_t* gParDevFreeHook[PAR_DEV_FREE_HOOKS];
void parDeviceBlockFreed(pointer payload)
{
    for (u32 i = (u32)0; i < (u32)PAR_DEV_FREE_HOOKS; i = i + (u32)1)
    {
        parFreeHook_t* h = gParDevFreeHook[i];
        if (h != (parFreeHook_t*)0)
            h(payload);
    }
}

// A block parked for a pending GPU run is being freed (#1322): the pending
// runs end first, so the GPU is done with it and its pages are accessible
// again before the allocator touches them.
void parDeferFreed(pointer payload)
{
    if (ParDevice.deferHolds(payload))
        ParDevice.deferDrain();
}

// What a block's header line says, read once per block (Par.headOf) rather
// than at every run: the serial marker, the run-time checks (guard=,
// guardx=, and the buf=, fp=, fpr= and tz= words bufferOverlap reads), the
// f4 parity and the cost words. The values a check needs from the block's
// object (its pointers and captured integers) are read at each run. The
// small path (Par.runSmall, #957) keeps its state here too.
#define PAR_HEAD_GUARDS 8
#define PAR_HEAD_GUARDXS 4
class ParHead : Object
    {
    u8* name;
    u8* src;
    bool serial;          // `// xcpar serial`: the loop as written, on one thread
    bool kernel;          // a GPU form (ParDevice.hasKernel)
    bool mm;              // a matrix product (` mm=`): runCpu has kernels for it
    i32 pairs;            // Par.pairsOf
    i32 slot;             // ParDevice.slotOf the block, -1 until asked
    i32 user;             // ParDevice.userSetting of that slot, 0 until asked
    i32 defDev;           // proto.defaultDevice()
    i64 ops;              // ` ops=`, -1 for none
    bool loop;            // ` loop`: each item runs a loop of its own
    // guardx= words, 16 numbers each, and guard= words, 5 each. With more
    // than there is room for here (no block has had more than two) the
    // checks count as failed, and the run takes its items in order, which
    // is always right.
    bool checks;          // the line starts with '/', so it may carry guards
    bool guardMore;
    u32 ngx;
    i64 gx[64];
    u32 ng;
    i64 g[40];
    // guardhi=<K> (#16): the block writes rows of K elements, item i's at
    // K * i plus an inner counter below i, which stays in the row only while
    // the run ends at or before item K. 0 for none.
    i64 rowsHi;
    // bufferOverlap's words, read as it always read them.
    u32 nbuf;
    i64 bufOff[16];
    i64 bufIvar[16];
    i64 bufW[16];
    // What proto.gpuReadsOnly said of each (0 not asked, 1 read only, 2
    // written), and whether its gpuLength is PAR_LEN_CHECKED_AT_CALL (0 not
    // asked, 1 it is, 2 it is not): both are the same at every run, being
    // what the compiler generated for the capture, and a capture's length
    // is wanted at a run only where it has no footprint.
    u8 bufRo[16];
    u8 bufAtCall[16];
    i64 bufFp[16];        // its footprint: the last fp= word naming it, or -1
    u32 nfp;
    i64 fpId[16];
    i64 fpK[16];
    i64 fpLo[16];
    i64 fpHi[16];
    i64 capOff[16];       // fpcap= (#1445): the bound's field, by buffer index; width 0: none
    i64 capW[16];
    u32 nfr;
    i64 frId[16];
    i64 frWo[16];
    i64 frKo[16];
    u32 ntz;
    i64 tzId[16];
    // The small path: the most items a run may have to take it (0: none
    // may), whether a run has taken the full path yet, the small runs so
    // far (every 64th is timed), and the Par.ranOn record this head wrote
    // last, with the record's generation then (ranClear moves it on).
    i64 smallMax;
    i64 tryMax;           // the largest size a timed trial may take (0: none)
    i64 tried;            // the largest size tried so far
    i64 psItem;           // a one-thread run's time an item, in picoseconds (0: not known, #962)
    u64 triedBits;        // the sizes tried, one bit per power of two (bit b: [2^b, 2^(b+1)))
    u64 fastBits;         // the sizes with a timed run on the CPU's lanes under PAR_LANES_TRY_US, as triedBits (#1103)
    u64 fastTwice;        // those with two such runs: lanesUs is then the better of two, not one cold first run
    i64 lanesUs[64];      // the fastest such run of each size, us (#1103)
    u32 lanesRuns;        // such runs counted, so a failed small trial is retried every 64
    bool fullRan;
    u32 smallRuns;
    bool slowOnce;        // the last timed small run took PAR_SMALL_US or more
    u8* ranLabel;
    u32 ranGen;
    }

// The heads (Par.headOf): gParHeadTab is the table looked up, a place set
// once and never changed; gParHeads holds the same heads for the program.
pointer gParHeadTab[256];
ParHead* gParHeads[256];
i32 gParHeadLock;
u32 gParRanGen;
bool gParResEver;      // an array has been kept on a device (#15) in this process

class ParDevice
    {
    static i32 _mode;            // XC_PAR: 0 unread, 1 cpu, 2 gpu, 3 auto, 4 unset
    static Settings* _store;     // the program's settings store, opened on first use
    static bool _storePurged;    // ...and purged of other versions' records, by store()
    static String* _hw;          // the hardware key (hex), once the GPU is known
    // _hw is the last run's key (par.hw.last), taken without asking the GPU
    // anything, for runs its learned choices keep on the CPU (#1549); a run
    // that may go to a GPU still asks for the real one (setHardware).
    static bool _hwProv;

    // Whether a GPU run may be cut into tiles (par-tiles-and-devices.md
    // step 2): XC_PAR_TILES=0 keeps every run single shot, for comparison.
    static i32 _tilesMode;   // 0 unread, 1 on, 2 off
    // Whether this run of a block CUDA could cut into tiles is cut (#1895).
    // Tiles overlap a run's copies with its kernel; a run in one shot keeps
    // its unchanged inputs on the card, and its copy back, not waited for,
    // overlaps the program's next work (#1322). Which is faster depends on
    // the block, so auto measures each the way a loop sees it: the time from
    // the start of one run to the start of the next, which holds what the
    // run left for the next to wait on. Each way runs twice to settle (the
    // first runs send what later ones keep), then two such times are taken
    // and the smaller kept. Per block: [stage, one shot us, tiles us, mark,
    // first time, runs waited]; runs 0-3 in one shot (times at 3 and 4),
    // 4-7 in tiles (times at 7 and 8), then 9 one shot kept or 10 tiles
    // kept. It starts once the defer choice is made (deferSettled), which
    // changes what a one-shot run costs, or after 24 runs.
    // XC_PAR_TILES=0 keeps every run whole.
    static Map* _tileAuto;
    static bool _tileThisRun;
    // A CUDA run of a block starts (Par.dispatchOne): which way it goes.
    static void tileRunStart(ParChunk* proto)
        {
        if (_tileAuto == (Map*)0)
            _tileAuto = new Map();
        String* key = String.withCString(proto.parName());
        Array* a = (Array*)_tileAuto.get((Hashable*)key);
        if (a == (Array*)0)
            {
            a = new Array();
            for (u32 q = (u32)0; q < (u32)6; q = q + (u32)1)
                a.add((Object*)Number.withI64((i64)0));
            _tileAuto.set((Hashable*)key, (Object*)a);
            }
        i64 st = ((Number*)a.get((u32)0)).asI64();
        if (st == (i64)0)
            {
            i64 waited = ((Number*)a.get((u32)5)).asI64();
            if (!deferSettled(proto) && waited < (i64)24)
                {
                a.set((u32)5, (Object*)Number.withI64(waited + (i64)1));
                _tileThisRun = false;
                return;
                }
            }
        i64 now = nowUs();
        i64 since = now - ((Number*)a.get((u32)3)).asI64();
        if (st == (i64)3 || st == (i64)7)
            a.set((u32)4, (Object*)Number.withI64(since));
        if (st == (i64)4 || st == (i64)8)
            {
            i64 first = ((Number*)a.get((u32)4)).asI64();
            a.set(st == (i64)4 ? (u32)1 : (u32)2, (Object*)Number.withI64(since < first ? since : first));
            }
        if (st == (i64)2 || st == (i64)3 || st == (i64)6 || st == (i64)7)
            a.set((u32)3, (Object*)Number.withI64(now));
        if (st == (i64)8)
            {
            i64 one = ((Number*)a.get((u32)1)).asI64();
            i64 til = ((Number*)a.get((u32)2)).asI64();
            st = til < one ? (i64)10 : (i64)9;
            a.set((u32)0, (Object*)Number.withI64(st));
            if (reporting())
                Log.info("par: %s: auto keeps %s (a run %ld us in one shot, %ld us in tiles)", ParDevice.shown(proto.parName()),
                         til < one ? "tiles" : "one shot", one, til);
            }
        else if (st < (i64)9)
            a.set((u32)0, (Object*)Number.withI64(st + (i64)1));
        _tileThisRun = (st >= (i64)4 && st <= (i64)7) || st == (i64)10;
        }
    static bool tilesFor(ParChunk* proto)
        {
        return _tileThisRun;
        }

    static bool tilesWanted(void)
        {
        if (_tilesMode == (i32)0)
            {
            String* v = Platform.env(String.withCString("XC_PAR_TILES"));
            _tilesMode = v.byteLength() > (u32)0 && v.byteAt((u32)0) == (u8)'0' ? (i32)2 : (i32)1;
            }
        return _tilesMode == (i32)1;
        }

    // The bytes a tile moves, in megabytes: XC_PAR_TILE_MB, default 8.
    static i64 _tileMb;
    static i64 tileMegabytes(void)
        {
        if (_tileMb == (i64)0)
            {
            String* v = Platform.env(String.withCString("XC_PAR_TILE_MB"));
            i64 n = (i64)0;
            for (u32 i = (u32)0; i < v.byteLength(); i = i + (u32)1)
                if (v.byteAt(i) >= (u8)'0' && v.byteAt(i) <= (u8)'9')
                    n = n * (i64)10 + (i64)(v.byteAt(i) - (u8)'0');
            _tileMb = n > (i64)0 && n <= (i64)1024 ? n : (i64)8;
            }
        return _tileMb;
        }

    static i64 nowUs(void)
        {
#if OS_windows
        i64 c = (i64)0;
        i64 f = (i64)1;
        QueryPerformanceCounter(&c);
        QueryPerformanceFrequency(&f);
        return (c / f) * (i64)1000000 + (c % f) * (i64)1000000 / f;
#elif ARCH_x86_64 || OS_linux || ARCH_wasm32 || OS_android
        _ParTimespec ts;
        clock_gettime((i32)1, (pointer)&ts);   // CLOCK_MONOTONIC on Linux
        return ts.sec * (i64)1000000 + ts.nsec / (i64)1000;
#elif ARCH_armv7
        // XTOS has no monotonic clock; until its kernel answers this, it reads
        // 0 and auto has nothing to compare, which on arm9 (no GPU) is no
        // loss: the block runs on the CPU's threads.
        _ParTimeval tv;
        tv.sec = (i64)0;
        tv.usec = (i32)0;
        gettimeofday((pointer)&tv, (pointer)0);
        return tv.sec * (i64)1000000 + (i64)tv.usec;
#else
        return (i64)(clock_gettime_nsec_np((i32)6) / (u64)1000); // CLOCK_MONOTONIC
#endif
        }

    static i32 parseDevice(u8* c)
        {
        if (parSameName(c, "cpu"))
            return (i32)1;
        if (parSameName(c, "gpu"))
            return (i32)2;
        if (parSameName(c, "gpus"))
            return (i32)3;
        if (parSameName(c, "all"))
            return (i32)4;
        return (i32)0; // "auto", or anything else
        }

    // The record for a block, made on first sight: the record of `name`
    // alone when src is null (setDevice), else of the block that name and
    // source make. A block's record starts with the device set for its name.
    static u32 slotFor(u8* name, u8* src)
        {
        u32 i = ParDevice._slotFor(name, src);
        // The tensor expression this thread's kernel computes, for the
        // report's name of the block (shown).
        u8* site = ParDevice.siteHere();
        if (site != (u8*)0)
            gParSlotSite[i] = site;
        return i;
        }

    static u32 _slotFor(u8* name, u8* src)
        {
        for (u32 i = (u32)0; i < gParBlocks; i = i + (u32)1)
            if (gParBlockSrc[i] == src && (gParBlock[i] == name || parSameName(gParBlock[i], name)))
                return i;
        if (gParBlocks >= (u32)(PAR_SLOTS - 1))
            return overflowSlot();
        u32 i = gParBlocks;
        initSlot(i, name);
        gParBlockSrc[i] = src;
        if (src != (u8*)0)
            for (u32 k = (u32)0; k < gParBlocks; k = k + (u32)1)
                if (gParBlockSrc[k] == (u8*)0 && parSameName(gParBlock[k], name))
                    gParSet[i] = gParSet[k];
        gParBlocks = gParBlocks + (u32)1;
        return i;
        }

    // The record of the block a chunk runs, kept on its head (Par.headOf),
    // so a run finds it without a search. A block's sliced stand-in
    // (ParSliceChunk) is that block (recordChunk).
    static u32 slotOf(ParChunk* proto)
        {
        ParHead* h = Par.headOf(proto.recordChunk());
        if (h.slot < (i32)0)
            h.slot = (i32)slotFor(h.name, h.src);
        return (u32)h.slot;
        }

    // The record of every block past PAR_SLOTS - 1: set to the CPU, so none
    // of them is measured, and none learns another's choice.
    static bool _overflowMade;
    static u32 overflowSlot(void)
        {
        u32 i = (u32)(PAR_SLOTS - 1);
        if (!_overflowMade)
            {
            _overflowMade = true;
            initSlot(i, "(more blocks)");
            gParBlockSrc[i] = (u8*)0;
            gParSet[i] = (i32)1;
            }
        return i;
        }

    static void initSlot(u32 i, u8* name)
        {
        gParBlock[i] = name;
        gParOneUpTo[i] = (i64)-1;
        gParSet[i] = (i32)-1;
        gParGpuUs[i] = (i64)-1;
        gParCpuUs[i] = (i64)-1;
        gParCpu1Us[i] = (i64)-1;
        gParCpuOne[i] = false;
        gParOneNow[i] = false;
        gParGpuRuns[i] = (u32)0;
        gParCpuRuns[i] = (u32)0;
        gParUser[i] = (i32)0;
        gParUserN[i] = (i64)0;
        gParCpuUpTo[i] = (i64)-1;
        gParGpuFrom[i] = (i64)-1;
        gParGpusUs[i] = (i64)-1;
        gParAllUs[i] = (i64)-1;
        gParGpusRuns[i] = (u32)0;
        gParAllRuns[i] = (u32)0;
        gParGpusFrom[i] = (i64)-1;
        gParAllFrom[i] = (i64)-1;
        gParRemUs[i] = (i64)-1;
        gParRemRuns[i] = (u32)0;
        gParRemFrom[i] = (i64)-1;
        gParLearned[i] = false;
        gParProgCount[i] = (u32)0;
        gParMeasN[i] = (i64)0;
        gParLastN[i] = (i64)0;
        gParMeasuring[i] = false;
        gParBounded[i] = false;
        gParSetRuns[i] = (u32)0;
        gParSetBest[i] = (i64)-1;
        gParRecheck[i] = (u32)0;
        gParWatch[i] = false;
        gParWatchCpu[i] = false;
        gParWatchStage[i] = (u32)0;
        gParWatchSeen[i] = false;
        for (u32 b = (u32)0; b < (u32)PAR_WATCH_BANDS; b = b + (u32)1)
            {
            u32 e = i * (u32)PAR_WATCH_BANDS + b;
            gParWatchUs[e] = (i64)0;
            gParWatchN[e] = (i64)0;
            gParWatchMaxN[e] = (i64)0;
            gParWatchRuns[e] = (u32)0;
            }
        gParWatchGap[i] = (i64)32;
        gParRecCpuUs[i] = (i64)-1;
        gParRecCpuN[i] = (i64)0;
        gParRecGpuUs[i] = (i64)-1;
        gParRecGpuN[i] = (i64)0;
#if PAR_CUDA
        gParApi[i] = (i32)0;
        gParCudaRuns[i] = (u32)0;
        gParVkRuns[i] = (u32)0;
        gParCudaUs[i] = (i64)-1;
        gParVkUs[i] = (i64)-1;
#endif
        }

    // Par.device(block, choice): the record of the name, which a block of
    // that name made later starts from, and every block of that name now.
    static void setDevice(u8* block, u8* choice)
        {
        if (parSameName(block, "par"))
            {
            gParAll = parseDevice(choice) + (i32)1; // 0 = not set
            return;
            }
        i32 dev = parseDevice(choice);
        gParSet[slotFor(block, (u8*)0)] = dev;
        for (u32 k = (u32)0; k < gParBlocks; k = k + (u32)1)
            if (gParBlockSrc[k] != (u8*)0 && parSameName(gParBlock[k], block))
                gParSet[k] = dev;
        }

    // XC_PAR_GPU=vulkan: on Windows, Vulkan even where CUDA is there.
    static bool vulkanOnly(void)
        {
        return Platform.env(String.withCString("XC_PAR_GPU")).equals(String.withCString("vulkan"));
        }

#if PAR_CUDA
    // XC_PAR_GPU's interface: 1 cuda, 2 vulkan, 0 neither (auto chooses).
    static i32 forcedApi(void)
        {
        String* v = Platform.env(String.withCString("XC_PAR_GPU"));
        if (v.equals(String.withCString("vulkan")))
            return (i32)2;
        if (v.equals(String.withCString("cuda")))
            return (i32)1;
        return (i32)0;
        }

    // The interface a GPU run of the block tries first: XC_PAR_GPU's, else
    // the one kept, else, while auto measures, CUDA and then Vulkan, each
    // warmed up and timed once. A run auto does not measure uses CUDA.
    static i32 gpuApi(ParChunk* proto)
        {
        i32 f = forcedApi();
        if (f != (i32)0)
            return f;
        u32 i = slotOf(proto);
        if (gParApi[i] != (i32)0)
            return gParApi[i];
        if (gParMeasuring[i] && gParCudaUs[i] != (i64)-1 && gParVkUs[i] == (i64)-1)
            return (i32)2;
        return (i32)1;
        }

    // The interface the GPU run about to start uses, for ranOnGpu.
    static void useApi(i32 api)
        {
        gParRanApi = api;
        }

    // The block could not run through api (no such device, or no kernel for
    // it): while auto measures, the other interface decides alone.
    static void cannotRun(ParChunk* proto, i32 api)
        {
        if (forcedApi() != (i32)0)
            return;
        u32 i = slotOf(proto);
        if (gParApi[i] != (i32)0 || !gParMeasuring[i])
            return;
        if (api == (i32)1)
            gParCudaUs[i] = (i64)-2;
        else
            gParVkUs[i] = (i64)-2;
        }
#endif

    // The host's RAM, bytes: total and free now (free 0 where the host does
    // not say cheaply). For a daemon's greeting.
    static void systemMemory(u64* total, u64* free)
        {
        *total = (u64)0;
        *free = (u64)0;
#if OS_windows
        u8 st[64];                      // MEMORYSTATUSEX
        memset((pointer)&st[0], (i32)0, (u64)64);
        *(u32*)(pointer)&st[0] = (u32)64;
        if (GlobalMemoryStatusEx((pointer)&st[0]) != (i32)0)
            {
            *total = *(u64*)(pointer)(&st[0] + 8);
            *free = *(u64*)(pointer)(&st[0] + 16);
            }
#elif ARCH_x86_64 || OS_linux || OS_android
        u8 si[128];                     // struct sysinfo: totalram at 32, freeram at 40, mem_unit at 104
        memset((pointer)&si[0], (i32)0, (u64)128);
        if (sysinfo((pointer)&si[0]) == (i32)0)
            {
            u64 unit = (u64)*(u32*)(pointer)(&si[0] + 104);
            if (unit == (u64)0)
                unit = (u64)1;
            *total = *(u64*)(pointer)(&si[0] + 32) * unit;
            *free = *(u64*)(pointer)(&si[0] + 40) * unit;
            }
#elif ARCH_arm64
        u64 mem = (u64)0;
        u64 len = (u64)8;
        if (sysctlbyname("hw.memsize", (pointer)&mem, &len, (pointer)0, (u64)0) == (i32)0)
            *total = mem;
#endif
        }

    // Read once: every run asks.
    static i32 _report;      // 0 unread, 1 set, 2 not
    static bool reporting(void)
        {
        if (_report == (i32)0)
            _report = Platform.env(String.withCString("XC_PAR_REPORT")).byteLength() > (u32)0 ? (i32)1 : (i32)2;
        return _report == (i32)1;
        }

    // The tensor expression whose kernel this thread runs, `file:line`
    // (xc_par_site), kept only while the report is on.
#if ARCH_wasm32
    static u8* _siteOne;     // one thread
#else
    static ThreadLocal* _site;
#endif
    static void siteSet(u8* site)
        {
        if (!ParDevice.reporting())
            return;
#if ARCH_wasm32
        _siteOne = site;
#else
        if (_site == (ThreadLocal*)0)
            _site = new ThreadLocal();
        _site.set((pointer)site);
#endif
        }

    // This thread's site, or null.
    static u8* siteHere(void)
        {
#if ARCH_wasm32
        return _siteOne;
#else
        return _site != (ThreadLocal*)0 ? (u8*)_site.get() : (u8*)0;
#endif
        }

    // A block's name as the report gives it: a tensor expression's block
    // (`tensor_contiguous`, `tensor_strided`) as `tensor <file>:<line>
    // (contiguous)`, the expression this thread's kernel computes; any other
    // as it is.
    static u8* shown(u8* name)
        {
        if (name == (u8*)0)
            return name;
        // This thread's, else the block's last (reported from another
        // thread, as a GPU's completion is).
        u8* site = ParDevice.siteHere();
        for (u32 i = (u32)0; site == (u8*)0 && i < gParBlocks; i = i + (u32)1)
            if (gParBlock[i] == name)
                site = gParSlotSite[i];
        if (site == (u8*)0)
            return name;
        u8* pre = (u8*)"tensor_";
        for (u32 k = (u32)0; k < (u32)7; k = k + (u32)1)
            if (name[k] != pre[k])
                return name;
        for (u32 i = (u32)0; i < gParShown; i = i + (u32)1)
            if (gParShownSite[i] == site && gParShownName[i] == name)
                return gParShownText[i].cString();
        if (gParShown >= (u32)32)
            return name;
        String* t = String.withFormat("tensor %s (%s)", site, name + 7);
        gParShownSite[gParShown] = site;
        gParShownName[gParShown] = name;
        gParShownText[gParShown] = t;
        gParShown = gParShown + (u32)1;
        return t.cString();
        }

    // XC_PAR_REPORT=2: the tile queue's timeline as well — each tile's
    // worker and its submit-to-done time — for placing the per-tile cost.
    static bool tracing(void)
        {
        return Platform.env(String.withCString("XC_PAR_REPORT")).equals(String.withCString("2"));
        }

    // 1 CPU, 2 GPU. XC_PAR first, then the user's settings, then the
    // program's and the block's own choice (choose()), then auto, by time
    // rather than by size (a few thousand
    // items can each be heavy): the CPU is measured first; a block it runs in
    // under a millisecond stays there, since the GPU's fixed costs alone are
    // more; otherwise the GPU is measured too, and the faster kept. Each
    // device's first run is a warm-up, not counted.
    // ── the kept choices ─────────────────────────────────────────────────

    static Settings* store(void)
        {
        // Not while the warm-up thread has it (Par.warmDecided).
        Par.warmDecided();
        if (_store == (Settings*)0)
            _store = openStore();
        // Purged here, on the thread that uses the store, and never on the
        // warm-up thread: a purge may write the store back, and the process
        // may end at any instant while that thread runs (a trap, an exit).
        if (!_storePurged)
            {
            _storePurged = true;
            purge(_store);
            }
        return _store;
        }

    // The store for the warm-up thread, while it decides (ParWarmUp.run):
    // opened and read, never purged or written there, so the process may end
    // at any instruction of that thread and leave the store as it was.
    // store() purges it on first use.
    static Settings* warmStore(void)
        {
        if (_store == (Settings*)0)
            _store = openStore();
        return _store;
        }

    static Settings* openStore(void)
        {
#if XTC_PLUGIN_PLAIN
        // A plain plugin (plugin-abi.md §3) keeps its learned choices for
        // this process only: the host's settings are the host's, not a
        // plugin's to read, purge or write.
        return Settings.memory();
#else
        String* name = String.withCString("xc-program");
        Array* av = Process.arguments();
        if (av != (Array*)0 && av.count() > (u32)0)
            {
            String* a0 = ((String*)av.get((u32)0)).lastPathComponent();
            if (a0.hasSuffix(String.withCString(".exe")))
                a0 = a0.substringBytes((u32)0, a0.byteLength() - (u32)4);
            if (a0.byteLength() > (u32)0)
                name = a0;
            }
        return Settings.standard(name);
#endif
        }

    // XC_PAR as this run sees it: `cpu` once --par-devices=cpu has taken the
    // lock (#1995), whatever the environment or --xc-par= says.
    static String* parEnv(void)
        {
        if (Par.cpuLocked())
            return String.withCString("cpu");
        return Platform.env(String.withCString("XC_PAR"));
        }

    // The environment's no to a warm-up, which main reads without opening the
    // store: XC_PAR_WARMUP=0 or XC_PAR=cpu.
    static bool warmUpRefused(void)
        {
        if (Platform.env(String.withCString("XC_PAR_WARMUP")).equals(String.withCString("0")))
            return true;
        return ParDevice.parEnv().equals(String.withCString("cpu"));
        }

    // Whether opening the GPU early, in the background, would pay (#230): the
    // run asks for a GPU (XC_PAR=gpu, gpus or all), the user's settings send
    // a block to one (par.<block> = gpu), or auto has learned a size from
    // which the GPU wins for some block. Never with XC_PAR=cpu or
    // XC_PAR_WARMUP=0.
    // Runs on the warm-up thread (ParWarmUp.run), given the store it opened.
    // The learned records it reads carry this compiler's version (keyHead), so
    // a store not yet purged gives the same answer.
    static bool warmUpWanted(Settings* st)
        {
        if (warmUpRefused())
            return false;
        String* env = ParDevice.parEnv();
        if (env.equals(String.withCString("gpu")) || env.equals(String.withCString("gpus")) || env.equals(String.withCString("all")))
            return true;
        if (st == (Settings*)0)
            return false;
        String* learned = keyHead("learned");
        String* user = String.withCString("par.");
        Array* ks = st.keys();
        for (u32 j = (u32)0; j < ks.count(); j = j + (u32)1)
            {
            String* k = (String*)ks.get(j);
            String* v = st.get(k);
            if (v == (String*)0)
                continue;
            if (k.hasPrefix(learned))
                {
                // cpuUpTo,gpuFrom,gpusFrom,allFrom[,api]: a GPU set (one
                // GPU, every GPU, or every device) has won at some size.
                Array* f = v.splitOnByte((u8)',');
                for (u32 q = (u32)1; q < (u32)4 && q < f.count(); q = q + (u32)1)
                    if (!((String*)f.get(q)).equals(String.withCString("-1")))
                        return true;
                }
            else if (k.hasPrefix(user) && v.equals(String.withCString("gpu")))
                return true;
            }
        return false;
        }

    // Once per process, on first open: drop learned/measuring/runs/resident/
    // variant/defer records that are not this compiler's (a different version prefix), so a release upgrade
    // re-learns rather than acting on another code generator's crossover, and
    // the old records do not pile up. XC_PAR_FORGET=1 drops ALL of them, for a
    // clean re-measure.
    static void purge(Settings* st)
        {
        bool forget = Platform.env(String.withCString("XC_PAR_FORGET")).byteLength() > (u32)0;
        String* curL = keyHead("learned");
        String* curM = keyHead("measuring");
        String* curR = keyHead("runs");
        String* curP = keyHead("resident");
        String* curV = keyHead("variant");
        String* curD = keyHead("defer");
        String* anyL = String.withCString("par.learned.");
        String* anyM = String.withCString("par.measuring.");
        String* anyR = String.withCString("par.runs.");
        String* anyP = String.withCString("par.resident.");
        String* anyV = String.withCString("par.variant.");
        String* anyD = String.withCString("par.defer.");
        Array* ks = st.keys();
        bool changed = false;
        for (u32 j = (u32)0; j < ks.count(); j = j + (u32)1)
            {
            String* k = (String*)ks.get(j);
            bool mine = k.hasPrefix(curL) || k.hasPrefix(curM) || k.hasPrefix(curR) || k.hasPrefix(curP)
                        || k.hasPrefix(curV) || k.hasPrefix(curD);
            bool ours = k.hasPrefix(anyL) || k.hasPrefix(anyM) || k.hasPrefix(anyR) || k.hasPrefix(anyP)
                        || k.hasPrefix(anyV) || k.hasPrefix(anyD);
            if (ours && (forget || !mine))
                {
                st.remove(k);
                changed = true;
                }
            }
        if (changed)
            st.save();
        }

    // FNV-1a over the bytes of s, from h.
    static u32 hash(u8* s, u32 h)
        {
        for (u32 k = (u32)0; s[k] != (u8)0; k = k + (u32)1)
            h = (h ^ (u32)s[k]) * (u32)16777619;
        return h;
        }

    // The CPU's part of the hardware key: its model where the system says,
    // and how many threads it runs.
    static String* cpuIdentity(void)
        {
#if ARCH_wasm32
        String* s = String.withCString("cpu:wasm:");     // no threads on wasm32: the GPU is the key
#else
        String* s = String.withFormat("cpu:%d:", Thread.cpuCount());
#endif
#if OS_windows
        s.append(Platform.env(String.withCString("PROCESSOR_IDENTIFIER")));
#elif ARCH_x86_64 || OS_linux || OS_android
        String* info = Files.readText(String.withCString("/proc/cpuinfo"));
        if (info != (String*)0)
            {
            Array* lines = info.splitOnByte((u8)10);
            for (u32 k = (u32)0; k < lines.count(); k = k + (u32)1)
                {
                String* l = (String*)lines.get(k);
                if (l.hasPrefix(String.withCString("model name")) || l.hasPrefix(String.withCString("Hardware")))
                    {
                    u32 c = l.indexOfByte((u8)':');
                    s.append(c != String.notFound() ? l.substringFromByte(c + (u32)1).trimmed() : l);
                    break;
                    }
                }
            }
#elif ARCH_arm64
        u8 brand[128];
        u64 len = (u64)127;
        brand[0] = (u8)0;
        if (sysctlbyname("machdep.cpu.brand_string", (pointer)&brand[0], &len, (pointer)0, (u64)0) == (i32)0)
            {
            brand[127] = (u8)0;
            s.appendCString(&brand[0]);
            }
#endif
        return s;
        }

    // Whether choose() will want the learned table, and so the GPU's identity
    // (Par.run asks the runtime only then: opening a GPU costs something).
    static bool needsHardware(ParChunk* proto)
        {
        if (_hw != (String*)0 && !_hwProv)
            return false;
        if (_mode == (i32)0)
            choose(proto, (i64)-1);       // reads XC_PAR
        if (_mode == (i32)1 || _mode == (i32)2 || _mode == (i32)5 || _mode == (i32)6)
            return false;
        u8* src = proto.gpuSource();
        if (!hasKernel(src))
            return false;
        u32 i = slotOf(proto);
        if (_mode == (i32)4)
            {
            // choose's order: the user's setting, Par.device, the block's
            // :device default, auto. Only auto measures.
            i32 u = userSetting(i);
            if (u == (i32)3)
                return true;
            if (u != (i32)5)
                return false;
            i32 dev = gParSet[i];
            if (dev < (i32)0 && gParAll > (i32)0)
                dev = gParAll - (i32)1;
            if (dev > (i32)0)
                return false;
            if (dev < (i32)0 && proto.defaultDevice() > (i32)0)
                return false;
            }
        return true;
        }

#if !ARCH_wasm32
    // The tile pool's worker identities for the hardware key, without starting
    // the pool when it can be helped (#1616). Starting it opens every GPU API
    // the machine has (CUDA's workers, then Vulkan only to read its device's
    // name), which a one-shot program paid even when its blocks ran on the
    // GPU it had already opened. So the key takes the identities the last
    // started pool had, kept in the store as par.workers.last with the GPU
    // identity they were seen with, while that GPU is the one open now; with
    // none kept, or another GPU, the pool is started as before. Whenever the
    // pool does start, workersStarted() puts its own list in their place.
    static String* _workersUsed;    // the identities the key was built from
    static String* workerIds(String* gpu)
        {
        // A started pool knows its identities; XC_PAR_WORKERS names a set of
        // its own (the user's, not the machine's), keyed as it is and never
        // kept as the machine's list.
        if (ParTiles.started() || ParTiles.explicit())
            return ParTiles.identities();
        Settings* st = store();
        if (st != (Settings*)0)
            {
            String* kept = st.get(String.withCString("par.workers.last"));
            String* mine = String.withString(gpu);
            mine.appendCString("|");
            if (kept != (String*)0 && kept.hasPrefix(mine))
                {
                _workersUsed = kept.substringBytes(mine.byteLength(), kept.byteLength() - mine.byteLength());
                countWorkers(_workersUsed);
                return _workersUsed;
                }
            }
        return ParTiles.identities();    // starts the pool; workersStarted keeps its list
        }

    // The GPU and remote workers in a kept list, as ParTiles.count() tells
    // them for a started pool: auto tries the GPUs together, every device and
    // a remote GPU only where there are such workers, so a key from the kept
    // list keeps those trials. Running one starts the pool, and a kept list
    // that no longer holds (a card gone) is then corrected (workersStarted).
    static void countWorkers(String* ids)
        {
        u32 gpus = (u32)0, remotes = (u32)0, at = (u32)0;
        while (at < ids.byteLength())
            {
            u32 end = at;
            while (end < ids.byteLength() && ids.byteAt(end) != (u8)',')
                end = end + (u32)1;
            String* id = ids.substringBytes(at, end - at);
            if (id.byteLength() > (u32)0 && !id.equals(String.withCString("cpu")))
                gpus = gpus + (u32)1;
            if (id.hasPrefix(String.withCString("remote:")))
                remotes = remotes + (u32)1;
            at = end + (u32)1;
            }
        gParGpuWorkers = gpus;
        gParRemoteWorkers = remotes;
        }

    // The pool has started and these are its identities: kept for the next
    // run's key, and, when the key was built from a kept list that differs (a
    // card gone or added since), the key is built again from these, so the
    // blocks read their learned choices under the right one (the provisional
    // key's path, #1549).
    static void workersStarted(String* ids)
        {
        String* gpu = Par.gpuIdentity();
        Settings* st = store();
        if (st != (Settings*)0)
            {
            String* now = String.withString(gpu);
            now.appendCString("|");
            now.append(ids);
            String* key = String.withCString("par.workers.last");
            String* was = st.get(key);
            if (was == (String*)0 || !was.equals(now))
                {
                st.set(key, now);
                st.save();
                }
            }
        if (_workersUsed != (String*)0 && !_workersUsed.equals(ids) && _hw != (String*)0)
            {
            _workersUsed = (String*)0;
            _hwProv = true;
            setHardware(gpu, ids);
            }
        }

#endif

    // The GPU's identity from its runtime ("" for none) and the tile queue's
    // workers (sorted, "" where there is no queue): the hardware key, so a
    // box with a second card learns apart from the same box with one.
    static void setHardware(String* gpu, String* workers)
        {
        String* both = String.withString(gpu);
        both.appendCString("|");
        both.append(cpuIdentity());
        if (workers.byteLength() > (u32)0)
            {
            both.appendCString("|");
            both.append(workers);
            }
        String* prov = _hwProv ? _hw : (String*)0;
        _hw = String.withFormat("%08x", hash(both.cString(), (u32)2166136261));
        _hwProv = false;
        // The blocks read their learned choices under the last run's key
        // (cpuUnderLastKey): under another key they are read again.
        if (prov != (String*)0 && !prov.equals(_hw))
            for (u32 k = (u32)0; k < gParBlocks; k = k + (u32)1)
                {
                gParLearned[k] = false;
                gParCpuUpTo[k] = (i64)-1;
                gParGpuFrom[k] = (i64)-1;
                gParGpusFrom[k] = (i64)-1;
                gParAllFrom[k] = (i64)-1;
                gParRemFrom[k] = (i64)-1;
                gParCpuOne[k] = false;
                gParOneUpTo[k] = (i64)-1;
                }
        if (reporting())
            Log.info("par: hardware key %s (%s)", _hw.cString(), both.cString());
        // Kept for the next run's start, while its GPU is still opening
        // (warmCpuFits, #230), with how long this GPU took to open in the
        // background (warmCpuFaster): rewritten only when it moves by more
        // than a quarter, not at every run.
        Settings* st = store();
        if (st != (Settings*)0)
            {
            bool dirty = false;
            String* key = String.withCString("par.hw.last");
            String* was = st.get(key);
            if (was == (String*)0 || !was.equals(_hw))
                {
                st.set(key, _hw);
                dirty = true;
                }
            if (gParWarmOpenUs > (i64)0)
                {
                String* ok = String.withFormat("par.open.%s", _hw.cString());
                String* ov = st.get(ok);
                i64 old = (i64)-1;
                if (ov != (String*)0)
                    {
                    u32 at = (u32)0;
                    old = num(ov.cString(), &at);
                    }
                if (old <= (i64)0 || gParWarmOpenUs * (i64)4 > old * (i64)5 || gParWarmOpenUs * (i64)5 < old * (i64)4)
                    {
                    st.set(ok, String.withFormat("%ld", gParWarmOpenUs));
                    dirty = true;
                    }
                }
            if (dirty)
                st.save();
            }
        }

    // The CPU's time an item for block i (ns), kept once under the hardware
    // key from a run of the CPU path (#230), for warmCpuFaster.
    static void noteCpuRate(u32 i, ParChunk* proto, i64 n, i64 us)
        {
        if (_hw == (String*)0 || n <= (i64)0 || us <= (i64)0 || gParRateKept[i])
            return;
        gParRateKept[i] = true;
        Settings* st = store();
        if (st == (Settings*)0)
            return;
        String* key = String.withFormat("par.cpurate.%s.%s.%08x", _hw.cString(), gParBlock[i], hash(proto.gpuSource(), (u32)2166136261));
        if (st.get(key) != (String*)0)
            return;
        st.set(key, String.withFormat("%ld", us * (i64)1000 / n + (i64)1));
        st.save();
        }

    // A run auto would send to the GPU, coming while the GPU is still
    // opening (#230): whether the CPU finishes it before the GPU would be
    // open, from this GPU's kept opening time less the time already spent
    // (elapsed) and the block's kept CPU rate. Only a block whose result is
    // the same bits on either device: no reductions (a CPU and a GPU fold
    // their partials in different groupings), no array reduction, and no
    // float code built for speed (` fast`: a GPU may fuse it differently).
    static bool warmCpuFaster(ParChunk* proto, i64 n, i64 elapsed)
        {
        if (_hw != (String*)0 || n <= (i64)0 || !needsHardware(proto))
            return false;
        u8* src = proto.gpuSource();
        if (isFast(src) || countWord(src, "red=") > (u32)0 || countWord(src, "arr=") > (u32)0)
            return false;
        Settings* st = store();
        if (st == (Settings*)0)
            return false;
        String* last = st.get(String.withCString("par.hw.last"));
        if (last == (String*)0 || last.byteLength() == (u32)0)
            return false;
        String* ov = st.get(String.withFormat("par.open.%s", last.cString()));
        u32 i = slotOf(proto);
        String* rv = st.get(String.withFormat("par.cpurate.%s.%s.%08x", last.cString(), gParBlock[i], hash(src, (u32)2166136261)));
        if (ov == (String*)0 || rv == (String*)0)
            return false;
        u32 a = (u32)0;
        u32 b = (u32)0;
        i64 left = num(ov.cString(), &a) - elapsed;
        i64 cpuUs = num(rv.cString(), &b) * n / (i64)1000;
        return left > (i64)0 && cpuUs < left;
        }

    // A run that comes while the GPU is still opening in the background
    // (#230): whether it can start on the CPU at once rather than wait. Only
    // where auto would choose, and its choices kept under the last run's
    // hardware key say the CPU wins at n items (n no more than cpuUpTo): the
    // CPU is then what a run with the GPU open would take, so the device and
    // the results are the same. Anything else waits for the GPU as before.
    static bool warmCpuFits(ParChunk* proto, i64 n)
        {
        if ((_hw != (String*)0 && !_hwProv) || n <= (i64)0 || !needsHardware(proto))
            return false;
        Settings* st = store();
        if (st == (Settings*)0)
            return false;
        String* last = st.get(String.withCString("par.hw.last"));
        if (last == (String*)0 || last.byteLength() == (u32)0)
            return false;
        u32 i = slotOf(proto);
        String* key = keyHead("learned");
        key.append(last);
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        key.appendFormat(".%08x", hash(proto.gpuSource(), (u32)2166136261));
        String* v = st.get(key);
        if (v == (String*)0)
            return false;
        // cpuUpTo first, as readLearned reads it (-1: the CPU never wins).
        u8* c = v.cString();
        if (c[0] == (u8)'-')
            return false;
        u32 at = (u32)0;
        return num(c, &at) >= n;
        }

    // A run auto would look its choice up for, before the GPU is known
    // (#1549): when its learned choices, kept under the last run's hardware
    // key, put n items on the CPU, that key is taken as this run's, and the
    // GPU is not asked anything: opening it costs every such run up to a
    // second and more, for a block that runs a few items on one thread.
    // False: the run asks for the GPU (setHardware) as before.
    static bool cpuUnderLastKey(ParChunk* proto, i64 n)
        {
        if (!warmCpuFits(proto, n))
            return false;
        if (_hw == (String*)0)
            {
            _hw = store().get(String.withCString("par.hw.last"));
            _hwProv = true;
            if (reporting())
                Log.info("par: %s: its choice at this size is the CPU; the GPU is not opened", ParDevice.shown(gParBlock[slotOf(proto)]));
            }
        return true;
        }

    // The user's setting for block i: par.<block>, else par.
    static i32 userSetting(u32 i)
        {
        if (gParUser[i] != (i32)0)
            return gParUser[i];
        Settings* st = store();
        String* key = String.withCString("par.");
        key.appendCString(gParBlock[i]);
        String* v = st.get(key);
        if (v == (String*)0)
            v = st.get(String.withCString("par"));
        i32 u = (i32)5;
        if (v != (String*)0)
            {
            if (v.equals(String.withCString("cpu"))) u = (i32)1;
            else if (v.equals(String.withCString("gpu"))) u = (i32)2;
            else if (v.equals(String.withCString("auto"))) u = (i32)3;
            else if (v.equals(String.withCString("gpus"))) u = (i32)6;
            else if (v.equals(String.withCString("all"))) u = (i32)7;
            else if (v.byteLength() > (u32)0 && v.byteAt((u32)0) >= (u8)'0' && v.byteAt((u32)0) <= (u8)'9')
                {
                u32 at = (u32)0;
                gParUserN[i] = num(v.cString(), &at);
                u = (i32)4;
                }
            }
        gParUser[i] = u;
        return u;
        }

    // The key prefix for the current compiler: `par.<kind>.v<version>.`. The
    // version is in the key so a new release's records never collide with an
    // older one's — what a block learned under a different code generator could
    // be wrong even with the same record shape (the CPU/GPU crossover moves).
    // purge() below drops records whose prefix is not the current one.
    static String* keyHead(u8* kind)
        {
        String* p = String.withCString("par.");
        p.appendCString(kind);
        p.appendCString(".v");
        p.appendCString(PAR_CACHE_VER);
        p.appendCString(".");
        return p;
        }
    static String* learnedKey(u32 i, ParChunk* proto)
        {
        String* key = keyHead("learned");
        key.append(_hw);
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        key.appendFormat(".%08x", hash(proto.gpuSource(), (u32)2166136261));
        return key;
        }

    // The kernel a block keeps on this device, or the times measured so far:
    // `plain`, `trips`, or `<plain us>,<trips us>` while auto measures (so a
    // program that runs the block once per process still finishes).
    static String* variantKey(u32 i, ParChunk* proto)
        {
        String* key = keyHead("variant");
        key.append(_hw);
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        key.appendFormat(".%08x", hash(proto.gpuSource(), (u32)2166136261));
        return key;
        }

    static void readVariant(u32 i, ParChunk* proto)
        {
        if (gParVarRead[i] || _hw == (String*)0)
            return;
        gParVarRead[i] = true;
        gParVarUs[i * (u32)2] = (i64)-1;
        gParVarUs[i * (u32)2 + (u32)1] = (i64)-1;
        String* v = store().get(variantKey(i, proto));
        if (v == (String*)0)
            return;
        if (v.equals(String.withCString("plain")))
            gParVarKept[i] = (u32)1;
        else if (v.equals(String.withCString("trips")))
            gParVarKept[i] = (u32)2;
        else
            {
            u8* c = v.cString();
            u32 at = (u32)0;
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                {
                bool ng = c[at] == (u8)'-';
                if (ng) at = at + (u32)1;
                i64 x = num(c, &at);
                gParVarUs[i * (u32)2 + k] = ng ? (i64)-1 : x;
                if (c[at] == (u8)',') at = at + (u32)1;
                }
            }
        }

    static void saveVariant(u32 i, ParChunk* proto)
        {
        if (_hw == (String*)0)
            return;
        String* v = gParVarKept[i] == (u32)1 ? String.withCString("plain")
                  : gParVarKept[i] == (u32)2 ? String.withCString("trips")
                  : String.withFormat("%ld,%ld", gParVarUs[i * (u32)2], gParVarUs[i * (u32)2 + (u32)1]);
        Settings* st = store();
        st.set(variantKey(i, proto), v);
        st.save();
        }

    // Whether the block's GPU runs defer on this device (#1692): `wait`,
    // `defer`, or `<waiting us>,<deferred us>` while auto times them. Keyed by
    // the device the run went to, so one block learns on CUDA and Vulkan apart.
    static String* deferKey(u32 i, u32 api, u32 band, ParChunk* proto)
        {
        String* key = keyHead("defer");
        key.append(deferHw());
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        key.appendFormat(".%08x.%u.b%u", hash(proto.gpuSource(), (u32)2166136261), api, band);
        return key;
        }

    // The GPU the defer records are kept under: a hash of its identity alone,
    // not auto's hardware key, which is made only when auto looks its table
    // up. A block put on the GPU by a setting or XC_PAR=gpu keeps its choice
    // too, so only a program's first run times both ways, and the CPU has no
    // part in whether a GPU run should wait. 0 where there is no GPU identity.
    static String* _defHw;
    static String* deferHw(void)
        {
        if (_defHw == (String*)0)
            {
            String* g = Par.gpuIdentity();
            if (g == (String*)0 || g.byteLength() == (u32)0)
                return (String*)0;
            _defHw = String.withFormat("g%08x", hash(g.cString(), (u32)2166136261));
            }
        return _defHw;
        }

    // The defer tables' entry for block i on an interface in a size band.
    static u32 deferIndex(u32 i, u32 api, u32 band)
        {
        return (i * (u32)3 + api) * (u32)PAR_DEFER_BANDS + band;
        }

    // A run's size band: two powers of two a band (a choice learned over a
    // million items need not hold over sixteen million: the GPU's share of the
    // period grows with the size). The edges are at odd powers of two, 2^11,
    // 2^13 … 2^23, so that 2^20 items and 2^20 - 1 (a block and its neighbour
    // over one fewer) share a band.
    static u32 deferBand(i64 n)
        {
        u32 bits = (u32)0;
        for (i64 v = n; v > (i64)0; v = v >> (i64)1)
            bits = bits + (u32)1;
        u32 b = bits / (u32)2;
        b = b > (u32)5 ? b - (u32)5 : (u32)0;
        return b < (u32)PAR_DEFER_BANDS ? b : (u32)PAR_DEFER_BANDS - (u32)1;
        }

    // The interface a run goes through now, as the defer tables index it.
    static u32 deferApi(void)
        {
#if PAR_CUDA
        return gParRanApi == (i32)1 ? (u32)1 : gParRanApi == (i32)2 ? (u32)2 : (u32)0;
#else
        return (u32)0;
#endif
        }

    static void readDefer(u32 i, u32 api, u32 band, ParChunk* proto)
        {
        u32 k = deferIndex(i, api, band);
        if (gParDefRead[k])
            return;
        gParDefRead[k] = true;
        gParDefUs[k * (u32)2] = (i64)-1;
        gParDefUs[k * (u32)2 + (u32)1] = (i64)-1;
        if (deferHw() == (String*)0)
            return;                 // learned in this process only
        String* v = store().get(deferKey(i, api, band, proto));
        if (v == (String*)0)
            return;
        // Only a decision is kept, never a trial's partial times: a trial
        // pieced together from many short processes timed each one's first,
        // cold periods (the GPU and caches just woken) and decided wrongly
        // (Metal kept waiting for two blocks that defer faster, 1.29 times
        // 1.1's time). A process that cannot finish a trial learns nothing
        // and runs the back end's default, as 1.1 did.
        if (v.equals(String.withCString("wait")))
            gParDefKept[k] = (u32)1;
        else if (v.equals(String.withCString("defer")))
            gParDefKept[k] = (u32)2;
        }

    static void saveDefer(u32 i, u32 api, u32 band, ParChunk* proto)
        {
        u32 k = deferIndex(i, api, band);
        if (deferHw() == (String*)0 || gParDefKept[k] == (u32)0)
            return;                 // a decision only (readDefer)
        String* v = gParDefKept[k] == (u32)1 ? String.withCString("wait") : String.withCString("defer");
        Settings* st = store();
        st.set(deferKey(i, api, band, proto), v);
        st.save();
        }

    // Its reports say "defer choice", not auto's words for the CPU/GPU choice
    // ("auto picks", "auto keeps", "learned"): a defer trial never measures
    // or changes that choice (it runs only while the block is not measured,
    // and touches no bounds), and a program's later run that times its
    // blocks' defer ways is not measuring again (tests/par/keep.sh).
    // A timed run of block i, waiting (deferred false) or deferred, with the
    // host's blocked time: once the block has run a few times settled, and
    // its runs block for long enough to matter (PAR_SMALL_US, the small
    // path's bound), the other way is timed next; with both known the shorter
    // is kept, as the faster kernel is (#6).
    static void deferSample(u32 i, u32 api, ParChunk* proto, bool deferred, i64 blocked)
        {
        u32 k = deferIndex(i, api, gParDefLastBand[i]);
        if (gParMeasuring[i] || gParDefOn == (i32)2 || gParDefOn == (i32)3)
            return;
        readDefer(i, api, gParDefLastBand[i], proto);
        if (gParDefKept[k] != (u32)0)
            return;
        gParDefSeen[k] = gParDefSeen[k] + (u32)1;
        if (gParDefSeen[k] < (u32)3 && gParDefNow[k] == (u32)0)
            return;
        if (gParDefNow[k] == (u32)0 && blocked < (i64)20)     // Par.xc's PAR_SMALL_US
            return;
        if (gParDefTrial != (u32)0 && gParDefTrial != k + (u32)1)
            {
            gParDefSkips = gParDefSkips + (u32)1;
            if (gParDefSkips < (u32)PAR_DEFER_HOLD)
                return;
            gParDefTrial = (u32)0;      // the one being timed stopped running
            }
        if (gParDefTrial == (u32)0)
            {
            if (gParDefTrialsRun > (u32)0 && gParDefSinceTrial < (u32)PAR_DEFER_TRIAL_GAP)
                return;
            gParDefTrialsRun = gParDefTrialsRun + (u32)1;
            }
        gParDefTrial = k + (u32)1;
        gParDefSkips = (u32)0;
        // Each way keeps the MEAN of its PAR_DEFER_TRIES timed periods. Not the
        // best: a deferred block's cost comes unevenly (the periods that end in
        // a drain carry the GPU's wait, the others little), so its best period
        // missed the drain and deferring won where it was slower (Vulkan, a
        // block over 16M floats the host reads after working: 58 ms deferred
        // against 52.7 waiting, and auto kept deferring). The mean charges every
        // period its share.
        u32 m = deferred ? (u32)1 : (u32)0;
        u32 e = k * (u32)2 + m;
        // A run that went the other way than the one being timed (a block
        // whose run could not defer: not a parkable heap block, a reduction
        // on Vulkan) adds nothing once its way is timed, and saves nothing.
        if (gParDefNow[k] != (u32)0 && gParDefNow[k] != m + (u32)1 && gParDefCnt[e] >= (u32)PAR_DEFER_TRIES)
            return;
        gParDefCnt[e] = gParDefCnt[e] + (u32)1;
        if (gParDefCnt[e] == (u32)1)
            gParDefDrainAt[e] = gParDefDrains;
        if (gParDefUs[e] < (i64)0 || gParDefCnt[e] == (u32)1)
            gParDefUs[e] = blocked;
        else
            gParDefUs[e] = gParDefUs[e] + (blocked - gParDefUs[e]) / (i64)gParDefCnt[e];
        i64 w = gParDefUs[k * (u32)2];
        i64 d = gParDefUs[k * (u32)2 + (u32)1];
        u32 next = (u32)0;
        // A way far slower than the other's mean (half as long again) needs
        // no more runs to lose: a trial costs two bad periods, not
        // PAR_DEFER_TRIES (a deferred run of a block read straight after
        // took five times a waiting one on Vulkan).
        u32 o = k * (u32)2 + ((u32)1 - m);
        // Two periods at least, by their mean: one period preempted on a busy
        // machine ended a trial that the way would have won.
        bool lost = gParDefCnt[o] >= (u32)PAR_DEFER_TRIES && gParDefUs[o] >= (i64)0
                    && gParDefCnt[e] >= (u32)2 && gParDefUs[e] * (i64)2 > gParDefUs[o] * (i64)3;
        // The window holds whole drain cycles: a deferred way is not timed
        // until a drain has landed in its window (a block that drains every
        // few periods costs its share of each drain), else its mean is the
        // cheap periods alone.
        bool undrained = deferred && gParDefDrains == gParDefDrainAt[e] && gParDefCnt[e] < (u32)PAR_DEFER_SPAN;
        if (lost)
            gParDefCnt[e] = (u32)PAR_DEFER_TRIES;
        else if (gParDefCnt[e] < (u32)PAR_DEFER_TRIES || undrained)
            next = m + (u32)1;                                 // this way again
        else if (gParDefCnt[k * (u32)2 + ((u32)1 - m)] < (u32)PAR_DEFER_TRIES)
            next = (u32)2 - m;                                 // the other way
        if (next != (u32)0)
            {
            bool fresh = gParDefNow[k] != next;
            gParDefNow[k] = next;
            saveDefer(i, api, gParDefLastBand[i], proto);
            if (fresh && reporting())
                Log.info("par: %s: defer choice: times %s runs next (%s took %ld us of the host's time)", ParDevice.shown(gParBlock[i]),
                         next == (u32)2 ? "deferred" : "waiting", deferred ? "deferred" : "waiting", blocked);
            return;
            }
        // The back end's default unless the other way is clearly shorter.
        bool deferWins = gParDefDflt[k] == (u32)2
                         ? !(w * (i64)100 <= d * (i64)(100 - PAR_DEFER_MARGIN))
                         : d * (i64)100 <= w * (i64)(100 - PAR_DEFER_MARGIN);
        gParDefKept[k] = deferWins ? (u32)2 : (u32)1;
        gParDefNow[k] = (u32)0;
        gParDefTrial = (u32)0;
        gParDefSinceTrial = (u32)0;
        saveDefer(i, api, gParDefLastBand[i], proto);
        if (reporting())
            Log.info("par: %s: defer choice: %s runs win (the host waits %ld us waiting, %ld us deferred)", ParDevice.shown(gParBlock[i]),
                     deferWins ? "deferred" : "waiting", w, d);
        }

    // Whether block proto's next GPU run defers (#1692): XC_PAR_DEFER forces
    // either way; else what auto learned for the block on this device (on
    // the GPU however it got there: auto, a setting or XC_PAR=gpu), or the
    // way it is timing next; else the back end's default (dflt: CUDA and
    // Metal defer, Vulkan waits). Never while auto measures the block.
    // This thread, for a chain's mark: its id where the runtime has one,
    // else 0 (a target whose blocks all run on one thread).
    static u32 chainThread(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows || ARCH_wasm32
        return _xt_thread_self_id();
#else
        return (u32)0;
#endif
        }

    // Par.chainNext (#862): this thread's next run is a link.
    static void chainNext(void)
        {
        gParChainTid = ParDevice.chainThread() + (u32)1;
        }

    // Par.run: whether this run is a link, and whether it is in a chain.
    static void chainTake(void)
        {
        bool mine = gParChainTid == ParDevice.chainThread() + (u32)1;
        gParChainTid = (u32)0;
        gParChainFirst = mine && !gParChainOpen;
        if (gParChainFirst)
            gParChainEpoch = gParChainEpoch + (u32)1;
        gParRunLink = mine;
        gParRunInChain = mine || gParChainOpen;
        gParChainOpen = mine;
        }

    // Par.chainEnd: the loop whose last block was a link has exited.
    static void chainEnd(void)
        {
        gParChainOpen = false;
        chainClose();
        }

    // After a run (Par.run): the chain ended with it, so its last unit does.
    static void chainAfter(void)
        {
        gParChainFirst = false;
        if (!gParChainOpen)
            chainClose();
        }

    // A run's part in auto's placing of a chain (dispatchOne): 0 none, 1
    // the head (a new chain's first run, or the head again: the unit before
    // ends), 2 a block that follows the head.
    static i32 chainRole(ParChunk* proto)
        {
        if (!gParRunInChain)
            return (i32)0;
        i32 i = (i32)slotOf(proto);
        if (gParChainFirst || gParChainHead < (i32)0)
            {
            gParChainFirst = false;
            chainClose();
            gParChainHead = i;
            return (i32)1;
            }
        if (i == gParChainHead)
            {
            chainClose();
            return (i32)1;
            }
        return (i32)2;
        }

    // The head chose dev: a unit begins.
    static void chainLead(ParChunk* proto, i32 dev)
        {
        gParChainProto = proto;
        gParChainDev = dev;
        gParChainApi = (i32)0;
        gParChainMeasuring = gParMeasuring[(u32)gParChainHead];
        gParChainHeld = (u32)0;
        gParChainT0 = nowUs();
        }

#if PAR_CUDA
    // The interface the head's GPU run tried first: a follower tries it too.
    static i32 chainApi(ParChunk* proto, i32 role)
        {
        if (role == (i32)2 && gParChainApi != (i32)0)
            return gParChainApi;
        i32 api = gpuApi(proto);
        if (role == (i32)1)
            gParChainApi = api;
        return api;
        }
#endif

    // A follower's device: the head's, with none of auto's measuring of its
    // own (the parts of choose a run needs: its slot, kernel variant and item
    // count). The tile queue's sets place each block themselves: a follower
    // of such a head chooses as a block of its own does.
    static i32 chainFollow(ParChunk* proto, i64 n)
        {
        if (gParChainDev >= (i32)3)
            return choose(proto, n);
        u32 i = slotOf(proto);
        gParRunSlot = (i32)i;
        readVariant(i, proto);
        mode();
        if (n >= (i64)0)
            gParLastN[i] = n;
        gParMeasuring[i] = false;
        gParBounded[i] = false;
        // A head timed on one thread: its unit is too.
        gParOneNow[i] = gParChainDev == (i32)1 && gParChainMeasuring && gParOneNow[(u32)gParChainHead];
        if (reporting() && gParChainMeasuring)
            Log.info("par: %s: follows %s, the first block of its chain, onto the %s", ParDevice.shown(gParBlock[i]), gParBlock[(u32)gParChainHead],
                     gParChainDev == (i32)1 ? "CPU" : "GPU");
        return gParChainDev;
        }

    // The head's report, held while auto measures it in a chain: true when
    // held (ranOnCpu, ranOnGpu), for chainClose to make with the unit's time.
    static bool chainHold(u32 bi, u32 kind, ParLayout* l, i64 took, i64 gpuUs)
        {
        if (gParChainClosing || !gParChainMeasuring || gParChainHeld != (u32)0 || (i32)bi != gParChainHead)
            return false;
        gParChainHeld = kind;
        gParChainHeldL = l;
        gParChainHeldTook = took;
        gParChainHeldGpu = gpuUs;
#if PAR_CUDA
        gParChainHeldApi = gParRanApi;
#endif
        gParChainHeldTrips = gParLastTrips;
        return true;
        }

    // The unit ends: the head's held report is made with the unit's whole
    // time, its own run and every run after it.
    static void chainClose(void)
        {
        u32 kind = gParChainHeld;
        gParChainHeld = (u32)0;
        gParChainMeasuring = false;
        if (kind == (u32)0)
            {
            if (!gParChainOpen)
                gParChainHead = (i32)-1;
            return;
            }
        i64 total = nowUs() - gParChainT0;
        if (total < gParChainHeldTook)
            total = gParChainHeldTook;
        if (reporting())
            Log.info("par: %s: auto times the chain it leads: %ld us on the %s (the block alone %ld us)",
                     ParDevice.shown(gParBlock[(u32)gParChainHead]), total, kind == (u32)1 ? "CPU" : "GPU", gParChainHeldTook);
#if PAR_CUDA
        i32 api = gParRanApi;
        gParRanApi = gParChainHeldApi;
#endif
        bool trips = gParLastTrips;
        gParLastTrips = gParChainHeldTrips;
        gParChainClosing = true;
        if (kind == (u32)1)
            ranOnCpu(gParChainProto, total);
        else
            ranOnGpu(gParChainProto, gParChainHeldL, total,
                     gParChainHeldGpu >= (i64)0 ? gParChainHeldGpu + total - gParChainHeldTook : (i64)-1);
        gParChainClosing = false;
#if PAR_CUDA
        gParRanApi = api;
#endif
        gParLastTrips = trips;
        if (!gParChainOpen)
            gParChainHead = (i32)-1;
        }

    static bool runIsLink(void)
        {
        return gParRunLink;
        }

    static bool runInChain(void)
        {
        return gParRunInChain;
        }

    // The chain the run under way belongs to (runInChain): a WebGPU binding
    // synced in the same chain is still current on the device.
    static u32 chainEpoch(void)
        {
        return gParChainEpoch;
        }

    static bool deferWanted(ParChunk* proto, bool dflt)
        {
        if (!deferOn())
            return false;
        // A sliced run (#146) is waited for: its fields are scattered back as
        // soon as it returns. So is the plain run auto times against it.
        if (gParSliceRun)
            return false;
        u32 i = slotOf(proto);
        u32 api = deferApi();
        u32 k = deferIndex(i, api, gParDefBand[i]);
        if (gParMeasuring[i])
            return false;
        // A chain's link is not waited for where the back end defers by
        // default (CUDA, Metal; #862): Vulkan's frames lose on chains of
        // small runs, and Vulkan's chain runs are its own work.
        if (gParDefOn == (i32)3 || (gParRunLink && dflt))
            return true;
        readDefer(i, api, gParDefBand[i], proto);
        gParDefDflt[k] = dflt ? (u32)2 : (u32)1;
        if (gParDefKept[k] != (u32)0)
            {
            // A kept choice is timed again now and then (as a size kept on
            // the lanes is, cfdc388fb): one taken on a busy machine, or before
            // the program changed what it does around the block, need not
            // stand for good.
            gParDefKeptRuns[k] = gParDefKeptRuns[k] + (u32)1;
            if (gParDefKeptRuns[k] < (u32)PAR_DEFER_RECHECK)
                return gParDefKept[k] == (u32)2;
            bool was = gParDefKept[k] == (u32)2;
            gParDefKept[k] = (u32)0;
            gParDefKeptRuns[k] = (u32)0;
            gParDefSeen[k] = (u32)0;
            gParDefCnt[k * (u32)2] = (u32)0;
            gParDefCnt[k * (u32)2 + (u32)1] = (u32)0;
            gParDefUs[k * (u32)2] = (i64)-1;
            gParDefUs[k * (u32)2 + (u32)1] = (i64)-1;
            return was;
            }
        if (gParDefNow[k] != (u32)0)
            return gParDefNow[k] == (u32)2;
        return dflt;
        }

    // A GPU candidate's timed run, for a block with two kernels: true while
    // the other kernel still has to be timed (the next run takes it; the GPU
    // is not settled yet), false once both are, with *best the faster time and
    // the faster kernel kept. A block with one kernel, or one whose kernel is
    // already kept, settles at once.
    static bool variantPending(u32 i, ParChunk* proto, i64 t, i64* best)
        {
        *best = t;
        if (gParVarNow[i] == (u32)0 || gParVarKept[i] != (u32)0)
            return false;
        u32 cur = gParVarNow[i] - (u32)1;
        gParVarUs[i * (u32)2 + cur] = t;
        i64 other = gParVarUs[i * (u32)2 + ((u32)1 - cur)];
        if (other < (i64)0)
            {
            gParVarNow[i] = (u32)2 - cur;           // the other kernel, next
            gParWarmRuns[i * (u32)5] = (u32)0;      // which warms up again
            saveVariant(i, proto);
            if (reporting())
                Log.info("par: %s: auto times the %s kernel next", ParDevice.shown(gParBlock[i]), cur == (u32)0 ? "trips" : "plain");
            return true;
            }
        i64 p = gParVarUs[i * (u32)2];
        i64 q = gParVarUs[i * (u32)2 + (u32)1];
        gParVarKept[i] = q < p ? (u32)2 : (u32)1;
        *best = q < p ? q : p;
        saveVariant(i, proto);
        if (reporting())
            Log.info("par: %s: auto keeps the %s kernel (plain %ld us, trips %ld us)", ParDevice.shown(gParBlock[i]),
                     gParVarKept[i] == (u32)2 ? "trips" : "plain", p, q);
        return false;
        }

    // ── the probe (XC_PAR_PROBE=1) ─────────────────────────────────────
    // A block's first run sweeps tile sizes per worker and writes what it
    // found as PRIORS: the device crossover into the learned record, the
    // per-worker boundaries here, `<ident>:<knee>:<saturation>:<rate>;…`
    // (rate in items per us times 1024). Run-time learning starts from
    // them and keeps adjusting; the probe only says where to begin.
    static i32 _probe;       // 0 unread, 1 set, 2 not
    static bool probing(void)
        {
        if (_probe == (i32)0)
            _probe = Platform.env(String.withCString("XC_PAR_PROBE")).byteLength() > (u32)0 ? (i32)1 : (i32)2;
        return _probe == (i32)1;
        }
    static bool probed(ParChunk* proto)
        {
        return gParProbed[slotOf(proto)];
        }
    static void setProbed(ParChunk* proto)
        {
        gParProbed[slotOf(proto)] = true;
        }
    static String* probeKey(u32 i, ParChunk* proto)
        {
        String* key = keyHead("probe");
        key.append(_hw);
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        key.appendFormat(".%08x", hash(proto.gpuSource(), (u32)2166136261));
        return key;
        }
    static void saveProbe(ParChunk* proto, String* record)
        {
        if (_hw == (String*)0)
            return;
        Settings* st = store();
        st.set(probeKey(slotOf(proto), proto), record);
        st.save();
        }
    // The probe's boundaries for one worker of a block, or false.
    static bool probePrior(ParChunk* proto, String* ident, i64* knee, i64* saturation, i64* rate)
        {
        if (_hw == (String*)0)
            return false;
        String* v = store().get(probeKey(slotOf(proto), proto));
        if (v == (String*)0)
            return false;
        Array* entries = v.splitOnByte((u8)';');
        for (u32 e = (u32)0; e < entries.count(); e = e + (u32)1)
            {
            String* en = (String*)entries.get(e);
            // ident:knee:sat:rate — the ident itself may hold ':' (remote:host:…),
            // so the three numbers are read from the END.
            u32 c3 = (u32)$FFFFFFFF;
            u32 c2 = (u32)$FFFFFFFF;
            u32 c1 = (u32)$FFFFFFFF;
            for (u32 k = en.byteLength(); k > (u32)0; k = k - (u32)1)
                if (en.byteAt(k - (u32)1) == (u8)':')
                    {
                    if (c3 == (u32)$FFFFFFFF) c3 = k - (u32)1;
                    else if (c2 == (u32)$FFFFFFFF) c2 = k - (u32)1;
                    else if (c1 == (u32)$FFFFFFFF) { c1 = k - (u32)1; break; }
                    }
            if (c1 == (u32)$FFFFFFFF)
                continue;
            if (!en.substringBytes((u32)0, c1).equals(ident))
                continue;
            u8* s = en.cString();
            u32 at = c1 + (u32)1;
            *knee = num(s, &at);
            at = c2 + (u32)1;
            *saturation = num(s, &at);
            at = c3 + (u32)1;
            *rate = num(s, &at);
            return true;
            }
        return false;
        }

    static String* progressKey(u32 i, ParChunk* proto)
        {
        String* key = keyHead("measuring");
        key.append(_hw);
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        key.appendFormat(".%08x", hash(proto.gpuSource(), (u32)2166136261));
        return key;
        }

    // The measurements an earlier process of this program left unfinished
    // (<n>,<cpu us>,<gpu us>,<gpus us>,<all us>,<remote us>,<one thread us>;
    // entries separated by ';'):
    // a block run a few times a process still learns in the end. Each
    // candidate still warms up once in every process.
    static void readProgress(u32 i, ParChunk* proto)
        {
        gParProgCount[i] = (u32)0;
        String* v = store().get(progressKey(i, proto));
        if (v == (String*)0)
            return;
        u8* c = v.cString();
        u32 at = (u32)0;
        while (c[at] != (u8)0 && gParProgCount[i] < (u32)4)
            {
            i64 f[7];
            f[5] = (i64)-1;                 // a record from before the remote set has five fields
            f[6] = (i64)-1;                 // one from before the one-thread run, six
            for (u32 k = (u32)0; k < (u32)7; k = k + (u32)1)
                {
                if (k >= (u32)5 && !(c[at] == (u8)'-' || (c[at] >= (u8)'0' && c[at] <= (u8)'9')))
                    break;
                bool ng = c[at] == (u8)'-';
                if (ng) at = at + (u32)1;
                i64 val = num(c, &at);      // always read: "-1" is two characters
                f[k] = ng ? (i64)-1 : val;
                if (c[at] == (u8)',') at = at + (u32)1;
                }
            if (f[0] > (i64)0)
                {
                u32 e = i * (u32)4 + gParProgCount[i];
                gParProgN[e] = f[0];
                for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                    gParProgUs[e * (u32)5 + k] = f[k + (u32)1];
                gParProgCpu1[e] = f[6];
                gParProgCount[i] = gParProgCount[i] + (u32)1;
                }
            if (c[at] == (u8)';') at = at + (u32)1;
            else break;
            }
        }

    // The saved entry for a size within a factor of two of n, if any.
    static i32 progressFor(u32 i, i64 n)
        {
        for (u32 k = (u32)0; k < gParProgCount[i]; k = k + (u32)1)
            {
            i64 pn = gParProgN[i * (u32)4 + k];
            if (n <= pn * (i64)2 && pn <= n * (i64)2)
                return (i32)k;
            }
        return (i32)-1;
        }

    static void readLearned(u32 i, ParChunk* proto)
        {
        if (gParLearned[i] || _hw == (String*)0)
            return;
        gParLearned[i] = true;
        gParRecCpuUs[i] = (i64)-1;
        gParRecGpuUs[i] = (i64)-1;
        readProgress(i, proto);
        String* v = store().get(learnedKey(i, proto));
        if (v == (String*)0)
            return;
        u8* c = v.cString();
        u32 at = (u32)0;
        bool neg = c[at] == (u8)'-';
        if (neg) at = at + (u32)1;
        i64 a = num(c, &at);
        gParCpuUpTo[i] = neg ? (i64)-1 : a;
        if (c[at] != (u8)',')
            return;
        at = at + (u32)1;
        neg = c[at] == (u8)'-';
        if (neg) at = at + (u32)1;
        i64 b = num(c, &at);
        gParGpuFrom[i] = neg ? (i64)-1 : b;
        // ,gpusFrom,allFrom (a 0.75 record has neither).
        if (c[at] == (u8)',' && (c[at + (u32)1] == (u8)'-' || (c[at + (u32)1] >= (u8)'0' && c[at + (u32)1] <= (u8)'9')))
            {
            at = at + (u32)1;
            neg = c[at] == (u8)'-';
            if (neg) at = at + (u32)1;
            i64 g = num(c, &at);
            gParGpusFrom[i] = neg ? (i64)-1 : g;
            if (c[at] == (u8)',' && (c[at + (u32)1] == (u8)'-' || (c[at + (u32)1] >= (u8)'0' && c[at + (u32)1] <= (u8)'9')))
                {
                at = at + (u32)1;
                neg = c[at] == (u8)'-';
                if (neg) at = at + (u32)1;
                i64 a2 = num(c, &at);
                gParAllFrom[i] = neg ? (i64)-1 : a2;
                // ,remoteFrom (from 2026-10-17).
                if (c[at] == (u8)',' && (c[at + (u32)1] == (u8)'-' || (c[at + (u32)1] >= (u8)'0' && c[at + (u32)1] <= (u8)'9')))
                    {
                    at = at + (u32)1;
                    neg = c[at] == (u8)'-';
                    if (neg) at = at + (u32)1;
                    i64 r2 = num(c, &at);
                    gParRemFrom[i] = neg ? (i64)-1 : r2;
                    }
                }
            }
#if PAR_CUDA
        // ,cuda or ,vulkan: the interface auto chose (none in a 0.73/0.74
        // record; ,cpu= is a time, below).
        if (c[at] == (u8)',' && gParApi[i] == (i32)0)
            gParApi[i] = c[at + (u32)1] == (u8)'v' ? (i32)2
                       : c[at + (u32)1] == (u8)'c' && c[at + (u32)2] == (u8)'u' ? (i32)1 : (i32)0;
#endif
        // ,one=<n>: the CPU runs the block on one thread at up to n items. A
        // bare ,one (0.9.3 to 1.1) said so at every size the CPU took, from
        // whichever size was measured last, and is not read. ,cpu=<us>:<n>
        // and ,gpu=<us>:<n>: each device's time at the size it was measured
        // (the GPU choice's watch, gParWatch).
        for (; c[at] != (u8)0 && c[at] != (u8)';'; at = at + (u32)1)
            {
            if (c[at] != (u8)',' || c[at + (u32)1] == (u8)0 || c[at + (u32)2] == (u8)0 || c[at + (u32)3] == (u8)0
                || c[at + (u32)4] != (u8)'=' || c[at + (u32)5] < (u8)'0' || c[at + (u32)5] > (u8)'9')
                continue;
            u32 o = at + (u32)5;
            u8 a1 = c[at + (u32)1];
            u8 a2 = c[at + (u32)2];
            u8 a3 = c[at + (u32)3];
            if (a1 == (u8)'o' && a2 == (u8)'n' && a3 == (u8)'e')
                gParOneUpTo[i] = num(c, &o);
            bool rc = a1 == (u8)'c' && a2 == (u8)'p' && a3 == (u8)'u';
            bool rg = a1 == (u8)'g' && a2 == (u8)'p' && a3 == (u8)'u';
            if (rc || rg)
                {
                i64 us = num(c, &o);
                if (c[o] != (u8)':' || c[o + (u32)1] < (u8)'0' || c[o + (u32)1] > (u8)'9')
                    continue;
                o = o + (u32)1;
                i64 atN = num(c, &o);
                if (atN <= (i64)0)
                    continue;
                if (rc) { gParRecCpuUs[i] = us; gParRecCpuN[i] = atN; }
                else { gParRecGpuUs[i] = us; gParRecGpuN[i] = atN; }
                }
            }
        }

    // A one-thread run's time an item, in picoseconds, from auto's timing of
    // the block on one thread (gParCpu1Us at gParMeasN items); 0 when it has
    // none (#962).
    static i64 oneThreadPs(ParChunk* proto)
        {
        u32 i = slotOf(proto);
        if (gParCpu1Us[i] <= (i64)0 || gParMeasN[i] <= (i64)0)
            return (i64)0;
        return gParCpu1Us[i] * (i64)1000000 / gParMeasN[i] + (i64)1;
        }

    // The CPU's time: all its threads, or one when that was faster.
    static i64 cpuBestUs(u32 i)
        {
        if (gParCpu1Us[i] >= (i64)0 && (gParCpuUs[i] < (i64)0 || gParCpu1Us[i] < gParCpuUs[i]))
            return gParCpu1Us[i];
        return gParCpuUs[i];
        }

    // Whether this CPU run of the block, over n items, takes one thread:
    // auto's one-thread trial, or a size auto learned runs faster so (not
    // while it measures the CPU's threads at a new size). Only up to the size
    // that won (gParOneUpTo): a win at a few thousand items is no evidence for
    // a million, where the threads' share of the memory's bandwidth decides.
    static bool oneThread(ParChunk* proto, i64 n)
        {
        u32 i = slotOf(proto);
        if (ownThreads(proto))
            return false;
        return gParOneNow[i] || (!gParMeasuring[i] && n <= gParOneUpTo[i]);
        }

    // A block whose CPU run chooses its own threads from the work it finds:
    // a tensor's matrix product (its ` mm=` word), which ParGemm cuts into
    // tiles by M x N x K. Its items, C's elements, say nothing of K: auto's
    // one thread, won at 512 x 512 elements of K 128 (one call of the kernel
    // either way), put 512 x 1024 products of K 1024 on one thread.
    static bool ownThreads(ParChunk* proto)
        {
        return Par.headOf(proto.recordChunk()).mm;
        }

    static u8* choiceName(i32 c)
        {
        return c == (i32)1 ? "CPU" : c == (i32)2 ? "GPU" : c == (i32)3 ? "GPUs" : c == (i32)5 ? "remote GPUs" : "all devices";
        }

    // A measured run's verdict at size n — winner 1 CPU, 2 the GPU, 3 the
    // GPUs on the tile queue, 4 every device on it: the winner's bound moves
    // to take n in, a losing bound n contradicts is dropped (the newer
    // evidence kept), and they are saved.
    static void learn(u32 i, ParChunk* proto, i64 n, i32 winner)
        {
        if (_hw == (String*)0 || n <= (i64)0)
            return;
        if (winner == (i32)1 && n > gParCpuUpTo[i])
            gParCpuUpTo[i] = n;
        if (winner == (i32)1 && gParCpuUpTo[i] >= (i64)0)
            {
            if (gParGpuFrom[i] >= (i64)0 && gParGpuFrom[i] <= gParCpuUpTo[i]) gParGpuFrom[i] = (i64)-1;
            if (gParGpusFrom[i] >= (i64)0 && gParGpusFrom[i] <= gParCpuUpTo[i]) gParGpusFrom[i] = (i64)-1;
            if (gParAllFrom[i] >= (i64)0 && gParAllFrom[i] <= gParCpuUpTo[i]) gParAllFrom[i] = (i64)-1;
            if (gParRemFrom[i] >= (i64)0 && gParRemFrom[i] <= gParCpuUpTo[i]) gParRemFrom[i] = (i64)-1;
            }
        if (winner == (i32)2 && (gParGpuFrom[i] < (i64)0 || n < gParGpuFrom[i])) gParGpuFrom[i] = n;
        if (winner == (i32)3 && (gParGpusFrom[i] < (i64)0 || n < gParGpusFrom[i])) gParGpusFrom[i] = n;
        if (winner == (i32)4 && (gParAllFrom[i] < (i64)0 || n < gParAllFrom[i])) gParAllFrom[i] = n;
        if (winner == (i32)5 && (gParRemFrom[i] < (i64)0 || n < gParRemFrom[i])) gParRemFrom[i] = n;
        // One CPU thread's bound: where this measurement timed the CPU both
        // ways, a one-thread win takes n in (as the CPU's own bound does), and
        // a win of every thread, or of another device, at a size the bound
        // took in ends it below that size.
        i64 at = gParMeasN[i] > (i64)0 && gParMeasN[i] < n ? gParMeasN[i] : n;
        if (winner == (i32)1 && gParCpu1Us[i] >= (i64)0 && gParCpuUs[i] >= (i64)0 && gParCpu1Us[i] < gParCpuUs[i])
            {
            if (n > gParOneUpTo[i])
                gParOneUpTo[i] = n;
            }
        else if ((winner != (i32)1 || (gParCpu1Us[i] >= (i64)0 && gParCpuUs[i] >= (i64)0)) && gParOneUpTo[i] >= at)
            gParOneUpTo[i] = at - (i64)1;
        if (winner != (i32)1)
            {
            if (gParCpuUpTo[i] >= n) gParCpuUpTo[i] = (i64)-1;
            if (winner != (i32)2 && gParGpuFrom[i] >= (i64)0 && gParGpuFrom[i] <= n) gParGpuFrom[i] = (i64)-1;
            if (winner != (i32)3 && gParGpusFrom[i] >= (i64)0 && gParGpusFrom[i] <= n) gParGpusFrom[i] = (i64)-1;
            if (winner != (i32)4 && gParAllFrom[i] >= (i64)0 && gParAllFrom[i] <= n) gParAllFrom[i] = (i64)-1;
            if (winner != (i32)5 && gParRemFrom[i] >= (i64)0 && gParRemFrom[i] <= n) gParRemFrom[i] = (i64)-1;
            }
        // The times this verdict rests on, where it was measured: the
        // record carries them for the watch of a GPU choice (gParWatch).
        if (gParMeasuring[i] && gParMeasN[i] > (i64)0)
            {
            i64 cb = cpuBestUs(i);
            if (cb >= (i64)0 && cb < (i64)1 << (i64)50)
                {
                gParRecCpuUs[i] = cb;
                gParRecCpuN[i] = gParMeasN[i];
                }
            if (gParGpuUs[i] >= (i64)0 && gParGpuUs[i] < (i64)1 << (i64)50)
                {
                gParRecGpuUs[i] = gParGpuUs[i];
                gParRecGpuN[i] = gParMeasN[i];
                }
            }
        saveLearned(i, proto);
        if (reporting())
            Log.info("par: %s: learned the %s wins at %ld items (CPU up to %ld, GPU from %ld, GPUs from %ld, all from %ld, remote from %ld)",
                     ParDevice.shown(gParBlock[i]), choiceName(winner), n, gParCpuUpTo[i], gParGpuFrom[i], gParGpusFrom[i], gParAllFrom[i],
                     gParRemFrom[i]);
        }

    // The block's learned record, written to the store.
    static void saveLearned(u32 i, ParChunk* proto)
        {
        Settings* st = store();
        String* v = String.withFormat("%ld,%ld,%ld,%ld,%ld", gParCpuUpTo[i], gParGpuFrom[i], gParGpusFrom[i], gParAllFrom[i],
                                      gParRemFrom[i]);
#if PAR_CUDA
        if (gParApi[i] != (i32)0)
            v.appendCString(gParApi[i] == (i32)2 ? ",vulkan" : ",cuda");
#endif
        if (gParOneUpTo[i] >= (i64)0)
            v.appendFormat(",one=%ld", gParOneUpTo[i]);
        if (gParRecCpuUs[i] >= (i64)0)
            v.appendFormat(",cpu=%ld:%ld", gParRecCpuUs[i], gParRecCpuN[i]);
        if (gParRecGpuUs[i] >= (i64)0)
            v.appendFormat(",gpu=%ld:%ld", gParRecGpuUs[i], gParRecGpuN[i]);
#if !ARCH_wasm32
        // When it was learned, in epoch seconds, in its own `;` segment so the
        // field parser (which stops at the fields it knows) never sees it.
        v.appendFormat(";%ld", time((pointer)0));
#endif
        st.set(learnedKey(i, proto), v);
        st.save();
        }

    // What is measured so far at this size, saved for the next process of
    // this program: the entry for this size band is replaced, else one is
    // added (the oldest going when four are kept).
    static void saveProgress(u32 i, ParChunk* proto)
        {
        if (_hw == (String*)0 || gParMeasN[i] <= (i64)0)
            return;
        i32 k = progressFor(i, gParMeasN[i]);
        if (k < (i32)0)
            {
            if (gParProgCount[i] < (u32)4)
                {
                k = (i32)gParProgCount[i];
                gParProgCount[i] = gParProgCount[i] + (u32)1;
                }
            else
                {
                for (u32 j = (u32)1; j < (u32)4; j = j + (u32)1)
                    {
                    gParProgN[i * (u32)4 + j - (u32)1] = gParProgN[i * (u32)4 + j];
                    gParProgCpu1[i * (u32)4 + j - (u32)1] = gParProgCpu1[i * (u32)4 + j];
                    for (u32 q = (u32)0; q < (u32)5; q = q + (u32)1)
                        gParProgUs[(i * (u32)4 + j - (u32)1) * (u32)5 + q] = gParProgUs[(i * (u32)4 + j) * (u32)5 + q];
                    }
                k = (i32)3;
                }
            }
        u32 e = i * (u32)4 + (u32)k;
        gParProgN[e] = gParMeasN[i];
        gParProgUs[e * (u32)5 + (u32)0] = gParCpuUs[i];
        gParProgUs[e * (u32)5 + (u32)1] = gParGpuUs[i];
        gParProgUs[e * (u32)5 + (u32)2] = gParGpusUs[i];
        gParProgUs[e * (u32)5 + (u32)3] = gParAllUs[i];
        gParProgUs[e * (u32)5 + (u32)4] = gParRemUs[i];
        gParProgCpu1[e] = gParCpu1Us[i];
        String* v = new String();
        for (u32 j = (u32)0; j < gParProgCount[i]; j = j + (u32)1)
            {
            u32 f = i * (u32)4 + j;
            if (j > (u32)0) v.appendCString(";");
            v.appendFormat("%ld,%ld,%ld,%ld,%ld,%ld,%ld", gParProgN[f], gParProgUs[f * (u32)5], gParProgUs[f * (u32)5 + (u32)1],
                           gParProgUs[f * (u32)5 + (u32)2], gParProgUs[f * (u32)5 + (u32)3], gParProgUs[f * (u32)5 + (u32)4],
                           gParProgCpu1[f]);
            }
        Settings* st = store();
        st.set(progressKey(i, proto), v);
        st.save();
        }

    static String* onceKey(u32 i, ParChunk* proto)
        {
        String* key = keyHead("runs");
        key.append(_hw);
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        return key;
        }

    // Whether the last process ran the block once while auto measured it.
    static void readOnce(u32 i, ParChunk* proto)
        {
        if (gParOnceRead[i] || _hw == (String*)0)
            return;
        gParOnceRead[i] = true;
        String* v = store().get(onceKey(i, proto));
        gParOnce[i] = v != (String*)0 && v.equals(String.withCString("1"));
        }

    // A measured run of the block: the first and the second of a process
    // are written down (once, then more than once), so the next process
    // knows which kind of program this is. A block a program runs once per
    // process used to be measured never: each candidate's only run was its
    // warm-up, and auto kept its first guess for good (the Raspberry Pi 5's
    // V3D, 222 ms, where the four cores take 88; 2026-11-07).
    static void noteRun(u32 i, ParChunk* proto)
        {
        if (!gParMeasuring[i] || _hw == (String*)0 || gParProcRuns[i] >= (u32)2)
            return;
        gParProcRuns[i] = gParProcRuns[i] + (u32)1;
        Settings* st = store();
        st.set(onceKey(i, proto), String.withCString(gParProcRuns[i] == (u32)1 ? "1" : "2"));
        st.save();
        }

    // Measuring (re)starts at size n: what an earlier process measured at a
    // size within a factor of two is taken as done.
    static void loadProgress(u32 i, i64 n)
        {
        i32 k = progressFor(i, n);
        if (k < (i32)0)
            return;
        u32 e = i * (u32)4 + (u32)k;
        gParCpuUs[i] = gParProgUs[e * (u32)5 + (u32)0];
        gParGpuUs[i] = gParProgUs[e * (u32)5 + (u32)1];
        gParGpusUs[i] = gParProgUs[e * (u32)5 + (u32)2];
        gParAllUs[i] = gParProgUs[e * (u32)5 + (u32)3];
        gParRemUs[i] = gParProgUs[e * (u32)5 + (u32)4];
        gParCpu1Us[i] = gParProgCpu1[e];
        if (gParCpu1Us[i] >= (i64)0 && gParCpuUs[i] >= (i64)0)
            gParCpuOne[i] = gParCpu1Us[i] < gParCpuUs[i];
        }

    // A set the learned bounds chose splits the block between its workers by
    // their rates, which the tile queue seeds from auto's times at this size
    // (ParTiles). A process that measured nothing had none, so its split
    // was a guess: on a Raspberry Pi 5 a Mandelbrot auto learned at 68 ms on
    // the four cores and the V3D together took 116 ms on every later run,
    // where the cores alone take 90 (2026-11-07). The times the measuring
    // left are loaded instead, once a process.
    static void seedRates(u32 i, i64 n)
        {
        if (gParMeasN[i] > (i64)0)
            return;
        i32 k = progressFor(i, n);
        if (k < (i32)0)
            return;
        u32 e = i * (u32)4 + (u32)k;
        gParMeasN[i] = gParProgN[e];
        gParCpuUs[i] = gParProgUs[e * (u32)5 + (u32)0];
        gParGpuUs[i] = gParProgUs[e * (u32)5 + (u32)1];
        gParRemUs[i] = gParProgUs[e * (u32)5 + (u32)4];
        }

    // The best single device's time: the CPU (its better of all threads and
    // one) or the GPU, whichever wins (gpuBeats); -1 while neither is known.
    static i64 singleUs(u32 i)
        {
        i64 cpu = cpuBestUs(i);
        i64 gpu = gParGpuUs[i];
        if (gpu >= (i64)0 && (cpu < (i64)0 || gpuBeats(gpu, cpu)))
            return gpu;
        return cpu;
        }

    // Which single device that is: 2 the GPU, 1 the CPU.
    static i32 singleWinner(u32 i)
        {
        i64 cpu = cpuBestUs(i);
        i64 gpu = gParGpuUs[i];
        return gpu >= (i64)0 && (cpu < (i64)0 || gpuBeats(gpu, cpu)) ? (i32)2 : (i32)1;
        }

    // The best single device's second timed run (decide): the better of its
    // two times is kept, and the comparison made again.
    static void rechecked(u32 i, ParChunk* proto, i32 dev, i64 us)
        {
        gParRecheck[i] = (u32)2;
        if (dev == (i32)2 && us < gParGpuUs[i])
            gParGpuUs[i] = us;
        if (dev == (i32)1 && gParCpuOne[i] && us < gParCpu1Us[i])
            gParCpu1Us[i] = us;
        if (dev == (i32)1 && !gParCpuOne[i] && us < gParCpuUs[i])
            gParCpuUs[i] = us;
        decide(i, proto);
        }

    // The fastest candidate from the times measured: 1 the CPU, 2 the GPU,
    // 3 the GPUs, 4 all devices, 5 the remote GPUs. A set that splits the
    // block between this machine's devices (3 and 4) must take under nine
    // tenths of the best single device's time. Each candidate is timed once,
    // and a split's gain within that is noise its later runs do not keep: on
    // an Apple M3 Max, nbody's CPU and GPU together measured 3 to 9% under
    // the GPU alone and then ran every later run at 1.4 ms, where the GPU
    // alone takes 0.6 to 1.2 (its unified-memory GPU raises its clocks only
    // under sustained work, and its share of the split is too small for that).
    //
    // The GPU alone, too, must take under nine tenths of the CPU's time
    // (gpuBeats): its one timed run sees none of the costs that come back
    // only now and then (a buffer made again, other work on the GPU), and a
    // near tie gains nothing on it. A skinny product (Inference.linear, one
    // row) measured 410 us on the CPU and 407 on the GPU, and was learned
    // as the GPU's.
    static bool gpuBeats(i64 gpu, i64 cpu)
        {
        return gpu >= (i64)0 && cpu >= (i64)0 && gpu * (i64)10 < cpu * (i64)9;
        }

    static i32 fastest(u32 i)
        {
        i64 cpu = cpuBestUs(i);
        i32 winner = gpuBeats(gParGpuUs[i], cpu) ? (i32)2 : (i32)1;
        i64 single = winner == (i32)2 ? gParGpuUs[i] : cpu;
        i64 best = single;
        if (gParGpusUs[i] >= (i64)0 && gParGpusUs[i] < best && gParGpusUs[i] * (i64)10 < single * (i64)9)
            {
            winner = (i32)3;
            best = gParGpusUs[i];
            }
        if (gParAllUs[i] >= (i64)0 && gParAllUs[i] < best && gParAllUs[i] * (i64)10 < single * (i64)9)
            {
            winner = (i32)4;
            best = gParAllUs[i];
            }
        if (gParRemUs[i] >= (i64)0 && gParRemUs[i] < best)
            winner = (i32)5;
        return winner;
        }

    // The watch's entry for block i at n items: sizes within a factor of
    // four share a band.
    static u32 watchBand(u32 i, i64 n)
        {
        u32 bits = (u32)0;
        for (i64 v = n; v > (i64)0; v = v >> (i64)1)
            bits = bits + (u32)1;
        u32 b = bits / (u32)2;
        if (b >= (u32)PAR_WATCH_BANDS)
            b = (u32)PAR_WATCH_BANDS - (u32)1;
        return i * (u32)PAR_WATCH_BANDS + b;
        }

    // A GPU run the learned bounds chose (gParWatch): its whole time, toward
    // the watch's mean. The first of a process makes the block's buffers
    // (a mapped file's wrap, say) and is left out.
    static void watchGpuRan(u32 i, i64 n, i64 took)
        {
        gParWatch[i] = false;
        if (!gParWatchSeen[i])
            {
            gParWatchSeen[i] = true;
            return;
            }
        u32 e = watchBand(i, n);
        gParWatchUs[e] = gParWatchUs[e] + took;
        gParWatchN[e] = gParWatchN[e] + n;
        if (n > gParWatchMaxN[e])
            gParWatchMaxN[e] = n;
        gParWatchRuns[e] = gParWatchRuns[e] + (u32)1;
        }

    // Whether this run of a GPU choice, of n items, is the CPU's check
    // (gParWatch's note).
    static bool watchWantsCpu(u32 i, i64 n)
        {
        u32 e = watchBand(i, n);
        if (gParWatchRuns[e] < (u32)PAR_WATCH_MIN || _hw == (String*)0)
            return false;
        if (gParRecCpuUs[i] < (i64)0 || gParRecCpuN[i] <= (i64)0)
            return true;
        i64 runs = (i64)gParWatchRuns[e];
        i64 gpu = gParWatchUs[e] / runs;
        i64 mean = gParWatchN[e] / runs;
        i64 cpu = gParRecCpuUs[i] * mean / gParRecCpuN[i];
        if (gpu * (i64)10 >= cpu * (i64)9)
            return true;
        // The GPU twice as slow as the record says (its time scaled up to a
        // larger size, never down: a short run's time is mostly fixed), once
        // the GPU time spent is four CPU runs: a CPU a hundred times slower
        // is not run for a check on every few GPU runs.
        if (gParRecGpuUs[i] >= (i64)0 && gParRecGpuN[i] > (i64)0 && gParWatchUs[e] >= cpu * (i64)4)
            {
            i64 was = mean > gParRecGpuN[i] ? gParRecGpuUs[i] * mean / gParRecGpuN[i] : gParRecGpuUs[i];
            if (gpu > was * (i64)2)
                return true;
            }
        return gParWatchUs[e] >= cpu * gParWatchGap[i];
        }

    // Whether us at n items is under nine tenths of the GPU's time a run in
    // n's band, scaled to n.
    static bool watchCpuWins(u32 i, i64 n, i64 us)
        {
        u32 e = watchBand(i, n);
        if (gParWatchRuns[e] == (u32)0)
            return false;
        i64 runs = (i64)gParWatchRuns[e];
        i64 mean = gParWatchN[e] / runs;
        if (mean <= (i64)0)
            mean = n;
        return us * (i64)10 < gParWatchUs[e] / runs * n / mean * (i64)9;
        }

    // The CPU's check ran n items in us. It is set against the GPU's time a
    // run in n's band, scaled to n items: the CPU wins if it takes under
    // nine tenths of that, and is learned up to the band's largest run (or
    // n); else the GPU stays, and the next check waits twice as long. Either
    // way the two times are the record's from now on.
    static void watchCpuRan(u32 i, ParChunk* proto, i64 n, i64 us)
        {
        gParWatchCpu[i] = false;
        if (n <= (i64)0)
            return;
        bool one = oneThread(proto, n);
        bool oneWon = false;
        if (gParWatchStage[i] == (u32)1)
            {
            // The one-thread run, its time scaled to the threads' run's size.
            gParWatchStage[i] = (u32)0;
            i64 at = gParWatchCpuN[i];
            i64 us1 = us * at / n;
            n = at;
            oneWon = us1 < gParWatchCpuUs[i];
            us = oneWon ? us1 : gParWatchCpuUs[i];
            if (reporting())
                Log.info("par: %s: auto checks its GPU choice on one CPU thread: %ld us at %ld items, %ld us on all threads",
                         gParBlock[i], us1, n, gParWatchCpuUs[i]);
            }
        else if (!one && !ownThreads(proto) && (us < (i64)1000 || watchCpuWins(i, n, us)
                 || us * (i64)Par.threads() <= gParWatchUs[watchBand(i, n)] * (i64)2))
            {
            gParWatchStage[i] = (u32)1;
            gParWatchCpuUs[i] = us;
            gParWatchCpuN[i] = n;
            return;
            }
        else
            oneWon = one;
        u32 e = watchBand(i, n);
        if (gParWatchRuns[e] == (u32)0)
            return;
        i64 runs = (i64)gParWatchRuns[e];
        i64 mean = gParWatchN[e] / runs;
        if (mean <= (i64)0)
            mean = n;
        i64 gpu = gParWatchUs[e] / runs * n / mean;
        bool cpuWins = us * (i64)10 < gpu * (i64)9;
        gParRecCpuUs[i] = us;
        gParRecCpuN[i] = n;
        gParRecGpuUs[i] = gParWatchUs[e] / runs;
        gParRecGpuN[i] = mean;
        i64 upTo = gParWatchMaxN[e] > n ? gParWatchMaxN[e] : n;
        gParWatchUs[e] = (i64)0;
        gParWatchN[e] = (i64)0;
        gParWatchRuns[e] = (u32)0;
        gParWatchMaxN[e] = (i64)0;
        if (reporting())
            Log.info("par: %s: auto checks its GPU choice at %ld items: the CPU %ld us, the GPU %ld us a run (over %ld runs)",
                     gParBlock[i], n, us, gpu, runs);
        if (cpuWins)
            {
            gParWatchGap[i] = (i64)32;
            // learn() keeps the times of a measuring run only.
            learn(i, proto, upTo, (i32)1);
            if (oneWon && gParOneUpTo[i] < upTo)
                {
                gParOneUpTo[i] = upTo;
                saveLearned(i, proto);
                }
            return;
            }
        if (gParWatchGap[i] < (i64)PAR_WATCH_GAP_MAX)
            gParWatchGap[i] = gParWatchGap[i] * (i64)2;
        saveLearned(i, proto);
        }

    // Once every candidate is timed at the size being measured, the fastest
    // is learned. The queue's sets are candidates only where there are GPU
    // workers (two for "GPUs": one is the GPU again, tiled).
    static void decide(u32 i, ParChunk* proto)
        {
        bool pending = gParCpuUs[i] < (i64)0 || gParCpu1Us[i] < (i64)0 || gParGpuUs[i] < (i64)0 ||
                       (gParGpuWorkers >= (u32)2 && gParGpusUs[i] < (i64)0) ||
                       (gParGpuWorkers >= (u32)1 && gParAllUs[i] < (i64)0) ||
                       (gParRemoteWorkers >= (u32)1 && gParRemUs[i] < (i64)0);
        if (pending)
            {
            saveProgress(i, proto);
            return;
            }
        i32 winner = fastest(i);
        // A split set that wins is weighed against the best single device's
        // second timed run as well: that device's one timed run came on its
        // first warm run, which a unified-memory GPU makes at its idle
        // clocks, while the split's never gets faster (keepSet's note).
        if ((winner == (i32)3 || winner == (i32)4) && gParRecheck[i] == (u32)0)
            {
            gParRecheck[i] = (u32)1;
            if (reporting())
                Log.info("par: %s: auto times the %s again before it picks %s (%s %ld us, %s %ld us)", ParDevice.shown(gParBlock[i]),
                         choiceName(singleWinner(i)), choiceName(winner), choiceName(singleWinner(i)), singleUs(i),
                         choiceName(winner), winner == (i32)3 ? gParGpusUs[i] : gParAllUs[i]);
            saveProgress(i, proto);
            return;
            }
        if (reporting())
            Log.info("par: %s: auto picks the %s%s (CPU %ld us, one thread %ld us, GPU %ld us, GPUs %ld us, all %ld us, remote %ld us)",
                     ParDevice.shown(gParBlock[i]), choiceName(winner), winner == (i32)1 && gParCpuOne[i] ? " on one thread" : "",
                     gParCpuUs[i], gParCpu1Us[i], gParGpuUs[i], gParGpusUs[i], gParAllUs[i], gParRemUs[i]);
        learn(i, proto, gParMeasN[i], winner);
        }

    // No GPU would run the block (the Pi's V3D and a GPU version that needs
    // 64-bit integers, say): while auto measures, the GPU is out of the
    // comparison, as a declined set is. Its time used to stay unknown, so
    // every run went back to the GPU, fell to the CPU on every thread, and
    // the one-thread trial never came (the Pi's C saxpy: 34.5 ms where one
    // thread takes 26).
    static void gpuDeclined(ParChunk* proto)
        {
        u32 i = slotOf(proto);
        if (!gParMeasuring[i] || gParGpuUs[i] >= (i64)0)
            return;
        gParGpuUs[i] = (i64)1 << (i64)50;
        gParGpuRuns[i] = (u32)2;
        if (reporting())
            Log.info("par: %s: auto leaves the GPU out (it cannot run this block)", ParDevice.shown(gParBlock[i]));
        }

    // The queue would not run a set for the block (one tile, or no worker
    // holds it): the set is out of the comparison, as if it never ended.
    static void setDeclined(ParChunk* proto, i32 set)
        {
        u32 i = slotOf(proto);
        if (!gParMeasuring[i])
            return;
        if (set == (i32)3) { gParGpusUs[i] = (i64)1 << (i64)50; gParGpusRuns[i] = (u32)2; }
        else if (set == (i32)5) { gParRemUs[i] = (i64)1 << (i64)50; gParRemRuns[i] = (u32)2; }
        else { gParAllUs[i] = (i64)1 << (i64)50; gParAllRuns[i] = (u32)2; }
        if (reporting())
            Log.info("par: %s: the tile queue declines %s for this block", ParDevice.shown(gParBlock[i]), choiceName(set));
        decide(i, proto);
        }

    // A split set the learned bounds chose must stay faster than the best
    // single device's measured time: its first run in a process is a warm-up,
    // and if the best of the next three is no faster, the single device is
    // learned in its place. The choice rests on one timed run of each
    // candidate, and this catches a split whose measured gain was noise. A
    // set a setting or XC_PAR chose is never checked.
    static void keepSet(u32 i, ParChunk* proto, i32 set, i64 us)
        {
        if (!gParBounded[i] || (set != (i32)3 && set != (i32)4) || gParSetRuns[i] >= (u32)4)
            return;
        gParSetRuns[i] = gParSetRuns[i] + (u32)1;
        if (gParSetRuns[i] == (u32)1)
            return;
        if (gParSetBest[i] < (i64)0 || us < gParSetBest[i])
            gParSetBest[i] = us;
        if (gParSetRuns[i] < (u32)4)
            return;
        i64 single = singleUs(i);
        if (single <= (i64)0 || gParSetBest[i] < single)
            return;
        i32 winner = singleWinner(i);
        if (reporting())
            Log.info("par: %s: %s took %ld us at best, no faster than the %s alone (%ld us)", ParDevice.shown(gParBlock[i]), choiceName(set),
                     gParSetBest[i], choiceName(winner), single);
        learn(i, proto, gParLastN[i], winner);
        }

    // A run on the tile queue's set (3 the GPUs, 4 every device), for auto's
    // comparison; the second run of each is the one timed, as below.
    static void ranOnSet(ParChunk* proto, i32 set, i64 us)
        {
        u32 i = slotOf(proto);
        if (reporting())
            Log.info("par: %s: %ld us on %s", ParDevice.shown(gParBlock[i]), us, choiceName(set));
        if (!gParMeasuring[i])
            {
            keepSet(i, proto, set, us);
            return;
            }
        noteRun(i, proto);
        i64 warm = (i64)0;
        if (set == (i32)3)
            {
            gParGpusRuns[i] = gParGpusRuns[i] + (u32)1;
            if (gParGpusUs[i] < (i64)0 && warmTime(i, (u32)2, us, &warm))
                gParGpusUs[i] = warm;
            }
        else if (set == (i32)5)
            {
            gParRemRuns[i] = gParRemRuns[i] + (u32)1;
            if (gParRemUs[i] < (i64)0 && warmTime(i, (u32)4, us, &warm))
                gParRemUs[i] = warm;
            }
        else
            {
            gParAllRuns[i] = gParAllRuns[i] + (u32)1;
            if (gParAllUs[i] < (i64)0 && warmTime(i, (u32)3, us, &warm))
                gParAllUs[i] = warm;
            }
        decide(i, proto);
        }

    // Whether auto is still measuring the block at this size: it chooses for
    // it (no forced device, user setting or program default decides) and
    // its learned bounds do not yet cover n. The probe's measurement to the
    // end runs the block until this is false (#148).
    static bool wouldMeasure(ParChunk* proto, i64 n)
        {
        u32 i = slotOf(proto);
        gParMeasuring[i] = false;
        choose(proto, n);
        gParWatch[i] = false;
        gParWatchCpu[i] = false;
        return gParMeasuring[i];
        }

    // XC_PAR, read once: 1 cpu, 2 gpu, 3 auto, 4 unset, 5 gpus, 6 all.
    static i32 mode(void)
        {
        if (_mode == (i32)0)
            {
            String* v = ParDevice.parEnv();
            _mode = v.equals(String.withCString("cpu")) ? (i32)1
                  : v.equals(String.withCString("gpu")) ? (i32)2
                  : v.equals(String.withCString("auto")) ? (i32)3
                  : v.equals(String.withCString("gpus")) ? (i32)5
                  : v.equals(String.withCString("all")) ? (i32)6 : (i32)4;
            }
        return _mode;
        }

    // Whether a small run of n items (Par.runSmall, #957) may stay on the
    // calling thread: nothing asks for another device. XC_PAR=gpu, gpus or
    // all, a user's setting of the block (or of every block) to a GPU, to
    // a set or to a size, the program's Par.device or the block's :device
    // naming anything but the CPU, and XC_PAR_PROBE all send the run the
    // full way, as does a size auto's learned bounds give another device
    // (Par.runSmall checks XC_PAR_WORKERS).
    static bool smallOk(ParChunk* proto, ParHead* h, i64 n)
        {
        i32 m = mode();
        if (m == (i32)2 || m >= (i32)5)
            return false;
        if (probing())
            return false;
        u32 i = slotOf(proto);
        if (m == (i32)4)
            {
            if (h.user == (i32)0)
                h.user = userSetting(i);
            i32 u = h.user;
            if (u == (i32)2 || u == (i32)4 || u == (i32)6 || u == (i32)7)
                return false;
            if (u != (i32)3)
                {
                i32 dev = gParSet[i];
                if (dev < (i32)0 && gParAll > (i32)0)
                    dev = gParAll - (i32)1;
                if (dev > (i32)1)
                    return false;
                if (dev < (i32)0 && h.defDev > (i32)1)
                    return false;
                }
            }
        if (m == (i32)1)
            return true;
        if (gParGpuFrom[i] >= (i64)0 && n >= gParGpuFrom[i])
            return false;
        if (gParGpusFrom[i] >= (i64)0 && n >= gParGpusFrom[i])
            return false;
        if (gParAllFrom[i] >= (i64)0 && n >= gParAllFrom[i])
            return false;
        if (gParRemFrom[i] >= (i64)0 && n >= gParRemFrom[i])
            return false;
        return true;
        }

    static i32 choose(ParChunk* proto, i64 n)
        {
        gParRunSlot = (i32)slotOf(proto);
        readVariant((u32)gParRunSlot, proto);
        mode();
        // The item count is kept for the report whatever decides the device:
        // a forced XC_PAR=cpu run said "0 items" before.
        if (n >= (i64)0)
            gParLastN[slotOf(proto)] = n;
        if (_mode == (i32)1 || _mode == (i32)2 || n < (i64)0)
            return _mode;
        if (_mode == (i32)5 || _mode == (i32)6)
            return _mode - (i32)2;
        u32 i = slotOf(proto);
        // A block past the records (overflowSlot): the CPU, unmeasured.
        if (i == (u32)(PAR_SLOTS - 1))
            return (i32)1;
        gParMeasuring[i] = false;
        gParBounded[i] = false;
        gParOneNow[i] = false;
        gParWatch[i] = false;
        gParWatchCpu[i] = false;
        // With no XC_PAR, in order (owner 2026-10-31): the user's setting
        // (par.<name>, par), then the program's Par.device, then the block's
        // own :device default, then auto. A user's explicit `auto` outranks
        // both of the program's choices; a program's Par.device(…, "auto")
        // outranks the block's default.
        if (_mode == (i32)4)
            {
            i32 u = userSetting(i);
            if (u == (i32)1 || u == (i32)2)
                return u;
            if (u == (i32)6 || u == (i32)7)
                return u - (i32)3;
            if (u == (i32)4)
                return n >= gParUserN[i] ? (i32)2 : (i32)1;
            if (u != (i32)3)
                {
                i32 dev = gParSet[i];
                if (dev < (i32)0 && gParAll > (i32)0)
                    dev = gParAll - (i32)1;
                if (dev > (i32)0)
                    return dev;
                if (dev < (i32)0)
                    {
                    i32 d = proto.defaultDevice();
                    if (d > (i32)0)
                        return d;
                    }
                }
            }
        u8* src = proto.gpuSource();
        if (!hasKernel(src))
            return (i32)1;
        // The learned bounds decide a size outside them, with no measuring.
        readLearned(i, proto);
        if (gParRemoteWorkers >= (u32)1 && gParRemFrom[i] >= (i64)0 && n >= gParRemFrom[i])
            {
            seedRates(i, n);
            return (i32)5;
            }
        if (gParAllFrom[i] >= (i64)0 && n >= gParAllFrom[i])
            {
            seedRates(i, n);
            gParBounded[i] = true;
            return (i32)4;
            }
        if (gParGpusFrom[i] >= (i64)0 && n >= gParGpusFrom[i])
            {
            seedRates(i, n);
            gParBounded[i] = true;
            return (i32)3;
            }
        if (gParGpuFrom[i] >= (i64)0 && n >= gParGpuFrom[i])
            {
            if (gParWatchStage[i] == (u32)1)
                {
                gParWatchCpu[i] = true;
                gParOneNow[i] = true;
                return (i32)1;
                }
            if (watchWantsCpu(i, n))
                {
                gParWatchCpu[i] = true;
                return (i32)1;
                }
            gParWatch[i] = true;
            return (i32)2;
            }
        if (gParCpuUpTo[i] >= (i64)0 && n <= gParCpuUpTo[i])
            return (i32)1;
        // Measuring: a size more than twice or less than half the one being
        // measured starts again (a block whose size never repeats would
        // otherwise never finish), the devices already warm.
        if (gParMeasN[i] > (i64)0 && (n > gParMeasN[i] * (i64)2 || n * (i64)2 < gParMeasN[i]))
            {
            gParCpuUs[i] = (i64)-1;
            gParCpu1Us[i] = (i64)-1;
            gParGpuUs[i] = (i64)-1;
            gParGpusUs[i] = (i64)-1;
            gParAllUs[i] = (i64)-1;
            gParRemUs[i] = (i64)-1;
            gParRemRuns[i] = gParRemRuns[i] > (u32)0 ? (u32)1 : (u32)0;
            gParCpuRuns[i] = (u32)1;
            gParGpuRuns[i] = gParGpuRuns[i] > (u32)0 ? (u32)1 : (u32)0;
            gParGpusRuns[i] = gParGpusRuns[i] > (u32)0 ? (u32)1 : (u32)0;
            gParAllRuns[i] = gParAllRuns[i] > (u32)0 ? (u32)1 : (u32)0;
            warmReset(i);
            gParRecheck[i] = (u32)0;
            gParMeasN[i] = n;
            loadProgress(i, n);
            }
        if (gParMeasN[i] == (i64)0)
            {
            gParMeasN[i] = n;
            loadProgress(i, n);
            }
        gParMeasuring[i] = true;
        readOnce(i, proto);
        // A bandwidth-bound block (computeBound: few operations per byte it
        // moves, and no loop per item) cannot win on a GPU across a bus,
        // where every byte goes there and back around the run; auto does not
        // measure it there (par-auto-parallelisation.md, step B.2). A
        // unified-memory GPU is still measured: a `simd:` array costs it no
        // copy at all. The GPU and every set that holds a GPU are out of the
        // comparison, as a declined set is, and the CPU is measured on all
        // its threads and on one. Learned as "the CPU" straight away, such a
        // block ran on every thread for good, a short one too, where one
        // thread is many times faster (20000 adds: one thread 6 us, the
        // lanes 100; #527). Not the first block of a chain (#862): its
        // arrays stay on the card between the chain's runs, so it is timed
        // with the rest of the chain there.
        if (gParGpuUs[i] < (i64)0 && gParGpuDiscrete && !gParRunInChain)
            {
            ParLayout* l = layout(proto, src, (i64)0, n);
            if (l != (ParLayout*)0 && !computeBound(l))
                {
                if (reporting())
                    Log.info("par: %s: auto keeps it on the CPU (bandwidth-bound, and the GPU is across a bus)", ParDevice.shown(gParBlock[i]));
                gParGpuUs[i] = (i64)1 << (i64)50;
                gParGpuRuns[i] = (u32)2;
                gParGpusUs[i] = (i64)1 << (i64)50;
                gParGpusRuns[i] = (u32)2;
                gParAllUs[i] = (i64)1 << (i64)50;
                gParAllRuns[i] = (u32)2;
                gParRemUs[i] = (i64)1 << (i64)50;
                gParRemRuns[i] = (u32)2;
                }
            }
        // The GPU candidates first: a card measured after the CPU's runs has
        // cooled to its idle clocks, which the driver raises only after
        // sustained work (warmTime); measured straight after the hardware
        // probe made its context, it runs at speed. The single GPU, the
        // GPU-only sets, then the CPU, then all devices (which needs the
        // CPU's rate, below).
        if (gParGpuUs[i] < (i64)0)
            return (i32)2;
        // The remote GPUs alone, where there are any: one across the network
        // may beat this machine's own by far, and with it "GPUs" lets the
        // slower card hold the faster back.
        if (gParRemoteWorkers >= (u32)1 && gParRemUs[i] < (i64)0)
            return (i32)5;
        if (gParGpuWorkers >= (u32)2 && gParGpusUs[i] < (i64)0)
            return (i32)3;
        // The CPU before "all devices": the tile queue seeds each worker's
        // rate from these measurements, and an unmeasured CPU pool beside a
        // GPU is taken as a hundred times slower and given no tile. Measured
        // after the set, the CPU never had a rate there: on a Raspberry Pi 5
        // the four cores (14.0 s for mandel_deep) took none of the V3D's
        // (22.9 s) tiles, and "all" came out as the GPU alone (19.2 s).
        if (gParCpuUs[i] < (i64)0)
            return (i32)1;
        // A matrix product's CPU run picks its own threads from its work
        // (ParGemm), which its items (C's elements) do not measure: no
        // one-thread trial, taken as lost.
        if (gParCpu1Us[i] < (i64)0 && ParDevice.ownThreads(proto))
            gParCpu1Us[i] = (i64)1 << (i64)50;
        if (gParCpu1Us[i] < (i64)0)
            {
            gParOneNow[i] = true;
            return (i32)1;
            }
        if (gParGpuWorkers >= (u32)1 && gParAllUs[i] < (i64)0)
            {
            // The CPU and a GPU that is not across a bus draw on ONE memory
            // bus (the shares-bandwidth-with-CPU device bit of the design
            // note): on a bandwidth-bound block the two together move no
            // more bytes a second than the faster of them alone, so "all
            // devices" cannot win there and is not measured. The set is out
            // of the comparison as the queue's own decline leaves it.
            ParLayout* l = gParGpuDiscrete ? (ParLayout*)0 : layout(proto, src, (i64)0, n);
            if (l == (ParLayout*)0 || computeBound(l))
                return (i32)4;
            gParAllUs[i] = (i64)1 << (i64)50;
            gParAllRuns[i] = (u32)2;
            if (reporting())
                Log.info("par: %s: auto does not try all devices (bandwidth-bound, and the CPU and GPU share one memory bus)", ParDevice.shown(gParBlock[i]));
            // The last candidate is settled here, with no run to settle it
            // (the CPU is measured before this set): decide now, as the
            // queue's own decline does (setDeclined).
            decide(i, proto);
            }
        if (gParCpuUs[i] < (i64)0)
            return (i32)1;
        // A matrix product's CPU run picks its own threads from its work
        // (ParGemm), which its items (C's elements) do not measure: no
        // one-thread trial, taken as lost.
        if (gParCpu1Us[i] < (i64)0 && ParDevice.ownThreads(proto))
            gParCpu1Us[i] = (i64)1 << (i64)50;
        if (gParCpu1Us[i] < (i64)0)
            {
            gParOneNow[i] = true;
            return (i32)1;
            }
        if (gParRecheck[i] == (u32)1)
            {
            i32 dev = singleWinner(i);
            if (dev == (i32)1 && gParCpuOne[i])
                gParOneNow[i] = true;
            return dev;
            }
        // Every candidate is timed at a size within a factor of two of n, and
        // the learned bounds do not cover n: a block whose size grows a little
        // after auto learned it. The winner's bound now takes in the whole
        // band the times stand for (the CPU up to twice the size measured,
        // another winner from half of it), so one record covers every size
        // in it, and the run is not a measuring one, so a CPU win on one
        // thread runs on one. Kept measuring, such a block ran on every CPU
        // thread from then on: 300 to 500 items, one thread 1 us, the lanes
        // 43 (#461). A split set not yet timed against the best single device
        // a second time (decide) is run, not learned.
        i32 winner = fastest(i);
        if ((winner == (i32)3 || winner == (i32)4) && gParRecheck[i] != (u32)2)
            return winner;
        learn(i, proto, winner == (i32)1 ? gParMeasN[i] * (i64)2 : (gParMeasN[i] + (i64)1) / (i64)2, winner);
        gParMeasuring[i] = false;
        return winner;
        }

    // What a run took, for auto's comparison. Each device's first run of a
    // block is a warm-up and is not counted: it pays one-off costs a later run
    // does not (a GPU's first buffers and dispatch, the CPU's first threads),
    // and judging by it kept a block the GPU runs three times as fast on the
    // CPU. The second run of each is the one compared.
    static void ranOnCpu(ParChunk* proto, i64 us)
        {
        u32 i = slotOf(proto);
        if (chainHold(i, (u32)1, (ParLayout*)0, us, (i64)-1))
            return;
        noteRun(i, proto);
        noteCpuRate(i, proto, gParLastN[i], us);
        if (gParWatchCpu[i])
            watchCpuRan(i, proto, gParLastN[i], us);
        if (gParMeasuring[i] && gParRecheck[i] == (u32)1)
            {
            gParOneNow[i] = false;
            if (reporting())
                Log.info("par: %s: %ld items on the CPU, %ld us", ParDevice.shown(gParBlock[i]), gParLastN[i], us);
            rechecked(i, proto, (i32)1, us);
            return;
            }
        if (gParOneNow[i])
            {
            gParOneNow[i] = false;
            bool timed = gParMeasuring[i] && gParCpu1Us[i] < (i64)0;
            if (timed)
                {
                gParCpu1Us[i] = us;
                gParCpuOne[i] = gParCpuUs[i] >= (i64)0 && us < gParCpuUs[i];
                }
            if (reporting())
                Log.info("par: %s: %ld items on one CPU thread, %ld us", ParDevice.shown(gParBlock[i]), gParLastN[i], us);
            if (timed && cpuBestUs(i) < (i64)1000 && hasKernel(proto.gpuSource()) && gParGpuUs[i] < (i64)0)
                learn(i, proto, gParLastN[i], (i32)1);
            else if (timed)
                decide(i, proto);
            return;
            }
        // Only a run auto measures counts: one a setting or the learned bounds
        // decided was not compared with anything, and may be another size.
        if (gParMeasuring[i])
            gParCpuRuns[i] = gParCpuRuns[i] + (u32)1;
        // The first run counts too for a block run once a process (warmTime).
        bool measured = gParMeasuring[i] && gParCpuUs[i] < (i64)0
                        && (gParCpuRuns[i] >= (u32)2 || (gParOnce[i] && gParCpuRuns[i] == (u32)1));
        if (measured)
            gParCpuUs[i] = us;
        bool gpuable = hasKernel(proto.gpuSource());
        if (reporting())
            {
            Log.info("par: %s: %ld items on the CPU, %ld us", ParDevice.shown(gParBlock[i]), gParLastN[i], us);
            if (measured && us < (i64)1000 && gpuable && gParGpuUs[i] < (i64)0)
                Log.info("par: %s: auto keeps it on the CPU (%ld us, too short for a GPU to win)", ParDevice.shown(gParBlock[i]), us);
            }
        // Under a millisecond the CPU keeps the block without a GPU trial
        // where none has been made (the GPU's fixed costs alone are more);
        // once the GPU is measured, the faster wins as usual. The one-thread
        // run comes first: a short block is where threads cost the most.
        if (measured && us < (i64)1000 && gpuable && gParGpuUs[i] < (i64)0)
            {
            // (else the one-thread run, which choose gives next, learns it)
            if (gParCpu1Us[i] >= (i64)0)
                learn(i, proto, gParLastN[i], (i32)1);
            }
        else if (measured)
            decide(i, proto);
        }

    // A page-aligned heap block (par-blocks.md §3): a `simd:` array, or a
    // numeric array of 64 KB and more, which the 64-bit runtimes (rt.c,
    // rt-freestanding.c) align unasked and keep in a registry. simdBase is
    // the block a pointer points INTO (its start, or 0 outside every such
    // block), so a pointer offset by arithmetic still finds its block;
    // simdBlock says the pointer IS a block's start. A unified-memory GPU
    // shares such a block in place instead of copying it.
    static pointer simdBase(pointer host)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        parGlobals();
        return host != (pointer)0 ? _xtc_simd_base(host) : (pointer)0;
#else
        return (pointer)0;
#endif
        }

    static bool simdBlock(pointer host)
        {
        return host != (pointer)0 && simdBase(host) == host;
        }

    // drop hears when the block at base goes, if it is a heap block of its
    // own pages: a global with pages of its own has no header (the bytes
    // before it are the previous global's) and is never freed. Those bytes
    // are not read when they fall in another block: a heap block's header
    // never does, and that block may be parked (no access).
    static void onFree(pointer base, parFreeHook_t* drop)
        {
        if (base == (pointer)0 || simdBase((pointer)((u8*)base - (u64)8)) != (pointer)0)
            return;
        if (*(u32*)(pointer)((u8*)base - (u64)8) != (u32)$58544F43)
            return;
        u32 at = (u32)PAR_DEV_FREE_HOOKS;
        for (u32 i = (u32)0; i < (u32)PAR_DEV_FREE_HOOKS; i = i + (u32)1)
            {
            if (gParDevFreeHook[i] == drop)
                {
                at = i;
                break;
                }
            if (gParDevFreeHook[i] == (parFreeHook_t*)0 && at == (u32)PAR_DEV_FREE_HOOKS)
                at = i;
            }
        if (at == (u32)PAR_DEV_FREE_HOOKS)
            return;
        gParDevFreeHook[at] = drop;
        parFreeHook_t* h = &parDeviceBlockFreed;
        *(pointer*)((u8*)base - (u64)24) = (pointer)h;
        }

    // The block at host's generation, watched from here on: -1 when it
    // cannot be watched (not a page-aligned block), so no copy of it is ever
    // taken for current.
    static i64 generation(pointer host)
        {
#if !(ARCH_arm64 || ARCH_x86_64 || OS_windows)
        return (i64)-1;
#else
        parGlobals();
        if (host == (pointer)0)
            return (i64)-1;
        u32 at = gParDevGens;
        for (u32 i = (u32)0; i < gParDevGens; i = i + (u32)1)
            if (gParDevGenHost[i] == host)
                at = i;
        if (at == gParDevGens)
            {
            if (gParDevGens == (u32)PAR_DEV_GENS)
                {
                // Full: the oldest entry goes, and its block's copies with it
                // (a generation never seen again cannot match).
                for (u32 i = (u32)1; i < (u32)PAR_DEV_GENS; i = i + (u32)1)
                    {
                    gParDevGenHost[i - (u32)1] = gParDevGenHost[i];
                    gParDevGen[i - (u32)1] = gParDevGen[i];
                    }
                gParDevGens = gParDevGens - (u32)1;
                at = gParDevGens;
                }
            gParDevGenHost[at] = host;
            gParDevGen[at] = gParDevGenNext();
            gParDevGens = gParDevGens + (u32)1;
            }
        if (_xtc_simd_dirty(host) != (i32)0)
            {
            gParDevGen[at] = gParDevGenNext();
            if (_xtc_simd_watch(host) == (i32)0)
                return (i64)-1;
            }
        return gParDevGen[at];
#endif
        }

    // ── resident blocks (#15) ──
    // The mode, read once: XC_PAR_RESIDENT=1 keeps every eligible output (1),
    // =0 none (2), =auto learns per block (3); unset, a program the driver
    // marked all xc learns per block and any other program keeps none.
    static i32 residentMode(void)
        {
        if (gParResOn == (i32)0)
            {
            String* v = Platform.env(String.withCString("XC_PAR_RESIDENT"));
            bool byDefault = gParPure;
            if (v.equals(String.withCString("1")))
                gParResOn = (i32)1;
            else if (v.equals(String.withCString("auto")))
                gParResOn = (i32)3;
            else if (v.byteLength() > (u32)0 || !byDefault)
                gParResOn = (i32)2;
            else
                gParResOn = (i32)3;
            }
        return gParResOn;
        }

    // Residency off for the rest of the run, and on Windows no second views
    // for the blocks made from now on: the xcd daemon, which never parks a
    // block (#976).
    static void residentOff(void)
        {
        gParResOn = (i32)2;
#if OS_windows
        _xtc_twin_set((i32)0);
#endif
        }

    static bool residentOn(void)
        {
        i32 m = residentMode();
        return m == (i32)1 || m == (i32)3;
        }

    // Whether a run of proto over n items may leave its outputs resident:
    // forced, whenever auto is not measuring; learned, until the block's
    // outputs were touched on the host between runs.
    static bool residentFor(ParChunk* proto, i64 n)
        {
        // A sliced run (#146) keeps its slices only where they are kept from
        // run to run (ParSlice's staging blocks), as any output is.
        if (gParSliceRun && !gParSliceKeep)
            return false;
        i32 m = residentMode();
        // A chain's link keeps its outputs wherever residency is on (#862).
        if (gParRunLink && (m == (i32)1 || m == (i32)3) && !wouldMeasure(proto, n))
            return true;
        if (m == (i32)1)
            return !wouldMeasure(proto, n);
        if (m != (i32)3)
            return false;
        return resLearned(slotOf(proto)) != (u8)2;
        }

    // The program is all xc (the driver says so at main's entry): residency
    // is learned per block unless XC_PAR_RESIDENT says otherwise.
    static void markPure(void)
        {
        gParPure = true;
        }

    static String* residentKey(u32 i)
        {
        String* key = keyHead("resident");
        key.append(_hw != (String*)0 ? _hw : String.withCString("-"));
        key.appendCString(".");
        key.appendCString(gParBlock[i]);
        return key;
        }

    // What block i has learned: 1 kept, 2 copied back (a host access between
    // runs seen in this process or an earlier one).
    static u8 resLearned(u32 i)
        {
        if (gParResLearn[i] == (u8)0)
            {
            String* v = store().get(residentKey(i));
            gParResLearn[i] = v != (String*)0 && v.equals(String.withCString("copy")) ? (u8)2 : (u8)1;
            }
        return gParResLearn[i];
        }

    static void resCopyBack(u32 i)
        {
        if (gParResLearn[i] == (u8)2)
            return;
        gParResLearn[i] = (u8)2;
        Settings* st = store();
        st.set(residentKey(i), String.withCString("copy"));
        st.save();
        if (reporting())
            Log.info("par: %s: the host reads its output between runs; copied back after every run from now on", ParDevice.shown(gParBlock[i]));
        }

    // A par dispatch begins or ends (any thread): a fault meanwhile is a run
    // of the block touching its own arrays, not the host. A block whose
    // output the host touched since its last run learns to copy back.
    static void dispatchBegins(ParChunk* proto)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (gParResOn == (i32)3)
            {
            u32 b = slotOf(proto);
            if (gParResTouched[b])
                {
                gParResTouched[b] = false;
                resCopyBack(b);
                }
            }
        while (true)
            {
            i32 v = gParResActive;
            if (_xt_atomic_cas_i32((pointer)&gParResActive, v, v + (i32)1) != (i32)0)
                return;
            }
#endif
        }

    static void dispatchEnds(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        while (true)
            {
            i32 v = gParResActive;
            if (_xt_atomic_cas_i32((pointer)&gParResActive, v, v - (i32)1) != (i32)0)
                return;
            }
#endif
        }

    static void resLock(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        // The call answers 1 when it stored: spin while it does not.
        while (_xt_atomic_cas_i32((pointer)&gParResLock, (i32)0, (i32)1) == (i32)0)
            _xt_thread_yield();
#endif
        }

    static void resUnlock(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        _xt_atomic_store_i32((pointer)&gParResLock, (i32)0);
#endif
        }

    // A single-shot device run starts or ends on this thread: a fault there
    // is the runtime touching a block it set aside, and a fault elsewhere
    // waits for the run to end.
    // A single-device run starts (#1800): what it binds from here on is
    // never given back to make room for it.
    static void runStamp(void)
        {
        resLock();
        gParResClock = gParResClock + (u64)1;
        gParResRunFrom = gParResClock;
        resUnlock();
        }

    // Block host, kept on a device, is bound by the run now (#1800).
    static void residentTouch(pointer host)
        {
        resLock();
        gParResClock = gParResClock + (u64)1;
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                gParResUse[i] = gParResClock;
        resUnlock();
        }

    // The block owner keeps whose use is longest ago and not in the run now
    // (#1800), and its slot through *slot; 0 when there is none.
    static pointer residentVictim(Object* owner, u32* slot)
        {
        pointer best = (pointer)0;
        u64 when = (u64)0;
        resLock();
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] != (pointer)0 && gParResOwner[i] == owner && gParResUse[i] < gParResRunFrom
                && (best == (pointer)0 || gParResUse[i] < when))
                {
                best = gParResHost[i];
                when = gParResUse[i];
                *slot = gParResSlot[i];
                }
        resUnlock();
        return best;
        }

    // XC_PAR_DEVICE_CAP (tests, #1800): the bytes a device's single-device
    // slots may hold, past which an allocation fails as if the card were
    // full; 0 when unset.
    static i64 deviceCap(void)
        {
        if (gParResCap < (i64)0)
            {
            String* v = Platform.env(String.withCString("XC_PAR_DEVICE_CAP"));
            i64 c = (i64)0;
            for (u32 i = (u32)0; i < v.byteLength() && v.byteAt(i) >= (u8)'0' && v.byteAt(i) <= (u8)'9'; i = i + (u32)1)
                c = c * (i64)10 + (i64)(v.byteAt(i) - (u8)'0');
            gParResCap = c;
            }
        return gParResCap;
        }

    static void runStarts(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        resLock();
        gParResRunTid = _xt_thread_self_id() + (u32)1;
        resUnlock();
#endif
        }

    static void runEnds(void)
        {
        resLock();
        gParResRunTid = (u32)0;
        resUnlock();
        }

    // Whether host is a resident block (any device's).
    static bool resident(pointer host)
        {
        if (host == (pointer)0)
            return false;
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                return true;
        return false;
        }

    // The block owner keeps resident in its slot, or 0.
    static pointer residentIn(Object* owner, u32 slot)
        {
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] != (pointer)0 && gParResOwner[i] == owner && gParResSlot[i] == slot)
                return gParResHost[i];
        return (pointer)0;
        }

    // The resident block host now kept in another of its owner's slots (a
    // device's copy moved, #846): its fetch reads from there.
    static void residentMoved(pointer host, u32 slot)
        {
        resLock();
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                gParResSlot[i] = slot;
        resUnlock();
        }

    // Keep host (bytes long) resident in owner's slot: parked, so the next
    // host access fetches it. False when it cannot be parked (or no entry is
    // free): the caller then copies it back as usual.
    // The size a resident block was kept at, or -1 when it is not kept.
    static i64 residentBytes(pointer host)
        {
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                return gParResBytes[i];
        return (i64)-1;
        }

    static bool keepResident(pointer host, Object* owner, u32 slot, i64 bytes, ParChunk* proto)
        {
#if !(ARCH_arm64 || ARCH_x86_64 || OS_windows)
        return false;
#else
        hookFetch();
        if (gParResSlowMs < (i32)0)
            {
            String* slow = Platform.env(String.withCString("XC_PAR_RESIDENT_SLOW_MS"));
            i32 ms = (i32)0;
            for (u32 i = (u32)0; i < slow.byteLength() && slow.byteAt(i) >= (u8)'0' && slow.byteAt(i) <= (u8)'9' && ms < (i32)10000; i = i + (u32)1)
                ms = ms * (i32)10 + (i32)(slow.byteAt(i) - (u8)'0');
            gParResSlowMs = ms;
            }
        resLock();
        // A block kept again takes its own entry: the copy the old entry
        // named is older than this run's, and two entries for one block
        // were moved together and fetched once, so the second outlived
        // the copy it named.
        u32 at = (u32)PAR_RES;
        for (u32 i = (u32)0; i < (u32)PAR_RES && at == (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                at = i;
        for (u32 i = (u32)0; i < (u32)PAR_RES && at == (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == (pointer)0)
                at = i;
        // On Windows only a block with a second view (#798): the driver works
        // through it, never through the pages a park protects.
        bool viewed = true;
#if OS_windows
        viewed = _xtc_simd_alias(host) != (pointer)0;
#endif
        bool kept = at != (u32)PAR_RES && viewed && _xtc_simd_park(host) != (i32)0;
        if (kept)
            {
            gParResHost[at] = host;
            gParResClock = gParResClock + (u64)1;
            gParResUse[at] = gParResClock;
            gParResEver = true;
            gParResOwner[at] = owner;
            gParResSlot[at] = slot;
            gParResBytes[at] = bytes;
            gParResBlock[at] = gParRunLink ? (u32)PAR_RES_CHAIN : ParDevice.slotOf(proto);
            }
        else if (at != (u32)PAR_RES && gParResHost[at] == host)
            gParResHost[at] = (pointer)0;
        resUnlock();
        return kept;
#endif
        }

    // A run of proto carries on a block already resident: it is that
    // block's output now, for what the host's next access teaches.
    static void residentNowOf(pointer host, ParChunk* proto)
        {
        u32 b = gParRunLink ? (u32)PAR_RES_CHAIN : slotOf(proto);
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                gParResBlock[i] = b;
        }

    // ── deferred GPU completion (#1322) ──
    // Whether runs may defer: on unless XC_PAR_DEFER=0, and only where the
    // process's end can drain them (the runtime's exit hook).
    static bool deferOn(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (gParDefOn == (i32)0)
            {
            String* v = Platform.env(String.withCString("XC_PAR_DEFER"));
            gParDefOn = v.equals(String.withCString("0")) ? (i32)2 : v.equals(String.withCString("1")) ? (i32)3 : (i32)1;
            }
        return gParDefOn == (i32)1 || gParDefOn == (i32)3;
#else
        return false;
#endif
        }

    // Nothing defers where there is no page parking (and no threads): the
    // lock and the drain are empty there.
    static void deferTake(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        // The compare-and-swap answers non-zero when it swapped.
        while (_xt_atomic_cas_i32((pointer)&gParDefLock, (i32)0, (i32)1) == (i32)0)
            _xt_thread_yield();
#endif
        }

    static void deferGive(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        _xt_atomic_store_i32((pointer)&gParDefLock, (i32)0);
#endif
        }

    // Whether host is parked for a pending run.
    static bool deferHolds(pointer host)
        {
        if (gParDefHostN == (u32)0 || host == (pointer)0)
            return false;
        deferTake();
        bool held = false;
        for (u32 i = (u32)0; i < gParDefHostN && !held; i = i + (u32)1)
            held = gParDefHost[i] == host;
        deferGive();
        return held;
        }

    // A run of proto over these n blocks may defer: deferring is on, auto is
    // not measuring the block, and every block is a page-aligned heap block
    // (#15's rule for what may be parked) that is not resident, and parks.
    // Each block is parked once however many pending runs use it. On false
    // nothing is parked and the run waits, as before.
    static bool deferBegin(ParChunk* proto, pointer* hosts, u32 n)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (!deferWanted(proto, true))
            return false;
        for (u32 k = (u32)0; k < n; k = k + (u32)1)
            if (!simdBlock(hosts[k]) || resident(hosts[k]))
                return false;
        if (gParDefN == (u32)PAR_DEFER_DEPTH)
            deferDrain();
        deferTake();
        u32 from = gParDefHostN;
        bool ok = true;
        for (u32 k = (u32)0; k < n && ok; k = k + (u32)1)
            {
            bool have = false;
            for (u32 i = (u32)0; i < gParDefHostN && !have; i = i + (u32)1)
                have = gParDefHost[i] == hosts[k];
            if (have)
                continue;
            if (gParDefHostN == (u32)PAR_DEFER_HOSTS || _xtc_simd_park(hosts[k]) == (i32)0)
                ok = false;
            else
                {
                gParDefHost[gParDefHostN] = hosts[k];
                gParDefHostN = gParDefHostN + (u32)1;
                }
            }
        if (!ok)
            {
            // Those this call parked go back; the pending runs' stay.
            while (gParDefHostN > from)
                {
                gParDefHostN = gParDefHostN - (u32)1;
                _xtc_simd_unpark(gParDefHost[gParDefHostN]);
                }
            }
        deferGive();
        if (ok)
            {
            // Outside the lock: nothing that may fault runs while it is held
            // (the fault hook takes it).
            for (u32 k = (u32)0; k < n; k = k + (u32)1)
                onFree(hosts[k], &parDeferFreed);
            hookFetch();
            deferHookExit();
            // The block's period from this run is a deferred one (#1692).
            u32 bi = slotOf(proto);
            gParDefLastWay[bi] = true;
            gParDefLastApi[bi] = deferApi();
            }
        return ok;
#else
        return false;
#endif
        }

    // The run deferBegin admitted, committed: pending until a drain.
    // Nothing is released while the lock is held: a release can free a
    // block, whose free hook (parDeferFreed) takes the lock. A slot's old
    // value is held in a local over the store; locals are released at scope
    // exit, after deferGive.
    // A GPU run of proto starts (#1692): the period since its last one is
    // timed, as the way that run went.
    // Whether the defer choice for this block's runs now is made (or there
    // is none to make): a measurement of anything else waits for it, since
    // it changes what a run costs (#1895).
    static bool deferSettled(ParChunk* proto)
        {
        if (!deferOn())
            return true;
        u32 i = slotOf(proto);
        return gParDefKept[deferIndex(i, deferApi(), gParDefBand[i])] != (u32)0;
        }

    static void deferTick(ParChunk* proto, i64 n)
        {
        u32 i = slotOf(proto);
        gParDefLastBand[i] = gParDefBand[i];
        if (gParDefSinceTrial < (u32)0xFFFFFFF0)
            gParDefSinceTrial = gParDefSinceTrial + (u32)1;
        i64 now = nowUs();
        if (gParMeasuring[i])
            now = (i64)0;           // auto's timed runs are not periods
        else if (gParDefLast[i] > (i64)0)
            deferSample(i, gParDefLastApi[i], proto, gParDefLastWay[i], now - gParDefLast[i]);
        gParDefLast[i] = now;
        gParDefLastWay[i] = false;
        gParDefBand[i] = deferBand(n);
        }

    static void deferAdd(ParDeferred* e)
        {
        deferTake();
        Object* _old = gParDefEnt[gParDefN];
        gParDefEnt[gParDefN] = (Object*)e;
        gParDefN = gParDefN + (u32)1;
        deferGive();
        }

    // Every pending run ends, oldest first (each finishes what its run's end
    // did: the error flag, the releases, the timing), then the blocks they
    // parked are unparked. The table is emptied before any finishes, so a
    // finish that ends the process (a divide by zero: status 70, the exit
    // drain) finds nothing left to drain.
    static void deferDrain(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (gParDefN == (u32)0 && gParDefHostN == (u32)0)
            return;
        Object* ents[PAR_DEFER_DEPTH];
        pointer hosts[PAR_DEFER_HOSTS];
        deferTake();
        u32 ne = gParDefN;
        if (ne > (u32)0)
            gParDefDrains = gParDefDrains + (u32)1;
        u32 nh = gParDefHostN;
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            ents[i] = gParDefEnt[i];
        for (u32 i = (u32)0; i < nh; i = i + (u32)1)
            hosts[i] = gParDefHost[i];
        gParDefN = (u32)0;
        gParDefHostN = (u32)0;
        deferGive();
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            ((ParDeferred*)ents[i]).finish();
        for (u32 i = (u32)0; i < nh; i = i + (u32)1)
            _xtc_simd_unpark(hosts[i]);
        // The finished runs leave their slots (they hold the blocks' owners
        // alive), unless a later run has taken the slot already; each is
        // let go outside the lock (deferAdd).
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            {
            deferTake();
            Object* _old = (Object*)0;
            if (gParDefEnt[i] == ents[i] && i >= gParDefN)
                {
                _old = gParDefEnt[i];
                gParDefEnt[i] = (Object*)0;
                }
            deferGive();
            }
#endif
        }

    // The drain at the process's end, set once: par's deferred GPU runs
    // finish, and a warm-up still deciding is called off (Par.warmCancel).
    static void deferHookExit(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (gParDefExit != (Object*)0)
            return;
        ParDeferExit* e = new ParDeferExit();
        gParDefExit = (Object*)e;
        callback cb void(void) = &e.drain;
        _xtc_on_exit_drain((pointer)cb.code, (pointer)cb.recv);
#endif
        }

    // Copy a resident block back to the host and unpark it: the fault hook
    // (fromFault), Par.sync, or a run that needs it on the host. True when it
    // was resident and is now back. A fault on the thread inside its own
    // device run is the runtime touching a block it set aside, a bug: a fetch
    // there would call into the driver from inside a call to it. A fault on
    // another thread waits for that run to end; it cannot need these pages.
    static bool fetchResident(pointer host, bool fromFault)
        {
#if !(ARCH_arm64 || ARCH_x86_64 || OS_windows)
        return false;
#else
        // A block parked for a pending GPU run (#1322): the pending runs end,
        // and the access is retried on its pages, accessible again.
        if (ParDevice.deferHolds(host))
            {
            ParDevice.deferDrain();
            return true;
            }
        // An array of structs parked for its fields kept on a device (#146):
        // they are put back, and the access retried.
        if (sliceParked(host))
            {
            ParSliceFlush* f = (ParSliceFlush*)gParSliceFlusher;
            if (f != (ParSliceFlush*)0)
                f.flush(host);
            return true;
            }
        // A fault on a block no longer kept: the fault handler saw it parked,
        // and another thread (CPU lanes reading it together) has fetched it
        // since; the access is retried. A false answer there would hand the
        // signal to the action installed before, for good, and the next
        // parked block's fault would kill the process.
        if (!resident(host))
            return fromFault;
        u32 me = _xt_thread_self_id() + (u32)1;
        while (true)
            {
            resLock();
            if (gParResRunTid == (u32)0 || gParResRunTid == me)
                break;
            resUnlock();
            _xt_thread_yield();
            }
        if (fromFault && gParResRunTid == me)
            {
            resUnlock();
            Log.error("par: an array kept on the GPU was read inside its own GPU run (#15)");
            abort();
            }
        bool back = false;
        for (u32 i = (u32)0; i < (u32)PAR_RES && !back; i = i + (u32)1)
            if (gParResHost[i] == host)
                {
                ParResidentOwner* o = (ParResidentOwner*)gParResOwner[i];
                if (gParResSlowMs > (i32)0)
                    _xt_thread_sleep_ms((u32)gParResSlowMs);
                bool ok = o.fetchBack(gParResSlot[i], host, gParResBytes[i]);
                _xtc_simd_unpark(host);
                gParResHost[i] = (pointer)0;
                if (!ok)
                    {
                    resUnlock();
                    Log.error("par: an array kept on the GPU could not be copied back (#15)");
                    abort();
                    }
                o.fetchedBack(gParResSlot[i], host);
                // The host touched it: if the block runs again, the access
                // was between runs and the block copies back from then on
                // (learned residency); a read after its last run is not.
                if (fromFault && gParResActive == (i32)0 && gParResOn == (i32)3 && gParResBlock[i] < (u32)PAR_SLOTS)
                    gParResTouched[gParResBlock[i]] = true;
                if (ParDevice.reporting())
                    Log.info("par: %ld bytes fetched from the GPU", gParResBytes[i]);
                back = true;
                }
        resUnlock();
        return back || fromFault;
#endif
        }

    // The block at payload is going (its once hook): nothing to copy back,
    // but its pages are made accessible again for the allocator.
    static void dropResident(pointer payload)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        for (u32 i = (u32)0; i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == payload)
                {
                gParResHost[i] = (pointer)0;
                _xtc_simd_unpark(payload);
                }
#endif
        }

    // ── Device-only blocks (#774) ──
    // A host range standing for `bytes` of CUDA device `ordinal`'s memory at
    // `dev`: reserved (Linux) or committed no-access (Windows, whose page
    // protection needs committed pages), never filled, with one readable
    // page before it, as a heap block has its header there. In the registry
    // and parked, and resident with an owner that stops the program on any
    // host access. Its first byte, or null.
    static pointer adoptExternal(u64 dev, i64 bytes, i32 ordinal)
        {
#if OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
        if (dev == (u64)0 || bytes <= (i64)0)
            return (pointer)0;
        u64 page = (u64)65536;
        u64 len = ((u64)bytes + page - (u64)1) & ~(page - (u64)1);
        u32 e = (u32)PAR_EXT;
        resLock();
        for (u32 i = (u32)0; i < (u32)PAR_EXT && e == (u32)PAR_EXT; i = i + (u32)1)
            if (gParExtHost[i] == (pointer)0)
                e = i;
        resUnlock();
        if (e == (u32)PAR_EXT)
            return (pointer)0;
#if OS_windows
        // MEM_RESERVE | MEM_COMMIT, read-only: committed pages that are never
        // written take no memory.
        pointer map = VirtualAlloc((pointer)0, len + page, (u32)0x3000, (u32)0x02);
        if (map == (pointer)0)
            return (pointer)0;
        pointer host = (pointer)((u64)map + page);
        u32 old = (u32)0;
        VirtualProtect(host, len, (u32)0x01, &old);      // PAGE_NOACCESS
#else
        // PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE.
        pointer map = mmap((pointer)0, len + page, (i32)1, (i32)0x4022, (i32)-1, (i64)0);
        if (map == (pointer)0 || (i64)(u64)map == (i64)-1)
            return (pointer)0;
        pointer host = (pointer)((u64)map + page);
        mprotect(host, len, (i32)0);
#endif
        _xtc_simd_register(host, len);
        if (_xtc_simd_park(host) == (i32)0)
            {
            _xtc_simd_unregister(host);
#if OS_windows
            VirtualFree(map, (u64)0, (u32)0x8000);
#else
            munmap(map, len + page);
#endif
            return (pointer)0;
            }
        hookFetch();
        resLock();
        u32 r = (u32)PAR_RES;
        for (u32 i = (u32)0; i < (u32)PAR_RES && r == (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == (pointer)0)
                r = i;
        if (r == (u32)PAR_RES)
            {
            resUnlock();
            _xtc_simd_unpark(host);
            _xtc_simd_unregister(host);
#if OS_windows
            VirtualFree(map, (u64)0, (u32)0x8000);
#else
            munmap(map, len + page);
#endif
            return (pointer)0;
            }
        if (gParExtOwner == (Object*)0)
            gParExtOwner = (Object*)new ParExternalOwner();
        gParResHost[r] = host;
        gParResOwner[r] = gParExtOwner;
        gParResSlot[r] = e;
        gParResBytes[r] = (i64)len;
        gParResBlock[r] = (u32)PAR_RES_CHAIN;
        gParResUse[r] = (u64)0;
        gParResEver = true;
        gParExtHost[e] = host;
        gParExtBytes[e] = (i64)len;
        gParExtDev[e] = dev;
        gParExtOrd[e] = ordinal;
        gParExtMap[e] = map;
        gParExtMapLen[e] = len + page;
        resUnlock();
        return host;
#else
        return (pointer)0;
#endif
        }

    // The range adoptExternal made for `host` goes: out of the residency
    // table and the registry, and unmapped. The device memory is its
    // producer's, untouched.
    static void releaseExternal(pointer host)
        {
#if OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
        resLock();
        u32 e = (u32)PAR_EXT;
        for (u32 i = (u32)0; i < (u32)PAR_EXT; i = i + (u32)1)
            if (gParExtHost[i] == host)
                e = i;
        for (u32 i = (u32)0; e != (u32)PAR_EXT && i < (u32)PAR_RES; i = i + (u32)1)
            if (gParResHost[i] == host)
                gParResHost[i] = (pointer)0;
        if (e == (u32)PAR_EXT)
            {
            resUnlock();
            return;
            }
        pointer map = gParExtMap[e];
        u64 mlen = gParExtMapLen[e];
        gParExtHost[e] = (pointer)0;
        resUnlock();
        _xtc_simd_unpark(host);
        _xtc_simd_unregister(host);
#if OS_windows
        VirtualFree(map, (u64)0, (u32)0x8000);
#else
        munmap(map, mlen);
#endif
#endif
        }

    // The device memory standing behind host address h on CUDA device
    // `ordinal`, or 0 when h is in no device-only range (or in another
    // device's).
    static u64 externalDevice(pointer h, i32 ordinal)
        {
        u64 a = (u64)h;
        for (u32 i = (u32)0; i < (u32)PAR_EXT; i = i + (u32)1)
            {
            u64 b = (u64)gParExtHost[i];
            if (b != (u64)0 && a >= b && a < b + (u64)gParExtBytes[i] && gParExtOrd[i] == ordinal)
                return gParExtDev[i] + (a - b);
            }
        return (u64)0;
        }

    // Whether any device-only range exists: the check a block's dispatch
    // makes before looking at its arrays.
    static bool anyExternal(void)
        {
        for (u32 i = (u32)0; i < (u32)PAR_EXT; i = i + (u32)1)
            if (gParExtHost[i] != (pointer)0)
                return true;
        return false;
        }

    // The CUDA device of the first device-only array a run of proto over
    // [lo, hi) binds, or -1.
    static i32 externalIn(ParChunk* proto, i64 lo, i64 hi)
        {
        u8* src = sectionFor(proto.gpuSource(), "ptx", true, (String*)0);
        if (src == (u8*)0)
            return (i32)-1;
        ParLayout* l = layout(proto, src, lo, hi);
        if (l == (ParLayout*)0)
            return (i32)-1;
        u8* obj = proto.objBytes();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            i32 o = externalOrdinal(*(pointer*)(obj + l.bufOff[i]));
            if (o >= (i32)0)
                return o;
            }
        return (i32)-1;
        }

    // The CUDA device of the device-only range holding h, or -1.
    static i32 externalOrdinal(pointer h)
        {
        u64 a = (u64)h;
        for (u32 i = (u32)0; i < (u32)PAR_EXT; i = i + (u32)1)
            {
            u64 b = (u64)gParExtHost[i];
            if (b != (u64)0 && a >= b && a < b + (u64)gParExtBytes[i])
                return gParExtOrd[i];
            }
        return (i32)-1;
        }

    // A host access to a device-only range: the program stops with a
    // run-time error (status 70) saying which device holds the memory. Said
    // with write() alone: this runs in the fault handler.
    static void externalStop(pointer host)
        {
#if OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
        i32 ord = externalOrdinal(host);
        u8 d[2];
        d[0] = (u8)((u8)'0' + (u8)(ord < (i32)0 ? (i32)0 : ord % (i32)10));
        d[1] = (u8)0;
        extPut("\n=== xcc: a tensor in GPU memory was read or written on the CPU ===\n  its elements are on CUDA device ");
        extPut(&d[0]);
        extPut(", which only a par block running there reaches:\n  pass it in the CPU's memory, or use it only in par blocks that run on that device\n");
        _xt_exit((i32)70);
#endif
        }

    static void extPut(u8* s)
        {
#if OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            n = n + (i32)1;
        write((i32)2, s, n);
#endif
        }

    // Every resident block a run over l uses comes back (the paths that keep
    // nothing resident: the tiled and multi-device ones).
    static void fetchUsed(u8* obj, ParLayout* l)
        {
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            fetchResident(*(pointer*)(obj + l.bufOff[i]), false);
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            fetchResident(l.globPtr[i], false);
        }

    // The fault hook, set once.
    static void hookFetch(void)
        {
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        if (gParResFetcher != (Object*)0)
            return;
        ParResidentFetch* f = new ParResidentFetch();
        gParResFetcher = (Object*)f;
        callback cb i32(pointer base, i32 why) = &f.fetch;
        _xtc_simd_on_fetch((pointer)cb.code, (pointer)cb.recv);
#endif
        }

    // The runtime writes the block at host (a copy back, a kernel on pinned
    // memory): its pages writable, and every copy of it out of date.
    // A pointer INTO a block (`stack + k*n`, a slice of a big array) writes
    // that block: its generation moves too, or a copy of the whole array kept
    // on a GPU was taken for current after its slices were written one at a
    // time (2026-10-26, CUDA: a combine over ten slices saw only the first).
    static void wrote(pointer host)
        {
        pointer base = simdBase(host);
#if ARCH_arm64 || ARCH_x86_64 || OS_windows
        _xtc_simd_unwatch(base != (pointer)0 ? base : host);
#endif
        for (u32 i = (u32)0; i < gParDevGens; i = i + (u32)1)
            if (gParDevGenHost[i] == host || (base != (pointer)0 && gParDevGenHost[i] == base))
                gParDevGen[i] = gParDevGenNext();
        }

    // The arrays the block writes: every copy of them out of date.
    static void wroteAll(u8* obj, ParLayout* l)
        {
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            if (l.bufIn[i] == (i64)0)
                ParDevice.wrote(*(pointer*)(obj + l.bufOff[i]));
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            if (l.globIn[i] == (i64)0)
                ParDevice.wrote(l.globPtr[i]);
        }

    // A GPU candidate's time for auto's comparison: the first run is the
    // warm-up (the kernel build), the second is timed. A card measured AFTER
    // the CPU's runs had cooled to its idle clocks, which the driver raises
    // only after sustained work (the 5080 under Windows: 55 ms a run where
    // the warm card does 19.5, for some 300 ms), so auto measured a cold GPU
    // against a warm CPU; the GPU candidates are therefore measured first,
    // straight after the hardware probe made the card's context, while the
    // driver still holds it at speed (choose). Each run is the program's
    // own: the runtime never repeats one.
    static bool warmTime(u32 i, u32 cand, i64 us, i64* out)
        {
        // Two runs a candidate, the second timed: the contract every size's
        // eight runs rest on (tests/par/keep.sh). The cold card is met by
        // the ORDER instead (choose: the GPU candidates before the CPU), so
        // the threshold rules this once carried are not needed; the state
        // stays, for a run count a future tuning may want.
        u32 e = i * (u32)5 + cand;
        gParWarmRuns[e] = gParWarmRuns[e] + (u32)1;
        gParWarmBusy[e] = gParWarmBusy[e] + us;
        if (gParWarmRuns[e] == (u32)1)
            {
            gParWarmFirst[e] = nowUs();
            gParWarmPrev[e] = (i64)-1;
            // A block run once a process: its first run is all there is, so
            // it is the time compared (the one-off kernel build is not in it).
            // Every candidate: a CUDA-path build times Vulkan as candidate 1,
            // and leaving it out kept auto measuring for good on a host whose
            // GPU only Vulkan reaches.
            if (gParOnce[i])
                {
                *out = us;
                return true;
                }
            return false;
            }
        gParWarmPrev[e] = us;
        *out = us;
        return true;
        }

    // Measuring starts again at another size: a candidate that has run keeps
    // its warm-up, and measures afresh.
    static void warmReset(u32 i)
        {
        for (u32 c = (u32)0; c < (u32)5; c = c + (u32)1)
            {
            u32 e = i * (u32)5 + c;
            gParWarmRuns[e] = gParWarmRuns[e] > (u32)0 ? (u32)1 : (u32)0;
            gParWarmBusy[e] = (i64)0;
            gParWarmPrev[e] = (i64)-1;
            gParWarmFirst[e] = nowUs();
            }
        }

    // A GPU run: took is the whole run (copies in and out included, the
    // one-off kernel build left out), gpuUs the GPU's own time (-1: not known).
    static void ranOnGpu(ParChunk* proto, ParLayout* l, i64 took, i64 gpuUs)
        {
        u32 bi = slotOf(proto);
        if (chainHold(bi, (u32)2, l, took, gpuUs))
            return;
        noteRun(bi, proto);
        if (gParWatch[bi])
            watchGpuRan(bi, gParLastN[bi], took);
        // The interface the block's period is kept under (#1692); a deferred
        // run's report comes from the drain, after later runs, and says so in
        // deferBegin instead.
        if (!gParDefLastWay[bi])
            gParDefLastApi[bi] = deferApi();
        if (gParMeasuring[bi])
            gParGpuRuns[bi] = gParGpuRuns[bi] + (u32)1;
        if (gParMeasuring[bi] && gParRecheck[bi] == (u32)1)
            rechecked(bi, proto, (i32)2, took);
        bool decided = false;
        i64 measured = took;
        i64 warm = (i64)0;
#if PAR_CUDA
        // Neither interface kept yet: each is warmed up and timed on its own,
        // and the GPU's time is the faster one's once both are known.
        if (gParMeasuring[bi] && gParApi[bi] == (i32)0 && forcedApi() == (i32)0)
            {
            gParApiTrips[bi * (u32)2 + (gParRanApi == (i32)1 ? (u32)0 : (u32)1)] = gParLastTrips;
            if (gParRanApi == (i32)1)
                {
                gParCudaRuns[bi] = gParCudaRuns[bi] + (u32)1;
                if (gParCudaUs[bi] == (i64)-1 && warmTime(bi, (u32)0, took, &warm))
                    gParCudaUs[bi] = warm;
                }
            else
                {
                gParVkRuns[bi] = gParVkRuns[bi] + (u32)1;
                if (gParVkUs[bi] == (i64)-1 && warmTime(bi, (u32)1, took, &warm))
                    gParVkUs[bi] = warm;
                }
            i64 cu = gParCudaUs[bi];
            i64 vk = gParVkUs[bi];
            // CUDA ran the block: it is the card's own interface, and the
            // Vulkan path on the same card is never the faster, so it is not
            // measured (two runs saved). Vulkan is timed where CUDA cannot.
            if (cu >= (i64)0 && gParApi[bi] == (i32)0)
                {
                gParApi[bi] = (i32)1;
                measured = cu;
                decided = gParGpuUs[bi] < (i64)0;
                if (reporting())
                    Log.info("par: %s: the GPU is reached through CUDA (%ld us)", ParDevice.shown(gParBlock[bi]), cu);
                }
            else if (cu != (i64)-1 && vk != (i64)-1 && (cu >= (i64)0 || vk >= (i64)0))
                {
                bool useVk = cu < (i64)0 || (vk >= (i64)0 && vk < cu);
                gParApi[bi] = useVk ? (i32)2 : (i32)1;
                measured = useVk ? vk : cu;
                decided = gParGpuUs[bi] < (i64)0;
                if (reporting() && cu >= (i64)0 && vk >= (i64)0)
                    Log.info("par: %s: auto picks %s for the GPU (CUDA %ld us, Vulkan %ld us)", ParDevice.shown(gParBlock[bi]),
                             useVk ? "Vulkan" : "CUDA", cu, vk);
                else if (reporting())
                    Log.info("par: %s: the GPU is reached through %s only", ParDevice.shown(gParBlock[bi]), useVk ? "Vulkan" : "CUDA");
                }
            // With the interface kept, its time is the kernel it ran; a block
            // with two kernels times the other one on it next (#6).
            if (decided && gParVarKept[bi] == (u32)0)
                {
                gParVarNow[bi] = gParApiTrips[bi * (u32)2 + (u32)(gParApi[bi] - (i32)1)] ? (u32)2 : (u32)1;
                if (variantPending(bi, proto, measured, &measured))
                    decided = false;
                }
            }
        else
#endif
        // A block with two kernels times both before the GPU is settled (#6).
        if (gParMeasuring[bi] && gParGpuUs[bi] < (i64)0 && warmTime(bi, (u32)0, took, &warm)
            && !variantPending(bi, proto, warm, &measured))
            decided = true;
        if (decided)
            {
            gParGpuUs[bi] = measured;
            decide(bi, proto);
            }
        if (!reporting())
            return;
        // The block's items: a grid kernel's n counts its rows' elements (#16).
        i64 items = l.xgrid > (i64)0 ? l.n / l.xgrid : l.n;
        if (gpuUs >= (i64)0 && l.tiles > (i64)0)
            Log.info("par: %s: %ld items on the GPU in %ld tiles, %ld us of GPU time (%ld us in all)",
                     ParDevice.shown(gParBlock[bi]), items, l.tiles, gpuUs, took);
        else if (gpuUs >= (i64)0)
            Log.info("par: %s: %ld items on the GPU, %ld threads, %ld us of GPU time (%ld us in all)",
                     ParDevice.shown(gParBlock[bi]), items, l.threads, gpuUs, took);
        else
            Log.info("par: %s: %ld items on the GPU, %ld threads, %ld us in all", ParDevice.shown(gParBlock[bi]), items, l.threads,
                     took);
        // A block in the small floats (`packs=` on its header line): the
        // kernel converts each value to float and rounds each result back, in
        // integer operations every GPU has.
        String* packs = packsOf(proto.gpuSource());
        if (packs != (String*)0)
            Log.info("par: %s: computes in %s on the GPU, converting in the kernel", ParDevice.shown(gParBlock[bi]), packs.cString());
        // A block with tensors (`tz=` words): each indexed by its offset and
        // strides in its storage, one buffer for every view of a storage.
        u32 tensors = countWord(proto.gpuSource(), "tz=");
        if (tensors > (u32)0)
            Log.info("par: %s: tensors on the GPU: %u, strided (offset + sum of index * stride), one buffer for each storage",
                     ParDevice.shown(gParBlock[bi]), tensors);
        // A block writing f4 elements: its threads' layout.
        if (l.pairs != (i64)0)
            Log.info("par: %s: f4 pairs per thread: %ld items a thread, each thread's first on the block's parity, so no two threads write one byte",
                     ParDevice.shown(gParBlock[bi]), l.per);
        }

    // The `packs=` word of a kernel's header line, with `+` read as `, `, or
    // 0 for a block that has none.
    static String* packsOf(u8* src)
        {
        if (src == (u8*)0)
            return (String*)0;
        for (u32 i = (u32)0; src[i] != (u8)0 && src[i] != (u8)10; i = i + (u32)1)
            if (src[i] == (u8)' ' && src[i + (u32)1] == (u8)'p' && src[i + (u32)2] == (u8)'a' && src[i + (u32)3] == (u8)'c'
                && src[i + (u32)4] == (u8)'k' && src[i + (u32)5] == (u8)'s' && src[i + (u32)6] == (u8)'=')
                {
                String* w = new String();
                for (u32 j = i + (u32)7; src[j] != (u8)0 && src[j] != (u8)10 && src[j] != (u8)' '; j = j + (u32)1)
                    {
                    if (src[j] == (u8)'+')
                        w.appendCString(", ");
                    else
                        w.appendByte(src[j]);
                    }
                return w;
                }
        return (String*)0;
        }

    // XC_PAR_REPORT=1: why a block stays on the CPU. False, for `return`.
    // A kernel raised its divide-by-zero flag (header `dz=<file>`): the
    // program stops as it would on the CPU, through the runtime's own
    // _xt_div_zero, with the site rebuilt from the flag's (line << 12) | column.
    // The divide-by-zero flag words of a kernel (#1926): one a site.
    static u32 dzWords(ParLayout* l)
        {
        return l.dzN > (i64)0 ? (u32)l.dzN : (u32)1;
        }
    // …filled before the dispatch: no thread has lowered one.
    static void dzFill(u32* w, ParLayout* l)
        {
        // A kernel with no `dzc=` (an older xcc's) stores the site's code in
        // one word, zeroed before.
        u32 v = l.dzN > (i64)0 ? (u32)0xFFFFFFFF : (u32)0;
        for (u32 k = (u32)0; k < ParDevice.dzWords(l); k = k + (u32)1)
            w[k] = v;
        }
    // …and read after it: the site whose word holds the lowest first item is
    // the first divide by zero a serial run meets, and the program stops
    // there.
    // False when no thread divided by zero.
    static bool dzCheck(ParLayout* l, u32* w)
        {
        if (l.dzN == (i64)0)
            {
            if (w[0] == (u32)0)
                return false;
            ParDevice.divZero(l, w[0]);
            return true;
            }
        u32 best = (u32)0xFFFFFFFF;
        u32 site = (u32)0xFFFFFFFF;
        for (u32 k = (u32)0; k < ParDevice.dzWords(l); k = k + (u32)1)
            if (w[k] != (u32)0xFFFFFFFF && (site == (u32)0xFFFFFFFF || w[k] < best))
                {
                best = w[k];
                site = k;
                }
        if (site == (u32)0xFFFFFFFF)
            return false;
        // c<site>, counting the dots before it.
        u32 code = (u32)0;
        u32 seen = (u32)0;
        for (i64 i = (i64)0; i < l.dzCodesLen; i = i + (i64)1)
            {
            u8 c = l.dzCodes[i];
            if (c == (u8)'.')
                {
                seen = seen + (u32)1;
                continue;
                }
            if (seen == site)
                code = code * (u32)10 + (u32)(c - (u8)'0');
            }
        ParDevice.divZero(l, code);
        return true;
        }

    static void divZero(ParLayout* l, u32 code)
        {
        String* site = String.withCString("");
        for (i64 i = (i64)0; i < l.dzNameLen; i = i + (i64)1)
            site.appendByte(l.dzName[i]);
        site.appendByte((u8)':');
        site.append(String.withU32(code >> (u32)12));
        site.appendByte((u8)':');
        site.append(String.withU32(code & (u32)4095));
        _xt_div_zero(site.cString());
        }

    static bool cpu(u8* why)
        {
        if (gParHolding)
            {
            if (gParHeldN < (u32)2)
                {
                gParHeld[gParHeldN] = why;
                gParHeldN = gParHeldN + (u32)1;
                }
            return false;
            }
        if (reporting())
            Log.info("par: a block stays on the CPU: %s", why);
        return false;
        }

    // Hold the reasons cpu() is given until sayHeld() or dropHeld(): the
    // interfaces about to be tried in turn may yet take the block.
    static void holdReasons()
        {
        gParHolding = true;
        gParHeldN = (u32)0;
        }

    // The block stays on the CPU after all: say why each interface left it.
    static void sayHeld()
        {
        gParHolding = false;
        for (u32 i = (u32)0; i < gParHeldN; i = i + (u32)1)
            cpu(gParHeld[i]);
        gParHeldN = (u32)0;
        }

    // An interface took the block: what the others said does not matter.
    static void dropHeld()
        {
        gParHolding = false;
        gParHeldN = (u32)0;
        }

    // Whether a kernel's header line ends in ` fast`: a block whose goal is
    // speed, which may use approximate maths.
    static bool isFast(u8* src)
        {
        u32 n = (u32)0;
        while (src[n] != (u8)0 && src[n] != (u8)10)
            n = n + (u32)1;
        return n >= (u32)5 && src[n - (u32)5] == (u8)' ' && src[n - (u32)4] == (u8)'f' &&
               src[n - (u32)3] == (u8)'a' && src[n - (u32)2] == (u8)'s' && src[n - (u32)1] == (u8)'t';
        }

    // The decimal number at p, and where it ends.
    // A signed number: a footprint's offsets can be negative (a stencil's
    // `a[i - 1]`).
    static i64 snum(u8* p, u32* at)
        {
        if (p[*at] == (u8)'-')
            {
            *at = *at + (u32)1;
            return (i64)0 - num(p, at);
            }
        return num(p, at);
        }

    static i64 num(u8* p, u32* at)
        {
        i64 v = (i64)0;
        u32 i = *at;
        while (p[i] >= (u8)'0' && p[i] <= (u8)'9')
            {
            v = v * (i64)10 + (i64)(p[i] - (u8)'0');
            i = i + (u32)1;
            }
        *at = i;
        return v;
        }

    // The header line of src, read against the block (the arrays' lengths and
    // the globals' places come from it), planned over [lo, hi). Nil, with the
    // reason reported, when the block cannot go to the GPU.
    // A block's kernel source is sections, one per GPU interface: the MSL,
    // PTX and WGSL text each ended by a NUL with the next on a 4-byte
    // boundary, and the SPIR-V module last (par-check assembles them, every
    // form under -fpar-kernels=all so a worker on another machine finds its
    // own). Each header names its kind — `// xcpar ptx …` — and this finds
    // the section for `kind` ("msl", "ptx", "wgsl", or "spirv", whose header
    // says `spirv=<words>` instead). A program built by an earlier compiler
    // has no kind words: its first section is its target's own form, which
    // `native` takes; the SPIR-V behind a PTX section is still found.
    // A block can carry a second kernel per form, its header line marked
    // ` trips=<n>`: the copy whose escape loop runs several trips per exit
    // test (gpu-kernel-variants.md). sectionOf takes the plain one unless
    // gParWantTrips is set (sectionFor sets it for a device), and then the
    // variant where the block has one, the plain one where it has not.
    // Whether the block carries a trips variant of this kind: sectionOf
    // asked for the variant returns it, or the plain kernel where there is none.
    // Whether src carries a trips variant of kind, found once for each
    // source (by its address, as the runtimes keep their pipelines): the
    // search reads every section to its end, some 7 us of each run of a
    // library block, whose sources are long (#2189).
    static bool hasTripsVariant(u8* src, u8* kind, bool native)
        {
        u8 key = native ? (u8)(kind[0] | (u8)128) : kind[0];
        bool found = false;
        bool has = false;
        ParDevice.tvLock();
        for (u32 i = (u32)0; i < gParTvN && !found; i = i + (u32)1)
            if (gParTvSrc[i] == src && gParTvKind[i] == key)
                {
                found = true;
                has = gParTvHas[i];
                }
        ParDevice.tvUnlock();
        if (found)
            return has;
        bool w = gParWantTrips;
        gParWantTrips = true;
        u8* r = ParDevice.sectionOf(src, kind, native);
        gParWantTrips = w;
        has = r != (u8*)0 && headerHasTrips(r);
        ParDevice.tvLock();
        u32 at = gParTvN < (u32)PAR_TV_SLOTS ? gParTvN : gParTvNext % (u32)PAR_TV_SLOTS;
        if (gParTvN < (u32)PAR_TV_SLOTS)
            gParTvN = gParTvN + (u32)1;
        else
            gParTvNext = gParTvNext + (u32)1;
        gParTvSrc[at] = src;
        gParTvKind[at] = key;
        gParTvHas[at] = has;
        ParDevice.tvUnlock();
        return has;
        }

    static void tvLock(void)
        {
        while (_xt_atomic_cas_i32((pointer)&gParTvLock, (i32)0, (i32)1) == (i32)0)
            {
            }
        }

    static void tvUnlock(void)
        {
        _xt_atomic_store_i32((pointer)&gParTvLock, (i32)0);
        }

    static bool headerHasTrips(u8* s)
        {
        for (u32 h = (u32)0; s[h] != (u8)0 && s[h] != (u8)10; h = h + (u32)1)
            if (s[h] == (u8)' ' && s[h + (u32)1] == (u8)'t' && s[h + (u32)2] == (u8)'r' && s[h + (u32)3] == (u8)'i'
                && s[h + (u32)4] == (u8)'p' && s[h + (u32)5] == (u8)'s' && s[h + (u32)6] == (u8)'=')
                return true;
        return false;
        }

    // The SPIR-V module after the one at s (its header's `spirv=<words>`
    // words, after the header line's NUL and padding), or 0.
    static u8* nextSpirv(u8* s)
        {
        u32 h = (u32)0;
        i64 words = (i64)-1;
        while (s[h] != (u8)0 && s[h] != (u8)10)
            {
            if (s[h] == (u8)' ' && s[h + (u32)1] == (u8)'s' && s[h + (u32)2] == (u8)'p' && s[h + (u32)3] == (u8)'i'
                && s[h + (u32)4] == (u8)'r' && s[h + (u32)5] == (u8)'v' && s[h + (u32)6] == (u8)'=')
                {
                u32 at = h + (u32)7;
                words = ParDevice.num(s, &at);
                }
            h = h + (u32)1;
            }
        if (words <= (i64)0)
            return (u8*)0;
        u32 e = h;
        while (s[e] != (u8)0)
            e = e + (u32)1;
        u8* n = s + ((e + (u32)4) & ~(u32)3) + (u32)(words * (i64)4);
        return n[0] == (u8)'/' && n[1] == (u8)'/' ? n : (u8*)0;
        }

    // Which kernel a device runs when a block carries both
    // (gpu-kernel-variants.md): XC_PAR_VARIANT=plain|trips first; then the
    // variant where it measured faster, 1 -> 8 trips on mandelbrot and
    // mandel_deep: the Pi 5's V3D 1.8x / 2.1x, NVIDIA through CUDA 1.08-1.16x,
    // the 3090 through Vulkan 1.03x; the plain kernel elsewhere (an AMD iGPU
    // through RADV 0.73x / 0.81x, an M3 Max 0.81x / 1.13x, anything not measured).
    // `dev` is the device's identity as its runtime names it, or 0.
    static bool wantsTrips(u8* kind, String* dev)
        {
        gParLastTrips = chooseTrips(kind, dev);
        return gParLastTrips;
        }

    static bool chooseTrips(u8* kind, String* dev)
        {
        String* e = Platform.env(String.withCString("XC_PAR_VARIANT"));
        if (e.equals(String.withCString("trips")))
            return true;
        if (e.equals(String.withCString("plain")))
            return false;
        // The kernel auto kept for this block on this device, or the one a
        // measuring run is timing (#6): each starts from the rule below.
        if (gParRunSlot >= (i32)0)
            {
            u32 i = (u32)gParRunSlot;
            if (gParVarKept[i] != (u32)0)
                return gParVarKept[i] == (u32)2;
#if PAR_CUDA
            // While auto chooses between CUDA and Vulkan, each runs the same
            // kernel: the rule's, or the one an earlier process left untimed
            // (the interface is chosen again in each process, and a block run
            // once a process would otherwise time the rule's kernel for good).
            // The kernels are timed on the interface it keeps.
            if (gParMeasuring[i] && gParApi[i] == (i32)0 && forcedApi() == (i32)0)
                {
                bool plainT = gParVarUs[i * (u32)2] >= (i64)0;
                bool tripsT = gParVarUs[i * (u32)2 + (u32)1] >= (i64)0;
                if (plainT != tripsT)
                    return plainT;
                return ruleTrips(kind, dev);
                }
#endif
            if (gParMeasuring[i] && gParVarNow[i] == (u32)0 && gParVarUs[i * (u32)2] < (i64)0
                && gParVarUs[i * (u32)2 + (u32)1] < (i64)0)
                gParVarNow[i] = ruleTrips(kind, dev) ? (u32)2 : (u32)1;
            else if (gParMeasuring[i] && gParVarNow[i] == (u32)0)
                gParVarNow[i] = gParVarUs[i * (u32)2] < (i64)0 ? (u32)1 : (u32)2;   // the one not timed yet
            if (gParVarNow[i] != (u32)0)
                return gParVarNow[i] == (u32)2;
            }
        return ruleTrips(kind, dev);
        }

    // The fixed rule, for a device auto has not measured and for forced modes.
    static bool ruleTrips(u8* kind, String* dev)
        {
        if (kind[0] == (u8)'p')
            return true;
        if (kind[0] != (u8)'s' || dev == (String*)0)
            return false;
        return dev.contains(String.withCString("V3D")) || dev.contains(String.withCString("NVIDIA"));
        }

    static bool gParWantTrips;
    // A run auto times against a block's other form, or a block's sliced
    // form, is under way (#146): it is waited for (deferWanted), and keeps
    // what it binds on the device only where gParSliceKeep says so
    // (residentFor): a sliced run whose slices are kept from run to run, or
    // the plain run timed against one.
    static bool gParSliceRun;
    static bool gParSliceKeep;
    static void setSliceRun(bool on)
        {
        gParSliceRun = on;
        if (!on)
            gParSliceKeep = false;
        }
    static void setSliceKeep(bool keep)
        {
        gParSliceKeep = keep;
        }

    // The arrays of structs parked for fields kept on a device (#146).
    static bool sliceParked(pointer aos)
        {
        if (aos == (pointer)0)
            return false;
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_AOS; i = i + (u32)1)
            if (gParSliceAos[i] == aos)
                return true;
        return false;
        }
    static bool sliceAnyParked(void)
        {
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_AOS; i = i + (u32)1)
            if (gParSliceAos[i] != (pointer)0)
                return true;
        return false;
        }
    // Mark aos parked (it has been) or not: false when the list is full.
    static bool sliceMark(pointer aos, bool on)
        {
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_AOS; i = i + (u32)1)
            if (gParSliceAos[i] == aos)
                {
                if (!on)
                    gParSliceAos[i] = (pointer)0;
                return true;
                }
        if (!on)
            return true;
        for (u32 i = (u32)0; i < (u32)PAR_SLICE_AOS; i = i + (u32)1)
            if (gParSliceAos[i] == (pointer)0)
                {
                gParSliceAos[i] = aos;
                return true;
                }
        return false;
        }
    static void sliceFlusher(Object* f)
        {
        gParSliceFlusher = f;
        hookFetch();
        }

    // sectionOf for a device: the variant it runs best where the block has one.
    static u8* sectionFor(u8* src, u8* kind, bool native, String* dev)
        {
        // A block that carries one kernel has nothing to choose between.
        if (gParRunSlot >= (i32)0 && !hasTripsVariant(src, kind, native))
            {
            gParVarNow[(u32)gParRunSlot] = (u32)0;
            gParVarKept[(u32)gParRunSlot] = (u32)1;
            }
        gParWantTrips = ParDevice.wantsTrips(kind, dev);
        u8* r = ParDevice.sectionOf(src, kind, native);
        gParWantTrips = false;
        return r;
        }

    static u8* sectionOf(u8* src, u8* kind, bool native)
        {
        if (src == (u8*)0 || src[0] != (u8)'/')
            return (u8*)0;
        // The header a block with no form carries is no form of any kind,
        // even where a device is forced (XC_PAR=gpu).
        if (!hasKernel(src))
            return (u8*)0;
        bool wantSpv = kind[0] == (u8)'s';
        u8* s = src;
        // The plain section of the kind, where a variant was asked for and the
        // block carries none.
        u8* fallback = (u8*)0;
        while (true)
            {
            u32 h = (u32)0;
            bool spv = false;
            bool hasKind = false;
            bool isKind = false;
            while (s[h] != (u8)0 && s[h] != (u8)10)
                {
                if (s[h] == (u8)' ')
                    {
                    if (s[h + (u32)1] == (u8)'s' && s[h + (u32)2] == (u8)'p' && s[h + (u32)6] == (u8)'=')
                        spv = true;
                    u32 k = (u32)0;
                    while (kind[k] != (u8)0 && s[h + (u32)1 + k] == kind[k])
                        k = k + (u32)1;
                    bool word = kind[k] == (u8)0 && (s[h + (u32)1 + k] == (u8)' ' || s[h + (u32)1 + k] == (u8)10);
                    if (word && !wantSpv)
                        isKind = true;
                    u8 c1 = s[h + (u32)1];
                    u8 c2 = s[h + (u32)2];
                    u8 c3 = s[h + (u32)3];
                    u8 c4 = s[h + (u32)4];
                    if ((c1 == (u8)'m' && c2 == (u8)'s' && c3 == (u8)'l' && c4 == (u8)' ') ||
                        (c1 == (u8)'p' && c2 == (u8)'t' && c3 == (u8)'x' && c4 == (u8)' ') ||
                        (c1 == (u8)'w' && c2 == (u8)'g' && c3 == (u8)'s' && c4 == (u8)'l' && s[h + (u32)5] == (u8)' '))
                        hasKind = true;
                    }
                h = h + (u32)1;
                }
            if (spv)
                {
                if (!wantSpv)
                    return fallback;
                // The plain module first, the variant after it.
                if (headerHasTrips(s) == gParWantTrips)
                    return s;
                if (!headerHasTrips(s) && fallback == (u8*)0)
                    fallback = s;
                u8* nx = ParDevice.nextSpirv(s);
                if (nx == (u8*)0)
                    return fallback;
                s = nx;
                continue;
                }
            if (hasKind)
                {
                if (isKind)
                    {
                    if (headerHasTrips(s) == gParWantTrips)
                        return s;
                    if (!headerHasTrips(s) && fallback == (u8*)0)
                        fallback = s;
                    }
                }
            else if (!wantSpv)
                return native ? s : (u8*)0;
            // The next section, past this one's NUL.
            u32 e = h;
            while (s[e] != (u8)0)
                e = e + (u32)1;
            u8* n = s + ((e + (u32)4) & ~(u32)3);
            if (!(n[0] == (u8)'/' && n[1] == (u8)'/'))
                return fallback;
            s = n;
            }
        return fallback;
        }

    // Where each block's last run went (Par.ranOn): its name -> the devices
    // that did its work, as their runtimes name them ("cpu", "metal:…",
    // "cuda:…", "vulkan:…", "remote:…"). A float result can differ in its
    // last bits between devices, and a program can say which made it.
    static Map* _ranOn;
    static Map* _ranText;   // its name -> the list as one string (xc_par_ran_on)

    // A run of the block starts: forget where the last one went. The
    // generation tells a small run's head (ranOnly) that a record changed.
    static void ranClear(ParChunk* proto)
        {
        gParRanGen = gParRanGen + (u32)1;
        if (_ranOn == (Map*)0)
            _ranOn = new Map();
        _ranOn.set((Hashable*)String.withCString(proto.parName()), (Object*)new Array());
        }

    // This run did some of its work on `dev`.
    static void ranAdd(ParChunk* proto, String* dev)
        {
        if (dev == (String*)0 || dev.byteLength() == (u32)0)
            return;
        if (_ranOn == (Map*)0)
            _ranOn = new Map();
        String* k = String.withCString(proto.parName());
        Array* a = (Array*)_ranOn.get((Hashable*)k);
        if (a == (Array*)0)
            {
            a = new Array();
            _ranOn.set((Hashable*)k, (Object*)a);
            }
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(dev))
                return;
        a.add((Object*)String.withString(dev));
        }

    // A run that did all its work as `label` ("cpu", "serial"), with the
    // block's head: the record is written only when it may have changed
    // since this head last wrote it, so a block run many times over a small
    // range does not rebuild it every time (#957).
    static void ranOnly(ParChunk* proto, ParHead* h, u8* label)
        {
        if (h.ranLabel == label && h.ranGen == gParRanGen)
            return;
        ranClear(proto);
        ranAdd(proto, String.withCString(label));
        h.ranLabel = label;
        h.ranGen = gParRanGen;
        }

    // The devices of the block's last run; empty when it has not run.
    static Array* ranOn(u8* block)
        {
        Array* a = _ranOn != (Map*)0 ? (Array*)_ranOn.get((Hashable*)String.withCString(block)) : (Array*)0;
        return a != (Array*)0 ? a : new Array();
        }

    // The same as one string, "cuda:…, cpu", kept until the next call for it.
    static u8* ranOnText(u8* block)
        {
        Array* a = ParDevice.ranOn(block);
        String* s = new String();
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            if (i > (u32)0)
                s.appendCString(", ");
            s.append((String*)a.get(i));
            }
        if (_ranText == (Map*)0)
            _ranText = new Map();
        _ranText.set((Hashable*)String.withCString(block), (Object*)s);
        return s.cString();
        }

    // Whether a block's kernel source is the marker par-check leaves on an
    // auto block it demoted: `// xcpar serial`. Such a block runs on one
    // thread (Par.run) and never on a GPU.
    static bool serialOnly(u8* src)
        {
        if (src == (u8*)0)
            return false;
        u8* m = "// xcpar serial";
        u32 i = (u32)0;
        while (m[i] != (u8)0 && src[i] == m[i])
            i = i + (u32)1;
        return m[i] == (u8)0;
        }

    // The checks par-check left the run (guard= words on the header line):
    // the block writes and reads one array at offsets that differ by a
    // captured integer, `a[i + off] = f(a[i])`, which no static test can
    // settle. Each word is <offset>:<bytes>:<m>:<d0>:<k> — the integer v at
    // <offset> in the block's object — and two items meet iff k*(i1 - i2)
    // == d, d = d0 + m*v, for items of [lo, hi). False when they can: the
    // block then runs serially, as its source reads.
    // A captured integer of the block: `bytes` wide at `off` in its object,
    // read signed (0 when there is none).
    static i64 guardValue(u8* obj, i64 off, i64 bytes)
        {
        if (off < (i64)0)
            return (i64)0;
        u8* p = obj + off;
        if (bytes == (i64)1) return (i64)*(i8*)p;
        if (bytes == (i64)2) return (i64)*(i16*)p;
        if (bytes == (i64)4) return (i64)*(i32*)p;
        return *(i64*)p;
        }

    // guardx=<kw>:<cw>:<offw>:<bytesw>:<mw>:<kr>:<cr>:<offr>:<bytesr>:<mr>: a
    // write at kw*i + cw + mw*vw and a read at kr*i + cr + mr*vr meet in no two
    // items of [lo, hi) when the two ranges of elements are disjoint, or, with
    // one stride k, when d (the write's offset less the read's) is 0, not a
    // multiple of k, or at least |k| times the items apart. A side with a
    // second captured integer has it after both:
    // :<offw2>:<bytesw2>:<mw2>:<offr2>:<bytesr2>:<mr2> (offset -1 for none).
    static bool intervalHolds(u8* obj, i64* f, i64 lo, i64 hi)
        {
        i64 ow = f[1] + f[4] * ParDevice.guardValue(obj, f[2], f[3]) + f[12] * ParDevice.guardValue(obj, f[10], f[11]);
        i64 orr = f[6] + f[9] * ParDevice.guardValue(obj, f[7], f[8]) + f[15] * ParDevice.guardValue(obj, f[13], f[14]);
        i64 w0 = f[0] * lo + ow;
        i64 w1 = f[0] * (hi - (i64)1) + ow;
        i64 r0 = f[5] * lo + orr;
        i64 r1 = f[5] * (hi - (i64)1) + orr;
        i64 wmin = w0 < w1 ? w0 : w1;
        i64 wmax = w0 < w1 ? w1 : w0;
        i64 rmin = r0 < r1 ? r0 : r1;
        i64 rmax = r0 < r1 ? r1 : r0;
        if (wmax < rmin || rmax < wmin)
            return true;
        if (f[0] != f[5] || f[0] == (i64)0)
            return false;
        i64 d = ow - orr;
        i64 kk = f[0] < (i64)0 ? (i64)0 - f[0] : f[0];
        i64 ad = d < (i64)0 ? (i64)0 - d : d;
        return d == (i64)0 || d % kk != (i64)0 || ad >= kk * (hi - lo);
        }

    // The guard words of a block's header line, into its head (Par.headOf).
    static void parseGuards(ParHead* h, u8* src)
        {
        h.checks = !(src == (u8*)0 || src[0] != (u8)'/');
        if (!h.checks)
            return;
        u8* gh = "guardhi=";
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            {
            u32 k = (u32)0;
            while (gh[k] != (u8)0 && src[at + k] == gh[k])
                k = k + (u32)1;
            if (gh[k] != (u8)0 || (at > (u32)0 && src[at - (u32)1] != (u8)' '))
                continue;
            i64 v = (i64)0;
            for (u32 q = at + k; src[q] >= (u8)'0' && src[q] <= (u8)'9'; q = q + (u32)1)
                v = v * (i64)10 + (i64)(src[q] - (u8)'0');
            // A bound of 0 holds for no run: the word still marks one.
            h.rowsHi = v > (i64)0 ? v : (i64)-1;
            }
        u8* gx = "guardx=";
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            {
            u32 k = (u32)0;
            while (gx[k] != (u8)0 && src[at + k] == gx[k])
                k = k + (u32)1;
            if (gx[k] != (u8)0 || (at > (u32)0 && src[at - (u32)1] != (u8)' '))
                continue;
            if (h.ngx >= (u32)PAR_HEAD_GUARDXS)
                {
                h.guardMore = true;
                continue;
                }
            u32 q = at + k;
            i64* f = &h.gx[h.ngx * (u32)16];
            f[10] = (i64)-1; f[11] = (i64)0; f[12] = (i64)0;
            f[13] = (i64)-1; f[14] = (i64)0; f[15] = (i64)0;
            bool more = true;
            for (u32 n = (u32)0; n < (u32)16 && (n < (u32)10 || more); n = n + (u32)1)
                {
                bool neg = src[q] == (u8)'-';
                if (neg) q = q + (u32)1;
                i64 v = (i64)0;
                while (src[q] >= (u8)'0' && src[q] <= (u8)'9')
                    {
                    v = v * (i64)10 + (i64)(src[q] - (u8)'0');
                    q = q + (u32)1;
                    }
                f[n] = neg ? (i64)0 - v : v;
                more = src[q] == (u8)':';
                if (more) q = q + (u32)1;
                }
            h.ngx = h.ngx + (u32)1;
            }
        u8* g = "guard=";
        u32 at = (u32)0;
        while (src[at] != (u8)0 && src[at] != (u8)10)
            {
            u32 k = (u32)0;
            while (g[k] != (u8)0 && src[at + k] == g[k])
                k = k + (u32)1;
            if (g[k] != (u8)0 || (at > (u32)0 && src[at - (u32)1] != (u8)' '))
                {
                at = at + (u32)1;
                continue;
                }
            at = at + k;
            i64 f[5];
            for (u32 q = (u32)0; q < (u32)5; q = q + (u32)1)
                {
                bool neg = src[at] == (u8)'-';
                if (neg) at = at + (u32)1;
                i64 v = (i64)0;
                while (src[at] >= (u8)'0' && src[at] <= (u8)'9')
                    {
                    v = v * (i64)10 + (i64)(src[at] - (u8)'0');
                    at = at + (u32)1;
                    }
                f[q] = neg ? (i64)0 - v : v;
                if (src[at] == (u8)':') at = at + (u32)1;
                }
            if (h.ng >= (u32)PAR_HEAD_GUARDS)
                {
                h.guardMore = true;
                continue;
                }
            for (u32 q = (u32)0; q < (u32)5; q = q + (u32)1)
                h.g[h.ng * (u32)5 + q] = f[q];
            h.ng = h.ng + (u32)1;
            }
        }

    static bool guardsHold(ParChunk* proto, ParHead* h, i64 lo, i64 hi)
        {
        if (!h.checks)
            return true;
        if (h.guardMore)
            return false;
        if (h.rowsHi != (i64)0 && hi > h.rowsHi)
            return false;
        u8* obj = proto.objBytes();
        for (u32 w = (u32)0; w < h.ngx; w = w + (u32)1)
            if (!ParDevice.intervalHolds(obj, &h.gx[w * (u32)16], lo, hi))
                return false;
        for (u32 w = (u32)0; w < h.ng; w = w + (u32)1)
            {
            i64* f = &h.g[w * (u32)5];
            i64 v = (i64)0;
            u8* p = obj + f[0];
            if (f[1] == (i64)1) v = (i64)*(i8*)p;
            else if (f[1] == (i64)2) v = (i64)*(i16*)p;
            else if (f[1] == (i64)4) v = (i64)*(i32*)p;
            else v = *(i64*)p;
            // An unsigned capture wider than its sign bit reads negative
            // here; its true value is larger still, so |d| only grows.
            i64 d = f[3] + f[2] * v;
            i64 kk = f[4] < (i64)0 ? (i64)0 - f[4] : f[4];
            i64 ad = d < (i64)0 ? (i64)0 - d : d;
            if (d != (i64)0 && kk != (i64)0 && d % kk == (i64)0 && ad < kk * (hi - lo))
                return false;
            }
        return true;
        }

    // Two captured arrays of the block that are one block of memory, or
    // overlap, with one of them written: the compiler's dependence check
    // (§4) holds for a buffer against ITSELF, but two pointers it sees as
    // two buffers may be one — `u32* b = a;` — and then an item's write is
    // another item's read. No static test can rule it out, so the run is
    // checked: such a block runs serially, as its source reads.
    // Whether a block's source holds a GPU form: not empty, and not the
    // header alone a block with none carries (`// xcpar cpu buf=…`), which
    // is there only so bufferOverlap can check its arrays.
    // How many times ` <word>` appears on a block source's header line.
    static u32 countWord(u8* src, u8* word)
        {
        u32 n = (u32)0;
        if (src == (u8*)0)
            return n;
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            {
            if (at == (u32)0 || src[at - (u32)1] != (u8)' ')
                continue;
            u32 k = (u32)0;
            while (word[k] != (u8)0 && src[at + k] == word[k])
                k = k + (u32)1;
            if (word[k] == (u8)0)
                n = n + (u32)1;
            }
        return n;
        }

    static bool hasKernel(u8* src)
        {
        if (src == (u8*)0 || src[0] == (u8)0)
            return false;
        u8* m = "// xcpar cpu";
        for (u32 i = (u32)0; m[i] != (u8)0; i = i + (u32)1)
            if (src[i] != m[i])
                return true;
        return false;
        }

    // PAR_LEN_CHECKED_AT_CALL (-2), from an outlined block's generated
    // gpuLength for a capture: the block only reads through it, its heap
    // block's size is unknown, and the block's call site has compared the
    // bytes the loop reads through it, by range over the call's [lo, hi),
    // with every array the loop stores to (OptOutline's ppOverlapGuard), and
    // runs the loop as written where they meet. bufferOverlap takes it as
    // apart; to everything else it is no length (a device needs one).
    // Whether two of the block's arrays overlap over [lo, hi), one of them
    // written. An array's bytes are the elements its footprint
    // (fp=<array>:<k>:<lo>:<hi>: k * i + [lo, hi)) reaches over [lo, hi), else
    // those from its pointer to the end of its heap block where the runtime
    // knows the block (gpuLength). An array with neither cannot be bounded, and
    // counts as overlapping any other one written: a plain new array's
    // length is not known, and two pointers into one passed a loop's items
    // to threads that read what an earlier item had already overwritten
    // (#96). One array passed twice is apart where both footprints are one
    // element, the same one, at each item.
    // The words bufferOverlap and bufferAliased read, into the block's head
    // (Par.headOf), read as they always were: buf=<off>:<ivar>:<width>,
    // fp=, fpr= and tz=.
    static void parseBufs(ParHead* h, u8* src)
        {
        if (src == (u8*)0 || src[0] == (u8)0)
            return;
        u32 at = (u32)0;
        while (src[at] != (u8)0 && src[at] != (u8)10)
            {
            if (src[at] == (u8)'t' && src[at + (u32)1] == (u8)'z' && src[at + (u32)2] == (u8)'='
                && at > (u32)0 && src[at - (u32)1] == (u8)' ' && h.ntz < (u32)16)
                {
                at = at + (u32)3;
                h.tzId[h.ntz] = num(src, &at);
                h.ntz = h.ntz + (u32)1;
                continue;
                }
            if (src[at] == (u8)'b' && src[at + (u32)1] == (u8)'u' && src[at + (u32)3] == (u8)'=' && h.nbuf < (u32)16)
                {
                at = at + (u32)4;
                h.bufOff[h.nbuf] = num(src, &at);
                at = at + (u32)1;
                h.bufIvar[h.nbuf] = num(src, &at);
                at = at + (u32)1;
                h.bufW[h.nbuf] = num(src, &at);
                h.nbuf = h.nbuf + (u32)1;
                continue;
                }
            if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'r' && src[at + (u32)3] == (u8)'='
                && at > (u32)0 && src[at - (u32)1] == (u8)' ' && h.nfr < (u32)16)
                {
                at = at + (u32)4;
                h.frId[h.nfr] = num(src, &at);
                at = at + (u32)1;
                h.frWo[h.nfr] = num(src, &at);
                at = at + (u32)1;
                h.frKo[h.nfr] = num(src, &at);
                h.nfr = h.nfr + (u32)1;
                continue;
                }
            // fpcap=<buffer>:<offset>:<width> (#1445): the field bounding every
            // access to that buffer; the buf= words came first.
            if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'c' && src[at + (u32)3] == (u8)'a'
                && src[at + (u32)4] == (u8)'p' && src[at + (u32)5] == (u8)'=' && at > (u32)0 && src[at - (u32)1] == (u8)' ')
                {
                at = at + (u32)6;
                i64 which = num(src, &at);
                at = at + (u32)1;
                i64 off = num(src, &at);
                at = at + (u32)1;
                i64 w = num(src, &at);
                for (u32 q = (u32)0; q < h.nbuf; q = q + (u32)1)
                    if (h.bufIvar[q] == which)
                        {
                        h.capOff[q] = off;
                        h.capW[q] = w;
                        }
                continue;
                }
            // fp=, not gfp= (a global's): the word starts after a space.
            if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'='
                && at > (u32)0 && src[at - (u32)1] == (u8)' ' && h.nfp < (u32)16)
                {
                at = at + (u32)3;
                h.fpId[h.nfp] = num(src, &at);
                at = at + (u32)1;
                h.fpK[h.nfp] = snum(src, &at);
                at = at + (u32)1;
                h.fpLo[h.nfp] = snum(src, &at);
                at = at + (u32)1;
                h.fpHi[h.nfp] = snum(src, &at);
                h.nfp = h.nfp + (u32)1;
                continue;
                }
            at = at + (u32)1;
            }
        for (u32 b = (u32)0; b < h.nbuf; b = b + (u32)1)
            {
            h.bufFp[b] = (i64)-1;
            for (u32 q = (u32)0; q < h.nfp; q = q + (u32)1)
                if (h.fpId[q] == h.bufIvar[b])
                    h.bufFp[b] = (i64)q;
            }
        }

    static bool bufferOverlap(ParChunk* proto, ParHead* h, i64 lo, i64 hi)
        {
        u32 nbuf = h.nbuf;
        if (nbuf < (u32)2)
            return false;
        u8* obj = proto.objBytes();
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            for (u32 j = i + (u32)1; j < nbuf; j = j + (u32)1)
                {
                pointer pi = ParDevice.bufPtr(obj, h, i);
                pointer pj = ParDevice.bufPtr(obj, h, j);
                if (pi == (pointer)0 || pj == (pointer)0)
                    continue;
                if (ParDevice.bufReadsOnly(proto, h, i) && ParDevice.bufReadsOnly(proto, h, j))
                    continue;
                // An array the block's call site has already compared by
                // range with every stored one: apart (PAR_LEN_CHECKED_AT_CALL).
                i64 li = ParDevice.bufLength(proto, h, i);
                i64 lj = ParDevice.bufLength(proto, h, j);
                if (li == (i64)PAR_LEN_CHECKED_AT_CALL || lj == (i64)PAR_LEN_CHECKED_AT_CALL)
                    continue;
                // Two tensors' storages: the call site's guard ordered them.
                bool tzi = false;
                bool tzj = false;
                for (u32 q = (u32)0; q < h.ntz; q = q + (u32)1)
                    {
                    if (h.tzId[q] == h.bufIvar[i])
                        tzi = true;
                    if (h.tzId[q] == h.bufIvar[j])
                        tzj = true;
                    }
                if (tzi && tzj)
                    continue;
                // One array, each item touching its own element in both.
                i64 fi = h.bufFp[i];
                i64 fj = h.bufFp[j];
                if (pi == pj && h.bufW[i] == h.bufW[j] && fi >= (i64)0 && fj >= (i64)0)
                    {
                    u32 p = (u32)fi;
                    u32 q = (u32)fj;
                    if (h.fpK[p] != (i64)0 && h.fpK[p] == h.fpK[q] && h.fpLo[p] == h.fpLo[q] && h.fpHi[p] == h.fpHi[q]
                        && h.fpHi[p] == h.fpLo[p] + (i64)1)
                        continue;
                    }
                u64 i0 = (u64)0;
                u64 i1 = (u64)0;
                u64 j0 = (u64)0;
                u64 j1 = (u64)0;
                bool bi = ParDevice.bufSpan(obj, h, i, pi, li, fi, lo, hi, &i0, &i1);
                bool bj = ParDevice.bufSpan(obj, h, j, pj, lj, fj, lo, hi, &j0, &j1);
                if (!bi || !bj)
                    return true;
                if (i0 < j1 && j0 < i1)
                    return true;
                }
        return false;
        }

    // bufferOverlap's view of captured array b: its pointer (the field at
    // its offset, through an integer address: the block's bytes are one
    // object, and a checked build, which runs this guard for a block that
    // stays on the CPU, read `obj + off` as subscript off of a one-element
    // array and stopped the program), whether the block only reads it, and
    // its length where it has no footprint.
    static pointer bufPtr(u8* obj, ParHead* h, u32 b)
        {
        return *(pointer*)((pointer)((u64)obj + (u64)h.bufOff[b]));
        }

    static bool bufReadsOnly(ParChunk* proto, ParHead* h, u32 b)
        {
        if (h.bufRo[b] == (u8)0)
            h.bufRo[b] = proto.gpuReadsOnly((i32)h.bufIvar[b]) ? (u8)1 : (u8)2;
        return h.bufRo[b] == (u8)1;
        }

    static i64 bufLength(ParChunk* proto, ParHead* h, u32 b)
        {
        if (h.bufAtCall[b] == (u8)1)
            return (i64)PAR_LEN_CHECKED_AT_CALL;
        if (h.bufAtCall[b] == (u8)2 && h.bufFp[b] >= (i64)0)
            return (i64)-1;      // not wanted: the footprint bounds it
        i64 len = proto.gpuLength((i32)h.bufIvar[b]);
        h.bufAtCall[b] = len == (i64)PAR_LEN_CHECKED_AT_CALL ? (u8)1 : (u8)2;
        return len;
        }

    // The bytes [*a0, *a1) captured array b touches over [lo, hi): the
    // elements its footprint reaches, else those from its pointer to the
    // end of its heap block (len), else whole rows of a grid (fpr=, rows
    // lo / W to (hi - 1) / W). False when none of them bounds it.
    // The bound an fpcap= word names (#1445): the field at off, w bytes wide,
    // of the block's object, as a count of elements; -1 for none.
    static i64 capOf(u8* obj, i64 off, i64 w)
        {
        if (obj == (u8*)0 || off < (i64)0)
            return (i64)0 - (i64)1;
        if (w == (i64)4)
            return (i64)*(u32*)((pointer)((u64)obj + (u64)off));
        if (w == (i64)8)
            {
            i64 v = *(i64*)((pointer)((u64)obj + (u64)off));
            return v >= (i64)0 ? v : (i64)0 - (i64)1;
            }
        if (w == (i64)2)
            return (i64)*(u16*)((pointer)((u64)obj + (u64)off));
        return (i64)0 - (i64)1;
        }

    static bool bufSpan(u8* obj, ParHead* h, u32 b, pointer ptr, i64 len, i64 fp, i64 lo, i64 hi, u64* a0, u64* a1)
        {
        i64 wid = h.bufW[b];
        if (fp >= (i64)0 && hi > lo)
            {
            u32 q = (u32)fp;
            i64 e0 = h.fpK[q] * lo;
            i64 e1 = h.fpK[q] * (hi - (i64)1);
            if (e1 < e0)
                {
                i64 t = e0;
                e0 = e1;
                e1 = t;
                }
            *a0 = (u64)((i64)(u64)ptr + (e0 + h.fpLo[q]) * wid);
            *a1 = (u64)((i64)(u64)ptr + (e1 + h.fpHi[q]) * wid);
            // Behind `index < bound` (fpcap=, #1445): nothing at or past it.
            i64 cap = ParDevice.capOf(obj, h.capOff[b], h.capW[b]);
            if (cap >= (i64)0 && (u64)((i64)(u64)ptr + cap * wid) < *a1)
                *a1 = (u64)((i64)(u64)ptr + cap * wid);
            return true;
            }
        if (len > (i64)0)
            {
            *a0 = (u64)ptr;
            *a1 = (u64)ptr + (u64)len;
            return true;
            }
        bool bounded = false;
        for (u32 q = (u32)0; q < h.nfr && hi > lo; q = q + (u32)1)
            {
            i64 w = (i64)*(u32*)((pointer)((u64)obj + (u64)h.frWo[q]));
            i64 k = (i64)*(u32*)((pointer)((u64)obj + (u64)h.frKo[q]));
            if (h.frId[q] == h.bufIvar[b] && w > (i64)0)
                {
                i64 r0 = lo / w;
                i64 r1 = (hi - (i64)1) / w;
                *a0 = (u64)((i64)(u64)ptr + r0 * k * wid);
                *a1 = (u64)((i64)(u64)ptr + (r1 + (i64)1) * k * wid);
                bounded = true;
                }
            }
        return bounded;
        }

    // Whether two of the block's arrays are one pointer, one of them written:
    // bufferOverlap lets such a pair run as a block where each item touches
    // its own element in both, which holds for the CPU's threads. A GPU binds
    // each array as a buffer of its own, so an item that writes an element
    // through one and then reads it through the other reads the value from
    // before the run (#264).
    static bool bufferAliased(ParChunk* proto, ParHead* h)
        {
        u8* obj = proto.objBytes();
        pointer ptr[16];
        bool ro[16];
        u32 nbuf = h.nbuf;
        for (u32 b = (u32)0; b < nbuf; b = b + (u32)1)
            {
            ptr[b] = ParDevice.bufPtr(obj, h, b);
            ro[b] = ParDevice.bufReadsOnly(proto, h, b);
            }
        for (u32 i = (u32)0; i < nbuf; i = i + (u32)1)
            for (u32 j = i + (u32)1; j < nbuf; j = j + (u32)1)
                if (ptr[i] != (pointer)0 && ptr[i] == ptr[j] && !(ro[i] && ro[j]))
                    return true;
        return false;
        }

    // Whether two of the layout's device buffers (an array's bytes from its
    // pointer, a global's whole) cover common memory, one of them written. A
    // GPU copies each in and back on its own, so the second copy back puts
    // the bytes from before the run over what the kernel wrote through the
    // first, and a buffer read sees none of another's writes (#325: arrays
    // inside a program's own pool; an array inside a global the block also
    // uses).
    static bool deviceOverlap(ParChunk* proto, ParLayout* l)
        {
        u8* obj = proto.objBytes();
        u64 a0s[32];
        u64 a1s[32];
        bool ro[32];
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            u64 p = (u64)*(pointer*)((pointer)((u64)obj + (u64)l.bufOff[i]));
            a0s[n] = p;
            a1s[n] = p + (u64)l.bufLen[i];
            ro[n] = l.bufIn[i] != (i64)0;
            n = n + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            u64 p = (u64)l.globPtr[i];
            a0s[n] = p;
            a1s[n] = p + (u64)l.globLen[i];
            ro[n] = l.globIn[i] != (i64)0;
            n = n + (u32)1;
            }
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            for (u32 j = i + (u32)1; j < n; j = j + (u32)1)
                {
                if (a0s[i] == (u64)0 || a0s[j] == (u64)0 || (ro[i] && ro[j]))
                    continue;
                if (a0s[i] < a1s[j] && a0s[j] < a1s[i])
                    return true;
                }
        return false;
        }

    static ParLayout* layout(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        return layoutOver(proto, src, lo, hi, lo, hi);
        }

    // A tile worker's layout over [0, n) of the run laid out as `run`, its
    // whole= lengths from the run's own range.
    static ParLayout* workerLayout(ParChunk* proto, u8* src, ParLayout* run)
        {
        return layoutOver(proto, src, (i64)0, run.n, run.runLo, run.runHi);
        }

    // The layout over [lo, hi) of a run over [rlo, rhi).
    static ParLayout* layoutOver(ParChunk* proto, u8* src, i64 lo, i64 hi, i64 rlo, i64 rhi)
        {
        ParLayout* l = new ParLayout();
        l.runLo = rlo;
        l.runHi = rhi;
        u8 gname[128];
        u32 at = (u32)0;
        while (src[at] != (u8)0 && src[at] != (u8)10)
            {
            if (src[at] == (u8)'s' && src[at + (u32)1] == (u8)'i' && src[at + (u32)4] == (u8)'=')
                {
                at = at + (u32)5;
                l.size = num(src, &at);
                continue;
                }
            if (src[at] == (u8)'b' && src[at + (u32)1] == (u8)'u' && src[at + (u32)3] == (u8)'=' &&
                l.nbuf < (u32)16)
                {
                at = at + (u32)4;
                u32 k = l.nbuf;
                l.bufOff[k] = num(src, &at);
                at = at + (u32)1;
                i64 ivar = num(src, &at);
                at = at + (u32)1;
                l.bufElem[k] = num(src, &at);
                l.bufIvar[k] = ivar;
                l.bufLen[k] = proto.gpuLength((i32)ivar);
                l.bufIn[k] = proto.gpuReadsOnly((i32)ivar) ? (i64)1 : (i64)0;
                // A length of 0 or less is decided after the header is read
                // (a whole= word may give it).
                l.bufOut[k] = (i64)0;
                l.nbuf = k + (u32)1;
                continue;
                }
            // whole=<k>: every iteration touches captured array k across its
            // footprint (fp=), and the loop leaves only from its header.
            if (src[at] == (u8)'w' && src[at + (u32)1] == (u8)'h' && src[at + (u32)2] == (u8)'o' && src[at + (u32)3] == (u8)'l'
                && src[at + (u32)4] == (u8)'e' && src[at + (u32)5] == (u8)'=')
                {
                at = at + (u32)6;
                i64 which = num(src, &at);
                for (u32 q = (u32)0; q < l.nbuf; q = q + (u32)1)
                    if (l.bufIvar[q] == which)
                        l.bufWhole[q] = (i64)1;
                continue;
                }
            if (src[at] == (u8)'g' && src[at + (u32)1] == (u8)'l' && src[at + (u32)4] == (u8)'=' &&
                l.nglob < (u32)16)
                {
                // glob=<name>:<elem-bytes>: the block knows where it lives.
                at = at + (u32)5;
                u32 n = (u32)0;
                while (src[at] != (u8)':' && src[at] != (u8)0 && n < (u32)127)
                    {
                    gname[n] = src[at];
                    n = n + (u32)1;
                    at = at + (u32)1;
                    }
                gname[n] = (u8)0;
                at = at + (u32)1;
                i64 elem = num(src, &at);
                u32 k = l.nglob;
                l.globElem[k] = elem;
                for (u32 q = (u32)0; q <= n && q < (u32)64; q = q + (u32)1)
                    l.globName[k * (u32)64 + q] = gname[q];
                l.globPtr[k] = proto.gpuGlobal(&gname[0]);
                l.globLen[k] = proto.gpuGlobalBytes(&gname[0]);
                if (l.globPtr[k] == (pointer)0 || l.globLen[k] <= (i64)0)
                    {
                    cpu("it uses a global the block cannot locate");
                    return (ParLayout*)0;
                    }
                // Only when this run's range is the whole array: the body
                // writes element i for each i in it, and nothing else.
                l.globOut[k] = (i64)0;
                l.globIn[k] = proto.gpuReadsOnlyGlobal(&gname[0]) ? (i64)1 : (i64)0;
                l.globAll[k] = proto.gpuWritesAll(&gname[0]) ? (i64)1 : (i64)0;
                if (proto.gpuWritesAll(&gname[0]) && lo == (i64)0 && (hi - lo) * elem >= l.globLen[k])
                    l.globOut[k] = (i64)1;
                l.nglob = k + (u32)1;
                continue;
                }
            // fpr=<buffer>:<woff>:<koff>: captured array <buffer>'s footprint
            // is whole rows of a grid (#776), the grid's width and the row's
            // length read from the block's object at those offsets.
            if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'r' && src[at + (u32)3] == (u8)'=')
                {
                at = at + (u32)4;
                i64 which = num(src, &at);
                at = at + (u32)1;
                i64 wo = num(src, &at);
                at = at + (u32)1;
                i64 ko = num(src, &at);
                u8* ob = proto.objBytes();
                for (u32 q = (u32)0; q < l.nbuf; q = q + (u32)1)
                    if (l.bufIvar[q] == which)
                        {
                        l.bufFrW[q] = (i64)*(u32*)((pointer)((u64)ob + (u64)wo));
                        l.bufFrK[q] = (i64)*(u32*)((pointer)((u64)ob + (u64)ko));
                        }
                continue;
                }
            // fpcap=<buffer>:<offset>:<width>: the field bounding every access
            // to it (#1445).
            if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'c' && src[at + (u32)3] == (u8)'a'
                && src[at + (u32)4] == (u8)'p' && src[at + (u32)5] == (u8)'=')
                {
                at = at + (u32)6;
                i64 which = num(src, &at);
                at = at + (u32)1;
                i64 off = num(src, &at);
                at = at + (u32)1;
                i64 w = num(src, &at);
                for (u32 q = (u32)0; q < l.nbuf; q = q + (u32)1)
                    if (l.bufIvar[q] == which)
                        {
                        l.bufCapOff[q] = off;
                        l.bufCapW[q] = w;
                        }
                continue;
                }
            // fp=<buffer>:<k>:<lo>:<hi>: captured array <buffer>'s footprint.
            if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'=')
                {
                at = at + (u32)3;
                i64 which = num(src, &at);
                at = at + (u32)1;
                i64 fk = snum(src, &at);
                at = at + (u32)1;
                i64 fLo = snum(src, &at);
                at = at + (u32)1;
                i64 fHi = snum(src, &at);
                // The header lists buf= words first, in ivar order, so the
                // buffer with that ivar index is found among them.
                for (u32 q = (u32)0; q < l.nbuf; q = q + (u32)1)
                    if (l.bufIvar[q] == which)
                        {
                        l.bufFp[q] = (i64)1;
                        l.bufFpK[q] = fk;
                        l.bufFpLo[q] = fLo;
                        l.bufFpHi[q] = fHi;
                        }
                continue;
                }
            // gfp=<name>:<k>:<lo>:<hi>: global <name>'s footprint.
            if (src[at] == (u8)'g' && src[at + (u32)1] == (u8)'f' && src[at + (u32)2] == (u8)'p' && src[at + (u32)3] == (u8)'=')
                {
                at = at + (u32)4;
                u32 n = (u32)0;
                while (src[at] != (u8)':' && src[at] != (u8)0 && n < (u32)127)
                    {
                    gname[n] = src[at];
                    n = n + (u32)1;
                    at = at + (u32)1;
                    }
                gname[n] = (u8)0;
                at = at + (u32)1;
                i64 fk = snum(src, &at);
                at = at + (u32)1;
                i64 fLo = snum(src, &at);
                at = at + (u32)1;
                i64 fHi = snum(src, &at);
                for (u32 q = (u32)0; q < l.nglob; q = q + (u32)1)
                    if (parSameName(&l.globName[q * (u32)64], &gname[0]))
                        {
                        l.globFp[q] = (i64)1;
                        l.globFpK[q] = fk;
                        l.globFpLo[q] = fLo;
                        l.globFpHi[q] = fHi;
                        }
                continue;
                }
            // byval: the object and range are the launch's parameters.
            if (src[at] == (u8)'b' && src[at + (u32)1] == (u8)'y' && src[at + (u32)2] == (u8)'v' &&
                src[at + (u32)3] == (u8)'a' && src[at + (u32)4] == (u8)'l')
                {
                l.byval = (i64)1;
                at = at + (u32)5;
                continue;
                }
            // dz=<file>: the last buffer is the divide-by-zero flag word.
            if (src[at] == (u8)'d' && src[at + (u32)1] == (u8)'z' && src[at + (u32)2] == (u8)'=')
                {
                l.dz = (i64)1;
                at = at + (u32)3;
                l.dzName = &src[at];
                u32 st = at;
                while (src[at] != (u8)0 && src[at] != (u8)' ' && src[at] != (u8)'\n')
                    at = at + (u32)1;
                l.dzNameLen = (i64)(at - st);
                continue;
                }
            // dzc=<c0>.<c1>…: each divide-by-zero site's code, one flag word
            // a site (#1926).
            if (src[at] == (u8)'d' && src[at + (u32)1] == (u8)'z' && src[at + (u32)2] == (u8)'c' && src[at + (u32)3] == (u8)'=')
                {
                at = at + (u32)4;
                l.dzCodes = &src[at];
                u32 st = at;
                l.dzN = (i64)1;
                while (src[at] != (u8)0 && src[at] != (u8)' ' && src[at] != (u8)'\n')
                    {
                    if (src[at] == (u8)'.')
                        l.dzN = l.dzN + (i64)1;
                    at = at + (u32)1;
                    }
                l.dzCodesLen = (i64)(at - st);
                continue;
                }
            // devlast: and its last workgroup folds the workgroups' partials.
            if (src[at] == (u8)'d' && src[at + (u32)1] == (u8)'e' && src[at + (u32)2] == (u8)'v' &&
                src[at + (u32)3] == (u8)'l' && src[at + (u32)4] == (u8)'a' && src[at + (u32)5] == (u8)'s' &&
                src[at + (u32)6] == (u8)'t')
                {
                l.devlast = (i64)1;
                at = at + (u32)7;
                continue;
                }
            // tree: its reductions combine in the fixed order (#2118).
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'t' && src[at + (u32)2] == (u8)'r' &&
                src[at + (u32)3] == (u8)'e' && src[at + (u32)4] == (u8)'e' &&
                (src[at + (u32)5] == (u8)' ' || src[at + (u32)5] == (u8)'\n' || src[at + (u32)5] == (u8)0))
                {
                l.tree = (i64)1;
                at = at + (u32)5;
                continue;
                }
            // goff: its partial slots start at the span's fourth word (issue #12).
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'g' && src[at + (u32)2] == (u8)'o' &&
                src[at + (u32)3] == (u8)'f' && src[at + (u32)4] == (u8)'f')
                {
                l.goff = (i64)1;
                at = at + (u32)5;
                continue;
                }
            // devred: the kernel combines its reductions on the device (bug 645).
            if (src[at] == (u8)'d' && src[at + (u32)1] == (u8)'e' && src[at + (u32)2] == (u8)'v' &&
                src[at + (u32)3] == (u8)'r' && src[at + (u32)4] == (u8)'e' && src[at + (u32)5] == (u8)'d')
                {
                l.devred = (i64)1;
                at = at + (u32)6;
                continue;
                }
            if (src[at] == (u8)'r' && src[at + (u32)1] == (u8)'e' && src[at + (u32)3] == (u8)'=' &&
                l.nred < (u32)16)
                {
                at = at + (u32)4;
                u32 k = l.nred;
                l.redOff[k] = num(src, &at);
                at = at + (u32)1;
                l.redSize[k] = num(src, &at);
                l.redStride[k] = l.redSize[k];
                // A narrow partial in a 32-bit slot: its low bytes are the value.
                if (src[at] == (u8)':')
                    {
                    at = at + (u32)1;
                    l.redStride[k] = num(src, &at);
                    }
                l.nred = k + (u32)1;
                continue;
                }
            // arr=<off>:<bytes>:<tg>: an array reduction's array.
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'a' && src[at + (u32)2] == (u8)'r' && src[at + (u32)3] == (u8)'r'
                && src[at + (u32)4] == (u8)'=' && l.narr < (u32)16)
                {
                at = at + (u32)5;
                u32 k = l.narr;
                l.arrOff[k] = num(src, &at);
                at = at + (u32)1;
                l.arrLen[k] = num(src, &at);
                at = at + (u32)1;
                if (num(src, &at) != (i64)0)
                    l.arrTg = (i64)1;
                // A narrow array whose arrw= word came first.
                for (u32 q = (u32)0; q < l.npend; q = q + (u32)1)
                    if (l.pendOff[q] == l.arrOff[k])
                        {
                        l.arrW[k] = l.pendW[q];
                        l.arrS[k] = l.pendS[q];
                        }
                l.narr = k + (u32)1;
                continue;
                }
            // xgrid=<K>: the kernel walks the rows' elements, K to an item (#16).
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'x' && src[at + (u32)2] == (u8)'g' && src[at + (u32)3] == (u8)'r'
                && src[at + (u32)4] == (u8)'i' && src[at + (u32)5] == (u8)'d' && src[at + (u32)6] == (u8)'=')
                {
                at = at + (u32)7;
                l.xgrid = num(src, &at);
                continue;
                }
            // arrw=<off>:<bytes><s|u>: array reduction off (as arr=) has narrow
            // elements, and its kernel a 32-bit copy (#143 3f).
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'a' && src[at + (u32)2] == (u8)'r' && src[at + (u32)3] == (u8)'r'
                && src[at + (u32)4] == (u8)'w' && src[at + (u32)5] == (u8)'=')
                {
                at = at + (u32)6;
                i64 off = num(src, &at);
                at = at + (u32)1;
                i64 w = num(src, &at);
                bool sg = src[at] == (u8)'s';
                if (src[at] == (u8)'s' || src[at] == (u8)'u')
                    at = at + (u32)1;
                bool met = false;
                for (u32 q = (u32)0; q < l.narr; q = q + (u32)1)
                    if (l.arrOff[q] == off)
                        {
                        l.arrW[q] = w;
                        l.arrS[q] = sg;
                        met = true;
                        }
                if (!met && l.npend < (u32)16)
                    {
                    l.pendOff[l.npend] = off;
                    l.pendW[l.npend] = w;
                    l.pendS[l.npend] = sg;
                    l.npend = l.npend + (u32)1;
                    }
                continue;
                }
            // pairs=<p>: the kernel writes f4 elements, two to a byte.
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'a' && src[at + (u32)3] == (u8)'i'
                && src[at + (u32)4] == (u8)'r' && src[at + (u32)5] == (u8)'s' && src[at + (u32)6] == (u8)'=')
                {
                l.pairs = (i64)1;
                at = at + (u32)7;
                continue;
                }
            // ops=<n>: the per-item compute-op count (cost model).
            if (src[at] == (u8)'o' && src[at + (u32)1] == (u8)'p' && src[at + (u32)2] == (u8)'s' && src[at + (u32)3] == (u8)'=')
                {
                at = at + (u32)4;
                l.ops = num(src, &at);
                continue;
                }
            // merge=<n>,<n>…: the reductions a node may fold itself.
            if (src[at] == (u8)'m' && src[at + (u32)1] == (u8)'e' && src[at + (u32)2] == (u8)'r' && src[at + (u32)3] == (u8)'g'
                && src[at + (u32)4] == (u8)'e' && src[at + (u32)5] == (u8)'=')
                {
                at = at + (u32)6;
                while (true)
                    {
                    i64 k = num(src, &at);
                    if (k >= (i64)0 && k < (i64)32)
                        l.mergeMask = l.mergeMask | ((u32)1 << (u32)k);
                    if (src[at] != (u8)',')
                        break;
                    at = at + (u32)1;
                    }
                continue;
                }
            // loop: the item body has a nested loop (compute-heavy).
            if (src[at] == (u8)'l' && src[at + (u32)1] == (u8)'o' && src[at + (u32)2] == (u8)'o' && src[at + (u32)3] == (u8)'p')
                {
                l.hasLoop = (i64)1;
                at = at + (u32)4;
                continue;
                }
            at = at + (u32)1;
            }
        if (l.size <= (i64)0)
            {
            cpu("its GPU version has no header");
            return (ParLayout*)0;
            }
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            // With a footprint, the run reaches from element
            // min(k*lo, k*(hi-1)) + c0 to max(k*lo, k*(hi-1)) + c1
            // (exclusive), and the buffer is the bytes up to there. Memory
            // the runtime did not allocate (C's malloc) has no span: there
            // only where every iteration touches the array across its
            // footprint (whole=), so all of the bytes are the program's and
            // the copy in reads none past the array. A span (the rest of a
            // heap block, or of a global with pages of its own) is cut to the
            // footprint too: two arrays in one block each had the rest of the
            // block as their buffer, and the second one's copy back put the
            // bytes from before the run over what the kernel had written
            // through the first (#325). Not when the lowest is below the
            // pointer.
            if (l.bufFp[i] != (i64)0 && l.runHi > l.runLo)
                {
                i64 e0 = l.bufFpK[i] * l.runLo;
                i64 e1 = l.bufFpK[i] * (l.runHi - (i64)1);
                if (e1 < e0)
                    {
                    i64 t = e0;
                    e0 = e1;
                    e1 = t;
                    }
                i64 reach = (e1 + l.bufFpHi[i]) * l.bufElem[i];
                // Behind `index < bound` (fpcap=, #1445): no element at or
                // past bound is touched, so the footprint ends there, and a
                // buffer of no other known length is that long.
                i64 cap = ParDevice.capOf(proto.objBytes(), l.bufCapOff[i], l.bufCapW[i]);
                bool capped = cap >= (i64)0;
                if (capped && cap * l.bufElem[i] < reach)
                    reach = cap * l.bufElem[i];
                if (e0 + l.bufFpLo[i] >= (i64)0 && e1 + l.bufFpHi[i] > (i64)0 && reach > (i64)0
                    && ((l.bufLen[i] < (i64)0 && (l.bufWhole[i] != (i64)0 || capped)) || l.bufLen[i] > reach))
                    l.bufLen[i] = reach;
                }
            // Whole rows of a grid, walked whole by every item (whole=): an
            // array of no known length is the rows up to the run's last.
            if (l.bufFp[i] == (i64)0 && l.bufFrW[i] > (i64)0 && l.bufLen[i] < (i64)0 && l.bufWhole[i] != (i64)0
                && l.runHi > l.runLo && l.runLo >= (i64)0)
                l.bufLen[i] = ((l.runHi - (i64)1) / l.bufFrW[i] + (i64)1) * l.bufFrK[i] * l.bufElem[i];
            // No bytes is no size too: a device buffer of length 0 is no
            // buffer (Metal's is nil), and the kernel's writes to it were
            // lost while the run counted as the GPU's.
            if (l.bufLen[i] <= (i64)0)
                {
                cpu("it uses an array whose size is not known");
                return (ParLayout*)0;
                }
            // Only when this run's range is the whole array: the body
            // writes element i for each i in it, and nothing else.
            if (proto.gpuWritesAllOwn((i32)l.bufIvar[i]) && lo == (i64)0 && (hi - lo) * l.bufElem[i] >= l.bufLen[i])
                {
                l.bufOut[i] = (i64)1;
                if (ParDevice.reporting())
                    Log.info("par: %ld bytes written whole on the device, not sent", l.bufLen[i]);
                }
            }
        // A buffer shorter than the last element its footprint reaches over
        // [lo, hi): the kernel would read and write past the device's copy.
        // Only for a footprint that walks up (k >= 0), where a worker's
        // layout over [0, n) never reaches further than the run's own.
        for (u32 i = (u32)0; i < l.nbuf && hi > lo; i = i + (u32)1)
            {
            if (l.bufFp[i] == (i64)0 || l.bufFpK[i] < (i64)0)
                continue;
            i64 last = l.bufFpK[i] * (hi - (i64)1) + l.bufFpHi[i];
            // Behind `index < bound` (fpcap=, #1445): nothing past bound.
            i64 cap = ParDevice.capOf(proto.objBytes(), l.bufCapOff[i], l.bufCapW[i]);
            if (cap >= (i64)0 && cap < last)
                last = cap;
            if (last * l.bufElem[i] > l.bufLen[i])
                {
                cpu("it uses an array shorter than the elements the loop reaches");
                return (ParLayout*)0;
                }
            }
        if (deviceOverlap(proto, l))
            {
            cpu("two of its arrays share memory on the device and one is written");
            return (ParLayout*)0;
            }
        l.plan(lo, hi);
        if (reporting())
            {
            i64 bpi = bytesPerItem(l);
            Log.info("par: %s: cost ops=%ld loop=%ld bytes/item=%ld -> %s", ParDevice.shown(proto.parName()), l.ops, l.hasLoop, bpi,
                     computeBound(l) ? "compute-bound" : "bandwidth-bound");
            }
        return l;
        }

    // Bytes moved per work item, from the footprints (the coefficient of
    // `items` in a tile's transfer) — the denominator of arithmetic intensity.
    static i64 bytesPerItem(ParLayout* l)
        {
        i64 b = (i64)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            if (l.bufFp[i] != (i64)0)
                b = b + l.bufFpK[i] * l.bufElem[i] * (l.bufIn[i] != (i64)0 ? (i64)1 : (i64)2);
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            if (l.globFp[i] != (i64)0)
                b = b + l.globFpK[i] * l.globElem[i] *
                        (l.globIn[i] != (i64)0 || (l.globAll[i] != (i64)0 && l.globFpK[i] == (i64)1) ? (i64)1 : (i64)2);
        return b;
        }

    // The static classification (par-auto-parallelisation.md): a nested loop,
    // or no data to move, or high arithmetic intensity (>= 4 ops/byte) means
    // compute-bound — GPU-eligible and worth splitting; otherwise bandwidth-
    // bound, where a discrete GPU's transfer sinks it and the runtime keeps it
    // off that device. A block with no GPU header never reaches here.
    static bool computeBound(ParLayout* l)
        {
        if (l.hasLoop != (i64)0)
            return true;
        i64 bpi = bytesPerItem(l);
        if (bpi <= (i64)0)
            return true;
        return l.ops >= bpi * (i64)4;
        }
    }

// The receiver of the fault hook for resident blocks (#15): the runtime calls
// fetch(base, 0) on a host access to a parked block, and the access runs
// again when it answers 1.
// A device's pending run (#1322): finish waits for it and does what the end
// of its run did.
class ParDeferred
    {
    void finish(void)
        {
        }
    }

class ParDeferExit
    {
    void drain(void)
        {
        Par.warmCancel();
        ParDevice.deferDrain();
        if (gParAtExitGpu != (ParAtExit_t*)0)
            gParAtExitGpu();
        }
    }

// A device-only block's owner (#774): there is nothing to copy back, so a
// host access stops the program with a run-time error naming the device.
class ParExternalOwner : ParResidentOwner
    {
    bool fetchBack(u32 slot, pointer host, i64 bytes)
        {
        ParDevice.resUnlock();
        ParDevice.externalStop(host);
        return false;
        }
    }

class ParResidentFetch
    {
    i32 fetch(pointer base, i32 why)
        {
        return ParDevice.fetchResident(base, true) ? (i32)1 : (i32)0;
        }
    }
