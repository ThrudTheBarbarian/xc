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

// NetworkMonitor.xc — told when network connectivity changes (#1043).
//
//     NotificationCenter.shared().addObserver(self, &self.pathChanged,
//                                             String.withCString(NETWORK_PATH_DID_CHANGE), (Object*)0);
//     NetworkMonitor.start();               // the first path follows at once
//     ...
//     void pathChanged(Notification* n)
//         {
//         NetworkPath* p = (NetworkPath* ?)n.userInfo.get(String.withCString("path"));
//         if (p.satisfied) ... reconnect now, rather than wait for a TCP timeout ...
//         }
//
// The notification is posted on the main RunLoop whenever the path changes:
// any of NetworkPath's fields, and also when the default route moves to
// another interface while staying satisfied (Wi-Fi to cellular, a wake from
// sleep onto another network).  A mail client reconnects on either.
// NetworkMonitor.current() is the last path seen; before start() it is
// "unknown", which reads as satisfied (a program that never starts the monitor
// should not decide it is offline).
//
// Sources:
// - macOS and iOS: Network.framework's path monitor (nw_path_monitor_*, its C
//   API), found with dlopen/dlsym, so a program that does not use this links
//   to nothing new.  Its update handler is a block, built here by hand, and runs
//   on a private dispatch queue; it reads the path and posts to the main loop.
// - Linux: a NETLINK_ROUTE socket subscribed to links, addresses and routes,
//   watched on the main loop (FdWatch); each message reads the state again
//   (getifaddrs, the default routes in /proc/net/route and /proc/net/ipv6_route,
//   Wi-Fi from /sys/class/net/<if>/wireless, wwan/rmnet/usb/ppp as cellular).
//   expensive and constrained stay false (a metered flag would need D-Bus).
// - Windows: NotifyIpInterfaceChange (iphlpapi, loaded by name) as the trigger;
//   GetAdaptersAddresses for the state (an adapter up with a gateway is a usable
//   route; its IfType says Wi-Fi, cellular or wired).
// - wasm32: the loader's `browser` package, which listens for the `online` and
//   `offline` events (on the page or on the worker the program runs in) and, where
//   the browser has it, navigator.connection's `change`.  Satisfied is
//   navigator.onLine (true where there is none, as under Node); the interface is
//   the connection's type (wifi, cellular, ethernet; anything else, or no type,
//   is NET_OTHER); expensive is a cellular connection; constrained is the user's
//   saveData.
// - Anywhere else, a source the program (or a toolkit) registers with
//   NetworkMonitor.setSource: it is switched on by start() and off by stop(), and
//   reports each path with NetworkMonitor.report.  UXKit's Android driver is one
//   (ConnectivityManager, through the JVM it has).  With no source, start() does
//   nothing and current() stays unknown; XTOS, the 6502 and the 68000 have no
//   network stack to watch.
#import "Foundation.xc"
#import "RunLoop.xc"
#import "NotificationCenter.xc"
#if !OS_windows && (ARCH_x86_64 || OS_linux) && !OS_android
#import "FdWatch.xc"
#endif

#define NETWORK_PATH_DID_CHANGE "NetworkPathDidChange"
#define NET_WIFI 1
#define NET_CELLULAR 2
#define NET_WIRED 4
#define NET_OTHER 8

// Where the network is: whether a usable route exists, whether it costs (cellular, a
// hotspot the system marks expensive) or is constrained (Low Data Mode, metered),
// and the kinds of interface carrying it (NET_*).
class NetworkPath : Object
    {
    bool satisfied;
    bool expensive;
    bool constrained;
    u32 interfaces;
    bool known; // false: start() has not reported a path yet (satisfied reads true)
    static NetworkPath* make(bool satisfied, bool expensive, bool constrained, u32 interfaces)
        {
        NetworkPath* p = new NetworkPath();
        p.satisfied = satisfied;
        p.expensive = expensive;
        p.constrained = constrained;
        p.interfaces = interfaces;
        p.known = true;
        return p;
        }
    bool sameAs(NetworkPath* o)
        {
        return o != (NetworkPath*)0 && o.satisfied == satisfied && o.expensive == expensive && o.constrained == constrained
               && o.interfaces == interfaces && o.known == known;
        }
    }

