// ParCuda.xc — runs a `par` block on an NVIDIA GPU through the CUDA driver
// (Windows, and Linux in a dynamically linked program), for Par.run when
// ParDevice chooses the GPU.
//
// The compiler gives each block its kernel as PTX (gpuSource()), printed from
// the block's own chunk method, under the same header line as the Metal
// runtime reads (ParDevice.xc). The driver compiles the PTX for the GPU it
// finds, so a program needs no CUDA toolkit, only the driver: nvcuda.dll
// (Windows) or libcuda.so.1 (Linux) is loaded when a block first asks for the
// GPU, and its entry points are looked up by name, so a machine without one
// runs every block on the CPU.
//
// Each GPU thread runs the method over its own slice of the range. Captured
// arrays and globals are copied in and back; each thread's reductions come
// back as partials, folded in thread order (ParLayout.fold).
#import "ParDevice.xc"
// The tiled matrix kernel, only in a unit that may have a matrix product
// (the driver's PAR_MATMUL) and in libRuntime.
#if PAR_MATMUL
#import "ParGemmGpu.xc"
#endif
#import "ParWorker.xc"     // ParTile and ParWorker: the file stands alone (sema-diff, ast-diff read it so)

#if OS_windows
pointer LoadLibraryA(u8* name);
pointer GetProcAddress(pointer module, u8* name);
#else
pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);
#endif
// The driver's entry point by name, from the library start() loaded.
pointer parCuSym(pointer lib, u8* name)
    {
#if OS_windows
    return GetProcAddress(lib, name);
#else
    return dlsym(lib, name);
#endif
    }
pointer malloc(u64 n);
void free(pointer p);

typedef i32 cuInit_t(u32 flags);
typedef i32 cuDeviceGet_t(i32* dev, i32 ordinal);
typedef i32 cuDeviceGetName_t(u8* name, i32 len, i32 dev);
typedef i32 cuCtxCreate_t(pointer* ctx, u32 flags, i32 dev);
typedef i32 cuModuleLoadDataEx_t(pointer* mod, pointer image, u32 n, pointer options, pointer values);
typedef i32 cuModuleGetFunction_t(pointer* fn, pointer mod, u8* name);
typedef i32 cuModuleGetGlobal_t(u64* dptr, u64* bytes, pointer mod, u8* name);
typedef i32 cuMemAlloc_t(u64* dptr, u64 bytes);
typedef i32 cuMemFree_t(u64 dptr);
typedef i32 cuMemcpyHtoD_t(u64 dst, pointer src, u64 n);
typedef i32 cuMemcpyDtoH_t(pointer dst, u64 src, u64 n);
typedef i32 cuLaunchKernel_t(pointer f, u32 gx, u32 gy, u32 gz, u32 bx, u32 by, u32 bz, u32 shmem,
                             pointer stream, pointer* params, pointer* extra);
typedef i32 cuCtxSynchronize_t(void);
// Step 2 of par-tiles-and-devices.md: streams, events and pinned host memory,
// so a tile's copies overlap another tile's kernel.
typedef i32 cuDeviceGetAttribute_t(i32* value, i32 attrib, i32 dev);
typedef i32 cuStreamCreate_t(pointer* stream, u32 flags);
typedef i32 cuStreamSynchronize_t(pointer stream);
typedef i32 cuEventCreate_t(pointer* event, u32 flags);
typedef i32 cuEventRecord_t(pointer event, pointer stream);
typedef i32 cuEventSynchronize_t(pointer event);
typedef i32 cuEventElapsedTime_t(f32* ms, pointer start, pointer end);
typedef i32 cuEventDestroy_t(pointer event);
typedef i32 cuMemHostAlloc_t(pointer* host, u64 bytes, u32 flags);
typedef i32 cuMemFreeHost_t(pointer host);
typedef i32 cuMemcpyHtoDAsync_t(u64 dst, pointer src, u64 n, pointer stream);
typedef i32 cuMemcpyDtoHAsync_t(pointer dst, u64 src, u64 n, pointer stream);
typedef i32 cuStreamWaitEvent_t(pointer stream, pointer event, u32 flags);
typedef i32 cuMemHostRegister_t(pointer host, u64 bytes, u32 flags);
typedef i32 cuMemHostUnregister_t(pointer host);
typedef i32 cuDeviceGetCount_t(i32* count);
typedef i32 cuCtxSetCurrent_t(pointer ctx);
typedef i32 cuDevicePrimaryCtxRetain_t(pointer* ctx, i32 dev);
typedef i32 cuDevicePrimaryCtxRelease_t(i32 dev);
typedef i32 cuMemGetInfo_t(u64* free, u64* total);
typedef i32 cuEventQuery_t(pointer event);
// The caller's arrays registered as pinned memory, so a tile's copies go
// straight between them and the device with no staging copy on the host:
// registering costs about a millisecond per 64 MB, so only arrays of a
// megabyte and more are registered, and they stay registered across runs
// (a block's arrays are usually the same ones every run). Eight entries,
// the least recently used unregistered to make room.
#define PAR_CU_REG 8
pointer gParCuRegHost[PAR_CU_REG];
i64 gParCuRegLen[PAR_CU_REG];
i64 gParCuRegUsed[PAR_CU_REG];
i64 gParCuRegClock;
// A page-aligned heap block (ParDevice.simdBase: a `simd:` array, or any
// numeric array of 64 KB and more) is registered WHOLE, and its header's
// dealloc slot is given parCudaUnpin, which the runtime calls once with the
// payload before the block goes (rt-freestanding.c, _xtc_dealloc): the
// registration never outlives the memory, where a range held only by this
// cache did. The single-shot path pins its arrays the same way, so its
// copies are DMA rather than a copy into the driver's staging first.
void parCudaUnpin(pointer payload);
// Resident data (par-blocks.md §3): after an upload the runtime WATCHES the
// block — its pages read-only, the first host write faulting and absorbed —
// so a slot that already holds this very block, unwritten since, is not
// sent again, and a run of the same block over the same arrays uploads
// nothing. The host and device copies agree after a copy back as well, so
// the block is watched again then.
i32 _xtc_simd_watch(pointer p);
void _xtc_simd_unwatch(pointer p);
i32 _xtc_simd_dirty(pointer p);
// Resident outputs (#15, XC_PAR_RESIDENT=1; ParDevice keeps the registry):
// after a single-shot run on one CUDA device, an output the run wrote whole
// (a page-aligned block of 1 MB and more, pinned) is not copied back. Its
// slot keeps the only current copy, and a host access fetches it (a DMA into
// the pinned pages, which their protection does not stop). A later run that
// reads it from the same slot finds it there and sends nothing; any other
// use (another slot, the tiled or multi-device paths, a slot taken by
// another array) fetches it first.
Object* gParCuOwner;           // the ParResidentOwner for CUDA's slots
pointer gParCuUpHost[52];      // the host block slot k holds a copy of
i64 gParCuUpLen[52];
i64 gParCuUpGen[52];           // and the block's generation it copied
// Parked copies: residency belonged to a parameter SLOT, so two blocks run in
// turn evicted each other's arrays (slot k of one is slot k of the other) and
// uploaded them every time: 16 MB blocks alternating took 2.5-4.2 ms where
// each alone took 1.35. A slot about to take another block parks the copy it
// holds instead of overwriting it; an upload of a parked block, unwritten
// since, takes the copy back. A copy is in one place at a time (a slot or the
// park), so nothing is shared. At most PAR_CU_PARK of them, the least
// recently used given up first, within a quarter of the card's free memory.
#define PAR_CU_PARK 8
// A resident block whose copy is in park entry p is kept in slot PAR_CU_RES_PARK + p.
#define PAR_CU_RES_PARK 64
pointer gParCuParkHost[8];
i64 gParCuParkLen[8];
i64 gParCuParkGen[8];
u64 gParCuParkDev[8];
i64 gParCuParkCap[8];
i64 gParCuParkUsed[8];         // when it was parked (a counter), for LRU
i64 gParCuParkTick;
// What the tiled path saw in each slot last run (a read-only footprinted
// array): seen again unwritten, it goes up WHOLE once and stays resident
// instead of a slice a tile every run, as the Vulkan worker's wholeAgain.
pointer gParCuSeenHost[52];
i64 gParCuSeenLen[52];
i64 gParCuSeenGen[52];

// The tiled path's streams, events and pinned staging, made on first use and
// kept: one compute stream the kernels queue on in tile order (a kernel that
// folds its partials on the device counts its workgroups in a module
// global, so two of them must not run at once), and per in-flight tile a
// copy stream, two events and two pinned buffers, uploads and downloads.
#define PAR_CU_DEPTH 3
// The driver's entry points, for the workers (a class's static ivars are its own).
cuMemAlloc_t* gCu_alloc;
cuDeviceGetAttribute_t* gCu_attr;
cuCtxCreate_t* gCu_ctxCreate;
cuCtxSetCurrent_t* gCu_ctxSetCurrent;
cuDevicePrimaryCtxRetain_t* gCu_primaryRetain;
cuDevicePrimaryCtxRelease_t* gCu_primaryRelease;
i32 gParCuHeld[16];                     // the devices whose primary context is retained
u32 gParCuHeldN;

typedef void _ParDLPackDeleter_t(pointer managed);

// A DLManagedTensor's own deleter, called with it (as Tensor.xc's).
void parDLPackRelease(pointer managed)
    {
    _ParDLPackDeleter_t* d = *(_ParDLPackDeleter_t**)(pointer)((u8*)managed + 56);
    if (d != (_ParDLPackDeleter_t*)0)
        d(managed);
    }

// Each primary context retained, released (the drain at exit).
void parCuReleaseAll(void)
    {
    for (u32 i = (u32)0; gCu_primaryRelease != (cuDevicePrimaryCtxRelease_t*)0 && i < gParCuHeldN; i = i + (u32)1)
        gCu_primaryRelease(gParCuHeld[i]);
    gParCuHeldN = (u32)0;
    }

// Device `dev`'s primary context, retained and made current on this thread:
// the one the CUDA runtime API and the libraries a program shares device
// memory with use, rather than a context of xc's own. Its flags are left as
// they are (other code shares it); it is released at the process's end.
bool parCuPrimary(i32 dev, pointer* ctx)
    {
    if (gCu_primaryRetain == (cuDevicePrimaryCtxRetain_t*)0 || gCu_ctxSetCurrent == (cuCtxSetCurrent_t*)0)
        return false;
    if (gCu_primaryRetain(ctx, dev) != (i32)0)
        return false;
    if (gParCuHeldN < (u32)16)
        {
        gParCuHeld[gParCuHeldN] = dev;
        gParCuHeldN = gParCuHeldN + (u32)1;
        }
    if (gCu_ctxSetCurrent(*ctx) != (i32)0)
        return false;
    if (gParCuHeldN == (u32)1)
        {
        gParAtExitGpu = &parCuReleaseAll;
        ParDevice.deferHookExit();
        }
    return true;
    }
cuMemGetInfo_t* gCu_memGetInfo;
cuDeviceGet_t* gCu_deviceGet;
cuEventCreate_t* gCu_eventCreate;
cuEventQuery_t* gCu_eventQuery;
cuEventRecord_t* gCu_eventRecord;
cuEventSynchronize_t* gCu_eventSync;
cuEventElapsedTime_t* gCu_eventElapsed;
cuEventDestroy_t* gCu_eventDestroy;
// The divide-by-zero flag words of the deferred runs (#1322), pinned so each
// comes back on the stream after its kernel: one per pending run and one
// more, taken in turn (PAR_DEFER_DEPTH pending at most).
u32* gParCuDeferFlags;
// The words a slot of it holds: a deferred kernel's divide-by-zero flags, one
// a site (#1926).
#define PAR_CU_DZ_WORDS 64
u32 gParCuDeferFlagAt;
cuMemFree_t* gCu_free;
cuModuleGetFunction_t* gCu_getFunction;
cuModuleGetGlobal_t* gCu_getGlobal;
// A fixed-order kernel's tile (#2118 part 3): its par_done counter is set
// past any workgroup count before the launch, so no workgroup folds and the
// partials stay one a 256-item group, and back to 0 after it.
i32 gParCuDoneFar = (i32)1073741824;
i32 gParCuDoneZero;
cuDeviceGetName_t* gCu_getName;
cuMemHostAlloc_t* gCu_hostAlloc;
cuMemFreeHost_t* gCu_hostFree;
cuLaunchKernel_t* gCu_launch;
cuModuleLoadDataEx_t* gCu_load;
cuStreamCreate_t* gCu_streamCreate;
cuStreamWaitEvent_t* gCu_streamWait;
cuMemcpyHtoD_t* gCu_toDevice;
cuMemcpyHtoDAsync_t* gCu_toDeviceAsync;
cuMemcpyDtoHAsync_t* gCu_toHostAsync;

#if OS_windows
// On Windows the driver sees a page-aligned block only through its second
// view (#798, rt-freestanding.c): it is registered, copied to and copied
// from there, while the runtime parks and unparks the program's view. A
// block whose pages are locked by the driver and then made no-access by a
// park left CUDA failing with out of memory now and then (#784). Pointers
// outside every such block pass through unchanged.
pointer parCuView(pointer p)
    {
    pointer b = _xtc_simd_base(p);
    if (b == (pointer)0)
        return p;
    pointer a = _xtc_simd_alias(b);
    if (a == (pointer)0)
        return p;
    return (pointer)((u8*)a + ((u8*)p - (u8*)b));
    }
cuMemcpyDtoH_t* gParCuRawToHost;
cuMemcpyHtoD_t* gParCuRawToDevice;
cuMemcpyDtoHAsync_t* gParCuRawToHostAsync;
cuMemcpyHtoDAsync_t* gParCuRawToDeviceAsync;
cuMemHostRegister_t* gParCuRawRegister;
cuMemHostUnregister_t* gParCuRawUnregister;
i32 parCuToHostV(pointer dst, u64 src, u64 n) { return gParCuRawToHost(parCuView(dst), src, n); }
i32 parCuToDeviceV(u64 dst, pointer src, u64 n) { return gParCuRawToDevice(dst, parCuView(src), n); }
i32 parCuToHostAsyncV(pointer dst, u64 src, u64 n, pointer stream) { return gParCuRawToHostAsync(parCuView(dst), src, n, stream); }
i32 parCuToDeviceAsyncV(u64 dst, pointer src, u64 n, pointer stream) { return gParCuRawToDeviceAsync(dst, parCuView(src), n, stream); }
i32 parCuRegisterV(pointer host, u64 bytes, u32 flags) { return gParCuRawRegister(parCuView(host), bytes, flags); }
i32 parCuUnregisterV(pointer host) { return gParCuRawUnregister(parCuView(host)); }
#endif
pointer gParCuCompute;
pointer gParCuCopy[PAR_CU_DEPTH];
pointer gParCuUpDone[PAR_CU_DEPTH];
pointer gParCuKernelDone[PAR_CU_DEPTH];
pointer gParCuTileDone[PAR_CU_DEPTH];
u8* gParCuUp[PAR_CU_DEPTH];
i64 gParCuUpCap[PAR_CU_DEPTH];
u8* gParCuDown[PAR_CU_DEPTH];
i64 gParCuDownCap[PAR_CU_DEPTH];

// The kernels compiled so far: each gpuSource() pointer and its function.
pointer gParCuSrc[64];
pointer gParCuFn[64];
u32 gParCuKernels;
// Each kernel parameter slot's device memory from the last runs, and its size
// (see upload).
i32 memcmp(pointer a, pointer b, u64 n);
u64 gParCuDev[52];
i64 gParCuCap[52];
// What slot k's device memory holds when a kernel that only reads it put it
// there: the host address, its length and a copy of the bytes (bug 645). The
// next upload of the same bytes from the same place is left out. Any other
// upload to the slot clears it, so the device copy is only trusted while
// nothing else has written there.
pointer gParCuShadowHost[52];
i64 gParCuShadowLen[52];
u8* gParCuShadow[52];

