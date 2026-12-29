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

// SystemState.xc — the machine's state: how long the user has been idle,
// where the power comes from, how hot the machine is, and the GPUs par can
// use (#2113, #2109).
//
//     #import "SystemState.xc"
//
//     i64 s = SystemState.idleSeconds();        // seconds since the last user input; -1 unknown
//     PowerState* p = SystemState.power();      // a fresh reading each call
//     i32 t = SystemState.thermal();            // one of ThermalState's values
//     Array* g = SystemState.gpus();            // GPUInfo: each GPU par can use
//
//     NotificationCenter.shared().addObserver(self, &self.stateChanged,
//                                             String.withCString(SYSTEM_STATE_DID_CHANGE), (Object*)0);
//     SystemState.start();                      // samples every 2 s; posts once at start
//
// A program that does background work only when the machine is free asks
// idleSeconds(), power() and thermal(); a UI that opens a cover after idle
// time observes the notification and asks idleSeconds().  Every call works
// from any thread, with no window server and no display; start()/stop() are
// for a process running a RunLoop, which delivers the notification on its
// main loop.
//
// Where the platform cannot say, the API says so: -1 for idle time,
// PowerState.known false, ThermalState.unknown(), an empty GPU list.  It
// never guesses.  The API exists on every target; those with no support
// compile and return the unknown answers.
//
// Sources:
// - macOS: idle from CoreGraphics' CGEventSourceSecondsSinceLastEventType
//   (the combined session's input; a GUI session), else the IOKit HID
//   system's HIDIdleTime (a daemon with no window server; no extra rights);
//   power from IOKit's IOPowerSources (works without a GUI session; a
//   desktop is mains with no battery); thermal from NSProcessInfo's
//   thermalState (10.10.3+) and its
//   NSProcessInfoThermalStateDidChangeNotification.  All through
//   dlopen/dlsym, so a program that does not call SystemState links to
//   nothing new.
// - Windows: idle from GetLastInputInfo and GetTickCount (its 49.7-day wrap
//   cancels in the unsigned difference); a session-0 service cannot see the
//   user's input and gets -1.  Power from GetSystemPowerStatus, in any
//   session.  No public API reports thermal pressure: unknown.
// - Linux: idle over the session bus (DBUS_SESSION_BUS_ADDRESS: a systemd
//   user service has it, and it needs no display) with a minimal D-Bus
//   client on Socket.xc: org.gnome.Mutter.IdleMonitor.GetIdletime
//   (milliseconds), then the freedesktop Screen Saver service's
//   GetSessionIdleTime (seconds; KDE, Xfce, Cinnamon, MATE).  Failing
//   both, and with DISPLAY set, the XScreenSaver extension's idle time
//   (libX11 + libXss through dlopen, so libXss is not linked).  Otherwise
//   -1.  Power from /sys/class/power_supply (mains online, batteries'
//   capacity, status and energy or charge for the time left).  Thermal
//   from the thermal zones' temperatures against their trip points: at
//   the critical trip critical; at or above the highest passive or active
//   trip serious; within 10 degrees below that trip fair; below it
//   nominal.  No trip points, no zones: unknown.
// - Everywhere else (wasm32, iOS, Android, xtos, 6502, m68k): unknown.  A
//   toolkit or a program on such a platform can supply the values with
//   setSource and report.
//
// GPUs: SystemState.gpus() is Par.gpuInfo, par's own worker set: the GPUs
// a par block could run on, named as Par.ranOn names them ("cuda:<name>",
// "vulkan:<name>…", "metal:<name>", "remote:<name>"), with the memory each
// runtime reports for tiling: CUDA each card's cuMemGetInfo_v2; Vulkan the
// device-local heaps' total and VK_EXT_memory_budget's budget less usage
// (0 free without the extension); Metal the recommended working-set size
// and what is left of it (on Apple silicon a budget of unified memory, not
// physical VRAM); remote what its daemon reported.  The first call opens
// the GPU set (hundreds of milliseconds, as the first par block does); a
// program forced to the CPU (XC_PAR_WORKERS=cpu, --par-devices=cpu) or a
// target without GPU runtimes has none.

#import "Foundation.xc"
#import "Par.xc"
#if !(ARCH_6502 || ARCH_m68k || OS_xtos)
#import "RunLoop.xc"
#import "NotificationCenter.xc"
#endif
#if OS_linux
#import "Files.xc"
#import "Directory.xc"
#import "Socket.xc"
#endif

// The notification posted on the main RunLoop when the power, the thermal
// state or the GPU list changes, or the idle time falls (the user was active).
#define SYSTEM_STATE_DID_CHANGE "SystemStateDidChange"

// Where the power comes from and how much is left: the reading SystemState.power()
// returns. A fresh object each call.
class PowerState : Object
    {
    bool known;        // false: the platform cannot say here
    bool onMains;      // true: mains power; false: on battery
    bool hasBattery;   // false on a desktop with no battery
    bool charging;
    i32 percent;       // 0..100, -1 unknown
    i64 secondsLeft;   // until empty, or full when charging; -1 unknown
    }

// The thermal pressure levels, as i32 values (ascending severity): what
// SystemState.thermal() returns.
class ThermalState
    {
    static i32 unknown(void)  { return (i32)-1; }
    static i32 nominal(void)  { return (i32)0; }
    static i32 fair(void)     { return (i32)1; }
    static i32 serious(void)  { return (i32)2; }
    static i32 critical(void) { return (i32)3; }

    // The level's name: "unknown", "nominal", "fair", "serious" or "critical".
    static String* name(i32 state)
        {
        if (state == (i32)0)
            return String.withCString((u8*)"nominal");
        if (state == (i32)1)
            return String.withCString((u8*)"fair");
        if (state == (i32)2)
            return String.withCString((u8*)"serious");
        if (state == (i32)3)
            return String.withCString((u8*)"critical");
        return String.withCString((u8*)"unknown");
        }
    }

// The monitor's sample, from the platform or a source: defined below.
void _sysstate_tick(void);

// ── macOS: CoreGraphics, IOKit, Foundation ───────────────────────────────────
#if OS_macos
pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);

typedef f64 _SysCGIdle_t(u32 state, u32 kind);
typedef pointer _SysCFStr_t(pointer alloc, u8* cstr, u32 enc);
typedef pointer _SysCFGet_t(pointer dict, pointer key);
typedef void _SysCFRel_t(pointer obj);
typedef i32 _SysCFCStr_t(pointer s, u8* buf, i64 size, u32 enc);
typedef i32 _SysCFNum_t(pointer num, i32 kind, pointer out);
typedef i32 _SysCFBool_t(pointer b);
typedef i64 _SysCFCount_t(pointer arr);
typedef pointer _SysCFAt_t(pointer arr, i64 idx);
typedef u64 _SysCFType_t(pointer obj);
typedef u64 _SysCFType0_t(void);
typedef pointer _SysIOPSInfo_t(void);
typedef pointer _SysIOPSList_t(pointer blob);
typedef pointer _SysIOPSDesc_t(pointer blob, pointer ps);
typedef f64 _SysIOPSLeft_t(void);
typedef pointer _SysIOSMatch_t(u8* name);
typedef u32 _SysIOSGet_t(u32 port, pointer matching);
typedef pointer _SysIOReg_t(u32 entry, pointer key, pointer alloc, u32 opts);
typedef i32 _SysIORelease_t(u32 obj);
typedef pointer _SysObjcName_t(u8* name);
typedef pointer _SysMsg0_t(pointer obj, pointer sel);
typedef i64 _SysMsgI_t(pointer obj, pointer sel);
typedef u8 _SysMsgBoolP_t(pointer obj, pointer sel, pointer arg);
typedef pointer _SysMsgAdd_t(pointer obj, pointer sel, pointer name, pointer sender, pointer queue, pointer blk);
typedef void _SysMsgRemove_t(pointer obj, pointer sel, pointer token);
typedef pointer _SysPoolPush_t(void);
typedef void _SysPoolPop_t(pointer pool);