NetworkPath* _netmon_current = (NetworkPath*)0;
bool _netmon_running = false;
u64 _netmon_route = (u64)0; // a fingerprint of the default route's interfaces, to see it move

// On the main loop: the path as the platform has it now.  Posted when it differs from
// the last (or the default route moved), and always for the first after start().
void _netmon_deliver(bool satisfied, bool expensive, bool constrained, u32 interfaces, u64 route, bool first)
    {
    if (!_netmon_running)
        {
        return;
        }
    NetworkPath* p = NetworkPath.make(satisfied, expensive, constrained, interfaces);
    bool changed = first || !p.sameAs(_netmon_current) || route != _netmon_route;
    _netmon_current = p;
    _netmon_route = route;
    if (changed)
        {
        Map* info = new Map();
        info.set((Hashable*)String.withCString((u8*)"path"), (Object*)p);
        NotificationCenter.shared().post(String.withCString((u8*)NETWORK_PATH_DID_CHANGE), (Object*)0, info);
        }
    }
// From any thread: the path, delivered on the main loop.
void _netmon_post(bool satisfied, bool expensive, bool constrained, u32 interfaces, u64 route, bool first)
    {
    RunLoop.main().post(block void(void) { _netmon_deliver(satisfied, expensive, constrained, interfaces, route, first); });
    }
// A name's FNV-1a, folded into a route fingerprint.
u64 _netmon_hash(u64 h, u8* s)
    {
    u64 x = h == (u64)0 ? (u64)14695981039346656037 : h;
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        x = (x ^ (u64)s[i]) * (u64)1099511628211;
        }
    return x;
    }

// ── macOS and iOS: Network.framework's path monitor ──────────────────────────────────
#if ARCH_arm64 && !OS_windows && !OS_linux && !OS_android
pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer handle, u8* name);
pointer dispatch_queue_create(u8* label, pointer attr);
typedef pointer _NmCreateFn();
typedef void _NmSetFn(pointer monitor, pointer arg);
typedef void _NmMonitorFn(pointer monitor);
typedef i32 _NmStatusFn(pointer path);
typedef bool _NmIsFn(pointer path);
typedef bool _NmUsesFn(pointer path, i32 type);
// A block as the Blocks ABI lays one out: a global block (it captures nothing), so
// the framework's copy of it is the block itself.
struct _NmBlockDesc
    {
    u64 reserved;
    u64 size;
    }
struct _NmBlock
    {
    pointer isa;
    i32 flags;
    i32 reserved;
    pointer invoke;
    pointer desc;
    }