class ParCuda
    {
    static i32 _state;          // 0 not tried, 1 ready, 2 no driver or no GPU
    static String* _identity;   // "cuda:<device name>", for auto's hardware key (ParDevice)
    static pointer _ctx;
    static cuModuleLoadDataEx_t* _load;
    static cuModuleGetFunction_t* _getFunction;
    static cuMemAlloc_t* _alloc;
    static cuMemFree_t* _free;
    static cuMemcpyHtoD_t* _toDevice;
    static cuMemcpyDtoH_t* _toHost;
    static cuLaunchKernel_t* _launch;
    static cuCtxSynchronize_t* _sync;
    static cuDeviceGetAttribute_t* _attr;
    static cuStreamCreate_t* _streamCreate;
    static cuStreamSynchronize_t* _streamSync;
    static cuEventCreate_t* _eventCreate;
    static cuEventRecord_t* _eventRecord;
    static cuEventSynchronize_t* _eventSync;
    static cuMemHostAlloc_t* _hostAlloc;
    static cuMemFreeHost_t* _hostFree;
    static cuMemcpyHtoDAsync_t* _toDeviceAsync;
    static cuMemcpyDtoHAsync_t* _toHostAsync;
    static cuStreamWaitEvent_t* _streamWait;
    static cuMemHostRegister_t* _hostRegister;
    static cuMemHostUnregister_t* _hostUnregister;
    static cuDeviceGet_t* _deviceGet;
    static cuCtxCreate_t* _ctxCreate;
    static cuDeviceGetName_t* _getName;
    static cuDeviceGetCount_t* _deviceGetCount;
    static cuCtxSetCurrent_t* _ctxSetCurrent;
    static cuEventQuery_t* _eventQuery;
    static i32 _dev;            // the device ordinal the context is on
    static i32 _sms;            // its multiprocessor count (0: unknown)
    static i32 _engines;        // its copy engines (1: a copy in and a copy out never overlap)
    static bool _tiles;         // the async entry points were all found

    static bool start(void)
        {
        if (_state != (i32)0)
            return _state == (i32)1;
        _state = (i32)2;
#if OS_windows
        pointer lib = LoadLibraryA("nvcuda.dll");
#else
        pointer lib = dlopen("libcuda.so.1", (i32)2);   // RTLD_NOW
#endif
        if (lib == (pointer)0)
            return false;
        cuInit_t* init = (cuInit_t*)parCuSym(lib, "cuInit");
        cuDeviceGet_t* deviceGet = (cuDeviceGet_t*)parCuSym(lib, "cuDeviceGet");
        cuCtxCreate_t* ctxCreate = (cuCtxCreate_t*)parCuSym(lib, "cuCtxCreate_v2");
        _load = (cuModuleLoadDataEx_t*)parCuSym(lib, "cuModuleLoadDataEx");
        _getFunction = (cuModuleGetFunction_t*)parCuSym(lib, "cuModuleGetFunction");
        gCu_getGlobal = (cuModuleGetGlobal_t*)parCuSym(lib, "cuModuleGetGlobal_v2");
        _alloc = (cuMemAlloc_t*)parCuSym(lib, "cuMemAlloc_v2");
        _free = (cuMemFree_t*)parCuSym(lib, "cuMemFree_v2");
        _toDevice = (cuMemcpyHtoD_t*)parCuSym(lib, "cuMemcpyHtoD_v2");
        _toHost = (cuMemcpyDtoH_t*)parCuSym(lib, "cuMemcpyDtoH_v2");
        _launch = (cuLaunchKernel_t*)parCuSym(lib, "cuLaunchKernel");
        _sync = (cuCtxSynchronize_t*)parCuSym(lib, "cuCtxSynchronize");
        _attr = (cuDeviceGetAttribute_t*)parCuSym(lib, "cuDeviceGetAttribute");
        _streamCreate = (cuStreamCreate_t*)parCuSym(lib, "cuStreamCreate");
        _streamSync = (cuStreamSynchronize_t*)parCuSym(lib, "cuStreamSynchronize");
        _eventCreate = (cuEventCreate_t*)parCuSym(lib, "cuEventCreate");
        _eventRecord = (cuEventRecord_t*)parCuSym(lib, "cuEventRecord");
        _eventSync = (cuEventSynchronize_t*)parCuSym(lib, "cuEventSynchronize");
        _hostAlloc = (cuMemHostAlloc_t*)parCuSym(lib, "cuMemHostAlloc");
        _hostFree = (cuMemFreeHost_t*)parCuSym(lib, "cuMemFreeHost");
        _toDeviceAsync = (cuMemcpyHtoDAsync_t*)parCuSym(lib, "cuMemcpyHtoDAsync_v2");
        _toHostAsync = (cuMemcpyDtoHAsync_t*)parCuSym(lib, "cuMemcpyDtoHAsync_v2");
        _streamWait = (cuStreamWaitEvent_t*)parCuSym(lib, "cuStreamWaitEvent");
        _hostRegister = (cuMemHostRegister_t*)parCuSym(lib, "cuMemHostRegister_v2");
        _hostUnregister = (cuMemHostUnregister_t*)parCuSym(lib, "cuMemHostUnregister");
        _deviceGet = deviceGet;
        _ctxCreate = ctxCreate;
        _getName = (cuDeviceGetName_t*)parCuSym(lib, "cuDeviceGetName");
        _deviceGetCount = (cuDeviceGetCount_t*)parCuSym(lib, "cuDeviceGetCount");
        _ctxSetCurrent = (cuCtxSetCurrent_t*)parCuSym(lib, "cuCtxSetCurrent");
        gCu_ctxSetCurrent = _ctxSetCurrent;
        gCu_primaryRetain = (cuDevicePrimaryCtxRetain_t*)parCuSym(lib, "cuDevicePrimaryCtxRetain");
        gCu_primaryRelease = (cuDevicePrimaryCtxRelease_t*)parCuSym(lib, "cuDevicePrimaryCtxRelease_v2");
        if (gCu_primaryRelease == (cuDevicePrimaryCtxRelease_t*)0)
            gCu_primaryRelease = (cuDevicePrimaryCtxRelease_t*)parCuSym(lib, "cuDevicePrimaryCtxRelease");
        gCu_memGetInfo = (cuMemGetInfo_t*)parCuSym(lib, "cuMemGetInfo_v2");
        _eventQuery = (cuEventQuery_t*)parCuSym(lib, "cuEventQuery");
        gCu_eventElapsed = (cuEventElapsedTime_t*)parCuSym(lib, "cuEventElapsedTime");
        gCu_eventDestroy = (cuEventDestroy_t*)parCuSym(lib, "cuEventDestroy_v2");
        // Without the whole set the runtime stays single shot; the driver's
        // API has had all of them since CUDA 4, so this is defensive.
        _tiles = _attr != (cuDeviceGetAttribute_t*)0 && _streamCreate != (cuStreamCreate_t*)0 &&
                 _streamSync != (cuStreamSynchronize_t*)0 && _eventCreate != (cuEventCreate_t*)0 &&
                 _eventRecord != (cuEventRecord_t*)0 && _eventSync != (cuEventSynchronize_t*)0 &&
                 _hostAlloc != (cuMemHostAlloc_t*)0 && _hostFree != (cuMemFreeHost_t*)0 &&
                 _toDeviceAsync != (cuMemcpyHtoDAsync_t*)0 && _toHostAsync != (cuMemcpyDtoHAsync_t*)0 &&
                 _streamWait != (cuStreamWaitEvent_t*)0;
        if (init == (cuInit_t*)0 || deviceGet == (cuDeviceGet_t*)0 || gCu_primaryRetain == (cuDevicePrimaryCtxRetain_t*)0 ||
            _load == (cuModuleLoadDataEx_t*)0 || _getFunction == (cuModuleGetFunction_t*)0 ||
            _alloc == (cuMemAlloc_t*)0 || _free == (cuMemFree_t*)0 || _toDevice == (cuMemcpyHtoD_t*)0 ||
            _toHost == (cuMemcpyDtoH_t*)0 || _launch == (cuLaunchKernel_t*)0 ||
            _sync == (cuCtxSynchronize_t*)0)
            return false;
        i32 dev = (i32)0;
        pointer ctx = (pointer)0;
        if (init((u32)0) != (i32)0 || deviceGet(&dev, (i32)0) != (i32)0 || !parCuPrimary(dev, &ctx))
            return false;
        _ctx = ctx;
        _dev = dev;
        _sms = (i32)0;
        i32 sms = (i32)0;
        if (_attr != (cuDeviceGetAttribute_t*)0 && _attr(&sms, (i32)16, dev) == (i32)0)   // CU_DEVICE_ATTRIBUTE_MULTIPROCESSOR_COUNT
            _sms = sms;
        _engines = (i32)0;
        i32 eng = (i32)0;
        if (_attr != (cuDeviceGetAttribute_t*)0 && _attr(&eng, (i32)40, dev) == (i32)0)   // CU_DEVICE_ATTRIBUTE_ASYNC_ENGINE_COUNT
            _engines = eng;
        _identity = String.withCString("cuda:");
        cuDeviceGetName_t* getName = (cuDeviceGetName_t*)parCuSym(lib, "cuDeviceGetName");
        u8 nm[256];
        nm[0] = (u8)0;
        if (getName != (cuDeviceGetName_t*)0 && getName(&nm[0], (i32)255, dev) == (i32)0)
            _identity.appendCString(&nm[0]);
#if OS_windows
        if (gParCuRawToHost == (cuMemcpyDtoH_t*)0)
            {
            gParCuRawToHost = _toHost;
            gParCuRawToDevice = _toDevice;
            gParCuRawToHostAsync = _toHostAsync;
            gParCuRawToDeviceAsync = _toDeviceAsync;
            gParCuRawRegister = _hostRegister;
            gParCuRawUnregister = _hostUnregister;
            _toHost = &parCuToHostV;
            _toDevice = &parCuToDeviceV;
            if (_toHostAsync != (cuMemcpyDtoHAsync_t*)0) _toHostAsync = &parCuToHostAsyncV;
            if (_toDeviceAsync != (cuMemcpyHtoDAsync_t*)0) _toDeviceAsync = &parCuToDeviceAsyncV;
            if (_hostRegister != (cuMemHostRegister_t*)0) _hostRegister = &parCuRegisterV;
            if (_hostUnregister != (cuMemHostUnregister_t*)0) _hostUnregister = &parCuUnregisterV;
            }
#endif
        gCu_alloc = _alloc;
        gCu_attr = _attr;
        gCu_ctxCreate = _ctxCreate;
        gCu_ctxSetCurrent = _ctxSetCurrent;
        gCu_deviceGet = _deviceGet;
        gCu_eventCreate = _eventCreate;
        gCu_eventQuery = _eventQuery;
        gCu_eventRecord = _eventRecord;
        gCu_eventSync = _eventSync;
        gCu_free = _free;
        gCu_getFunction = _getFunction;
        gCu_getName = _getName;
        gCu_hostAlloc = _hostAlloc;
        gCu_hostFree = _hostFree;
        gCu_launch = _launch;
        gCu_load = _load;
        gCu_streamCreate = _streamCreate;
        gCu_streamWait = _streamWait;
        gCu_toDevice = _toDevice;
        gCu_toDeviceAsync = _toDeviceAsync;
        gCu_toHostAsync = _toHostAsync;
        _state = (i32)1;
        gParGpuDiscrete = true;     // a CUDA card is across the bus
        if (ParDevice.reporting())
            Log.info("par: CUDA device 0 is %s, %d multiprocessors, %d copy engine(s)", _identity.cString(), _sms, _engines);
        return true;
        }

    // The GPU, for the hardware key auto's learned choices are kept under, or
    // "" when CUDA has none.
    // ── DLPack tensors in CUDA memory (#774) ──
    // The DLManagedTensor at `managed`, if its memory is only this program's
    // CUDA device's (kDLCUDA), adopted without a copy: the owner of it and of
    // the host range standing for it (ParDevice.adoptExternal), whose last
    // release gives both back. Null with *why empty for memory the CPU
    // addresses; null with the reason in *why, the tensor released, for a
    // device this runtime does not run blocks on.
    static Object* dlpackAdopt(pointer managed, String** why)
        {
        *why = (String*)0;
        u8* m = (u8*)managed;
        i32 type = *(i32*)(pointer)(m + 8);
        i32 id = *(i32*)(pointer)(m + 12);
        if (type != (i32)2)
            return (Object*)0;
        if (!start())
            *why = String.withFormat("a tensor on CUDA device %d, and this program has no CUDA device", id);
        else if (id != _dev)
            *why = String.withFormat("a tensor on CUDA device %d: par runs a block on CUDA device %d", id, _dev);
        ParDLPackOwner* o = (ParDLPackOwner*)0;
        if (*why == (String*)0)
            {
            u8* data = *(u8**)(pointer)m;
            i32 ndim = *(i32*)(pointer)(m + 16);
            u64 bytesEach = (u64)m[21] / (u64)8;
            i64* shape = *(i64**)(pointer)(m + 24);
            i64* strides = *(i64**)(pointer)(m + 32);
            u64 boff = *(u64*)(pointer)(m + 40);
            // The elements' span: the last one's offset plus one, row major
            // where no strides are given.
            u64 span = 1;
            u64 st = 1;
            i32 k = ndim;
            while (k > (i32)0 && span != (u64)0)
                {
                k = k - (i32)1;
                u64 n = shape[k] < (i64)0 ? (u64)0 : (u64)shape[k];
                u64 sk = strides != (i64*)0 ? (u64)strides[k] : st;
                if (n == (u64)0)
                    span = 0;
                else
                    span = span + (n - (u64)1) * sk;
                st = st * n;
                }
            if (bytesEach == (u64)0)
                bytesEach = 1;
            pointer host = ParDevice.adoptExternal((u64)data + boff, (i64)(span * bytesEach), id);
            if (host == (pointer)0)
                *why = String.withFormat("a tensor on CUDA device %d that par could not take (%lu bytes)", id, span * bytesEach);
            else
                {
                o = new ParDLPackOwner();
                o.managed = managed;
                o.host = host;
                }
            }
        if (o == (ParDLPackOwner*)0)
            {
            parDLPackRelease(managed);
            return (Object*)0;
            }
        return (Object*)o;
        }

    // The host range an adopted tensor's owner stands for it with.
    static pointer dlpackHost(Object* owner)
        {
        return ((ParDLPackOwner*)owner).host;
        }

    // A DLManagedTensor made of a tensor (Tensor.toDLPack) whose elements
    // are in a device-only range: it names the device memory, on its device,
    // instead of the range.
    static void dlpackDevice(pointer managed)
        {
        u8* m = (u8*)managed;
        pointer data = *(pointer*)(pointer)m;
        i32 ord = ParDevice.externalOrdinal(data);
        if (ord < (i32)0)
            return;
        *(u64*)(pointer)m = ParDevice.externalDevice(data, ord);
        *(i32*)(pointer)(m + 8) = (i32)2;
        *(i32*)(pointer)(m + 12) = ord;
        }

    static String* identity(void)
        {
        if (!start() || _identity == (String*)0)
            return String.withCString("");
        return _identity;
        }

    // The compiled kernel for a source, made once (nil if it did not compile).
    static pointer function(u8* src)
        {
        for (u32 i = (u32)0; i < gParCuKernels; i = i + (u32)1)
            if (gParCuSrc[i] == (pointer)src)
                return gParCuFn[i];
        pointer mod = (pointer)0;
        pointer fn = (pointer)0;
        // The JIT's error log: CU_JIT_ERROR_LOG_BUFFER (5) and its size (6).
        u8 log[2048];
        log[0] = (u8)0;
        u32 opts[2];
        opts[0] = (u32)5;
        opts[1] = (u32)6;
        pointer vals[2];
        vals[0] = (pointer)&log[0];
        vals[1] = (pointer)(u64)2048;
        i32 rc = _load(&mod, (pointer)src, (u32)2, (pointer)&opts[0], (pointer)&vals[0]);
        if (rc == (i32)0)
            rc = _getFunction(&fn, mod, "par_kernel");
        if (rc != (i32)0)
            {
            Log.error("par: the GPU kernel did not compile, running on the CPU: CUDA error %d: %s", rc, &log[0]);
            fn = (pointer)0;
            }
        if (gParCuKernels < (u32)64)
            {
            gParCuSrc[gParCuKernels] = (pointer)src;
            gParCuFn[gParCuKernels] = fn;
            gParCuKernels = gParCuKernels + (u32)1;
            }
        return fn;
        }

    // The park entry holding this block's copy at this generation, or -1. A
    // copy of the block at an older generation is stale: given up here.
    static i32 parkedAt(pointer host, i64 bytes, i64 gen)
        {
        for (i32 p = (i32)0; p < (i32)PAR_CU_PARK; p = p + (i32)1)
            {
            if (gParCuParkHost[p] != host || gParCuParkDev[p] == (u64)0)
                continue;
            if (gParCuParkLen[p] == bytes && gParCuParkGen[p] == gen)
                return p;
            _free(gParCuParkDev[p]);
            gParCuParkHost[p] = (pointer)0;
            gParCuParkDev[p] = (u64)0;
            gParCuParkCap[p] = (i64)0;
            }
        return (i32)-1;
        }

    // The block resident in slot k, about to take another block, kept on the
    // device in the park instead of copied back (#846): an output replaced
    // by the next result (`e = a * 2.0` again) is often freed before anything
    // reads it. False when the park cannot take it; the caller fetches it.
    static bool parkResident(u32 k, pointer res)
        {
        u64 d = gParCuDev[k];
        if (gParCuUpHost[k] != res || d == (u64)0)
            return false;
        ParCuda.parkSlot(k);
        // The entry that took this slot's memory: another entry may hold a
        // block freed before that had the same address.
        for (u32 p = (u32)0; p < (u32)PAR_CU_PARK; p = p + (u32)1)
            if (gParCuParkDev[p] == d && gParCuParkHost[p] == res)
                {
                ParDevice.residentMoved(res, (u32)PAR_CU_RES_PARK + p);
                return true;
                }
        return false;
        }

    // Slot k's watched copy into the park (the least recently parked entry
    // given up for it, and others while the park is over its budget); the
    // slot is left with no device memory. A slot with no watched copy, or a
    // copy the budget cannot hold, keeps its memory to be reused.
    static void parkSlot(u32 k)
        {
        if (gParCuDev[k] == (u64)0 || gParCuUpHost[k] == (pointer)0)
            return;
        i64 budget = (i64)0;
        u64 memFree = (u64)0;
        u64 memTotal = (u64)0;
        if (gCu_memGetInfo != (cuMemGetInfo_t*)0 && gCu_memGetInfo(&memFree, &memTotal) == (i32)0)
            budget = (i64)(memFree >> (u64)2);
        i64 held = (i64)0;
        for (i32 p = (i32)0; p < (i32)PAR_CU_PARK; p = p + (i32)1)
            held = held + gParCuParkCap[p];
        // Give up the oldest until there is a free entry and room.
        while (true)
            {
            i32 freeAt = (i32)-1;
            i32 oldest = (i32)-1;
            for (i32 p = (i32)0; p < (i32)PAR_CU_PARK; p = p + (i32)1)
                {
                if (gParCuParkDev[p] == (u64)0)
                    {
                    if (freeAt < (i32)0)
                        freeAt = p;
                    }
                else if (oldest < (i32)0 || gParCuParkUsed[p] < gParCuParkUsed[oldest])
                    oldest = p;
                }
            if (freeAt >= (i32)0 && held + gParCuCap[k] <= budget)
                {
                gParCuParkTick = gParCuParkTick + (i64)1;
                gParCuParkHost[freeAt] = gParCuUpHost[k];
                gParCuParkLen[freeAt] = gParCuUpLen[k];
                gParCuParkGen[freeAt] = gParCuUpGen[k];
                gParCuParkDev[freeAt] = gParCuDev[k];
                gParCuParkCap[freeAt] = gParCuCap[k];
                gParCuParkUsed[freeAt] = gParCuParkTick;
                gParCuDev[k] = (u64)0;
                gParCuCap[k] = (i64)0;
                gParCuUpHost[k] = (pointer)0;
                gParCuUpLen[k] = (i64)0;
                return;
                }
            if (oldest < (i32)0)
                return;   // nothing to give up: the slot keeps its memory
            // A block resident in this entry has its only copy here: back
            // to the host first (#846).
            pointer kept = ParDevice.residentIn(owner(), (u32)PAR_CU_RES_PARK + (u32)oldest);
            if (kept != (pointer)0)
                ParDevice.fetchResident(kept, false);
            held = held - gParCuParkCap[oldest];
            _free(gParCuParkDev[oldest]);
            gParCuParkHost[oldest] = (pointer)0;
            gParCuParkDev[oldest] = (u64)0;
            gParCuParkCap[oldest] = (i64)0;
            }
        }

    // Parameter slots i and j trade their device memory and what each knows
    // of its contents, and the blocks kept in them follow: a block kept in
    // one slot that the next run binds at another is then where that run
    // binds it, with nothing copied (as Vulkan's swapSlots, #1444). Fetched
    // and sent again instead, a chain whose second block reads what the
    // first kept moved the array over the bus twice a run (#862).
    static void swapSlots(u32 i, u32 j)
        {
        pointer ki = ParDevice.residentIn(owner(), i);
        pointer kj = ParDevice.residentIn(owner(), j);
        u64 d = gParCuDev[i]; gParCuDev[i] = gParCuDev[j]; gParCuDev[j] = d;
        i64 c = gParCuCap[i]; gParCuCap[i] = gParCuCap[j]; gParCuCap[j] = c;
        pointer h = gParCuUpHost[i]; gParCuUpHost[i] = gParCuUpHost[j]; gParCuUpHost[j] = h;
        c = gParCuUpLen[i]; gParCuUpLen[i] = gParCuUpLen[j]; gParCuUpLen[j] = c;
        c = gParCuUpGen[i]; gParCuUpGen[i] = gParCuUpGen[j]; gParCuUpGen[j] = c;
        h = gParCuShadowHost[i]; gParCuShadowHost[i] = gParCuShadowHost[j]; gParCuShadowHost[j] = h;
        c = gParCuShadowLen[i]; gParCuShadowLen[i] = gParCuShadowLen[j]; gParCuShadowLen[j] = c;
        u8* m = gParCuShadow[i]; gParCuShadow[i] = gParCuShadow[j]; gParCuShadow[j] = m;
        h = gParCuSeenHost[i]; gParCuSeenHost[i] = gParCuSeenHost[j]; gParCuSeenHost[j] = h;
        c = gParCuSeenLen[i]; gParCuSeenLen[i] = gParCuSeenLen[j]; gParCuSeenLen[j] = c;
        c = gParCuSeenGen[i]; gParCuSeenGen[i] = gParCuSeenGen[j]; gParCuSeenGen[j] = c;
        if (ki != (pointer)0)
            ParDevice.residentMoved(ki, j);
        if (kj != (pointer)0)
            ParDevice.residentMoved(kj, i);
        if (ParDevice.reporting())
            Log.info("par: a block kept on the GPU moves from parameter %u to %u", j, i);
        }

    // A block kept in park entry p back into parameter slot k, device memory
    // and all (#862): what slot k holds goes aside first, as when it takes
    // another block. A kept block the next run binds was set aside when a
    // run between used its slot; fetched back and sent up again instead, a
    // chain moved it over the bus twice a run.
    static void unparkInto(u32 k, u32 p, pointer want)
        {
        pointer res = ParDevice.residentIn(owner(), k);
        if (res != (pointer)0 && !ParCuda.parkResident(k, res))
            ParDevice.fetchResident(res, false);
        ParCuda.parkSlot(k);
        // The park may have given up the entry to make room: then the block
        // was fetched (parkSlot does that for a kept block), and nothing moves.
        if (gParCuParkHost[p] != want || gParCuParkDev[p] == (u64)0)
            return;
        if (gParCuDev[k] != (u64)0)
            _free(gParCuDev[k]);
        gParCuDev[k] = gParCuParkDev[p];
        gParCuCap[k] = gParCuParkCap[p];
        gParCuUpHost[k] = want;
        gParCuUpLen[k] = gParCuParkLen[p];
        gParCuUpGen[k] = gParCuParkGen[p];
        gParCuParkHost[p] = (pointer)0;
        gParCuParkDev[p] = (u64)0;
        gParCuParkCap[p] = (i64)0;
        ParDevice.residentMoved(want, k);
        if (ParDevice.reporting())
            Log.info("par: a block kept on the GPU comes back from the park to parameter %u", k);
        }

    // Device memory for a parameter slot, bytes long (#1800): when the card
    // has no room (or XC_PAR_DEVICE_CAP's test budget would be passed), the
    // parked copies of unchanged inputs go first (nothing to copy back), then
    // the block kept on the GPU whose use is longest ago, and not bound by
    // this run so far, goes back to the host and its memory is freed; the
    // allocation is tried again until it is made or nothing is left. 0 then.
    static u64 deviceAlloc(i64 bytes)
        {
        for (;;)
            {
            i64 cap = ParDevice.deviceCap();
            i64 held = (i64)0;
            for (u32 k = (u32)0; k < (u32)52; k = k + (u32)1)
                held = held + gParCuCap[k];
            for (u32 p = (u32)0; p < (u32)PAR_CU_PARK; p = p + (u32)1)
                held = held + gParCuParkCap[p];
            u64 d = (u64)0;
            if ((cap <= (i64)0 || held + bytes <= cap) && _alloc(&d, (u64)bytes) == (i32)0)
                return d;
            bool freed = false;
            for (u32 p = (u32)0; p < (u32)PAR_CU_PARK && !freed; p = p + (u32)1)
                if (gParCuParkDev[p] != (u64)0
                    && ParDevice.residentIn(owner(), (u32)PAR_CU_RES_PARK + p) == (pointer)0)
                    {
                    _free(gParCuParkDev[p]);
                    gParCuParkHost[p] = (pointer)0;
                    gParCuParkDev[p] = (u64)0;
                    gParCuParkCap[p] = (i64)0;
                    freed = true;
                    }
            if (freed)
                continue;
            u32 s = (u32)0;
            pointer v = ParDevice.residentVictim(owner(), &s);
            if (v == (pointer)0)
                return (u64)0;
            i64 vb = ParDevice.residentBytes(v);
            ParDevice.fetchResident(v, false);
            if (s >= (u32)PAR_CU_RES_PARK && s < (u32)PAR_CU_RES_PARK + (u32)PAR_CU_PARK)
                {
                u32 p = s - (u32)PAR_CU_RES_PARK;
                if (gParCuParkDev[p] != (u64)0)
                    _free(gParCuParkDev[p]);
                gParCuParkHost[p] = (pointer)0;
                gParCuParkDev[p] = (u64)0;
                gParCuParkCap[p] = (i64)0;
                }
            else if (s < (u32)52)
                {
                if (gParCuDev[s] != (u64)0)
                    _free(gParCuDev[s]);
                gParCuDev[s] = (u64)0;
                gParCuCap[s] = (i64)0;
                gParCuUpHost[s] = (pointer)0;
                gParCuUpLen[s] = (i64)0;
                }
            if (ParDevice.reporting())
                Log.info("par: %ld bytes kept on the GPU copied back to make room", vb);
            }
        }

    // Parameter slot k's device memory, holding a copy of host (or space the
    // kernel fills, when host is nil). Kept for the next run and reused where
    // big enough, as allocating device memory costs more than most blocks.
    static u64 upload(u32 k, pointer host, i64 bytes)
        {
        return uploadKeeping(k, host, bytes, false);
        }

    // As upload, for data the kernel only reads: up to 64 KB of it is
    // remembered, and not sent again while it has not changed.
    static u64 uploadKeeping(u32 k, pointer host, i64 bytes, bool readOnly)
        {
        // A block parked for a pending deferred run (#1322) is not read while
        // the GPU may still write it, and not through a fault inside the
        // driver's copy: the pending runs end first.
        if (host != (pointer)0 && ParDevice.deferHolds(host))
            ParDevice.deferDrain();
        // Resident blocks (#15): this slot's own resident copy is current;
        // another block resident in this slot, or this block resident in
        // another, comes back first.
        pointer res = ParDevice.residentIn(owner(), k);
        if (res != (pointer)0 && res != host && !ParCuda.parkResident(k, res))
            ParDevice.fetchResident(res, false);
        // This block resident in this slot at another size (a run over part
        // of it after a run over all of it) comes back too: the slot's copy
        // is the only current one, and the upload below reads the host's
        // pages, which a DMA reads whatever their protection.
        if (host != (pointer)0 && (res != host || ParDevice.residentBytes(host) != bytes))
            ParDevice.fetchResident(host, false);
        if (host != (pointer)0 && res == host && gParCuUpLen[k] == bytes)
            {
            if (ParDevice.reporting())
                Log.info("par: %ld bytes already on the GPU (kept there)", bytes);
            ParDevice.residentTouch(host);
            return gParCuDev[k];
            }
        bool keep = readOnly && host != (pointer)0 && bytes > (i64)0 && bytes <= (i64)65536;
        if (keep && gParCuDev[k] != (u64)0 && gParCuShadow[k] != (u8*)0 && gParCuShadowHost[k] == host &&
            gParCuShadowLen[k] == bytes && memcmp((pointer)gParCuShadow[k], host, (u64)bytes) == (i32)0)
            return gParCuDev[k];
        if (gParCuShadow[k] != (u8*)0)
            {
            free((pointer)gParCuShadow[k]);
            gParCuShadow[k] = (u8*)0;
            gParCuShadowHost[k] = (pointer)0;
            gParCuShadowLen[k] = (i64)0;
            }
        // Resident: the slot already holds this block, and nothing has
        // written it since (its generation is the one copied): nothing to send.
        i64 gen = bytes >= (i64)65536 ? ParDevice.generation(host) : (i64)-1;
        if (host != (pointer)0 && gParCuDev[k] != (u64)0 && gParCuUpHost[k] == host && gParCuUpLen[k] == bytes &&
            gen != (i64)-1 && gParCuUpGen[k] == gen)
            {
            if (ParDevice.reporting())
                Log.info("par: %ld bytes already on the GPU, unchanged since", bytes);
            return gParCuDev[k];
            }
        // Parked: this block's copy was set aside when its slot took another
        // block. Unwritten since, it comes back (the slot's own copy is
        // parked in its place) instead of going up again.
        if (host != (pointer)0 && gen != (i64)-1)
            {
            i32 p = ParCuda.parkedAt(host, bytes, gen);
            if (p >= (i32)0)
                {
                u64 d = gParCuParkDev[p];
                i64 c = gParCuParkCap[p];
                gParCuParkHost[p] = (pointer)0;
                gParCuParkDev[p] = (u64)0;
                gParCuParkCap[p] = (i64)0;
                ParCuda.parkSlot(k);
                if (gParCuDev[k] != (u64)0)
                    _free(gParCuDev[k]);
                gParCuDev[k] = d;
                gParCuCap[k] = c;
                gParCuUpHost[k] = host;
                gParCuUpLen[k] = bytes;
                gParCuUpGen[k] = gen;
                if (ParDevice.reporting())
                    Log.info("par: %ld bytes already on the GPU (parked), unchanged since", bytes);
                return d;
                }
            }
        // Another block's copy in this slot: parked, not overwritten.
        if (gParCuUpHost[k] != (pointer)0 && gParCuUpHost[k] != host)
            ParCuda.parkSlot(k);
        gParCuUpHost[k] = (pointer)0;
        gParCuUpLen[k] = (i64)0;
        if (gParCuDev[k] == (u64)0 || gParCuCap[k] < bytes)
            {
            if (gParCuDev[k] != (u64)0)
                _free(gParCuDev[k]);
            gParCuDev[k] = (u64)0;
            gParCuCap[k] = (i64)0;
            u64 d = ParCuda.deviceAlloc(bytes);
            if (d == (u64)0)
                return (u64)0;
            gParCuDev[k] = d;
            gParCuCap[k] = bytes;
            }
        if (host != (pointer)0)
            {
            // Pinned where it is a page-aligned block of a megabyte or more:
            // the copy is then a DMA from the caller's memory, not a copy
            // into the driver's staging buffer first.
            pinned(host, bytes);
            _toDevice(gParCuDev[k], host, (u64)bytes);
            // Watched from here: a block (its start) of 64 KB and more.
            if (gen != (i64)-1)
                {
                gParCuUpHost[k] = host;
                gParCuUpLen[k] = bytes;
                gParCuUpGen[k] = gen;
                }
            }
        if (keep)
            {
            gParCuShadow[k] = (u8*)malloc((u64)bytes);
            if (gParCuShadow[k] != (u8*)0)
                {
                memcpy((pointer)gParCuShadow[k], host, (u64)bytes);
                gParCuShadowHost[k] = host;
                gParCuShadowLen[k] = bytes;
                }
            }
        return gParCuDev[k];
        }

    // Whether every array the block touches fits in a quarter of the card's
    // free memory at once (what a single shot needs).
    static bool fitsWhole(ParLayout* l)
        {
        u64 memFree = (u64)0;
        u64 memTotal = (u64)0;
        if (gCu_memGetInfo == (cuMemGetInfo_t*)0 || gCu_memGetInfo(&memFree, &memTotal) != (i32)0)
            return false;
        i64 total = (i64)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            total = total + l.bufLen[i];
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            total = total + l.globLen[i];
        return total <= (i64)(memFree >> (u64)2);
        }

    // Whether the read-only footprinted array of slot q is the one the tiled
    // path saw there last run, unwritten since, and fits what is left of
    // budget (the Vulkan worker's rule).
    static bool wholeAgain(u32 q, pointer host, i64 len, i64* budget)
        {
        i64 gen = len >= (i64)65536 ? ParDevice.generation(host) : (i64)-1;
        bool again = gen != (i64)-1 && gParCuSeenHost[q] == host && gParCuSeenLen[q] == len && gParCuSeenGen[q] == gen;
        gParCuSeenHost[q] = host;
        gParCuSeenLen[q] = len;
        gParCuSeenGen[q] = gen;
        if (!again || len > *budget)
            return false;
        *budget = *budget - len;
        return true;
        }

    // ── tiles (par-tiles-and-devices.md step 2) ────────────────────────────
    //
    // A block whose written buffers all have footprints is run as tiles of
    // the range, each a launch over its own slice with its own copies, so
    // tile t+1's upload and tile t-1's download overlap tile t's kernel. A
    // read-only buffer with no footprint is uploaded whole once (the
    // single-shot path's slot memory); a written one with none keeps the
    // block single shot.

    // Whether the block can be tiled at all: byval (the object and span are
    // launch parameters, so each tile needs no copy of them), every written
    // buffer and global footprinted with k > 0, and every footprinted
    // buffer's element size known.
    static bool tileable(ParLayout* l)
        {
        // A divide-by-zero flag word is bound and read by the single launch.
        if (l.dz != (i64)0)
            return false;
        // An array reduction updates its array in place: one launch (#143).
        if (!_tiles || l.byval == (i64)0 || l.narr > (u32)0)
            return false;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufFp[i] != (i64)0 && (l.bufFpK[i] <= (i64)0 || l.bufElem[i] <= (i64)0))
                return false;
            if (l.bufIn[i] == (i64)0 && l.bufFp[i] == (i64)0)
                return false;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globFp[i] != (i64)0 && (l.globFpK[i] <= (i64)0 || l.globElem[i] <= (i64)0))
                return false;
            if (l.globIn[i] == (i64)0 && l.globFp[i] == (i64)0)
                return false;
            }
        return true;
        }

    // The bytes a tile of `items` work items moves for footprinted buffers,
    // both ways.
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

    // Element range [e0, e1) of a footprinted buffer of `len` bytes that the
    // work items [tlo, thi) touch, clipped to the buffer.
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

    // Whether [host, host+bytes) is registered (pinned), registering it when
    // it is a megabyte or more and the driver has the call. A range already
    // inside a registered one counts.
    // CUDA's ParResidentOwner (#15), made once.
    static Object* owner(void)
        {
        if (gParCuOwner == (Object*)0)
            gParCuOwner = (Object*)new ParCudaResident();
        return gParCuOwner;
        }

    // Copy slot k's resident block back into host (ParCudaResident).
    static bool fetchSlot(u32 k, pointer host, i64 bytes)
        {
        // The host wants what a run wrote: a pending deferred run (#1322)
        // ends, and reports, first (its copy is ordered before this one).
        ParDevice.deferDrain();
        if (_ctxSetCurrent != (cuCtxSetCurrent_t*)0)
            _ctxSetCurrent(_ctx);
        if (k >= (u32)PAR_CU_RES_PARK)
            {
            u32 p = k - (u32)PAR_CU_RES_PARK;
            return p < (u32)PAR_CU_PARK && gParCuParkDev[p] != (u64)0
                   && _toHost(host, gParCuParkDev[p], (u64)bytes) == (i32)0;
            }
        return _toHost(host, gParCuDev[k], (u64)bytes) == (i32)0;
        }

    // Whether CUDA has the block at host registered (pinned): its pages
    // must stay where they are (Vulkan's deferred runs replace a parked
    // block's pages to land their results, #1417).
    static bool registered(pointer host)
        {
        for (u32 i = (u32)0; i < (u32)PAR_CU_REG; i = i + (u32)1)
            if (gParCuRegHost[i] == host)
                return true;
        return false;
        }

    static bool pinned(pointer host, i64 bytes)
        {
        return pinnedFrom(host, bytes, (i64)1 << (i64)20);
        }

    // pinned, for a copy of at least floor bytes: a smaller one goes through
    // the driver's staging, which is about as fast as registering first.
    static bool pinnedFrom(pointer host, i64 bytes, i64 floor)
        {
        if (host == (pointer)0 || bytes <= (i64)0)
            return false;
        gParCuRegClock = gParCuRegClock + (i64)1;
        u64 h = (u64)host;
        for (u32 i = (u32)0; i < (u32)PAR_CU_REG; i = i + (u32)1)
            if (gParCuRegHost[i] != (pointer)0 && h >= (u64)gParCuRegHost[i] &&
                h + (u64)bytes <= (u64)gParCuRegHost[i] + (u64)gParCuRegLen[i])
                {
                gParCuRegUsed[i] = gParCuRegClock;
                return true;
                }
        if (bytes < floor || _hostRegister == (cuMemHostRegister_t*)0 ||
            _hostUnregister == (cuMemHostUnregister_t*)0)
            return false;
        // A page-aligned heap block is registered whole, from its start, and
        // unpinned by the hook when it is freed (parCudaUnpin); a range in
        // anything else (a global) is held by this cache alone.
        // A global array with pages of its own is in the same registry but
        // has no header: the 40 bytes before it are the previous global's, so
        // only a block whose header carries the aligned heap magic is one.
        pointer base = ParDevice.simdBase(host);
        if (base != (pointer)0 && *(u32*)(pointer)((u8*)base - (u64)8) != (u32)$58544F43)
            base = (pointer)0;
        if (base != (pointer)0)
            {
            host = base;
            bytes = Par.spanOf(base, (i64)1, true);
            }
        // A resident block keeps its registration: its fetch is a DMA into
        // pages the CPU cannot touch (#15).
        i32 slot = (i32)-1;
        for (u32 i = (u32)0; i < (u32)PAR_CU_REG; i = i + (u32)1)
            if (!ParDevice.resident(gParCuRegHost[i]) && !ParDevice.deferHolds(gParCuRegHost[i])
                && (slot < (i32)0 || gParCuRegHost[i] == (pointer)0 || gParCuRegUsed[i] < gParCuRegUsed[(u32)slot]))
                slot = (i32)i;
        if (slot < (i32)0)
            return false;
        if (gParCuRegHost[slot] != (pointer)0)
            {
            _hostUnregister(gParCuRegHost[slot]);
            gParCuRegHost[slot] = (pointer)0;
            }
        if (_hostRegister(host, (u64)bytes, (u32)1) != (i32)0)   // CU_MEMHOSTREGISTER_PORTABLE: every context
            return false;
        gParCuRegHost[slot] = host;
        gParCuRegLen[slot] = bytes;
        gParCuRegUsed[slot] = gParCuRegClock;
        if (base != (pointer)0)
            ParDevice.onFree(base, &parCudaUnpin);
        return true;
        }

    // The block at payload is going (its once hook, rt-freestanding.c): its
    // registration goes with it.
    static void unpin(pointer payload)
        {
        // A pending deferred run may still copy into it (#1322): that run
        // ends before the registration goes.
        if (ParDevice.deferHolds(payload))
            ParDevice.deferDrain();
        // A resident block going: nothing to copy back (#15), but its pages
        // are made accessible again for the allocator.
        for (u32 k = (u32)0; k < (u32)52; k = k + (u32)1)
            if (ParDevice.residentIn(owner(), k) == payload)
                {
                gParCuUpHost[k] = (pointer)0;
                gParCuUpLen[k] = (i64)0;
                }
        ParDevice.dropResident(payload);
        // Its parked copies go with it (a later block at the same address
        // must not take them for its own).
        for (u32 p = (u32)0; p < (u32)PAR_CU_PARK; p = p + (u32)1)
            if (gParCuParkHost[p] == payload && gParCuParkDev[p] != (u64)0)
                {
                _free(gParCuParkDev[p]);
                gParCuParkHost[p] = (pointer)0;
                gParCuParkDev[p] = (u64)0;
                gParCuParkCap[p] = (i64)0;
                }
        for (u32 i = (u32)0; i < (u32)PAR_CU_REG; i = i + (u32)1)
            if (gParCuRegHost[i] == payload)
                {
                if (_hostUnregister != (cuMemHostUnregister_t*)0)
                    _hostUnregister(payload);
                gParCuRegHost[i] = (pointer)0;
                gParCuRegLen[i] = (i64)0;
                }
        }

    static bool tileSetup(void)
        {
        if (gParCuCompute != (pointer)0)
            return true;
        if (_streamCreate(&gParCuCompute, (u32)1) != (i32)0)   // CU_STREAM_NON_BLOCKING
            return false;
        for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH; d = d + (u32)1)
            {
            if (_streamCreate(&gParCuCopy[d], (u32)1) != (i32)0)
                return false;
            // CU_EVENT_DISABLE_TIMING (2): these only order work.
            if (_eventCreate(&gParCuUpDone[d], (u32)2) != (i32)0 || _eventCreate(&gParCuKernelDone[d], (u32)2) != (i32)0 ||
                _eventCreate(&gParCuTileDone[d], (u32)2) != (i32)0)
                return false;
            }
        return true;
        }

    // Pinned staging of at least `bytes` for slot d, uploads or downloads.
    static u8* staging(u32 d, bool up, i64 bytes)
        {
        u8* cur = up ? gParCuUp[d] : gParCuDown[d];
        i64 cap = up ? gParCuUpCap[d] : gParCuDownCap[d];
        if (cur != (u8*)0 && cap >= bytes)
            return cur;
        if (cur != (u8*)0)
            _hostFree((pointer)cur);
        pointer p = (pointer)0;
        if (_hostAlloc(&p, (u64)bytes, (u32)0) != (i32)0)
            p = (pointer)0;
        if (up) { gParCuUp[d] = (u8*)p; gParCuUpCap[d] = p != (pointer)0 ? bytes : (i64)0; }
        else { gParCuDown[d] = (u8*)p; gParCuDownCap[d] = p != (pointer)0 ? bytes : (i64)0; }
        return (u8*)p;
        }

    // Run [lo, hi) as tiles. False when something failed before any tile
    // was launched (the caller falls back as for a single shot); once tiles
    // are in flight a failure is reported and false returned after the
    // streams drain, and the host's arrays are then partly written, as a
    // failed single shot leaves them.
    // Whether a footprinted output at host may be held whole on the device
    // through a tiled run and left resident after it (#15): as the
    // single-shot path's rule (a pinned, page-aligned block of its own, when
    // the block may leave its outputs resident), within the budget.
    static bool tileResident(ParChunk* proto, i64 n, pointer host, i64 bytes, i64* budget)
        {
        if (host == (pointer)0 || bytes > *budget || !ParDevice.residentFor(proto, n))
            return false;
        if (ParDevice.simdBase(host) != host || Par.spanOf(host, (i64)1, true) != bytes || !pinned(host, bytes))
            return false;
        *budget = *budget - bytes;
        return true;
        }

    static bool runTiled(ParChunk* proto, pointer fn, ParLayout* l, i64 lo, i64 hi, i64 started)
        {
        i64 n = hi - lo;
        // One copy engine: a tile's download and the next tile's upload never
        // overlap, so a block whose kernel is cheap beside its copies gains
        // nothing from tiles and pays a tile's fixed cost each time. Single
        // shot, each array moves once, or not at all while it is resident
        // (16 MB in and out on a 5080: 3.2 ms in tiles, 1.35 ms single).
        if (_engines <= (i32)1 && !ParDevice.computeBound(l) && fitsWhole(l))
            return false;
        // Tile size: about 8 MB moved per tile, at least 256 work items per
        // multiprocessor so a tile still fills the GPU, and no tiling under
        // three tiles.
        i64 perItem = tileBytes(l, (i64)1) - tileBytes(l, (i64)0);
        if (perItem <= (i64)0)
            return false;
        i64 tileMb = ParDevice.tileMegabytes();
        i64 tile = (tileMb << (i64)20) / perItem;
        i64 floor = (i64)256 * (i64)(_sms > (i32)0 ? _sms : (i32)16);
        if (tile < floor)
            tile = floor;
        // A multiple of 1024 items, so a slice of a buffer whose footprint
        // starts at the item (k = 1, lo = 0) begins on a page: the copy
        // engine moves an aligned slice faster.
        tile = (tile + (i64)1023) & ~(i64)1023;
        if (n < (i64)3 * tile)
            return false;
        i64 ntiles = (n + tile - (i64)1) / tile;
        if (!tileSetup())
            return false;
        u8* obj = proto.objBytes();
        ParDevice.wroteAll(obj, l);

        // The un-footprinted read-only buffers and globals: whole, once, in
        // the single-shot path's slot memory. Slots 0 and 1 are the object
        // and span, which go by value.
        // A read-only footprinted array seen again unwritten (wholeAgain)
        // joins them, within a quarter of the card's free memory: resident,
        // it is not sent again while nothing writes it.
        // A footprinted output that may stay resident is held whole too
        // (resOut), and kept on the device after the run (#15).
        u64 whole[52];
        bool asWhole[52];
        bool resOut[52];
        bool anyRes = false;
        i64 budget = (i64)0;
        u64 memFree = (u64)0;
        u64 memTotal = (u64)0;
        if (gCu_memGetInfo != (cuMemGetInfo_t*)0 && gCu_memGetInfo(&memFree, &memTotal) == (i32)0)
            budget = (i64)(memFree >> (u64)2);
        u32 nd = (u32)2;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            pointer h = *(pointer*)(obj + l.bufOff[i]);
            resOut[nd] = l.bufFp[i] != (i64)0 && l.bufIn[i] == (i64)0 && tileResident(proto, n, h, l.bufLen[i], &budget);
            anyRes = anyRes || resOut[nd];
            // Anything resident the tiles use comes back first, but an output
            // this run keeps in its own slot (uploadKeeping finds it there).
            // One kept in another slot comes back too, written whole or not:
            // the copy there would be fetched over this run's results later,
            // and what the run does not write is only there.
            if (!resOut[nd] || ParDevice.residentIn(owner(), nd) != h || ParDevice.residentBytes(h) != l.bufLen[i])
                ParDevice.fetchResident(h, false);
            asWhole[nd] = resOut[nd] || (l.bufFp[i] != (i64)0 && l.bufIn[i] != (i64)0 && wholeAgain(nd, h, l.bufLen[i], &budget));
            // Written whole and not read, it is not sent, unless its slot
            // already keeps it (then nothing is sent either).
            if (resOut[nd])
                whole[nd] = uploadKeeping(nd, l.bufOut[i] != (i64)0 && ParDevice.residentIn(owner(), nd) != h ? (pointer)0 : h,
                                          l.bufLen[i], false);
            else
                whole[nd] = l.bufFp[i] != (i64)0 && !asWhole[nd] ? (u64)0 : uploadKeeping(nd, h, l.bufLen[i], true);
            if ((l.bufFp[i] == (i64)0 || asWhole[nd]) && whole[nd] == (u64)0)
                return false;
            nd = nd + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            resOut[nd] = false;
            ParDevice.fetchResident(l.globPtr[i], false);
            asWhole[nd] = l.globFp[i] != (i64)0 && l.globIn[i] != (i64)0 && wholeAgain(nd, l.globPtr[i], l.globLen[i], &budget);
            whole[nd] = l.globFp[i] != (i64)0 && !asWhole[nd] ? (u64)0 : uploadKeeping(nd, l.globPtr[i], l.globLen[i], true);
            if ((l.globFp[i] == (i64)0 || asWhole[nd]) && whole[nd] == (u64)0)
                return false;
            nd = nd + (u32)1;
            }
        u32 nparams = nd + l.nred;

        // Per in-flight slot: a device slice per footprinted buffer and per
        // reduction, sized for the largest tile.
        i64 sliceMax[32];
        u64 slice[PAR_CU_DEPTH * 32];
        i64 partMax[16];
        u64 partDev[PAR_CU_DEPTH * 16];
        i64 tileItems = tile;
        // The layout plans each tile in turn (its threads and partials);
        // its whole-range plan is put back for the report at the end.
        l.plan(lo, lo + tileItems);
        // Which footprinted buffers are pinned in place: their copies go
        // straight from and to the caller's array; the others go through
        // the slot's staging buffer.
        bool pin[32];
        i64 upMax = (i64)0;
        i64 downMax = (i64)0;
        u32 q = (u32)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            sliceMax[q] = (i64)0;
            pin[q] = false;
            if (l.bufFp[i] != (i64)0 && !asWhole[q + (u32)2])
                {
                sliceMax[q] = (l.bufFpK[i] * tileItems + (l.bufFpHi[i] - l.bufFpLo[i])) * l.bufElem[i];
                pin[q] = pinned(*(pointer*)(obj + l.bufOff[i]), l.bufLen[i]);
                if (!pin[q])
                    {
                    upMax = upMax + sliceMax[q];
                    if (l.bufIn[i] == (i64)0) downMax = downMax + sliceMax[q];
                    }
                }
            q = q + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            sliceMax[q] = (i64)0;
            pin[q] = false;
            if (l.globFp[i] != (i64)0 && !asWhole[q + (u32)2])
                {
                sliceMax[q] = (l.globFpK[i] * tileItems + (l.globFpHi[i] - l.globFpLo[i])) * l.globElem[i];
                pin[q] = pinned(l.globPtr[i], l.globLen[i]);
                if (!pin[q])
                    {
                    upMax = upMax + sliceMax[q];
                    if (l.globIn[i] == (i64)0) downMax = downMax + sliceMax[q];
                    }
                }
            q = q + (u32)1;
            }
        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
            {
            partMax[r] = l.nparts * l.redStride[r];
            downMax = downMax + l.nback * l.redStride[r];
            }
        if (ParDevice.reporting())
            {
            u32 npin = (u32)0;
            u32 nfp = (u32)0;
            for (u32 b = (u32)0; b < q; b = b + (u32)1)
                if (sliceMax[b] > (i64)0)
                    {
                    nfp = nfp + (u32)1;
                    if (pin[b]) npin = npin + (u32)1;
                    }
            Log.info("par: tiles of %ld items (%ld MB each way at most), %ld tiles, %u of %u sliced buffers pinned in place",
                     tile, tileMb, ntiles, npin, nfp);
            }
        bool ok = true;
        for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH && ok; d = d + (u32)1)
            {
            for (u32 b = (u32)0; b < q; b = b + (u32)1)
                {
                slice[d * (u32)32 + b] = (u64)0;
                if (sliceMax[b] > (i64)0 && _alloc(&slice[d * (u32)32 + b], (u64)sliceMax[b]) != (i32)0)
                    ok = false;
                }
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                {
                partDev[d * (u32)16 + r] = (u64)0;
                if (_alloc(&partDev[d * (u32)16 + r], (u64)partMax[r]) != (i32)0)
                    ok = false;
                }
            if (ok && upMax > (i64)0 && staging(d, true, upMax) == (u8*)0)
                ok = false;
            if (ok && downMax > (i64)0 && staging(d, false, downMax) == (u8*)0)
                ok = false;
            }
        if (!ok)
            {
            for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH; d = d + (u32)1)
                {
                for (u32 b = (u32)0; b < q; b = b + (u32)1)
                    if (slice[d * (u32)32 + b] != (u64)0) _free(slice[d * (u32)32 + b]);
                for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                    if (partDev[d * (u32)16 + r] != (u64)0) _free(partDev[d * (u32)16 + r]);
                }
            return false;
            }

        // Every tile is launched from the object as it was before any tile's
        // partials were folded into it: the kernel's threads start their
        // reductions from the object's fields, as the single shot does once.
        u8* snap = (u8*)malloc((u64)l.size);
        if (snap == (u8*)0)
            ok = false;
        else
            memcpy((pointer)snap, (pointer)obj, (u64)l.size);
        i64 gpuStart = ParDevice.nowUs();
        i64 span[PAR_CU_DEPTH * 3];
        u64 dev[PAR_CU_DEPTH * 52];
        pointer params[PAR_CU_DEPTH * 52];
        // What each in-flight tile is, for its completion: its range and
        // where its downloads went in the staging buffer.
        i64 tLo[PAR_CU_DEPTH];
        i64 tHi[PAR_CU_DEPTH];
        bool launched = false;
        for (i64 t = (i64)0; t < ntiles + (i64)PAR_CU_DEPTH && ok; t = t + (i64)1)
            {
            u32 d = (u32)(t % (i64)PAR_CU_DEPTH);
            // Complete the tile that used this slot PAR_CU_DEPTH tiles ago, in
            // tile order: its downloads to the host, its partials folded.
            if (t >= (i64)PAR_CU_DEPTH)
                {
                ok = _eventSync(gParCuTileDone[d]) == (i32)0;
                if (ok)
                    {
                    i64 clo = tLo[d];
                    i64 chi = tHi[d];
                    u8* down = gParCuDown[d];
                    i64 at = (i64)0;
                    u32 b = (u32)0;
                    for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                        {
                        if (l.bufFp[i] != (i64)0 && l.bufIn[i] == (i64)0 && !asWhole[b + (u32)2])
                            {
                            i64 count = l.bufLen[i] / l.bufElem[i];
                            i64 e0 = sliceLo(l.bufFpK[i], l.bufFpLo[i], clo, count);
                            i64 e1 = sliceHi(l.bufFpK[i], l.bufFpHi[i], chi, count);
                            i64 bytes = (e1 - e0) * l.bufElem[i];
                            if (bytes > (i64)0 && !pin[b])
                                {
                                memcpy((pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]), (pointer)(down + at), (u64)bytes);
                                at = at + bytes;
                                }
                            }
                        b = b + (u32)1;
                        }
                    for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                        {
                        if (l.globFp[i] != (i64)0 && l.globIn[i] == (i64)0)
                            {
                            i64 count = l.globLen[i] / l.globElem[i];
                            i64 e0 = sliceLo(l.globFpK[i], l.globFpLo[i], clo, count);
                            i64 e1 = sliceHi(l.globFpK[i], l.globFpHi[i], chi, count);
                            i64 bytes = (e1 - e0) * l.globElem[i];
                            if (bytes > (i64)0 && !pin[b])
                                {
                                memcpy((pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]), (pointer)(down + at), (u64)bytes);
                                at = at + bytes;
                                }
                            }
                        b = b + (u32)1;
                        }
                    if (l.nred > (u32)0)
                        {
                        l.plan(clo, chi);
                        u8* parts[16];
                        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                            {
                            parts[r] = down + at;
                            at = at + l.nback * l.redStride[r];
                            }
                        l.fold(proto, &parts[0]);
                        }
                    }
                }
            if (t >= ntiles || !ok)
                continue;
            i64 tlo = lo + t * tile;
            i64 thi = tlo + tile;
            if (thi > hi) thi = hi;
            tLo[d] = tlo;
            tHi[d] = thi;
            l.plan(tlo, thi);
            span[d * (u32)3 + 0] = l.spanLo(tlo);
            span[d * (u32)3 + 1] = l.spanHi(thi);
            span[d * (u32)3 + 2] = l.per;
            // Stage the tile's inputs into pinned memory and start them up
            // on the slot's copy stream; a footprinted buffer's kernel
            // parameter is its slice less its first element's offset, so
            // the kernel's index i still lands on element i.
            u8* up = gParCuUp[d];
            i64 at = (i64)0;
            u32 b = (u32)0;
            dev[d * (u32)52 + 0] = (u64)1;
            dev[d * (u32)52 + 1] = (u64)1;
            u32 pi = (u32)2;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                if (l.bufFp[i] != (i64)0 && !asWhole[pi])
                    {
                    i64 count = l.bufLen[i] / l.bufElem[i];
                    i64 e0 = sliceLo(l.bufFpK[i], l.bufFpLo[i], tlo, count);
                    i64 e1 = sliceHi(l.bufFpK[i], l.bufFpHi[i], thi, count);
                    i64 bytes = (e1 - e0) * l.bufElem[i];
                    pointer src = (pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]);
                    if (bytes > (i64)0 && pin[b])
                        {
                        if (_toDeviceAsync(slice[d * (u32)32 + b], src, (u64)bytes, gParCuCopy[d]) != (i32)0)
                            ok = false;
                        }
                    else if (bytes > (i64)0)
                        {
                        memcpy((pointer)(up + at), src, (u64)bytes);
                        if (_toDeviceAsync(slice[d * (u32)32 + b], (pointer)(up + at), (u64)bytes, gParCuCopy[d]) != (i32)0)
                            ok = false;
                        at = at + bytes;
                        }
                    dev[d * (u32)52 + pi] = slice[d * (u32)32 + b] - (u64)(e0 * l.bufElem[i]);
                    }
                else
                    dev[d * (u32)52 + pi] = whole[pi];
                pi = pi + (u32)1;
                b = b + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                {
                if (l.globFp[i] != (i64)0 && !asWhole[pi])
                    {
                    i64 count = l.globLen[i] / l.globElem[i];
                    i64 e0 = sliceLo(l.globFpK[i], l.globFpLo[i], tlo, count);
                    i64 e1 = sliceHi(l.globFpK[i], l.globFpHi[i], thi, count);
                    i64 bytes = (e1 - e0) * l.globElem[i];
                    // A slice the tile's items overwrite whole (the body
                    // writes every element it touches, and the footprint has
                    // no gaps) is not uploaded: the kernel fills it.
                    if (l.globAll[i] != (i64)0 && l.globFpK[i] == (i64)1)
                        bytes = (i64)0;
                    pointer src = (pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]);
                    if (bytes > (i64)0 && pin[b])
                        {
                        if (_toDeviceAsync(slice[d * (u32)32 + b], src, (u64)bytes, gParCuCopy[d]) != (i32)0)
                            ok = false;
                        }
                    else if (bytes > (i64)0)
                        {
                        memcpy((pointer)(up + at), src, (u64)bytes);
                        if (_toDeviceAsync(slice[d * (u32)32 + b], (pointer)(up + at), (u64)bytes, gParCuCopy[d]) != (i32)0)
                            ok = false;
                        at = at + bytes;
                        }
                    dev[d * (u32)52 + pi] = slice[d * (u32)32 + b] - (u64)(e0 * l.globElem[i]);
                    }
                else
                    dev[d * (u32)52 + pi] = whole[pi];
                pi = pi + (u32)1;
                b = b + (u32)1;
                }
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                {
                dev[d * (u32)52 + pi] = partDev[d * (u32)16 + r];
                pi = pi + (u32)1;
                }
            if (!ok)
                break;
            // The kernel, on the compute stream, after this slot's uploads.
            if (_eventRecord(gParCuUpDone[d], gParCuCopy[d]) != (i32)0 ||
                _streamWait(gParCuCompute, gParCuUpDone[d], (u32)0) != (i32)0)
                { ok = false; break; }
            for (u32 i = (u32)0; i < nparams; i = i + (u32)1)
                params[d * (u32)52 + i] = (pointer)&dev[d * (u32)52 + i];
            params[d * (u32)52 + 0] = (pointer)snap;
            params[d * (u32)52 + 1] = (pointer)&span[d * (u32)3 + 0];
            u32 group = (u32)256;
            u32 grid = (u32)((l.threads + (i64)group - (i64)1) / (i64)group);
            if (_launch(fn, grid, (u32)1, (u32)1, group, (u32)1, (u32)1, (u32)0, gParCuCompute, &params[d * (u32)52 + 0],
                        (pointer*)0) != (i32)0)
                { ok = false; break; }
            launched = true;
            // Its downloads, on the slot's copy stream, after the kernel.
            if (_eventRecord(gParCuKernelDone[d], gParCuCompute) != (i32)0 ||
                _streamWait(gParCuCopy[d], gParCuKernelDone[d], (u32)0) != (i32)0)
                { ok = false; break; }
            u8* down = gParCuDown[d];
            at = (i64)0;
            b = (u32)0;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                if (l.bufFp[i] != (i64)0 && l.bufIn[i] == (i64)0 && !asWhole[b + (u32)2])
                    {
                    i64 count = l.bufLen[i] / l.bufElem[i];
                    i64 e0 = sliceLo(l.bufFpK[i], l.bufFpLo[i], tlo, count);
                    i64 e1 = sliceHi(l.bufFpK[i], l.bufFpHi[i], thi, count);
                    i64 bytes = (e1 - e0) * l.bufElem[i];
                    pointer dst = pin[b] ? (pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]) : (pointer)(down + at);
                    if (bytes > (i64)0 && _toHostAsync(dst, slice[d * (u32)32 + b], (u64)bytes, gParCuCopy[d]) != (i32)0)
                        ok = false;
                    if (!pin[b]) at = at + bytes;
                    }
                b = b + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                {
                if (l.globFp[i] != (i64)0 && l.globIn[i] == (i64)0)
                    {
                    i64 count = l.globLen[i] / l.globElem[i];
                    i64 e0 = sliceLo(l.globFpK[i], l.globFpLo[i], tlo, count);
                    i64 e1 = sliceHi(l.globFpK[i], l.globFpHi[i], thi, count);
                    i64 bytes = (e1 - e0) * l.globElem[i];
                    pointer dst = pin[b] ? (pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]) : (pointer)(down + at);
                    if (bytes > (i64)0 && _toHostAsync(dst, slice[d * (u32)32 + b], (u64)bytes, gParCuCopy[d]) != (i32)0)
                        ok = false;
                    if (!pin[b]) at = at + bytes;
                    }
                b = b + (u32)1;
                }
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                {
                i64 bytes = l.nback * l.redStride[r];
                if (_toHostAsync((pointer)(down + at), partDev[d * (u32)16 + r], (u64)bytes, gParCuCopy[d]) != (i32)0)
                    ok = false;
                at = at + bytes;
                }
            if (_eventRecord(gParCuTileDone[d], gParCuCopy[d]) != (i32)0)
                ok = false;
            }
        // Nothing of the tiles' device memory is kept: the slices are per
        // run (the staging and streams stay).
        if (!ok)
            {
            _sync();
            // The run itself is right (the CPU does the work); saying so is
            // XC_PAR_REPORT's, since a block the compiler made of a plain loop
            // is not the program's to explain.
            if (ParDevice.reporting())
                Log.error("par: the GPU run failed, running on the CPU");
            }
        for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH; d = d + (u32)1)
            {
            for (u32 b = (u32)0; b < q; b = b + (u32)1)
                if (slice[d * (u32)32 + b] != (u64)0) _free(slice[d * (u32)32 + b]);
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                if (partDev[d * (u32)16 + r] != (u64)0) _free(partDev[d * (u32)16 + r]);
            }
        // The tiles wrote their slices straight into pinned arrays, which no
        // fault sees: every copy of what the block writes is out of date.
        ParDevice.wroteAll(obj, l);
        if (snap != (u8*)0)
            free((pointer)snap);
        // The outputs held whole stay on the device (#15), or come back now
        // when they cannot be parked.
        if (anyRes && ok)
            {
            _sync();
            u32 k = (u32)2;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                if (resOut[k])
                    {
                    pointer h = *(pointer*)(obj + l.bufOff[i]);
                    gParCuUpHost[k] = h;
                    gParCuUpLen[k] = l.bufLen[i];
                    gParCuUpGen[k] = ParDevice.generation(h);
                    if (ParDevice.residentIn(owner(), k) == h)
                        ParDevice.residentNowOf(h, proto);
                    else if (!ParDevice.keepResident(h, owner(), k, l.bufLen[i], proto))
                        {
                        ok = _toHost(h, whole[k], (u64)l.bufLen[i]) == (i32)0;
                        if (ok)
                            gParCuUpGen[k] = ParDevice.generation(h);
                        k = k + (u32)1;
                        continue;
                        }
                    if (ParDevice.reporting())
                        Log.info("par: %ld bytes kept on the GPU", l.bufLen[i]);
                    }
                k = k + (u32)1;
                }
            }
        if (!ok)
            return false;
        l.plan(lo, hi);
        l.tiles = ntiles;
        ParDevice.ranOnGpu(proto, l, ParDevice.nowUs() - started, ParDevice.nowUs() - gpuStart);
        return true;
        }

    // Whether this run may defer (#1322): deferring is on, and the driver
    // gives events with times and copies queued on the stream. Linux only
    // for now: on Windows a parked block comes back through its second view
    // (#798), and that path is not yet tested with copies left queued.
    static bool deferReady(void)
        {
#if OS_windows
        return false;
#else
        return ParDevice.deferOn() && _toHostAsync != (cuMemcpyDtoHAsync_t*)0 && _eventCreate != (cuEventCreate_t*)0 &&
               _eventRecord != (cuEventRecord_t*)0 && _eventSync != (cuEventSynchronize_t*)0 &&
               gCu_eventElapsed != (cuEventElapsedTime_t*)0 && gCu_eventDestroy != (cuEventDestroy_t*)0 &&
               _hostAlloc != (cuMemHostAlloc_t*)0;
#endif
        }

    // An event recorded on the default stream (where the single-shot run
    // queues everything), or none.
    static pointer recordEvent(void)
        {
        pointer ev = (pointer)0;
        if (_eventCreate(&ev, (u32)0) != (i32)0)
            return (pointer)0;
        if (_eventRecord(ev, (pointer)0) != (i32)0)
            {
            gCu_eventDestroy(ev);
            return (pointer)0;
            }
        return ev;
        }

    // The launched run, deferred (#1322): every array it writes that is not
    // kept on the GPU (#15 decides those as before) comes back by a copy
    // queued on the stream after the kernel, straight into the host's block
    // (registered, so the copy is a DMA into pages the CPU cannot touch while
    // parked, as a resident block's fetch is), and the run returns. The
    // default stream orders those copies before anything a later run queues,
    // so a slot the next run takes is not overwritten first. The arrays the
    // run only reads went up before the kernel was queued (a copy from the
    // host returns once its bytes are taken), so the host may change them at
    // once and they are not parked. False, with nothing queued or parked,
    // when deferring is refused (ParDevice.deferBegin); the run then ends as
    // before.
    static bool deferQueue(ParChunk* proto, ParLayout* l, pointer* outs, u64* outDev, i64* outLen, u32 n,
                           u64 dzDev, pointer ev0, i64 started)
        {
        // The flag words come back into a ring of PAR_CU_DZ_WORDS-word slots;
        // a kernel with more sites is not deferred (#1926).
        if (dzDev != (u64)0 && ParDevice.dzWords(l) > (u32)PAR_CU_DZ_WORDS)
            return false;
        if (dzDev != (u64)0 && gParCuDeferFlags == (u32*)0)
            {
            pointer f = (pointer)0;
            if (_hostAlloc(&f, (u64)((PAR_DEFER_DEPTH + 1) * PAR_CU_DZ_WORDS * 4), (u32)0) != (i32)0)
                return false;
            gParCuDeferFlags = (u32*)f;
            }
        if (!ParDevice.deferBegin(proto, outs, n))
            return false;
        bool queued = true;
        for (u32 i = (u32)0; i < n && queued; i = i + (u32)1)
            queued = _toHostAsync(outs[i], outDev[i], (u64)outLen[i], (pointer)0) == (i32)0;
        u32* flag = (u32*)0;
        if (queued && dzDev != (u64)0)
            {
            flag = &gParCuDeferFlags[gParCuDeferFlagAt * (u32)PAR_CU_DZ_WORDS];
            gParCuDeferFlagAt = (gParCuDeferFlagAt + (u32)1) % (u32)(PAR_DEFER_DEPTH + 1);
            ParDevice.dzFill(flag, l);
            queued = _toHostAsync((pointer)flag, dzDev, (u64)(ParDevice.dzWords(l) * (u32)4), (pointer)0) == (i32)0;
            }
        pointer ev1 = queued ? recordEvent() : (pointer)0;
        ParCudaDeferred* e = new ParCudaDeferred();
        e.ctx = _ctx;
        e.ev0 = ev0;
        e.ev1 = ev1;
        e.flag = flag;
        e.l = l;
        e.proto = proto;
        e.started = started;
        // Its blocks are parked now: it is pending even when a copy could not
        // be queued, so the drain unparks them and says the run failed.
        ParDevice.deferAdd(e);
        if (ParDevice.reporting())
            Log.info("par: %s: committed, not waited for (#1322)", ParDevice.shown(proto.parName()));
        return true;
        }

    // A written array a deferred run may copy back into: a whole block (only
    // a block can be parked, ParDevice.deferBegin), registered whole at any
    // size, so the copy is a DMA. Nothing else is registered here: a range
    // inside a global or a block, registered at one run's length, would
    // cover part of a later run's longer range over the same memory, and
    // CUDA refuses a copy into a range only partly registered.
    static bool deferHost(pointer h, i64 bytes)
        {
        if (ParDevice.simdBase(h) != h || Par.spanOf(h, (i64)1, true) < bytes)
            return false;
        return pinnedFrom(h, Par.spanOf(h, (i64)1, true), (i64)1);
        }

    // Run [lo, hi) of the block on the GPU. False when the block cannot go
    // there (no kernel, a buffer of unknown size, no device): the caller then
    // runs it on the CPU, which gives the same answer.
    // The single-shot run, with the thread inside it known to the fetch (#15).
    static bool run(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        ParDevice.runStamp();
        ParDevice.runStarts();
        bool ok = runOne(proto, src, lo, hi);
        ParDevice.runEnds();
        return ok;
        }

    static bool runOne(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        // The PTX section, or none (SPIR-V alone, say: that is for Vulkan,
        // which Par tries next).
        src = ParDevice.sectionFor(src, "ptx", true, (String*)0);
        if (src == (u8*)0)
            return false;
        if (!start())
            return ParDevice.cpu("there is no CUDA device");
        // The workers' contexts may have been current since (their holds):
        // this path's handles belong to the first device's.
        if (_ctxSetCurrent != (cuCtxSetCurrent_t*)0)
            _ctxSetCurrent(_ctx);
        pointer fn = function(src);
        if (fn == (pointer)0)
            return ParDevice.cpu("its GPU version did not compile");
        i64 started = ParDevice.nowUs();
        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        if (l == (ParLayout*)0)
            return false;
        // A launch's grid takes 2^31 - 1 blocks, far past any block's size, so
        // a block that loops inside runs one item a thread (ParLayout.plan,
        // issue #14); 2^30 keeps the thread index well inside 32 bits.
        l.maxThreads = (i64)1 << (i64)30;
        l.plan(lo, hi);
        u8* obj = proto.objBytes();
        // An array reached through a pointer INTO a block kept on the GPU
        // (`stack + k * n`): the kept copy is the block's only current one,
        // and this run reads or writes the host's, so the block comes back
        // first (#862: a block a run wrote from its start is kept whole).
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            pointer h = *(pointer*)(obj + l.bufOff[i]);
            pointer base = h != (pointer)0 ? ParDevice.simdBase(h) : (pointer)0;
            // A device-only block's view is bound where it lies (#774).
            if (base != (pointer)0 && base != h && ParDevice.resident(base) && ParDevice.externalOrdinal(base) < (i32)0)
                ParDevice.fetchResident(base, false);
            }
        // A matrix product (ParGemmGpu): the runtime's tiled kernel, over the
        // same parameters, in one launch of 256-thread blocks.
        bool tiled = false;
        u32 mmGx = (u32)0;
        u32 mmGy = (u32)0;