pointer _sysstate_cfLib;
pointer _sysstate_fndLib;
i32 _sysstate_macLoaded;
_SysCGIdle_t* _sysstate_cgIdle;
_SysCFStr_t* _sysstate_cfStr;
_SysCFGet_t* _sysstate_cfGet;
_SysCFRel_t* _sysstate_cfRel;
_SysCFCStr_t* _sysstate_cfCStr;
_SysCFNum_t* _sysstate_cfNum;
_SysCFBool_t* _sysstate_cfBool;
_SysCFCount_t* _sysstate_cfCount;
_SysCFAt_t* _sysstate_cfAt;
_SysCFType_t* _sysstate_cfType;
_SysCFType0_t* _sysstate_cfStrType;
_SysCFType0_t* _sysstate_cfNumType;
_SysCFType0_t* _sysstate_cfBoolType;
_SysIOPSInfo_t* _sysstate_iopsInfo;
_SysIOPSList_t* _sysstate_iopsList;
_SysIOPSDesc_t* _sysstate_iopsDesc;
_SysIOPSLeft_t* _sysstate_iopsLeft;
_SysIOSMatch_t* _sysstate_iosMatch;
_SysIOSGet_t* _sysstate_iosGet;
_SysIOReg_t* _sysstate_ioReg;
_SysIORelease_t* _sysstate_ioRel;
pointer _sysstate_objcSend;
_SysObjcName_t* _sysstate_objcClass;
_SysObjcName_t* _sysstate_objcSel;
_SysPoolPush_t* _sysstate_poolPush;
_SysPoolPop_t* _sysstate_poolPop;

// Load the frameworks once (a second thread racing the first loads the same
// pointers; every reader checks the one it uses). Nothing is linked: a
// program that does not call SystemState does not load them.
bool _sysstate_macLoad(void)
    {
    if (_sysstate_macLoaded != (i32)0)
        return true;
    pointer cf = dlopen((u8*)"/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", (i32)2);
    pointer iok = dlopen((u8*)"/System/Library/Frameworks/IOKit.framework/IOKit", (i32)2);
    pointer cg = dlopen((u8*)"/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", (i32)2);
    pointer fnd = dlopen((u8*)"/System/Library/Frameworks/Foundation.framework/Foundation", (i32)2);
    pointer objc = dlopen((u8*)"/usr/lib/libobjc.A.dylib", (i32)2);
    _sysstate_cfLib = cf;
    _sysstate_fndLib = fnd;
    if (cf != (pointer)0)
        {
        _sysstate_cfStr = (_SysCFStr_t*)dlsym(cf, (u8*)"CFStringCreateWithCString");
        _sysstate_cfGet = (_SysCFGet_t*)dlsym(cf, (u8*)"CFDictionaryGetValue");
        _sysstate_cfRel = (_SysCFRel_t*)dlsym(cf, (u8*)"CFRelease");
        _sysstate_cfCStr = (_SysCFCStr_t*)dlsym(cf, (u8*)"CFStringGetCString");
        _sysstate_cfNum = (_SysCFNum_t*)dlsym(cf, (u8*)"CFNumberGetValue");
        _sysstate_cfBool = (_SysCFBool_t*)dlsym(cf, (u8*)"CFBooleanGetValue");
        _sysstate_cfCount = (_SysCFCount_t*)dlsym(cf, (u8*)"CFArrayGetCount");
        _sysstate_cfAt = (_SysCFAt_t*)dlsym(cf, (u8*)"CFArrayGetValueAtIndex");
        _sysstate_cfType = (_SysCFType_t*)dlsym(cf, (u8*)"CFGetTypeID");
        _sysstate_cfStrType = (_SysCFType0_t*)dlsym(cf, (u8*)"CFStringGetTypeID");
        _sysstate_cfNumType = (_SysCFType0_t*)dlsym(cf, (u8*)"CFNumberGetTypeID");
        _sysstate_cfBoolType = (_SysCFType0_t*)dlsym(cf, (u8*)"CFBooleanGetTypeID");
        }
    if (iok != (pointer)0)
        {
        _sysstate_iopsInfo = (_SysIOPSInfo_t*)dlsym(iok, (u8*)"IOPSCopyPowerSourcesInfo");
        _sysstate_iopsList = (_SysIOPSList_t*)dlsym(iok, (u8*)"IOPSCopyPowerSourcesList");
        _sysstate_iopsDesc = (_SysIOPSDesc_t*)dlsym(iok, (u8*)"IOPSGetPowerSourceDescription");
        _sysstate_iopsLeft = (_SysIOPSLeft_t*)dlsym(iok, (u8*)"IOPSGetTimeRemainingEstimate");
        _sysstate_iosMatch = (_SysIOSMatch_t*)dlsym(iok, (u8*)"IOServiceMatching");
        _sysstate_iosGet = (_SysIOSGet_t*)dlsym(iok, (u8*)"IOServiceGetMatchingService");
        _sysstate_ioReg = (_SysIOReg_t*)dlsym(iok, (u8*)"IORegistryEntryCreateCFProperty");
        _sysstate_ioRel = (_SysIORelease_t*)dlsym(iok, (u8*)"IOObjectRelease");
        }
    if (cg != (pointer)0)
        _sysstate_cgIdle = (_SysCGIdle_t*)dlsym(cg, (u8*)"CGEventSourceSecondsSinceLastEventType");
    if (objc != (pointer)0)
        {
        _sysstate_objcClass = (_SysObjcName_t*)dlsym(objc, (u8*)"objc_getClass");
        _sysstate_objcSel = (_SysObjcName_t*)dlsym(objc, (u8*)"sel_registerName");
        _sysstate_objcSend = dlsym(objc, (u8*)"objc_msgSend");
        _sysstate_poolPush = (_SysPoolPush_t*)dlsym(objc, (u8*)"objc_autoreleasePoolPush");
        _sysstate_poolPop = (_SysPoolPop_t*)dlsym(objc, (u8*)"objc_autoreleasePoolPop");
        }
    _sysstate_macLoaded = (i32)1;
    return true;
    }

// Whether a CF value is a string equal to c.
bool _sysstate_cfIs(pointer v, u8* c)
    {
    if (v == (pointer)0 || _sysstate_cfType == (_SysCFType_t*)0 || _sysstate_cfStrType == (_SysCFType0_t*)0
        || _sysstate_cfCStr == (_SysCFCStr_t*)0)
        return false;
    if (_sysstate_cfType(v) != _sysstate_cfStrType())
        return false;
    u8[64] buf;
    if (_sysstate_cfCStr(v, &buf[0], (i64)64, (u32)$08000100) == (i32)0) // UTF-8
        return false;
    u8* p = &buf[0];
    u32 i = (u32)0;
    while (c[i] != (u8)0)
        {
        if (p[i] != c[i])
            return false;
        i = i + (u32)1;
        }
    return p[i] == (u8)0;
    }

// Whether a CF value is a boolean, and one that is true.
bool _sysstate_cfIsBool(pointer v)
    {
    if (v == (pointer)0 || _sysstate_cfBool == (_SysCFBool_t*)0)
        return false;
    if (_sysstate_cfType != (_SysCFType_t*)0 && _sysstate_cfBoolType != (_SysCFType0_t*)0
        && _sysstate_cfType(v) != _sysstate_cfBoolType())
        return false;
    return _sysstate_cfBool(v) != (i32)0;
    }

i64 _sysstate_idle(void)
    {
    _sysstate_macLoad();
    // The combined session's input, in a GUI session.
    if (_sysstate_cgIdle != (_SysCGIdle_t*)0)
        {
        f64 s = _sysstate_cgIdle((u32)0, (u32)0xFFFFFFFF); // kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType
        if (s == s && s >= (f64)0 && s < (f64)1000000000000)
            return (i64)s;
        }
    // A daemon with no window server: the HID system's idle time, in
    // nanoseconds, which needs no extra rights.
    if (_sysstate_iosMatch != (_SysIOSMatch_t*)0 && _sysstate_iosGet != (_SysIOSGet_t*)0 && _sysstate_ioReg != (_SysIOReg_t*)0
        && _sysstate_ioRel != (_SysIORelease_t*)0 && _sysstate_cfStr != (_SysCFStr_t*)0 && _sysstate_cfNum != (_SysCFNum_t*)0
        && _sysstate_cfRel != (_SysCFRel_t*)0)
        {
        pointer matching = _sysstate_iosMatch((u8*)"IOHIDSystem");
        if (matching != (pointer)0)
            {
            u32 entry = _sysstate_iosGet((u32)0, matching); // kIOMainPortDefault; consumes matching
            if (entry != (u32)0)
                {
                pointer key = _sysstate_cfStr((pointer)0, (u8*)"HIDIdleTime", (u32)$08000100);
                pointer val = key != (pointer)0 ? _sysstate_ioReg(entry, key, (pointer)0, (u32)0) : (pointer)0;
                if (key != (pointer)0)
                    _sysstate_cfRel(key);
                _sysstate_ioRel(entry);
                i64 ns = (i64)0;
                bool ok = false;
                if (val != (pointer)0)
                    {
                    bool isNum = _sysstate_cfType == (_SysCFType_t*)0 || _sysstate_cfNumType == (_SysCFType0_t*)0
                                 || _sysstate_cfType(val) == _sysstate_cfNumType();
                    ok = isNum && _sysstate_cfNum(val, (i32)4, (pointer)&ns) != (i32)0; // kCFNumberSInt64Type
                    _sysstate_cfRel(val);
                    }
                if (ok && ns >= (i64)0)
                    return ns / (i64)1000000000;
                }
            }
        }
    return (i64)-1;
    }

