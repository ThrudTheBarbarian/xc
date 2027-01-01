// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.
// ParVulkan.xc — runs a `par` block on a Vulkan GPU (Linux), for Par.run when
// ParDevice chooses the GPU.
//
// The compiler gives each block its kernel as a SPIR-V module (gpuSource()),
// under the same header line as the Metal and CUDA runtimes read
// (ParDevice.xc), followed by ` spirv=<words>`, a NUL, padding to four bytes
// and the module. libvulkan.so.1 is loaded when a block first asks for the
// GPU and its entry points are looked up by name, so a machine without a
// Vulkan driver runs every block on the CPU. Loading a library needs the
// dynamic glibc link (xcc -dynamic); a static program runs blocks on the CPU.
//
// The kernel's interface (par-spirv-wgsl.md): binding 0 the block object,
// bindings 1.. the captured arrays, globals and reduction partials in the
// header's order, push constants lo / hi / per. Buffers are host-visible and
// coherent: copied in, one dispatch of 64-wide groups, copied back, partials
// folded in thread order (ParLayout.fold).
//
// Vulkan structures are filled as bytes at their C offsets (x86-64), which
// keeps this file free of a header and of any layout guesswork.
//
// XC_PAR_VULKAN_DEVICE=<n> picks the n-th Vulkan device; by default the first
// discrete GPU, else the first integrated one, else the first of any kind.
#import "ParDevice.xc"
// The tiled matrix kernel, only in a unit that may have a matrix product
// (the driver's PAR_MATMUL) and in libRuntime.
#if PAR_MATMUL
#import "ParGemmGpu.xc"
#endif
#import "ParWorker.xc"
#define PAR_VK_DEPTH 3
#import "ParSoftFloat.xc"   // correctly rounded division and sqrt for accuracy blocks

// The Vulkan loader: vulkan-1.dll on Windows, libvulkan.so on Android, and
// libvulkan.so.1 on Linux, where only a dynamically linked program can load it.
#if OS_windows
pointer LoadLibraryA(u8* name);
pointer GetProcAddress(pointer module, u8* name);
#elif LIBC_glibc || OS_android
pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);
#endif
pointer malloc(u64 n);
void free(pointer p);
pointer calloc(u64 n, u64 size);
pointer memcpy(pointer dst, pointer src, u64 n);
#if OS_linux || OS_android
// A deferred run lands its results by replacing a parked block's pages
// (#1417): Vulkan needs the dynamic C library, which has these.
pointer mmap(pointer addr, u64 len, i32 prot, i32 flags, i32 fd, i64 off);
pointer mremap(pointer old, u64 oldLen, u64 newLen, i32 flags, pointer to);
i32 munmap(pointer addr, u64 len);
#endif
pointer memset(pointer dst, i32 c, u64 n);
u8* getenv(u8* name);

typedef i32 vkCreateInstance_t(pointer info, pointer alloc, pointer* out);
typedef i32 vkEnumeratePhysicalDevices_t(pointer inst, u32* count, pointer* devices);
typedef void vkGetPhysicalDeviceProperties_t(pointer pd, pointer props);
typedef void vkGetPhysicalDeviceProperties2_t(pointer pd, pointer props);
typedef void vkGetPhysicalDeviceFeatures_t(pointer pd, pointer feats);
typedef void vkGetPhysicalDeviceFeatures2_t(pointer pd, pointer feats);
typedef void vkGetPhysicalDeviceMemoryProperties_t(pointer pd, pointer props);
typedef void vkGetPhysicalDeviceMemoryProperties2_t(pointer pd, pointer props);
typedef void vkGetPhysicalDeviceQueueFamilyProperties_t(pointer pd, u32* count, pointer props);
typedef i32 vkCreateDevice_t(pointer pd, pointer info, pointer alloc, pointer* out);
typedef i32 vkEnumerateDeviceExtensionProperties_t(pointer pd, u8* layer, u32* count, pointer props);
typedef pointer vkGetDeviceProcAddr_t(pointer dev, u8* name);
// VK_EXT_external_memory_host: a `simd:` block imported as the buffer's memory.
typedef i32 vkGetMemoryHostPointerPropertiesEXT_t(pointer dev, u32 handleType, pointer host, pointer props);
typedef void vkGetDeviceQueue_t(pointer dev, u32 family, u32 index, pointer* out);
typedef i32 vkCreateBuffer_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef void vkDestroyBuffer_t(pointer dev, u64 buf, pointer alloc);
typedef void vkGetBufferMemoryRequirements_t(pointer dev, u64 buf, pointer reqs);
typedef i32 vkAllocateMemory_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef void vkFreeMemory_t(pointer dev, u64 mem, pointer alloc);
typedef i32 vkBindBufferMemory_t(pointer dev, u64 buf, u64 mem, u64 offset);
typedef i32 vkMapMemory_t(pointer dev, u64 mem, u64 offset, u64 size, u32 flags, pointer* out);
typedef i32 vkCreateDescriptorSetLayout_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef i32 vkCreatePipelineLayout_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef i32 vkCreateShaderModule_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef i32 vkCreateComputePipelines_t(pointer dev, u64 cache, u32 n, pointer infos, pointer alloc, u64* out);
typedef i32 vkCreateDescriptorPool_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef void vkDestroyDescriptorPool_t(pointer dev, u64 pool, pointer alloc);
typedef i32 vkAllocateDescriptorSets_t(pointer dev, pointer info, u64* out);
typedef void vkUpdateDescriptorSets_t(pointer dev, u32 nw, pointer writes, u32 nc, pointer copies);
typedef i32 vkCreateCommandPool_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef i32 vkAllocateCommandBuffers_t(pointer dev, pointer info, pointer* out);
typedef i32 vkBeginCommandBuffer_t(pointer cb, pointer info);
typedef i32 vkEndCommandBuffer_t(pointer cb);
typedef i32 vkResetCommandBuffer_t(pointer cb, u32 flags);
typedef void vkCmdBindPipeline_t(pointer cb, u32 point, u64 pipeline);
typedef void vkCmdBindDescriptorSets_t(pointer cb, u32 point, u64 layout, u32 first, u32 n, u64* sets, u32 nd,
                                       pointer dyn);
typedef void vkCmdPushConstants_t(pointer cb, u64 layout, u32 stages, u32 offset, u32 size, pointer values);
typedef void vkCmdDispatch_t(pointer cb, u32 x, u32 y, u32 z);
typedef void vkCmdCopyBuffer_t(pointer cb, u64 src, u64 dst, u32 n, pointer regions);
typedef void vkCmdPipelineBarrier_t(pointer cb, u32 srcStages, u32 dstStages, u32 deps, u32 nm, pointer mem,
                                    u32 nb, pointer bufs, u32 ni, pointer imgs);
typedef i32 vkCreateFence_t(pointer dev, pointer info, pointer alloc, u64* out);
typedef void vkDestroyFence_t(pointer dev, u64 fence, pointer alloc);
typedef i32 vkQueueSubmit_t(pointer q, u32 n, pointer submits, u64 fence);
typedef i32 vkWaitForFences_t(pointer dev, u32 n, u64* fences, u32 all, u64 timeout);
typedef i32 vkGetFenceStatus_t(pointer dev, u64 fence);
typedef i32 vkResetFences_t(pointer dev, u32 n, u64* fences);
typedef i32 vkResetCommandBuffer_t(u64 cb, u32 flags);

// The pipelines made so far: each gpuSource() pointer, its pipeline, layout
// and number of bindings (0 when it did not build).
pointer gParVkSrc[64];
u64 gParVkPipe[64];
// The fold entry point's own pipeline (bug 645), from the same module: 0 when
// the kernel has none. It is dispatched after the kernel to combine the
// workgroups' partials on the device.
u64 gParVkFold[64];
i64 gParVkWg[64];      // the kernel's workgroup size: 256 (header ` wg=256`), else 64
u64 gParVkFull[64];    // the kernel specialised for whole workgroups (header ` full`), or 0
// Items a thread for a device reduction (issue #13), per kernel: one item a
// thread (split over dispatches, through the full form) against many, each
// timed on one warm run of the same range, the faster kept. The range timed
// (its item count), the runs so far, the two times (us), and the choice
// (0 none yet, 1 one item, 2 many).
i64 gParVkTuneN[64];
u32 gParVkTuneRuns[64];
i64 gParVkTuneUs[128];
u32 gParVkTunePick[64];
u64 gParVkLayout[64];
u64 gParVkSetLayout[64];
u32 gParVkBindings[64];
u32 gParVkKernels;
// One descriptor pool, descriptor set and command buffer PER SLOT, kept across
// runs: creating them a run was the bulk of the per-run host cost.
u64 gParVkDpool[64];
u64 gParVkDset[64];
u64 gParVkCb[64];
// Deferred runs' frames (#1322, #1417): a run the host does not wait for
// keeps its command buffer, descriptor set, fence and a buffer per binding
// (host-visible; on a discrete GPU a device copy beside it) until it is
// drained, so the next run takes another frame. The GPU only ever sees these
// driver-owned buffers: the program's arrays are copied in before the
// submission and back at the drain, so parking them (no access) never
// touches memory the driver maps. One frame more than ParDevice keeps runs
// pending (PAR_DEFER_DEPTH), so a free one is found within the cap.
// Command buffers and sets by [slot * frames + frame], buffers by
// [frame * PAR_VK_FB + binding].
#define PAR_VK_FRAMES 4
#define PAR_VK_FB 49
u64 gParVkFCb[256];
u64 gParVkFSet[256];
u64 gParVkFFence[PAR_VK_FRAMES];
u32 gParVkFBusy[PAR_VK_FRAMES];
u32 gParVkFNext;
u64 gParVkFB[196];        // host-visible buffer
u64 gParVkFM[196];        // its memory
u8* gParVkFP[196];        // its mapping
u64 gParVkFD[196];        // the device copy (discrete), else 0
u64 gParVkFDM[196];       // its memory
i64 gParVkFC[196];        // the size they hold

// The buffers of the last runs, by binding slot, kept for the next: a block
// run again (or another of the same shape) reuses them where they are big
// enough, as allocating GPU memory costs more than most blocks' work. Host
// buffer, its memory and mapping; the device copy and its memory (discrete
// GPUs); the size they hold.
u64 gParVkBuf[49];
u64 gParVkMem[49];
u8* gParVkMap[49];
u64 gParVkDev[49];
u64 gParVkDMem[49];
i64 gParVkCap[49];

// Little-endian stores into a structure's bytes.
void _vk32(u8* b, u32 at, u32 v)
    {
    *(u32*)(pointer)(b + at) = v;
    }

void _vk64(u8* b, u32 at, u64 v)
    {
    *(u64*)(pointer)(b + at) = v;
    }

void _vkp(u8* b, u32 at, pointer v)
    {
    *(pointer*)(pointer)(b + at) = v;
    }

// The entry points, device and queue, for the worker below (a class's static
// ivars are its own).
vkCreateBuffer_t* gVk_createBuffer;
vkDestroyBuffer_t* gVk_destroyBuffer;
vkGetBufferMemoryRequirements_t* gVk_bufferReqs;
vkAllocateMemory_t* gVk_allocate;
vkFreeMemory_t* gVk_freeMemory;
vkBindBufferMemory_t* gVk_bind;
vkMapMemory_t* gVk_map;
vkCreateDescriptorPool_t* gVk_createPool;
vkDestroyDescriptorPool_t* gVk_destroyPool;
vkAllocateDescriptorSets_t* gVk_allocateSets;
vkUpdateDescriptorSets_t* gVk_updateSets;
vkAllocateCommandBuffers_t* gVk_allocateCommands;
vkBeginCommandBuffer_t* gVk_begin;
vkEndCommandBuffer_t* gVk_end;
vkCmdBindPipeline_t* gVk_bindPipeline;
vkCmdBindDescriptorSets_t* gVk_bindSets;
vkCmdPushConstants_t* gVk_push;
vkCmdDispatch_t* gVk_dispatch;
vkCmdCopyBuffer_t* gVk_copy;
vkCmdPipelineBarrier_t* gVk_barrier;
vkCreateFence_t* gVk_createFence;
vkDestroyFence_t* gVk_destroyFence;
vkQueueSubmit_t* gVk_submit;
vkWaitForFences_t* gVk_wait;
vkResetFences_t* gVk_resetFences;
vkResetCommandBuffer_t* gVk_resetCmd;
vkGetFenceStatus_t* gVk_fenceStatus;
pointer gVkDev;
pointer gVkQueue;
u64 gVkCmdPool;
bool gVkDiscrete;
u8* gVkMemProps;        // VkPhysicalDeviceMemoryProperties, for the workers' memory()
// The free figure, where the device lists VK_EXT_memory_budget: the heaps'
// budgets less their usage, asked afresh at each memory() call.
pointer gVkPd;
vkGetPhysicalDeviceMemoryProperties2_t* gVkMemProps2;
bool gVkBudget;
// An integrated GPU whose driver imports host memory (VK_EXT_external_memory_host):
// a `simd:` block is bound where it lies, with no copy either way.
bool gVkHostImport;
vkGetMemoryHostPointerPropertiesEXT_t* gVk_hostPtrProps;
pointer gParVkHost[49];     // the `simd:` block binding slot i imports, or 0
// The block single-shot slot i holds an unchanged copy of (#15), as CUDA's
// slots: an input of 64 KB and more whose generation (ParDevice.generation)
// is the one copied is not sent again.
pointer gParVkUpHost[49];
i64 gParVkUpLen[49];
i64 gParVkUpGen[49];
// Residency (#1444, as CUDA's #15): a single-shot slot's device buffer may
// keep the only current copy of an output a run wrote whole; the host's
// pages are parked, and a host access, another run's use of the slot, or the
// slot being dropped copies it back (fetchSlot). Discrete cards only.
Object* gParVkOwner;            // the ParResidentOwner for Vulkan's slots
u64 gParVkFetchCb;              // fetchSlot's command buffer, made once
u64 gParVkFetchFence;           // and its fence
i64 gParVkFetchLen;             // the bytes fetchSlot last copied back (for fetchedBack)
// An import must not outlive its block. RADV puts every memory object the
// device holds in every submission, so an import whose pages have gone back
// to the system fails the next submission of ANY kernel ("The CS has been
// rejected", -14) and loses the device. When a block goes (parVulkanFreed,
// called before its pages are freed) the single-shot slots and every tile
// worker that imported it let it go at once. The workers that ever imported
// a block are listed here (not retained: a worker leaves when it goes).
#define PAR_VK_WORKERS 16
pointer gParVkWorker[PAR_VK_WORKERS];
void parVulkanFreed(pointer payload);
void parVulkanResFreed(pointer payload);

