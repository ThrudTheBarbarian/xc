// ParWorker.xc — a device that runs tiles of a `par` block: the interface the
// GPU runtimes and the CPU pool implement, and the tile record they share
// (par-tiles-and-devices.md step 3). A run of a block over [lo, hi) is cut
// into tiles (ParTiles.xc); each worker takes tiles while it has room, runs
// them its own way, and hands each back finished with its partials in a
// chunk copy, which the queue folds into the block in tile order whatever
// order the workers finish in.
#import "Par.xc"
#import "Sem.xc"
#import "Atomic.xc"
#import "Mutex.xc"

class ParTile : Object
    {
    i64 index;          // its place in the run: the fold order
    i64 lo;
    i64 hi;
    ParChunk* partial;  // the tile's reductions, a chunk copy, once finished
    Data* raw;          // or the partials as bytes, for a chunk that asks (rawPartials)
    bool done;
    // Handed back by a lost device that may have written part of it into
    // the program's own arrays (an imported `simd:` block): not run again.
    bool dirty;
    ParWorker* worker;  // who took it
    i64 usTaken;        // on a GPU worker: from take() to completion, the daemon's "kernel time" for a tile
    // Its sliced inputs' content hashes (ParWire.hash64), one per sliced
    // array then global, computed once by the first remote worker asked
    // and read by every remote's cache view (the daemon's slice cache).
    u64 sliceHash[32];
    u32 sliceCount;
    bool hashed;
    }

void _xt_exit(i32 code);

// A GPU was lost while its run was writing a program's array in place (an
// imported `simd:` block). What it wrote before the loss is unknown, and
// running the work again on the CPU is wrong for a body that reads what it
// writes, so the program stops with the device named.
void parLostInPlace(String* device)
    {
    Log.error("par: the GPU %s was lost while it was writing an array in place; the array's contents are unknown, so the program stops",
              device.cString());
    _xt_exit((i32)1);
    }