PowerState* _sysstate_power(void)
    {
    PowerState* p = new PowerState();
    p.known = false;
    p.onMains = true;
    p.hasBattery = false;
    p.charging = false;
    p.percent = (i32)-1;
    p.secondsLeft = (i64)-1;
    _sysstate_macLoad();
    if (_sysstate_iopsInfo == (_SysIOPSInfo_t*)0 || _sysstate_iopsList == (_SysIOPSList_t*)0 || _sysstate_iopsDesc == (_SysIOPSDesc_t*)0
        || _sysstate_cfStr == (_SysCFStr_t*)0 || _sysstate_cfGet == (_SysCFGet_t*)0 || _sysstate_cfRel == (_SysCFRel_t*)0
        || _sysstate_cfCStr == (_SysCFCStr_t*)0 || _sysstate_cfNum == (_SysCFNum_t*)0 || _sysstate_cfCount == (_SysCFCount_t*)0
        || _sysstate_cfAt == (_SysCFAt_t*)0)
        return p;
    pointer blob = _sysstate_iopsInfo();
    if (blob == (pointer)0)
        return p;
    p.known = true;
    p.onMains = true;
    pointer stateKey = _sysstate_cfStr((pointer)0, (u8*)"Power Source State", (u32)$08000100);
    pointer typeKey = _sysstate_cfStr((pointer)0, (u8*)"Type", (u32)$08000100);
    pointer chargeKey = _sysstate_cfStr((pointer)0, (u8*)"Is Charging", (u32)$08000100);
    pointer curKey = _sysstate_cfStr((pointer)0, (u8*)"Current Capacity", (u32)$08000100);
    pointer maxKey = _sysstate_cfStr((pointer)0, (u8*)"Max Capacity", (u32)$08000100);
    pointer presKey = _sysstate_cfStr((pointer)0, (u8*)"Is Present", (u32)$08000100);
    pointer list = _sysstate_iopsList(blob);
    bool battSeen = false;
    bool battInternal = false;
    if (list != (pointer)0)
        {
        i64 n = _sysstate_cfCount(list);
        for (i64 i = (i64)0; i < n; i = i + (i64)1)
            {
            pointer ps = _sysstate_cfAt(list, i);
            if (ps == (pointer)0)
                continue;
            pointer d = _sysstate_iopsDesc(blob, ps);
            if (d == (pointer)0)
                continue;
            pointer pres = _sysstate_cfGet(d, presKey);
            if (pres != (pointer)0 && _sysstate_cfBool != (_SysCFBool_t*)0 && !_sysstate_cfIsBool(pres))
                continue;
            if (_sysstate_cfIs(_sysstate_cfGet(d, stateKey), (u8*)"Battery Power"))
                p.onMains = false;
            pointer tyv = _sysstate_cfGet(d, typeKey);
            bool internal = _sysstate_cfIs(tyv, (u8*)"InternalBattery");
            bool ups = _sysstate_cfIs(tyv, (u8*)"UPS");
            if ((internal || ups) && (!battSeen || (internal && !battInternal)))
                {
                battSeen = true;
                battInternal = internal;
                p.hasBattery = true;
                p.charging = _sysstate_cfIsBool(_sysstate_cfGet(d, chargeKey));
                i64 cur = (i64)-1;
                i64 mx = (i64)-1;
                pointer cv = _sysstate_cfGet(d, curKey);
                pointer mv = _sysstate_cfGet(d, maxKey);
                bool okc = cv != (pointer)0 && _sysstate_cfNum(cv, (i32)4, (pointer)&cur) != (i32)0;
                bool okm = mv != (pointer)0 && _sysstate_cfNum(mv, (i32)4, (pointer)&mx) != (i32)0;
                if (okc && okm && mx > (i64)0 && cur >= (i64)0)
                    {
                    i64 pct = cur * (i64)100 / mx;
                    if (pct < (i64)0)
                        pct = (i64)0;
                    if (pct > (i64)100)
                        pct = (i64)100;
                    p.percent = (i32)pct;
                    }
                }
            }
        }
    if (_sysstate_iopsLeft != (_SysIOPSLeft_t*)0)
        {
        f64 left = _sysstate_iopsLeft(); // -1 unknown, -2 unlimited (mains, no battery)
        if (left >= (f64)0 && left < (f64)1000000000000)
            p.secondsLeft = (i64)left;
        }
    if (stateKey != (pointer)0) _sysstate_cfRel(stateKey);
    if (typeKey != (pointer)0) _sysstate_cfRel(typeKey);
    if (chargeKey != (pointer)0) _sysstate_cfRel(chargeKey);
    if (curKey != (pointer)0) _sysstate_cfRel(curKey);
    if (maxKey != (pointer)0) _sysstate_cfRel(maxKey);
    if (presKey != (pointer)0) _sysstate_cfRel(presKey);
    _sysstate_cfRel(blob);
    return p;
    }

i32 _sysstate_thermal(void)
    {
    _sysstate_macLoad();
    if (_sysstate_objcClass == (_SysObjcName_t*)0 || _sysstate_objcSel == (_SysObjcName_t*)0 || _sysstate_objcSend == (pointer)0)
        return (i32)-1;
    pointer cls = _sysstate_objcClass((u8*)"NSProcessInfo");
    if (cls == (pointer)0)
        return (i32)-1;
    pointer piSel = _sysstate_objcSel((u8*)"processInfo");
    pointer tsel = _sysstate_objcSel((u8*)"thermalState");
    pointer rsel = _sysstate_objcSel((u8*)"respondsToSelector:");
    if (piSel == (pointer)0 || tsel == (pointer)0)
        return (i32)-1;
    bool havePool = _sysstate_poolPush != (_SysPoolPush_t*)0 && _sysstate_poolPop != (_SysPoolPop_t*)0;
    pointer pool = havePool ? _sysstate_poolPush() : (pointer)0;
    pointer info = ((_SysMsg0_t*)_sysstate_objcSend)(cls, piSel);
    i32 out = (i32)-1;
    if (info != (pointer)0
        && (rsel == (pointer)0 || ((_SysMsgBoolP_t*)_sysstate_objcSend)(info, rsel, tsel) != (u8)0))
        {
        i64 st = ((_SysMsgI_t*)_sysstate_objcSend)(info, tsel);
        if (st >= (i64)0 && st <= (i64)3)
            out = (i32)st;
        }
    if (havePool)
        _sysstate_poolPop(pool);
    return out;
    }

// The thermal-state notification: sample now, on the main loop.
void _sysstate_thermalNotified(pointer blk, pointer note)
    {
    RunLoop.main().post(block void(void) { _sysstate_tick(); });
    }

struct _SysStateBlockDesc
    {
    u64 reserved;
    u64 size;
    }
struct _SysStateBlock
    {
    pointer isa;
    i32 flags;
    i32 reserved;
    pointer invoke;
    pointer desc;
    }
_SysStateBlock _sysstate_obsBlock;
_SysStateBlockDesc _sysstate_obsDesc;
pointer _sysstate_obsToken;
pointer _sysstate_noteCenter;