class ParVulkan
    {
    static i32 _state;          // 0 not tried, 1 ready, 2 no driver or no GPU
    static pointer _dev;
    static pointer _queue;
    static u32 _family;
    static u64 _cmdPool;
    static u8* _memProps;       // VkPhysicalDeviceMemoryProperties (520 bytes)
    static vkGetMemoryHostPointerPropertiesEXT_t* _hostPtrProps;
    static bool _hostImport;    // integrated, and the driver imports host memory
    static u64 _hostAlign;      // the driver's minImportedHostPointerAlignment; a page-aligned `simd:` block meets 16 KB
    static vkCreateBuffer_t* _createBuffer;
    static vkDestroyBuffer_t* _destroyBuffer;
    static vkGetBufferMemoryRequirements_t* _bufferReqs;
    static vkAllocateMemory_t* _allocate;
    static vkFreeMemory_t* _freeMemory;
    static vkBindBufferMemory_t* _bind;
    static vkMapMemory_t* _map;
    static vkCreateDescriptorSetLayout_t* _createSetLayout;
    static vkCreatePipelineLayout_t* _createLayout;
    static vkCreateShaderModule_t* _createModule;
    static vkCreateComputePipelines_t* _createPipelines;
    static vkCreateDescriptorPool_t* _createPool;
    static vkDestroyDescriptorPool_t* _destroyPool;
    static vkAllocateDescriptorSets_t* _allocateSets;
    static vkUpdateDescriptorSets_t* _updateSets;
    static vkCreateCommandPool_t* _createCommandPool;
    static vkAllocateCommandBuffers_t* _allocateCommands;
    static vkBeginCommandBuffer_t* _begin;
    static vkEndCommandBuffer_t* _end;
    static vkCmdBindPipeline_t* _bindPipeline;
    static vkCmdBindDescriptorSets_t* _bindSets;
    static vkCmdPushConstants_t* _push;
    static vkCmdDispatch_t* _dispatch;
    static vkCmdCopyBuffer_t* _copy;
    static vkCmdPipelineBarrier_t* _barrier;
    static bool _discrete;      // the kernel's buffers in the GPU's memory, copied through staging
    static bool _int64;         // the device has 64-bit integers (shaderInt64); V3D has not
    static bool _float64;       // the device has doubles (shaderFloat64); V3D has not
    static bool _int8Storage;   // the device writes 8-bit integers in storage buffers (storageBuffer8BitAccess)
    static String* _identity;   // the chosen device, for auto's hardware key (ParDevice)
    static vkCreateFence_t* _createFence;
    static vkDestroyFence_t* _destroyFence;
    static vkQueueSubmit_t* _submit;
    static vkWaitForFences_t* _wait;
    static vkResetFences_t* _resetFences;
    static u64 _fence;          // one fence, reset and reused: a create and a destroy a run was latency
    static vkResetCommandBuffer_t* _resetCmd;
    static bool _lost;          // the device was lost: nothing more goes to it
    static i64 _submits;        // submissions so far, for XC_PAR_VULKAN_LOSE
    static i64 _loseAfter;      // XC_PAR_VULKAN_LOSE=<n>, or 0
    static bool _loseRead;

#if OS_windows || LIBC_glibc || OS_android
    static pointer _lib;

    static pointer fn(u8* name)
        {
#if OS_windows
        return GetProcAddress(_lib, name);
#else
        return dlsym(_lib, name);
#endif
        }
#endif

    // The GPU, for the hardware key auto's learned choices are kept under
    // (ParDevice), or "" when there is none.
    static String* identity(void)
        {
        if (!start() || _identity == (String*)0)
            return String.withCString("");
        return _identity;
        }

    // Whether the device was lost: a submission it refused, or a fence or a
    // wait that answered with an error (VK_ERROR_DEVICE_LOST). A lost device
    // never signals the fences of what it was running, so nothing waits on
    // them again and no more work goes to it.
    static bool lost(void)
        {
        return _lost;
        }

    // The device is lost (rc, the Vulkan result that said so): said once,
    // naming it.
    static void markLost(i32 rc)
        {
        if (_lost)
            return;
        _lost = true;
        Log.error("par: the GPU %s was lost (Vulkan error %d); the rest of the work runs without it",
                  _identity != (String*)0 ? _identity.cString() : (u8*)"(Vulkan)", rc);
        }

    // A submission's result: false, and the device lost, when it failed.
    // XC_PAR_VULKAN_LOSE=<n> makes the device read as lost once its n-th
    // submission has gone, as when the driver finds the loss after the
    // submission returns: the test of the runtime's handling of a lost device.
    static bool submitted(i32 rc)
        {
        if (rc != (i32)0)
            {
            markLost(rc);
            return false;
            }
        if (!_loseRead)
            {
            _loseRead = true;
            String* v = Platform.env(String.withCString("XC_PAR_VULKAN_LOSE"));
            for (u32 i = (u32)0; i < v.byteLength() && v.byteAt(i) >= (u8)'0' && v.byteAt(i) <= (u8)'9'; i = i + (u32)1)
                _loseAfter = _loseAfter * (i64)10 + (i64)(v.byteAt(i) - (u8)'0');
            }
        _submits = _submits + (i64)1;
        if (_loseAfter > (i64)0 && _submits >= _loseAfter)
            markLost((i32)-4);
        return true;
        }

    // A fence's status or a wait's result, as the runtime reads it:
    // VK_ERROR_DEVICE_LOST (-4) once the device is lost, and an error marks
    // it lost.
    static i32 fenceResult(i32 rc)
        {
        if (_lost)
            return (i32)-4;
        if (rc < (i32)0)
            markLost(rc);
        return rc;
        }

    // Whether the device lists the extension `name`.
    static bool deviceHas(vkEnumerateDeviceExtensionProperties_t* enumerateExt, pointer pd, u8* name)
        {
        if (enumerateExt == (vkEnumerateDeviceExtensionProperties_t*)0)
            return false;
        u32 ne = (u32)0;
        enumerateExt(pd, (u8*)0, &ne, (pointer)0);
        if (ne == (u32)0)
            return false;
        bool have = false;
        u8* ep = (u8*)malloc((u64)ne * (u64)260);   // VkExtensionProperties: name[256], specVersion
        if (enumerateExt(pd, (u8*)0, &ne, (pointer)ep) == (i32)0)
            for (u32 e = (u32)0; e < ne && !have; e = e + (u32)1)
                {
                u8* nm = ep + e * (u32)260;
                u32 k = (u32)0;
                while (name[k] != (u8)0 && nm[k] == name[k])
                    k = k + (u32)1;
                have = name[k] == (u8)0 && nm[k] == (u8)0;
                }
        free((pointer)ep);
        return have;
        }

    static bool start(void)
        {
        if (_state != (i32)0)
            return _state == (i32)1;
        _state = (i32)2;
#if OS_windows || LIBC_glibc || OS_android
#if OS_windows
        _lib = LoadLibraryA("vulkan-1.dll");
#elif OS_android
        _lib = dlopen("libvulkan.so", (i32)2);     // RTLD_NOW
#else
        _lib = dlopen("libvulkan.so.1", (i32)2);   // RTLD_NOW
#endif
        if (_lib == (pointer)0)
            return false;
        vkCreateInstance_t* createInstance = (vkCreateInstance_t*)fn("vkCreateInstance");
        vkEnumeratePhysicalDevices_t* enumerate = (vkEnumeratePhysicalDevices_t*)fn("vkEnumeratePhysicalDevices");
        vkGetPhysicalDeviceProperties_t* props = (vkGetPhysicalDeviceProperties_t*)fn("vkGetPhysicalDeviceProperties");
        vkGetPhysicalDeviceFeatures_t* feats = (vkGetPhysicalDeviceFeatures_t*)fn("vkGetPhysicalDeviceFeatures");
        vkGetPhysicalDeviceMemoryProperties_t* memProps =
            (vkGetPhysicalDeviceMemoryProperties_t*)fn("vkGetPhysicalDeviceMemoryProperties");
        vkGetPhysicalDeviceQueueFamilyProperties_t* families =
            (vkGetPhysicalDeviceQueueFamilyProperties_t*)fn("vkGetPhysicalDeviceQueueFamilyProperties");
        vkCreateDevice_t* createDevice = (vkCreateDevice_t*)fn("vkCreateDevice");
        vkGetDeviceQueue_t* getQueue = (vkGetDeviceQueue_t*)fn("vkGetDeviceQueue");
        _createBuffer = (vkCreateBuffer_t*)fn("vkCreateBuffer");
        _destroyBuffer = (vkDestroyBuffer_t*)fn("vkDestroyBuffer");
        _bufferReqs = (vkGetBufferMemoryRequirements_t*)fn("vkGetBufferMemoryRequirements");
        _allocate = (vkAllocateMemory_t*)fn("vkAllocateMemory");
        _freeMemory = (vkFreeMemory_t*)fn("vkFreeMemory");
        _bind = (vkBindBufferMemory_t*)fn("vkBindBufferMemory");
        _map = (vkMapMemory_t*)fn("vkMapMemory");
        _createSetLayout = (vkCreateDescriptorSetLayout_t*)fn("vkCreateDescriptorSetLayout");
        _createLayout = (vkCreatePipelineLayout_t*)fn("vkCreatePipelineLayout");
        _createModule = (vkCreateShaderModule_t*)fn("vkCreateShaderModule");
        _createPipelines = (vkCreateComputePipelines_t*)fn("vkCreateComputePipelines");
        _createPool = (vkCreateDescriptorPool_t*)fn("vkCreateDescriptorPool");
        _destroyPool = (vkDestroyDescriptorPool_t*)fn("vkDestroyDescriptorPool");
        _allocateSets = (vkAllocateDescriptorSets_t*)fn("vkAllocateDescriptorSets");
        _updateSets = (vkUpdateDescriptorSets_t*)fn("vkUpdateDescriptorSets");
        _createCommandPool = (vkCreateCommandPool_t*)fn("vkCreateCommandPool");
        _allocateCommands = (vkAllocateCommandBuffers_t*)fn("vkAllocateCommandBuffers");
        _begin = (vkBeginCommandBuffer_t*)fn("vkBeginCommandBuffer");
        _end = (vkEndCommandBuffer_t*)fn("vkEndCommandBuffer");
        _bindPipeline = (vkCmdBindPipeline_t*)fn("vkCmdBindPipeline");
        _bindSets = (vkCmdBindDescriptorSets_t*)fn("vkCmdBindDescriptorSets");
        _push = (vkCmdPushConstants_t*)fn("vkCmdPushConstants");
        _dispatch = (vkCmdDispatch_t*)fn("vkCmdDispatch");
        _copy = (vkCmdCopyBuffer_t*)fn("vkCmdCopyBuffer");
        _barrier = (vkCmdPipelineBarrier_t*)fn("vkCmdPipelineBarrier");
        _createFence = (vkCreateFence_t*)fn("vkCreateFence");
        _destroyFence = (vkDestroyFence_t*)fn("vkDestroyFence");
        _submit = (vkQueueSubmit_t*)fn("vkQueueSubmit");
        _wait = (vkWaitForFences_t*)fn("vkWaitForFences");
        _resetFences = (vkResetFences_t*)fn("vkResetFences");
        _resetCmd = (vkResetCommandBuffer_t*)fn("vkResetCommandBuffer");
        if (createInstance == (vkCreateInstance_t*)0 || enumerate == (vkEnumeratePhysicalDevices_t*)0 ||
            props == (vkGetPhysicalDeviceProperties_t*)0 || feats == (vkGetPhysicalDeviceFeatures_t*)0 ||
            memProps == (vkGetPhysicalDeviceMemoryProperties_t*)0 ||
            families == (vkGetPhysicalDeviceQueueFamilyProperties_t*)0 || createDevice == (vkCreateDevice_t*)0 ||
            getQueue == (vkGetDeviceQueue_t*)0 || _createBuffer == (vkCreateBuffer_t*)0 ||
            _destroyBuffer == (vkDestroyBuffer_t*)0 || _bufferReqs == (vkGetBufferMemoryRequirements_t*)0 ||
            _allocate == (vkAllocateMemory_t*)0 || _freeMemory == (vkFreeMemory_t*)0 ||
            _bind == (vkBindBufferMemory_t*)0 || _map == (vkMapMemory_t*)0 ||
            _createSetLayout == (vkCreateDescriptorSetLayout_t*)0 || _createLayout == (vkCreatePipelineLayout_t*)0 ||
            _createModule == (vkCreateShaderModule_t*)0 || _createPipelines == (vkCreateComputePipelines_t*)0 ||
            _createPool == (vkCreateDescriptorPool_t*)0 || _destroyPool == (vkDestroyDescriptorPool_t*)0 ||
            _allocateSets == (vkAllocateDescriptorSets_t*)0 || _updateSets == (vkUpdateDescriptorSets_t*)0 ||
            _createCommandPool == (vkCreateCommandPool_t*)0 || _allocateCommands == (vkAllocateCommandBuffers_t*)0 ||
            _begin == (vkBeginCommandBuffer_t*)0 || _end == (vkEndCommandBuffer_t*)0 ||
            _bindPipeline == (vkCmdBindPipeline_t*)0 || _bindSets == (vkCmdBindDescriptorSets_t*)0 ||
            _push == (vkCmdPushConstants_t*)0 || _dispatch == (vkCmdDispatch_t*)0 ||
            _createFence == (vkCreateFence_t*)0 || _destroyFence == (vkDestroyFence_t*)0 ||
            _submit == (vkQueueSubmit_t*)0 || _wait == (vkWaitForFences_t*)0)
            return false;

        // An instance for Vulkan 1.3 (SPIR-V 1.6).
        u8 app[48];
        u8 ici[64];
        memset((pointer)&app[0], (i32)0, (u64)48);
        memset((pointer)&ici[0], (i32)0, (u64)64);
        _vk32(&app[0], (u32)0, (u32)0);
        _vk32(&app[0], (u32)44, (u32)0x403000);        // VK_API_VERSION_1_3
        _vk32(&ici[0], (u32)0, (u32)1);
        _vkp(&ici[0], (u32)24, (pointer)&app[0]);
        pointer inst = (pointer)0;
        if (createInstance((pointer)&ici[0], (pointer)0, &inst) != (i32)0)
            return false;
        u32 n = (u32)0;
        enumerate(inst, &n, (pointer*)0);
        if (n == (u32)0)
            return false;
        if (n > (u32)16)
            n = (u32)16;
        pointer pds[16];
        enumerate(inst, &n, &pds[0]);

        // The device: XC_PAR_VULKAN_DEVICE, else discrete, else integrated, else the first.
        u8* pp = (u8*)malloc((u64)824);
        i32 pick = (i32)-1;
        String* wantS = Platform.env(String.withCString("XC_PAR_VULKAN_DEVICE"));
        u8* want = wantS.cString();
        if (want != (u8*)0 && want[0] >= (u8)'0' && want[0] <= (u8)'9')
            {
            // The whole number: a machine may list ten devices or more.
            i32 w = (i32)0;
            for (u32 i = (u32)0; want[i] >= (u8)'0' && want[i] <= (u8)'9' && w < (i32)100000; i = i + (u32)1)
                w = w * (i32)10 + (i32)(want[i] - (u8)'0');
            if (w < (i32)n)
                pick = w;
            }
        for (u32 kind = (u32)2; pick < (i32)0 && kind >= (u32)1; kind = kind - (u32)1)
            for (u32 i = (u32)0; i < n && pick < (i32)0; i = i + (u32)1)
                {
                props(pds[i], (pointer)pp);
                if (*(u32*)(pointer)(pp + 16) == kind)   // 2 discrete, 1 integrated
                    pick = (i32)i;
                }
        if (pick < (i32)0)
            pick = (i32)0;
        pointer pd = pds[pick];
        gVkPd = pd;
        gVkMemProps2 = (vkGetPhysicalDeviceMemoryProperties2_t*)fn("vkGetPhysicalDeviceMemoryProperties2");
        gVkBudget = gVkMemProps2 != (vkGetPhysicalDeviceMemoryProperties2_t*)0 &&
                    ParVulkan.deviceHas((vkEnumerateDeviceExtensionProperties_t*)fn("vkEnumerateDeviceExtensionProperties"),
                                        pd, "VK_EXT_memory_budget");
        // A discrete GPU reads host memory across the bus, slowly, and its own
        // memory, where the host can map it at all, is uncached for the host.
        props(pd, (pointer)pp);
        // "vulkan:<deviceName>:<vendorID>:<deviceID>", for auto's hardware key.
        _identity = String.withCString("vulkan:");
        _identity.appendCString(pp + 20);
        _identity.appendFormat(":%x:%x", *(u32*)(pointer)(pp + 8), *(u32*)(pointer)(pp + 12));
        _discrete = *(u32*)(pointer)(pp + 16) == (u32)2 && _copy != (vkCmdCopyBuffer_t*)0 &&
                    _barrier != (vkCmdPipelineBarrier_t*)0;
        free((pointer)pp);

        // 64-bit integers and doubles are enabled where the device has them. A
        // device without 64-bit integers (the Raspberry Pi 5's V3D) runs the
        // kernels compiled in the 32-bit span form (run, below).
        u8* has = (u8*)calloc((u64)1, (u64)220);
        feats(pd, (pointer)has);
        _int64 = *(u32*)(pointer)(has + 160) != (u32)0;
        _float64 = *(u32*)(pointer)(has + 156) != (u32)0;
        u8* on = (u8*)calloc((u64)1, (u64)220);
        _vk32(on, (u32)160, *(u32*)(pointer)(has + 160));
        _vk32(on, (u32)156, *(u32*)(pointer)(has + 156));
        free((pointer)has);
        // 8-bit storage (core since Vulkan 1.2), enabled where the device has
        // it: a kernel then writes a byte array with plain byte stores, not
        // two atomics on each byte's word (#7). A kernel that needs it runs on
        // the CPU where the device has none (run, below).
        // VkPhysicalDeviceFeatures2 (sType 1000059000) chaining
        // VkPhysicalDevice8BitStorageFeatures (sType 1000177000).
        _int8Storage = false;
        u8 f8[32];
        u8 f2[240];
        memset((pointer)&f8[0], (i32)0, (u64)32);
        memset((pointer)&f2[0], (i32)0, (u64)240);
        vkGetPhysicalDeviceFeatures2_t* feats2 = (vkGetPhysicalDeviceFeatures2_t*)fn("vkGetPhysicalDeviceFeatures2");
        if (feats2 != (vkGetPhysicalDeviceFeatures2_t*)0)
            {
            _vk32(&f8[0], (u32)0, (u32)1000177000);
            _vk32(&f2[0], (u32)0, (u32)1000059000);
            _vkp(&f2[0], (u32)8, (pointer)&f8[0]);
            feats2(pd, (pointer)&f2[0]);
            _int8Storage = *(u32*)(pointer)(&f8[0] + 16) != (u32)0;
            }
        u8 on8[32];
        memset((pointer)&on8[0], (i32)0, (u64)32);
        _vk32(&on8[0], (u32)0, (u32)1000177000);
        _vk32(&on8[0], (u32)16, (u32)1);

        // A queue family with compute.
        u32 nf = (u32)0;
        families(pd, &nf, (pointer)0);
        if (nf > (u32)16)
            nf = (u32)16;
        u8 qf[384];
        families(pd, &nf, (pointer)&qf[0]);
        u32 fam = (u32)0;
        while (fam < nf && (*(u32*)(pointer)(&qf[0] + fam * (u32)24) & (u32)2) == (u32)0)
            fam = fam + (u32)1;
        if (fam >= nf)
            return false;

        float pri = 1.0;
        u8 dq[40];
        u8 dci[72];
        memset((pointer)&dq[0], (i32)0, (u64)40);
        memset((pointer)&dci[0], (i32)0, (u64)72);
        _vk32(&dq[0], (u32)0, (u32)2);
        _vk32(&dq[0], (u32)20, fam);
        _vk32(&dq[0], (u32)24, (u32)1);
        _vkp(&dq[0], (u32)32, (pointer)&pri);
        _vk32(&dci[0], (u32)0, (u32)3);
        _vk32(&dci[0], (u32)20, (u32)1);
        _vkp(&dci[0], (u32)24, (pointer)&dq[0]);
        _vkp(&dci[0], (u32)64, (pointer)on);
        if (_int8Storage)
            _vkp(&dci[0], (u32)8, (pointer)&on8[0]);
        // An integrated GPU works in host memory already: with
        // VK_EXT_external_memory_host its driver binds a `simd:` block where
        // it lies (importBuffer), so the block is never copied. Asked for
        // only where the device lists it; a discrete card would read such
        // memory across the bus at every access, so it keeps its copies.
        vkEnumerateDeviceExtensionProperties_t* enumerateExt =
            (vkEnumerateDeviceExtensionProperties_t*)fn("vkEnumerateDeviceExtensionProperties");
        vkGetDeviceProcAddr_t* getDevProc = (vkGetDeviceProcAddr_t*)fn("vkGetDeviceProcAddr");
        u8* extName = "VK_EXT_external_memory_host";
        pointer extNames[1];
        extNames[0] = (pointer)extName;
        bool haveExt = false;
        if (!_discrete && enumerateExt != (vkEnumerateDeviceExtensionProperties_t*)0 &&
            getDevProc != (vkGetDeviceProcAddr_t*)0)
            {
            u32 ne = (u32)0;
            enumerateExt(pd, (u8*)0, &ne, (pointer)0);
            if (ne > (u32)0)
                {
                u8* ep = (u8*)malloc((u64)ne * (u64)260);   // VkExtensionProperties: name[256], specVersion
                if (enumerateExt(pd, (u8*)0, &ne, (pointer)ep) == (i32)0)
                    for (u32 e = (u32)0; e < ne; e = e + (u32)1)
                        {
                        u8* nm = ep + e * (u32)260;
                        u32 k = (u32)0;
                        while (k < (u32)27 && nm[k] == extName[k])
                            k = k + (u32)1;
                        if (k == (u32)27 && nm[27] == (u8)0)
                            haveExt = true;
                        }
                free((pointer)ep);
                }
            }
        if (haveExt)
            {
            _vk32(&dci[0], (u32)48, (u32)1);
            _vkp(&dci[0], (u32)56, (pointer)&extNames[0]);
            }
        pointer dev = (pointer)0;
        if (createDevice(pd, (pointer)&dci[0], (pointer)0, &dev) != (i32)0)
            return false;
        _dev = dev;
        if (haveExt)
            _hostPtrProps = (vkGetMemoryHostPointerPropertiesEXT_t*)getDevProc(dev, "vkGetMemoryHostPointerPropertiesEXT");
        _hostImport = _hostPtrProps != (vkGetMemoryHostPointerPropertiesEXT_t*)0;
        // The alignment the driver imports at (VkPhysicalDeviceExternalMemoryHostPropertiesEXT,
        // through vkGetPhysicalDeviceProperties2): a `simd:` block is 16 KB aligned,
        // which every driver so far takes, but one asking for more gets a copy
        // rather than a failed import.
        _hostAlign = (u64)16384;
        if (_hostImport)
            {
            vkGetPhysicalDeviceProperties2_t* props2 = (vkGetPhysicalDeviceProperties2_t*)fn("vkGetPhysicalDeviceProperties2");
            if (props2 != (vkGetPhysicalDeviceProperties2_t*)0)
                {
                u8 hostProps[24];                       // VkPhysicalDeviceExternalMemoryHostPropertiesEXT
                memset((pointer)&hostProps[0], (i32)0, (u64)24);
                _vk32(&hostProps[0], (u32)0, (u32)1000178002);
                u8* p2 = (u8*)malloc((u64)840);         // VkPhysicalDeviceProperties2
                memset((pointer)p2, (i32)0, (u64)840);
                _vk32(p2, (u32)0, (u32)1000059001);
                _vkp(p2, (u32)8, (pointer)&hostProps[0]);
                props2(pd, (pointer)p2);
                u64 a = *(u64*)(pointer)(&hostProps[0] + 16);
                if (a > (u64)0 && (a & (a - (u64)1)) == (u64)0)
                    _hostAlign = a;
                free((pointer)p2);
                }
            }
        _family = fam;
        pointer q = (pointer)0;
        getQueue(dev, fam, (u32)0, &q);
        _queue = q;
        _memProps = (u8*)malloc((u64)520);
        memProps(pd, (pointer)_memProps);
        u8 cpi[24];
        memset((pointer)&cpi[0], (i32)0, (u64)24);
        _vk32(&cpi[0], (u32)0, (u32)39);
        _vk32(&cpi[0], (u32)16, (u32)2);                // RESET_COMMAND_BUFFER
        _vk32(&cpi[0], (u32)20, fam);
        u64 pool = (u64)0;
        if (_createCommandPool(dev, (pointer)&cpi[0], (pointer)0, &pool) != (i32)0)
            return false;
        _cmdPool = pool;
        gVk_createBuffer = _createBuffer;
        gVk_destroyBuffer = _destroyBuffer;
        gVk_bufferReqs = _bufferReqs;
        gVk_allocate = _allocate;
        gVk_freeMemory = _freeMemory;
        gVk_bind = _bind;
        gVk_map = _map;
        gVk_createPool = _createPool;
        gVk_destroyPool = _destroyPool;
        gVk_allocateSets = _allocateSets;
        gVk_updateSets = _updateSets;
        gVk_allocateCommands = _allocateCommands;
        gVk_begin = _begin;
        gVk_end = _end;
        gVk_bindPipeline = _bindPipeline;
        gVk_bindSets = _bindSets;
        gVk_push = _push;
        gVk_dispatch = _dispatch;
        gVk_copy = _copy;
        gVk_barrier = _barrier;
        gVk_createFence = _createFence;
        gVk_destroyFence = _destroyFence;
        gVk_submit = _submit;
        gVk_wait = _wait;
        gVk_resetFences = _resetFences;
        gVk_resetCmd = _resetCmd;
        gVk_fenceStatus = (vkGetFenceStatus_t*)fn("vkGetFenceStatus");
        gVkDev = _dev;
        gVkMemProps = _memProps;
        gVkQueue = _queue;
        gVkCmdPool = _cmdPool;
        gVkDiscrete = _discrete;
        if (_discrete)
            gParGpuDiscrete = true;
        gVk_hostPtrProps = _hostPtrProps;
        gVkHostImport = _hostImport;
        _state = (i32)1;
        if (ParDevice.reporting() && _identity != (String*)0)
            {
            if (_hostImport)
                Log.info("par: Vulkan device is %s, sharing simd: blocks in place (imports at %lu-byte alignment)",
                         _identity.cString(), _hostAlign);
            else
                Log.info("par: Vulkan device is %s", _identity.cString());
            }
        return true;
#else
        return false;
#endif
        }

    // A memory type among `bits` with all of `want` (2 host-visible, 4
    // coherent, 1 device-local), or -1.
    static i32 memoryWith(u32 bits, u32 want)
        {
        u32 n = *(u32*)(pointer)_memProps;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u32 flags = *(u32*)(pointer)(_memProps + (u32)4 + i * (u32)8);
            if ((bits & ((u32)1 << i)) != (u32)0 && (flags & want) == want)
                return (i32)i;
            }
        return (i32)-1;
        }

    // A buffer of `bytes`: in the GPU's own memory (`device`, unmapped), else
    // mapped host memory, cached where it can be. The buffer, its memory and the mapping, or false.
    static bool buffer(i64 bytes, bool device, u64* buf, u64* mem, u8** map)
        {
        if (bytes < (i64)4)
            bytes = (i64)4;
        u8 bci[56];
        memset((pointer)&bci[0], (i32)0, (u64)56);
        _vk32(&bci[0], (u32)0, (u32)12);
        _vk64(&bci[0], (u32)24, (u64)bytes);
        // STORAGE_BUFFER, and TRANSFER_SRC|DST for the copies.
        _vk32(&bci[0], (u32)32, device ? (u32)0x23 : _discrete ? (u32)3 : (u32)0x20);
        if (_createBuffer(_dev, (pointer)&bci[0], (pointer)0, buf) != (i32)0)
            return false;
        u8 req[24];
        _bufferReqs(_dev, *buf, (pointer)&req[0]);
        u32 bits = *(u32*)(pointer)(&req[0] + 16);
        // 1 device-local; 2 host-visible, 4 coherent, 8 cached.
        // Host memory the CPU caches, where there is one: the copies in and out
        // read it at memory speed rather than across an uncached mapping (on an
        // integrated GPU the kernel works in it directly, the GPU snooping).
        i32 type = device ? memoryWith(bits, (u32)1) : memoryWith(bits, (u32)14);
        if (!device && type < (i32)0)
            type = memoryWith(bits, (u32)6);
        if (type < (i32)0)
            return false;
        u8 mai[32];
        memset((pointer)&mai[0], (i32)0, (u64)32);
        _vk32(&mai[0], (u32)0, (u32)5);
        _vk64(&mai[0], (u32)16, *(u64*)(pointer)&req[0]);
        _vk32(&mai[0], (u32)24, (u32)type);
        if (_allocate(_dev, (pointer)&mai[0], (pointer)0, mem) != (i32)0)
            return false;
        if (_bind(_dev, *buf, *mem, (u64)0) != (i32)0)
            return false;
        if (device)
            return true;
        pointer p = (pointer)0;
        if (_map(_dev, *mem, (u64)0, (u64)0xFFFFFFFFFFFFFFFF, (u32)0, &p) != (i32)0)
            return false;
        *map = (u8*)p;
        return true;
        }

    // A buffer over a `simd:` block's own pages (VK_EXT_external_memory_host):
    // the block is page-aligned and a page-multiple long, so its pages import
    // whole, and the kernel reads and writes the program's memory directly.
    // False when the driver declines (an alignment it does not take, say),
    // and the caller copies as before.
    static bool importBuffer(pointer host, i64 bytes, u64* buf, u64* mem)
        {
        if (!_hostImport)
            return false;
        // The block must sit and end on the driver's import alignment; a
        // `simd:` block is 16 KB aligned and a page-multiple long.
        if (((u64)host & (_hostAlign - (u64)1)) != (u64)0)
            return false;
        bytes = (i64)(((u64)bytes + _hostAlign - (u64)1) & ~(_hostAlign - (u64)1));
        u8 ext[24];                                     // VkExternalMemoryBufferCreateInfo
        memset((pointer)&ext[0], (i32)0, (u64)24);
        _vk32(&ext[0], (u32)0, (u32)1000072000);
        _vk32(&ext[0], (u32)16, (u32)0x80);             // HOST_ALLOCATION_BIT_EXT
        u8 bci[56];
        memset((pointer)&bci[0], (i32)0, (u64)56);
        _vk32(&bci[0], (u32)0, (u32)12);
        _vkp(&bci[0], (u32)8, (pointer)&ext[0]);
        _vk64(&bci[0], (u32)24, (u64)bytes);
        _vk32(&bci[0], (u32)32, (u32)0x20);             // STORAGE_BUFFER
        if (_createBuffer(_dev, (pointer)&bci[0], (pointer)0, buf) != (i32)0)
            return false;
        u8 req[24];
        _bufferReqs(_dev, *buf, (pointer)&req[0]);
        u32 bits = *(u32*)(pointer)(&req[0] + 16);
        u8 hpp[24];                                     // VkMemoryHostPointerPropertiesEXT
        memset((pointer)&hpp[0], (i32)0, (u64)24);
        _vk32(&hpp[0], (u32)0, (u32)1000178001);
        if (_hostPtrProps(_dev, (u32)0x80, host, (pointer)&hpp[0]) != (i32)0 ||
            *(u64*)(pointer)&req[0] > (u64)bytes)
            {
            _destroyBuffer(_dev, *buf, (pointer)0);
            *buf = (u64)0;
            return false;
            }
        bits = bits & *(u32*)(pointer)(&hpp[0] + 16);
        i32 type = memoryWith(bits, (u32)14);
        if (type < (i32)0)
            type = memoryWith(bits, (u32)6);
        if (type < (i32)0)
            type = memoryWith(bits, (u32)2);
        if (type < (i32)0)
            {
            _destroyBuffer(_dev, *buf, (pointer)0);
            *buf = (u64)0;
            return false;
            }
        u8 imp[32];                                     // VkImportMemoryHostPointerInfoEXT
        memset((pointer)&imp[0], (i32)0, (u64)32);
        _vk32(&imp[0], (u32)0, (u32)1000178000);
        _vk32(&imp[0], (u32)16, (u32)0x80);
        _vkp(&imp[0], (u32)24, host);
        u8 mai[32];
        memset((pointer)&mai[0], (i32)0, (u64)32);
        _vk32(&mai[0], (u32)0, (u32)5);
        _vkp(&mai[0], (u32)8, (pointer)&imp[0]);
        _vk64(&mai[0], (u32)16, (u64)bytes);
        _vk32(&mai[0], (u32)24, (u32)type);
        if (_allocate(_dev, (pointer)&mai[0], (pointer)0, mem) != (i32)0)
            {
            _destroyBuffer(_dev, *buf, (pointer)0);
            *buf = (u64)0;
            *mem = (u64)0;
            return false;
            }
        if (_bind(_dev, *buf, *mem, (u64)0) != (i32)0)
            {
            _freeMemory(_dev, *mem, (pointer)0);
            _destroyBuffer(_dev, *buf, (pointer)0);
            *buf = (u64)0;
            *mem = (u64)0;
            return false;
            }
        // What a test looks for: the array is the program's own memory.
        if (ParDevice.reporting())
            Log.info("par: %ld bytes shared in place", bytes);
        return true;
        }

    // A binding slot's device buffer, bytes long (#1800): when the card has
    // no room for it (or XC_PAR_DEVICE_CAP's test budget would be passed),
    // the block kept on the GPU whose use is longest ago, and not bound by
    // this run, goes back to the host and its slot's buffers are freed, and
    // the allocation is tried again, until it is made or nothing is left.
    static bool deviceBuffer(i64 bytes, u64* db, u64* dm)
        {
        for (;;)
            {
            i64 cap = ParDevice.deviceCap();
            i64 held = (i64)0;
            for (u32 k = (u32)0; k < (u32)49; k = k + (u32)1)
                if (gParVkDev[k] != (u64)0)
                    held = held + gParVkCap[k];
            if ((cap <= (i64)0 || held + bytes <= cap) && buffer(bytes, true, db, dm, (u8**)0))
                return true;
            u32 s = (u32)49;
            pointer v = gParVkOwner == (Object*)0 ? (pointer)0 : ParDevice.residentVictim(gParVkOwner, &s);
            if (v == (pointer)0 || s >= (u32)49)
                return false;
            i64 vb = ParDevice.residentBytes(v);
            ParDevice.fetchResident(v, false);
            drop(s);
            if (ParDevice.reporting())
                Log.info("par: %ld bytes kept on the GPU copied back to make room", vb);
            }
        }

    // Frees binding slot i's kept buffers, if any.
    // Binding slots i and j trade their buffers and what each knows of its
    // contents, and the blocks kept in them follow (#1444). Each run writes
    // its descriptor set afresh, so nothing else names a slot's buffer.
    static void swapSlots(u32 i, u32 j)
        {
        pointer ki = ParDevice.residentIn(gParVkOwner, i);
        pointer kj = ParDevice.residentIn(gParVkOwner, j);
        u64 t = gParVkBuf[i]; gParVkBuf[i] = gParVkBuf[j]; gParVkBuf[j] = t;
        t = gParVkMem[i]; gParVkMem[i] = gParVkMem[j]; gParVkMem[j] = t;
        t = gParVkDev[i]; gParVkDev[i] = gParVkDev[j]; gParVkDev[j] = t;
        t = gParVkDMem[i]; gParVkDMem[i] = gParVkDMem[j]; gParVkDMem[j] = t;
        u8* m = gParVkMap[i]; gParVkMap[i] = gParVkMap[j]; gParVkMap[j] = m;
        i64 c = gParVkCap[i]; gParVkCap[i] = gParVkCap[j]; gParVkCap[j] = c;
        pointer h = gParVkHost[i]; gParVkHost[i] = gParVkHost[j]; gParVkHost[j] = h;
        h = gParVkUpHost[i]; gParVkUpHost[i] = gParVkUpHost[j]; gParVkUpHost[j] = h;
        c = gParVkUpLen[i]; gParVkUpLen[i] = gParVkUpLen[j]; gParVkUpLen[j] = c;
        c = gParVkUpGen[i]; gParVkUpGen[i] = gParVkUpGen[j]; gParVkUpGen[j] = c;
        if (ki != (pointer)0)
            ParDevice.residentMoved(ki, j);
        if (kj != (pointer)0)
            ParDevice.residentMoved(kj, i);
        if (ParDevice.reporting() && (ki != (pointer)0 || kj != (pointer)0))
            Log.info("par: a block kept on the GPU moves from binding %u to %u", j, i);
        }

    // Vulkan's ParResidentOwner (#1444), made once.
    static Object* owner(void)
        {
        if (gParVkOwner == (Object*)0)
            gParVkOwner = (Object*)new ParVulkanResident();
        return gParVkOwner;
        }

    // Copy slot k's resident block back into host (ParVulkanResident): the
    // device buffer to the slot's staging, then staging to the host, whose
    // pages are opened first (a CPU copy, unlike CUDA's DMA, is stopped by
    // their protection). False when the slot cannot hold it.
    static bool fetchSlot(u32 k, pointer host, i64 bytes)
        {
        if (!_discrete || k >= (u32)49 || gParVkDev[k] == (u64)0 || gParVkBuf[k] == (u64)0 || gParVkMap[k] == (u8*)0
            || gParVkCap[k] < bytes || bytes <= (i64)0)
            return false;
        bool ok = true;
        if (gParVkFetchCb == (u64)0)
            {
            u8 cba[32];
            memset((pointer)&cba[0], (i32)0, (u64)32);
            _vk32(&cba[0], (u32)0, (u32)40);
            _vk64(&cba[0], (u32)16, _cmdPool);
            _vk32(&cba[0], (u32)24, (u32)0);
            _vk32(&cba[0], (u32)28, (u32)1);
            ok = _allocateCommands(_dev, (pointer)&cba[0], &gParVkFetchCb) == (i32)0;
            }
        else if (_resetCmd != (vkResetCommandBuffer_t*)0)
            ok = _resetCmd(gParVkFetchCb, (u32)0) == (i32)0;
        if (ok && gParVkFetchFence == (u64)0)
            {
            u8 fci[24];
            memset((pointer)&fci[0], (i32)0, (u64)24);
            _vk32(&fci[0], (u32)0, (u32)8);
            ok = _createFence(_dev, (pointer)&fci[0], (pointer)0, &gParVkFetchFence) == (i32)0;
            }
        u64 fence = gParVkFetchFence;
        if (ok && _resetFences != (vkResetFences_t*)0)
            ok = _resetFences(_dev, (u32)1, &fence) == (i32)0;
        pointer cb = (pointer)gParVkFetchCb;
        if (ok)
            {
            u8 cbb[32];
            memset((pointer)&cbb[0], (i32)0, (u64)32);
            _vk32(&cbb[0], (u32)0, (u32)42);
            _vk32(&cbb[0], (u32)16, (u32)1);            // ONE_TIME_SUBMIT
            ok = _begin(cb, (pointer)&cbb[0]) == (i32)0;
            }
        if (ok)
            {
            u8 cr[24];
            _vk64(&cr[0], (u32)0, (u64)0);
            _vk64(&cr[0], (u32)8, (u64)0);
            _vk64(&cr[0], (u32)16, (u64)bytes);
            _copy(cb, gParVkDev[k], gParVkBuf[k], (u32)1, (pointer)&cr[0]);
            u8 mb[24];
            memset((pointer)&mb[0], (i32)0, (u64)24);
            _vk32(&mb[0], (u32)0, (u32)46);
            _vk32(&mb[0], (u32)16, (u32)0x1000);
            _vk32(&mb[0], (u32)20, (u32)0x2000);
            _barrier(cb, (u32)0x1000, (u32)0x4000, (u32)0, (u32)1, (pointer)&mb[0],
                     (u32)0, (pointer)0, (u32)0, (pointer)0);
            ok = _end(cb) == (i32)0;
            }
        if (ok)
            {
            u8 si[72];
            memset((pointer)&si[0], (i32)0, (u64)72);
            _vk32(&si[0], (u32)0, (u32)4);
            _vk32(&si[0], (u32)40, (u32)1);
            _vkp(&si[0], (u32)48, (pointer)&cb);
            ok = submitted(_submit(_queue, (u32)1, (pointer)&si[0], fence))
                 && fenceResult(_wait(_dev, (u32)1, &fence, (u32)1, (u64)0xFFFFFFFFFFFFFFFF)) == (i32)0;
            }
        if (!ok)
            return false;
        // The bytes are in the pages before the pages open. Unparked first
        // and then copied, a CPU lane that had not faulted read the block
        // while the copy ran (par_resident_lanes: 512 of its sums wrong). On
        // Linux and Android the block's pages are replaced whole by ones
        // already holding the result (land: mremap), on Windows the result
        // goes in through the block's second view while the program's view
        // stays parked; elsewhere nothing is kept (keepable).
#if OS_linux || OS_android
        if (!land(host, gParVkMap[k]))
            return false;
#elif OS_windows
        pointer view = _xtc_simd_alias(host);
        if (view == (pointer)0)
            return false;
        memcpy(view, (pointer)gParVkMap[k], (u64)bytes);
#else
        return false;
#endif
        _xtc_simd_unpark(host);
        gParVkFetchLen = bytes;
        return true;
        }

    // Whether an output a run writes whole may be kept on the device: its
    // copy back must be able to fill the block before its pages open
    // (fetchSlot): all of a page-aligned block, on Linux and Android, or a
    // block with a second view on Windows.
    static bool keepable(pointer h, i64 bytes)
        {
        if (Par.spanOf(h, (i64)1, true) != bytes)
            return false;
#if OS_linux || OS_android
        return true;
#elif OS_windows
        return _xtc_simd_alias(h) != (pointer)0;
#else
        return false;
#endif
        }

    static void drop(u32 i)
        {
        // A block resident in the slot has its only copy there: back first.
        pointer kept = gParVkOwner != (Object*)0 ? ParDevice.residentIn(gParVkOwner, i) : (pointer)0;
        if (kept != (pointer)0)
            ParDevice.fetchResident(kept, false);
        gParVkHost[i] = (pointer)0;
        gParVkUpHost[i] = (pointer)0;
        gParVkUpLen[i] = (i64)0;
        if (gParVkBuf[i] != (u64)0)
            _destroyBuffer(_dev, gParVkBuf[i], (pointer)0);
        if (gParVkMem[i] != (u64)0)
            _freeMemory(_dev, gParVkMem[i], (pointer)0);
        if (gParVkDev[i] != (u64)0)
            _destroyBuffer(_dev, gParVkDev[i], (pointer)0);
        if (gParVkDMem[i] != (u64)0)
            _freeMemory(_dev, gParVkDMem[i], (pointer)0);
        gParVkBuf[i] = (u64)0;
        gParVkMem[i] = (u64)0;
        gParVkMap[i] = (u8*)0;
        gParVkDev[i] = (u64)0;
        gParVkDMem[i] = (u64)0;
        gParVkCap[i] = (i64)0;
        }

    // The block at payload is going: a single-shot slot importing it lets
    // it go (the tile workers' imports go in parVulkanFreed).
    static void freed(pointer payload)
        {
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            if (gParVkHost[i] == payload)
                drop(i);
        }

    // The pipeline for a source, made once: its slot in the cache, or -1.
    static i32 pipeline(u8* src)
        {
        for (u32 i = (u32)0; i < gParVkKernels; i = i + (u32)1)
            if (gParVkSrc[i] == (pointer)src)
                return gParVkPipe[i] != (u64)0 ? (i32)i : (i32)-1;
        if (gParVkKernels >= (u32)64)
            return (i32)-1;
        u32 slot = gParVkKernels;
        gParVkKernels = gParVkKernels + (u32)1;
        gParVkSrc[slot] = (pointer)src;
        gParVkPipe[slot] = (u64)0;
        gParVkFull[slot] = (u64)0;
        gParVkWg[slot] = ParVulkan.headerHas(src, " wg=256") ? (i64)256 : (i64)64;

        // The header: bindings (block, then one per buf=, glob=, red=, arr=)
        // and spirv=<words>.
        u32 nb = (u32)1;
        u64 words = (u64)0;
        u32 devlast = (u32)0;
        u32 at = (u32)0;
        while (src[at] != (u8)0 && src[at] != (u8)10)
            {
            if (src[at] == (u8)' ' && ((src[at + (u32)1] == (u8)'b' && src[at + (u32)4] == (u8)'=') ||
                                       (src[at + (u32)1] == (u8)'g' && src[at + (u32)5] == (u8)'=') ||
                                       (src[at + (u32)1] == (u8)'r' && src[at + (u32)4] == (u8)'=') ||
                                       (src[at + (u32)1] == (u8)'a' && src[at + (u32)2] == (u8)'r' &&
                                        src[at + (u32)3] == (u8)'r' && src[at + (u32)4] == (u8)'=')))
                nb = nb + (u32)1;
            // dz=<file>: the divide-by-zero flag word, the last binding.
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'d' && src[at + (u32)2] == (u8)'z' && src[at + (u32)3] == (u8)'=')
                nb = nb + (u32)1;
            // devlast: the module has a fold entry point the run dispatches
            // after the kernel (bug 645).
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'d' && src[at + (u32)2] == (u8)'e' &&
                src[at + (u32)3] == (u8)'v' && src[at + (u32)4] == (u8)'l' && src[at + (u32)5] == (u8)'a' &&
                src[at + (u32)6] == (u8)'s' && src[at + (u32)7] == (u8)'t')
                devlast = (u32)1;
            if (src[at] == (u8)'s' && src[at + (u32)1] == (u8)'p' && src[at + (u32)5] == (u8)'=')
                {
                u32 k = at + (u32)6;
                words = (u64)ParDevice.num(src, &k);
                }
            at = at + (u32)1;
            }
        if (words == (u64)0 || nb > (u32)49)
            return (i32)-1;
        while (src[at] != (u8)0)
            at = at + (u32)1;
        at = (at + (u32)4) & ~(u32)3;
        // The words, copied to aligned memory.
        u32* code = (u32*)malloc(words * (u64)4);
        memcpy((pointer)code, (pointer)(src + at), words * (u64)4);

        u8* lb = (u8*)calloc((u64)nb, (u64)24);
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            {
            _vk32(lb + i * (u32)24, (u32)0, i);
            _vk32(lb + i * (u32)24, (u32)4, (u32)7);    // STORAGE_BUFFER
            _vk32(lb + i * (u32)24, (u32)8, (u32)1);
            _vk32(lb + i * (u32)24, (u32)12, (u32)0x20);   // COMPUTE
            }
        u8 dli[32];
        memset((pointer)&dli[0], (i32)0, (u64)32);
        _vk32(&dli[0], (u32)0, (u32)32);
        _vk32(&dli[0], (u32)20, nb);
        _vkp(&dli[0], (u32)24, (pointer)lb);
        u64 dsl = (u64)0;
        i32 rc = _createSetLayout(_dev, (pointer)&dli[0], (pointer)0, &dsl);
        free((pointer)lb);
        u8 pcr[12];
        _vk32(&pcr[0], (u32)0, (u32)0x20);
        _vk32(&pcr[0], (u32)4, (u32)0);
        _vk32(&pcr[0], (u32)8, (u32)32);   // lo, hi, per, and the fold's partial count
        u8 pli[48];
        memset((pointer)&pli[0], (i32)0, (u64)48);
        _vk32(&pli[0], (u32)0, (u32)30);
        _vk32(&pli[0], (u32)20, (u32)1);
        _vkp(&pli[0], (u32)24, (pointer)&dsl);
        _vk32(&pli[0], (u32)32, (u32)1);
        _vkp(&pli[0], (u32)40, (pointer)&pcr[0]);
        u64 layout = (u64)0;
        if (rc == (i32)0)
            rc = _createLayout(_dev, (pointer)&pli[0], (pointer)0, &layout);
        u8 smi[40];
        memset((pointer)&smi[0], (i32)0, (u64)40);
        _vk32(&smi[0], (u32)0, (u32)16);
        _vk64(&smi[0], (u32)24, words * (u64)4);
        _vkp(&smi[0], (u32)32, (pointer)code);
        u64 module = (u64)0;
        if (rc == (i32)0)
            rc = _createModule(_dev, (pointer)&smi[0], (pointer)0, &module);
        u8 cpi[96];
        memset((pointer)&cpi[0], (i32)0, (u64)96);
        _vk32(&cpi[0], (u32)0, (u32)29);
        _vk32(&cpi[0], (u32)24, (u32)18);                   // the stage
        _vk32(&cpi[0], (u32)24 + (u32)20, (u32)0x20);
        _vk64(&cpi[0], (u32)24 + (u32)24, module);
        _vkp(&cpi[0], (u32)24 + (u32)32, (pointer)"main");
        _vk64(&cpi[0], (u32)72, layout);
        u64 pipe = (u64)0;
        if (rc == (i32)0)
            rc = _createPipelines(_dev, (u64)0, (u32)1, (pointer)&cpi[0], (pointer)0, &pipe);
        // A module with a fold entry point (bug 645): a second pipeline from
        // the same module and layout, named par_fold.
        u64 foldPipe = (u64)0;
        if (rc == (i32)0 && devlast != (u32)0)
            {
            memset((pointer)&cpi[0], (i32)0, (u64)96);
            _vk32(&cpi[0], (u32)0, (u32)29);
            _vk32(&cpi[0], (u32)24, (u32)18);                   // the stage
            _vk32(&cpi[0], (u32)24 + (u32)20, (u32)0x20);
            _vk64(&cpi[0], (u32)24 + (u32)24, module);
            _vkp(&cpi[0], (u32)24 + (u32)32, (pointer)"par_fold");
            _vk64(&cpi[0], (u32)72, layout);
            rc = _createPipelines(_dev, (u64)0, (u32)1, (pointer)&cpi[0], (pointer)0, &foldPipe);
            }
        // A kernel with a full form (header word `full`): a third pipeline,
        // SpecId 0 true, for the dispatches where every thread has exactly one
        // item (run). Not having it only costs speed, so a failure is not one.
        u64 fullPipe = (u64)0;
        // XC_PAR_VK_FULL=0 leaves it out, to compare the two forms.
        String* fullEnv = Platform.env(String.withCString("XC_PAR_VK_FULL"));
        bool fullOff = fullEnv != (String*)0 && fullEnv.equals(String.withCString("0"));
        if (rc == (i32)0 && !fullOff && ParVulkan.headerHas(src, " full"))
            {
            u32 yes = (u32)1;
            u8 sme[16];
            memset((pointer)&sme[0], (i32)0, (u64)16);
            _vk32(&sme[0], (u32)0, (u32)0);                     // constantID 0
            _vk32(&sme[0], (u32)4, (u32)0);                     // offset
            _vk64(&sme[0], (u32)8, (u64)4);                     // size: a VkBool32
            u8 spi[32];
            memset((pointer)&spi[0], (i32)0, (u64)32);
            _vk32(&spi[0], (u32)0, (u32)1);
            _vkp(&spi[0], (u32)8, (pointer)&sme[0]);
            _vk64(&spi[0], (u32)16, (u64)4);
            _vkp(&spi[0], (u32)24, (pointer)&yes);
            memset((pointer)&cpi[0], (i32)0, (u64)96);
            _vk32(&cpi[0], (u32)0, (u32)29);
            _vk32(&cpi[0], (u32)24, (u32)18);                   // the stage
            _vk32(&cpi[0], (u32)24 + (u32)20, (u32)0x20);
            _vk64(&cpi[0], (u32)24 + (u32)24, module);
            _vkp(&cpi[0], (u32)24 + (u32)32, (pointer)"main");
            _vkp(&cpi[0], (u32)24 + (u32)40, (pointer)&spi[0]); // pSpecializationInfo
            _vk64(&cpi[0], (u32)72, layout);
            if (_createPipelines(_dev, (u64)0, (u32)1, (pointer)&cpi[0], (pointer)0, &fullPipe) != (i32)0)
                fullPipe = (u64)0;
            }
        free((pointer)code);
        if (rc != (i32)0)
            {
            Log.error("par: the GPU kernel did not build, running on the CPU: Vulkan error %d", rc);
            return (i32)-1;
            }
        gParVkPipe[slot] = pipe;
        gParVkFold[slot] = foldPipe;
        gParVkFull[slot] = fullPipe;
        gParVkLayout[slot] = layout;
        gParVkSetLayout[slot] = dsl;
        gParVkBindings[slot] = nb;
        return (i32)slot;
        }

    // Run [lo, hi) of the block on the GPU. False when the block cannot go
    // there (no kernel, a buffer of unknown size, no device): the caller then
    // runs it on the CPU, which gives the same answer.
    // The SPIR-V half of a kernel: the kernel itself where its header names
    // spirv=, else (on Windows, where the PTX comes first) the part after
    // the PTX's NUL, at the next 4-byte offset; 0 when there is none.
    static u8* spirvOf(u8* src)
        {
        return ParDevice.sectionOf(src, "spirv", false);
        }

    // The SPIR-V module a device runs best, where the block carries a variant
    // (ParDevice.wantsTrips).
    static u8* spirvFor(u8* src, String* dev)
        {
        return ParDevice.sectionFor(src, "spirv", false, dev);
        }

    // The threads one dispatch may launch: 65535 workgroups (the most every
    // Vulkan device takes in x) of the kernel's size (ParLayout.maxThreads).
    static i64 maxThreads(i32 slot)
        {
        return (i64)65535 * ParVulkan.wg(slot);
        }

    // A kernel's workgroup size: 256 for one that says `wg=256`, else 64.
    static i64 wg(i32 slot)
        {
        return slot >= (i32)0 && gParVkWg[slot] > (i64)0 ? gParVkWg[slot] : (i64)64;
        }

    // Items a thread to try for a device reduction l planned at one item a
    // thread (issue #13), or 0 to keep plan's. A block whose items loop runs
    // one item a thread, which balances an escape loop's uneven items
    // (mandelbrot, mandel_deep); a light, even item gains from many instead
    // (perlin: 78 ms at one, 56 ms at 16 on a Raspberry Pi 5's V3D). The
    // candidate aims at about 1024 workgroups of 256. The first run builds
    // the pipelines and is not timed; the second times one item, the third
    // the candidate, and the faster stays for the kernel while the range
    // keeps its size.
    static i64 devPer(i32 slot, ParLayout* l)
        {
        if (slot < (i32)0 || l.devred == (i64)0 || l.goff == (i64)0 || l.hasLoop == (i64)0 || l.per != (i64)1)
            return (i64)0;
        i64 k = (l.n + (i64)262143) / (i64)262144;
        if (k < (i64)2)
            return (i64)0;
        if (gParVkTuneN[slot] != l.n)
            {
            gParVkTuneN[slot] = l.n;
            gParVkTuneRuns[slot] = (u32)0;
            gParVkTunePick[slot] = (u32)0;
            }
        if (gParVkTunePick[slot] == (u32)2 || (gParVkTunePick[slot] == (u32)0 && gParVkTuneRuns[slot] == (u32)2))
            return k;
        return (i64)0;
        }

    // A run devPer planned has finished in us: counted, and timed when it is
    // the second or third.
    static void devPerRan(i32 slot, ParLayout* l, i64 us)
        {
        if (slot < (i32)0 || l.devred == (i64)0 || l.goff == (i64)0 || gParVkTuneN[slot] != l.n ||
            gParVkTunePick[slot] != (u32)0)
            return;
        u32 r = gParVkTuneRuns[slot];
        if (r == (u32)1 || r == (u32)2)
            gParVkTuneUs[(u32)slot * (u32)2 + r - (u32)1] = us;
        if (r == (u32)2)
            {
            bool many = gParVkTuneUs[(u32)slot * (u32)2 + (u32)1] < gParVkTuneUs[(u32)slot * (u32)2];
            gParVkTunePick[slot] = many ? (u32)2 : (u32)1;
            if (ParDevice.reporting())
                Log.info("par: the device reduction keeps %ld item(s) a thread (%ld us against %ld us)",
                         many ? l.per : (i64)1, gParVkTuneUs[(u32)slot * (u32)2 + (u32)1], gParVkTuneUs[(u32)slot * (u32)2]);
            }
        gParVkTuneRuns[slot] = r + (u32)1;
        }

    // Record the kernel's dispatches over [lo, hi) as l planned them, and the
    // fold after them for a kernel that folds on the device: the pipeline and
    // descriptor set bound, the span pushed.
    //
    // A kernel with a full form and no reductions (where plainFull allows it):
    // the whole workgroups through it, one item a thread, in dispatches of at
    // most 65535 groups; the last partial group through the ordinary
    // pipeline. A Vulkan driver then sees the item's own loops as uniform
    // (V3D runs them lane by lane otherwise).
    //
    // A device reduction whose kernel takes a group offset (goff) and that l
    // planned at one item a thread: the same dispatches, through the full
    // form where the kernel has one, each pushed the workgroups the earlier
    // ones took as the span's fourth word, so every workgroup writes its own
    // partial slot. The fold then gets the total (issue #12).
    // The matrix product run() is recording (ParGemmGpu): its workgroups
    // across and down, or 0.
    static u32 _mmGx;
    static u32 _mmGy;

    static void record(pointer cb, i32 slot, u64* set, ParLayout* l, i64 lo, i64 hi, bool plainFull, bool keepParts)
        {
        if (_mmGx != (u32)0 && plainFull)
            {
            i64 mspan[4];
            mspan[0] = lo;
            mspan[1] = hi;
            mspan[2] = (i64)1;
            mspan[3] = (i64)0;
            _bindPipeline(cb, (u32)1, gParVkPipe[slot]);
            _bindSets(cb, (u32)1, gParVkLayout[slot], (u32)0, (u32)1, set, (u32)0, (pointer)0);
            _push(cb, gParVkLayout[slot], (u32)0x20, (u32)0, (u32)32, (pointer)&mspan[0]);
            _dispatch(cb, _mmGx, _mmGy, (u32)1);
            _mmGx = (u32)0;
            return;
            }
        i64 wgs = ParVulkan.wg(slot);
        i64 span[4];
        span[0] = l.spanLo(lo);
        span[1] = l.spanHi(hi);
        span[2] = l.per;
        span[3] = (i64)0;
        bool split = l.devred != (i64)0 && l.goff != (i64)0 && l.per == (i64)1;
        // Not for f4 writes (pairs): the full form runs one item a thread.
        bool plain = plainFull && gParVkFull[slot] != (u64)0 && l.devred == (i64)0 && l.nred == (u32)0 && l.devlast == (i64)0
                     && l.pairs == (i64)0;
        _bindPipeline(cb, (u32)1, gParVkPipe[slot]);
        _bindSets(cb, (u32)1, gParVkLayout[slot], (u32)0, (u32)1, set, (u32)0, (pointer)0);
        if (split || plain)
            {
            i64 whole = (l.n / wgs) * wgs;
            i64 most = (i64)65535 * wgs;
            bool viaFull = gParVkFull[slot] != (u64)0;
            if (whole > (i64)0 && viaFull)
                _bindPipeline(cb, (u32)1, gParVkFull[slot]);
            for (i64 off = (i64)0; off < whole; off = off + most)
                {
                i64 cnt = whole - off < most ? whole - off : most;
                span[0] = l.spanLo(lo) + off;
                span[1] = l.spanLo(lo) + off + cnt;
                span[2] = (i64)1;
                span[3] = split ? off / wgs : l.nparts;
                _push(cb, gParVkLayout[slot], (u32)0x20, (u32)0, (u32)32, (pointer)&span[0]);
                _dispatch(cb, (u32)(cnt / wgs), (u32)1, (u32)1);
                }
            if (whole < l.n)
                {
                if (whole > (i64)0 && viaFull)
                    _bindPipeline(cb, (u32)1, gParVkPipe[slot]);
                span[0] = l.spanLo(lo) + whole;
                span[1] = l.spanHi(hi);
                span[2] = (i64)1;
                span[3] = split ? whole / wgs : l.nparts;
                _push(cb, gParVkLayout[slot], (u32)0x20, (u32)0, (u32)32, (pointer)&span[0]);
                _dispatch(cb, (u32)1, (u32)1, (u32)1);
                }
            }
        else
            {
            // An old kernel (no goff) reads nothing from the fourth word; the
            // fold entry point reads the partial count, pushed again below.
            if (l.goff == (i64)0)
                span[3] = l.nparts;
            _push(cb, gParVkLayout[slot], (u32)0x20, (u32)0, (u32)32, (pointer)&span[0]);
            // A kernel that reduces on the device (bug 645) has workgroups
            // of 256, one partial each; any other, its own size (wg=).
            if (l.devred != (i64)0)
                _dispatch(cb, (u32)l.nparts, (u32)1, (u32)1);
            else
                _dispatch(cb, (u32)((l.threads + wgs - (i64)1) / wgs), (u32)1, (u32)1);
            }
        // And when the module has a fold entry point, one more dispatch
        // combines the partials on the device: the dispatch boundary is the
        // execution dependency, the barrier the memory one. Not for a tile
        // that keeps its partials (keepParts).
        if (l.devlast != (i64)0 && !keepParts)
            {
            u8 mb[24];
            memset((pointer)&mb[0], (i32)0, (u64)24);
            _vk32(&mb[0], (u32)0, (u32)46);
            _vk32(&mb[0], (u32)16, (u32)0x40);   // SHADER_WRITE (the partials)
            _vk32(&mb[0], (u32)20, (u32)0x60);   // SHADER_READ | SHADER_WRITE
            _barrier(cb, (u32)0x800, (u32)0x800, (u32)0, (u32)1, (pointer)&mb[0],
                     (u32)0, (pointer)0, (u32)0, (pointer)0);
            _bindPipeline(cb, (u32)1, gParVkFold[slot]);
            _bindSets(cb, (u32)1, gParVkLayout[slot], (u32)0, (u32)1, set, (u32)0, (pointer)0);
            span[0] = l.spanLo(lo);
            span[1] = l.spanHi(hi);
            span[2] = l.per;
            span[3] = l.nparts;
            _push(cb, gParVkLayout[slot], (u32)0x20, (u32)0, (u32)32, (pointer)&span[0]);
            _dispatch(cb, (u32)1, (u32)1, (u32)1);
            }
        }

    // Whether a kernel's header line holds `word` (with its leading space)
    // as a whole word.
    static bool headerHas(u8* src, string word)
        {
        u32 wl = (u32)0;
        while (word[wl] != (u8)0) wl = wl + (u32)1;
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            {
            u32 k = (u32)0;
            while (k < wl && src[at + k] == word[k]) k = k + (u32)1;
            if (k == wl && (src[at + wl] == (u8)' ' || src[at + wl] == (u8)10 || src[at + wl] == (u8)0))
                return true;
            }
        return false;
        }

    // Whether a kernel's header marks the 32-bit span form (" span=32").
    // Why this device cannot run the block's kernel, or 0 when it can. A
    // kernel in the 32-bit span form declares no 64-bit integer; its range
    // must keep lo + per within a signed 32-bit value. Any other kernel needs
    // a device with 64-bit integers. A kernel that writes bytes needs 8-bit
    // storage. Asked by run() and by the tile queue's worker (holds()).
    static u8* cannotTake(u8* src, i64 lo, i64 hi)
        {
        if (ParVulkan.span32(src))
            {
            if (lo < (i64)-2147483648 || hi + (hi - lo) > (i64)2147483647)
                return "its range is too large for its 32-bit GPU version";
            }
        else if (!_int64)
            return "its GPU version needs 64-bit integers, which this Vulkan device does not have";
        // A module that declares doubles or 64-bit integers anyway (a C or C++
        // block over double in the 32-bit span form) is refused by a device
        // without them: Mesa's V3D compiler aborts the program on one (#185).
        if (!_float64 && ParVulkan.declares(src, (u32)10))
            return "its GPU version needs doubles, which this Vulkan device does not have";
        if (!_int64 && ParVulkan.declares(src, (u32)11))
            return "its GPU version needs 64-bit integers, which this Vulkan device does not have";
        if (ParVulkan.bytes8(src) && !_int8Storage)
            return "its GPU version writes bytes, which this Vulkan device cannot (no 8-bit storage)";
        return (u8*)0;
        }

    // Whether the kernel's SPIR-V module declares capability cap (OpCapability,
    // which a module lists straight after its five-word header: Float64 = 10,
    // Int64 = 11). The words follow the header line's NUL, 4-byte aligned;
    // the header's `spirv=<n>` gives their count.
    static bool declares(u8* src, u32 cap)
        {
        u32 at = (u32)0;
        u64 words = (u64)0;
        while (src[at] != (u8)0)
            {
            if (src[at] == (u8)'s' && src[at + (u32)1] == (u8)'p' && src[at + (u32)5] == (u8)'=')
                {
                u32 k = at + (u32)6;
                words = (u64)ParDevice.num(src, &k);
                }
            at = at + (u32)1;
            }
        at = (at + (u32)4) & ~(u32)3;
        u32* w = (u32*)(pointer)(src + at);
        u64 i = (u64)5;
        while (i + (u64)1 < words && (w[i] & (u32)0xFFFF) == (u32)17)
            {
            if (w[i + (u64)1] == cap)
                return true;
            u32 len = w[i] >> 16;
            if (len == (u32)0)
                return false;
            i = i + (u64)len;
            }
        return false;
        }

    static bool span32(u8* src)
        {
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'s' && src[at + (u32)2] == (u8)'p' &&
                src[at + (u32)3] == (u8)'a' && src[at + (u32)4] == (u8)'n' && src[at + (u32)5] == (u8)'=' &&
                src[at + (u32)6] == (u8)'3' && src[at + (u32)7] == (u8)'2')
                return true;
        return false;
        }

    // The header says ` bytes8`: a byte array's buffer is 8-bit storage.
    static bool bytes8(u8* src)
        {
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'b' && src[at + (u32)2] == (u8)'y' &&
                src[at + (u32)3] == (u8)'t' && src[at + (u32)4] == (u8)'e' && src[at + (u32)5] == (u8)'s' &&
                src[at + (u32)6] == (u8)'8')
                return true;
        return false;
        }

    // ── deferred runs' frames (#1322, #1417) ──

    // Whether a deferred run holds a frame.
    static bool framesBusy(void)
        {
        for (u32 f = (u32)0; f < (u32)PAR_VK_FRAMES; f = f + (u32)1)
            if (gParVkFBusy[f] != (u32)0)
                return true;
        return false;
        }

    // The next frame, free: a frame still held means the pending runs are
    // past the depth, and they end first. -1 when none can be had.
    static i32 takeFrame(void)
        {
        u32 f = gParVkFNext;
        gParVkFNext = (gParVkFNext + (u32)1) % (u32)PAR_VK_FRAMES;
        if (gParVkFBusy[f] != (u32)0)
            ParDevice.deferDrain();
        return gParVkFBusy[f] != (u32)0 ? (i32)-1 : (i32)f;
        }

    // Frame buffer k (frame * PAR_VK_FB + binding) holding at least bytes,
    // made or grown (its frame is free, so nothing uses it).
    static bool frameBuffer(u32 k, i64 bytes)
        {
        if (gParVkFB[k] != (u64)0 && gParVkFC[k] >= bytes)
            return true;
        if (gParVkFB[k] != (u64)0) _destroyBuffer(_dev, gParVkFB[k], (pointer)0);
        if (gParVkFM[k] != (u64)0) _freeMemory(_dev, gParVkFM[k], (pointer)0);
        if (gParVkFD[k] != (u64)0) _destroyBuffer(_dev, gParVkFD[k], (pointer)0);
        if (gParVkFDM[k] != (u64)0) _freeMemory(_dev, gParVkFDM[k], (pointer)0);
        gParVkFB[k] = (u64)0;
        gParVkFM[k] = (u64)0;
        gParVkFP[k] = (u8*)0;
        gParVkFD[k] = (u64)0;
        gParVkFDM[k] = (u64)0;
        gParVkFC[k] = (i64)0;
        i64 want = bytes < (i64)256 ? (i64)256 : bytes;
        u64 hb = (u64)0;
        u64 hm = (u64)0;
        u8* hp = (u8*)0;
        if (!buffer(want, false, &hb, &hm, &hp))
            return false;
        gParVkFB[k] = hb;
        gParVkFM[k] = hm;
        gParVkFP[k] = hp;
        if (_discrete)
            {
            u64 db = (u64)0;
            u64 dm = (u64)0;
            if (!buffer(want, true, &db, &dm, (u8**)0))
                return false;
            gParVkFD[k] = db;
            gParVkFDM[k] = dm;
            }
        gParVkFC[k] = want;
        return true;
        }

    // The descriptor pool of a kernel slot, made on first use: the run's own
    // set and one per frame.
    static bool slotPool(i32 slot, u32 nb)
        {
        if (gParVkDpool[slot] != (u64)0)
            return true;
        u8 ps[8];
        _vk32(&ps[0], (u32)0, (u32)7);
        _vk32(&ps[0], (u32)4, nb * (u32)(1 + PAR_VK_FRAMES));
        u8 dpi[40];
        memset((pointer)&dpi[0], (i32)0, (u64)40);
        _vk32(&dpi[0], (u32)0, (u32)33);
        _vk32(&dpi[0], (u32)20, (u32)(1 + PAR_VK_FRAMES));
        _vk32(&dpi[0], (u32)24, (u32)1);
        _vkp(&dpi[0], (u32)32, (pointer)&ps[0]);
        return _createPool(_dev, (pointer)&dpi[0], (pointer)0, &gParVkDpool[slot]) == (i32)0;
        }

    // A full barrier: everything before it on the queue, in this command
    // buffer or an earlier submission, before anything after it.
    static void fullBarrier(pointer cb)
        {
        u8 mb[24];
        memset((pointer)&mb[0], (i32)0, (u64)24);
        _vk32(&mb[0], (u32)0, (u32)46);
        _vk32(&mb[0], (u32)16, (u32)0x10000);            // MEMORY_WRITE
        _vk32(&mb[0], (u32)20, (u32)0x18000);            // MEMORY_READ | MEMORY_WRITE
        _barrier(cb, (u32)0x10000, (u32)0x10000, (u32)0, (u32)1, (pointer)&mb[0],
                 (u32)0, (pointer)0, (u32)0, (pointer)0);
        }

    // Whether a written array can land atomically at the drain: it starts a
    // block (the whole block lands, so what the run does not write, a view's
    // neighbours in the same block, comes back as it was), and CUDA does not
    // keep the block registered (its pages must stay put). On Windows the
    // block also needs its second view (#798), which the result is copied
    // into while the program's view stays parked (#1547).
    static bool landable(pointer h, i64 len)
        {
#if OS_linux || OS_android || OS_windows
        if (ParDevice.simdBase(h) != h || Par.spanOf(h, (i64)1, true) < len)
            return false;
#if OS_windows
        if (_xtc_simd_alias(h) == (pointer)0)
            return false;
#endif
#if PAR_CUDA
        if (ParCuda.registered(h))
            return false;
#endif
        return true;
#else
        return false;
#endif
        }

    // The address without its top byte. Android tags heap pointers there
    // (arm64 ignores the byte on access), and the kernel takes mremap's
    // target untagged (#1547).
    static pointer untagged(pointer p)
        {
#if ARCH_arm64
        return (pointer)((u64)p & (u64)$00FF_FFFF_FFFF_FFFF);
#else
        return p;
#endif
        }

    // A parked block's result, landed at once: fresh pages holding it
    // replace the block's own (mremap), so a thread that touches the block
    // either faults first (and waits for the drain) or sees the whole
    // result, never a part. A copy into the pages after unparking them
    // would let another thread read them half written (a CPU block's lanes
    // after a deferred run). On Windows, which has no mremap, the result is
    // copied through the block's second view while the program's view is
    // still no-access, and the unpark that follows opens it with one
    // VirtualProtect (#1547). False when it could not be done.
    static bool land(pointer h, u8* src)
        {
#if OS_windows
        pointer a = _xtc_simd_alias(h);
        if (a == (pointer)0)
            return false;
        memcpy(a, (pointer)src, (u64)Par.spanOf(h, (i64)1, true));
        return true;
#elif OS_linux || OS_android
        u64 span = (u64)Par.spanOf(h, (i64)1, true);
        // MAP_POPULATE: the pages made in one call, not one fault each while
        // the result is copied in (a 4 MB block landed in 650 us, not 900).
        pointer t = mmap((pointer)0, span, (i32)3, (i32)$8022, (i32)-1, (i64)0);   // READ|WRITE, PRIVATE|ANONYMOUS|POPULATE
        if (t == (pointer)0 || (i64)t == (i64)-1)
            return false;
        memcpy(t, (pointer)src, span);
        pointer at = untagged(h);
        if (mremap(t, span, span, (i32)3, at) != at)            // MAYMOVE|FIXED
            {
            munmap(t, span);
            return false;
            }
        return true;
#else
        return false;
#endif
        }

    // The run in a frame of its own, deferred (#1417). True when it was
    // submitted (deferred, or, when deferring was refused, waited for and
    // ended here); false, with nothing submitted, when it cannot go this
    // way, for the waiting run.
    //   Each array binding is the frame's own buffer, the host's bytes
    // copied in before the submission (those the kernel reads, and the whole
    // block of one that will land whole). An array a pending run holds is
    // read or rewritten only after the pending runs end: a run reading
    // another's pending output from that run's frame buffer (chaining on the
    // device) gave wrong results under a random stress test of deferral, so
    // a chain of dependent blocks drains between them for now; independent
    // blocks still run back to back. The command buffer starts with a full
    // barrier, so it runs after every earlier submission; a discrete GPU
    // copies up and back in it. Once submitted, the arrays it writes are
    // parked; the drain lands each whole and unparks it (ParVulkanDeferred).
    static bool runFrame(ParChunk* proto, ParLayout* l, u8* obj, i32 slot, u32 nb, i64 lo, i64 hi, i64 started)
        {
        if (nb > (u32)PAR_VK_FB || nb != (u32)1 + l.nbuf + l.nglob + (l.dz != (i64)0 ? (u32)1 : (u32)0))
            return false;
        i64 sizes[49];
        i64 lens[49];   // an array's own length (sizes rounds it to words)
        pointer host[49];
        bool reads[49];
        bool writes[49];
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            {
            host[i] = (pointer)0;
            reads[i] = true;
            writes[i] = false;
            }
        sizes[0] = l.size;
        u32 b = (u32)1;
        for (u32 i = (u32)0; i < l.nbuf + l.nglob; i = i + (u32)1)
            {
            bool isBuf = i < l.nbuf;
            u32 g = isBuf ? (u32)0 : i - l.nbuf;
            host[b] = isBuf ? *(pointer*)(obj + l.bufOff[i]) : l.globPtr[g];
            sizes[b] = isBuf ? l.bufLen[i] : l.globLen[g];
            lens[b] = sizes[b];
            bool readOnly = isBuf ? l.bufIn[i] != (i64)0 : l.globIn[g] != (i64)0;
            bool whole = isBuf ? l.bufOut[i] != (i64)0 : l.globOut[g] != (i64)0;
            writes[b] = !readOnly;
            reads[b] = !whole;
            b = b + (u32)1;
            }
        // An array kept on the device (#1444) is the waiting path's: its
        // current copy is in a slot's buffer, which the frame does not bind,
        // and a frame that wrote it would land the host's copy while the slot
        // kept the old one, read by the next run as current (par_resident_lanes:
        // the sums a deferred trial of its fill block left two rounds stale).
        for (u32 i = (u32)1; i < b; i = i + (u32)1)
            if (ParDevice.resident(host[i]))
                return false;
        if (l.dz != (i64)0)
            {
            sizes[nb - (u32)1] = (i64)(ParDevice.dzWords(l) * (u32)4);
            writes[nb - (u32)1] = true;
            }
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            sizes[i] = (sizes[i] + (i64)3) & (i64)-4;
        // A written array that will land whole (landable): its frame buffer
        // holds its whole block, copied in, so the block comes back whole.
        bool whole[49];
        i64 span[49];
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            {
            whole[i] = i >= (u32)1 && host[i] != (pointer)0 && writes[i] && landable(host[i], lens[i]);
            span[i] = whole[i] ? Par.spanOf(host[i], (i64)1, true) : sizes[i];
            if (span[i] < sizes[i])
                span[i] = sizes[i];
            }
        // An array this run reads (or copies whole) that a pending run has
        // parked: the pending runs end first, so its bytes are current.
        for (u32 i = (u32)1; i < nb; i = i + (u32)1)
            if (host[i] != (pointer)0 && (reads[i] || whole[i]) && ParDevice.deferHolds(host[i]))
                {
                ParDevice.deferDrain();
                break;
                }
        i32 f = takeFrame();
        if (f < (i32)0 || !slotPool(slot, nb))
            return false;
        u32 fb = (u32)f * (u32)PAR_VK_FB;
        u64 bufs[49];
        u64 devs[49];
        u8* maps[49];
        bool ok = true;
        for (u32 i = (u32)0; i < nb && ok; i = i + (u32)1)
            {
            u32 k = fb + i;
            ok = frameBuffer(k, span[i]);
            bufs[i] = gParVkFB[k];
            devs[i] = gParVkFD[k];
            maps[i] = gParVkFP[k];
            }
        if (!ok)
            return false;
        // The bytes in: the object, the flag words filled (#1926), the
        // arrays read.
        memcpy((pointer)maps[0], (pointer)obj, (u64)l.size);
        if (l.dz != (i64)0)
            ParDevice.dzFill((u32*)(pointer)maps[nb - (u32)1], l);
        // A block that lands whole needs only what the run does not write in
        // the frame: all of it for an array the run reads, the part past the
        // array for one it writes whole (#1692; usually nothing, and copying
        // the whole block in cost a deferred run as much as the run itself).
        for (u32 i = (u32)1; i < nb; i = i + (u32)1)
            if (host[i] != (pointer)0 && whole[i] && reads[i])
                memcpy((pointer)maps[i], host[i], (u64)span[i]);
            else if (host[i] != (pointer)0 && whole[i] && span[i] > lens[i])
                memcpy((pointer)(maps[i] + lens[i]), (pointer)((u8*)host[i] + lens[i]), (u64)(span[i] - lens[i]));
            else if (host[i] != (pointer)0 && reads[i])
                memcpy((pointer)maps[i], host[i], (u64)lens[i]);
        // The frame's descriptor set naming them.
        u64* sp = &gParVkFSet[(u32)slot * (u32)PAR_VK_FRAMES + (u32)f];
        if (*sp == (u64)0)
            {
            u64 dsl = gParVkSetLayout[slot];
            u8 dsa[40];
            memset((pointer)&dsa[0], (i32)0, (u64)40);
            _vk32(&dsa[0], (u32)0, (u32)34);
            _vk64(&dsa[0], (u32)16, gParVkDpool[slot]);
            _vk32(&dsa[0], (u32)24, (u32)1);
            _vkp(&dsa[0], (u32)32, (pointer)&dsl);
            if (_allocateSets(_dev, (pointer)&dsa[0], sp) != (i32)0)
                return false;
            }
        u64 set = *sp;
        u8* info = (u8*)calloc((u64)nb, (u64)24);
        u8* wds = (u8*)calloc((u64)nb, (u64)64);
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            {
            // The binding's own size, not the buffer's: a frame buffer may
            // hold a whole block past the array (or a larger earlier run's).
            _vk64(info + i * (u32)24, (u32)0, _discrete ? devs[i] : bufs[i]);
            _vk64(info + i * (u32)24, (u32)8, (u64)0);
            _vk64(info + i * (u32)24, (u32)16, (u64)sizes[i]);
            u8* w = wds + i * (u32)64;
            _vk32(w, (u32)0, (u32)35);
            _vk64(w, (u32)16, set);
            _vk32(w, (u32)24, i);
            _vk32(w, (u32)32, (u32)1);
            _vk32(w, (u32)36, (u32)7);
            _vkp(w, (u32)48, (pointer)(info + i * (u32)24));
            }
        _updateSets(_dev, nb, (pointer)wds, (u32)0, (pointer)0);
        free((pointer)info);
        free((pointer)wds);
        // Record: the barrier, the copies up (discrete), the dispatch, the
        // copies back (discrete), and a barrier to the host's reads.
        u64* cp = &gParVkFCb[(u32)slot * (u32)PAR_VK_FRAMES + (u32)f];
        u8 cba[32];
        memset((pointer)&cba[0], (i32)0, (u64)32);
        _vk32(&cba[0], (u32)0, (u32)40);
        _vk64(&cba[0], (u32)16, _cmdPool);
        _vk32(&cba[0], (u32)24, (u32)0);
        _vk32(&cba[0], (u32)28, (u32)1);
        if (*cp == (u64)0)
            ok = _allocateCommands(_dev, (pointer)&cba[0], cp) == (i32)0;
        else if (_resetCmd != (vkResetCommandBuffer_t*)0)
            ok = _resetCmd(*cp, (u32)0) == (i32)0;
        pointer cb = (pointer)*cp;
        u8 cbb[32];
        memset((pointer)&cbb[0], (i32)0, (u64)32);
        _vk32(&cbb[0], (u32)0, (u32)42);
        _vk32(&cbb[0], (u32)16, (u32)1);            // ONE_TIME_SUBMIT
        if (ok)
            ok = _begin(cb, (pointer)&cbb[0]) == (i32)0;
        if (!ok)
            return false;
        fullBarrier(cb);
        u8 mb[24];
        u8 cr[24];
        memset((pointer)&mb[0], (i32)0, (u64)24);
        _vk32(&mb[0], (u32)0, (u32)46);
        if (_discrete)
            {
            for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                {
                if (!(reads[i] || i == (u32)0 || (l.dz != (i64)0 && i == nb - (u32)1)))
                    continue;
                _vk64(&cr[0], (u32)0, (u64)0);
                _vk64(&cr[0], (u32)8, (u64)0);
                _vk64(&cr[0], (u32)16, (u64)sizes[i]);
                _copy(cb, bufs[i], devs[i], (u32)1, (pointer)&cr[0]);
                }
            _vk32(&mb[0], (u32)16, (u32)0x1000);
            _vk32(&mb[0], (u32)20, (u32)0x60);
            _barrier(cb, (u32)0x1000, (u32)0x800, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            }
        ParVulkan.record(cb, slot, &set, l, lo, hi, true, false);
        if (_discrete)
            {
            _vk32(&mb[0], (u32)16, (u32)0x40);
            _vk32(&mb[0], (u32)20, (u32)0x800);
            _barrier(cb, (u32)0x800, (u32)0x1000, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                {
                if (!writes[i])
                    continue;
                _vk64(&cr[0], (u32)0, (u64)0);
                _vk64(&cr[0], (u32)8, (u64)0);
                _vk64(&cr[0], (u32)16, (u64)sizes[i]);
                _copy(cb, devs[i], bufs[i], (u32)1, (pointer)&cr[0]);
                }
            _vk32(&mb[0], (u32)16, (u32)0x1000);
            _vk32(&mb[0], (u32)20, (u32)0x2000);
            _barrier(cb, (u32)0x1000, (u32)0x4000, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            }
        else
            {
            _vk32(&mb[0], (u32)16, (u32)0x40);
            _vk32(&mb[0], (u32)20, (u32)0x2000);
            _barrier(cb, (u32)0x800, (u32)0x4000, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            }
        if (_end(cb) != (i32)0)
            return false;
        // The frame's fence, and the submission.
        u8 fci[24];
        memset((pointer)&fci[0], (i32)0, (u64)24);
        _vk32(&fci[0], (u32)0, (u32)8);
        u64 fence = gParVkFFence[f];
        if (fence == (u64)0)
            {
            if (_createFence(_dev, (pointer)&fci[0], (pointer)0, &fence) != (i32)0)
                return false;
            gParVkFFence[f] = fence;
            }
        else if (_resetFences != (vkResetFences_t*)0 && _resetFences(_dev, (u32)1, &fence) != (i32)0)
            return false;
        u8 si[72];
        memset((pointer)&si[0], (i32)0, (u64)72);
        _vk32(&si[0], (u32)0, (u32)4);
        _vk32(&si[0], (u32)40, (u32)1);
        _vkp(&si[0], (u32)48, (pointer)&cb);
        if (!submitted(_submit(_queue, (u32)1, (pointer)&si[0], fence)))
            return false;
        // Pending: the frame is the run's until the drain, which lands what
        // it wrote.
        gParVkFBusy[f] = (u32)1;
        ParVulkanDeferred* e = new ParVulkanDeferred();
        e.frame = f;
        e.flag = l.dz != (i64)0 ? (u32*)(pointer)maps[nb - (u32)1] : (u32*)0;
        e.l = l;
        e.proto = proto;
        e.slot = slot;
        e.submitted = ParDevice.nowUs();
        pointer parked[48];
        u32 np = (u32)0;
        for (u32 i = (u32)1; i < nb; i = i + (u32)1)
            {
            if (!writes[i] || host[i] == (pointer)0)
                continue;
            e.addOut(host[i], maps[i], lens[i]);
            if (np < (u32)48)
                {
                parked[np] = host[i];
                np = np + (u32)1;
                }
            }
        // Parked, or (a block that cannot be, one that cannot land at
        // once, auto measuring) waited for now.
        bool canPark = np < (u32)48;
        for (u32 i = (u32)1; i < nb && canPark; i = i + (u32)1)
            canPark = !writes[i] || host[i] == (pointer)0 || whole[i];
        // A block about to be parked is not kept imported in place by the
        // waiting runs (or the tile workers): a driver that lists every
        // buffer it has in each submission (RADV) refuses one whose pages
        // have no access (CS rejected, EFAULT), even when nothing binds it.
        // A later waiting run drains first and imports it again.
        if (canPark && _hostImport)
            for (u32 i = (u32)0; i < np; i = i + (u32)1)
                parVulkanFreed(parked[i]);
        e.parked = canPark && ParDevice.deferBegin(proto, &parked[0], np);
        if (e.parked)
            {
            ParDevice.deferAdd(e);
            if (ParDevice.reporting())
                Log.info("par: %s: submitted, not waited for (#1322)", ParDevice.shown(proto.parName()));
            }
        else
            e.finish();
        return true;
        }

    // A deferred run's end (ParVulkanDeferred.finish): its fence is waited
    // for, each array it wrote unparked and copied back from the buffer it
    // was left in, the frame let go, and the divide-by-zero flag word read
    // (a divide stops the program naming the block). The GPU time is the
    // submission to the end of the wait, an upper bound (auto does not let a
    // block it is still measuring defer).
    static void finishFrame(ParVulkanDeferred* e)
        {
        u64 fence = gParVkFFence[e.frame];
        bool ok = fenceResult(_wait(_dev, (u32)1, &fence, (u32)1, (u64)0xFFFFFFFFFFFFFFFF)) == (i32)0;
        i64 us = ParDevice.nowUs() - e.submitted;
        if (ok)
            for (u32 i = (u32)0; i < e.nout; i = i + (u32)1)
                {
                // Parked: landed whole, then unparked; never parked (waited
                // for at once): copied.
                if (!e.parked || !land(e.outHost[i], e.outMap[i]))
                    {
                    _xtc_simd_unpark(e.outHost[i]);
                    memcpy(e.outHost[i], (pointer)e.outMap[i], (u64)e.outLen[i]);
                    }
                _xtc_simd_unpark(e.outHost[i]);
                ParDevice.wrote(e.outHost[i]);
                }
        else
            for (u32 i = (u32)0; i < e.nout; i = i + (u32)1)
                _xtc_simd_unpark(e.outHost[i]);
        gParVkFBusy[e.frame] = (u32)0;
        // A lost device: the run's results never come back, and the program
        // went on when it was submitted (it may have changed the arrays the
        // run read since), so the run cannot be done again on the CPU as a
        // waiting run's is. Its arrays' contents are unknown: the program
        // stops, as when a GPU writing an array in place is lost.
        if (!ok)
            {
            Log.error("par: the GPU %s was lost before a run writing an array (%s) ended; the array's contents are unknown, so the program stops",
                      _identity.cString(), e.proto.parName());
            _xt_exit((i32)1);
            return;
            }
        if (e.flag != (u32*)0)
            ParDevice.dzCheck(e.l, e.flag);
        devPerRan(e.slot, e.l, us);
        ParDevice.ranOnGpu(e.proto, e.l, us, us);
        }

    static bool run(ParChunk* proto, u8* src, i64 lo, i64 hi)
        {
        ParDevice.runStamp();
        u8* whole = src;
        src = spirvOf(src);
        if (src == (u8*)0)
            return ParDevice.cpu("it has no Vulkan version");
#if !(OS_windows || LIBC_glibc || OS_android)
        return ParDevice.cpu("the program is linked with -static, and a Vulkan GPU needs the dynamic link");
#else
        if (!start())
            return ParDevice.cpu("there is no Vulkan device");
        if (_lost)
            return ParDevice.cpu("its Vulkan GPU was lost");
        u8* why = ParVulkan.cannotTake(src, lo, hi);
        if (why != (u8*)0)
            return ParDevice.cpu(why);
        // The device is known now: its variant of the module, where the block has one.
        src = spirvFor(whole, ParVulkan.identity());
        i32 slot = pipeline(src);
        if (slot < (i32)0)
            return ParDevice.cpu("its GPU version did not build");
        i64 started = ParDevice.nowUs();
        ParLayout* l = ParDevice.layout(proto, src, lo, hi);
        if (l == (ParLayout*)0)
            return false;
        l.maxThreads = ParVulkan.maxThreads(slot);
        l.plan(lo, hi);
        i64 tryPer = ParVulkan.devPer(slot, l);
        if (tryPer > (i64)0)
            {
            l.wantPer = tryPer;
            l.plan(lo, hi);
            }
        u8* obj = proto.objBytes();
        u32 nb = gParVkBindings[slot];
        if (nb != (u32)1 + l.nbuf + l.nglob + l.nred + l.narr + (l.dz != (i64)0 ? (u32)1 : (u32)0))
            return ParDevice.cpu("its GPU version's header does not match");
        // A matrix product (ParGemmGpu): the runtime's tiled kernel, over the
        // same bindings, as one dispatch of 256-thread workgroups. 8 x 8
        // elements a thread on a GPU with many registers (NVIDIA, AMD), 4 x 4
        // on others.
        _mmGx = (u32)0;
#if PAR_MATMUL
        ParMMDesc* mm = ParGemmGpu.descOf(src);
        if (mm != (ParMMDesc*)0)
            {
            String* gpu = ParVulkan.identity();
            u32 t = gpu.contains(String.withCString("NVIDIA")) || gpu.contains(String.withCString("AMD")) ? (u32)8 : (u32)4;
            if (ParGemmGpu.fits(mm, l, obj, lo, hi, t, t))
                {
                u8* msrc = ParGemmGpu.kernel(mm, "spirv", l);
                i32 ms = msrc != (u8*)0 ? pipeline(msrc) : (i32)-1;
                if (ms >= (i32)0 && gParVkBindings[ms] == nb)
                    {
                    slot = ms;
                    _mmGx = mm._gx;
                    _mmGy = mm._gy;
                    ParGemmGpu.report(proto, mm);
                    }
                }
            }
#endif

        // Deferred completion (#1322, #1417): a run with nothing to fold on
        // the host (no reduction, no array reduction) runs in a frame of its
        // own and returns once submitted. Any other run reads and writes the
        // hosts itself, so the pending runs end, and report, first.
        // Linux and Android, where a parked block's result can land at once
        // (mremap), and Windows, through the block's second view (#1547). Not
        // by default: the
        // frame's buffers are copies a waiting run does not make (in, and
        // back at the drain), and a run that deferred was slower than one
        // that waited on most patterns measured, discrete, integrated and the
        // Pi 5's (#1547, #1692). A block defers when asked (XC_PAR_DEFER=1),
        // or when auto has timed both ways for it and deferring won
        // (ParDevice.deferWanted).
#if OS_linux || OS_android || OS_windows
        if (l.nred == (u32)0 && l.narr == (u32)0 && ParDevice.deferWanted(proto, false) && runFrame(proto, l, obj, slot, nb, lo, hi, started))
            return true;
#endif
        ParDevice.deferDrain();

        // The buffers, in binding order, filled from the host.
        u64 bufs[49];
        u64 mems[49];
        u64 devs[49];           // a discrete GPU's own copies, else 0
        u64 dmems[49];
        u8* maps[49];
        i64 sizes[49];
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            {
            bufs[i] = (u64)0;
            mems[i] = (u64)0;
            devs[i] = (u64)0;
            dmems[i] = (u64)0;
            }
        // The length each array is held at: its run's extent, or (#862) the
        // whole array for an output the run writes from its start but not to
        // its end (b[0 .. N - 1), a stencil's boundary) when it may stay on
        // the card. Kept whole, the slot holds all of it: the part past the
        // run's writes is the device's copy of the host's, sent up below
        // unless the slot already holds the array (kept from an earlier run,
        // so the host has not touched it since: a host access fetches it).
        i64 keepLen[49];
        for (u32 i = (u32)0; i < l.nbuf && i < (u32)48; i = i + (u32)1)
            {
            keepLen[i] = l.bufLen[i];
            pointer h = *(pointer*)(obj + l.bufOff[i]);
            if (_discrete && l.bufOut[i] != (i64)0 && l.bufIn[i] == (i64)0 && h != (pointer)0
                && ParDevice.simdBase(h) == h && ParDevice.residentFor(proto, hi - lo))
                {
                i64 span = Par.spanOf(h, (i64)1, true);
                if (span > l.bufLen[i] && keepable(h, span))
                    keepLen[i] = span;
                }
            }
        sizes[0] = l.size;
        u32 b = (u32)1;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            sizes[b] = keepLen[i];
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            sizes[b] = l.globLen[i];
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nred; i = i + (u32)1)
            {
            sizes[b] = l.nparts * l.redStride[i];
            b = b + (u32)1;
            }
        // An array reduction's array (#143), after the reductions.
        for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
            {
            sizes[b] = l.arrLen[i];
            b = b + (u32)1;
            }
        // The divide-by-zero flag words (header `dz=`), one a site: the last
        // binding (#1926).
        if (l.dz != (i64)0)
            {
            sizes[b] = (i64)(ParDevice.dzWords(l) * (u32)4);
            b = b + (u32)1;
            }
        // Whole 32-bit words: an array of 8- or 16-bit values is read and
        // written by the kernel a word at a time, so its last part-word must
        // be inside the buffer. The copies in and out stay exact.
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            sizes[i] = (sizes[i] + (i64)3) & (i64)-4;
        // Residency (#1444), before any slot is remade or written: a block
        // resident in a slot that this run binds to something else, or at
        // another size, comes back; so does a block this run binds that is
        // resident in another slot. What is resident in its own slot at its
        // own size stays (its slot's copy is current).
        // First, a block this run binds that is kept in ANOTHER slot at the
        // size this run binds it: the two slots swap buffers, and the block's
        // kept copy is where this run binds it, with nothing copied (as CUDA
        // moves a kept copy between its slots, #846). Copied back and sent
        // again instead, a chain of two blocks, the second reading what the
        // first kept, ran 1.32 times main's time on Vulkan.
        if (gParVkOwner != (Object*)0)
            for (u32 i = (u32)1; i < nb && i <= l.nbuf; i = i + (u32)1)
                {
                pointer want = *(pointer*)(obj + l.bufOff[i - (u32)1]);
                if (want == (pointer)0 || ParDevice.residentIn(gParVkOwner, i) == want
                    || ParDevice.residentBytes(want) != keepLen[i - (u32)1])
                    continue;
                for (u32 j = (u32)1; j < (u32)49; j = j + (u32)1)
                    if (j != i && ParDevice.residentIn(gParVkOwner, j) == want)
                        {
                        ParVulkan.swapSlots(i, j);
                        break;
                        }
                }
        // Then a block kept in a slot this run binds to something else, and
        // bound nowhere by this run, is set aside to a spare slot, its buffer
        // with it, rather than copied back (#1909): a chain whose blocks bind
        // two kept arrays at each other's places (the first's output where
        // the second binds its input) fetched one and sent it again every
        // round, and Vulkan's chain of two sliced blocks ran 3.7 times the
        // plain form's time. The spare slot is chosen as a clean copy's is.
        if (gParVkOwner != (Object*)0)
            for (u32 i = (u32)1; i < nb; i = i + (u32)1)
                {
                pointer kept = ParDevice.residentIn(gParVkOwner, i);
                pointer want = i <= l.nbuf ? *(pointer*)(obj + l.bufOff[i - (u32)1]) : (pointer)0;
                if (kept == (pointer)0 || kept == want)
                    continue;
                bool bound = false;
                for (u32 q = (u32)0; q < l.nbuf; q = q + (u32)1)
                    if (*(pointer*)(obj + l.bufOff[q]) == kept)
                        bound = true;
                if (bound)
                    continue;
                u32 to = (u32)49;
                u32 empty = (u32)49;
                for (u32 j = nb; j < (u32)49 && to == (u32)49; j = j + (u32)1)
                    {
                    if (ParDevice.residentIn(gParVkOwner, j) != (pointer)0)
                        continue;
                    pointer y = gParVkUpHost[j];
                    if (y != (pointer)0 && gParVkUpGen[j] != (i64)-1 && gParVkUpGen[j] == ParDevice.generation(y))
                        continue;
                    if (gParVkCap[j] >= sizes[i])
                        to = j;
                    else if (empty == (u32)49)
                        empty = j;
                    }
                if (to == (u32)49)
                    to = empty;
                if (to < (u32)49)
                    {
                    ParVulkan.swapSlots(i, to);
                    if (ParDevice.reporting())
                        Log.info("par: a block kept on the GPU set aside from binding %u to %u", i, to);
                    }
                }
        if (gParVkOwner != (Object*)0)
            for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                {
                pointer want = i >= (u32)1 && i <= l.nbuf ? *(pointer*)(obj + l.bufOff[i - (u32)1]) : (pointer)0;
                i64 wlen = want != (pointer)0 ? keepLen[i - (u32)1] : (i64)0;
                pointer kept = ParDevice.residentIn(gParVkOwner, i);
                if (kept != (pointer)0 && (kept != want || ParDevice.residentBytes(kept) != wlen))
                    ParDevice.fetchResident(kept, false);
                if (want != (pointer)0 && ParDevice.residentIn(gParVkOwner, i) != want)
                    ParDevice.fetchResident(want, false);
                // Bound by this run and staying where it is: never given
                // back to make room for the run's other slots (#1800).
                if (want != (pointer)0 && ParDevice.residentIn(gParVkOwner, i) == want)
                    ParDevice.residentTouch(want);
                }
        // Clean device copies (#862): a slot holding an input the host has
        // not written since it went up (its generation unchanged; the host's
        // first write since faults and moves it) is a copy of the host's that
        // costs nothing to keep or to drop. One this run binds that is in
        // another slot comes to its own; one in a slot this run binds to
        // something else moves to a slot no binding of this run uses, instead
        // of being overwritten. Two blocks run in turn bound each other's
        // arrays at the same slots, so an input neither wrote was sent up
        // again every run (a chain's, 64 MB a block at 16M elements).
        if (_discrete)
            {
            for (u32 i = (u32)1; i < nb && i <= l.nbuf; i = i + (u32)1)
                {
                pointer h = *(pointer*)(obj + l.bufOff[i - (u32)1]);
                i64 len = l.bufLen[i - (u32)1];
                if (l.bufIn[i - (u32)1] == (i64)0 || h == (pointer)0 || len < (i64)65536)
                    continue;
                i64 gen = ParDevice.generation(h);
                if (gen == (i64)-1 || (gParVkUpHost[i] == h && gParVkUpLen[i] == len && gParVkUpGen[i] == gen))
                    continue;
                for (u32 j = (u32)1; j < (u32)49; j = j + (u32)1)
                    if (j != i && gParVkUpHost[j] == h && gParVkUpLen[j] == len && gParVkUpGen[j] == gen
                        && (gParVkOwner == (Object*)0 || ParDevice.residentIn(gParVkOwner, j) == (pointer)0))
                        {
                        ParVulkan.swapSlots(i, j);
                        if (ParDevice.reporting())
                            Log.info("par: a clean copy on the GPU moves from binding %u to %u", j, i);
                        break;
                        }
                }
            for (u32 i = (u32)1; i < nb; i = i + (u32)1)
                {
                pointer x = gParVkUpHost[i];
                pointer want = i <= l.nbuf ? *(pointer*)(obj + l.bufOff[i - (u32)1]) : (pointer)0;
                if (x == (pointer)0 || x == want || gParVkUpGen[i] == (i64)-1 || gParVkUpGen[i] != ParDevice.generation(x)
                    || (gParVkOwner != (Object*)0 && ParDevice.residentIn(gParVkOwner, i) != (pointer)0))
                    continue;
                // The spare slot it goes to: one holding no copy worth keeping
                // (none, or one the host has written since), best one whose
                // buffers already hold what this run binds at i, so this slot
                // takes them and nothing is allocated; else an empty one.
                u32 to = (u32)49;
                u32 empty = (u32)49;
                for (u32 j = nb; j < (u32)49 && to == (u32)49; j = j + (u32)1)
                    {
                    if (gParVkOwner != (Object*)0 && ParDevice.residentIn(gParVkOwner, j) != (pointer)0)
                        continue;
                    pointer y = gParVkUpHost[j];
                    if (y != (pointer)0 && gParVkUpGen[j] != (i64)-1 && gParVkUpGen[j] == ParDevice.generation(y))
                        continue;
                    if (gParVkCap[j] >= sizes[i])
                        to = j;
                    else if (empty == (u32)49)
                        empty = j;
                    }
                if (to == (u32)49)
                    to = empty;
                if (to < (u32)49)
                    {
                    ParVulkan.swapSlots(i, to);
                    if (ParDevice.reporting())
                        Log.info("par: a clean copy on the GPU set aside from binding %u to %u", i, to);
                    }
                }
            }
        bool ok = true;
        for (u32 i = (u32)0; i < nb && ok; i = i + (u32)1)
            {
            // A captured `simd:` block on an integrated GPU that imports host
            // memory is bound in place; the slot is remade when the block
            // bound there changes.
            pointer want = (pointer)0;
            if (_hostImport && i >= (u32)1 && i <= l.nbuf)
                {
                pointer h = *(pointer*)(obj + l.bufOff[i - (u32)1]);
                if (ParDevice.simdBlock(h))
                    want = h;
                }
            // So is a global the compiler gave pages of its own (gpu-globals).
            if (_hostImport && i > l.nbuf && i <= l.nbuf + l.nglob && ParDevice.simdBlock(l.globPtr[i - (u32)1 - l.nbuf]))
                want = l.globPtr[i - (u32)1 - l.nbuf];
            if (gParVkBuf[i] == (u64)0 || gParVkCap[i] < sizes[i] || gParVkHost[i] != want)
                {
                drop(i);
                u64 hb = (u64)0;
                u64 hm = (u64)0;
                u8* hp = (u8*)0;
                u64 db = (u64)0;
                u64 dm = (u64)0;
                ok = false;
                if (want != (pointer)0)
                    {
                    ok = importBuffer(want, sizes[i], &hb, &hm);
                    if (ok)
                        {
                        hp = (u8*)want;
                        ParDevice.onFree(want, &parVulkanFreed);
                        }
                    else
                        want = (pointer)0;
                    }
                if (!ok)
                    ok = buffer(sizes[i], false, &hb, &hm, &hp);
                gParVkHost[i] = want;
                if (ok && _discrete)
                    ok = ParVulkan.deviceBuffer(sizes[i], &db, &dm);
                // Kept even when half made, so drop() frees what was made.
                gParVkBuf[i] = hb;
                gParVkMem[i] = hm;
                gParVkMap[i] = hp;
                gParVkDev[i] = db;
                gParVkDMem[i] = dm;
                gParVkCap[i] = ok ? sizes[i] : (i64)0;
                }
            bufs[i] = gParVkBuf[i];
            mems[i] = gParVkMem[i];
            maps[i] = gParVkMap[i];
            devs[i] = gParVkDev[i];
            dmems[i] = gParVkDMem[i];
            }
        // What goes up (#15): send[i] false for a buffer the device already
        // holds (an input unchanged since this slot's copy of it) and, on a
        // discrete card, for one the kernel overwrites whole; back[i] false
        // for one the kernel only reads, on a discrete card.
        bool send[49];
        bool back[49];
        bool keep[49];      // kept on the device after the run (#1444)
        i64 upOff[49];      // where a slot's copy up starts (a kept-whole output sends only its tail)
        for (u32 i = (u32)0; i < nb; i = i + (u32)1)
            {
            send[i] = true;
            back[i] = true;
            keep[i] = false;
            upOff[i] = (i64)0;
            }
        if (ok)
            {
            memcpy((pointer)maps[0], (pointer)obj, (u64)l.size);
            b = (u32)1;
            for (u32 i = (u32)0; i < l.nbuf + l.nglob; i = i + (u32)1)
                {
                bool isBuf = i < l.nbuf;
                u32 g = isBuf ? (u32)0 : i - l.nbuf;
                pointer h = isBuf ? *(pointer*)(obj + l.bufOff[i]) : l.globPtr[g];
                i64 len = isBuf ? l.bufLen[i] : l.globLen[g];
                bool readOnly = isBuf ? l.bufIn[i] != (i64)0 : l.globIn[g] != (i64)0;
                bool whole = isBuf ? l.bufOut[i] != (i64)0 : l.globOut[g] != (i64)0;
                // An imported `simd:` block IS the mapping: nothing to copy;
                // nor is an array the kernel overwrites whole (bufOut).
                if ((pointer)maps[b] == h)
                    {
                    send[b] = false;
                    back[b] = false;
                    gParVkUpHost[b] = (pointer)0;
                    }
                else if (isBuf && gParVkOwner != (Object*)0 && ParDevice.residentIn(gParVkOwner, b) == h)
                    {
                    // Resident in this slot at this size (#1444): the device
                    // buffer is the current copy; nothing goes up.
                    send[b] = false;
                    if (readOnly)
                        back[b] = false;
                    if (ParDevice.reporting())
                        Log.info("par: %ld bytes already on the GPU (kept there)", len);
                    ParDevice.residentTouch(h);
                    }
                else
                    {
                    i64 gen = readOnly && len >= (i64)65536 ? ParDevice.generation(h) : (i64)-1;
                    if (readOnly && gen != (i64)-1 && gParVkUpHost[b] == h && gParVkUpLen[b] == len && gParVkUpGen[b] == gen)
                        {
                        send[b] = false;
                        if (ParDevice.reporting())
                            Log.info("par: %ld bytes already on the GPU, unchanged since", len);
                        }
                    else if (whole && isBuf && keepLen[i] > len)
                        {
                        // Held whole (above): the part past the run's writes
                        // goes up from the host, the rest the kernel writes.
                        i64 from = len & (i64)-4;
                        memcpy((pointer)((u64)maps[b] + (u64)from), (pointer)((u64)h + (u64)from), (u64)(keepLen[i] - from));
                        upOff[b] = from;
                        }
                    else if (whole)
                        send[b] = !_discrete;
                    if (send[b] && !whole)
                        memcpy((pointer)maps[b], h, (u64)len);
                    if (readOnly)
                        {
                        back[b] = false;
                        gParVkUpHost[b] = gen != (i64)-1 ? h : (pointer)0;
                        gParVkUpLen[b] = len;
                        gParVkUpGen[b] = gen;
                        }
                    else
                        gParVkUpHost[b] = (pointer)0;
                    }
                b = b + (u32)1;
                }
            // Kept on the device (#1444): an array the run writes, a whole
            // page-aligned block of its own, on a discrete card, when the
            // block keeps its outputs (learned residency) and auto is not
            // measuring it. Its copy back is not recorded; after the run it
            // is parked, or, if that fails, fetched.
            if (_discrete)
                for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                    {
                    u32 kb = (u32)1 + i;
                    pointer h = *(pointer*)(obj + l.bufOff[i]);
                    if (l.bufIn[i] == (i64)0 && (pointer)maps[kb] != h && ParDevice.simdBase(h) == h
                        && keepable(h, keepLen[i]) && ParDevice.residentFor(proto, hi - lo))
                        {
                        keep[kb] = true;
                        back[kb] = false;
                        }
                    }
            // A reduction's partials: the kernel writes them, so the slot no
            // longer holds whatever array it last took up (#1427).
            for (u32 i = (u32)0; i < l.nred; i = i + (u32)1)
                {
                gParVkUpHost[b] = (pointer)0;
                b = b + (u32)1;
                }
            // An array reduction's array: its contents go in, the kernel's
            // atomics add to them, and the result comes back (#143).
            for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
                {
                // A narrow array goes as its 32-bit copy (ParLayout.arrIn, #143 3f).
                pointer ah = *(pointer*)(obj + l.arrOff[i]);
                pointer aw = l.arrIn(i, ah);
                memcpy((pointer)maps[b], aw, (u64)l.arrLen[i]);
                l.arrDrop(i, ah, aw);
                gParVkUpHost[b] = (pointer)0;
                b = b + (u32)1;
                }
            // The divide-by-zero flag word starts clear; it goes up and comes
            // back. Its slot no longer holds the array it last took up, which
            // a later block reading that array at this slot must send again
            // (#1427).
            if (l.dz != (i64)0)
                {
                ParDevice.dzFill((u32*)(pointer)maps[nb - (u32)1], l);
                gParVkUpHost[nb - (u32)1] = (pointer)0;
                }
            }

        // One descriptor set naming them.
        u64 pool = (u64)0;
        u64 set = (u64)0;
        if (ok)
            {
            u8 ps[8];
            _vk32(&ps[0], (u32)0, (u32)7);
            // The run's own set and one per deferred frame (#1417).
            _vk32(&ps[0], (u32)4, nb * (u32)(1 + PAR_VK_FRAMES));
            u8 dpi[40];
            memset((pointer)&dpi[0], (i32)0, (u64)40);
            _vk32(&dpi[0], (u32)0, (u32)33);
            _vk32(&dpi[0], (u32)20, (u32)(1 + PAR_VK_FRAMES));
            _vk32(&dpi[0], (u32)24, (u32)1);
            _vkp(&dpi[0], (u32)32, (pointer)&ps[0]);
            if (gParVkDpool[slot] == (u64)0)
                ok = _createPool(_dev, (pointer)&dpi[0], (pointer)0, &gParVkDpool[slot]) == (i32)0;
            pool = gParVkDpool[slot];
            }
        if (ok)
            {
            u64 dsl = gParVkSetLayout[slot];
            u8 dsa[40];
            memset((pointer)&dsa[0], (i32)0, (u64)40);
            _vk32(&dsa[0], (u32)0, (u32)34);
            _vk64(&dsa[0], (u32)16, pool);
            _vk32(&dsa[0], (u32)24, (u32)1);
            _vkp(&dsa[0], (u32)32, (pointer)&dsl);
            if (gParVkDset[slot] == (u64)0)
                ok = _allocateSets(_dev, (pointer)&dsa[0], &gParVkDset[slot]) == (i32)0;
            set = gParVkDset[slot];
            }
        if (ok)
            {
            u8* info = (u8*)calloc((u64)nb, (u64)24);
            u8* wds = (u8*)calloc((u64)nb, (u64)64);
            for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                {
                _vk64(info + i * (u32)24, (u32)0, _discrete ? devs[i] : bufs[i]);
                _vk64(info + i * (u32)24, (u32)8, (u64)0);
                _vk64(info + i * (u32)24, (u32)16, (u64)0xFFFFFFFFFFFFFFFF);
                u8* w = wds + i * (u32)64;
                _vk32(w, (u32)0, (u32)35);
                _vk64(w, (u32)16, set);
                _vk32(w, (u32)24, i);
                _vk32(w, (u32)32, (u32)1);
                _vk32(w, (u32)36, (u32)7);
                _vkp(w, (u32)48, (pointer)(info + i * (u32)24));
                }
            _updateSets(_dev, nb, (pointer)wds, (u32)0, (pointer)0);
            free((pointer)info);
            free((pointer)wds);
            }

        // Record, submit, wait.
        i64 gpuStart = ParDevice.nowUs();
        i64 gpuUs = (i64)-1;
        u64 fence = (u64)0;
        if (ok)
            {
            u8 cba[32];
            memset((pointer)&cba[0], (i32)0, (u64)32);
            _vk32(&cba[0], (u32)0, (u32)40);
            _vk64(&cba[0], (u32)16, _cmdPool);
            _vk32(&cba[0], (u32)24, (u32)0);
            _vk32(&cba[0], (u32)28, (u32)1);
            pointer cb = (pointer)0;
            if (gParVkCb[slot] == (u64)0)
                ok = _allocateCommands(_dev, (pointer)&cba[0], &gParVkCb[slot]) == (i32)0;
            else if (_resetCmd != (vkResetCommandBuffer_t*)0)
                ok = _resetCmd(gParVkCb[slot], (u32)0) == (i32)0;
            cb = gParVkCb[slot];
            u8 cbb[32];
            memset((pointer)&cbb[0], (i32)0, (u64)32);
            _vk32(&cbb[0], (u32)0, (u32)42);
            _vk32(&cbb[0], (u32)16, (u32)1);            // ONE_TIME_SUBMIT
            if (ok)
                ok = _begin(cb, (pointer)&cbb[0]) == (i32)0;
            if (ok)
                {
                // Stages: 0x800 compute, 0x1000 transfer, 0x4000 host. Access:
                // 0x20/0x40 shader read/write, 0x800/0x1000 transfer read/write,
                // 0x2000 host read.
                u8 mb[24];
                u8 cr[24];
                memset((pointer)&mb[0], (i32)0, (u64)24);
                _vk32(&mb[0], (u32)0, (u32)46);
                if (_discrete)
                    {
                    for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                        {
                        if (!send[i])
                            continue;
                        _vk64(&cr[0], (u32)0, (u64)upOff[i]);
                        _vk64(&cr[0], (u32)8, (u64)upOff[i]);
                        _vk64(&cr[0], (u32)16, (u64)(sizes[i] - upOff[i]));
                        _copy(cb, bufs[i], devs[i], (u32)1, (pointer)&cr[0]);
                        }
                    _vk32(&mb[0], (u32)16, (u32)0x1000);
                    _vk32(&mb[0], (u32)20, (u32)0x60);
                    _barrier(cb, (u32)0x1000, (u32)0x800, (u32)0, (u32)1, (pointer)&mb[0],
                             (u32)0, (pointer)0, (u32)0, (pointer)0);
                    }
                ParVulkan.record(cb, slot, &set, l, lo, hi, true, false);
                if (_discrete)
                    {
                    _vk32(&mb[0], (u32)16, (u32)0x40);
                    _vk32(&mb[0], (u32)20, (u32)0x800);
                    _barrier(cb, (u32)0x800, (u32)0x1000, (u32)0, (u32)1, (pointer)&mb[0],
                             (u32)0, (pointer)0, (u32)0, (pointer)0);
                    for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                        {
                        if (!back[i])
                            continue;
                        _vk64(&cr[0], (u32)0, (u64)0);
                        _vk64(&cr[0], (u32)8, (u64)0);
                        _vk64(&cr[0], (u32)16, (u64)sizes[i]);
                        _copy(cb, devs[i], bufs[i], (u32)1, (pointer)&cr[0]);
                        }
                    _vk32(&mb[0], (u32)16, (u32)0x1000);
                    _vk32(&mb[0], (u32)20, (u32)0x2000);
                    _barrier(cb, (u32)0x1000, (u32)0x4000, (u32)0, (u32)1, (pointer)&mb[0],
                             (u32)0, (pointer)0, (u32)0, (pointer)0);
                    }
                ok = _end(cb) == (i32)0;
                }
            u8 fci[24];
            memset((pointer)&fci[0], (i32)0, (u64)24);
            _vk32(&fci[0], (u32)0, (u32)8);
            if (ok && _fence == (u64)0)
                {
                u64 nf = (u64)0;
                ok = _createFence(_dev, (pointer)&fci[0], (pointer)0, &nf) == (i32)0;
                _fence = nf;
                }
            fence = _fence;
            if (ok && _resetFences != (vkResetFences_t*)0)
                ok = _resetFences(_dev, (u32)1, &fence) == (i32)0;
            if (ok)
                {
                u8 si[72];
                memset((pointer)&si[0], (i32)0, (u64)72);
                _vk32(&si[0], (u32)0, (u32)4);
                _vk32(&si[0], (u32)40, (u32)1);
                _vkp(&si[0], (u32)48, (pointer)&cb);
                ok = submitted(_submit(_queue, (u32)1, (pointer)&si[0], fence));
                if (ok)
                    {
                    ok = fenceResult(_wait(_dev, (u32)1, &fence, (u32)1, (u64)0xFFFFFFFFFFFFFFFF)) == (i32)0;
                    // Lost with the kernel sent: an array it was writing in
                    // place holds what it wrote before the loss.
                    if (!ok)
                        {
                        b = (u32)1;
                        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                            {
                            if (l.bufIn[i] == (i64)0 && (pointer)maps[b] == *(pointer*)(obj + l.bufOff[i]))
                                parLostInPlace(_identity);
                            b = b + (u32)1;
                            }
                        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                            {
                            if (l.globIn[i] == (i64)0 && (pointer)maps[b] == l.globPtr[i])
                                parLostInPlace(_identity);
                            b = b + (u32)1;
                            }
                        }
                    }
                }
            gpuUs = ParDevice.nowUs() - gpuStart;
            }

        // An item divided by zero: the program stops, as on the CPU.
        if (ok && l.dz != (i64)0)
            ParDevice.dzCheck(l, (u32*)(pointer)maps[nb - (u32)1]);
        // The arrays come back; each thread's partials fold in thread order.
        if (ok)
            {
            b = (u32)1;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                pointer h = *(pointer*)(obj + l.bufOff[i]);
                if (l.bufIn[i] == (i64)0 && (pointer)maps[b] != h && !keep[b])
                    {
                    // Kept from an earlier run but copied back now (the host
                    // reads it between runs): its entry goes first, opening
                    // its pages; the copy back is the newer value (#1444).
                    if (gParVkOwner != (Object*)0 && ParDevice.residentIn(gParVkOwner, b) == h)
                        ParDevice.dropResident(h);
                    memcpy(h, (pointer)maps[b], (u64)l.bufLen[i]);
                    }
                // Kept on the device (#1444): parked, its slot's copy current;
                // or, when it cannot be parked, fetched now.
                if (keep[b])
                    {
                    ParDevice.wrote(h);
                    gParVkUpHost[b] = h;
                    gParVkUpLen[b] = l.bufLen[i];
                    gParVkUpGen[b] = ParDevice.generation(h);
                    if (ParDevice.residentIn(ParVulkan.owner(), b) == h)
                        ParDevice.residentNowOf(h, proto);
                    else if (!ParDevice.keepResident(h, ParVulkan.owner(), b, l.bufLen[i], proto))
                        {
                        if (!ParVulkan.fetchSlot(b, h, l.bufLen[i]))
                            {
                            Log.error("par: an array the GPU wrote could not be copied back");
                            abort();
                            }
                        }
                    else
                        {
                        // Freed while kept, it is let go, not fetched.
                        ParDevice.onFree(h, &parVulkanResFreed);
                        if (ParDevice.reporting())
                            Log.info("par: %ld bytes kept on the GPU", l.bufLen[i]);
                        }
                    }
                b = b + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                {
                if (l.globIn[i] == (i64)0 && (pointer)maps[b] != l.globPtr[i])
                    memcpy(l.globPtr[i], (pointer)maps[b], (u64)l.globLen[i]);
                b = b + (u32)1;
                }
            u8* parts[16];
            for (u32 i = (u32)0; i < l.nred; i = i + (u32)1)
                {
                parts[i] = maps[b];
                b = b + (u32)1;
                }
            for (u32 i = (u32)0; i < l.narr; i = i + (u32)1)
                {
                pointer h = *(pointer*)(obj + l.arrOff[i]);
                ParDevice.wrote(h);
                if (l.arrW[i] != (i64)0)
                    l.arrNarrow(i, h, (pointer)maps[b]);
                else
                    memcpy(h, (pointer)maps[b], (u64)l.arrLen[i]);
                b = b + (u32)1;
                }
            l.fold(proto, &parts[0]);
            }
        // The fence is kept for the next run (one create, not one a run).
        // The descriptor pool, set and command buffer are kept for later runs.
        // The buffers stay for the next run (gParVkBuf…), unless this one failed.
        if (!ok)
            for (u32 i = (u32)0; i < nb; i = i + (u32)1)
                drop(i);
        if (!ok)
            {
            // The run itself is right (the CPU does the work); saying so is
            // XC_PAR_REPORT's, since a block the compiler made of a plain loop
            // is not the program's to explain.
            if (ParDevice.reporting())
                Log.error("par: the GPU run failed, running on the CPU");
            return false;
            }
        ParVulkan.devPerRan(slot, l, gpuUs);
        ParDevice.ranOnGpu(proto, l, ParDevice.nowUs() - started, gpuUs);
        return true;
#endif
        }
    }


// The Vulkan GPU ParVulkan.start chose, as a worker on the tile queue
// (par-tiles-and-devices.md step 3). A run makes each buffer whole once —
// host-visible, mapped, filled from the host, and on a discrete card a copy
// in the GPU's own memory (the single shot's cost, no more) — and each tile
// is a dispatch over its own span of the same buffers, with its written
// slices copied back (through the GPU on a discrete card) as it finishes
// and its partials folded as a chunk copy. Three tiles in flight, each with
// its own command buffer, fence, descriptor set and partial buffers.
class ParVulkanWorker : ParWorker
    {
    bool _ready;
    i32 _slot;              // the kernel's pipeline slot
    ParChunk* _proto;
    ParLayout* _l;
    u32 _nb;                // bindings: args + buffers + globals + reductions
    bool _listed;           // in gParVkWorker, for its imports' blocks to find
    // The buffers are kept from run to run and grown when a run needs more
    // (a host-visible allocation is pages pinned and zeroed: costly a run).
    u64 _hbuf[49];
    u64 _hmem[49];
    u8* _hmap[49];
    i64 _hcap[49];
    pointer _hhost[49];     // the `simd:` block slot i imports in place, or 0
    u64 _dbuf[49];
    u64 _dmem[49];
    i64 _dcap[49];
    // A discrete card's copy of a read-only array: the block, its length and
    // generation (ParDevice.generation); one unwritten since is not sent
    // again, as CUDA's slots.
    pointer _dhost[49];
    i64 _dlen[49];
    i64 _dgen[49];
    // A read-only footprinted array this worker saw last run, unchanged
    // since, goes whole (once, then resident) instead of a slice per tile.
    bool _asWhole[49];
    pointer _seenHost[49];
    i64 _seenLen[49];
    i64 _seenGen[49];
    i64 _sizes[49];
    // Per slot: the reductions' buffers, the set, the command buffer, the fence.
    // A discrete card: a tile's slices go through a staging buffer per slot
    // (host-visible, mapped) and vkCmdCopyBuffer at their offsets; the
    // device holds every buffer whole. An integrated one maps the whole
    // buffers and the kernel reads them in place.
    u64 _sbuf[PAR_VK_DEPTH];
    u64 _smem[PAR_VK_DEPTH];
    u8* _smap[PAR_VK_DEPTH];
    i64 _scapAlloc[PAR_VK_DEPTH];
    i64 _scap;              // staging bytes per slot (uploads then downloads)
    i64 _upMax;
    u64 _rhbuf[PAR_VK_DEPTH * 16];
    u64 _rhmem[PAR_VK_DEPTH * 16];
    u8* _rhmap[PAR_VK_DEPTH * 16];
    i64 _rhcap[PAR_VK_DEPTH * 16];
    u64 _rdbuf[PAR_VK_DEPTH * 16];
    u64 _rdmem[PAR_VK_DEPTH * 16];
    i64 _rdcap[PAR_VK_DEPTH * 16];
    i64 _rsize[16];
    u64 _pool;
    i32 _poolSlot;          // the pipeline slot the pool's sets were laid out for, -1 none
    u32 _poolNb;
    bool _once;             // command buffers and fences made
    u64 _set[PAR_VK_DEPTH];
    u64 _cb[PAR_VK_DEPTH];
    u64 _fence[PAR_VK_DEPTH];
    ParTile* _slotTile[PAR_VK_DEPTH];
    i64 _slotStart[PAR_VK_DEPTH];
    u32 _nextSlot;
    u32 _oldest;
    u32 _inFlight;
    Array* _lostTiles;      // tiles in flight when the device was lost, for lost()

    String* identity(void)
        {
        return ParVulkan.identity();
        }
    u32 depth(void)
        {
        return (u32)PAR_VK_DEPTH;
        }
    u8* section(u8* src)
        {
        return ParVulkan.spirvOf(src);
        }
    i64 floor(void)
        {
        return (i64)4096;
        }
    i64 tileItems(ParLayout* l)
        {
        return gVkDiscrete ? ParTiles.tileItemsFor(l) : (i64)0;
        }
    bool holds(ParChunk* proto, u8* src, ParLayout* l)
        {
        if (l == (ParLayout*)0 || ParVulkan.lost())
            return false;
        u8* spv = ParVulkan.spirvFor(src, identity());
        if (spv == (u8*)0 || !ParVulkan.start())
            return false;
        // What the device cannot run, as ParVulkan.run refuses it: on the
        // Pi's V3D a kernel that needs 64-bit integers made Mesa abort the
        // program ("Unknown NIR ALU inst ... u2u64") when auto tried every
        // device for it.
        if (ParVulkan.cannotTake(spv, (i64)0, l.n) != (u8*)0)
            return false;
        // The block laid out from this worker's own section (its header may
        // differ from the first section's in what the kernel form needs).
        l = ParDevice.workerLayout(proto, spv, l);
        if (l == (ParLayout*)0)
            return false;
        // A block with a divide-by-zero flag word runs in one launch, which
        // binds and reads it (ParVulkan.run).
        if (l.dz != (i64)0)
            return false;
        i32 slot = ParVulkan.pipeline(spv);
        l.maxThreads = ParVulkan.maxThreads(slot);
        l.plan((i64)0, l.n);
        if (slot < (i32)0 || gParVkBindings[slot] != (u32)1 + l.nbuf + l.nglob + l.nred)
            return false;
        // Every written buffer needs a footprint, so a tile knows which slice
        // to copy back — unless it is a `simd:` block an integrated GPU binds
        // in place, which has nothing to copy.
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            if (l.bufIn[i] == (i64)0 && l.bufFp[i] == (i64)0
                && !(gVkHostImport && !gVkDiscrete && ParDevice.simdBlock(*(pointer*)(proto.objBytes() + l.bufOff[i]))))
                return false;
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            if (l.globIn[i] == (i64)0 && l.globFp[i] == (i64)0)
                return false;
        return true;
        }

    void freeBuf(u64* b, u64* m)
        {
        if (*b != (u64)0) gVk_destroyBuffer(gVkDev, *b, (pointer)0);
        if (*m != (u64)0) gVk_freeMemory(gVkDev, *m, (pointer)0);
        *b = (u64)0;
        *m = (u64)0;
        }
    // A buffer of at least `need` bytes in the slot: the one there if it is
    // big enough, else a new one.
    bool ensure(i64 need, bool device, u64* b, u64* m, u8** map, i64* cap)
        {
        if (*b != (u64)0 && *cap >= need)
            return true;
        freeBuf(b, m);
        *cap = (i64)0;
        if (!ParVulkan.buffer(need, device, b, m, map))
            return false;
        *cap = need;
        return true;
        }

    // ensure(), for a host slot that may hold an imported `simd:` block
    // (`want`, or 0 for an ordinary buffer): kept while the same block is
    // bound there, remade when it changes, and an import the driver declines
    // falls back to a copied buffer.
    bool ensureHost(pointer want, i64 need, u64* b, u64* m, u8** map, i64* cap, pointer* host)
        {
        // An import is reused only while it covers what the run needs: a
        // bigger block at the address of a freed one is not the old block.
        if (*b != (u64)0 && *host == want && *cap >= need)
            return true;
        freeBuf(b, m);
        *cap = (i64)0;
        *host = (pointer)0;
        if (want != (pointer)0 && ParVulkan.importBuffer(want, need, b, m))
            {
            ParDevice.onFree(want, &parVulkanFreed);
            list();
            *map = (u8*)want;
            *host = want;
            *cap = need;
            return true;
            }
        if (!ParVulkan.buffer(need, false, b, m, map))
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

    // Into gParVkWorker, once: a block this worker imports finds it there
    // when it is freed. With the list full the import is not kept past the
    // run (finish), so it cannot outlive its block either.
    void list()
        {
        if (_listed)
            return;
        for (u32 k = (u32)0; k < (u32)PAR_VK_WORKERS; k = k + (u32)1)
            if (gParVkWorker[k] == (pointer)0)
                {
                gParVkWorker[k] = (pointer)self;
                _listed = true;
                return;
                }
        }

    // The block at payload is going: an import of it goes now, once the GPU
    // has finished every submission of this worker's still in flight.
    void forget(pointer payload)
        {
        bool held = false;
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            if (_hhost[i] == payload)
                held = true;
        if (!held)
            return;
        for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH; d = d + (u32)1)
            if (_slotTile[d] != (ParTile*)0 && _fence[d] != (u64)0)
                gVk_wait(gVkDev, (u32)1, &_fence[d], (u32)1, (u64)0xFFFFFFFFFFFFFFFF);
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            if (_hhost[i] == payload)
                {
                freeBuf(&_hbuf[i], &_hmem[i]);
                _hhost[i] = (pointer)0;
                _hcap[i] = (i64)0;
                _hmap[i] = (u8*)0;
                }
        }

    // Every import goes at the end of a run when this worker is not listed.
    void forgetAll()
        {
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            if (_hhost[i] != (pointer)0)
                {
                freeBuf(&_hbuf[i], &_hmem[i]);
                _hhost[i] = (pointer)0;
                _hcap[i] = (i64)0;
                _hmap[i] = (u8*)0;
                }
        }

    void dealloc(void)
        {
        for (u32 k = (u32)0; k < (u32)PAR_VK_WORKERS; k = k + (u32)1)
            if (gParVkWorker[k] == (pointer)self)
                gParVkWorker[k] = (pointer)0;
        }

    bool prepare(ParChunk* proto, u8* src, ParLayout* l, i64 tile)
        {
        if (ParVulkan.lost())
            return false;
        u8* spv = ParVulkan.spirvFor(src, identity());
        _slot = spv != (u8*)0 ? ParVulkan.pipeline(spv) : (i32)-1;
        if (_slot < (i32)0)
            return false;
        _proto = proto;
        // A block kept on a device (#1444, #15) comes back before the tiles
        // read the host: a fault from a worker would fetch it on that thread
        // while others submit to the same queue.
        u8* pobj = proto.objBytes();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            pointer h = *(pointer*)(pobj + l.bufOff[i]);
            if (ParDevice.resident(h))
                ParDevice.fetchResident(h, false);
            }
        _l = ParDevice.workerLayout(proto, spv, l);
        if (_l == (ParLayout*)0)
            return false;
        _l.maxThreads = ParVulkan.maxThreads(_slot);
        _l.plan((i64)0, l.n);
        l = _l;
        u8* obj = proto.objBytes();
        // What this run writes is out of date everywhere else from now (an
        // integrated GPU writes an imported block in place, unseen).
        ParDevice.wroteAll(obj, l);
        u32 nfixed = (u32)1 + l.nbuf + l.nglob;
        _nb = nfixed + l.nred;
        for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH; d = d + (u32)1)
            _slotTile[d] = (ParTile*)0;
        // The whole buffers: the object as it is before any fold, every
        // captured array, every global; words whole as the single shot does.
        _sizes[0] = l.size;
        u32 b = (u32)1;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1) { _sizes[b] = l.bufLen[i]; b = b + (u32)1; }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1) { _sizes[b] = l.globLen[i]; b = b + (u32)1; }
        l.maxThreads = ParVulkan.maxThreads(_slot);
        l.plan(0, tile);
        for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
            _rsize[r] = (l.nparts * l.redStride[r] + (i64)3) & (i64)-4;
        bool ok = true;
        _scap = (i64)0;
        _upMax = (i64)0;
        // Which buffers are sliced: footprinted ones on a discrete card go
        // up and down a tile at a time; the rest are whole (host-visible,
        // filled once; copied to the device once when it is discrete).
        bool sliced[49];
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            {
            sliced[i] = false;
            _asWhole[i] = false;
            }
        if (gVkDiscrete)
            {
            u32 bi = (u32)1;
            i64 downMax = (i64)0;
            u64 memTotal = (u64)0;
            u64 memFree = (u64)0;
            memory(&memTotal, &memFree);
            i64 budget = (i64)(memFree >> (u64)2);
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                if (l.bufFp[i] != (i64)0 && l.bufIn[i] != (i64)0
                    && wholeAgain(bi, *(pointer*)(obj + l.bufOff[i]), l.bufLen[i], &budget))
                    _asWhole[bi] = true;
                else if (l.bufFp[i] != (i64)0)
                    {
                    sliced[bi] = true;
                    i64 sl = (l.bufFpK[i] * tile + (l.bufFpHi[i] - l.bufFpLo[i])) * l.bufElem[i];
                    _upMax = _upMax + sl;
                    if (l.bufIn[i] == (i64)0) downMax = downMax + sl;
                    }
                bi = bi + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                {
                if (l.globFp[i] != (i64)0 && l.globIn[i] != (i64)0 && wholeAgain(bi, l.globPtr[i], l.globLen[i], &budget))
                    _asWhole[bi] = true;
                else if (l.globFp[i] != (i64)0)
                    {
                    sliced[bi] = true;
                    i64 sl = (l.globFpK[i] * tile + (l.globFpHi[i] - l.globFpLo[i])) * l.globElem[i];
                    if (!(l.globAll[i] != (i64)0 && l.globFpK[i] == (i64)1)) _upMax = _upMax + sl;
                    if (l.globIn[i] == (i64)0) downMax = downMax + sl;
                    }
                bi = bi + (u32)1;
                }
            _scap = ((_upMax + downMax) + (i64)4095) & (i64)-4096;
            if (_scap < (i64)4096) _scap = (i64)4096;
            for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH && ok; d = d + (u32)1)
                ok = ensure(_scap, false, &_sbuf[d], &_smem[d], &_smap[d], &_scapAlloc[d]);
            }
        for (u32 i = (u32)0; i < nfixed && ok; i = i + (u32)1)
            {
            _sizes[i] = (_sizes[i] + (i64)3) & (i64)-4;
            if (!sliced[i])
                {
                pointer want = (pointer)0;
                if (gVkHostImport && !gVkDiscrete && i >= (u32)1 && i <= l.nbuf)
                    {
                    pointer h = *(pointer*)(obj + l.bufOff[i - (u32)1]);
                    if (ParDevice.simdBlock(h))
                        want = h;
                    }
                // So is a global the compiler gave pages of its own (gpu-globals).
                if (gVkHostImport && !gVkDiscrete && i > l.nbuf && i <= l.nbuf + l.nglob
                    && ParDevice.simdBlock(l.globPtr[i - (u32)1 - l.nbuf]))
                    want = l.globPtr[i - (u32)1 - l.nbuf];
                ok = ensureHost(want, _sizes[i], &_hbuf[i], &_hmem[i], &_hmap[i], &_hcap[i], &_hhost[i]);
                }
            if (ok && gVkDiscrete)
                {
                u64 had = _dbuf[i];
                ok = ensure(_sizes[i], true, &_dbuf[i], &_dmem[i], (u8**)0, &_dcap[i]);
                if (_dbuf[i] != had)
                    _dhost[i] = (pointer)0;
                }
            }
        // On a discrete card, the read-only arrays the device already holds
        // at their current generation: neither staged nor copied.
        bool resident[49];
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            resident[i] = false;
        if (ok && gVkDiscrete)
            {
            b = (u32)1;
            for (u32 i = (u32)0; i < l.nbuf + l.nglob; i = i + (u32)1)
                {
                bool isBuf = i < l.nbuf;
                u32 g = isBuf ? i : i - l.nbuf;
                pointer h = isBuf ? *(pointer*)(obj + l.bufOff[g]) : l.globPtr[g];
                i64 len = isBuf ? l.bufLen[g] : l.globLen[g];
                bool readOnly = isBuf ? l.bufIn[g] != (i64)0 : l.globIn[g] != (i64)0;
                i64 gen = !sliced[b] && readOnly && len >= (i64)65536 ? ParDevice.generation(h) : (i64)-1;
                if (gen != (i64)-1 && _dhost[b] == h && _dlen[b] == len && _dgen[b] == gen)
                    {
                    resident[b] = true;
                    if (ParDevice.reporting())
                        Log.info("par: %s: %ld bytes already on the GPU, unchanged since", identity().cString(), len);
                    }
                else
                    {
                    _dhost[b] = gen != (i64)-1 ? h : (pointer)0;
                    _dlen[b] = len;
                    _dgen[b] = gen;
                    }
                b = b + (u32)1;
                }
            }
        for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH && ok; d = d + (u32)1)
            for (u32 r = (u32)0; r < l.nred && ok; r = r + (u32)1)
                {
                ok = ensure(_rsize[r], false, &_rhbuf[d * (u32)16 + r], &_rhmem[d * (u32)16 + r], &_rhmap[d * (u32)16 + r], &_rhcap[d * (u32)16 + r]);
                if (ok && gVkDiscrete)
                    ok = ensure(_rsize[r], true, &_rdbuf[d * (u32)16 + r], &_rdmem[d * (u32)16 + r], (u8**)0, &_rdcap[d * (u32)16 + r]);
                }
        if (ok)
            {
            memcpy((pointer)_hmap[0], (pointer)obj, (u64)l.size);
            b = (u32)1;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                { if (!sliced[b] && !resident[b] && (pointer)_hmap[b] != *(pointer*)(obj + l.bufOff[i])) memcpy((pointer)_hmap[b], *(pointer*)(obj + l.bufOff[i]), (u64)l.bufLen[i]); b = b + (u32)1; }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                { if (!sliced[b] && !resident[b] && (pointer)_hmap[b] != l.globPtr[i]) memcpy((pointer)_hmap[b], l.globPtr[i], (u64)l.globLen[i]); b = b + (u32)1; }
            }
        // One descriptor pool, a set per slot naming the whole buffers and
        // the slot's partials; the pool and sets are kept while the kernel
        // and binding count stay, the sets rewritten every run.
        if (ok && _pool != (u64)0 && (_poolSlot != _slot || _poolNb != _nb))
            {
            gVk_destroyPool(gVkDev, _pool, (pointer)0);
            _pool = (u64)0;
            }
        if (ok && _pool == (u64)0)
            {
            u8 ps[8];
            _vk32(&ps[0], (u32)0, (u32)7);
            _vk32(&ps[0], (u32)4, _nb * (u32)PAR_VK_DEPTH);
            u8 dpi[40];
            memset((pointer)&dpi[0], (i32)0, (u64)40);
            _vk32(&dpi[0], (u32)0, (u32)33);
            _vk32(&dpi[0], (u32)20, (u32)PAR_VK_DEPTH);
            _vk32(&dpi[0], (u32)24, (u32)1);
            _vkp(&dpi[0], (u32)32, (pointer)&ps[0]);
            ok = gVk_createPool(gVkDev, (pointer)&dpi[0], (pointer)0, &_pool) == (i32)0;
            for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH && ok; d = d + (u32)1)
                {
                u64 dsl = gParVkSetLayout[_slot];
                u8 dsa[40];
                memset((pointer)&dsa[0], (i32)0, (u64)40);
                _vk32(&dsa[0], (u32)0, (u32)34);
                _vk64(&dsa[0], (u32)16, _pool);
                _vk32(&dsa[0], (u32)24, (u32)1);
                _vkp(&dsa[0], (u32)32, (pointer)&dsl);
                ok = gVk_allocateSets(gVkDev, (pointer)&dsa[0], &_set[d]) == (i32)0;
                }
            _poolSlot = _slot;
            _poolNb = _nb;
            }
        for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH && ok; d = d + (u32)1)
            {
            u8* info = (u8*)calloc((u64)_nb, (u64)24);
            u8* wds = (u8*)calloc((u64)_nb, (u64)64);
            for (u32 i = (u32)0; i < _nb; i = i + (u32)1)
                {
                u64 which = i < nfixed ? (gVkDiscrete ? _dbuf[i] : _hbuf[i])
                                       : (gVkDiscrete ? _rdbuf[d * (u32)16 + (i - nfixed)] : _rhbuf[d * (u32)16 + (i - nfixed)]);
                _vk64(info + i * (u32)24, (u32)0, which);
                _vk64(info + i * (u32)24, (u32)8, (u64)0);
                _vk64(info + i * (u32)24, (u32)16, (u64)0xFFFFFFFFFFFFFFFF);
                u8* w = wds + i * (u32)64;
                _vk32(w, (u32)0, (u32)35);
                _vk64(w, (u32)16, _set[d]);
                _vk32(w, (u32)24, i);
                _vk32(w, (u32)32, (u32)1);
                _vk32(w, (u32)36, (u32)7);
                _vkp(w, (u32)48, (pointer)(info + i * (u32)24));
                }
            gVk_updateSets(gVkDev, _nb, (pointer)wds, (u32)0, (pointer)0);
            free((pointer)info);
            free((pointer)wds);
            if (_once)
                continue;
            // The slot's command buffer and fence, made once.
            u8 cba[32];
            memset((pointer)&cba[0], (i32)0, (u64)32);
            _vk32(&cba[0], (u32)0, (u32)40);
            _vk64(&cba[0], (u32)16, gVkCmdPool);
            _vk32(&cba[0], (u32)24, (u32)0);
            _vk32(&cba[0], (u32)28, (u32)1);
            ok = gVk_allocateCommands(gVkDev, (pointer)&cba[0], &_cb[d]) == (i32)0;
            u8 fci[24];
            memset((pointer)&fci[0], (i32)0, (u64)24);
            _vk32(&fci[0], (u32)0, (u32)8);
            if (ok)
                ok = gVk_createFence(gVkDev, (pointer)&fci[0], (pointer)0, &_fence[d]) == (i32)0;
            }
        if (ok)
            _once = true;
        // A discrete card: the whole buffers go up once, through the GPU.
        if (ok && gVkDiscrete)
            {
            u8 cbb[32];
            memset((pointer)&cbb[0], (i32)0, (u64)32);
            _vk32(&cbb[0], (u32)0, (u32)42);
            _vk32(&cbb[0], (u32)16, (u32)1);
            ok = gVk_begin((pointer)_cb[0], (pointer)&cbb[0]) == (i32)0;
            u8 cr[24];
            for (u32 i = (u32)0; i < nfixed && ok; i = i + (u32)1)
                {
                if (sliced[i] || resident[i])
                    continue;
                _vk64(&cr[0], (u32)0, (u64)0);
                _vk64(&cr[0], (u32)8, (u64)0);
                _vk64(&cr[0], (u32)16, (u64)_sizes[i]);
                gVk_copy((pointer)_cb[0], _hbuf[i], _dbuf[i], (u32)1, (pointer)&cr[0]);
                }
            if (ok)
                ok = gVk_end((pointer)_cb[0]) == (i32)0 && submitAndWait((u32)0);
            }
        _nextSlot = (u32)0;
        _oldest = (u32)0;
        _inFlight = (u32)0;
        _ready = ok;
        if (!ok)
            release();
        return ok;
        }

    bool submitAndWait(u32 d)
        {
        if (!submit(d))
            return false;
        return ParVulkan.fenceResult(gVk_wait(gVkDev, (u32)1, &_fence[d], (u32)1, (u64)0xFFFFFFFFFFFFFFFF)) == (i32)0;
        }

    bool submit(u32 d)
        {
        if (gVk_resetFences(gVkDev, (u32)1, &_fence[d]) != (i32)0)
            return false;
        u8 si[72];
        memset((pointer)&si[0], (i32)0, (u64)72);
        _vk32(&si[0], (u32)0, (u32)4);
        _vk32(&si[0], (u32)40, (u32)1);
        _vkp(&si[0], (u32)48, (pointer)&_cb[d]);
        return ParVulkan.submitted(gVk_submit(gVkQueue, (u32)1, (pointer)&si[0], _fence[d]));
        }

    // A run's end: the buffers stay for the next run.
    void finish(void)
        {
        if (_proto != (ParChunk*)0 && _l != (ParLayout*)0)
            ParDevice.wroteAll(_proto.objBytes(), _l);
        if (!_listed)
            forgetAll();
        _ready = false;
        _proto = (ParChunk*)0;
        _l = (ParLayout*)0;
        }

    // Everything back to the device, after a failed prepare.
    void release(void)
        {
        for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH; d = d + (u32)1)
            {
            if (_fence[d] != (u64)0) { gVk_destroyFence(gVkDev, _fence[d], (pointer)0); _fence[d] = (u64)0; }
            for (u32 r = (u32)0; r < (u32)16; r = r + (u32)1)
                {
                freeBuf(&_rhbuf[d * (u32)16 + r], &_rhmem[d * (u32)16 + r]);
                freeBuf(&_rdbuf[d * (u32)16 + r], &_rdmem[d * (u32)16 + r]);
                _rhcap[d * (u32)16 + r] = (i64)0;
                _rdcap[d * (u32)16 + r] = (i64)0;
                }
            freeBuf(&_sbuf[d], &_smem[d]);
            _scapAlloc[d] = (i64)0;
            }
        for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
            {
            freeBuf(&_hbuf[i], &_hmem[i]);
            freeBuf(&_dbuf[i], &_dmem[i]);
            _hcap[i] = (i64)0;
            _dcap[i] = (i64)0;
            }
        // The pool takes its sets with it; the command buffers stay with
        // the command pool.
        if (_pool != (u64)0) { gVk_destroyPool(gVkDev, _pool, (pointer)0); _pool = (u64)0; }
        _once = false;
        _ready = false;
        _proto = (ParChunk*)0;
        _l = (ParLayout*)0;
        }

    // The device-local heaps summed (VkPhysicalDeviceMemoryProperties:
    // heap count at 260, sixteen heaps of size u64 + flags u32 from 264);
    // free from VK_EXT_memory_budget — each heap's budget less its usage —
    // where the device has it, else 0 (unknown).
    void memory(u64* total, u64* free)
        {
        *total = (u64)0;
        *free = (u64)0;
        if (gVkMemProps == (u8*)0)
            return;
        if (gVkBudget)
            {
            // VkPhysicalDeviceMemoryProperties2 (sType 1000059006, the
            // properties at 16) with VkPhysicalDeviceMemoryBudgetPropertiesEXT
            // (sType 1000237000, heapBudget[16] at 16, heapUsage[16] at 144)
            // chained.
            u8 p2[536];
            u8 bud[272];
            memset((pointer)&p2[0], (i32)0, (u64)536);
            memset((pointer)&bud[0], (i32)0, (u64)272);
            _vk32(&p2[0], (u32)0, (u32)1000059006);
            _vkp(&p2[0], (u32)8, (pointer)&bud[0]);
            _vk32(&bud[0], (u32)0, (u32)1000237000);
            gVkMemProps2(gVkPd, (pointer)&p2[0]);
            u32 nh = *(u32*)(pointer)(&p2[0] + 16 + 260);
            if (nh > (u32)16)
                nh = (u32)16;
            for (u32 i = (u32)0; i < nh; i = i + (u32)1)
                {
                u8* h = &p2[0] + 16 + 264 + i * (u32)16;
                if ((*(u32*)(pointer)(h + 8) & (u32)1) == (u32)0)   // DEVICE_LOCAL
                    continue;
                u64 b = *(u64*)(pointer)(&bud[0] + 16 + i * (u32)8);
                u64 used = *(u64*)(pointer)(&bud[0] + 144 + i * (u32)8);
                *total = *total + *(u64*)(pointer)h;
                if (b > used)
                    *free = *free + (b - used);
                }
            return;
            }
        u32 heaps = *(u32*)(pointer)(gVkMemProps + 260);
        if (heaps > (u32)16)
            heaps = (u32)16;
        for (u32 i = (u32)0; i < heaps; i = i + (u32)1)
            {
            u8* h = gVkMemProps + 264 + i * (u32)16;
            if ((*(u32*)(pointer)(h + 8) & (u32)1) != (u32)0)   // DEVICE_LOCAL
                *total = *total + *(u64*)(pointer)h;
            }
        }
    bool take(ParTile* t, ParChunk* proto, u8* src, ParLayout* l)
        {
        if (!_ready || _inFlight >= (u32)PAR_VK_DEPTH || ParVulkan.lost())
            return false;
        l = _l;
        u32 d = _nextSlot;
        u32 nfixed = (u32)1 + l.nbuf + l.nglob;
        l.maxThreads = ParVulkan.maxThreads(_slot);
        l.plan(t.lo, t.hi);
        pointer cb = (pointer)_cb[d];
        if (gVk_resetCmd != (vkResetCommandBuffer_t*)0 && gVk_resetCmd(cb, (u32)0) != (i32)0)
            return false;
        u8 cbb[32];
        memset((pointer)&cbb[0], (i32)0, (u64)32);
        _vk32(&cbb[0], (u32)0, (u32)42);
        _vk32(&cbb[0], (u32)16, (u32)1);
        if (gVk_begin(cb, (pointer)&cbb[0]) != (i32)0)
            return false;
        u8 mb[24];
        u8 cr[24];
        memset((pointer)&mb[0], (i32)0, (u64)24);
        _vk32(&mb[0], (u32)0, (u32)46);
        i64 sat = (i64)0;   // where the next slice sits in the slot's staging
        if (gVkDiscrete)
            {
            u8* obj = proto.objBytes();
            u8* st = _smap[d];
            u32 b = (u32)1;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                if (l.bufFp[i] != (i64)0 && !_asWhole[b])
                    {
                    i64 count = l.bufLen[i] / l.bufElem[i];
                    i64 e0 = ParTiles.sliceLo(l.bufFpK[i], l.bufFpLo[i], t.lo, count);
                    i64 e1 = ParTiles.sliceHi(l.bufFpK[i], l.bufFpHi[i], t.hi, count);
                    i64 bytes = (e1 - e0) * l.bufElem[i];
                    if (bytes > (i64)0)
                        {
                        memcpy((pointer)(st + sat), (pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]), (u64)bytes);
                        _vk64(&cr[0], (u32)0, (u64)sat);
                        _vk64(&cr[0], (u32)8, (u64)(e0 * l.bufElem[i]));
                        _vk64(&cr[0], (u32)16, (u64)bytes);
                        gVk_copy(cb, _sbuf[d], _dbuf[b], (u32)1, (pointer)&cr[0]);
                        sat = sat + bytes;
                        }
                    }
                b = b + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                {
                if (l.globFp[i] != (i64)0 && !_asWhole[b] && !(l.globAll[i] != (i64)0 && l.globFpK[i] == (i64)1))
                    {
                    i64 count = l.globLen[i] / l.globElem[i];
                    i64 e0 = ParTiles.sliceLo(l.globFpK[i], l.globFpLo[i], t.lo, count);
                    i64 e1 = ParTiles.sliceHi(l.globFpK[i], l.globFpHi[i], t.hi, count);
                    i64 bytes = (e1 - e0) * l.globElem[i];
                    if (bytes > (i64)0)
                        {
                        memcpy((pointer)(st + sat), (pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]), (u64)bytes);
                        _vk64(&cr[0], (u32)0, (u64)sat);
                        _vk64(&cr[0], (u32)8, (u64)(e0 * l.globElem[i]));
                        _vk64(&cr[0], (u32)16, (u64)bytes);
                        gVk_copy(cb, _sbuf[d], _dbuf[b], (u32)1, (pointer)&cr[0]);
                        sat = sat + bytes;
                        }
                    }
                b = b + (u32)1;
                }
            // The uploads land before the kernel reads them.
            _vk32(&mb[0], (u32)16, (u32)0x1000);
            _vk32(&mb[0], (u32)20, (u32)0x60);
            gVk_barrier(cb, (u32)0x1000, (u32)0x800, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            sat = _upMax;
            }
        // A fixed-order block's tile keeps its workgroups' partials (#2118
        // part 3).
        ParVulkan.record(cb, _slot, &_set[d], l, t.lo, t.hi, false, l.tree != (i64)0);
        if (gVkDiscrete)
            {
            // The tile's written slices and its partials, back to the host-visible side.
            _vk32(&mb[0], (u32)16, (u32)0x40);
            _vk32(&mb[0], (u32)20, (u32)0x800);
            gVk_barrier(cb, (u32)0x800, (u32)0x1000, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            u32 b = (u32)1;
            for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
                {
                if (l.bufIn[i] == (i64)0)
                    {
                    i64 count = l.bufLen[i] / l.bufElem[i];
                    i64 e0 = ParTiles.sliceLo(l.bufFpK[i], l.bufFpLo[i], t.lo, count);
                    i64 e1 = ParTiles.sliceHi(l.bufFpK[i], l.bufFpHi[i], t.hi, count);
                    if (e1 > e0)
                        {
                        _vk64(&cr[0], (u32)0, (u64)(e0 * l.bufElem[i]));
                        _vk64(&cr[0], (u32)8, (u64)sat);
                        _vk64(&cr[0], (u32)16, (u64)((e1 - e0) * l.bufElem[i]));
                        gVk_copy(cb, _dbuf[b], _sbuf[d], (u32)1, (pointer)&cr[0]);
                        sat = sat + (e1 - e0) * l.bufElem[i];
                        }
                    }
                b = b + (u32)1;
                }
            for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
                {
                if (l.globIn[i] == (i64)0)
                    {
                    i64 count = l.globLen[i] / l.globElem[i];
                    i64 e0 = ParTiles.sliceLo(l.globFpK[i], l.globFpLo[i], t.lo, count);
                    i64 e1 = ParTiles.sliceHi(l.globFpK[i], l.globFpHi[i], t.hi, count);
                    if (e1 > e0)
                        {
                        _vk64(&cr[0], (u32)0, (u64)(e0 * l.globElem[i]));
                        _vk64(&cr[0], (u32)8, (u64)sat);
                        _vk64(&cr[0], (u32)16, (u64)((e1 - e0) * l.globElem[i]));
                        gVk_copy(cb, _dbuf[b], _sbuf[d], (u32)1, (pointer)&cr[0]);
                        sat = sat + (e1 - e0) * l.globElem[i];
                        }
                    }
                b = b + (u32)1;
                }
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                {
                _vk64(&cr[0], (u32)0, (u64)0);
                _vk64(&cr[0], (u32)8, (u64)0);
                _vk64(&cr[0], (u32)16, (u64)_rsize[r]);
                gVk_copy(cb, _rdbuf[d * (u32)16 + r], _rhbuf[d * (u32)16 + r], (u32)1, (pointer)&cr[0]);
                }
            _vk32(&mb[0], (u32)16, (u32)0x1000);
            _vk32(&mb[0], (u32)20, (u32)0x2000);
            gVk_barrier(cb, (u32)0x1000, (u32)0x4000, (u32)0, (u32)1, (pointer)&mb[0], (u32)0, (pointer)0, (u32)0, (pointer)0);
            }
        if (gVk_end(cb) != (i32)0 || !submit(d))
            return false;
        _slotTile[d] = t;
        _slotStart[d] = ParDevice.nowUs();
        t.worker = (ParWorker*)self;
        _nextSlot = (d + (u32)1) % (u32)PAR_VK_DEPTH;
        _inFlight = _inFlight + (u32)1;
        return true;
        }

    ParTile* complete(u32 d)
        {
        ParTile* t = _slotTile[d];
        ParLayout* l = _l;
        u8* obj = _proto.objBytes();
        i64 sat = _upMax;   // a discrete card's downloads sit after its uploads in the slot's staging
        u32 b = (u32)1;
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            if (l.bufIn[i] == (i64)0)
                {
                i64 count = l.bufLen[i] / l.bufElem[i];
                i64 e0 = ParTiles.sliceLo(l.bufFpK[i], l.bufFpLo[i], t.lo, count);
                i64 e1 = ParTiles.sliceHi(l.bufFpK[i], l.bufFpHi[i], t.hi, count);
                i64 bytes = (e1 - e0) * l.bufElem[i];
                // An imported `simd:` block was written in place: nothing comes back.
                if (bytes > (i64)0 && !(!gVkDiscrete && (pointer)_hmap[b] == *(pointer*)(obj + l.bufOff[i])))
                    {
                    pointer from = gVkDiscrete ? (pointer)(_smap[d] + sat) : (pointer)(_hmap[b] + e0 * l.bufElem[i]);
                    memcpy((pointer)(*(u8**)(obj + l.bufOff[i]) + e0 * l.bufElem[i]), from, (u64)bytes);
                    if (gVkDiscrete) sat = sat + bytes;
                    }
                }
            b = b + (u32)1;
            }
        for (u32 i = (u32)0; i < l.nglob; i = i + (u32)1)
            {
            if (l.globIn[i] == (i64)0)
                {
                i64 count = l.globLen[i] / l.globElem[i];
                i64 e0 = ParTiles.sliceLo(l.globFpK[i], l.globFpLo[i], t.lo, count);
                i64 e1 = ParTiles.sliceHi(l.globFpK[i], l.globFpHi[i], t.hi, count);
                i64 bytes = (e1 - e0) * l.globElem[i];
                // An imported global was written in place: nothing comes back.
                if (bytes > (i64)0 && !(!gVkDiscrete && (pointer)_hmap[b] == l.globPtr[i]))
                    {
                    pointer from = gVkDiscrete ? (pointer)(_smap[d] + sat) : (pointer)(_hmap[b] + e0 * l.globElem[i]);
                    memcpy((pointer)((u8*)l.globPtr[i] + e0 * l.globElem[i]), from, (u64)bytes);
                    if (gVkDiscrete) sat = sat + bytes;
                    }
                }
            b = b + (u32)1;
            }
        if (l.nred > (u32)0)
            {
            l.maxThreads = ParVulkan.maxThreads(_slot);
            l.plan(t.lo, t.hi);
            u8* parts[16];
            for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                parts[r] = _rhmap[d * (u32)16 + r];
            if (_proto.rawPartials())
                {
                t.raw = Data.withLength((u32)0);
                for (u32 r = (u32)0; r < l.nred; r = r + (u32)1)
                    t.raw.appendBytes(parts[r], (u32)((l.tree != (i64)0 ? l.nparts : l.nback) * l.redStride[r]));
                }
            else if (l.tree != (i64)0)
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
        _oldest = (d + (u32)1) % (u32)PAR_VK_DEPTH;
        _inFlight = _inFlight - (u32)1;
        return t;
        }

    ParTile* poll(void)
        {
        if (_inFlight == (u32)0 || gVk_fenceStatus == (vkGetFenceStatus_t*)0)
            return (ParTile*)0;
        u32 d = _oldest;
        i32 rc = ParVulkan.fenceResult(gVk_fenceStatus(gVkDev, _fence[d]));
        if (rc < (i32)0)
            {
            abandon();
            return (ParTile*)0;
            }
        if (rc != (i32)0)
            return (ParTile*)0;   // VK_NOT_READY
        return complete(d);
        }

    bool waits(void)
        {
        return true;
        }
    bool waitFor(ParTile* t)
        {
        for (u32 d = (u32)0; d < (u32)PAR_VK_DEPTH; d = d + (u32)1)
            if (_slotTile[d] == t)
                {
                // On a lost device the wait answers at once; poll hands the
                // tile back.
                if (!ParVulkan.lost())
                    ParVulkan.fenceResult(gVk_wait(gVkDev, (u32)1, &_fence[d], (u32)1, (u64)0xFFFFFFFFFFFFFFFF));
                return true;
                }
        return false;
        }

    void drain(void)
        {
        while (_inFlight > (u32)0)
            {
            u32 d = _oldest;
            if (ParVulkan.fenceResult(gVk_wait(gVkDev, (u32)1, &_fence[d], (u32)1, (u64)0xFFFFFFFFFFFFFFFF)) != (i32)0)
                {
                abandon();
                return;
                }
            complete(d);
            }
        }

    // The device is lost: the tiles in flight will never finish, and their
    // fences never signal. They go back to the queue (lost()) for another
    // worker, each marked dirty when the GPU may have written part of it
    // into the program's own arrays.
    void abandon(void)
        {
        bool inPlace = writesInPlace();
        if (_lostTiles == (Array*)0)
            _lostTiles = new Array();
        for (u32 k = (u32)0; k < _inFlight; k = k + (u32)1)
            {
            u32 d = (_oldest + k) % (u32)PAR_VK_DEPTH;
            ParTile* t = _slotTile[d];
            if (t != (ParTile*)0)
                {
                t.dirty = inPlace;
                _lostTiles.add((Object*)t);
                }
            _slotTile[d] = (ParTile*)0;
            }
        _inFlight = (u32)0;
        }

    // Whether this run's kernel writes an array it binds in place (an
    // imported `simd:` block or global): an integrated GPU's writes land in
    // the program's memory as they happen.
    bool writesInPlace(void)
        {
        if (gVkDiscrete || _proto == (ParChunk*)0 || _l == (ParLayout*)0)
            return false;
        u8* obj = _proto.objBytes();
        for (u32 i = (u32)0; i < _l.nbuf; i = i + (u32)1)
            if (_l.bufIn[i] == (i64)0 && _hhost[(u32)1 + i] != (pointer)0
                && _hhost[(u32)1 + i] == *(pointer*)(obj + _l.bufOff[i]))
                return true;
        for (u32 i = (u32)0; i < _l.nglob; i = i + (u32)1)
            if (_l.globIn[i] == (i64)0 && _hhost[(u32)1 + _l.nbuf + i] != (pointer)0
                && _hhost[(u32)1 + _l.nbuf + i] == _l.globPtr[i])
                return true;
        return false;
        }

    Array* lost(void)
        {
        Array* a = _lostTiles;
        _lostTiles = (Array*)0;
        return a;
        }
    bool dead(void)
        {
        return ParVulkan.lost();
        }
    bool ready(i64 now)
        {
        return !ParVulkan.lost();
        }
    }