#if PAR_MATMUL
        ParMMDesc* mm = ParGemmGpu.descOf(src);
        if (mm != (ParMMDesc*)0 && ParGemmGpu.fits(mm, l, obj, lo, hi, (u32)8, (u32)8))
            {
            u8* msrc = ParGemmGpu.kernel(mm, "ptx", l);
            pointer mfn = msrc != (u8*)0 ? function(msrc) : (pointer)0;
            if (mfn != (pointer)0)
                {
                fn = mfn;
                tiled = true;
                mmGx = mm._gx;
                mmGy = mm._gy;
                ParGemmGpu.report(proto, mm);
                }
            }
#endif
        // Kept on the GPU between runs (#15), an array has no copies for tiles
        // to overlap: the single-shot path, which keeps it. So does a run in a
        // chain (#862): its arrays stay on the card from block to block.
        if (!tiled && tileable(l) && ParDevice.tilesWanted() && !ParDevice.runInChain() && ParDevice.tilesFor(proto))
            {
            // It reads and writes the hosts itself, outside the slots: the
            // pending deferred runs (#1322) end first.
            ParDevice.deferDrain();
            if (runTiled(proto, fn, l, lo, hi, started))
                return true;
            }

        // The kernel's parameters, in its order: args, span, buffers,
        // globals, reductions, array reductions' arrays. Each is a device
        // address, passed by pointer.
        i64 span[3];
        span[0] = l.spanLo(lo);
        span[1] = l.spanHi(hi);
        span[2] = l.per;
        u64 dev[52];
        u32 nd = (u32)0;
        // By value: the launch reads the object and the range from here.
        if (l.byval != (i64)0)
            {
            dev[0] = (u64)1;
            dev[1] = (u64)1;
            nd = (u32)2;
            }
        else
            {
            dev[nd] = upload(nd, (pointer)obj, l.size);
            nd = nd + (u32)1;
            dev[nd] = upload(nd, (pointer)&span[0], (i64)24);
            nd = nd + (u32)1;
            }
        // The length each array is held at: its run's extent, or (#862) the
        // whole array for an output the run writes from its start but not to
        // its end (b[0 .. N - 1), a stencil's boundary) when it may stay on
        // the GPU. Kept whole, the slot holds all of it: the part past the
        // run's writes is the device's copy of the host's, sent up below
        // unless the slot already holds the array (kept from an earlier run,
        // so the host has not touched it since: a host access fetches it).
        i64 keepLen[52];
        bool tailOk = true;
        for (u32 i = (u32)0; i < l.nbuf && i < (u32)52; i = i + (u32)1)
            {
            keepLen[i] = l.bufLen[i];
            pointer h = *(pointer*)(obj + l.bufOff[i]);
            if (l.bufOut[i] != (i64)0 && l.bufIn[i] == (i64)0 && h != (pointer)0 && ParDevice.simdBase(h) == h
                && ParDevice.residentFor(proto, hi - lo))
                {
                i64 span = Par.spanOf(h, (i64)1, true);
                if (span > l.bufLen[i])
                    keepLen[i] = span;
                }
            }
        // A block this run binds that is kept in ANOTHER slot at the size
        // this run binds it: the two slots swap, and the kept copy is where
        // this run binds it, before any slot below is written.
        if (gParCuOwner != (Object*)0)
            for (u32 i = (u32)0; i < l.nbuf && nd + i < (u32)52; i = i + (u32)1)
                {
                pointer want = *(pointer*)(obj + l.bufOff[i]);
                u32 k = nd + i;
                if (want == (pointer)0 || ParDevice.externalOrdinal(want) >= (i32)0
                    || ParDevice.residentIn(gParCuOwner, k) == want
                    || ParDevice.residentBytes(want) != keepLen[i])
                    continue;
                bool moved = false;
                for (u32 j = (u32)0; j < (u32)52 && !moved; j = j + (u32)1)
                    if (j != k && ParDevice.residentIn(gParCuOwner, j) == want)
                        {
                        ParCuda.swapSlots(k, j);
                        moved = true;
                        }
                for (u32 q = (u32)0; q < (u32)PAR_CU_PARK && !moved; q = q + (u32)1)
                    if (ParDevice.residentIn(gParCuOwner, (u32)PAR_CU_RES_PARK + q) == want)
                        {
                        ParCuda.unparkInto(k, q, want);
                        moved = true;
                        }
                }
        // Device-only blocks (#774): bound where they lie on this device,
        // never sent, kept or copied back.
        bool extBuf[52];
        for (u32 i = (u32)0; i < (u32)52; i = i + (u32)1)
            extBuf[i] = false;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            // An array written whole is not sent, but a copy of it kept in
            // another slot comes back first: fetched later, it would land
            // over this run's results, and what lies past the run's writes
            // is only there (#15). So does one kept in this slot at another
            // length: a run that writes part of an array the slot keeps
            // whole would otherwise replace the only copy of the rest.
            pointer h = *(pointer*)(obj + l.bufOff[i]);
            u64 ext = i < (u32)52 ? ParDevice.externalDevice(h, _dev) : (u64)0;
            if (ext != (u64)0)
                {
                extBuf[i] = true;
                dev[nd] = ext;
                nd = nd + (u32)1;
                continue;
                }
            if (l.bufOut[i] != (i64)0 && (ParDevice.residentIn(owner(), nd) != h || ParDevice.residentBytes(h) != keepLen[i]))
                ParDevice.fetchResident(h, false);
            bool held = ParDevice.residentIn(owner(), nd) == h;
            // Kept in this slot at this size, it is named, as the tiled path
            // names it: uploadKeeping then finds it there, where for no array
            // it would set the kept copy aside with the registry still naming
            // it, and a block that copies back (learned residency) would have
            // that older copy fetched over its result.
            dev[nd] = uploadKeeping(nd, l.bufOut[i] != (i64)0 && !held ? (pointer)0 : h, keepLen[i],
                                    l.bufIn[i] != (i64)0);
            // Held whole but not yet there: the rest of the array goes up
            // from the host, whose copy of it is the current one.
            if (keepLen[i] > l.bufLen[i] && !held && dev[nd] != (u64)0
                && _toDevice(dev[nd] + (u64)l.bufLen[i], (pointer)((u64)h + (u64)l.bufLen[i]),
                             (u64)(keepLen[i] - l.bufLen[i])) != (i32)0)
                tailOk = false;
            nd = nd + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            dev[nd] = uploadKeeping(nd, l.globOut[i] != (i64)0 ? (pointer)0 : l.globPtr[i], l.globLen[i], l.globIn[i] != (i64)0);
            nd = nd + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nred; i = i + (u32)1)
            {
            dev[nd] = upload(nd, (pointer)0, l.nparts * l.redStride[i]);
            nd = nd + (u32)1;
            }
        // An array reduction's array (#143): its contents go in, the
        // kernel's atomics add to them, and the result comes back. A narrow
        // one goes as its 32-bit copy (ParLayout.arrIn, 3f).
        pointer arrWide[16];
        bool arrDone[16];
        for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
            {
            arrWide[i] = l.arrIn(i, *(pointer*)(obj + l.arrOff[i]));
            arrDone[i] = false;
            }
        for (u32 i = (u32)0; i < l.narr && nd < (u32)52; i = i + (u32)1)
            {
            dev[nd] = upload(nd, arrWide[i], l.arrLen[i]);
            nd = nd + (u32)1;
            }
        // The divide-by-zero flag words (header `dz=`), one a site: the last
        // parameter, sent up filled (#1926).
        u32* flag0 = new u32[ParDevice.dzWords(l)];
        ParDevice.dzFill(flag0, l);
        if (l.dz != (i64)0)
            {
            dev[nd] = upload(nd, (pointer)flag0, (i64)(ParDevice.dzWords(l) * (u32)4));
            nd = nd + (u32)1;
            }
        bool ok = tailOk;
        pointer params[52];
        for (u32 i = (u32)0; i < nd; i = i + (u32)1)
            {
            if (dev[i] == (u64)0)
                ok = false;
            params[i] = (pointer)&dev[i];
            }
        if (l.byval != (i64)0)
            {
            params[0] = (pointer)obj;
            params[1] = (pointer)&span[0];
            }
        i64 gpuStart = ParDevice.nowUs();
        i64 gpuUs = (i64)-1;
        // Deferred completion (#1322): a run with nothing to fold on the host
        // (no reduction, no array reduction) may return once its kernel and
        // its copies back are queued. Its GPU time is its events'.
        pointer ev0 = (pointer)0;
        if (ok && l.nred == (u32)0 && l.narr == (u32)0 && deferReady())
            ev0 = recordEvent();
        if (ok)
            {
            u32 group = (u32)256;
            u32 grid = (u32)((l.threads + (i64)group - (i64)1) / (i64)group);
            if (tiled)
                ok = _launch(fn, mmGx, mmGy, (u32)1, group, (u32)1, (u32)1, (u32)0, (pointer)0, &params[0],
                             (pointer*)0) == (i32)0;
            else
                ok = _launch(fn, grid, (u32)1, (u32)1, group, (u32)1, (u32)1, (u32)0, (pointer)0, &params[0],
                             (pointer*)0) == (i32)0;
            }

        // The arrays come back; the partials (one per thread, or per
        // workgroup when the kernel reduced on the device) fold in order.
        // No separate cuCtxSynchronize first (bug 645): a copy from the
        // device waits for the kernel, and the extra round trip cost about
        // 30 us a run. A failed kernel's error is sticky, so the first copy
        // after it fails too: every copy is checked, and nothing is folded
        // unless all of them worked. With nothing to copy back, the
        // synchronise stays, so the run is still known to have finished.
        u8* parts[16];
        u32 nparts = (u32)0;
        // The written arrays a deferring run copies back later (#1322).
        pointer outs[32];
        u64 outDev[32];
        i64 outLen[32];
        u32 outAt[32];
        u32 nouts = (u32)0;
        bool canDefer = ev0 != (pointer)0;
        if (ok)
            {
            u32 copies = (u32)0;
            u32 at = (u32)2;
            for (u32 i = (u32)0; i < l.nbuf && ok; i = i + (u32)1)
                {
                // A device-only block's result is where it lies (#774).
                if (i < (u32)52 && extBuf[i])
                    {
                    at = at + (u32)1;
                    continue;
                    }
                if (l.bufIn[i] == (i64)0)
                    {
                    pointer h = *(pointer*)(obj + l.bufOff[i]);
                    ParDevice.wrote(h);
                    // Pinned (registered) first: a write-only array is never
                    // uploaded, so nothing else pins it, and a download into
                    // pageable memory the watch has just made writable again
                    // ran at a third of the card's rate (3.3 ms for 16 MB on
                    // a 5080 whose copy engine does it in 1.2).
                    // Kept on the GPU from an earlier run and still there:
                    // this run's result is in the same slot (#15).
                    if (ParDevice.residentIn(owner(), at) == h)
                        {
                        // Unless this block copies back (learned residency):
                        // then it comes back now.
                        if (!ParDevice.residentFor(proto, hi - lo))
                            {
                            ParDevice.fetchResident(h, false);
                            at = at + (u32)1;
                            continue;
                            }
                        ParDevice.residentNowOf(h, proto);
                        if (ParDevice.reporting())
                            Log.info("par: %ld bytes kept on the GPU", l.bufLen[i]);
                        at = at + (u32)1;
                        continue;
                        }
                    bool pin = pinned(h, keepLen[i]);
                    // Resident instead (#15): the whole block, in its own slot,
                    // when auto is not measuring.
                    if (pin && dev[at] == gParCuDev[at] && ParDevice.simdBase(h) == h
                        && Par.spanOf(h, (i64)1, true) == keepLen[i] && ParDevice.residentFor(proto, hi - lo))
                        {
                        gParCuUpHost[at] = h;
                        gParCuUpLen[at] = keepLen[i];
                        gParCuUpGen[at] = ParDevice.generation(h);
                        bool kept = ParDevice.keepResident(h, owner(), at, keepLen[i], proto);
                        if (kept)
                            {
                            if (ParDevice.reporting())
                                Log.info("par: %ld bytes kept on the GPU", l.bufLen[i]);
                            at = at + (u32)1;
                            continue;
                            }
                        }
                    // Possibly deferred (#1322): decided once every array is
                    // seen, below.
                    if (ev0 != (pointer)0 && nouts < (u32)32)
                        {
                        canDefer = canDefer && deferHost(h, l.bufLen[i]);
                        outs[nouts] = h;
                        outDev[nouts] = dev[at];
                        outLen[nouts] = l.bufLen[i];
                        outAt[nouts] = at;
                        nouts = nouts + (u32)1;
                        at = at + (u32)1;
                        continue;
                        }
                    ok = _toHost(h, dev[at], (u64)l.bufLen[i]) == (i32)0;
                    // The slot's copy and the host agree again.
                    if (ok && gParCuUpHost[at] == h)
                        gParCuUpGen[at] = ParDevice.generation(h);
                    copies = copies + (u32)1;
                    }
                at = at + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob && ok; i = i + (u32)1)
                {
                if (l.globIn[i] == (i64)0)
                    {
                    // As an array's: a global with pages of its own
                    // (gpu-globals) may be watched, and the copy must not
                    // land on read-only pages.
                    pointer h = l.globPtr[i];
                    ParDevice.wrote(h);
                    pinned(h, l.globLen[i]);
                    if (ev0 != (pointer)0 && nouts < (u32)32)
                        {
                        canDefer = canDefer && !ParDevice.resident(h) && deferHost(h, l.globLen[i]);
                        outs[nouts] = h;
                        outDev[nouts] = dev[at];
                        outLen[nouts] = l.globLen[i];
                        outAt[nouts] = at;
                        nouts = nouts + (u32)1;
                        at = at + (u32)1;
                        continue;
                        }
                    ok = _toHost(h, dev[at], (u64)l.globLen[i]) == (i32)0;
                    if (ok && gParCuUpHost[at] == h)
                        gParCuUpGen[at] = ParDevice.generation(h);
                    copies = copies + (u32)1;
                    }
                at = at + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nred && ok; i = i + (u32)1)
                {
                i64 bytes = l.nback * l.redStride[i];
                parts[i] = (u8*)malloc((u64)bytes);
                nparts = i + (u32)1;
                ok = _toHost((pointer)parts[i], dev[at], (u64)bytes) == (i32)0;
                copies = copies + (u32)1;
                at = at + (u32)1;
                }
            for (u32 i = (u32)0; i < l.narr && ok; i = i + (u32)1)
                {
                pointer h = *(pointer*)(obj + l.arrOff[i]);
                ParDevice.wrote(h);
                ok = _toHost(arrWide[i], dev[at], (u64)l.arrLen[i]) == (i32)0;
                if (ok)
                    {
                    l.arrOut(i, h, arrWide[i]);
                    arrDone[i] = true;
                    }
                copies = copies + (u32)1;
                at = at + (u32)1;
                }
            // Deferred (#1322): the copies back, the error flag's and the end
            // event are queued and the run returns. Otherwise the pending
            // runs end, and report, before this one, and its copies are made.
            if (ok && ev0 != (pointer)0)
                {
                if (canDefer && deferQueue(proto, l, &outs[0], &outDev[0], &outLen[0], nouts,
                                           l.dz != (i64)0 ? dev[at] : (u64)0, ev0, started))
                    return true;
                gCu_eventDestroy(ev0);
                ev0 = (pointer)0;
                ParDevice.deferDrain();
                for (u32 i = (u32)0; i < nouts && ok; i = i + (u32)1)
                    {
                    ok = _toHost(outs[i], outDev[i], (u64)outLen[i]) == (i32)0;
                    if (ok && gParCuUpHost[outAt[i]] == outs[i])
                        gParCuUpGen[outAt[i]] = ParDevice.generation(outs[i]);
                    copies = copies + (u32)1;
                    }
                }
            else if (ok)
                ParDevice.deferDrain();
            // An item divided by zero: the program stops, as on the CPU.
            if (ok && l.dz != (i64)0)
                {
                u32* hit = new u32[ParDevice.dzWords(l)];
                ok = _toHost((pointer)hit, dev[at], (u64)(ParDevice.dzWords(l) * (u32)4)) == (i32)0;
                copies = copies + (u32)1;
                at = at + (u32)1;
                if (ok)
                    ParDevice.dzCheck(l, hit);
                }
            if (ok && copies == (u32)0)
                ok = _sync() == (i32)0;
            // The kernel and what came back: the copies are what waited for it.
            gpuUs = ParDevice.nowUs() - gpuStart;
            if (ok)
                l.fold(proto, &parts[0]);
            }
        for (u32 i = (u32)0; i < nparts; i = i + (u32)1)
            free((pointer)parts[i]);
        // A narrow array's copy the run never brought back.
        for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
            if (!arrDone[i])
                l.arrDrop(i, *(pointer*)(obj + l.arrOff[i]), arrWide[i]);
        // The device memory stays for the next run (gParCuDev).
        if (ev0 != (pointer)0)
            gCu_eventDestroy(ev0);
        if (!ok)
            {
            // The run itself is right (the CPU does the work); saying so is
            // XC_PAR_REPORT's, since a block the compiler made of a plain loop
            // is not the program's to explain.
            if (ParDevice.reporting())
                Log.error("par: the GPU run failed, running on the CPU");
            return false;
            }
        ParDevice.ranOnGpu(proto, l, ParDevice.nowUs() - started, gpuUs);
        return true;
        }

    // A worker per CUDA device (par-tiles-and-devices.md step 3), each with
    // its own context; XC_PAR_CUDA_DEVICES=0,1 keeps only those ordinals.
    static void addWorkers(Array* into)
        {
        if (!start() || !_tiles || _deviceGetCount == (cuDeviceGetCount_t*)0 || _ctxSetCurrent == (cuCtxSetCurrent_t*)0 ||
            _eventQuery == (cuEventQuery_t*)0)
            return;
        i32 count = (i32)0;
        if (_deviceGetCount(&count) != (i32)0)
            return;
        String* only = Platform.env(String.withCString("XC_PAR_CUDA_DEVICES"));
        for (i32 ord = (i32)0; ord < count; ord = ord + (i32)1)
            {
            if (only.byteLength() > (u32)0)
                {
                // A comma-separated list of whole ordinals (`0,1`, `10`).
                bool named = false;
                i32 cur = (i32)-1;
                for (u32 i = (u32)0; i <= only.byteLength(); i = i + (u32)1)
                    {
                    u8 c = i < only.byteLength() ? only.byteAt(i) : (u8)',';
                    if (c >= (u8)'0' && c <= (u8)'9')
                        cur = (cur < (i32)0 ? (i32)0 : cur * (i32)10) + (i32)(c - (u8)'0');
                    else
                        {
                        if (cur == ord)
                            named = true;
                        cur = (i32)-1;
                        }
                    }
                if (!named)
                    continue;
                }
            ParCudaWorker* w = new ParCudaWorker();
            if (w.open(ord))
                into.add((Object*)w);
            }
        _ctxSetCurrent(_ctx);
        }
    }