_NmBlock _netmon_block;
_NmBlockDesc _netmon_block_desc;
pointer _netmon_monitor = (pointer)0;
pointer _netmon_queue = (pointer)0;
_NmCreateFn* _netmon_create;
_NmSetFn* _netmon_set_queue;
_NmSetFn* _netmon_set_handler;
_NmMonitorFn* _netmon_start;
_NmMonitorFn* _netmon_cancel;
_NmStatusFn* _netmon_status;
_NmIsFn* _netmon_expensive;
_NmIsFn* _netmon_constrained;
_NmUsesFn* _netmon_uses;
_NmMonitorFn* _netmon_release;
bool _netmon_loaded = false;
bool _netmon_first = false;
bool _netmon_load(void)
    {
    if (!_netmon_loaded)
        {
        _netmon_loaded = true;
        pointer nw = dlopen((u8*)"/System/Library/Frameworks/Network.framework/Network", (i32)1); // RTLD_LAZY
        if (nw != (pointer)0)
            {
            _netmon_create = (_NmCreateFn*)dlsym(nw, (u8*)"nw_path_monitor_create");
            _netmon_set_queue = (_NmSetFn*)dlsym(nw, (u8*)"nw_path_monitor_set_queue");
            _netmon_set_handler = (_NmSetFn*)dlsym(nw, (u8*)"nw_path_monitor_set_update_handler");
            _netmon_start = (_NmMonitorFn*)dlsym(nw, (u8*)"nw_path_monitor_start");
            _netmon_cancel = (_NmMonitorFn*)dlsym(nw, (u8*)"nw_path_monitor_cancel");
            _netmon_status = (_NmStatusFn*)dlsym(nw, (u8*)"nw_path_get_status");
            _netmon_expensive = (_NmIsFn*)dlsym(nw, (u8*)"nw_path_is_expensive");
            _netmon_constrained = (_NmIsFn*)dlsym(nw, (u8*)"nw_path_is_constrained"); // macOS 10.15, iOS 13
            _netmon_uses = (_NmUsesFn*)dlsym(nw, (u8*)"nw_path_uses_interface_type");
            _netmon_release = (_NmMonitorFn*)dlsym(nw, (u8*)"nw_release");
            }
        }
    return _netmon_create != (_NmCreateFn*)0 && _netmon_set_queue != (_NmSetFn*)0 && _netmon_set_handler != (_NmSetFn*)0
           && _netmon_start != (_NmMonitorFn*)0 && _netmon_cancel != (_NmMonitorFn*)0 && _netmon_status != (_NmStatusFn*)0
           && _netmon_expensive != (_NmIsFn*)0 && _netmon_uses != (_NmUsesFn*)0;
    }
// The update handler, on the monitor's dispatch queue: read the path, post it.
void _netmon_update(pointer blk, pointer path)
    {
    bool satisfied = _netmon_status(path) == (i32)1; // nw_path_status_satisfied
    bool expensive = _netmon_expensive(path);
    bool constrained = _netmon_constrained != (_NmIsFn*)0 ? _netmon_constrained(path) : false;
    u32 ifs = (u32)0;
    u64 route = (u64)0;
    if (_netmon_uses(path, (i32)1)) // nw_interface_type_wifi
        {
        ifs = ifs | (u32)NET_WIFI;
        route = route | (u64)1;
        }
    if (_netmon_uses(path, (i32)2)) // cellular
        {
        ifs = ifs | (u32)NET_CELLULAR;
        route = route | (u64)2;
        }
    if (_netmon_uses(path, (i32)3)) // wired
        {
        ifs = ifs | (u32)NET_WIRED;
        route = route | (u64)4;
        }
    if (_netmon_uses(path, (i32)0)) // other
        {
        ifs = ifs | (u32)NET_OTHER;
        route = route | (u64)8;
        }
    bool first = _netmon_first;
    _netmon_first = false;
    _netmon_post(satisfied, expensive, constrained, ifs, route, first);
    }
void _netmon_platform_start(void)
    {
    if (!_netmon_load())
        {
        return;
        }
    if (_netmon_block.isa == (pointer)0)
        {
        _netmon_block.isa = dlsym((pointer)(i64)-2, (u8*)"_NSConcreteGlobalBlock"); // RTLD_DEFAULT
        _netmon_block.flags = (i32)$10000000;                                       // BLOCK_IS_GLOBAL
        _netmon_block.invoke = (pointer)&_netmon_update;
        _netmon_block_desc.reserved = (u64)0;
        _netmon_block_desc.size = (u64)32;
        _netmon_block.desc = (pointer)&_netmon_block_desc;
        _netmon_queue = dispatch_queue_create((u8*)"org.compile-xc.network-monitor", (pointer)0);
        }
    if (_netmon_block.isa == (pointer)0 || _netmon_queue == (pointer)0)
        {
        return;
        }
    _netmon_monitor = _netmon_create();
    if (_netmon_monitor == (pointer)0)
        {
        return;
        }
    _netmon_first = true;
    _netmon_set_queue(_netmon_monitor, _netmon_queue);
    _netmon_set_handler(_netmon_monitor, (pointer)&_netmon_block);
    _netmon_start(_netmon_monitor); // its first update is the path as it is now
    }