// The once hook an imported block's header carries (ParDevice.onFree),
// called before the block's pages are freed: no import of them may be left.
// A deferred Vulkan run (#1417): what it wrote and where it was left, for
// ParVulkan.finishFrame at the drain.
class ParVulkanDeferred : ParDeferred
    {
    i32 frame;
    u32* flag;
    ParLayout* l;
    ParChunk* proto;
    i32 slot;
    i64 submitted;
    pointer outHost[48];
    u8* outMap[48];
    i64 outLen[48];
    u32 nout;
    bool parked;     // its written arrays parked (else waited for at once)

    void addOut(pointer h, u8* m, i64 len)
        {
        if (nout >= (u32)48)
            return;
        outHost[nout] = h;
        outMap[nout] = m;
        outLen[nout] = len;
        nout = nout + (u32)1;
        }

    void finish(void)
        {
        ParVulkan.finishFrame(self);
        }
    }

void parVulkanFreed(pointer payload)
    {
    ParVulkan.freed(payload);
    for (u32 k = (u32)0; k < (u32)PAR_VK_WORKERS; k = k + (u32)1)
        if (gParVkWorker[k] != (pointer)0)
            ((ParVulkanWorker*)gParVkWorker[k]).forget(payload);
    }

// Vulkan's slots as a ParResidentOwner (#1444): a resident block comes back
// through the slot's staging, and the slot's copy is then current.
class ParVulkanResident : ParResidentOwner
    {
    bool fetchBack(u32 slot, pointer host, i64 bytes)
        {
        return ParVulkan.fetchSlot(slot, host, bytes);
        }
    void fetchedBack(u32 slot, pointer host)
        {
        if (slot < (u32)49)
            {
            gParVkUpHost[slot] = host;
            gParVkUpLen[slot] = gParVkFetchLen;
            gParVkUpGen[slot] = ParDevice.generation(host);
            }
        }
    }

// A block kept on the device is going (#1444): its entry and the slot's
// record of it go, with nothing copied back.
void parVulkanResFreed(pointer payload)
    {
    ParDevice.dropResident(payload);
    for (u32 i = (u32)0; i < (u32)49; i = i + (u32)1)
        if (gParVkUpHost[i] == payload)
            {
            gParVkUpHost[i] = (pointer)0;
            gParVkUpLen[i] = (i64)0;
            }
    }