// One CUDA device as a worker: its context, kernel cache, streams, events
// and staging are its own; the registration cache is shared (portable).
// take() is step 2's per-tile enqueue, poll() its completion, asked rather
// than waited for; prepare() and finish() make and free a run's slices.
class ParCudaWorker : ParWorker
    {
    i32 _ordinal;
    pointer _ctx;
    String* _identity;
    i32 _sms;
    // Kernels compiled on this device.
    pointer _src[64];
    pointer _fn[64];
    pointer _mod[64];
    u32 _nk;
    u64 _doneAt;        // a fixed-order kernel's par_done on the device, or 0
    // Blocks this device refused (holds memo).
    pointer _refused[64];
    u32 _nrefused;
    // Streams and events, PAR_CU_DEPTH slots.
    pointer _compute;
    pointer _copy[PAR_CU_DEPTH];
    pointer _upDone[PAR_CU_DEPTH];
    pointer _kernelDone[PAR_CU_DEPTH];
    pointer _tileDone[PAR_CU_DEPTH];
    u8* _up[PAR_CU_DEPTH];
    i64 _upCap[PAR_CU_DEPTH];
    u8* _down[PAR_CU_DEPTH];
    i64 _downCap[PAR_CU_DEPTH];
    bool _ready;
    // The run in progress.
    ParChunk* _proto;
    ParLayout* _l;
    pointer _kernel;
    u8* _snap;
    u64 _whole[52];
    i64 _wholeCap[52];      // device memory is kept from run to run and grown
    pointer _wholeHost[52]; // the block each holds, its length and generation:
    i64 _wholeLen[52];      // a read-only array unwritten since is not sent
    i64 _wholeGen[52];      // again (resident, as the single-shot slots)
    u32 _nparams;
    u32 _q;                 // sliced buffers + globals
    i64 _sliceMax[32];
    bool _pin[32];
    // A read-only footprinted array this worker saw last run, unchanged
    // since, goes whole (once, then resident) instead of a slice per tile:
    // a block run again over the same data sends none of it.
    bool _asWhole[32];
    pointer _seenHost[32];
    i64 _seenLen[32];
    i64 _seenGen[32];
    u64 _slice[PAR_CU_DEPTH * 32];
    i64 _sliceCap[PAR_CU_DEPTH * 32];
    u64 _partDev[PAR_CU_DEPTH * 16];
    i64 _partCap[PAR_CU_DEPTH * 16];
    i64 _tile;
    // In flight: the tile in each slot, taken in ring order.
    ParTile* _slotTile[PAR_CU_DEPTH];
    i64 _slotStart[PAR_CU_DEPTH];
    i64 _tTake[PAR_CU_DEPTH];       // the timeline (XC_PAR_REPORT=2): when the slot's tile was taken
    i64 _tLaunched[PAR_CU_DEPTH];   // and when its launch had been issued
    i64 _span[PAR_CU_DEPTH * 3];
    u64 _dev[PAR_CU_DEPTH * 52];
    pointer _params[PAR_CU_DEPTH * 52];
    u32 _nextSlot;
    u32 _oldest;
    u32 _inFlight;

    bool open(i32 ordinal)
        {
        _ordinal = ordinal;
        i32 dev = (i32)0;
        pointer ctx = (pointer)0;
        if (gCu_deviceGet(&dev, ordinal) != (i32)0 || !parCuPrimary(dev, &ctx))
            return false;
        _ctx = ctx;
        _identity = String.withCString("cuda:");
        u8 nm[256];
        nm[0] = (u8)0;
        if (gCu_getName != (cuDeviceGetName_t*)0 && gCu_getName(&nm[0], (i32)255, dev) == (i32)0)
            _identity.appendCString(&nm[0]);
        i32 sms = (i32)0;
        if (gCu_attr != (cuDeviceGetAttribute_t*)0 && gCu_attr(&sms, (i32)16, dev) == (i32)0)
            _sms = sms;
        if (gCu_streamCreate(&_compute, (u32)1) != (i32)0)
            return false;
        for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH; d = d + (u32)1)
            {
            if (gCu_streamCreate(&_copy[d], (u32)1) != (i32)0)
                return false;
            if (gCu_eventCreate(&_upDone[d], (u32)2) != (i32)0 || gCu_eventCreate(&_kernelDone[d], (u32)2) != (i32)0 ||
                gCu_eventCreate(&_tileDone[d], (u32)2) != (i32)0)
                return false;
            }
        _ready = true;
        if (ParDevice.reporting())
            Log.info("par: CUDA worker %d is %s, %d multiprocessors", ordinal, _identity.cString(), _sms);
        return true;
        }

    String* identity(void)
        {
        return _identity;
        }
    u32 depth(void)
        {
        return (u32)PAR_CU_DEPTH;
        }
    u8* section(u8* src)
        {
        return ParDevice.sectionFor(src, "ptx", true, (String*)0);
        }
    i64 floor(void)
        {
        return (i64)256 * (i64)(_sms > (i32)0 ? _sms : (i32)16);
        }
    i64 tileItems(ParLayout* l)
        {
        i64 perItem = ParCuda.tileBytes(l, (i64)1) - ParCuda.tileBytes(l, (i64)0);
        if (perItem <= (i64)0)
            return (i64)0;
        return (ParDevice.tileMegabytes() << (i64)20) / perItem;
        }

    // The kernel for a source on this device, compiled once.
    pointer kernel(u8* src)
        {
        for (u32 i = (u32)0; i < _nk; i = i + (u32)1)
            if (_src[i] == (pointer)src)
                return _fn[i];
        pointer mod = (pointer)0;
        pointer fn = (pointer)0;
        u8 log[2048];
        log[0] = (u8)0;
        u32 opts[2];
        opts[0] = (u32)5;
        opts[1] = (u32)6;
        pointer vals[2];
        vals[0] = (pointer)&log[0];
        vals[1] = (pointer)(u64)2048;
        i32 rc = gCu_load(&mod, (pointer)src, (u32)2, (pointer)&opts[0], (pointer)&vals[0]);
        if (rc == (i32)0)
            rc = gCu_getFunction(&fn, mod, "par_kernel");
        if (rc != (i32)0)
            fn = (pointer)0;
        if (_nk < (u32)64)
            {
            _src[_nk] = (pointer)src;
            _fn[_nk] = fn;
            _mod[_nk] = mod;
            _nk = _nk + (u32)1;
            }
        return fn;
        }

    // The device address of par_done in src's module (a fixed-order kernel's
    // tiles set it), or 0.
    u64 doneCounter(u8* src)
        {
        if (gCu_getGlobal == (cuModuleGetGlobal_t*)0)
            return (u64)0;
        for (u32 i = (u32)0; i < _nk; i = i + (u32)1)
            if (_src[i] == (pointer)src && _mod[i] != (pointer)0)
                {
                u64 at = (u64)0;
                u64 bytes = (u64)0;
                if (gCu_getGlobal(&at, &bytes, _mod[i], "par_done") != (i32)0 || bytes != (u64)4)
                    return (u64)0;
                return at;
                }
        return (u64)0;
        }

    bool holds(ParChunk* proto, u8* src, ParLayout* l)
        {
        if (!_ready || l == (ParLayout*)0)
            return false;
        src = ParDevice.sectionFor(src, "ptx", true, (String*)0);
        if (src == (u8*)0)
            return false;   // no PTX printed (SPIR-V alone, say)
        for (u32 i = (u32)0; i < _nrefused; i = i + (u32)1)
            if (_refused[i] == (pointer)src)
                return false;
        gCu_ctxSetCurrent(_ctx);
        // The block laid out from this worker's own section (`byval`).
        ParLayout* ml = ParDevice.workerLayout(proto, src, l);
        // A block with a divide-by-zero flag word runs in one launch, which
        // binds and reads it (ParCuda.runOne).
        bool ok = ml != (ParLayout*)0 && ml.dz == (i64)0 && ParCuda.tileable(ml) && kernel(src) != (pointer)0;
        if (!ok && _nrefused < (u32)64)
            {
            _refused[_nrefused] = (pointer)src;
            _nrefused = _nrefused + (u32)1;
            }
        return ok;
        }

    // Pinned staging of at least `bytes` for slot d.
    u8* staging(u32 d, bool up, i64 bytes)
        {
        u8* cur = up ? _up[d] : _down[d];
        i64 cap = up ? _upCap[d] : _downCap[d];
        if (cur != (u8*)0 && cap >= bytes)
            return cur;
        if (cur != (u8*)0)
            gCu_hostFree((pointer)cur);
        pointer p = (pointer)0;
        if (gCu_hostAlloc(&p, (u64)bytes, (u32)0) != (i32)0)
            p = (pointer)0;
        if (up) { _up[d] = (u8*)p; _upCap[d] = p != (pointer)0 ? bytes : (i64)0; }
        else { _down[d] = (u8*)p; _downCap[d] = p != (pointer)0 ? bytes : (i64)0; }
        return (u8*)p;
        }

    // Device memory of at least `need` bytes at *mem: what is there if it is
    // big enough, else a new allocation (the old one freed).
    bool devBuf(u64* mem, i64* cap, i64 need)
        {
        if (need < (i64)1)
            need = (i64)1;
        if (*mem != (u64)0 && *cap >= need)
            return true;
        if (*mem != (u64)0)
            gCu_free(*mem);
        *mem = (u64)0;
        *cap = (i64)0;
        if (gCu_alloc(mem, (u64)need) != (i32)0)
            return false;
        *cap = need;
        return true;
        }

    // Whether the read-only footprinted array of slot q is the one this
    // worker saw last run, unwritten since, and fits what is left of budget.
    bool wholeAgain(u32 q, pointer host, i64 len, i64* budget)
        {
        i64 gen = len >= (i64)65536 ? ParDevice.generation(host) : (i64)-1;
        bool again = gen != (i64)-1 && _seenHost[q] == host && _seenLen[q] == len && _seenGen[q] == gen;
        _seenHost[q] = host;
        _seenLen[q] = len;
        _seenGen[q] = gen;
        if (!again || len > *budget)
            return false;
        *budget = *budget - len;
        return true;
        }

    // Slot nd's copy of a read-only array: sent unless this device holds
    // this block at its current generation.
    bool whole(u32 nd, pointer host, i64 len)
        {
        i64 gen = len >= (i64)65536 ? ParDevice.generation(host) : (i64)-1;
        if (_whole[nd] != (u64)0 && _wholeHost[nd] == host && _wholeLen[nd] == len && gen != (i64)-1 && _wholeGen[nd] == gen)
            {
            if (ParDevice.reporting())
                Log.info("par: %s: %ld bytes already on the GPU, unchanged since", identity().cString(), len);
            return true;
            }
        _wholeHost[nd] = (pointer)0;
        if (!devBuf(&_whole[nd], &_wholeCap[nd], len) || gCu_toDevice(_whole[nd], host, (u64)len) != (i32)0)
            return false;
        if (gen != (i64)-1)
            {
            _wholeHost[nd] = host;
            _wholeLen[nd] = len;
            _wholeGen[nd] = gen;
            }
        return true;
        }

    bool prepare(ParChunk* proto, u8* src, ParLayout* l, i64 tile)
        {
        ParDevice.fetchUsed(proto.objBytes(), l);
        gCu_ctxSetCurrent(_ctx);
        src = ParDevice.sectionFor(src, "ptx", true, (String*)0);
        if (src == (u8*)0)
            return false;
        _proto = proto;
        _l = ParDevice.workerLayout(proto, src, l);
        if (_l == (ParLayout*)0)
            return false;
        l = _l;
        _tile = tile;
        _kernel = kernel(src);
        if (_kernel == (pointer)0)
            return false;
        // A tile sent back as raw partials (to a coordinator that folds them
        // by its own count) keeps the device fold.
        _doneAt = l.tree != (i64)0 && !proto.rawPartials() ? doneCounter(src) : (u64)0;
        u8* obj = proto.objBytes();
        _snap = (u8*)malloc((u64)l.size);
        if (_snap == (u8*)0)
            return false;
        memcpy((pointer)_snap, (pointer)obj, (u64)l.size);
        // What this run writes is out of date everywhere else from now (a
        // kernel may write a pinned block in place, which no fault sees).
        ParDevice.wroteAll(obj, l);
        // The un-footprinted read-only buffers and globals, whole, once per
        // device per run, and not at all when this device already holds them
        // unwritten since.
        u32 nd = (u32)2;
        bool ok = true;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufFp[i] == (i64)0 && !whole(nd, *(pointer*)(obj + l.bufOff[i]), l.bufLen[i]))
                ok = false;
            nd = nd + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globFp[i] == (i64)0 && !whole(nd, l.globPtr[i], l.globLen[i]))
                ok = false;
            nd = nd + (u32)1;
            }
        _nparams = nd + l.nred;
        // Slices per slot, sized for a tile; which buffers are pinned; which
        // read-only ones go whole this time (a quarter of the free memory at
        // most).
        l.plan(0, tile);
        i64 upMax = (i64)0;
        i64 downMax = (i64)0;
        u64 memTotal = (u64)0;
        u64 memFree = (u64)0;
        memory(&memTotal, &memFree);
        i64 budget = (i64)(memFree >> (u64)2);
        u32 q = (u32)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            _sliceMax[q] = (i64)0;
            _pin[q] = false;
            _asWhole[q] = false;
            if (l.bufFp[i] != (i64)0 && l.bufIn[i] != (i64)0
                && wholeAgain(q, *(pointer*)(obj + l.bufOff[i]), l.bufLen[i], &budget))
                {
                _asWhole[q] = true;
                if (!whole((u32)2 + q, *(pointer*)(obj + l.bufOff[i]), l.bufLen[i]))
                    ok = false;
                }
            else if (l.bufFp[i] != (i64)0)
                {
                _sliceMax[q] = (l.bufFpK[i] * tile + (l.bufFpHi[i] - l.bufFpLo[i])) * l.bufElem[i];
                _pin[q] = ParCuda.pinned(*(pointer*)(obj + l.bufOff[i]), l.bufLen[i]);
                if (!_pin[q])
                    {
                    upMax = upMax + _sliceMax[q];
                    if (l.bufIn[i] == (i64)0) downMax = downMax + _sliceMax[q];
                    }
                }
            q = q + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            _sliceMax[q] = (i64)0;
            _pin[q] = false;
            _asWhole[q] = false;
            if (l.globFp[i] != (i64)0 && l.globIn[i] != (i64)0 && wholeAgain(q, l.globPtr[i], l.globLen[i], &budget))
                {
                _asWhole[q] = true;
                if (!whole((u32)2 + q, l.globPtr[i], l.globLen[i]))
                    ok = false;
                }
            else if (l.globFp[i] != (i64)0)
                {
                _sliceMax[q] = (l.globFpK[i] * tile + (l.globFpHi[i] - l.globFpLo[i])) * l.globElem[i];
                _pin[q] = ParCuda.pinned(l.globPtr[i], l.globLen[i]);
                if (!_pin[q])
                    {
                    upMax = upMax + _sliceMax[q];
                    if (l.globIn[i] == (i64)0) downMax = downMax + _sliceMax[q];
                    }
                }
            q = q + (u32)1;
            }
        _q = q;
        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
            downMax = downMax + (_doneAt != (u64)0 ? l.nparts : l.nback) * l.redStride[r];
        for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH && ok; d = d + (u32)1)
            {
            for (u32 b = (u32)0; b < q; b = b + (u32)1)
                if (_sliceMax[b] > (i64)0 && !devBuf(&_slice[d * (u32)32 + b], &_sliceCap[d * (u32)32 + b], _sliceMax[b]))
                    ok = false;
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                if (!devBuf(&_partDev[d * (u32)16 + r], &_partCap[d * (u32)16 + r], l.nparts * l.redStride[r]))
                    ok = false;
            if (ok && upMax > (i64)0 && staging(d, true, upMax) == (u8*)0)
                ok = false;
            if (ok && downMax > (i64)0 && staging(d, false, downMax) == (u8*)0)
                ok = false;
            _slotTile[d] = (ParTile*)0;
            }
        _nextSlot = (u32)0;
        _oldest = (u32)0;
        _inFlight = (u32)0;
        if (!ok)
            finish();
        return ok;
        }

    // A run's end: the device memory stays for the next run (an allocation
    // and a free a run were most of a small block's time).
    void finish(void)
        {
        if (_snap != (u8*)0 && _l != (ParLayout*)0)
            ParDevice.wroteAll(_snap, _l);
        if (_snap != (u8*)0) { free((pointer)_snap); _snap = (u8*)0; }
        _proto = (ParChunk*)0;
        _l = (ParLayout*)0;
        }

    // The card's memory, by the driver, with this worker's context current.
    void memory(u64* total, u64* free)
        {
        *total = (u64)0;
        *free = (u64)0;
        if (gCu_memGetInfo == (cuMemGetInfo_t*)0 || _ctx == (pointer)0)
            return;
        gCu_ctxSetCurrent(_ctx);
        u64 f = (u64)0;
        u64 tt = (u64)0;
        if (gCu_memGetInfo(&f, &tt) == (i32)0)
            {
            *total = tt;
            *free = f;
            }
        }
    bool take(ParTile* t, ParChunk* proto, u8* src, ParLayout* l)
        {
        if (_inFlight >= (u32)PAR_CU_DEPTH || _l == (ParLayout*)0)
            return false;
        l = _l;
        gCu_ctxSetCurrent(_ctx);
        u32 d = _nextSlot;
        _tTake[d] = ParDevice.nowUs();
        u8* obj = proto.objBytes();
        i64 tlo = t.lo;
        i64 thi = t.hi;
        l.plan(tlo, thi);
        _span[d * (u32)3 + 0] = tlo;
        _span[d * (u32)3 + 1] = thi;
        _span[d * (u32)3 + 2] = l.per;
        bool ok = true;
        u8* up = _up[d];
        i64 at = (i64)0;
        u32 b = (u32)0;
        _dev[d * (u32)52 + 0] = (u64)1;
        _dev[d * (u32)52 + 1] = (u64)1;
        u32 pi = (u32)2;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufFp[i] != (i64)0 && !_asWhole[b])
                {
                i64 count = l.bufLen[i] / l.bufElem[i];
                i64 e0 = ParCuda.sliceLo(l.bufFpK[i], l.bufFpLo[i], tlo, count);
                i64 e1 = ParCuda.sliceHi(l.bufFpK[i], l.bufFpHi[i], thi, count);
                i64 bytes = (e1 - e0) * l.bufElem[i];
                pointer srcp = (pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]);
                if (bytes > (i64)0 && _pin[b])
                    {
                    if (gCu_toDeviceAsync(_slice[d * (u32)32 + b], srcp, (u64)bytes, _copy[d]) != (i32)0)
                        ok = false;
                    }
                else if (bytes > (i64)0)
                    {
                    memcpy((pointer)(up + at), srcp, (u64)bytes);
                    if (gCu_toDeviceAsync(_slice[d * (u32)32 + b], (pointer)(up + at), (u64)bytes, _copy[d]) != (i32)0)
                        ok = false;
                    at = at + bytes;
                    }
                _dev[d * (u32)52 + pi] = _slice[d * (u32)32 + b] - (u64)(e0 * l.bufElem[i]);
                }
            else
                _dev[d * (u32)52 + pi] = _whole[pi];
            pi = pi + (u32)1;
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globFp[i] != (i64)0 && !_asWhole[b])
                {
                i64 count = l.globLen[i] / l.globElem[i];
                i64 e0 = ParCuda.sliceLo(l.globFpK[i], l.globFpLo[i], tlo, count);
                i64 e1 = ParCuda.sliceHi(l.globFpK[i], l.globFpHi[i], thi, count);
                i64 bytes = (e1 - e0) * l.globElem[i];
                if (l.globAll[i] != (i64)0 && l.globFpK[i] == (i64)1)
                    bytes = (i64)0;
                pointer srcp = (pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]);
                if (bytes > (i64)0 && _pin[b])
                    {
                    if (gCu_toDeviceAsync(_slice[d * (u32)32 + b], srcp, (u64)bytes, _copy[d]) != (i32)0)
                        ok = false;
                    }
                else if (bytes > (i64)0)
                    {
                    memcpy((pointer)(up + at), srcp, (u64)bytes);
                    if (gCu_toDeviceAsync(_slice[d * (u32)32 + b], (pointer)(up + at), (u64)bytes, _copy[d]) != (i32)0)
                        ok = false;
                    at = at + bytes;
                    }
                _dev[d * (u32)52 + pi] = _slice[d * (u32)32 + b] - (u64)(e0 * l.globElem[i]);
                }
            else
                _dev[d * (u32)52 + pi] = _whole[pi];
            pi = pi + (u32)1;
            b = b + (u32)1;
            }
        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
            {
            _dev[d * (u32)52 + pi] = _partDev[d * (u32)16 + r];
            pi = pi + (u32)1;
            }
        if (!ok)
            return false;
        if (gCu_eventRecord(_upDone[d], _copy[d]) != (i32)0 || gCu_streamWait(_compute, _upDone[d], (u32)0) != (i32)0)
            return false;
        for (u32 i = (u32)0; i < _nparams; i = i + (u32)1)
            _params[d * (u32)52 + i] = (pointer)&_dev[d * (u32)52 + i];
        _params[d * (u32)52 + 0] = (pointer)_snap;
        _params[d * (u32)52 + 1] = (pointer)&_span[d * (u32)3 + 0];
        u32 group = (u32)256;
        u32 grid = (u32)((l.threads + (i64)group - (i64)1) / (i64)group);
        if (_doneAt != (u64)0 && gCu_toDeviceAsync(_doneAt, (pointer)&gParCuDoneFar, (u64)4, _compute) != (i32)0)
            return false;
        if (gCu_launch(_kernel, grid, (u32)1, (u32)1, group, (u32)1, (u32)1, (u32)0, _compute, &_params[d * (u32)52 + 0],
                            (pointer*)0) != (i32)0)
            return false;
        if (_doneAt != (u64)0 && gCu_toDeviceAsync(_doneAt, (pointer)&gParCuDoneZero, (u64)4, _compute) != (i32)0)
            return false;
        _tLaunched[d] = ParDevice.nowUs();
        if (gCu_eventRecord(_kernelDone[d], _compute) != (i32)0 || gCu_streamWait(_copy[d], _kernelDone[d], (u32)0) != (i32)0)
            return false;
        u8* down = _down[d];
        at = (i64)0;
        b = (u32)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufFp[i] != (i64)0 && l.bufIn[i] == (i64)0)
                {
                i64 count = l.bufLen[i] / l.bufElem[i];
                i64 e0 = ParCuda.sliceLo(l.bufFpK[i], l.bufFpLo[i], tlo, count);
                i64 e1 = ParCuda.sliceHi(l.bufFpK[i], l.bufFpHi[i], thi, count);
                i64 bytes = (e1 - e0) * l.bufElem[i];
                pointer dst = _pin[b] ? (pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]) : (pointer)(down + at);
                if (bytes > (i64)0 && gCu_toHostAsync(dst, _slice[d * (u32)32 + b], (u64)bytes, _copy[d]) != (i32)0)
                    ok = false;
                if (!_pin[b]) at = at + bytes;
                }
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globFp[i] != (i64)0 && l.globIn[i] == (i64)0)
                {
                i64 count = l.globLen[i] / l.globElem[i];
                i64 e0 = ParCuda.sliceLo(l.globFpK[i], l.globFpLo[i], tlo, count);
                i64 e1 = ParCuda.sliceHi(l.globFpK[i], l.globFpHi[i], thi, count);
                i64 bytes = (e1 - e0) * l.globElem[i];
                pointer dst = _pin[b] ? (pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]) : (pointer)(down + at);
                if (bytes > (i64)0 && gCu_toHostAsync(dst, _slice[d * (u32)32 + b], (u64)bytes, _copy[d]) != (i32)0)
                    ok = false;
                if (!_pin[b]) at = at + bytes;
                }
            b = b + (u32)1;
            }
        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
            {
            i64 bytes = (_doneAt != (u64)0 ? l.nparts : l.nback) * l.redStride[r];
            if (gCu_toHostAsync((pointer)(down + at), _partDev[d * (u32)16 + r], (u64)bytes, _copy[d]) != (i32)0)
                ok = false;
            at = at + bytes;
            }
        if (!ok || gCu_eventRecord(_tileDone[d], _copy[d]) != (i32)0)
            return false;
        _slotTile[d] = t;
        _slotStart[d] = ParDevice.nowUs();
        t.worker = (ParWorker*)self;
        _nextSlot = (d + (u32)1) % (u32)PAR_CU_DEPTH;
        _inFlight = _inFlight + (u32)1;
        return true;
        }

    // Finish the oldest slot's tile: its unpinned downloads to the host, its
    // partials into a chunk copy.
    ParTile* complete(u32 d)
        {
        ParTile* t = _slotTile[d];
        ParLayout* l = _l;
        u8* obj = _proto.objBytes();
        u8* down = _down[d];
        i64 at = (i64)0;
        u32 b = (u32)0;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufFp[i] != (i64)0 && l.bufIn[i] == (i64)0 && !_pin[b])
                {
                i64 count = l.bufLen[i] / l.bufElem[i];
                i64 e0 = ParCuda.sliceLo(l.bufFpK[i], l.bufFpLo[i], t.lo, count);
                i64 e1 = ParCuda.sliceHi(l.bufFpK[i], l.bufFpHi[i], t.hi, count);
                i64 bytes = (e1 - e0) * l.bufElem[i];
                if (bytes > (i64)0)
                    memcpy((pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]), (pointer)(down + at), (u64)bytes);
                at = at + bytes;
                }
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globFp[i] != (i64)0 && l.globIn[i] == (i64)0 && !_pin[b])
                {
                i64 count = l.globLen[i] / l.globElem[i];
                i64 e0 = ParCuda.sliceLo(l.globFpK[i], l.globFpLo[i], t.lo, count);
                i64 e1 = ParCuda.sliceHi(l.globFpK[i], l.globFpHi[i], t.hi, count);
                i64 bytes = (e1 - e0) * l.globElem[i];
                if (bytes > (i64)0)
                    memcpy((pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]), (pointer)(down + at), (u64)bytes);
                at = at + bytes;
                }
            b = b + (u32)1;
            }
        if (l.nred > (u32)0)
            {
            l.plan(t.lo, t.hi);
            u8* parts[16];
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                {
                parts[r] = down + at;
                at = at + (_doneAt != (u64)0 ? l.nparts : l.nback) * l.redStride[r];
                }
            if (_proto.rawPartials())
                {
                t.raw = Data.withLength((u32)0);
                for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                    t.raw.appendBytes(parts[r], (u32)(l.nback * l.redStride[r]));
                }
            else if (_doneAt != (u64)0)
                t.partial = l.treeTile(_proto, &parts[0], t.lo);
            else
                {
                ParChunk* c = _proto.copyChunk();
                l.fold(c, &parts[0]);
                t.partial = c;
                }
            }
        t.done = true;
        t.usTaken = ParDevice.nowUs() - _slotStart[d];
        _slotTile[d] = (ParTile*)0;
        _oldest = (d + (u32)1) % (u32)PAR_CU_DEPTH;
        _inFlight = _inFlight - (u32)1;
        if (ParDevice.tracing())
            {
            i64 now = ParDevice.nowUs();
            Log.info("par: tile %ld [%ld, %ld) on %s: issue %ld us, done %ld us after taking it",
                     t.index, t.lo, t.hi, _identity.cString(), _tLaunched[d] - _tTake[d], now - _tTake[d]);
            }
        return t;
        }

    ParTile* poll(void)
        {
        if (_inFlight == (u32)0)
            return (ParTile*)0;
        gCu_ctxSetCurrent(_ctx);
        u32 d = _oldest;
        i32 rc = gCu_eventQuery(_tileDone[d]);
        if (rc != (i32)0)
            return (ParTile*)0;   // not ready (600), or an error the drain will see
        return complete(d);
        }

    bool waits(void)
        {
        return true;
        }
    bool waitFor(ParTile* t)
        {
        for (u32 d = (u32)0; d < (u32)PAR_CU_DEPTH; d = d + (u32)1)
            if (_slotTile[d] == t)
                {
                gCu_ctxSetCurrent(_ctx);      // the waiting thread's own current context
                gCu_eventSync(_tileDone[d]);
                return true;
                }
        return false;
        }

    void drain(void)
        {
        gCu_ctxSetCurrent(_ctx);
        while (_inFlight > (u32)0)
            {
            u32 d = _oldest;
            if (gCu_eventSync(_tileDone[d]) != (i32)0)
                {
                Log.error("par: a CUDA tile failed on %s", _identity.cString());
                _slotTile[d].done = true;
                _slotTile[d] = (ParTile*)0;
                _oldest = (d + (u32)1) % (u32)PAR_CU_DEPTH;
                _inFlight = _inFlight - (u32)1;
                continue;
                }
            complete(d);
            }
        }
    }