class ParWorker : Object
    {
    // For auto's hardware key: "cuda:<name>", "vulkan:<name>:…", "cpu".
    String* identity(void)
        {
        return String.withCString("");
        }
    // Whether this worker can run the block at all: its kernel form is
    // printed, compiles here, and the device has the features and memory the
    // block's resident set needs. Memoised by the worker per block.
    bool holds(ParChunk* proto, u8* src, ParLayout* l)
        {
        return false;
        }
    // A faster-API worker for the SAME physical device (a card reached by both
    // CUDA and Vulkan has one CUDA worker set here on the Vulkan one), or null.
    // The queue runs a device through one back end at a time and prefers the
    // faster one, so this worker stands aside for a block its peer can take.
    ParWorker* _preferredPeer;
    // Whether the queue should use this worker for THIS block: it can run the
    // block, and no preferred peer for the same device can (else the peer runs
    // the card). Per block — kernel availability does not change within a run.
    // So a block with no PTX, which a CUDA worker cannot take, still runs on
    // that card through its Vulkan worker instead of leaving it idle.
    bool forBlock(ParChunk* proto, u8* src, ParLayout* l)
        {
        if (!holds(proto, src, l))
            return false;
        if (_preferredPeer != (ParWorker*)0 && _preferredPeer.holds(proto, src, l))
            return false;
        return true;
        }
    // The peer this worker stands aside for on a block, or null: the report
    // says which it was, rather than that the block was declined.
    ParWorker* standsAsideFor(ParChunk* proto, u8* src, ParLayout* l)
        {
        if (_preferredPeer != (ParWorker*)0 && _preferredPeer.holds(proto, src, l) && holds(proto, src, l))
            return _preferredPeer;
        return (ParWorker*)0;
        }
    // A remote worker's sum of the daemon's time on this run's tiles (DONE's
    // KERNELUS), or -1 for a local one: the probe reads the link's share as
    // the pass's wall time less this.
    i64 kernelUs(void)
        {
        return (i64)-1;
        }
    // The time a remote worker would save on this tile because the daemon
    // holds its slices already (its cache): subtracted from the queue's
    // estimate, so a tile goes where its data is. 0 for a local worker.
    i64 cachedSaving(ParTile* t)
        {
        return (i64)0;
        }
    // The device's memory, bytes: what it has and what is free now; 0 for
    // either the worker cannot tell. A daemon puts the first worker's in its
    // greeting, so a program caps a tile's footprint per worker.
    void memory(u64* total, u64* free)
        {
        *total = (u64)0;
        *free = (u64)0;
        }
    // Whether the worker can take a tile RIGHT NOW: reachable, and not so
    // loaded that giving it work would lose time. A local device is always
    // ready; a remote one answers from a cached load/health probe. Re-asked
    // every dispatch round, so a worker drops out and rejoins as its load
    // moves (par-tiles-and-devices.md, dynamic worker eligibility) — the
    // networked case where a machine's load jumps then falls on a long job.
    bool ready(i64 now)
        {
        return true;
        }
    // Tiles the worker keeps in flight at once.
    u32 depth(void)
        {
        return (u32)1;
        }
    // The section of a block's kernel source this worker runs (its own
    // form: MSL, PTX, SPIR-V), or null when the source has none; the queue's
    // layout is read from the source's first section, and a worker lays the
    // block out again from its own, whose header may differ in what the
    // kernel form needs (by-value arguments, device-side reduction).
    u8* section(u8* src)
        {
        return src;
        }
    // The tile size this worker would choose for the block, in work items,
    // or 0 for no preference (the queue takes the smallest preference).
    i64 tileItems(ParLayout* l)
        {
        return (i64)0;
        }
    // Before a run: what the worker needs for tiles of `tile` items (device
    // slices, the block's whole buffers). False drops the worker from the run.
    bool prepare(ParChunk* proto, u8* src, ParLayout* l, i64 tile)
        {
        return true;
        }
    // After a run: release what prepare made.
    void finish(void)
        {
        }
    // The smallest tile that still fills the worker, in work items.
    i64 floor(void)
        {
        return (i64)1;
        }
    // Start a tile: its copies and launch, or its thread. False when the
    // worker cannot take it after all (the queue gives it to another).
    bool take(ParTile* t, ParChunk* proto, u8* src, ParLayout* l)
        {
        return false;
        }
    // The oldest tile this worker has finished, marked done with its
    // partials set, or 0 when none is finished yet.
    ParTile* poll(void)
        {
        return (ParTile*)0;
        }
    // From ANOTHER thread: block until tile t, taken and not yet polled, has
    // finished, without collecting it (poll still does). False where the
    // worker has no such wait; then nothing can wake a loop when its tiles
    // finish, and the loop keeps polling. The caller must not poll t before
    // this returns: the wait holds the tile's completion object.
    bool waitFor(ParTile* t)
        {
        return false;
        }
    // Whether waitFor works here.
    bool waits(void)
        {
        return false;
        }
    // A descriptor that becomes readable when a tile of this worker's has
    // finished (a remote worker's results link), or -1.
    i64 waitFd(void)
        {
        return (i64)-1;
        }
    // Wait for every tile in flight (poll until empty).
    void drain(void)
        {
        }
    // Tiles this worker took and will never finish (its connection died),
    // handed back once for the queue to give to another worker; null when
    // none. A local worker loses none.
    Array* lost(void)
        {
        return (Array*)0;
        }
    // Whether the worker is gone for good (a remote whose connection died):
    // the queue stops waiting on it.
    bool dead(void)
        {
        return false;
        }
    }

// One run of the direct CPU path, cut into more pieces than there are lanes
// and claimed piece by piece: a loop whose iterations cost unequal amounts
// (mandelbrot's rows inside the set) left most lanes idle when each took one
// equal part (4 lanes no faster than 2; 32 lanes 9.8x). Each piece has its own
// partial, piece 0's being the block itself, and they are merged in piece
// order whoever ran them, so a reduction folds the same way every run.
//
// The pieces are in one group a lane, the lane's equal part, and a lane runs
// its own group before it takes another's: a block run again (a benchmark's
// repetitions, a time step) finds its part where it left it, in its own
// core's cache. Claimed from one shared counter, a part moved to whichever
// lane came first, often on the other CCD, and a memory-bound saxpy over
// 128 MB ran 1.26x slower on 32 threads than with fixed parts (0.85).
class ParCpuJob : Object
    {
    i64 _lo;
    i64 _n;
    i32 _pieces;
    i32 _groups;        // one a lane
    i32 _pair;          // the parity pieces start on (Par.pairsOf), or -1
    Array* _parts;      // ParChunk@, one per piece
    Array* _next;       // Atomic@ a group: its next piece, from its first
    ParTrapSlot* _trap; // the lowest divide by zero its pieces met (#1923)

    i32 groupStart(i32 g)
        {
        return (i32)(((i64)_pieces * (i64)g) / (i64)_groups);
        }

    // Lane `me`'s group, then the others' from the next one round.
    void work(i32 me, ParTrapCtx* tc)
        {
        for (i32 d = (i32)0; d < _groups; d = d + (i32)1)
            {
            i32 g = (me + d) % _groups;
            Atomic* next = (Atomic*)_next.get((u32)g);
            i32 end = groupStart(g + (i32)1);
            while (true)
                {
                i32 i = next.increment() - (i32)1;
                if (i >= end)
                    break;
                ParChunk* c = (ParChunk*)_parts.get((u32)i);
                c.lo = Par.cutFor(c, _lo, _n, (i64)i, (i64)_pieces, _pair);
                c.hi = Par.cutFor(c, _lo, _n, (i64)(i + (i32)1), (i64)_pieces, _pair);
                if (tc != (ParTrapCtx*)0)
                    tc.lo = c.lo;
                c.cpuRun();
                }
            }
        }
    }