void _netmon_platform_stop(void)
    {
    if (_netmon_monitor != (pointer)0)
        {
        _netmon_cancel(_netmon_monitor);
        if (_netmon_release != (_NmMonitorFn*)0)
            {
            _netmon_release(_netmon_monitor); // nw_path_monitor_create's reference
            }
        _netmon_monitor = (pointer)0; // a cancelled monitor is not started again: start() makes a new one
        }
    }
#endif

// ── Linux: route netlink, watched on the main loop ───────────────────────────────────
#if !OS_windows && (ARCH_x86_64 || OS_linux) && !OS_android
i32 getifaddrs(pointer* out);
void freeifaddrs(pointer ifa);
pointer fopen(u8* path, u8* mode);
pointer fgets(u8* buf, i32 n, pointer f);
i32 fclose(pointer f);
i32 access(u8* path, i32 mode);
struct _NmSockaddrNl
    {
    u16 family;
    u16 pad;
    u32 pid;
    u32 groups;
    }
i32 _netmon_fd = (i32)-1;
FdWatch* _netmon_watch = (FdWatch*)0;
// Whether interface name is up and running (getifaddrs' flags), and not the loopback.
bool _netmon_if_up(pointer ifas, u8* name)
    {
    pointer a = ifas;
    while (a != (pointer)0)
        {
        u8* nm = *(u8**)((u8*)a + (i32)8);
        u32 flags = *(u32*)((u8*)a + (i32)16);
        if (nm != (u8*)0 && String.withCString(nm).equals(String.withCString(name)))
            {
            return (flags & (u32)$1) != (u32)0 && (flags & (u32)$40) != (u32)0 && (flags & (u32)$8) == (u32)0; // UP, RUNNING, not LOOPBACK
            }
        a = *(pointer*)a;
        }
    return false;
    }
// The kind of interface name is: Wi-Fi if the kernel says it is wireless, cellular for the
// usual modem and tethering names, wired otherwise.
u32 _netmon_if_kind(u8* name)
    {
    String* w = String.withFormat("/sys/class/net/%s/wireless", name);
    if (access(w.cString(), (i32)0) == (i32)0)
        {
        return (u32)NET_WIFI;
        }
    String* n = String.withCString(name);
    if (n.hasPrefix(String.withCString((u8*)"wwan")) || n.hasPrefix(String.withCString((u8*)"rmnet")) || n.hasPrefix(String.withCString((u8*)"usb"))
        || n.hasPrefix(String.withCString((u8*)"ppp")))
        {
        return (u32)NET_CELLULAR;
        }
    return (u32)NET_WIRED;
    }
// field k (0-based, separated by blanks) of line, into out (cap bytes)
bool _netmon_field(u8* line, i32 k, u8* out, i32 cap)
    {
    i32 i = (i32)0;
    i32 f = (i32)0;
    while (line[i] != (u8)0)
        {
        while (line[i] == (u8)32 || line[i] == (u8)9)
            {
            i = i + (i32)1;
            }
        if (line[i] == (u8)0 || line[i] == (u8)10)
            {
            return false;
            }
        i32 n = (i32)0;
        while (line[i] != (u8)0 && line[i] != (u8)32 && line[i] != (u8)9 && line[i] != (u8)10)
            {
            if (f == k && n < cap - (i32)1)
                {
                out[n] = line[i];
                n = n + (i32)1;
                }
            i = i + (i32)1;
            }
        if (f == k)
            {
            out[n] = (u8)0;
            return true;
            }
        f = f + (i32)1;
        }
    return false;
    }
bool _netmon_zeros(u8* s)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        if (s[i] != (u8)48)
            {
            return false;
            }
        }
    return true;
    }
