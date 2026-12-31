// ParTiles.xc — one queue of tiles, several workers (par-tiles-and-devices.md
// step 3). The range is cut into tiles of a size the workers' floors and the
// footprints allow; each worker takes the next tile while it is below its
// depth and holds the block; finished tiles are folded into the block in
// TILE ORDER, whichever worker finished them and in whatever order, so the
// result does not depend on which device took what. A device that cannot
// hold the block is skipped; if none can, the caller runs the block its old
// way.
#import "ParWorker.xc"
#if !PAR_CPU_ONLY
#import "ParRemote.xc"
#endif
#if !(ARCH_6502 || ARCH_m68k)
#import "Thread.xc"
#import "Files.xc"
#endif

// XC_PAR_TRACE=<file> (or 1, on: par-trace.xcpt here): every tile queue run as fixed binary records, for
// tools/par-trace.html to draw. The file starts "XCPTRACE", a u32 version
// (1) and a u32 0; then 48-byte records, little-endian: u8 kind, u8 worker,
// u16 0, u32 run, five i64 a..e. Times are microseconds from the trace's
// start. Kinds:
//   1 RUN     a items, b tiles, c start, d workers
//   2 WORKER  (worker) a..e: its identity, NUL-padded to 40 bytes
//   3 BLOCK   a..e: the block's name, NUL-padded
//   4 TAKE    (worker) a tile, b lo, c hi, d when, e the queue's estimate of
//             when the worker would finish it (us from now)
//   5 DONE    (worker) a tile, b when, c the device's own time on it (the
//             daemon's for a remote; -1 unknown), d items
//   6 AGAIN   a tile, b when: re-issued (its worker lost or refused it)
//   7 END     a the run's time, b when
// The whole trace is rewritten at the end of each run (a few dozen records
// a run), so a program killed mid-run leaves the runs before it.
class ParTrace
    {
    static Data* _buf;
    static String* _path;
    static i64 _t0;
    static u32 _run;
    static bool _read;
    // XC_PAR_TRACE=host:port: each run's records go to a listener (xcmon)
    // as the run ends, the header first, rather than to a file.
#if !PAR_CPU_ONLY
    static Socket* _sock;
#endif
    static u32 _sent;
    static bool _net;
    static bool on(void)
        {
        if (!_read)
            {
            _read = true;
            String* p = Platform.env(String.withCString("XC_PAR_TRACE"));
            if (p.byteLength() > (u32)0)
                {
                // A bare switch value (1, on, yes, true), as the other
                // XC_PAR_* settings take, means the default file rather than
                // one named "1".
                if (p.equals(String.withCString("1")) || p.equals(String.withCString("on")) ||
                    p.equals(String.withCString("yes")) || p.equals(String.withCString("true")))
                    {
                    p = String.withCString("par-trace.xcpt");
                    Log.info("par: XC_PAR_TRACE: writing par-trace.xcpt in the current directory");
                    }
                _path = p;
                _net = ParTrace.isHostPort(p);
                _buf = new Data();
                _buf.appendBytes("XCPTRACE", (u32)8);
                ParTrace.u32le((u32)1);
                ParTrace.u32le((u32)0);
                _t0 = ParDevice.nowUs();
                }
            }
        return _path != (String*)0;
        }
    static i64 now(void)
        {
        return ParDevice.nowUs() - _t0;
        }
    static void u32le(u32 v)
        {
        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
            _buf.appendByte((u8)(v >> (k * (u32)8)));
        }
    static void i64le(i64 v)
        {
        u64 u = (u64)v;
        for (u64 k = (u64)0; k < (u64)8; k = k + (u64)1)
            _buf.appendByte((u8)(u >> (k * (u64)8)));
        }
    static void rec(u8 kind, u32 worker, i64 a, i64 b, i64 c, i64 d, i64 e)
        {
        _buf.appendByte(kind);
        _buf.appendByte((u8)worker);
        _buf.appendByte((u8)0);
        _buf.appendByte((u8)0);
        ParTrace.u32le(_run);
        ParTrace.i64le(a);
        ParTrace.i64le(b);
        ParTrace.i64le(c);
        ParTrace.i64le(d);
        ParTrace.i64le(e);
        }
    static void text(u8 kind, u32 worker, u8* s)
        {
        _buf.appendByte(kind);
        _buf.appendByte((u8)worker);
        _buf.appendByte((u8)0);
        _buf.appendByte((u8)0);
        ParTrace.u32le(_run);
        u32 n = (u32)0;
        while (s[n] != (u8)0 && n < (u32)40)
            n = n + (u32)1;
        _buf.appendBytes(s, n);
        for (u32 k = n; k < (u32)40; k = k + (u32)1)
            _buf.appendByte((u8)0);
        }
    static void begin(u8* block, Array* ws, i64 n, i64 ntiles)
        {
        if (!ParTrace.on())
            return;
        _run = _run + (u32)1;
        ParTrace.rec((u8)1, (u32)0, n, ntiles, ParTrace.now(), (i64)ws.count(), (i64)0);
        ParTrace.text((u8)3, (u32)0, block);
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            ParTrace.text((u8)2, i, ((ParWorker*)ws.get(i)).identity().cString());
        }
    static void take(u32 worker, ParTile* t, i64 estimate)
        {
        if (ParTrace.on())
            ParTrace.rec((u8)4, worker, t.index, t.lo, t.hi, ParTrace.now(), estimate);
        }
    static void done(u32 worker, ParTile* t)
        {
        if (ParTrace.on())
            ParTrace.rec((u8)5, worker, t.index, ParTrace.now(), t.usTaken > (i64)0 ? t.usTaken : (i64)-1, t.hi - t.lo, (i64)0);
        }
    static void again(ParTile* t)
        {
        if (ParTrace.on())
            ParTrace.rec((u8)6, (u32)0, t.index, ParTrace.now(), (i64)0, (i64)0, (i64)0);
        }
    static void end(i64 took)
        {
        if (!ParTrace.on())
            return;
        ParTrace.rec((u8)7, (u32)0, took, ParTrace.now(), (i64)0, (i64)0, (i64)0);
        if (!_net)
            {
            Files.writeData(_path, _buf);
            return;
            }
        // --par-devices=cpu (#1995) opens no socket, a trace listener's
        // included: tracing goes off, as for a listener that cannot be reached.
#if PAR_CPU_ONLY
        _path = (String*)0;
        }
#else
        if (Par.cpuLocked())
            {
            Log.info("par: XC_PAR_TRACE: not sent to %s: the program was built with --par-devices=cpu", _path.cString());
            _path = (String*)0;
            return;
            }
        // The listener gets what it has not had yet. One that cannot be
        // reached turns tracing off rather than slowing every run.
        if (_sock == (Socket*)0)
            {
            u32 colon = _path.byteLength();
            while (colon > (u32)0 && _path.byteAt(colon - (u32)1) != (u8)':')
                colon = colon - (u32)1;
            u32 port = (u32)0;
            for (u32 i = colon; i < _path.byteLength(); i = i + (u32)1)
                port = port * (u32)10 + (u32)(_path.byteAt(i) - (u8)'0');
            try
                {
                _sock = Socket.connect(_path.substringBytes((u32)0, colon - (u32)1), (u16)port);
                _sock.setNoDelay();
                }
            catch (SocketError e)
                {
                Log.info("par: XC_PAR_TRACE: %s", e.message().cString());
                _path = (String*)0;
                return;
                }
            }
        if (!_sock.write(_buf.bytes() + _sent, _buf.length() - _sent))
            {
            _path = (String*)0;
            return;
            }
        _sent = _buf.length();
        }
#endif

    // `host:port` (digits after the last colon, no slash) rather than a file.
    static bool isHostPort(String* p)
        {
        u32 colon = p.byteLength();
        while (colon > (u32)0 && p.byteAt(colon - (u32)1) != (u8)':')
            colon = colon - (u32)1;
        if (colon <= (u32)1 || colon == p.byteLength())
            return false;
        for (u32 i = colon; i < p.byteLength(); i = i + (u32)1)
            if (p.byteAt(i) < (u8)'0' || p.byteAt(i) > (u8)'9')
                return false;
        for (u32 i = (u32)0; i < p.byteLength(); i = i + (u32)1)
            if (p.byteAt(i) == (u8)'/' || p.byteAt(i) == (u8)'\\')
                return false;
        return true;
        }
    }