// CUDA's slots as a ParResidentOwner (#15): a resident block comes back by
// DMA from the slot's device memory, and the slot's copy is then current.
// An adopted DLPack tensor in CUDA memory (#774): its host range goes back,
// then the producer's deleter runs, when the last view of it goes.
class ParDLPackOwner
    {
    pointer managed;
    pointer host;

    void dealloc(void)
        {
        ParDevice.releaseExternal(host);
        parDLPackRelease(managed);
        }
    }

class ParCudaResident : ParResidentOwner
    {
    bool fetchBack(u32 slot, pointer host, i64 bytes)
        {
        return ParCuda.fetchSlot(slot, host, bytes);
        }
    void fetchedBack(u32 slot, pointer host)
        {
        if (slot >= (u32)PAR_CU_RES_PARK)
            gParCuParkGen[slot - (u32)PAR_CU_RES_PARK] = ParDevice.generation(host);
        else
            gParCuUpGen[slot] = ParDevice.generation(host);
        }
    }

// The once hook a pinned block's header carries (ParCuda.pinned).
void parCudaUnpin(pointer payload)
    {
    ParCuda.unpin(payload);
    }

// A deferred CUDA run (#1322): what the end of ParCuda.runOne does, done when
// the pending runs are drained. Its copies back were queued after its kernel
// and land in the parked blocks; finish waits for the last of them (the end
// event), says the run failed if the driver does, reads the divide-by-zero
// flag (a divide stops the program, status 70, naming the block, now rather
// than at the run), and times the run by its events.
class ParCudaDeferred : ParDeferred
    {
    pointer ctx;
    pointer ev0;
    pointer ev1;
    u32* flag;
    ParLayout* l;
    ParChunk* proto;
    i64 started;

    void finish(void)
        {
        if (gCu_ctxSetCurrent != (cuCtxSetCurrent_t*)0)
            gCu_ctxSetCurrent(ctx);
        bool ok = ev1 != (pointer)0 && gCu_eventSync(ev1) == (i32)0;
        i64 gpuUs = (i64)-1;
        if (ok)
            {
            f32 ms = (f32)0;
            if (gCu_eventElapsed(&ms, ev0, ev1) == (i32)0)
                gpuUs = (i64)((f64)ms * 1000.0);
            }
        gCu_eventDestroy(ev0);
        if (ev1 != (pointer)0)
            gCu_eventDestroy(ev1);
        if (!ok)
            {
            Log.error("par: the GPU run of %s failed", proto.parName());
            return;
            }
        if (flag != (u32*)0)
            ParDevice.dzCheck(l, flag);
        ParDevice.ranOnGpu(proto, l, gpuUs, gpuUs);
        }
    }