// The path now: satisfied when a default route (IPv4 or IPv6) goes out of an interface
// that is up; its interfaces' kinds; the route's fingerprint from their names.
void _netmon_read(bool first)
    {
    pointer ifas = (pointer)0;
    if (getifaddrs(&ifas) != (i32)0)
        {
        ifas = (pointer)0;
        }
    bool satisfied = false;
    u32 ifs = (u32)0;
    u64 route = (u64)0;
    u8 line[512];
    u8 a[64];
    u8 b[64];
    u8 c[64];
    // IPv4: Iface Destination Gateway Flags ... Mask (field 7); a default route is 0/0, RTF_UP
    pointer f = fopen((u8*)"/proc/net/route", (u8*)"r");
    if (f != (pointer)0)
        {
        while (fgets(&line[0], (i32)512, f) != (pointer)0)
            {
            if (_netmon_field(&line[0], (i32)0, &a[0], (i32)64) && _netmon_field(&line[0], (i32)1, &b[0], (i32)64) && _netmon_field(&line[0], (i32)7, &c[0], (i32)64)
                && _netmon_zeros(&b[0]) && _netmon_zeros(&c[0]) && _netmon_if_up(ifas, &a[0]))
                {
                satisfied = true;
                ifs = ifs | _netmon_if_kind(&a[0]);
                route = _netmon_hash(route, &a[0]);
                }
            }
        fclose(f);
        }
    // IPv6: dest destlen src srclen nexthop metric refcnt use flags iface; default: ::/0, up
    f = fopen((u8*)"/proc/net/ipv6_route", (u8*)"r");
    if (f != (pointer)0)
        {
        while (fgets(&line[0], (i32)512, f) != (pointer)0)
            {
            if (_netmon_field(&line[0], (i32)0, &a[0], (i32)64) && _netmon_field(&line[0], (i32)1, &b[0], (i32)64) && _netmon_field(&line[0], (i32)9, &c[0], (i32)64)
                && _netmon_zeros(&a[0]) && _netmon_zeros(&b[0]) && _netmon_if_up(ifas, &c[0]))
                {
                satisfied = true;
                ifs = ifs | _netmon_if_kind(&c[0]);
                route = _netmon_hash(route, &c[0]);
                }
            }
        fclose(f);
        }
    if (ifas != (pointer)0)
        {
        freeifaddrs(ifas);
        }
    _netmon_deliver(satisfied, false, false, ifs, route, first);
    }
void _netmon_platform_start(void)
    {
    _netmon_fd = socket((i32)16, (i32)3 | (i32)$80000 | (i32)$800, (i32)0); // AF_NETLINK, SOCK_RAW|CLOEXEC|NONBLOCK, NETLINK_ROUTE
    if (_netmon_fd >= (i32)0)
        {
        _NmSockaddrNl sa;
        sa.family = (u16)16;
        sa.pad = (u16)0;
        sa.pid = (u32)0;
        sa.groups = (u32)$1 | (u32)$10 | (u32)$40 | (u32)$100 | (u32)$400; // LINK, IPV4_IFADDR, IPV4_ROUTE, IPV6_IFADDR, IPV6_ROUTE
        if (bind(_netmon_fd, (u8*)&sa, (u32)12) != (i32)0)
            {
            close(_netmon_fd);
            _netmon_fd = (i32)-1;
            }
        }
    if (_netmon_fd >= (i32)0)
        {
        _netmon_watch = FdWatch.watch(RunLoop.main(), (i64)_netmon_fd, (u32)FD_READABLE, block void(u32 ready) {
            u8 buf[8192];
            while (recv(_netmon_fd, &buf[0], (u64)8192, (i32)$40) > (i64)0) // MSG_DONTWAIT: drain what came
                {
                }
            _netmon_read(false);
        });
        }
    // the path as it is now, at once (without a socket, the only one there will be)
    RunLoop.main().post(block void(void) { _netmon_read(true); });
    }