void _sysstate_platform_start(void)
    {
    _sysstate_macLoad();
    if (_sysstate_obsToken != (pointer)0 || _sysstate_fndLib == (pointer)0)
        return;
    if (_sysstate_objcClass == (_SysObjcName_t*)0 || _sysstate_objcSel == (_SysObjcName_t*)0 || _sysstate_objcSend == (pointer)0)
        return;
    pointer nameVar = dlsym(_sysstate_fndLib, (u8*)"NSProcessInfoThermalStateDidChangeNotification");
    if (nameVar == (pointer)0)
        return;
    pointer name = *(pointer*)nameVar;
    if (name == (pointer)0)
        return;
    if (_sysstate_obsBlock.isa == (pointer)0)
        {
        _sysstate_obsBlock.isa = dlsym((pointer)((i64)0 - (i64)2), (u8*)"_NSConcreteGlobalBlock"); // RTLD_DEFAULT
        if (_sysstate_obsBlock.isa == (pointer)0)
            return;
        _sysstate_obsBlock.flags = (i32)$10000000; // BLOCK_IS_GLOBAL
        _sysstate_obsBlock.invoke = (pointer)&_sysstate_thermalNotified;
        _sysstate_obsDesc.reserved = (u64)0;
        _sysstate_obsDesc.size = (u64)32;
        _sysstate_obsBlock.desc = (pointer)&_sysstate_obsDesc;
        }
    bool havePool = _sysstate_poolPush != (_SysPoolPush_t*)0 && _sysstate_poolPop != (_SysPoolPop_t*)0;
    pointer pool = havePool ? _sysstate_poolPush() : (pointer)0;
    pointer nc = _sysstate_objcClass((u8*)"NSNotificationCenter");
    pointer center = nc != (pointer)0
                     ? ((_SysMsg0_t*)_sysstate_objcSend)(nc, _sysstate_objcSel((u8*)"defaultCenter")) : (pointer)0;
    if (center != (pointer)0)
        {
        pointer token = ((_SysMsgAdd_t*)_sysstate_objcSend)(center,
            _sysstate_objcSel((u8*)"addObserverForName:object:queue:usingBlock:"), name, (pointer)0, (pointer)0,
            (pointer)&_sysstate_obsBlock);
        if (token != (pointer)0)
            {
            // The centre keeps it; retain before the pool goes so a token it
            // does not is not freed under us.
            ((_SysMsg0_t*)_sysstate_objcSend)(token, _sysstate_objcSel((u8*)"retain"));
            _sysstate_obsToken = token;
            _sysstate_noteCenter = center;
            }
        }
    if (havePool)
        _sysstate_poolPop(pool);
    }

void _sysstate_platform_stop(void)
    {
    if (_sysstate_obsToken != (pointer)0 && _sysstate_noteCenter != (pointer)0 && _sysstate_objcSend != (pointer)0)
        {
        ((_SysMsgRemove_t*)_sysstate_objcSend)(_sysstate_noteCenter, _sysstate_objcSel((u8*)"removeObserver:"), _sysstate_obsToken);
        _sysstate_obsToken = (pointer)0;
        }
    }

// ── Windows: GetLastInputInfo, GetSystemPowerStatus ──────────────────────────
#elif OS_windows
struct _SysLastInput
    {
    u32 cbSize;
    u32 dwTime;
    }
struct _SysPowerStatus
    {
    u8 acLine;
    u8 batteryFlag;
    u8 batteryPercent;
    u8 systemStatus;
    u32 batteryLifeTime;
    u32 batteryFullLifeTime;
    }
i32 GetLastInputInfo(pointer plii);
u32 GetTickCount(void);
u32 GetCurrentProcessId(void);
i32 ProcessIdToSessionId(u32 pid, u32* session);
i32 GetSystemPowerStatus(pointer status);

i64 _sysstate_idle(void)
    {
    // A service in session 0 has no user input to see; say unknown.
    u32 sid = (u32)0;
    if (ProcessIdToSessionId(GetCurrentProcessId(), &sid) != (i32)0 && sid == (u32)0)
        return (i64)-1;
    _SysLastInput li;
    li.cbSize = (u32)8;
    li.dwTime = (u32)0;
    if (GetLastInputInfo((pointer)&li) == (i32)0)
        return (i64)-1;
    // The tick wraps at 49.7 days; the unsigned difference is the elapsed
    // milliseconds either side of a wrap.
    u32 now = GetTickCount();
    u32 elapsed = now - li.dwTime;
    return (i64)(elapsed / (u32)1000);
    }

PowerState* _sysstate_power(void)
    {
    PowerState* p = new PowerState();
    p.known = false;
    p.onMains = true;
    p.hasBattery = false;
    p.charging = false;
    p.percent = (i32)-1;
    p.secondsLeft = (i64)-1;
    _SysPowerStatus s;
    s.acLine = (u8)0;
    s.batteryFlag = (u8)0;
    s.batteryPercent = (u8)0;
    s.systemStatus = (u8)0;
    s.batteryLifeTime = (u32)0;
    s.batteryFullLifeTime = (u32)0;
    if (GetSystemPowerStatus((pointer)&s) == (i32)0)
        return p;
    if (s.acLine == (u8)255) // unknown
        return p;
    p.known = true;
    p.onMains = s.acLine == (u8)1;
    p.hasBattery = s.batteryFlag != (u8)255 && (s.batteryFlag & (u8)128) == (u8)0; // 128: no system battery
    p.charging = p.hasBattery && (s.batteryFlag & (u8)8) != (u8)0;
    if (s.batteryPercent <= (u8)100)
        p.percent = (i32)s.batteryPercent;
    if (p.hasBattery)
        {
        u32 left = p.charging ? s.batteryFullLifeTime : s.batteryLifeTime;
        if (left != (u32)0xFFFFFFFF && left != (u32)0)
            p.secondsLeft = (i64)left;
        }
    return p;
    }

i32 _sysstate_thermal(void)
    {
    return (i32)-1; // no public API reports thermal pressure
    }

// ── Linux: session bus D-Bus, XScreenSaver, sysfs ────────────────────────────
#elif OS_linux
pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);
i32 getuid(void);

String* _sysstate_sysReadAt(String* root, String* name, u8* file)
    {
    String* path = String.withFormat("%s/%s/%s", root.cString(), name.cString(), file);
    String* t = Files.readText(path);
    if (t == (String*)0)
        return (String*)0;
    return t.trimmed();
    }

// A decimal integer in a file, trimmed; *ok false when it is missing or not one.
i64 _sysstate_parseI64(String* s, bool* ok)
    {
    *ok = false;
    if (s == (String*)0)
        return (i64)0;
    String* t = s.trimmed();
    u32 n = t.byteLength();
    if (n == (u32)0)
        return (i64)0;
    u32 i = (u32)0;
    bool neg = false;
    if (t.byteAt((u32)0) == (u8)'-')
        {
        neg = true;
        i = (u32)1;
        }
    if (i >= n)
        return (i64)0;
    i64 v = (i64)0;
    while (i < n)
        {
        u8 c = t.byteAt(i);
        if (c < (u8)'0' || c > (u8)'9')
            return (i64)0;
        v = v * (i64)10 + (i64)(c - (u8)'0');
        i = i + (u32)1;
        }
    if (neg)
        v = (i64)0 - v;
    *ok = true;
    return v;
    }

i64 _sysstate_sysReadI64At(String* root, String* name, u8* file, bool* ok)
    {
    return _sysstate_parseI64(_sysstate_sysReadAt(root, name, file), ok);
    }

// ── Linux power: /sys/class/power_supply ──