#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32)
// The CPU pool as a worker: a tile runs through Par.runCpu on a chunk copy,
// on a thread of its own, one tile in flight. It never refuses a block,
// which is what makes it the worker of last resort, and the second worker
// that proves the queue is not shaped like one GPU runtime.
// One of the CPU worker's threads: made once, it waits for a tile, runs the
// chunk over the tile's range on its own, and flags it done. The pool is not
// used: its fan-out and join per tile cost more than a small tile's work.
#if OS_linux
i32 sched_getaffinity(i32 pid, u64 size, u8* mask);
i32 sched_setaffinity(i32 pid, u64 size, u8* mask);
i32 sched_getcpu(void);
#endif
class ParCpuLane : Object
    {
    i32 _cpu;           // the CPU it is pinned to (Linux), or -1
    Thread* _thread;
    Sem* _go;
    Sem* _ready;        // posted once the lane has pinned itself, or tried to
    bool _pinFailed;    // sched_setaffinity refused the lane's CPU
    Atomic* _done;      // 1 once the tile's chunk has run
    bool _busy;         // the queue's side: a tile is in the lane
    bool _quit;
    ParChunk* _chunk;
    i64 _lo;
    i64 _hi;
    ParTile* _tile;
    ParCpuJob* _job;    // the direct path's pieces, claimed until none are left
    i32 _index;         // its group in a job: lane j of the pool is group j + 1

    void start(void)
        {
        _go = Sem.withCount((i32)0);
        _ready = Sem.withCount(0);
        _done = Atomic.withValue((i32)0);
        _thread = Thread.spawn(&self.loop);
        }
    void loop(void)
        {
#if OS_linux
        // Pinned, so two lanes never share a hardware thread: unpinned, Linux
        // now and then put two on one CPU of a 32-thread Zen 5 until its load
        // balancer moved one, and an even block's one piece a lane waited for
        // the slow one (md5 at 9.5 or 14 ms from run to run; pinned 9.5-9.9).
        if (_cpu >= (i32)0)
            {
            u8 mask[128];
            for (u32 i = (u32)0; i < (u32)128; i = i + (u32)1)
                mask[i] = (u8)0;
            mask[_cpu / (i32)8] = (u8)((u32)1 << (u32)(_cpu % (i32)8));
            _pinFailed = sched_setaffinity(0, 128, &mask[0]) != 0;
            }
#endif
        // The lanes are made only once every lane has its CPU: a lane the
        // direct path leaves idle (it has one lane more than it uses) might
        // otherwise not have run yet, still holding the whole set, when the
        // run was over.
        _ready.post();
        while (true)
            {
            _go.wait();
            if (_quit)
                return;
            if (_job != (ParCpuJob*)0)
                {
                ParTrapCtx* tc = ParTrap.enter(_job._trap, false, _done, (Object*)0);
                _job.work(_index, tc);
                ParTrap.leave(tc);
                }
            else
                {
                _chunk.lo = _lo;
                _chunk.hi = _hi;
                _chunk.cpuRun();
                }
            _done.store((i32)1);
            }
        }
    }