void _netmon_platform_stop(void)
    {
    if (_netmon_watch != (FdWatch*)0)
        {
        _netmon_watch.cancel();
        _netmon_watch = (FdWatch*)0;
        }
    if (_netmon_fd >= (i32)0)
        {
        close(_netmon_fd);
        _netmon_fd = (i32)-1;
        }
    }
#endif

// ── Windows: iphlpapi ────────────────────────────────────────────────────────────────
#if OS_windows
pointer LoadLibraryA(u8* name);
pointer GetProcAddress(pointer module, u8* name);
pointer malloc(u64 n);
void free(pointer p);
typedef u32 _NmNotifyFn(u16 family, pointer callback, pointer context, u8 initial, pointer* handle);
typedef u32 _NmCancelFn(pointer handle);
typedef u32 _NmAdaptersFn(u32 family, u32 flags, pointer reserved, pointer buf, u32* size);
_NmNotifyFn* _netmon_notify;
_NmCancelFn* _netmon_cancel_notify;
_NmAdaptersFn* _netmon_adapters;
pointer _netmon_handle = (pointer)0;
bool _netmon_loaded = false;
bool _netmon_load(void)
    {
    if (!_netmon_loaded)
        {
        _netmon_loaded = true;
        pointer ip = LoadLibraryA((u8*)"iphlpapi.dll");
        if (ip != (pointer)0)
            {
            _netmon_notify = (_NmNotifyFn*)GetProcAddress(ip, (u8*)"NotifyIpInterfaceChange");
            _netmon_cancel_notify = (_NmCancelFn*)GetProcAddress(ip, (u8*)"CancelMibChangeNotify2");
            _netmon_adapters = (_NmAdaptersFn*)GetProcAddress(ip, (u8*)"GetAdaptersAddresses");
            }
        }
    return _netmon_adapters != (_NmAdaptersFn*)0;
    }
// The path now: an adapter that is up and has a gateway is a usable route; its IfType says
// what kind (71 Wi-Fi, 243/244 cellular, 6 Ethernet; anything else other).  On the main loop.
void _netmon_read(bool first)
    {
    u32 size = (u32)16384;
    pointer buf = malloc((u64)size);
    // GAA_FLAG_SKIP_ANYCAST | SKIP_MULTICAST | SKIP_DNS_SERVER | INCLUDE_GATEWAYS
    u32 r = _netmon_adapters((u32)0, (u32)$2 | (u32)$4 | (u32)$8 | (u32)$80, (pointer)0, buf, &size);
    if (r == (u32)111) // ERROR_BUFFER_OVERFLOW: size now says how much
        {
        free(buf);
        buf = malloc((u64)size);
        r = _netmon_adapters((u32)0, (u32)$2 | (u32)$4 | (u32)$8 | (u32)$80, (pointer)0, buf, &size);
        }
    bool satisfied = false;
    u32 ifs = (u32)0;
    u64 route = (u64)0;
    pointer a = r == (u32)0 ? buf : (pointer)0;
    while (a != (pointer)0)
        {
        u8* p = (u8*)a;
        u32 index = *(u32*)(p + (i32)4);
        u32 type = *(u32*)(p + (i32)100);
        i32 oper = *(i32*)(p + (i32)104);
        pointer gateway = *(pointer*)(p + (i32)208);
        if (oper == (i32)1 && gateway != (pointer)0 && type != (u32)24) // IfOperStatusUp, a gateway, not the loopback
            {
            satisfied = true;
            ifs = ifs | (type == (u32)71 ? (u32)NET_WIFI : type == (u32)243 || type == (u32)244 ? (u32)NET_CELLULAR : type == (u32)6 ? (u32)NET_WIRED : (u32)NET_OTHER);
            route = (route ^ (u64)index) * (u64)1099511628211;
            }
        a = *(pointer*)(p + (i32)8);
        }
    free(buf);
    _netmon_deliver(satisfied, false, false, ifs, route, first);
    }