PowerState* _sysstate_power(void)
    {
    PowerState* p = new PowerState();
    p.known = false;
    p.onMains = true;
    p.hasBattery = false;
    p.charging = false;
    p.percent = (i32)-1;
    p.secondsLeft = (i64)-1;
    String* root = String.withCString((u8*)"/sys/class/power_supply");
    Array* es = Directory.list(root);
    if (es == (Array*)0)
        return p;
    p.known = true;
    bool hasMains = false;
    bool mainsOnline = false;
    bool hasBatt = false;
    bool charging = false;
    bool discharging = false;
    i64 capNum = (i64)0;
    i64 capDen = (i64)0;
    i64 eNow = (i64)0;
    i64 eFull = (i64)0;
    i64 ePower = (i64)0;
    bool energy = false;
    i64 cNow = (i64)0;
    i64 cFull = (i64)0;
    i64 current = (i64)0;
    bool charge = false;
    for (u32 i = (u32)0; i < es.count(); i = i + (u32)1)
        {
        DirEntry* e = (DirEntry*)es.get(i);
        String* typ = _sysstate_sysReadAt(root, e.name, (u8*)"type");
        if (typ == (String*)0)
            continue;
        if (typ.equals(String.withCString((u8*)"Mains")))
            {
            hasMains = true;
            bool ok = false;
            i64 v = _sysstate_sysReadI64At(root, e.name, (u8*)"online", &ok);
            if (ok && v == (i64)1)
                mainsOnline = true;
            }
        else if (typ.equals(String.withCString((u8*)"Battery")))
            {
            hasBatt = true;
            String* st = _sysstate_sysReadAt(root, e.name, (u8*)"status");
            if (st != (String*)0)
                {
                if (st.equals(String.withCString((u8*)"Charging")))
                    charging = true;
                else if (st.equals(String.withCString((u8*)"Discharging")))
                    discharging = true;
                }
            bool oke = false;
            i64 en = _sysstate_sysReadI64At(root, e.name, (u8*)"energy_now", &oke);
            bool okef = false;
            i64 ef = _sysstate_sysReadI64At(root, e.name, (u8*)"energy_full", &okef);
            bool okpw = false;
            i64 pw = _sysstate_sysReadI64At(root, e.name, (u8*)"power_now", &okpw);
            bool okcu = false;
            i64 cu = _sysstate_sysReadI64At(root, e.name, (u8*)"current_now", &okcu);
            if (!okpw && okcu)
                {
                // No power_now: current (uA) times voltage (uV) is uW.
                bool okv = false;
                i64 vo = _sysstate_sysReadI64At(root, e.name, (u8*)"voltage_now", &okv);
                if (okv && vo > (i64)0)
                    {
                    pw = cu * vo / (i64)1000000;
                    if (pw < (i64)0)
                        pw = (i64)0 - pw;
                    okpw = true;
                    }
                }
            if (pw < (i64)0)
                pw = (i64)0 - pw;
            if (oke && okef && ef > (i64)0)
                {
                eNow = eNow + en;
                eFull = eFull + ef;
                energy = true;
                if (okpw && pw > (i64)0)
                    ePower = ePower + pw;
                }
            bool okcn = false;
            i64 cn = _sysstate_sysReadI64At(root, e.name, (u8*)"charge_now", &okcn);
            bool okcf = false;
            i64 cf = _sysstate_sysReadI64At(root, e.name, (u8*)"charge_full", &okcf);
            if (okcn && okcf && cf > (i64)0)
                {
                cNow = cNow + cn;
                cFull = cFull + cf;
                charge = true;
                if (okcu && cu > (i64)0)
                    current = current + cu;
                }
            // capacity, weighted by the battery's size when known, so several
            // batteries sum by capacity
            bool okcap = false;
            i64 cap = _sysstate_sysReadI64At(root, e.name, (u8*)"capacity", &okcap);
            i64 wt = (i64)1;
            if (okef && ef > (i64)0)
                wt = ef;
            else if (okcf && cf > (i64)0)
                wt = cf;
            if (okcap && cap >= (i64)0 && cap <= (i64)100)
                {
                capNum = capNum + cap * wt;
                capDen = capDen + wt;
                }
            else if (oke && okef && ef > (i64)0)
                {
                capNum = capNum + (en * (i64)100 / ef) * wt;
                capDen = capDen + wt;
                }
            else if (okcn && okcf && cf > (i64)0)
                {
                capNum = capNum + (cn * (i64)100 / cf) * wt;
                capDen = capDen + wt;
                }
            }
        }
    p.hasBattery = hasBatt;
    p.onMains = hasMains ? mainsOnline : !hasBatt;
    p.charging = hasBatt && charging;
    if (capDen > (i64)0)
        {
        i64 pct = capNum / capDen;
        if (pct < (i64)0)
            pct = (i64)0;
        if (pct > (i64)100)
            pct = (i64)100;
        p.percent = (i32)pct;
        }
    if (hasBatt)
        {
        // energy is uWh and power uW, charge uAh and current uA: both ratios
        // are hours, times 3600 for seconds.
        if (charging && energy && ePower > (i64)0 && eFull > eNow)
            p.secondsLeft = (eFull - eNow) * (i64)3600 / ePower;
        else if (charging && charge && current > (i64)0 && cFull > cNow)
            p.secondsLeft = (cFull - cNow) * (i64)3600 / current;
        else if (discharging && energy && ePower > (i64)0)
            p.secondsLeft = eNow * (i64)3600 / ePower;
        else if (discharging && charge && current > (i64)0)
            p.secondsLeft = cNow * (i64)3600 / current;
        }
    return p;
    }

// ── Linux thermal: thermal zones against their trip points ──

i32 _sysstate_thermal(void)
    {
    i32 worst = (i32)-1;
    String* root = String.withCString((u8*)"/sys/class/thermal");
    Array* es = Directory.list(root);
    if (es == (Array*)0)
        return worst;
    for (u32 i = (u32)0; i < es.count(); i = i + (u32)1)
        {
        DirEntry* e = (DirEntry*)es.get(i);
        if (!e.name.hasPrefix(String.withCString((u8*)"thermal_zone")))
            continue;
        bool okt = false;
        i64 temp = _sysstate_sysReadI64At(root, e.name, (u8*)"temp", &okt); // millidegrees C
        if (!okt)
            continue;
        String* zdir = String.withFormat("%s/%s", root.cString(), e.name.cString());
        Array* fs = Directory.list(zdir);
        if (fs == (Array*)0)
            continue;
        i64 crit = (i64)0; // the lowest critical trip
        i64 high = (i64)0; // the highest passive or active trip
        for (u32 k = (u32)0; k < fs.count(); k = k + (u32)1)
            {
            DirEntry* f = (DirEntry*)fs.get(k);
            String* nm = f.name;
            if (!nm.hasPrefix(String.withCString((u8*)"trip_point_")) || !nm.hasSuffix(String.withCString((u8*)"_temp")))
                continue;
            bool okp = false;
            i64 t = _sysstate_parseI64(Files.readText(String.withFormat("%s/%s", zdir.cString(), nm.cString())), &okp);
            if (!okp || t <= (i64)0)
                continue;
            String* tn = nm.substringBytes((u32)0, nm.byteLength() - (u32)5);
            tn.appendCString((u8*)"_type");
            String* ty = Files.readText(String.withFormat("%s/%s", zdir.cString(), tn.cString()));
            bool isCrit = ty != (String*)0 && ty.trimmed().equals(String.withCString((u8*)"critical"));
            if (isCrit)
                {
                if (crit == (i64)0 || t < crit)
                    crit = t;
                }
            else if (t > high)
                high = t;
            }
        if (crit == (i64)0 && high == (i64)0)
            continue; // no trip points: this zone cannot say
        i32 sev = (i32)0; // nominal
        if (crit > (i64)0 && temp >= crit)
            sev = (i32)3; // critical
        else if (high > (i64)0 && temp >= high)
            sev = (i32)2; // serious: at or above the highest passive or active trip
        else if (high > (i64)0 && temp >= high - (i64)10000)
            sev = (i32)1; // fair: within 10 degrees below it
        if (sev > worst)
            worst = sev;
        }
    return worst;
    }

// ── Linux idle: the session bus, then the X server ──

// A minimal D-Bus client (little-endian; both Linux targets are): EXTERNAL
// authentication with the caller's uid, Hello, then one or two method calls
// on the same connection, each with no arguments.

void _sysstate_dbAlign(u8* b, i64* off, i64 a)
    {
    while (*off % a != (i64)0)
        {
        b[*off] = (u8)0;
        *off = *off + (i64)1;
        }
    }

void _sysstate_dbPutU32(u8* b, i64* off, u32 v)
    {
    b[*off] = (u8)(v & (u32)0xFF);
    b[*off + (i64)1] = (u8)((v >> (u32)8) & (u32)0xFF);
    b[*off + (i64)2] = (u8)((v >> (u32)16) & (u32)0xFF);
    b[*off + (i64)3] = (u8)((v >> (u32)24) & (u32)0xFF);
    *off = *off + (i64)4;
    }

u32 _sysstate_dbGetU32(u8* b, i64 at)
    {
    return (u32)b[at] | ((u32)b[at + (i64)1] << (u32)8) | ((u32)b[at + (i64)2] << (u32)16)
           | ((u32)b[at + (i64)3] << (u32)24);
    }

u64 _sysstate_dbGetU64(u8* b, i64 at)
    {
    return (u64)_sysstate_dbGetU32(b, at) | ((u64)_sysstate_dbGetU32(b, at + (i64)4) << (u64)32);
    }

void _sysstate_dbStr(u8* b, i64* off, u8* s)
    {
    _sysstate_dbAlign(b, off, (i64)4);
    u32 n = (u32)0;
    while (s[n] != (u8)0)
        n = n + (u32)1;
    _sysstate_dbPutU32(b, off, n);
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        b[*off] = s[i];
        *off = *off + (i64)1;
        }
    b[*off] = (u8)0;
    *off = *off + (i64)1;
    }