// The lanes, made once for the process and shared by the CPU worker and the
// direct CPU path (Par.runCpu): a thread spawned per run cost more than a
// small block's work.
// The direct path's pieces: this many a lane, none under this many items
// (a piece's own cost, a chunk copy and a merge, against its work).
#define PAR_CPU_PIECES 8
#define PAR_CPU_PIECE_MIN 256
// A block whose items may cost different amounts (a nested loop) takes pieces
// down to this many items: a triangular nest's last 256 items were one piece
// as heavy as a lane's whole share, and every lane waited for it (#16).
#define PAR_CPU_PIECE_MIN_UNEVEN 16
Array* gParLanes;
u32 gParLanesBusy;
Mutex* gParLanesLock;   // held by whoever runs on the lanes; a loser spawns
i32 gParLanesFirstCpu;  // the calling thread's CPU during a run when the lanes are pinned (home), else -1

#if XTC_PLUGIN_PLAIN
void _xtc_plugin_on_close(callback cb void(void));
class ParCloseHook : Object
    {
    void stop(void)
        {
        ParCpuLanes.stop();
        }
    }
#endif

class ParCpuLanes
    {
    // Whether a block's items all cost about the same: its kernel header
    // (`// xcpar size=…`, Metal's `// xcpar msl size=…`) is known and has no
    // `loop` word (a nested loop, whose trip count may differ from item to
    // item). A block with no GPU form (`// xcpar cpu`), or none at all, is
    // not known to be even.
    static bool evenItems(String* src)
        {
        if (src == (String*)0 || !src.hasPrefix(String.withCString("// xcpar ")))
            return false;
        u32 n = src.byteLength();
        bool sized = false;
        for (u32 i = (u32)0; i + (u32)5 <= n; i = i + (u32)1)
            {
            u8 c = src.byteAt(i);
            if (c == (u8)10)
                return sized;
            if (c == (u8)32 && src.byteAt(i + (u32)1) == (u8)115 && src.byteAt(i + (u32)2) == (u8)105
                && src.byteAt(i + (u32)3) == (u8)122 && src.byteAt(i + (u32)4) == (u8)101)
                sized = true;   // ` size=`
            if (c == (u8)32 && src.byteAt(i + (u32)1) == (u8)108 && src.byteAt(i + (u32)2) == (u8)111
                && src.byteAt(i + (u32)3) == (u8)111 && src.byteAt(i + (u32)4) == (u8)112
                && (i + (u32)5 == n || src.byteAt(i + (u32)5) == (u8)32 || src.byteAt(i + (u32)5) == (u8)10))
                return false;
            }
        return sized;
        }

    // The CPUs the lanes are pinned to: the process's allowed set (so
    // taskset and cgroups hold), or 0 to leave them unpinned: not Linux,
    // XC_PAR_PIN=0, or more lanes than allowed CPUs (pinning would stack
    // them).
    static Array* pinCpus(i32 lanes)
        {
#if OS_linux
        if (Platform.env(String.withCString("XC_PAR_PIN")).equals(String.withCString("0")))
            return (Array*)0;
        u8 mask[128];
        if (sched_getaffinity((i32)0, (u64)128, &mask[0]) != (i32)0)
            return (Array*)0;
        Array* cpus = new Array();
        for (u32 c = (u32)0; c < (u32)1024; c = c + (u32)1)
            if ((mask[c / (u32)8] & (u8)((u32)1 << (c % (u32)8))) != (u8)0)
                cpus.add((Object*)Number.with(c));
        if (cpus.count() < (u32)lanes)
            return (Array*)0;
        return cpus;
#else
        return (Array*)0;
#endif
        }

    // Where in the pinned CPUs the calling thread's own is: the one it runs
    // on as the lanes are made, which the scheduler chose for it. The lanes
    // take the CPUs after it, so several programs running blocks at once
    // each have their calling thread on a CPU of its own, not all on the
    // first of the set (#460).
    static u32 home(Array* cpus)
        {
#if OS_linux
        i32 now = sched_getcpu();
        for (u32 c = 0; now >= 0 && c < cpus.count(); c = c + 1)
            if (((Number*)cpus.get(c)).asU32() == (u32)now)
                return c;
#endif
        return 0;
        }

    static Mutex* lock(void)
        {
        if (gParLanesLock == (Mutex*)0)
            gParLanesLock = new Mutex();
        return gParLanesLock;
        }
#if XTC_PLUGIN_PLAIN
    static bool _closeHooked;
    static ParCloseHook* _closer;
    // A plain plugin: the host closes it with xcplugin1_close; the lanes stop
    // then (IPCPluginSide runs this hook once the last session has drained).
    static void hookClose(void)
        {
        if (_closeHooked)
            return;
        _closeHooked = true;
        ParCloseHook* h = new ParCloseHook();
        _closer = h;
        callback cb void(void) = &h.stop;
        _xtc_plugin_on_close(cb);
        }
    // Stop every lane and join it; the next run makes new lanes.
    static void stop(void)
        {
        if (gParLanes == (Array*)0)
            return;
        ParCpuLanes.lock().lock();
        Array* ls = gParLanes;
        gParLanes = (Array*)0;
        gParLanesFirstCpu = (i32)-1;
        for (u32 j = 0; j < ls.count(); j++)
            {
            ParCpuLane* lane = (ParCpuLane*)ls.get(j);
            lane._quit = true;
            lane._go.post();
            }
        ParCpuLanes.lock().unlock();
        for (u32 j = 0; j < ls.count(); j++)
            {
            ParCpuLane* lane = (ParCpuLane*)ls.get(j);
            lane._thread.join();
            }
        gParLanesBusy = (u32)0;
        }
#endif

    static Array* lanes(void)
        {
        if (gParLanes == (Array*)0)
            {
#if XTC_PLUGIN_PLAIN
            ParCpuLanes.hookClose();
#endif
            gParLanes = new Array();
            i32 n = Par.threads();
            Array* cpus = ParCpuLanes.pinCpus(n);
            u32 h = cpus == (Array*)0 ? 0 : ParCpuLanes.home(cpus);
            gParLanesFirstCpu = cpus == (Array*)0 ? -1 : (i32)((Number*)cpus.get(h)).asU32();
            for (i32 i = (i32)0; i < n; i = i + (i32)1)
                {
                ParCpuLane* lane = new ParCpuLane();
                // Lane i on the (i + 1)th allowed CPU after the calling
                // thread's own (home), which that thread, running piece 0,
                // has for each run.
                lane._cpu = cpus == (Array*)0 ? (i32)-1
                          : (i32)((Number*)cpus.get((h + (u32)i + 1) % cpus.count())).asU32();
                lane.start();
                gParLanes.add((Object*)lane);
                }
            for (u32 j = 0; j < gParLanes.count(); j = j + 1)
                {
                ParCpuLane* lane = (ParCpuLane*)gParLanes.get(j);
                lane._ready.wait();
                if (lane._pinFailed && ParDevice.reporting())
                    Log.info("par: lane %u could not be pinned to CPU %d; it runs on any allowed CPU", j, lane._cpu);
                }
            if (gParLanesFirstCpu >= 0 && ParDevice.reporting())
                Log.info("par: the calling thread on CPU %d, its %d lanes on the CPUs after it", gParLanesFirstCpu, n);
            }
        return gParLanes;
        }

    // The direct path: [lo, hi) split across the lanes, the calling thread
    // taking the first chunk on `proto` itself, the lanes' chunks merged in
    // order. False when the lanes are taken (a block inside a tile, or a
    // run on the queue): the caller spawns as before.
    static bool run(ParChunk* proto, i64 lo, i64 hi, i32 k)
        {
        if (gParLanesBusy > (u32)0 || !ParCpuLanes.lock().tryLock())
            return false;
        Array* ls = ParCpuLanes.lanes();
        if ((u32)k > ls.count() + (u32)1)
            k = (i32)(ls.count() + (u32)1);
        if (k <= (i32)1)
            {
            ParCpuLanes.lock().unlock();
            return false;
            }
        i64 n = hi - lo;
        // PAR_CPU_PIECES pieces a lane, none under PAR_CPU_PIECE_MIN items;
        // one a lane for an item body with no nested loop, whose items cost
        // the same (the pieces' setup is serial: 255 chunk copies on 32
        // lanes, 0.15 ms a run of a memory-bound saxpy).
        bool even = ParCpuLanes.evenItems(proto.gpuSource());
        i64 perLane = even ? (i64)1 : (i64)PAR_CPU_PIECES;
        i64 pieces = (i64)k * perLane;
        i64 pmin = even ? (i64)PAR_CPU_PIECE_MIN : (i64)PAR_CPU_PIECE_MIN_UNEVEN;
        if (pieces > n / pmin)
            pieces = n / pmin;
        if (pieces < (i64)k)
            pieces = (i64)k;
        ParCpuJob* job = new ParCpuJob();
        job._lo = lo;
        job._n = n;
        job._pieces = (i32)pieces;
        job._pair = Par.pairsOf(proto.gpuSource());
        job._parts = new Array();
        job._parts.add((Object*)proto);
        for (i64 j = (i64)1; j < pieces; j = j + (i64)1)
            job._parts.add((Object*)proto.copyChunk());
        job._groups = k;
        job._trap = ParTrap.slot(lo);
        job._next = new Array();
        for (i32 g = (i32)0; g < k; g = g + (i32)1)   // group 0's piece 0 is the block's own, run below
            job._next.add((Object*)Atomic.withValue(g == (i32)0 ? (i32)1 : job.groupStart(g)));
        if (Platform.env(String.withCString("XC_PAR_REPORT")).byteLength() > (u32)0)
            Log.info("par: %ld items in %d pieces over %d lanes", n, (i32)pieces, k);
        gParLanesBusy = (u32)(k - (i32)1);
        for (i32 j = (i32)1; j < k; j = j + (i32)1)
            {
            ParCpuLane* lane = (ParCpuLane*)ls.get((u32)(j - (i32)1));
            lane._job = job;
            lane._index = j;
            lane._busy = true;
            lane._done.store((i32)0);
            lane._go.post();
            }
#if OS_linux
        // The calling thread on its home CPU, which no lane of the run has,
        // for the run only (its own mask restored after): unpinned, it shared
        // a lane's CPU now and then, and piece 0 was the slow one.
        u8 saved[128];
        bool pinned = gParLanesFirstCpu >= (i32)0 && sched_getaffinity((i32)0, (u64)128, &saved[0]) == (i32)0;
        if (pinned)
            {
            u8 mask[128];
            for (u32 i = (u32)0; i < (u32)128; i = i + (u32)1)
                mask[i] = (u8)0;
            mask[gParLanesFirstCpu / (i32)8] = (u8)((u32)1 << (u32)(gParLanesFirstCpu % (i32)8));
            sched_setaffinity((i32)0, (u64)128, &mask[0]);
            }
#endif
        // Piece 0 on the block itself, then whatever is left.
        // The calling thread leads: a trap it meets past the first piece waits
        // for the lanes, whose pieces below it may trap too (#1923).
        ParLanesWaiter* lw = new ParLanesWaiter();
        lw.lanes = ls;
        lw.k = k;
        ParTrapCtx* tc = ParTrap.enter(job._trap, true, (Atomic*)0, (Object*)lw);
        proto.lo = lo;
        proto.hi = Par.cutFor(proto, lo, n, (i64)1, pieces, job._pair);
        proto.cpuRun();
        job.work((i32)0, tc);
        ParTrap.leave(tc);
        for (i32 j = (i32)1; j < k; j = j + (i32)1)
            {
            ParCpuLane* lane = (ParCpuLane*)ls.get((u32)(j - (i32)1));
            while (lane._done.load() == (i32)0)
                Thread.yield();
            lane._busy = false;
            lane._job = (ParCpuJob*)0;
            }
#if OS_linux
        if (pinned)
            sched_setaffinity((i32)0, (u64)128, &saved[0]);
#endif
        gParLanesBusy = (u32)0;
        ParCpuLanes.lock().unlock();
        ParTrap.check(job._trap);
        for (u32 j = (u32)1; j < job._parts.count(); j = j + (u32)1)
            proto.merge((ParChunk*)job._parts.get(j));
        return true;
        }
    }