// Each worker's rate on the queue's last run of a block, in items per us
// scaled by 1024, by block slot and the worker's place in the pool (16 a
// block): the next run of the block starts from it. Without it every run of
// a forced set (XC_PAR=gpus, which auto never measures) began with every
// worker unrated, so each took a tile before its rate was known, and a slow
// device's one tile outlasted the fast device's whole share (md5 on an
// integrated GPU beside a remote RTX 5080: 30 ms, against 3.2 on the 5080
// alone, on every run).
i64 gParWorkerRate[1024];

class ParTiles
    {
    // Element range [e0, e1) of a footprinted buffer of `count` elements
    // that the work items [tlo, thi) touch, clipped to the buffer.
    static i64 sliceLo(i64 k, i64 flo, i64 tlo, i64 count)
        {
        i64 e0 = k * tlo + flo;
        if (e0 < (i64)0) e0 = (i64)0;
        if (e0 > count) e0 = count;
        return e0;
        }
    static i64 sliceHi(i64 k, i64 fhi, i64 thi, i64 count)
        {
        i64 e1 = k * (thi - (i64)1) + fhi;
        if (e1 < (i64)0) e1 = (i64)0;
        if (e1 > count) e1 = count;
        return e1;
        }

    // The bytes a tile of `items` work items moves for a device with its own
    // memory: every footprinted slice up, the written ones down again.
    static i64 tileBytes(ParLayout* l, i64 items)
        {
        i64 b = (i64)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            if (l.bufFp[i] != (i64)0)
                b = b + (l.bufFpK[i] * items + (l.bufFpHi[i] - l.bufFpLo[i])) * l.bufElem[i] * (l.bufIn[i] != (i64)0 ? (i64)1 : (i64)2);
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            if (l.globFp[i] != (i64)0)
                b = b + (l.globFpK[i] * items + (l.globFpHi[i] - l.globFpLo[i])) * l.globElem[i] *
                        (l.globIn[i] != (i64)0 || (l.globAll[i] != (i64)0 && l.globFpK[i] == (i64)1) ? (i64)1 : (i64)2);
        return b;
        }
    // The items that move XC_PAR_TILE_MB per tile; 0 when nothing moves.
    static i64 tileItemsFor(ParLayout* l)
        {
        i64 perItem = ParTiles.tileBytes(l, (i64)1) - ParTiles.tileBytes(l, (i64)0);
        if (perItem <= (i64)0)
            return (i64)0;
        return (ParDevice.tileMegabytes() << (i64)20) / perItem;
        }

    // The workers for this process, made once. XC_PAR_WORKERS names them
    // ("cpu", "cuda", "metal", "vulkan", "remote", "cuda,vulkan,cpu") and then every
    // block runs on the queue, whatever auto would choose; unset, the
    // default set is every GPU the box has (each CUDA card; Vulkan for a
    // card CUDA does not reach; Metal) and the CPU pool, and auto measures
    // the queue's sets against the one GPU and the CPU (ParDevice.choose).
    static Array* _workers;
    static i32 _state;   // 0 unread, 1 named, 2 the default set (made when first needed)
    static String* _ids;

    static bool explicit(void)
        {
        if (_state == (i32)0)
            {
            String* v = Platform.env(String.withCString("XC_PAR_WORKERS"));
            if (v.byteLength() > (u32)0)
                {
                _workers = new Array();
                ParTiles.makeWorkers(v);
                ParTiles.count();
                _state = (i32)1;
                }
            else
                _state = (i32)2;
            }
        return _state == (i32)1;
        }

    // The default set is made the first time auto's key or a queue run
    // needs it, not at the first par: opening every GPU costs hundreds of
    // milliseconds, and a block XC_PAR=cpu or a setting keeps on the CPU
    // never needs them.
    static void ready(void)
        {
        ParTiles.explicit();
        if (_workers == (Array*)0)
            {
            _workers = new Array();
            ParTiles.defaultWorkers();
            ParTiles.count();
            // The hardware key may have been built from the identities an
            // earlier run's pool had (#1616): now that this one has started,
            // its own list replaces them, and a key that changes is re-read.
            ParDevice.workersStarted(_ids);
            }
        }

    // Whether the pool has been started in this process (its identities are
    // then known without starting anything).
    static bool started(void)
        {
        return _workers != (Array*)0;
        }

    // The GPU workers in the set, for auto; and the sorted identities, for
    // its hardware key.
    static void count(void)
        {
        u32 gpus = (u32)0;
        u32 remotes = (u32)0;
        Array* ids = new Array();
        for (u32 i = (u32)0; i < _workers.count(); i = i + (u32)1)
            {
            ParWorker* w = (ParWorker*)_workers.get(i);
            // A worker whose physical device a preferred peer also drives (the
            // Vulkan view of a card CUDA runs) is a per-block fallback, not a
            // device of its own: its peer already stands for that card in the
            // hardware key and the GPU count, so leaving it out keeps the
            // learned cache valid across this change (it is still in the pool
            // and dispatched to for a block only its back end can take).
            if (w._preferredPeer != (ParWorker*)0)
                continue;
            String* id = w.identity();
            if (!id.equals(String.withCString("cpu")))
                gpus = gpus + (u32)1;
            if (id.hasPrefix(String.withCString("remote:")))
                remotes = remotes + (u32)1;
            // Insertion, in byte order.
            u32 at = (u32)0;
            while (at < ids.count() && ParTiles.before((String*)ids.get(at), id))
                at = at + (u32)1;
            ids.insert(at, (Object*)id);
            }
        gParGpuWorkers = gpus;
        gParRemoteWorkers = remotes;
        _ids = new String();
        for (u32 i = (u32)0; i < ids.count(); i = i + (u32)1)
            {
            if (i > (u32)0) _ids.appendCString(",");
            _ids.append((String*)ids.get(i));
            }
        }
    static bool before(String* a, String* b)
        {
        u32 n = a.byteLength() < b.byteLength() ? a.byteLength() : b.byteLength();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            if (a.byteAt(i) != b.byteAt(i))
                return a.byteAt(i) < b.byteAt(i);
        return a.byteLength() < b.byteLength();
        }
    static String* identities(void)
        {
        ParTiles.ready();
        return _ids;
        }

    // Every GPU on the box, then the CPU pool. A card CUDA reaches is not
    // added again through Vulkan: a Vulkan identity is
    // "vulkan:<name>:<vendor>:<device>", a CUDA one "cuda:<name>".
    static void defaultWorkers(void)
        {
        // --par-devices=cpu (#1995): the CPU pool alone, no GPU or remote
        // worker made, so no driver library is loaded and no socket opened.
        if (Par.cpuLocked())
            {
            _workers.add((Object*)new ParCpuWorker());
            return;
            }
#if PAR_CPU_ONLY
        // No GPU or remote back end compiled in (#1995).
#elif OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)
        if (!ParDevice.vulkanOnly())
            ParCuda.addWorkers(_workers);
        ParVulkanWorker* vk = new ParVulkanWorker();
        String* vid = vk.identity();
        // A card CUDA also drives keeps BOTH workers in the pool; the CUDA one
        // is the Vulkan worker's preferred peer, so CUDA runs the card for any
        // block it can take and Vulkan only steps in for a block with no PTX.
        // (It was dropped here before, which left such a card idle.)
        if (vid.byteLength() > (u32)18)
            {
            String* vname = vid.substringBytes((u32)7, vid.byteLength() - (u32)17);
            for (u32 i = (u32)0; i < _workers.count(); i = i + (u32)1)
                {
                ParWorker* w = (ParWorker*)_workers.get(i);
                String* cid = w.identity();
                if (cid.byteLength() > (u32)5 && cid.substringBytes((u32)5, cid.byteLength() - (u32)5).equals(vname))
                    vk._preferredPeer = w;
                }
            }
        if (vid.byteLength() > (u32)0)
            _workers.add((Object*)vk);
#elif ARCH_x86_64 || OS_linux || OS_android
        ParVulkanWorker* vk = new ParVulkanWorker();
        if (vk.identity().byteLength() > (u32)0)
            _workers.add((Object*)vk);
#elif ARCH_arm64 && !OS_ios
        ParMetalWorker* mtl = new ParMetalWorker();
        if (mtl.identity().byteLength() > (u32)0)
            _workers.add((Object*)mtl);
#endif
        // GPUs on other machines (ParRemote.xc), named by XC_PAR_REMOTE;
        // before the CPU pool, after the local devices.
#if !PAR_CPU_ONLY
        ParRemote.addWorkers(_workers);
#endif
        _workers.add((Object*)new ParCpuWorker());
        }

    // The local GPU workers, for a daemon that serves them to other machines
    // (xcd): the default set less the CPU pool and less the remote ones.
    static Array* gpuWorkers(void)
        {
        ParTiles.ready();
        Array* out = new Array();
        for (u32 i = (u32)0; i < _workers.count(); i = i + (u32)1)
            {
            ParWorker* w = (ParWorker*)_workers.get(i);
            String* id = w.identity();
            if (id.equals(String.withCString("cpu")) || id.hasPrefix(String.withCString("remote:")))
                continue;
            out.add((Object*)w);
            }
        return out;
        }

    // Par.gpuInfo (SystemState.gpus()): one GPUInfo per GPU worker in the set,
    // appended to `out`. Makes the set ready first. The CPU pool is left out;
    // a worker whose peer drives the same card (Vulkan beside CUDA) is left
    // out too, as count() leaves it out of the GPU count; remote workers are
    // in, with the memory their daemon reported. totalBytes and freeBytes are
    // what the worker's memory() says: CUDA cuMemGetInfo_v2 on its context;
    // Vulkan the device-local heaps' total and VK_EXT_memory_budget's budget
    // less usage (0 free without the extension); Metal the recommended
    // working-set size and what is left of it (on Apple silicon a budget of
    // unified memory, not physical VRAM).
    static void gpuInfo(Array* out)
        {
        ParTiles.ready();
        for (u32 i = (u32)0; i < _workers.count(); i = i + (u32)1)
            {
            ParWorker* w = (ParWorker*)_workers.get(i);
            if (w._preferredPeer != (ParWorker*)0)
                continue;
            String* id = w.identity();
            if (id.byteLength() == (u32)0 || id.equals(String.withCString("cpu")))
                continue;
            u64 total = (u64)0;
            u64 free = (u64)0;
            w.memory(&total, &free);
            GPUInfo* g = new GPUInfo();
            g.name = id;
            g.totalBytes = total;
            g.freeBytes = free;
            g.remote = id.hasPrefix(String.withCString("remote:"));
            out.add((Object*)g);
            }
        }

    // The named workers, GPUs before the CPU pool whatever the order given.
    static void makeWorkers(String* names)
        {
        if (Par.cpuLocked())
            {
            _workers.add((Object*)new ParCpuWorker());
            return;
            }
        bool cpu = false;
        u32 at = (u32)0;
        while (at < names.byteLength())
            {
            u32 end = at;
            while (end < names.byteLength() && names.byteAt(end) != (u8)',')
                end = end + (u32)1;
            String* name = names.substringBytes(at, end - at);
            if (name.equals(String.withCString("cpu")))
                cpu = true;
#if (OS_windows || (ARCH_x86_64 && LIBC_glibc && !OS_android)) && !PAR_CPU_ONLY
            else if (name.equals(String.withCString("cuda")))
                ParCuda.addWorkers(_workers);
#endif
#if OS_macos && !PAR_CPU_ONLY
            else if (name.equals(String.withCString("metal")))
                _workers.add((Object*)new ParMetalWorker());
#endif
#if (ARCH_x86_64 || OS_linux || OS_android) && !PAR_CPU_ONLY
            else if (name.equals(String.withCString("vulkan")))
                _workers.add((Object*)new ParVulkanWorker());
#endif
            // The daemons XC_PAR_REMOTE names (xcd): a run on other
            // machines' GPUs alone, as `remote` or beside local devices.
#if !PAR_CPU_ONLY
            else if (name.equals(String.withCString("remote")))
                ParRemote.addWorkers(_workers);
#endif
            at = end + (u32)1;
            }
        if (cpu)
            _workers.add((Object*)new ParCpuWorker());
        }

    // Run [lo, hi) of the block as tiles across the workers: set 0 is the
    // named list, 3 the GPU workers of the default set, 4 all of it, 5 its
    // remote GPU workers alone. False
    // when no worker holds the block, before anything ran.
    static bool run(ParChunk* proto, u8* src, i64 lo, i64 hi, i32 set)
        {
        // The workers read and write the hosts from their own threads: a
        // pending deferred run (#1322) ends, and reports, first.
        ParDevice.deferDrain();
        ParTiles.ready();
        if (_workers.count() == (u32)0)
            return false;
        // The CPU lanes are the queue's too: a block inside a tile, or a par
        // on another thread meanwhile, takes the single-device path.
        if (!ParCpuLanes.lock().tryLock())
            return false;
        bool ran = ParTiles.runLocked(proto, src, lo, hi, set);
        ParCpuLanes.lock().unlock();
        return ran;
        }

    // The probe's pass: one worker alone, one tile size, set by probe()
    // around a run and cleared after it.
    static ParWorker* _probeWorker;
#if !PAR_CPU_ONLY
    static EventQueue* _links;      // the remote workers' results links, waited on together
#endif
    static i64 _probeTile;

    // XC_PAR_PROBE=1: the block's first run as a sweep. Every worker that
    // takes the block runs it alone at tile sizes from its floor up by
    // powers of two to half the range, a pass each; the written arrays and
    // globals are copied aside first and put back before every pass, since
    // a block that reads what it writes (`ys[i] = xs[i] + ys[i]`) is not the
    // same twice; reductions fold into a throwaway chunk. The KNEE is the
    // smallest size at nine tenths of the best rate, the SATURATION the
    // size of the best. The findings are saved as priors (ParDevice.
    // saveProbe, learn) and reported; the caller then runs the block for
    // real, from them. Owner 2026-10-16: boundaries found, not evolved.
    // What the probe leaves for probeDecide: its best CPU and GPU times, and
    // the arrays as they were before it ran, to put back after Par's
    // whole-block CPU run.
    static i64 _probeCpuUs;
    static i64 _probeGpuUs;
    static ParLayout* _probeL;
    static u8* _probeObj;
    static Array* _probeKeptBuf;
    static Array* _probeKeptGlob;

    static bool probe(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        _probeCpuUs = (i64)-1;
        _probeGpuUs = (i64)-1;
        _probeL = (ParLayout*)0;
        ParDevice.setProbed(proto);
        ParTiles.ready();
        if (_workers.count() == (u32)0 || !ParDevice.hasKernel(src))
            return false;
        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        if (l == (ParLayout*)0 || l.narr > (u32)0)
            return false;
        i64 n = hi - lo;
        Array* ws = new Array();
        for (u32 i = (u32)0; i < _workers.count(); i = i + (u32)1)
            {
            ParWorker* w = (ParWorker*)_workers.get(i);
            if (w.forBlock(proto, src, l))
                ws.add((Object*)w);
            }
        if (ws.count() == (u32)0 || n < (i64)2048)
            return false;
        // What the block writes, kept aside.
        u8* obj = proto.objBytes();
        Array* keptBuf = new Array();
        Array* keptGlob = new Array();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            keptBuf.add(l.bufIn[i] == (i64)0 && l.bufLen[i] > (i64)0
                        ? (Object*)Data.withBytes(*(u8**)(obj + l.bufOff[i]), (u32)l.bufLen[i]) : (Object*)0);
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            keptGlob.add(l.globIn[i] == (i64)0 && l.globLen[i] > (i64)0
                         ? (Object*)Data.withBytes((u8*)l.globPtr[i], (u32)l.globLen[i]) : (Object*)0);
        String* record = new String();
        i64 bestCpuUs = (i64)-1;
        i64 bestGpuUs = (i64)-1;
        for (u32 k = (u32)0; k < ws.count(); k = k + (u32)1)
            {
            ParWorker* w = (ParWorker*)ws.get(k);
            i64 floor = w.floor() < (i64)1024 ? (i64)1024 : w.floor();
            i64 sizes[32];
            i64 rates[32];
            u32 np = (u32)0;
            i64 best = (i64)0;
            i64 bestS = (i64)0;
            i64 bestUs = (i64)-1;
            i64 linkUs = (i64)-1;
            for (i64 s = floor; s * (i64)2 <= n && np < (u32)32; s = s * (i64)2)
                {
                ParTiles.restore(l, obj, keptBuf, keptGlob);
                ParChunk* scratch = proto.copyChunk();
                _probeWorker = w;
                _probeTile = s;
                i64 t0 = ParDevice.nowUs();
                bool ok = ParTiles.run(scratch, src, lo, hi, (i32)0);
                i64 us = ParDevice.nowUs() - t0;
                _probeWorker = (ParWorker*)0;
                _probeTile = (i64)0;
                if (!ok)
                    break;
                if (us < (i64)1)
                    us = (i64)1;
                i64 rate = (n << (i64)10) / us;
                sizes[np] = s;
                rates[np] = rate;
                np = np + (u32)1;
                if (ParDevice.reporting())
                    Log.info("par: probe: %s: %s: tiles of %ld: %ld us (%ld items/ms)", proto.parName(), w.identity().cString(), s, us, rate * (i64)1000 >> (i64)10);
                if (rate > best)
                    {
                    best = rate;
                    bestS = s;
                    bestUs = us;
                    linkUs = w.kernelUs() >= (i64)0 ? us - w.kernelUs() : (i64)-1;
                    }
                }
            if (np == (u32)0)
                continue;
            i64 knee = bestS;
            for (u32 q = (u32)0; q < np; q = q + (u32)1)
                if (rates[q] * (i64)10 >= best * (i64)9)
                    {
                    knee = sizes[q];
                    break;
                    }
            if (ParDevice.reporting())
                {
                if (linkUs >= (i64)0)
                    Log.info("par: probe: %s: %s: knee %ld, saturation %ld, %ld items/ms, link %ld us of %ld", proto.parName(), w.identity().cString(), knee, bestS, best * (i64)1000 >> (i64)10, linkUs, bestUs);
                else
                    Log.info("par: probe: %s: %s: knee %ld, saturation %ld, %ld items/ms", proto.parName(), w.identity().cString(), knee, bestS, best * (i64)1000 >> (i64)10);
                }
            record.append(w.identity());
            record.appendFormat(":%ld:%ld:%ld;", knee, bestS, best);
            bool cpu = w.identity().equals(String.withCString("cpu"));
            if (cpu && (bestCpuUs < (i64)0 || bestUs < bestCpuUs))
                bestCpuUs = bestUs;
            if (!cpu && (bestGpuUs < (i64)0 || bestUs < bestGpuUs))
                bestGpuUs = bestUs;
            }
        ParTiles.restore(l, obj, keptBuf, keptGlob);
        if (record.byteLength() > (u32)0)
            ParDevice.saveProbe(proto, record);
        _probeCpuUs = bestCpuUs;
        _probeGpuUs = bestGpuUs;
        _probeL = l;
        _probeObj = obj;
        _probeKeptBuf = keptBuf;
        _probeKeptGlob = keptGlob;
        return true;
        }

    // The sweep's kept arrays, let go: the probe's measurement to the end
    // (Par.measureToEnd) decided instead of probeDecide.
    static void probeForget()
        {
        _probeL = (ParLayout*)0;
        _probeKeptBuf = (Array*)0;
        _probeKeptGlob = (Array*)0;
        }

    // What a block writes (its written captured arrays and globals), kept
    // aside so that Par.measureToEnd's runs can each be undone: keep, then
    // putBack after each run, then forgetKept. False when the block's
    // arrays are not known (no layout), so nothing could be put back.
    static ParLayout* _keepL;
    static u8* _keepObj;
    static Array* _keepBuf;
    static Array* _keepGlob;
    static bool keep(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        _keepL = (ParLayout*)0;
        if (!ParDevice.hasKernel(src))
            return false;
        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        if (l == (ParLayout*)0)
            return false;
        u8* obj = proto.objBytes();
        Array* kb = new Array();
        Array* kg = new Array();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            kb.add(l.bufIn[i] == (i64)0 && l.bufLen[i] > (i64)0
                   ? (Object*)Data.withBytes(*(u8**)(obj + l.bufOff[i]), (u32)l.bufLen[i]) : (Object*)0);
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            kg.add(l.globIn[i] == (i64)0 && l.globLen[i] > (i64)0
                   ? (Object*)Data.withBytes((u8*)l.globPtr[i], (u32)l.globLen[i]) : (Object*)0);
        _keepL = l;
        _keepObj = obj;
        _keepBuf = kb;
        _keepGlob = kg;
        return true;
        }
    static void putBack()
        {
        if (_keepL != (ParLayout*)0)
            ParTiles.restore(_keepL, _keepObj, _keepBuf, _keepGlob);
        }
    static void forgetKept()
        {
        _keepL = (ParLayout*)0;
        _keepBuf = (Array*)0;
        _keepGlob = (Array*)0;
        }

    // The arrays as they were before the probe, again (after Par's CPU run).
    static void probeRestore()
        {
        if (_probeL != (ParLayout*)0)
            ParTiles.restore(_probeL, _probeObj, _probeKeptBuf, _probeKeptGlob);
        }

    // The device crossover at this size, as a prior for auto: the CPU against
    // the best single GPU. The CPU's time is the faster of the pool's tiles
    // and cpuWholeUs, the CPU path's own run of the whole block (Par), which
    // is how a run on the CPU goes: the pool runs each tile on one lane, and
    // on a Raspberry Pi 5 that rated the cores at 29.8k items a ms where the
    // CPU path does 46.7k, so the probe learned the V3D for a Mandelbrot the
    // cores run 1.3x as fast (2026-11-07).
    static void probeDecide(ParChunk* proto, i64 n, i64 cpuWholeUs)
        {
        i64 cpu = _probeCpuUs;
        if (cpuWholeUs > (i64)0 && (cpu < (i64)0 || cpuWholeUs < cpu))
            cpu = cpuWholeUs;
        if (ParDevice.reporting() && cpuWholeUs > (i64)0)
            Log.info("par: probe: %s: the CPU path, whole: %ld us", proto.parName(), cpuWholeUs);
        if (cpu >= (i64)0 && _probeGpuUs >= (i64)0)
            ParDevice.learn(ParDevice.slotOf(proto), proto, n, cpu <= _probeGpuUs ? (i32)1 : (i32)2);
        _probeL = (ParLayout*)0;
        _probeKeptBuf = (Array*)0;
        _probeKeptGlob = (Array*)0;
        }
    static void restore(ParLayout* l, u8* obj, Array* keptBuf, Array* keptGlob)
        {
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            Data* d = (Data*)keptBuf.get(i);
            if (d != (Data*)0)
                memcpy((pointer)*(u8**)(obj + l.bufOff[i]), (pointer)d.bytes(), (u64)d.length());
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            Data* d = (Data*)keptGlob.get(i);
            if (d != (Data*)0)
                memcpy((pointer)l.globPtr[i], (pointer)d.bytes(), (u64)d.length());
            }
        }

    static void waitRemote(Array* ws, i64* inItems)
        {
#if !PAR_CPU_ONLY
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            if (inItems[i] > (i64)0 && ((ParWorker*)ws.get(i)).waitFd() < (i64)0)
                return;     // a local tile is out: keep asking
        if (_links == (EventQueue*)0)
            _links = EventQueue.make();
        if (_links == (EventQueue*)0)
            return;
        u32 watched = (u32)0;
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            if (inItems[i] > (i64)0 && _links.watch(((ParWorker*)ws.get(i)).waitFd()))
                watched = watched + (u32)1;
        if (watched > (u32)0)
            _links.wait((i32)100);
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            if (inItems[i] > (i64)0)
                _links.unwatch(((ParWorker*)ws.get(i)).waitFd());
#endif
        }

    // A worker's place in the pool, for gParWorkerRate; 16 when it has none.
    static u32 poolIndex(ParWorker* w)
        {
        for (u32 j = (u32)0; j < _workers.count() && j < (u32)16; j = j + (u32)1)
            if ((ParWorker*)_workers.get(j) == w)
                return j;
        return (u32)16;
        }

    // Whether the block's header line names a buffer of 1- or 2-byte
    // elements (`buf=<off>:<ivar>:<bytes>`).
    static bool narrowBuffers(u8* src)
        {
        if (src == (u8*)0)
            return false;
        for (u32 i = (u32)0; src[i] != (u8)0 && src[i] != (u8)10; i = i + (u32)1)
            {
            if (src[i] != (u8)' ' || src[i + (u32)1] != (u8)'b' || src[i + (u32)2] != (u8)'u'
                || src[i + (u32)3] != (u8)'f' || src[i + (u32)4] != (u8)'=')
                continue;
            u32 j = i + (u32)5;
            u32 colons = (u32)0;
            while (src[j] != (u8)0 && src[j] != (u8)' ' && src[j] != (u8)10 && colons < (u32)2)
                {
                if (src[j] == (u8)':')
                    colons = colons + (u32)1;
                j = j + (u32)1;
                }
            if (colons == (u32)2 && (src[j] == (u8)'1' || src[j] == (u8)'2')
                && (src[j + (u32)1] == (u8)' ' || src[j + (u32)1] == (u8)10 || src[j + (u32)1] == (u8)0))
                return true;
            }
        return false;
        }

    static bool runLocked(ParChunk* proto, u8* src, i64 lo, i64 hi, i32 set)
        {
        i64 started = ParDevice.nowUs();
        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        // An array reduction runs on one device: the GPU's atomics update
        // the array in place, which a CPU worker's private copy or a second
        // device beside it would not see. Auto's sets decline it.
        if (l != (ParLayout*)0 && l.narr > (u32)0)
            {
            if (ParDevice.reporting())
                Log.info("par: %s: it has an array reduction, so it runs on one device, not as tiles", ParDevice.shown(proto.parName()));
            if (set != (i32)0)
                ParDevice.setDeclined(proto, set);
            return false;
            }
        Array* ws = new Array();
        i64 floor = (i64)1;
        u32 totalDepth = (u32)0;
        for (u32 i = (u32)0; i < _workers.count() && ws.count() < (u32)16; i = i + (u32)1)
            {
            ParWorker* w = (ParWorker*)_workers.get(i);
            if (set == (i32)3 && w.identity().equals(String.withCString("cpu")))
                continue;
            // Set 5: the GPUs on other machines alone.
            if (set == (i32)5 && !w.identity().hasPrefix(String.withCString("remote:")))
                continue;
            // forBlock, not holds: a worker whose device a preferred peer runs
            // for this block stands aside, so the pool can carry both back ends
            // for one card and pick per block.
            if (!w.forBlock(proto, src, l))
                {
                if (ParDevice.reporting())
                    {
                    ParWorker* peer = w.standsAsideFor(proto, src, l);
                    if (peer != (ParWorker*)0)
                        Log.info("par: %s: %s stands aside, %s runs the same card", ParDevice.shown(proto.parName()), w.identity().cString(), peer.identity().cString());
                    else
                        Log.info("par: %s: %s does not take the block as tiles", ParDevice.shown(proto.parName()), w.identity().cString());
                    }
                continue;
                }
            ws.add((Object*)w);
            if (w.floor() > floor)
                floor = w.floor();
            totalDepth = totalDepth + w.depth();
            }
        if (_probeWorker != (ParWorker*)0)
            {
            // The probe's pass: that worker alone.
            ws = new Array();
            ws.add((Object*)_probeWorker);
            floor = _probeWorker.floor();
            totalDepth = _probeWorker.depth();
            }
        if (ws.count() == (u32)0)
            return false;
        // Elements narrower than a word (a 1- or 2-byte buffer, `buf=…:1` or
        // `:2` on the header): a GPU writes one as an atomic update of the
        // word that holds it, which is atomic among the GPU's own threads but
        // not against a CPU (or another device) writing the word's other
        // bytes, so a tile edge inside a word could lose the neighbour's
        // element (#1071: one bf16 of a transposed weight's copy, now and
        // then). Such a block runs on one device.
        if (ws.count() > (u32)1 && ParTiles.narrowBuffers(src))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: it writes elements narrower than a word, so it runs on one device, not as tiles", ParDevice.shown(proto.parName()));
            if (set != (i32)0)
                ParDevice.setDeclined(proto, set);
            return false;
            }
        // `gpus` with one local GPU in it: tiles only add their fixed costs and
        // copies to a block that moves more bytes than it computes, so the
        // single-GPU path runs it in one launch (Pi 5 saxpy: 12 tiles 200 ms,
        // one launch 132). A compute-bound block keeps its tiles, which give a
        // thread one item where one launch's cap gives it several (mandel_deep
        // 19.2 s against 22.8), and so does a lone remote worker.
        if (set == (i32)3 && _probeWorker == (ParWorker*)0 && ws.count() == (u32)1 && l != (ParLayout*)0
            && !((ParWorker*)ws.get((u32)0)).identity().hasPrefix(String.withCString("remote:"))
            && !ParDevice.computeBound(l))
            {
            if (ParDevice.reporting())
                Log.info("par: %s: one GPU in the set and the block is bandwidth-bound, so it runs in one launch", ParDevice.shown(proto.parName()));
            return false;
            }
        i64 n = hi - lo;
        // Tiles: the smallest size a GPU worker prefers (its bytes moved per
        // tile), else enough for every worker to hold its depth twice over;
        // at least the largest floor, a multiple of 1024 items.
        i64 tile = (i64)0;
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            {
            i64 want = ((ParWorker*)ws.get(i)).tileItems(l);
            if (want > (i64)0 && (tile == (i64)0 || want < tile))
                tile = want;
            }
        if (tile == (i64)0)
            tile = n / (i64)(totalDepth * (u32)2);
        // Several workers: at least two tiles each, so none sits idle.
        if (ws.count() >= (u32)2)
            {
            i64 cap = n / (i64)(ws.count() * (u32)2);
            cap = (cap + (i64)1023) & ~(i64)1023;
            if (cap < floor) cap = floor;
            if (tile > cap) tile = cap;
            }
        if (tile < floor)
            tile = floor;
        tile = (tile + (i64)1023) & ~(i64)1023;
        // A tile costs the queue a fixed amount — submit, fences, the host
        // round trip, some 25-40 us through CUDA under Windows — so a block
        // the single GPU runs in a few hundred microseconds must not be cut
        // into dozens of them (mandelbrot: 140 us of kernel in 18 tiles took
        // 575 us). Where auto has the single GPU's time for this size, the
        // tile count is capped so the fixed costs stay under a tenth of the
        // run, with at least two tiles a worker.
        u32 bi = ParDevice.slotOf(proto);
        if (gParGpuUs[bi] > (i64)0 && gParMeasN[bi] > (i64)0)
            {
            i64 expect = gParGpuUs[bi] * n / gParMeasN[bi];
            i64 most = expect / (i64)(10 * 40);
            if (most < (i64)(ws.count() * (u32)2))
                most = (i64)(ws.count() * (u32)2);
            if (n / tile > most)
                {
                tile = (n + most - (i64)1) / most;
                tile = (tile + (i64)1023) & ~(i64)1023;
                }
            }
        // And where the queue itself has run the block, the fastest worker's
        // rate then sets the least a tile may be worth: 400 us of its work,
        // ten times the fixed cost. A block too small for two such tiles is
        // one the queue declines (below), and the single GPU runs it — the
        // 140 us mandelbrot kernel, 18 tiles and 575 us on the first run,
        // 250 us single-shot on every run after.
        if (gParTileRate[bi] > (i64)0)
            {
            i64 least = (gParTileRate[bi] * (i64)400) >> (i64)10;
            least = (least + (i64)1023) & ~(i64)1023;
            if (tile < least)
                tile = least;
            }
        // The probe's pass sets the size outright; a probed block's knee is
        // the least a tile may be on a later run (the prior).
        if (_probeTile > (i64)0)
            tile = _probeTile;
        else
            {
            i64 kneeMax = (i64)0;
            for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
                {
                i64 pk = (i64)0;
                i64 ps = (i64)0;
                i64 pr = (i64)0;
                if (ParDevice.probePrior(proto, ((ParWorker*)ws.get(i)).identity(), &pk, &ps, &pr) && pk > kneeMax)
                    kneeMax = pk;
                }
            if (kneeMax > (i64)0 && tile < kneeMax && kneeMax * (i64)2 * (i64)ws.count() <= n)
                tile = kneeMax;
            }
        // A block writing f4 elements (pairs): even tiles, so that from a
        // range starting on the block's parity (Par._runOwned) every tile
        // starts on it too.
        bool even = l != (ParLayout*)0 && l.pairs != (i64)0;
        if (even && (tile & (i64)1) != (i64)0)
            tile = tile + (i64)1;
        if (tile > n)
            tile = n;
        // The tile list: full tiles, then a tail that shrinks towards the
        // floor, so the last tiles are small and no worker waits long on
        // another's big one (guided self-scheduling). The fold order is the
        // list order, which depends on n and the workers alone.
        Array* tiles = new Array();
        i64 at = lo;
        i64 t = (i64)0;
        // The last depth's worth of the range goes as half tiles.
        i64 tailFrom = (i64)totalDepth * tile;
        i64 half = ((tile / (i64)2) + (i64)1023) & ~(i64)1023;
        if (half < floor) half = floor;
        if (even && (half & (i64)1) != (i64)0)
            half = half + (i64)1;
        // A fixed-order block (#2118 part 3): tiles of whole 256-item groups
        // from the range's start, so each tile's groups are the block's.
        if (proto.treeOrder())
            {
            tile = (tile + (i64)255) & ~(i64)255;
            half = (half + (i64)255) & ~(i64)255;
            }
        while (at < hi)
            {
            i64 left = hi - at;
            i64 size = tile;
            if (left <= tailFrom && n > tailFrom)
                size = half;
            if (size > left) size = left;
            ParTile* pt = new ParTile();
            pt.index = t;
            pt.lo = at;
            pt.hi = at + size;
            tiles.add((Object*)pt);
            at = at + size;
            t = t + (i64)1;
            }
        i64 ntiles = t;
        // One tile is one device's single shot with the queue's overhead on
        // top: auto's sets decline it (and learn that), the named list runs.
        if (ntiles < (i64)2 && set != (i32)0)
            {
            ParDevice.setDeclined(proto, set);
            return false;
            }
        // Each worker readies itself for tiles of this size; one that cannot
        // drops out of this run.
        Array* ready = new Array();
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            {
            ParWorker* w = (ParWorker*)ws.get(i);
            if (w.prepare(proto, src, l, tile))
                ready.add((Object*)w);
            else if (ParDevice.reporting())
                Log.info("par: %s: %s could not prepare for tiles of %ld items", ParDevice.shown(proto.parName()), w.identity().cString(), tile);
            }
        ws = ready;
        if (ws.count() == (u32)0)
            {
            if (set != (i32)0)
                ParDevice.setDeclined(proto, set);
            return false;
            }
        // The tiles go ahead: a fixed-order block takes the tree unless a
        // tile does not (its partial's merge clears it).
        proto.treeBegin();
        i64 next = (i64)0;      // the next tile to hand out from the front
        i64 back = (i64)0;      // and from the back (set below)
        i64 folded = (i64)0;    // tiles folded so far, in order
        u32 inFlight = (u32)0;
        // Each worker's throughput so far (items per us, from its finished
        // tiles over the time it was busy on them), and the items it holds: a
        // tile goes to whichever worker with room would finish it first, so
        // a slow device beside a fast one takes its share and no more, and
        // is not left holding the last tiles. Until a worker has a rate it
        // is tried in list order (GPUs first), up to its depth.
        u32 nw = ws.count();
        if (nw > (u32)16)
            nw = (u32)16;
        i64 inItems[16];
        i64 doneItems[16];
        bool full[16];
        // The time each worker was busy on its doneItems: from a tile out to
        // an idle worker, or the last tile in, to the next tile in. Idle time
        // is not counted, so a slow device that waited behind a fast one is
        // not rated slower still for the waiting. The run's own share of
        // both, for gParWorkerRate; mark is where the worker's clock runs from.
        i64 busyUs[16];
        i64 mark[16];
        i64 runItems[16];
        i64 runBusy[16];
        // The items and the first take behind gParTileRate, which sizes the
        // next run's tiles: over the wall time since the first take, so the
        // size settles after a few runs and the workers' buffers are kept.
        i64 wallItems[16];
        i64 firstTake[16];
        for (u32 i = (u32)0; i < nw; i = i + (u32)1)
            {
            inItems[i] = (i64)0;
            doneItems[i] = (i64)0;
            busyUs[i] = (i64)0;
            mark[i] = (i64)0;
            runItems[i] = (i64)0;
            runBusy[i] = (i64)0;
            wallItems[i] = (i64)0;
            firstTake[i] = (i64)0;
            }
        // The workers' rates are seeded from auto's measurements of the block
        // at this size, where it has them (the CPU's, the single GPU's and
        // the remote set's; a second local card takes the first's and
        // corrects itself from its tiles).
        // Unmeasured, an idle worker is given a tile before anything and a
        // busy one waits behind every measured one — and the CPU pool runs
        // each tile on ONE lane, so a GPU-sized tile there is a run of its
        // own: mandel_deep's 2M items took 10 s on a lane beside the GPUs'
        // 15 ms for the rest, every run of the all-devices set. Seeded, the
        // pool is offered a tile only when it would finish it before the
        // GPUs' queues would, which for a block the GPU wins by a hundredfold
        // is never.
        bool isCpuW[16];
        for (u32 i = (u32)0; i < nw; i = i + (u32)1)
            isCpuW[i] = ((ParWorker*)ws.get(i)).identity().equals(String.withCString("cpu"));
        // A remote GPU is seeded from auto's run of the remote set where that
        // set is the one remote worker: given the local GPU's rate instead,
        // a remote RTX 5080 beside an integrated GPU started out as slow as
        // the integrated one, and its fast tiles barely moved that average
        // within the run (md5: 30 ms on both against 3.3 on the 5080 alone).
        if (gParMeasN[bi] > (i64)0)
            for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                {
                bool remoteW = ((ParWorker*)ws.get(i)).identity().hasPrefix(String.withCString("remote:"));
                i64 us = isCpuW[i] ? gParCpuUs[bi]
                       : !remoteW ? gParGpuUs[bi]
                       : gParRemoteWorkers == (u32)1 && gParRemUs[bi] < ((i64)1 << (i64)50) ? gParRemUs[bi] : (i64)-1;
                if (us > (i64)0)
                    {
                    doneItems[i] = gParMeasN[bi];
                    busyUs[i] = us;
                    wallItems[i] = gParMeasN[bi];
                    firstTake[i] = ParDevice.nowUs() - us;
                    }
                }
        // A probed block's rates seed the workers auto never measured (every
        // remote, a second card): the prior the probe left.
        for (u32 i = (u32)0; i < nw; i = i + (u32)1)
            {
            if (doneItems[i] != (i64)0 || _probeWorker != (ParWorker*)0)
                continue;
            i64 pk = (i64)0;
            i64 ps = (i64)0;
            i64 pr = (i64)0;
            if (ParDevice.probePrior(proto, ((ParWorker*)ws.get(i)).identity(), &pk, &ps, &pr) && pr > (i64)0)
                {
                doneItems[i] = n;
                busyUs[i] = (n << (i64)10) / pr;
                wallItems[i] = n;
                firstTake[i] = ParDevice.nowUs() - busyUs[i];
                if (ParDevice.tracing())
                    Log.info("par: %s: %s seeded from the probe (%ld items/ms)", ParDevice.shown(proto.parName()), ((ParWorker*)ws.get(i)).identity().cString(), pr * (i64)1000 >> (i64)10);
                }
            }
        // A worker the queue has run this block on before starts from its
        // rate then, ahead of auto's and the probe's whole-block figures:
        // it is this worker's own rate on tiles, where auto's single GPU
        // stands for every local card. A slow device then waits behind a
        // fast one from the first tile of the run, and gets a tile only when
        // it would finish it first.
        if (_probeWorker == (ParWorker*)0)
            for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                {
                u32 pi = ParTiles.poolIndex((ParWorker*)ws.get(i));
                if (pi >= (u32)16 || gParWorkerRate[bi * (u32)16 + pi] <= (i64)0)
                    continue;
                doneItems[i] = n;
                busyUs[i] = (n << (i64)10) / gParWorkerRate[bi * (u32)16 + pi];
                }
        back = ntiles - (i64)1;
        ParTrace.begin(proto.parName(), ws, n, ntiles);
        // Tiles a worker took and lost (its connection died) go out again,
        // before the ones not yet handed out: a tile is idempotent.
        Array* again = new Array();
        i64 reissued = (i64)0;
        while (folded < ntiles)
            {
            for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                {
                full[i] = false;
                Array* lostT = ((ParWorker*)ws.get(i)).lost();
                if (lostT == (Array*)0)
                    continue;
                for (u32 k = (u32)0; k < lostT.count(); k = k + (u32)1)
                    {
                    ParTile* lt = (ParTile*)lostT.get(k);
                    if (lt.dirty)
                        parLostInPlace(((ParWorker*)ws.get(i)).identity());
                    lt.done = false;
                    lt.worker = (ParWorker*)0;
                    lt.partial = (ParChunk*)0;
                    inFlight = inFlight - (u32)1;
                    inItems[i] = inItems[i] - (lt.hi - lt.lo);
                    again.add((Object*)lt);
                    ParTrace.again(lt);
                    reissued = reissued + (i64)1;
                    }
                }
            while (next <= back || again.count() > (u32)0)
                {
                bool fromAgain = again.count() > (u32)0;
                ParTile* ptFront = fromAgain ? (ParTile*)again.get((u32)0) : (ParTile*)tiles.get((u32)next);
                ParTile* ptBack = fromAgain ? ptFront : (ParTile*)tiles.get((u32)back);
                i64 now = ParDevice.nowUs();
                i64 best = (i64)-1;
                i64 bestAt = (i64)0;
                bool bestBack = false;
                // A measured worker under half the fastest one's rate takes
                // its tiles from the back of the list, where the tail's tiles
                // are the smallest: its tiles are then sized nearer its rate,
                // and the tiles where the work starts, which a block's cheap
                // edges often are, go to the fast one first. The tiles are
                // the same either way and fold in list order.
                i64 fastest = (i64)0;
                for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                    if (doneItems[i] > (i64)0 && busyUs[i] > (i64)0 && (doneItems[i] << (i64)10) / busyUs[i] > fastest)
                        fastest = (doneItems[i] << (i64)10) / busyUs[i];
                // A fast GPU worker that is idle is served first, so its tile
                // is not issued after a slow one's.
                bool idleFast = false;
                for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                    if (!isCpuW[i] && !full[i] && inItems[i] == (i64)0 && ((ParWorker*)ws.get(i)).ready(now) &&
                        !(doneItems[i] > (i64)0 && busyUs[i] > (i64)0 && ((doneItems[i] << (i64)10) / busyUs[i]) * (i64)2 < fastest))
                        idleFast = true;
                // The soonest a worker already at its depth would finish this
                // tile: when that beats every worker with room, the tile waits
                // for it rather than going to a slower one. Without this the
                // CPU pool, last in the list, was handed a tile the moment
                // both GPUs were full — a run of its own on one lane.
                i64 fullAt = (i64)-1;
                // The best measured rate among the GPU workers, as us per
                // item scaled by 2^20, for the CPU pool's prior below.
                i64 gpuUsPerItem = (i64)-1;
                for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                    if (!isCpuW[i] && doneItems[i] != (i64)0)
                        {
                        i64 elapsed = busyUs[i] < (i64)1 ? (i64)1 : busyUs[i];
                        i64 r = (elapsed << (i64)20) / doneItems[i];
                        if (gpuUsPerItem < (i64)0 || r < gpuUsPerItem)
                            gpuUsPerItem = r;
                        }
                // Whether any GPU worker can still take a tile: with none (the
                // only one a remote that died before finishing a tile, say),
                // the CPU pool is not held back for a GPU rate that will never
                // come, or nothing would take the work.
                bool gpuUsable = false;
                for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                    if (!isCpuW[i] && ((ParWorker*)ws.get(i)).ready(now))
                        gpuUsable = true;
                for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                    {
                    // Not available this round (a remote worker too loaded, say):
                    // skipped now, offered again next round once it is ready.
                    if (!((ParWorker*)ws.get(i)).ready(now))
                        continue;
                    bool fromBack = !fromAgain && doneItems[i] > (i64)0 && busyUs[i] > (i64)0 &&
                                    ((doneItems[i] << (i64)10) / busyUs[i]) * (i64)2 < fastest;
                    if (fromBack && idleFast)
                        continue;
                    ParTile* pt = fromBack ? ptBack : ptFront;
                    i64 items = pt.hi - pt.lo;
                    i64 at;
                    if (doneItems[i] == (i64)0 && isCpuW[i] && nw > (u32)1 && gpuUsable)
                        {
                        // The CPU pool unmeasured beside GPUs: never first (a
                        // GPU-sized tile on one lane is a run of its own), and
                        // until a GPU is measured not at all; then it is taken
                        // as a hundred times slower than the best GPU for a
                        // block that computes, twice as slow for one that
                        // moves memory, until its own tiles say otherwise.
                        if (gpuUsPerItem < (i64)0)
                            continue;
                        i64 k = ParDevice.computeBound(l) ? (i64)100 : (i64)2;
                        at = (i64)2 + (((inItems[i] + items) * gpuUsPerItem) >> (i64)20) * k;
                        }
                    else if (doneItems[i] == (i64)0)
                        // Unmeasured: an idle one is tried before anything; a
                        // busy one waits its turn behind every measured one.
                        at = inItems[i] == (i64)0 ? (i64)0 : (i64)1 << (i64)60;
                    else
                        {
                        i64 elapsed = busyUs[i] < (i64)1 ? (i64)1 : busyUs[i];
                        at = (i64)2 + (inItems[i] + items) * elapsed / doneItems[i];
                        // A remote whose daemon holds this tile's slices
                        // already skips their upload (its cache).
                        at = at - ((ParWorker*)ws.get(i)).cachedSaving(pt);
                        if (at < (i64)2) at = (i64)2;
                        }
                    if (full[i])
                        {
                        if (doneItems[i] != (i64)0 && (fullAt < (i64)0 || at < fullAt))
                            fullAt = at;
                        continue;
                        }
                    if (best < (i64)0 || at < bestAt)
                        {
                        best = (i64)i;
                        bestAt = at;
                        bestBack = fromBack;
                        }
                    }
                if (best < (i64)0)
                    break;
                ParTile* pt = bestBack ? ptBack : ptFront;
                i64 items = pt.hi - pt.lo;
                // A worker at its depth would finish the tile first. It
                // waits for that worker unless the slower one would finish
                // it, with a quarter to spare, before the measured workers
                // could finish everything left without it: then the tile
                // shortens the run. Comparing with the faster worker's next
                // tile alone starved an integrated GPU beside a remote RTX
                // 5080 on mandel_deep, where its share is a quarter.
                if (fullAt >= (i64)0 && fullAt < bestAt)
                    {
                    i64 remain = next <= back ? ((ParTile*)tiles.get((u32)back)).hi - ((ParTile*)tiles.get((u32)next)).lo : (i64)0;
                    for (u32 k = (u32)0; k < again.count(); k = k + (u32)1)
                        remain = remain + (((ParTile*)again.get(k)).hi - ((ParTile*)again.get(k)).lo);
                    i64 rateSum = (i64)0;
                    i64 held = (i64)0;
                    for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                        if ((i64)i != best && doneItems[i] > (i64)0 && busyUs[i] > (i64)0 && !((ParWorker*)ws.get(i)).dead())
                            {
                            rateSum = rateSum + (doneItems[i] << (i64)10) / busyUs[i];
                            held = held + inItems[i];
                            }
                    if (rateSum <= (i64)0 || bestAt * (i64)5 > (((held + remain) << (i64)10) / rateSum) * (i64)4)
                        break;
                    }
                ParWorker* w = (ParWorker*)ws.get((u32)best);
                if (!w.take(pt, proto, src, l))
                    {
                    full[best] = true;
                    continue;
                    }
                if (inItems[best] == (i64)0)
                    mark[best] = now;
                if (firstTake[best] == (i64)0)
                    firstTake[best] = now;
                ParTrace.take((u32)best, pt, bestAt);
                if (ParDevice.tracing())
                    Log.info("par: tile %ld [%ld, %ld) -> %s (would finish in %ld us) at +%ld us",
                             pt.index, pt.lo, pt.hi, w.identity().cString(), bestAt, now - started);
                inItems[best] = inItems[best] + items;
                if (fromAgain)
                    again.removeAt((u32)0);
                else if (bestBack)
                    back = back - (i64)1;
                else
                    next = next + (i64)1;
                inFlight = inFlight + (u32)1;
                }
            // Collect what finished; fold in tile order.
            bool got = false;
            for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                {
                ParWorker* w = (ParWorker*)ws.get(i);
                ParTile* d = w.poll();
                while (d != (ParTile*)0)
                    {
                    got = true;
                    ParTrace.done(i, d);
                    inFlight = inFlight - (u32)1;
                    inItems[i] = inItems[i] - (d.hi - d.lo);
                    doneItems[i] = doneItems[i] + (d.hi - d.lo);
                    i64 t = ParDevice.nowUs();
                    busyUs[i] = busyUs[i] + (t - mark[i]);
                    runBusy[i] = runBusy[i] + (t - mark[i]);
                    runItems[i] = runItems[i] + (d.hi - d.lo);
                    wallItems[i] = wallItems[i] + (d.hi - d.lo);
                    mark[i] = t;
                    d = w.poll();
                    }
                }
            while (folded < ntiles && ((ParTile*)tiles.get((u32)folded)).done)
                {
                ParTile* d = (ParTile*)tiles.get((u32)folded);
                if (d.partial != (ParChunk*)0)
                    proto.merge(d.partial);
                d.partial = (ParChunk*)0;
                folded = folded + (i64)1;
                }
            if (!got && inFlight == (u32)0 && next > back && again.count() == (u32)0 && folded < ntiles)
                break; // nothing in flight and nothing finishing: cannot happen, but do not spin
            // Every tile out is on another machine: wait for one of their
            // results links (or 100 ms) rather than ask again at once.
            if (!got && inFlight > (u32)0)
                waitRemote(ws, &inItems[0]);
            // Tiles remain, nothing is in flight and no worker is ready (every
            // remote in its nimby window, say): wait a little rather than
            // spin, and ask again — unless every worker is gone for good.
            if (!got && inFlight == (u32)0 && (next <= back || again.count() > (u32)0))
                {
                bool anyAlive = false;
                for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                    if (!((ParWorker*)ws.get(i)).dead())
                        anyAlive = true;
                if (!anyAlive)
                    break;
                Thread.sleepMs((u32)1);
                }
            }
        for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
            {
            ((ParWorker*)ws.get(i)).drain();
            ((ParWorker*)ws.get(i)).finish();
            }
        // Tiles no worker finished, because every worker that could take
        // them is gone (a lost GPU with no CPU worker in the set, say), run
        // here on the CPU, so the block is whole.
        i64 onCpu = (i64)0;
        for (i64 k = folded; k < ntiles; k = k + (i64)1)
            {
            ParTile* pt = (ParTile*)tiles.get((u32)k);
            if (pt.done)
                continue;
            if (pt.dirty && pt.worker != (ParWorker*)0)
                parLostInPlace(pt.worker.identity());
            ParChunk* c = proto.copyChunk();
            Par.runCpu(c, pt.lo, pt.hi);
            pt.partial = c;
            pt.done = true;
            onCpu = onCpu + (i64)1;
            }
        while (folded < ntiles)
            {
            ParTile* d = (ParTile*)tiles.get((u32)folded);
            if (d.partial != (ParChunk*)0)
                proto.merge(d.partial);
            d.partial = (ParChunk*)0;
            folded = folded + (i64)1;
            }
        if (onCpu > (i64)0 && ParDevice.reporting())
            Log.info("par: %s: %ld tile(s) run on the CPU after every worker that could take them was lost", ParDevice.shown(proto.parName()), onCpu);
        i64 took = ParDevice.nowUs() - started;
        ParTrace.end(took);
        if (reissued > (i64)0 && ParDevice.reporting())
            Log.info("par: %s: %ld tile(s) re-issued after a worker was lost", ParDevice.shown(proto.parName()), reissued);
        // The fastest worker's rate, for the next run's tile sizing.
        i64 ended = ParDevice.nowUs();
        for (u32 i = (u32)0; i < nw; i = i + (u32)1)
            if (wallItems[i] > (i64)0 && ended > firstTake[i])
                {
                i64 r = (wallItems[i] << (i64)10) / (ended - firstTake[i]);
                if (r > gParTileRate[bi])
                    gParTileRate[bi] = r;
                }
        // Each worker's rate over its own tiles, while it was busy, for the
        // next run; one that ran none this time keeps the rate it had.
        if (_probeWorker == (ParWorker*)0)
            for (u32 i = (u32)0; i < nw; i = i + (u32)1)
                {
                u32 pi = ParTiles.poolIndex((ParWorker*)ws.get(i));
                if (pi < (u32)16 && runItems[i] > (i64)0 && runBusy[i] > (i64)0)
                    {
                    i64 r = (runItems[i] << (i64)10) / runBusy[i];
                    i64 old = gParWorkerRate[bi * (u32)16 + pi];
                    gParWorkerRate[bi * (u32)16 + pi] = old > (i64)0 ? (old + r) / (i64)2 : r;
                    if (ParDevice.tracing())
                        Log.info("par: %s: %s: %ld items in %ld us busy (%ld items/ms)", ParDevice.shown(proto.parName()), ((ParWorker*)ws.get(i)).identity().cString(),
                                 runItems[i], runBusy[i], runItems[i] * (i64)1000 / runBusy[i]);
                    }
                }
        if (ParDevice.reporting())
            {
            String* names = new String();
            for (u32 i = (u32)0; i < ws.count(); i = i + (u32)1)
                {
                if (i > (u32)0) names.appendCString(", ");
                names.append(((ParWorker*)ws.get(i)).identity());
                }
            Log.info("par: %s: %ld items in %ld tiles across %s (%ld us)", ParDevice.shown(proto.parName()), n, ntiles, names.cString(), took);
            }
        // Where the work went: every worker that finished some of it.
        for (u32 i = (u32)0; i < nw; i = i + (u32)1)
            if (doneItems[i] > (i64)0)
                ParDevice.ranAdd(proto, ((ParWorker*)ws.get(i)).identity());
        if (set != (i32)0)
            ParDevice.ranOnSet(proto, set, took);
        return true;
        }
    }