void _sysstate_dbField(u8* b, i64* off, u8 code, u8* sig, u8* val)
    {
    _sysstate_dbAlign(b, off, (i64)8);
    b[*off] = code;
    *off = *off + (i64)1;
    u32 sl = (u32)0;
    while (sig[sl] != (u8)0)
        sl = sl + (u32)1;
    b[*off] = (u8)sl;
    *off = *off + (i64)1;
    for (u32 i = (u32)0; i < sl; i = i + (u32)1)
        {
        b[*off] = sig[i];
        *off = *off + (i64)1;
        }
    b[*off] = (u8)0;
    *off = *off + (i64)1;
    _sysstate_dbStr(b, off, val);
    }

// A METHOD_CALL message with no body: ENDIAN little, type 1, version 1.
i64 _sysstate_dbCall(u8* b, u32 serial, u8* dest, u8* path, u8* iface, u8* member)
    {
    b[0] = (u8)108; // 'l'
    b[1] = (u8)1;
    b[2] = (u8)0;
    b[3] = (u8)1;
    i64 off = (i64)4;
    _sysstate_dbPutU32(b, &off, (u32)0); // body length
    _sysstate_dbPutU32(b, &off, serial);
    i64 lenAt = off;
    _sysstate_dbPutU32(b, &off, (u32)0); // header fields array length
    i64 start = off;
    _sysstate_dbField(b, &off, (u8)1, (u8*)"o", path);   // PATH
    _sysstate_dbField(b, &off, (u8)2, (u8*)"s", iface);  // INTERFACE
    _sysstate_dbField(b, &off, (u8)3, (u8*)"s", member); // MEMBER
    _sysstate_dbField(b, &off, (u8)6, (u8*)"s", dest);   // DESTINATION
    u32 alen = (u32)(off - start);
    b[lenAt] = (u8)(alen & (u32)0xFF);
    b[lenAt + (i64)1] = (u8)((alen >> (u32)8) & (u32)0xFF);
    b[lenAt + (i64)2] = (u8)((alen >> (u32)16) & (u32)0xFF);
    b[lenAt + (i64)3] = (u8)((alen >> (u32)24) & (u32)0xFF);
    _sysstate_dbAlign(b, &off, (i64)8);
    return off;
    }

// "AUTH EXTERNAL <hex of the decimal uid>\r\n".
i64 _sysstate_dbAuth(u8* b, i32 uid)
    {
    u8* pre = (u8*)"AUTH EXTERNAL ";
    i64 off = (i64)0;
    for (i64 i = (i64)0; pre[i] != (u8)0; i = i + (i64)1)
        {
        b[off] = pre[i];
        off = off + (i64)1;
        }
    u32 u = uid < (i32)0 ? (u32)0 : (u32)uid;
    u8[16] d;
    i32 nd = (i32)0;
    while (true)
        {
        d[nd] = (u8)((u32)'0' + u % (u32)10);
        nd = nd + (i32)1;
        u = u / (u32)10;
        if (u == (u32)0 || nd >= (i32)16)
            break;
        }
    u8* hex = (u8*)"0123456789abcdef";
    i32 i = nd - (i32)1;
    while (i >= (i32)0)
        {
        u8 c = d[i];
        b[off] = hex[(c >> (u32)4) & (u32)0xF];
        b[off + (i64)1] = hex[c & (u32)0xF];
        off = off + (i64)2;
        i = i - (i32)1;
        }
    b[off] = (u8)'\r';
    b[off + (i64)1] = (u8)'\n';
    return off + (i64)2;
    }

// One line of the SASL exchange, without its CR/LF.
bool _sysstate_dbLine(Socket* s, u8* out, i64 cap)
    {
    i64 n = (i64)0;
    while (n < cap - (i64)1)
        {
        u8 c = (u8)0;
        if (!s.readExact(&c, (u32)1, (i32)500))
            return false;
        if (c == (u8)10)
            {
            out[n] = (u8)0;
            return true;
            }
        if (c == (u8)13)
            continue;
        out[n] = c;
        n = n + (i64)1;
        }
    return false;
    }

// Reads one message: *type is 1 (method call), 2 (method return), 3 (error)
// or 4 (signal); *replySerial its REPLY_SERIAL field (0 when none); the body
// is copied to `body`; *bodyLen is its length (0 when the body was too long
// for cap, and skipped).
bool _sysstate_dbRead(Socket* s, u8* type, u32* replySerial, u8* body, i64 cap, i64* bodyLen)
    {
    *bodyLen = (i64)0;
    *replySerial = (u32)0;
    u8[12] h;
    if (!s.readExact(&h[0], (u32)12, (i32)500))
        return false;
    if (h[0] != (u8)108)
        return false;
    *type = h[1];
    u32 blen = _sysstate_dbGetU32(&h[0], (i64)4);
    u8[4] al;
    if (!s.readExact(&al[0], (u32)4, (i32)500))
        return false;
    u32 alen = _sysstate_dbGetU32(&al[0], (i64)0);
    if (alen > (u32)1024)
        return false;
    u8[1024] flds;
    if (alen > (u32)0 && !s.readExact(&flds[0], alen, (i32)500))
        return false;
    i64 end = (i64)16 + (i64)alen;
    i64 pad = (i64)8 - (end % (i64)8);
    if (pad < (i64)8)
        {
        u8[8] p;
        if (!s.readExact(&p[0], (u32)pad, (i32)500))
            return false;
        }
    // The header fields, a(yv), for REPLY_SERIAL (code 5).
    i64 f = (i64)0;
    while (f < (i64)alen)
        {
        f = (f + (i64)7) / (i64)8 * (i64)8;
        if (f >= (i64)alen)
            break;
        u8 code = flds[f];
        f = f + (i64)1;
        if (f >= (i64)alen)
            break;
        u8 sl = flds[f];
        f = f + (i64)1;
        if (f + (i64)sl + (i64)1 > (i64)alen)
            break;
        u8 sigch = sl > (u8)0 ? flds[f] : (u8)0;
        f = f + (i64)sl + (i64)1;
        if (code == (u8)5)
            {
            f = (f + (i64)3) / (i64)4 * (i64)4;
            if (f + (i64)4 <= (i64)alen)
                *replySerial = _sysstate_dbGetU32(&flds[0], f);
            f = f + (i64)4;
            }
        else if (sigch == (u8)'s' || sigch == (u8)'o')
            {
            f = (f + (i64)3) / (i64)4 * (i64)4;
            if (f + (i64)4 > (i64)alen)
                break;
            u32 l = _sysstate_dbGetU32(&flds[0], f);
            f = f + (i64)4 + (i64)l + (i64)1;
            }
        else if (sigch == (u8)'g')
            {
            if (f >= (i64)alen)
                break;
            u8 gl = flds[f];
            f = f + (i64)1 + (i64)gl + (i64)1;
            }
        else if (sigch == (u8)'u')
            {
            f = (f + (i64)3) / (i64)4 * (i64)4 + (i64)4;
            }
        else if (sigch == (u8)'t' || sigch == (u8)'x' || sigch == (u8)'d')
            {
            f = (f + (i64)7) / (i64)8 * (i64)8 + (i64)8;
            }
        else if (sigch == (u8)'y' || sigch == (u8)'b')
            {
            f = f + (i64)1;
            }
        else
            {
            break; // a field type this client does not read: stop scanning
            }
        }
    if ((i64)blen > cap)
        {
        u32 left = blen;
        u8[64] tmp;
        while (left > (u32)0)
            {
            u32 n = left > (u32)64 ? (u32)64 : left;
            if (!s.readExact(&tmp[0], n, (i32)500))
                return false;
            left = left - n;
            }
        return true;
        }
    if (blen > (u32)0 && !s.readExact(body, blen, (i32)500))
        return false;
    *bodyLen = (i64)blen;
    return true;
    }

// Sends one call and reads its reply: the bus's own traffic to this
// connection (NameAcquired and NameOwnerChanged signals after Hello, other
// signals) is skipped; *isError is true for an error reply. False when the
// connection failed.
bool _sysstate_dbSend(Socket* s, u8* dest, u8* path, u8* iface, u8* member, u32 serial, u8* body, i64 cap,
                      i64* bodyLen, bool* isError)
    {
    *isError = false;
    u8* b = new u8[512];
    i64 n = _sysstate_dbCall(b, serial, dest, path, iface, member);
    bool ok = s.write(b, (u32)n);
    delete b;
    if (!ok)
        return false;
    for (u32 tries = (u32)0; tries < (u32)32; tries = tries + (u32)1)
        {
        u8 type = (u8)0;
        u32 rs = (u32)0;
        if (!_sysstate_dbRead(s, &type, &rs, body, cap, bodyLen))
            return false;
        if (type == (u8)2 || type == (u8)3)
            {
            if (rs != serial)
                continue; // not the reply to this call
            *isError = type == (u8)3 || (type == (u8)2 && *bodyLen == (i64)0);
            return true;
            }
        // a signal (or anything else): skip it
        }
    return false;
    }