// The leader's wait for the lanes of a run, once it has met a trap (#1923).
class ParLanesWaiter : ParTrapWaiter
    {
    Array* lanes;
    i32 k;
    void wait(void)
        {
        for (i32 j = (i32)1; j < k; j = j + (i32)1)
            {
            ParCpuLane* lane = (ParCpuLane*)lanes.get((u32)(j - (i32)1));
            while (lane._done.load() == (i32)0)
                Thread.yield();
            }
        }
    }

// The CPU pool as a worker: a lane per core, each tile on one lane, so the
// CPU holds as many tiles as it has cores and the queue's rate for it is the
// cores' together. Its lanes outlive the run.
class ParCpuWorker : ParWorker
    {
    Array* _lanes;
    u32 _busy;          // lanes running a part of the tile in flight
    u32 _parts;         // the parts the tile was cut into (lanes 0..parts-1)
    ParTile* _tile;     // the tile in flight, or null

    String* identity(void)
        {
        return String.withCString("cpu");
        }
    bool holds(ParChunk* proto, u8* src, ParLayout* l)
        {
        return true;
        }
    // One tile at a time, spread over every lane: a GPU-sized tile on ONE
    // lane was a run of its own (mandel_deep's 2M items: 10 s on a lane
    // beside the GPUs' 15 ms), and the queue's estimate for the pool — its
    // throughput over all its lanes — said otherwise. Cut across the lanes
    // the way the direct CPU path cuts a whole block (Par.runCpu: k equal
    // parts, partials merged in order, so the fold is the same one), a tile
    // takes what the estimate says.
    u32 depth(void)
        {
        return (u32)1;
        }
    i64 floor(void)
        {
        return (i64)1024;
        }
    bool prepare(ParChunk* proto, u8* src, ParLayout* l, i64 tile)
        {
        if (_lanes == (Array*)0)
            _lanes = ParCpuLanes.lanes();
        return true;
        }
    bool take(ParTile* t, ParChunk* proto, u8* src, ParLayout* l)
        {
        if (_lanes == (Array*)0 || _tile != (ParTile*)0)
            return false;
        i64 n = t.hi - t.lo;
        if (n <= (i64)0)
            return false;
        u32 k = _lanes.count();
        if ((i64)k > n)
            k = (u32)n;
        for (u32 j = (u32)0; j < k; j = j + (u32)1)
            if (((ParCpuLane*)_lanes.get(j))._busy)
                return false;   // the direct path has a lane: not now
        _tile = t;
        _parts = k;
        t.worker = (ParWorker*)self;
        // Cut as the direct path cuts (Par.cut): a block writing f4 pairs
        // has every part start on its parity, so no two lanes write one byte.
        i32 pair = Par.pairsOf(src);
        for (u32 j = (u32)0; j < k; j = j + (u32)1)
            {
            ParCpuLane* lane = (ParCpuLane*)_lanes.get(j);
            lane._chunk = proto.copyChunk();
            // A fixed-order block's parts are whole 256-item groups (cutFor),
            // the tile's start being one's (#2118 part 3).
            lane._lo = Par.cutFor(proto, t.lo, n, (i64)j, (i64)k, pair);
            lane._hi = Par.cutFor(proto, t.lo, n, (i64)(j + (u32)1), (i64)k, pair);
            lane._tile = t;
            lane._busy = true;
            lane._done.store((i32)0);
            _busy = _busy + (u32)1;
            gParLanesBusy = gParLanesBusy + (u32)1;
            lane._go.post();
            }
        return true;
        }
    // Asked, not waited for: the queue polls every worker in turn, and a
    // wait here would hold the GPUs' feeding until a CPU tile ended. The
    // tile is done when its last part is; the parts' partials are folded
    // into the first in lane order, as the direct path folds its chunks.
    ParTile* poll(void)
        {
        if (_tile == (ParTile*)0)
            return (ParTile*)0;
        for (u32 j = (u32)0; j < _parts; j = j + (u32)1)
            if (((ParCpuLane*)_lanes.get(j))._done.load() == (i32)0)
                return (ParTile*)0;
        ParCpuLane* first = (ParCpuLane*)_lanes.get((u32)0);
        ParChunk* whole = first._chunk;
        for (u32 j = (u32)1; j < _parts; j = j + (u32)1)
            whole.merge(((ParCpuLane*)_lanes.get(j))._chunk);
        ParTile* t = _tile;
        t.partial = whole;
        t.done = true;
        for (u32 j = (u32)0; j < _parts; j = j + (u32)1)
            {
            ParCpuLane* lane = (ParCpuLane*)_lanes.get(j);
            lane._chunk = (ParChunk*)0;
            lane._tile = (ParTile*)0;
            lane._busy = false;
            }
        gParLanesBusy = gParLanesBusy - _busy;
        _busy = (u32)0;
        _parts = (u32)0;
        _tile = (ParTile*)0;
        return t;
        }
    void drain(void)
        {
        while (_tile != (ParTile*)0)
            if (poll() == (ParTile*)0)
                Thread.yield();
        }
    }
#endif