// An interface changed (on a thread-pool thread): read the state again on the main loop.
void _netmon_changed(pointer context, pointer row, i32 kind)
    {
    RunLoop.main().post(block void(void) { _netmon_read(false); });
    }
void _netmon_platform_start(void)
    {
    if (!_netmon_load())
        {
        return;
        }
    if (_netmon_notify != (_NmNotifyFn*)0)
        {
        _netmon_notify((u16)0, (pointer)&_netmon_changed, (pointer)0, (u8)0, &_netmon_handle); // AF_UNSPEC, no initial call
        }
    RunLoop.main().post(block void(void) { _netmon_read(true); });
    }
void _netmon_platform_stop(void)
    {
    if (_netmon_handle != (pointer)0 && _netmon_cancel_notify != (_NmCancelFn*)0)
        {
        _netmon_cancel_notify(_netmon_handle);
        }
    _netmon_handle = (pointer)0;
    }
#endif

// A source registered with NetworkMonitor.setSource (Android's UXKit driver, or a
// program's own): switched on by start(), off by stop().
callback _netmon_source void(bool on);

// ── wasm32: the loader's online/offline and navigator.connection events ─────────────
#if ARCH_wasm32
#package browser
extern void _b_net_watch(u32 on);
// The loader's report, on the program's own thread: a path as the browser has it.
extern void _xt_net_event(u32 satisfied, u32 expensive, u32 constrained, u32 interfaces, u32 first)
    {
    _netmon_deliver(satisfied != (u32)0, expensive != (u32)0, constrained != (u32)0, interfaces, (u64)interfaces, first != (u32)0);
    }
void _netmon_platform_start(void)
    {
    _b_net_watch((u32)1);
    }
void _netmon_platform_stop(void)
    {
    _b_net_watch((u32)0);
    }
#endif

// ── elsewhere: a registered source, if any (Android through UXKit); XTOS, 6502, 68000 ──
#if !(ARCH_arm64 && !OS_windows && !OS_linux && !OS_android) && !(!OS_windows && (ARCH_x86_64 || OS_linux) && !OS_android) && !OS_windows && !ARCH_wasm32
void _netmon_platform_start(void)
    {
    if (_netmon_source)
        {
        _netmon_source(true);
        }
    }
void _netmon_platform_stop(void)
    {
    if (_netmon_source)
        {
        _netmon_source(false);
        }
    }
#endif

class NetworkMonitor
    {
    // Start watching; the first path is posted at once (on the main loop).  Starting a
    // started monitor does nothing.
    static void start(void)
        {
        if (_netmon_running)
            {
            return;
            }
        _netmon_running = true;
        _netmon_platform_start();
        }
    static void stop(void)
        {
        if (!_netmon_running)
            {
            return;
            }
        _netmon_running = false;
        _netmon_platform_stop();
        }
    // The last path seen; before the first, "unknown" (known false), which reads as satisfied.
    static NetworkPath* current(void)
        {
        if (_netmon_current == (NetworkPath*)0)
            {
            NetworkPath* p = new NetworkPath();
            p.satisfied = true;
            return p;
            }
        return _netmon_current;
        }
    static bool isRunning(void)
        {
        return _netmon_running;
        }
    // Where the platform has no source of its own (Android), a toolkit or the program gives
    // one: `on` true to start watching, false to stop.  It reports each path with report(),
    // the first at once.  Registered while the monitor runs, it is switched on now.
    static void setSource(callback source void(bool on))
        {
        _netmon_source = source;
        if (_netmon_running && _netmon_source)
            {
            _netmon_source(true);
            }
        }
    // A source's report, from any thread: posted on the main loop as NetworkPathDidChange when
    // the path differs from the last (or always, for `first`).  interfaces is NET_* bits.
    static void report(bool satisfied, bool expensive, bool constrained, u32 interfaces, bool first)
        {
        _netmon_post(satisfied, expensive, constrained, interfaces, (u64)interfaces, first);
        }
    }