// The Unix socket path of the first unix:path= address; the abstract ones
// are skipped (a worker or service on a desktop has a path).
String* _sysstate_dbusPath(String* addr)
    {
    u32 n = addr.byteLength();
    u32 i = (u32)0;
    while (i < n)
        {
        u32 end = i;
        while (end < n && addr.byteAt(end) != (u8)';')
            end = end + (u32)1;
        String* ent = addr.substringBytes(i, end - i);
        if (ent.hasPrefix(String.withCString((u8*)"unix:path=")))
            {
            u32 p = (u32)10;
            u32 stop = p;
            while (stop < ent.byteLength() && ent.byteAt(stop) != (u8)',')
                stop = stop + (u32)1;
            return ent.substringBytes(p, stop - p);
            }
        i = end + (u32)1;
        }
    return (String*)0;
    }

// Idle seconds over the session bus at `addr`, or -1.
i64 _sysstate_dbusIdle(String* addr)
    {
    String* sp = _sysstate_dbusPath(addr);
    if (sp == (String*)0)
        return (i64)-1;
    Socket* s = (Socket*)0;
    try
        {
        s = Socket.connectUnix(sp);
        }
    catch (SocketError e)
        {
        return (i64)-1;
        }
    if (s == (Socket*)0)
        return (i64)-1;
    u8* b = new u8[512];
    u8 nul = (u8)0;
    bool up = s.write(&nul, (u32)1);
    if (up)
        {
        i64 n = _sysstate_dbAuth(b, getuid());
        up = s.write(b, (u32)n);
        }
    u8[128] line;
    if (up)
        {
        up = _sysstate_dbLine(s, &line[0], (i64)128);
        if (up && (line[0] != (u8)'O' || line[1] != (u8)'K'))
            up = false;
        }
    if (up)
        up = s.write((u8*)"BEGIN\r\n", (u32)7);
    i64 idle = (i64)-1;
    if (up)
        {
        u8[64] body;
        i64 bl = (i64)0;
        bool isErr = false;
        if (_sysstate_dbSend(s, (u8*)"org.freedesktop.DBus", (u8*)"/org/freedesktop/DBus", (u8*)"org.freedesktop.DBus",
                             (u8*)"Hello", (u32)1, &body[0], (i64)64, &bl, &isErr) && !isErr)
            {
            // GNOME: Mutter's IdleMonitor, in milliseconds.
            if (_sysstate_dbSend(s, (u8*)"org.gnome.Mutter.IdleMonitor", (u8*)"/org/gnome/Mutter/IdleMonitor/Core",
                                 (u8*)"org.gnome.Mutter.IdleMonitor", (u8*)"GetIdletime", (u32)2, &body[0], (i64)64, &bl, &isErr)
                && !isErr)
                {
                if (bl == (i64)8)
                    idle = (i64)(_sysstate_dbGetU64(&body[0], (i64)0) / (u64)1000);
                else if (bl == (i64)4)
                    idle = (i64)(_sysstate_dbGetU32(&body[0], (i64)0) / (u32)1000);
                }
            // KDE, Xfce, Cinnamon, MATE: the freedesktop Screen Saver service,
            // in seconds.
            if (idle < (i64)0
                && _sysstate_dbSend(s, (u8*)"org.freedesktop.ScreenSaver", (u8*)"/ScreenSaver", (u8*)"org.freedesktop.ScreenSaver",
                                    (u8*)"GetSessionIdleTime", (u32)3, &body[0], (i64)64, &bl, &isErr)
                && !isErr)
                {
                if (bl == (i64)4)
                    idle = (i64)_sysstate_dbGetU32(&body[0], (i64)0);
                else if (bl == (i64)8)
                    idle = (i64)_sysstate_dbGetU64(&body[0], (i64)0);
                }
            }
        }
    delete b;
    s.close();
    return idle;
    }

typedef pointer _SysXOpen_t(u8* name);
typedef u64 _SysXRoot_t(pointer dpy);
typedef pointer _SysXAlloc_t(void);
typedef i32 _SysXQuery_t(pointer dpy, u64 drawable, pointer info);
typedef void _SysXFree_t(pointer p);
typedef void _SysXClose_t(pointer dpy);
pointer _sysstate_x11Lib;
pointer _sysstate_xssLib;
i32 _sysstate_xLoaded;
_SysXOpen_t* _sysstate_xOpen;
_SysXRoot_t* _sysstate_xRoot;
_SysXAlloc_t* _sysstate_xAlloc;
_SysXQuery_t* _sysstate_xQuery;
_SysXFree_t* _sysstate_xFree;
_SysXClose_t* _sysstate_xClose;

bool _sysstate_xLoad(void)
    {
    if (_sysstate_xLoaded == (i32)0)
        {
        pointer x = dlopen((u8*)"libX11.so.6", (i32)1);
        pointer xs = dlopen((u8*)"libXss.so.1", (i32)1);
        _sysstate_x11Lib = x;
        _sysstate_xssLib = xs;
        if (x != (pointer)0)
            {
            _sysstate_xOpen = (_SysXOpen_t*)dlsym(x, (u8*)"XOpenDisplay");
            _sysstate_xRoot = (_SysXRoot_t*)dlsym(x, (u8*)"XDefaultRootWindow");
            _sysstate_xFree = (_SysXFree_t*)dlsym(x, (u8*)"XFree");
            _sysstate_xClose = (_SysXClose_t*)dlsym(x, (u8*)"XCloseDisplay");
            }
        if (xs != (pointer)0)
            {
            _sysstate_xAlloc = (_SysXAlloc_t*)dlsym(xs, (u8*)"XScreenSaverAllocInfo");
            _sysstate_xQuery = (_SysXQuery_t*)dlsym(xs, (u8*)"XScreenSaverQueryInfo");
            }
        _sysstate_xLoaded = (i32)1;
        }
    return _sysstate_xOpen != (_SysXOpen_t*)0 && _sysstate_xRoot != (_SysXRoot_t*)0 && _sysstate_xAlloc != (_SysXAlloc_t*)0
           && _sysstate_xQuery != (_SysXQuery_t*)0 && _sysstate_xFree != (_SysXFree_t*)0 && _sysstate_xClose != (_SysXClose_t*)0;
    }

// The X server's idle time, when DISPLAY names one: XScreenSaverQueryInfo's
// idle milliseconds.
i64 _sysstate_x11Idle(void)
    {
    if (Platform.env(String.withCString((u8*)"DISPLAY")).byteLength() == (u32)0)
        return (i64)-1;
    if (!_sysstate_xLoad())
        return (i64)-1;
    pointer dpy = _sysstate_xOpen((u8*)0);
    if (dpy == (pointer)0)
        return (i64)-1;
    pointer info = _sysstate_xAlloc();
    if (info == (pointer)0)
        {
        _sysstate_xClose(dpy);
        return (i64)-1;
        }
    i64 idle = (i64)-1;
    u64 root = _sysstate_xRoot(dpy);
    if (_sysstate_xQuery(dpy, root, info) != (i32)0)
        {
        // XScreenSaverInfo: window, state, kind, til_or_since, idle, eventMask
        u64 ms = *(u64*)((u8*)info + (i64)24);
        idle = (i64)(ms / (u64)1000);
        }
    _sysstate_xFree(info);
    _sysstate_xClose(dpy);
    return idle;
    }

i64 _sysstate_idle(void)
    {
    String* addr = Platform.env(String.withCString((u8*)"DBUS_SESSION_BUS_ADDRESS"));
    if (addr.byteLength() > (u32)0)
        {
        i64 v = _sysstate_dbusIdle(addr);
        if (v >= (i64)0)
            return v;
        }
    i64 x = _sysstate_x11Idle();
    if (x >= (i64)0)
        return x;
    return (i64)-1;
    }

// ── everywhere else: unknown ─────────────────────────────────────────────────
#else
i64 _sysstate_idle(void)
    {
    return (i64)-1;
    }

PowerState* _sysstate_power(void)
    {
    PowerState* p = new PowerState();
    p.known = false;
    p.onMains = true;
    p.hasBattery = false;
    p.charging = false;
    p.percent = (i32)-1;
    p.secondsLeft = (i64)-1;
    return p;
    }

i32 _sysstate_thermal(void)
    {
    return (i32)-1;
    }
#endif

#if !OS_macos
void _sysstate_platform_start(void)
    {
    }
void _sysstate_platform_stop(void)
    {
    }
#endif

// ── The monitor ──────────────────────────────────────────────────────────────
// A source registered with SystemState.setSource (a toolkit driver, or a
// test): switched on by start(), off by stop(). It reports with
// SystemState.report.
callback _sysstate_source void(bool on);
bool _sysstate_sourceOn;
i64 _sysstate_srcIdle = (i64)-1;
bool _sysstate_srcKnown = false;
bool _sysstate_srcOnMains = true;
bool _sysstate_srcHasBattery = false;
bool _sysstate_srcCharging = false;
i32 _sysstate_srcPercent = (i32)-1;
i64 _sysstate_srcSecondsLeft = (i64)-1;
i32 _sysstate_srcThermal = (i32)-1;

bool _sysstate_running = false;
bool _sysstate_have = false;
bool _sysstate_lastKnown = false;
bool _sysstate_lastOnMains = true;
bool _sysstate_lastHasBattery = false;
bool _sysstate_lastCharging = false;
i32 _sysstate_lastPercent = (i32)-1;
i64 _sysstate_lastSecondsLeft = (i64)-1;
i32 _sysstate_lastThermal = (i32)-1;
i64 _sysstate_lastIdle = (i64)-1;
String* _sysstate_lastGpu = (String*)0;

#if !(ARCH_6502 || ARCH_m68k || OS_xtos)
Timer* _sysstate_timer = (Timer*)0;

// The GPU list as a key to compare: the workers' names in order, or "" until
// the GPU set has been started (start() does not open the GPUs itself).
String* _sysstate_gpuKey(void)
    {
    String* k = String.withCString((u8*)"");
    if (!Par.gpuStarted())
        return k;
    Array* g = new Array();
    Par.gpuInfo(g);
    for (u32 i = (u32)0; i < g.count(); i = i + (u32)1)
        {
        k.append(((GPUInfo*)g.get(i)).name);
        k.appendCString((u8*)"|");
        }
    return k;
    }

// On the main loop: compare with the last sample; post when power, thermal or
// the GPU list changed, or the idle time fell (the user was active). Idle
// time growing is not a change.
void _sysstate_deliver(bool first, i64 idle, bool known, bool onMains, bool hasBattery, bool charging,
                       i32 percent, i64 secondsLeft, i32 thermal)
    {
    if (!_sysstate_running)
        return;
    String* key = _sysstate_gpuKey();
    bool gpuChanged = _sysstate_lastGpu == (String*)0 || !key.equals(_sysstate_lastGpu);
    bool idleFell = _sysstate_have && idle >= (i64)0 && _sysstate_lastIdle >= (i64)0 && idle < _sysstate_lastIdle;
    bool changed = first || !_sysstate_have || known != _sysstate_lastKnown || onMains != _sysstate_lastOnMains
                   || hasBattery != _sysstate_lastHasBattery || charging != _sysstate_lastCharging
                   || percent != _sysstate_lastPercent || secondsLeft != _sysstate_lastSecondsLeft
                   || thermal != _sysstate_lastThermal || gpuChanged || idleFell;
    _sysstate_have = true;
    _sysstate_lastKnown = known;
    _sysstate_lastOnMains = onMains;
    _sysstate_lastHasBattery = hasBattery;
    _sysstate_lastCharging = charging;
    _sysstate_lastPercent = percent;
    _sysstate_lastSecondsLeft = secondsLeft;
    _sysstate_lastThermal = thermal;
    _sysstate_lastIdle = idle;
    _sysstate_lastGpu = key;
    if (changed)
        NotificationCenter.shared().post(String.withCString((u8*)SYSTEM_STATE_DID_CHANGE), (Object*)0);
    }

// A sample, on the main loop (the timer, the native signal, or start()).
void _sysstate_tick(void)
    {
    if (!_sysstate_running || _sysstate_sourceOn)
        return;
    PowerState* p = _sysstate_power();
    _sysstate_deliver(false, _sysstate_idle(), p.known, p.onMains, p.hasBattery, p.charging, p.percent, p.secondsLeft,
                      _sysstate_thermal());
    }
#endif

class SystemState
    {
    // Start watching: samples every 2 s, and at once on a native signal where
    // the platform has one (macOS's thermal-state notification), and posts
    // SYSTEM_STATE_DID_CHANGE once at start, on the main RunLoop. Call from
    // the thread that runs the loop. Starting a started monitor does nothing.
    static void start(void)
        {
        if (_sysstate_running)
            return;
        _sysstate_running = true;
        _sysstate_have = false;
#if !(ARCH_6502 || ARCH_m68k || OS_xtos)
        _sysstate_timer = RunLoop.main().every((u32)2000, block void(void) { _sysstate_tick(); });
        _sysstate_platform_start();
        if (_sysstate_source)
            {
            _sysstate_sourceOn = true;
            _sysstate_source(true);
            }
        else
            RunLoop.main().post(block void(void) { _sysstate_tick(); });
#else
        if (_sysstate_source)
            {
            _sysstate_sourceOn = true;
            _sysstate_source(true);
            }
#endif
        }

    static void stop(void)
        {
        if (!_sysstate_running)
            return;
        _sysstate_running = false;
#if !(ARCH_6502 || ARCH_m68k || OS_xtos)
        if (_sysstate_timer != (Timer*)0)
            {
            _sysstate_timer.cancel();
            _sysstate_timer = (Timer*)0;
            }
        _sysstate_platform_stop();
#endif
        if (_sysstate_source)
            {
            _sysstate_sourceOn = false;
            _sysstate_source(false);
            }
        }

    static bool isRunning(void)
        {
        return _sysstate_running;
        }

    // Seconds since the last user input; -1 when the platform cannot say
    // (no display, no session bus, a service in session 0, an unsupported
    // target). Any thread.
    static i64 idleSeconds(void)
        {
        if (_sysstate_sourceOn)
            return _sysstate_srcIdle;
        return _sysstate_idle();
        }

    // A fresh reading of the power source. Any thread.
    static PowerState* power(void)
        {
        if (!_sysstate_sourceOn)
            return _sysstate_power();
        PowerState* p = new PowerState();
        p.known = _sysstate_srcKnown;
        p.onMains = _sysstate_srcOnMains;
        p.hasBattery = _sysstate_srcHasBattery;
        p.charging = _sysstate_srcCharging;
        p.percent = _sysstate_srcPercent;
        p.secondsLeft = _sysstate_srcSecondsLeft;
        return p;
        }

    // The thermal pressure: a ThermalState value (unknown() when the platform
    // cannot say). Any thread.
    static i32 thermal(void)
        {
        if (_sysstate_sourceOn)
            return _sysstate_srcThermal;
        return _sysstate_thermal();
        }

    // The GPUs par can use, a GPUInfo each (Par.gpuInfo): the first call
    // opens par's GPU set. Any thread.
    static Array* gpus(void)
        {
        Array* out = new Array();
        Par.gpuInfo(out);
        return out;
        }

    // Where the platform has no source of its own (Android, or a test), a
    // toolkit or the program gives one: `on` true to start reporting, false
    // to stop. It reports each change with report(), the first at once.
    // Registered while the monitor runs, it is switched on now.
    static void setSource(callback source void(bool on))
        {
        _sysstate_source = source;
        _sysstate_sourceOn = false;
        if (source && _sysstate_running)
            {
            _sysstate_sourceOn = true;
            if (_sysstate_source)
                _sysstate_source(true);
            }
        }

    // A source's report, from any thread: posted on the main loop as
    // SYSTEM_STATE_DID_CHANGE when the state differs from the last (or always
    // for `first`). idleSeconds, percent and secondsLeft are -1 when unknown;
    // thermal is a ThermalState value.
    static void report(i64 idleSeconds, bool powerKnown, bool onMains, bool hasBattery, bool charging,
                       i32 percent, i64 secondsLeft, i32 thermal, bool first)
        {
        _sysstate_srcIdle = idleSeconds;
        _sysstate_srcKnown = powerKnown;
        _sysstate_srcOnMains = onMains;
        _sysstate_srcHasBattery = hasBattery;
        _sysstate_srcCharging = charging;
        _sysstate_srcPercent = percent;
        _sysstate_srcSecondsLeft = secondsLeft;
        _sysstate_srcThermal = thermal;
#if !(ARCH_6502 || ARCH_m68k || OS_xtos)
        RunLoop.main().post(block void(void) {
            _sysstate_deliver(first, idleSeconds, powerKnown, onMains, hasBattery, charging, percent, secondsLeft, thermal);
        });
#endif
        }
    }
