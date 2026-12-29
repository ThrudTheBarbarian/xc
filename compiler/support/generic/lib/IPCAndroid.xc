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

// IPCAndroid.xc — IPC's Android transport: Binder through the NDK's
// AIBinder (API 29), private:docs/Design/ipc.md §7.
//
// The worker is an APK built with --ipc-service: its manifest carries a
// <service> (org.compile_xc.XcIPCService), protected by a signature-level
// permission, and the APK carries the fixed bootstrap dex that binds the
// service's onBind to the binder this file creates in IPC.serve. The client
// is an APK built with --ipc-peer, signed by the same key, and binds to
// <worker package>/org.compile_xc.XcIPCService through the same dex.
//
// Each message is one Binder transaction: the IPCMessage frame and its
// SharedBuffer descriptors (parcel file descriptors) go in the in parcel,
// and the answer (helloAck, reply or error) comes back in the out parcel.
// Calls without a reply block get no answer: the worker queues the call and
// the transaction returns, so calls keep their order. The worker checks the
// calling UID against the requirement before dispatching, and the client
// checks the worker's package signing certificate before the hello.
//
// The library is loaded with dlopen at run time, so an APK that does not use
// IPC is untouched on Android versions without AIBinder.

#import "IPC.xc"
#import "Sha256.xc"
#import "Thread.xc"
#import "Mutex.xc"
#import "Sem.xc"
#import "OperationQueue.xc"

#if OS_android

pointer dlopen(u8* path, i32 mode);
pointer dlsym(pointer lib, u8* sym);
i32 close(i32 fd);

// The glue (support/arm64/runtime/android-glue.c) keeps the JNI side; these
// are its helpers and the hooks by which it reaches the transport.
pointer xt_android_make_connection(i32 id);
i32 xt_android_bind(pointer conn, u8* pkg);
void xt_android_unbind(pointer conn);
void xt_android_drop(pointer ref);
i32 xt_android_my_uid(void);
i32 xt_android_uid_for_package(u8* pkg);
i32 xt_android_same_signature(i32 uid1, i32 uid2);
i32 xt_android_cert_uid(i32 uid, u8* out, i32 max);
i32 xt_android_cert_package(u8* pkg, u8* out, i32 max);
extern pointer xt_android_hook_bind;
extern pointer xt_android_hook_connected;
extern pointer xt_android_hook_disconnected;

typedef pointer _xTaBindHook_t(pointer env, u8* name);
typedef void _xTaConnHook_t(pointer env, i32 id, pointer binder);
typedef void _xTaDiscHook_t(i32 id);

typedef bool _xTaByteAlloc_t(pointer data, i32 length, u8** outBuffer);

// ── The NDK Binder calls, looked up once ────────────────────────────────────

typedef pointer _xTaClassDefine_t(u8* desc, pointer onCreate, pointer onDestroy, pointer onTransact);
typedef pointer _xTaNew_t(pointer clazz, pointer args);
typedef bool _xTaAssociate_t(pointer binder, pointer clazz);
typedef i32 _xTaPrepare_t(pointer binder, pointer* inParcel);
typedef i32 _xTaTransact_t(pointer binder, u32 code, pointer* inParcel, pointer* outParcel, u32 flags);
typedef void _xTaDecStrong_t(pointer binder);
typedef i32 _xTaLinkToDeath_t(pointer binder, pointer recipient, pointer cookie);
typedef i32 _xTaUnlinkToDeath_t(pointer binder, pointer recipient, pointer cookie);
typedef pointer _xTaRecipientNew_t(pointer onDied);
typedef void _xTaRecipientDelete_t(pointer r);
typedef void _xTaOnDied_t(pointer cookie);
typedef u32 _xTaCfg_t(void);
typedef pointer _xTaGetUserData_t(pointer binder);
typedef pointer _xTaToJava_t(pointer env, pointer binder);
typedef pointer _xTaFromJava_t(pointer env, pointer binder);
typedef void _xTaParcelDelete_t(pointer p);
typedef i32 _xTaWriteI32_t(pointer p, i32 v);
typedef i32 _xTaReadI32_t(pointer p, i32* v);
typedef i32 _xTaWriteBytes_t(pointer p, u8* a, i32 n);
typedef i32 _xTaReadBytes_t(pointer p, pointer data, _xTaByteAlloc_t* alloc);
typedef i32 _xTaWriteFd_t(pointer p, i32 fd);
typedef i32 _xTaReadFd_t(pointer p, i32* fd);

class IPCAndroidLib
    {
    pointer _h;
    _xTaClassDefine_t* classDefine;
    _xTaNew_t* newBinder;
    _xTaAssociate_t* associateClass;
    _xTaPrepare_t* prepareTransaction;
    _xTaTransact_t* transact;
    _xTaDecStrong_t* decStrong;
    _xTaLinkToDeath_t* linkToDeath;
    _xTaUnlinkToDeath_t* unlinkToDeath;
    _xTaRecipientNew_t* recipientNew;
    _xTaRecipientDelete_t* recipientDelete;
    _xTaCfg_t* getCallingUid;
    _xTaCfg_t* getCallingPid;
    _xTaGetUserData_t* getUserData;
    _xTaToJava_t* toJavaBinder;
    _xTaFromJava_t* fromJavaBinder;
    _xTaParcelDelete_t* parcelDelete;
    _xTaWriteI32_t* writeI32;
    _xTaReadI32_t* readI32;
    _xTaWriteBytes_t* writeBytes;
    _xTaReadBytes_t* readBytes;
    _xTaWriteFd_t* writeFd;
    _xTaReadFd_t* readFd;

    static pointer _sym(pointer h, u8* name)
        {
        return dlsym(h, name);
        }

    static IPCAndroidLib* open(void)
        {
        pointer h = dlopen((u8*)"libbinder_ndk.so", (i32)2);       // RTLD_NOW
        if (h == (pointer)0)
            return (IPCAndroidLib*)0;
        IPCAndroidLib* l = new IPCAndroidLib();
        l._h = h;
        l.classDefine = (_xTaClassDefine_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_Class_define");
        l.newBinder = (_xTaNew_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_new");
        l.associateClass = (_xTaAssociate_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_associateClass");
        l.prepareTransaction = (_xTaPrepare_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_prepareTransaction");
        l.transact = (_xTaTransact_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_transact");
        l.decStrong = (_xTaDecStrong_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_decStrong");
        l.linkToDeath = (_xTaLinkToDeath_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_linkToDeath");
        l.unlinkToDeath = (_xTaUnlinkToDeath_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_unlinkToDeath");
        l.recipientNew = (_xTaRecipientNew_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_DeathRecipient_new");
        l.recipientDelete = (_xTaRecipientDelete_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_DeathRecipient_delete");
        l.getCallingUid = (_xTaCfg_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_getCallingUid");
        l.getCallingPid = (_xTaCfg_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_getCallingPid");
        l.getUserData = (_xTaGetUserData_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_getUserData");
        l.toJavaBinder = (_xTaToJava_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_toJavaBinder");
        l.fromJavaBinder = (_xTaFromJava_t*)IPCAndroidLib._sym(h, (u8*)"AIBinder_fromJavaBinder");
        l.parcelDelete = (_xTaParcelDelete_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_delete");
        l.writeI32 = (_xTaWriteI32_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_writeInt32");
        l.readI32 = (_xTaReadI32_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_readInt32");
        l.writeBytes = (_xTaWriteBytes_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_writeByteArray");
        l.readBytes = (_xTaReadBytes_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_readByteArray");
        l.writeFd = (_xTaWriteFd_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_writeParcelFileDescriptor");
        l.readFd = (_xTaReadFd_t*)IPCAndroidLib._sym(h, (u8*)"AParcel_readParcelFileDescriptor");
        if (l.classDefine == (_xTaClassDefine_t*)0 || l.newBinder == (_xTaNew_t*)0
            || l.associateClass == (_xTaAssociate_t*)0 || l.prepareTransaction == (_xTaPrepare_t*)0
            || l.transact == (_xTaTransact_t*)0 || l.decStrong == (_xTaDecStrong_t*)0
            || l.linkToDeath == (_xTaLinkToDeath_t*)0 || l.unlinkToDeath == (_xTaUnlinkToDeath_t*)0
            || l.recipientNew == (_xTaRecipientNew_t*)0 || l.recipientDelete == (_xTaRecipientDelete_t*)0
            || l.getCallingUid == (_xTaCfg_t*)0 || l.getCallingPid == (_xTaCfg_t*)0
            || l.getUserData == (_xTaGetUserData_t*)0 || l.toJavaBinder == (_xTaToJava_t*)0
            || l.fromJavaBinder == (_xTaFromJava_t*)0 || l.parcelDelete == (_xTaParcelDelete_t*)0
            || l.writeI32 == (_xTaWriteI32_t*)0 || l.readI32 == (_xTaReadI32_t*)0
            || l.writeBytes == (_xTaWriteBytes_t*)0 || l.readBytes == (_xTaReadBytes_t*)0
            || l.writeFd == (_xTaWriteFd_t*)0 || l.readFd == (_xTaReadFd_t*)0)
            return (IPCAndroidLib*)0;
        return l;
        }
    }

IPCAndroidLib* _ipc_android_lib;
i32 _ipc_android_tried;

// The allocator AParcel_readByteArray calls: into a fresh Data, whose bytes
// the parcel fills. A length beyond any message limit is refused.
bool _ipcAndroidByteAlloc(pointer data, i32 len, u8** out)
    {
    if (data == (pointer)0 || out == (u8**)0)
        return false;
    if (len < (i32)0 || len > (i32)$10000000)
        return false;
    Data* d = Data.withLength((u64)len);
    *(Data**)data = d;
    out[0] = len == (i32)0 ? (u8*)0 : d.bytes();
    return true;
    }

// ── The wire: one IPCMessage in a parcel ────────────────────────────────────

class IPCAndroidWire
    {
    // Writes `m`'s frame, then its SharedBuffer descriptors as parcel file
    // descriptors (SharedBuffer._takeFd, each sender's buffer emptied). 0
    // when it went, 2 for more buffers than a message carries, 3 when no
    // region could be made for one (nothing is sent), 4 when the parcel
    // refused a write. The descriptors are closed here: the parcel holds its
    // own copies.
    static i32 put(pointer parcel, IPCAndroidLib* l, u16 kind, u64 id, u32 method, Data* payload)
        {
        IPCMessage* m = IPCMessage.make(kind, id, method, payload);
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            return (i32)2;
        i32 fds[64];                    // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            {
            fds[i] = ((SharedBuffer*)bs.get(i))._takeFd();
            if (fds[i] < (i32)0)
                {
                for (u32 j = (u32)0; j < i; j++)
                    close(fds[j]);
                return (i32)3;
                }
            }
        m.descriptors = nb;
        Data* framed = m.encode();      // a secret payload's frame is secret storage too
        bool ok = l.writeI32(parcel, (i32)nb) == (i32)0
               && l.writeBytes(parcel, framed.length() == (u32)0 ? (u8*)0 : framed.bytes(),
                               (i32)framed.length()) == (i32)0;
        for (u32 i = (u32)0; ok && i < nb; i++)
            ok = l.writeFd(parcel, fds[i]) == (i32)0;
        for (u32 i = (u32)0; i < nb; i++)
            close(fds[i]);
        return ok ? (i32)0 : (i32)4;
        }

    // Why put returned 2 or 3.
    static IPCError* _cannotSend(i32 rc)
        {
        return IPCError.withC(IPCError.tooLarge(), rc == (i32)3
            ? "IPC: a SharedBuffer could not be sent: no shared memory could be made for it"
            : "IPC: a message carries at most 64 SharedBuffers on Android");
        }

    // One message from the parcel, its descriptors as read-only SharedBuffers
    // beside the payload; null with `why` when malformed (descriptors closed).
    static IPCMessage* take(pointer parcel, IPCAndroidLib* l, IPCError** why)
        {
        i32 nf = (i32)0;
        if (l.readI32(parcel, &nf) != (i32)0 || nf < (i32)0 || nf > (i32)IPCMessage.maxDescriptors())
            {
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message");
            return (IPCMessage*)0;
            }
        Data* frame = (Data*)0;
        if (l.readBytes(parcel, (pointer)&frame, &_ipcAndroidByteAlloc) != (i32)0 || frame == (Data*)0)
            {
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message");
            return (IPCMessage*)0;
            }
        i32 fds[64];                    // IPCMessage.maxDescriptors()
        u32 n = (u32)nf;
        for (u32 i = (u32)0; i < n; i++)
            {
            fds[i] = (i32)-1;
            if (l.readFd(parcel, &fds[i]) != (i32)0 || fds[i] < (i32)0)
                {
                for (u32 j = (u32)0; j < i; j++)
                    close(fds[j]);
                why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer descriptor did not arrive");
                return (IPCMessage*)0;
                }
            }
        IPCMessage* m = IPCMessage.decode(frame.bytes(), frame.length(), n, why);
        if (IPCMessage.holdsSecret(frame.bytes(), frame.length()))
            Memory.wipe((pointer)frame.bytes(), (u64)frame.length());
        if (m == (IPCMessage*)0)
            {
            for (u32 i = (u32)0; i < n; i++)
                close(fds[i]);
            return (IPCMessage*)0;
            }
        if (n > (u32)0)
            {
            Array* regions = IPCAndroidWire._regions(fds, n, why);
            if (regions == (Array*)0)
                return (IPCMessage*)0;
            m.payload = (Data*)IPCPayload.with(m.payload, regions);
            }
        return m;
        }

    // The descriptors that came with a message, as read-only SharedBuffers;
    // null with `why` when one is not protected read-only (all closed).
    static Array* _regions(i32* fds, u32 n, IPCError** why)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < n; i++)
            {
            SharedBuffer* b = SharedBuffer._fromFd(fds[i]);
            if (b == (SharedBuffer*)0)
                {
                for (u32 j = i + (u32)1; j < n; j++)
                    close(fds[j]);
                why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer that is not protected read-only");
                return (Array*)0;
                }
            out.add((Object*)b);
            }
        return out;
        }
    }

// ── What the other side is ──────────────────────────────────────────────────

// The peer, checked before any message is acted on: on the client the worker
// package (`_worker` false), on the worker the calling UID (`_worker` true).
// The default on both sides is the same package signing certificate.
class IPCAndroidPeer
    {
    bool _worker;       // checking a client on the worker (by UID)
    i32 _uid;           // the client's UID
    String* _pkg;       // the worker's package name

    static String* _hex(i32 n, u8* b)
        {
        return Sha256.hex(b, (u32)n);
        }

    // The peer's signing certificate as lowercase hex, or null.
    String* _certHex(void)
        {
        u8 buf[8192];
        i32 n = _worker ? xt_android_cert_uid(_uid, &buf[0], (i32)8192)
                        : xt_android_cert_package(_pkg.cString(), &buf[0], (i32)8192);
        if (n <= (i32)0)
            return (String*)0;
        return IPCAndroidPeer._hex(n, &buf[0]);
        }

    String* _myCertHex(void)
        {
        u8 buf[8192];
        i32 n = xt_android_cert_uid(xt_android_my_uid(), &buf[0], (i32)8192);
        if (n <= (i32)0)
            return (String*)0;
        return IPCAndroidPeer._hex(n, &buf[0]);
        }

    i32 _peerUid(void)
        {
        return _worker ? _uid : xt_android_uid_for_package(_pkg.cString());
        }

    String* _defaultWhy(void)
        {
        if (_worker)
            {
            if (xt_android_same_signature(_uid, xt_android_my_uid()) != (i32)0)
                return (String*)0;
            return String.withCString("its signing certificate is not this worker's");
            }
        String* mine = _myCertHex();
        String* theirs = _certHex();
        if (mine == (String*)0 || theirs == (String*)0)
            return String.withCString("its signing certificate cannot be read");
        if (mine.equals(theirs))
            return (String*)0;
        return String.withCString("its signing certificate is not this client's");
        }

    static bool _isHex32(String* s)
        {
        if (s.byteLength() != (u32)64)
            return false;
        for (u32 i = (u32)0; i < (u32)64; i++)
            {
            u8 c = s.byteAt(i);
            bool ok = (c >= (u8)'0' && c <= (u8)'9') || (c >= (u8)'a' && c <= (u8)'f')
                   || (c >= (u8)'A' && c <= (u8)'F');
            if (!ok)
                return false;
            }
        return true;
        }

    // Why the peer does not meet `r`, or null when it does. `r` nil is the
    // platform's default.
    String* why(IPCRequirement* r)
        {
        if (r == (IPCRequirement*)0)
            return _defaultWhy();
        String* what = r.kind();
        if (what.equals(String.withCString("none")))
            return (String*)0;
        if (what.equals(String.withCString("sameUser")))
            {
            i32 me = xt_android_my_uid();
            i32 them = _peerUid();
            if (me < (i32)0 || them < (i32)0)
                return String.withCString("its user cannot be read");
            return me / (i32)100000 == them / (i32)100000 ? (String*)0
                 : String.withCString("it runs as another user");
            }
        if (what.equals(String.withCString("signingCertificate")))
            {
            if (!IPCAndroidPeer._isHex32(r.value()))
                return String.withCString("signingCertificate wants a SHA-256 hex digest");
            String* h = _certHex();
            if (h == (String*)0)
                return String.withCString("its signing certificate cannot be read");
            return h.equals(r.value().lowercased()) ? (String*)0
                 : String.withFormat("its signing certificate's SHA-256 is %s, not %s", h.cString(), r.value().cString());
            }
        if (what.equals(String.withCString("and")))
            {
            String* a = why(r._a);
            return a != (String*)0 ? a : why(r._b);
            }
        if (what.equals(String.withCString("or")))
            {
            String* a = why(r._a);
            if (a == (String*)0)
                return (String*)0;
            String* b = why(r._b);
            return b == (String*)0 ? (String*)0 : String.withFormat("%s; and %s", a.cString(), b.cString());
            }
        return String.withFormat("IPCRequirement.%s is not available on Android", what.cString());
        }
    }

// ── The worker's binder ─────────────────────────────────────────────────────

// One served name: its IPCServed and requirement, the AIBinder created for
// it, and the calling UIDs already accepted.
class IPCAndroidServed
    {
    IPCServed* svc;
    IPCRequirement* req;
    pointer binder;
    Array* okUids;      // Number

    // Why a client with `uid` does not meet the requirement; null when it
    // does. The answer is kept per UID.
    String* whyFor(i32 uid)
        {
        for (u32 i = (u32)0; i < okUids.count(); i++)
            if (((Number*)okUids.get(i)).asI32() == uid)
                return (String*)0;
        IPCAndroidPeer* p = new IPCAndroidPeer();
        p._worker = true;
        p._uid = uid;
        String* why = p.why(req);
        if (why == (String*)0)
            okUids.add((Object*)Number.withI32(uid));
        return why;
        }
    }

Map* _ipc_android_served;   // name -> IPCAndroidServed
pointer _ipc_android_class; // AIBinder_Class, once
Map* _ipc_android_conns;    // id (Number) -> IPCAndroidTransport
i32 _ipc_android_nextId;

class IPCAndroidReply
    {
    Mutex* _lock;
    Sem* _wake;
    Data* payload;
    Error* err;
    bool done;

    static IPCAndroidReply* make(void)
        {
        IPCAndroidReply* r = new IPCAndroidReply();
        r._lock = new Mutex();
        r._wake = Sem.withCount((i32)0);
        return r;
        }

    void set(Data* d, Error* e)
        {
        _lock.lock();
        if (!done)
            {
            done = true;
            payload = d;
            err = e;
            _lock.unlock();
            _wake.post();
            return;
            }
        _lock.unlock();
        }
    }

class IPCAndroidTransport : IPCTransport
    {
    IPCConnection* _owner;
    String* _name;
    IPCRequirement* _req;
    i32 _id;
    pointer _jconn;         // the ServiceConnection, a global ref
    pointer _binder;        // AIBinder*, one strong ref
    Mutex* _lock;
    Sem* _wake;             // connected, or the bind failed
    i32 _result;            // 0 waiting, 1 connected, -1 failed/refused
    bool _connected;
    bool _closed;
    bool _helloDone;
    bool _dead;             // death reported: onInterrupted once
    u64 _nextId;
    OperationQueue* _q;

    void _onConnected(pointer env, pointer binder)
        {
        IPCAndroidLib* l = _ipc_android_lib;
        pointer b = (pointer)0;
        if (binder != (pointer)0 && l != (IPCAndroidLib*)0)
            {
            _xTaFromJava_t* fj = l.fromJavaBinder;
            b = fj(env, binder);
            }
        _lock.lock();
        if (_closed || b == (pointer)0)
            {
            _result = (i32)-1;
            _connected = false;
            _lock.unlock();
            _wake.post();
            return;
            }
        _binder = b;
        _connected = true;
        _result = (i32)1;
        _lock.unlock();
        _wake.post();
        }

    void _onDisconnected(void)
        {
        _lock.lock();
        bool had = _binder != (pointer)0;
        _binder = (pointer)0;
        _connected = false;
        Sem* wk = _wake;
        _lock.unlock();
        if (wk != (Sem*)0)
            wk.post();          // a bind still waiting stops here
        if (had && _helloDone && !_dead)
            _dead = true;
            // the death is reported by the call in flight or the next one
        }

    // Creates the connection and starts the bind; false with c failed.
    bool _bindNow(IPCConnection* c)
        {
        if (_jconn != (pointer)0)
            {
            xt_android_unbind(_jconn);
            xt_android_drop(_jconn);
            _jconn = (pointer)0;
            }
        _lock.lock();
        _binder = (pointer)0;
        _connected = false;
        _result = (i32)0;
        _lock.unlock();
        _wake = Sem.withCount((i32)0);
        _jconn = xt_android_make_connection(_id);
        if (_jconn == (pointer)0)
            {
            // No bootstrap dex in this APK (it was built without --ipc-peer or
            // --ipc-service): no other process's worker is reachable, so
            // nothing serves the name.
            c._fail(IPC._nothingServes(_name));
            return false;
            }
        i32 r = xt_android_bind(_jconn, _name.cString());
        if (r == (i32)-1)
            {
            c._fail(IPCError.withC(IPCError.authenticationFailed(), "IPC: the worker's service refused the signature permission"));
            return false;
            }
        if (r != (i32)1)
            {
            c._fail(IPC._nothingServes(_name));
            return false;
            }
        // The system calls back on its main thread; wait here for it.
        u32 waited = (u32)0;
        while (waited < (u32)30000)
            {
            if (_wake.tryWait())
                break;
            Thread.sleepMs((u32)5);
            waited = waited + (u32)5;
            }
        _lock.lock();
        bool ok = _connected && _binder != (pointer)0;
        pointer bb = _binder;
        _lock.unlock();
        if (!ok)
            {
            bool never = waited >= (u32)30000;
            c._fail(never ? IPCError.withC(IPCError.timedOut(), "IPC: the worker did not start")
                          : IPC._nothingServes(_name));
            return false;
            }
        // A transaction needs a class on both sides: the client's binder is a
        // Java BinderProxy, so it is associated with the IPC class here. The
        // check is a transaction to the service's descriptor.
        IPCAndroidLib* l = _ipc_android_lib;
        if (_ipc_android_class == (pointer)0 || l == (IPCAndroidLib*)0)
            {
            c._fail(IPCError.withC(IPCError.decodeFailed(), "IPC: the worker's binder class could not be made"));
            return false;
            }
        _xTaAssociate_t* ac = l.associateClass;
        if (!ac(bb, _ipc_android_class))
            {
            _lock.lock();
            _binder = (pointer)0;
            _connected = false;
            _lock.unlock();
            c._fail(IPCError.withC(IPCError.authenticationFailed(),
                "IPC: the worker's service is not an org.compile_xc.IPC binder"));
            return false;
            }
        return true;
        }

    // The worker's package certificate against `_req` (or the default).
    IPCError* _checkWorker(void)
        {
        IPCAndroidPeer* p = new IPCAndroidPeer();
        p._worker = false;
        p._pkg = _name;
        String* why = p.why(_req);
        if (why == (String*)0)
            return (IPCError*)0;
        return IPCError.with(IPCError.authenticationFailed(),
                             String.withFormat("IPC: the worker fails the requirement: %s", why.cString()));
        }

    // A message out, its answer delivered to p. Runs on the connection's
    // queue thread: a Binder transaction blocks for its reply.
    void _doSend(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        IPCAndroidLib* l = _ipc_android_lib;
        if (_closed || l == (IPCAndroidLib*)0)
            return;
        _lock.lock();
        bool rebuilding = _binder == (pointer)0;
        _lock.unlock();
        if (rebuilding)
            {
            if (_dead)
                _owner._interrupted();
            if (!_bindNow(c))
                {
                _lock.lock();
                IPCError* why = c._why != (IPCError*)0 ? c._why
                              : IPCError.withC(IPCError.interrupted(), "IPC: the worker went away");
                _lock.unlock();
                _owner._replied(p, (Data*)0, (Error*)why);
                return;
                }
            IPCError* bad = _checkWorker();
            if (bad != (IPCError*)0)
                {
                _owner._replied(p, (Data*)0, (Error*)bad);
                c._fail(bad);
                return;
                }
            }
        _lock.lock();
        pointer b = _binder;
        _lock.unlock();
        u64 id = (u64)0;
        if (p.hasDone)
            {
            _nextId = _nextId + (u64)1;
            id = _nextId;
            }
        pointer inP = (pointer)0;
        _xTaPrepare_t* prep = l.prepareTransaction;
        i32 st = prep(b, &inP);
        if (st != (i32)0 || inP == (pointer)0)
            {
            _owner._replied(p, (Data*)0, (Error*)IPCError.with(IPCError.interrupted(), String.withFormat("IPC: the transaction could not be prepared (%d)", st)));
            return;
            }
        i32 rc = IPCAndroidWire.put(inP, l, kind, id, p.method, payload);
        if (rc != (i32)0)
            {
            l.parcelDelete(inP);
            if (rc >= (i32)2)
                _owner._replied(p, (Data*)0, (Error*)IPCAndroidWire._cannotSend(rc));
            else
                _owner._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.interrupted(), "IPC: the worker went away"));
            return;
            }
        pointer outP = (pointer)0;
        // Code 1 asks for the answer; code 2 is a call without one (the worker
        // queues it and returns without writing an answer). Both are
        // synchronous transactions: the worker queues the call before the
        // transaction returns, so calls keep their order. A FLAG_ONEWAY
        // transaction could be handled after a later call's, as the worker's
        // binder threads run concurrently.
        u32 code = p.hasDone ? (u32)1 : (u32)2;
        st = l.transact(b, code, &inP, &outP, (u32)0);
        if (st != (i32)0)
            {
            if (outP != (pointer)0)
                l.parcelDelete(outP);
            if (st == (i32)-1)                          // STATUS_PERMISSION_DENIED
                {
                IPCError* e = IPCError.withC(IPCError.authenticationFailed(),
                    "IPC: the worker refused this program: it does not meet the worker's requirement");
                _owner._replied(p, (Data*)0, (Error*)e);
                c._fail(e);
                return;
                }
            // The worker died, or the transaction could not go: interrupted.
            _lock.lock();
            _binder = (pointer)0;
            _connected = false;
            _lock.unlock();
            IPCError* e = IPCError.with(IPCError.interrupted(),
                String.withFormat("IPC: the worker went away during the call (%d)", st));
            _owner._replied(p, (Data*)0, (Error*)e);
            if (_helloDone && !_dead)
                {
                _dead = true;
                _owner._interrupted();
                }
            return;
            }
        if (!p.hasDone)
            {
            if (outP != (pointer)0)
                l.parcelDelete(outP);
            return;
            }
        if (outP == (pointer)0)
            {
            _owner._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: the worker sent no answer"));
            return;
            }
        IPCError* why = (IPCError*)0;
        IPCMessage* m = IPCAndroidWire.take(outP, l, &why);
        l.parcelDelete(outP);
        _dead = false;
        if (m == (IPCMessage*)0)
            {
            _owner._replied(p, (Data*)0, (Error*)(why != (IPCError*)0 ? why
                : IPCError.withC(IPCError.decodeFailed(), "IPC: the worker's answer is not one")));
            return;
            }
        if (m.kind == IPCMessage.error())
            {
            _owner._replied(p, (Data*)0, (Error*)_ipc_errorFrom(m.payload));
            return;
            }
        u16 want = kind == IPCMessage.hello() ? IPCMessage.helloAck() : IPCMessage.reply();
        if (m.kind != want)
            {
            _owner._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(),
                "IPC: the worker answered with the wrong kind of message"));
            return;
            }
        _owner._replied(p, m.payload, (Error*)0);
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        IPCAndroidTransport* t = self;
        _q.addBlock(block void(void) { t._doSend(c, p, kind, payload); });
        }

    void close(void)
        {
        _lock.lock();
        if (_closed)
            {
            _lock.unlock();
            return;
            }
        _closed = true;
        pointer b = _binder;
        _binder = (pointer)0;
        pointer jc = _jconn;
        _jconn = (pointer)0;
        _lock.unlock();
        if (jc != (pointer)0)
            {
            xt_android_unbind(jc);
            xt_android_drop(jc);
            }
        if (b != (pointer)0 && _ipc_android_lib != (IPCAndroidLib*)0)
            {
            _xTaDecStrong_t* ds = _ipc_android_lib.decStrong;
            ds(b);
            }
        }
    }

// ── The hooks the glue calls ─────────────────────────────────────────────────

pointer _ipcAndroidHookBind(pointer env, u8* name)
    {
    String* nm = String.withCString(name);
    u32 waited = (u32)0;
    while (waited < (u32)10000)
        {
        // The hook is installed as soon as _init has opened the library, which
        // can be before serve has made its binder: wait for it rather than
        // answer null, which would fail the bind.
        IPCAndroidLib* l = _ipc_android_lib;
        if (l != (IPCAndroidLib*)0 && _ipc_android_served != (Map*)0)
            {
            IPCAndroidServed* sv = (IPCAndroidServed*)_ipc_android_served.get((Hashable*)nm);
            if (sv != (IPCAndroidServed*)0 && sv.binder != (pointer)0)
                {
                _xTaToJava_t* tj = l.toJavaBinder;
                return tj(env, sv.binder);
                }
            }
        Thread.sleepMs((u32)5);
        waited = waited + (u32)5;
        }
    return (pointer)0;
    }

void _ipcAndroidHookConnected(pointer env, i32 id, pointer binder)
    {
    if (_ipc_android_conns == (Map*)0)
        return;
    IPCAndroidTransport* t = (IPCAndroidTransport*)_ipc_android_conns.get((Hashable*)Number.withI32(id));
    if (t != (IPCAndroidTransport*)0)
        t._onConnected(env, binder);
    }

void _ipcAndroidHookDisconnected(i32 id)
    {
    if (_ipc_android_conns == (Map*)0)
        return;
    IPCAndroidTransport* t = (IPCAndroidTransport*)_ipc_android_conns.get((Hashable*)Number.withI32(id));
    if (t != (IPCAndroidTransport*)0)
        t._onDisconnected();
    }

// ── The worker's onTransact ──────────────────────────────────────────────────

pointer _ipcAndroidOnCreate(pointer args)
    {
    return args;
    }

void _ipcAndroidOnDestroy(pointer userData)
    {
    (void)userData;
    }

// A reply's answer as one IPCMessage in the out parcel.
void _ipcAndroidWriteAnswer(pointer outP, IPCAndroidLib* l, u16 kind, u64 id, Data* payload)
    {
    i32 rc = IPCAndroidWire.put(outP, l, kind, id, (u32)0, payload);
    if (rc >= (i32)2)
        IPCAndroidWire.put(outP, l, IPCMessage.error(), id, (u32)0,
                           Coder.archive((Object*)IPCAndroidWire._cannotSend(rc), (u8)0));
    }

i32 _ipcAndroidOnTransact(pointer binder, u32 code, pointer inP, pointer outP)
    {
    IPCAndroidLib* l = _ipc_android_lib;
    if (l == (IPCAndroidLib*)0)
        return (i32)-1;
    _xTaGetUserData_t* gud = l.getUserData;
    IPCAndroidServed* sv = (IPCAndroidServed*)gud(binder);
    if (sv == (IPCAndroidServed*)0)
        return (i32)-22;                // -EINVAL
    _xTaCfg_t* cu = l.getCallingUid;
    _xTaCfg_t* cp = l.getCallingPid;
    i32 uid = (i32)cu();
    i32 pid = (i32)cp();
    String* refused = sv.whyFor(uid);
    if (refused != (String*)0)
        return (i32)-1;                 // STATUS_PERMISSION_DENIED
    IPCError* why = (IPCError*)0;
    IPCMessage* m = IPCAndroidWire.take(inP, l, &why);
    if (m == (IPCMessage*)0)
        {
        if (code == (u32)1)
            _ipcAndroidWriteAnswer(outP, l, IPCMessage.error(), (u64)0,
                Coder.archive((Object*)IPCError.from(why), (u8)0));
        return (i32)0;
        }
    if (m.kind == IPCMessage.hello())
        {
        _ipcAndroidWriteAnswer(outP, l, IPCMessage.helloAck(), m.callId,
            IPC._helloRecord(sv.svc.iface));
        return (i32)0;
        }
    if (m.kind != IPCMessage.call())
        {
        if (code == (u32)1)
            _ipcAndroidWriteAnswer(outP, l, IPCMessage.error(), m.callId,
                Coder.archive((Object*)IPCError.withC(IPCError.decodeFailed(),
                    "IPC: a client sent a message that is not a call"), (u8)0));
        return (i32)0;
        }
    IPCClient* who = IPCClient.make(pid, (u32)uid);
    IPCReplier* r = new IPCReplier();
    bool wants = code == (u32)1;
    r._wantsReply = wants;
    r._limits = sv.svc.limits;
    IPCAndroidReply* aw = IPCAndroidReply.make();
    r._out = block void(Data* d, Error* e) { aw.set(d, e); };
    u32 method = m.method;
    Data* payload = IPCPayload.limited(m.payload, sv.svc.limits);
    IPCServed* s = sv.svc;
    s.queue.addBlock(block void(void) {
        IPCDispatch_t^ d = s.iface.dispatch;
        if (d)
            IPC._dispatch(d, s.impl, method, payload, r, who);
        });
    if (!wants)
        return (i32)0;
    // The implementation answers on the service's queue; wait for it here,
    // on the Binder thread, and write the answer into the out parcel.
    u32 waited = (u32)0;
    while (waited < (u32)120000)
        {
        if (aw._wake.tryWait())
            break;
        Thread.sleepMs((u32)2);
        waited = waited + (u32)2;
        }
    aw._lock.lock();
    bool got = aw.done;
    Data* d = aw.payload;
    Error* e = aw.err;
    aw._lock.unlock();
    if (!got)
        _ipcAndroidWriteAnswer(outP, l, IPCMessage.error(), m.callId,
            Coder.archive((Object*)IPCError.withC(IPCError.noReply(),
                "IPC: the worker dropped the reply without answering"), (u8)0));
    else if (e != (Error*)0)
        _ipcAndroidWriteAnswer(outP, l, IPCMessage.error(), m.callId,
            Coder.archive((Object*)IPCError.from(e), (u8)0));
    else
        _ipcAndroidWriteAnswer(outP, l, IPCMessage.reply(), m.callId, d);
    return (i32)0;
    }

// ── Connecting, serving, installing ─────────────────────────────────────────

class IPCAndroid
    {
    static void _init(void)
        {
        if (_ipc_android_lib == (IPCAndroidLib*)0 && _ipc_android_tried == (i32)0)
            {
            _ipc_android_tried = (i32)1;
            _ipc_android_lib = IPCAndroidLib.open();
            }
        if (_ipc_android_class == (pointer)0 && _ipc_android_lib != (IPCAndroidLib*)0)
            {
            _xTaClassDefine_t* def = _ipc_android_lib.classDefine;
            _ipc_android_class = def((u8*)"org.compile_xc.IPC", (pointer)&_ipcAndroidOnCreate,
                                     (pointer)&_ipcAndroidOnDestroy, (pointer)&_ipcAndroidOnTransact);
            }
        if (_ipc_android_served == (Map*)0)
            _ipc_android_served = new Map();
        if (_ipc_android_conns == (Map*)0)
            _ipc_android_conns = new Map();
        // The hooks come last, once everything they use is in place.
        if (xt_android_hook_bind == (pointer)0)
            {
            xt_android_hook_bind = (pointer)&_ipcAndroidHookBind;
            xt_android_hook_connected = (pointer)&_ipcAndroidHookConnected;
            xt_android_hook_disconnected = (pointer)&_ipcAndroidHookDisconnected;
            }
        }

    static void serve(IPCServed* s, IPCRequirement* clients)
        {
        IPCAndroid._init();
        IPCAndroidLib* l = _ipc_android_lib;
        if (l == (IPCAndroidLib*)0)
            return;             // no AIBinder here: the in-process registry still serves
        if (_ipc_android_class == (pointer)0)
            {
            _xTaClassDefine_t* def = l.classDefine;
            _ipc_android_class = def((u8*)"org.compile_xc.IPC", (pointer)&_ipcAndroidOnCreate,
                                     (pointer)&_ipcAndroidOnDestroy, (pointer)&_ipcAndroidOnTransact);
            }
        if (_ipc_android_class == (pointer)0)
            return;
        IPCAndroidServed* sv = new IPCAndroidServed();
        sv.svc = s;
        sv.req = clients;
        sv.okUids = new Array();
        _xTaNew_t* nb = l.newBinder;
        sv.binder = nb(_ipc_android_class, (pointer)sv);
        if (sv.binder != (pointer)0)
            _ipc_android_served.set((Hashable*)s.name, (Object*)sv);
        }

    static void connect(IPCConnection* c, String* name, IPCRequirement* worker)
        {
        IPCAndroid._init();
        IPCAndroidLib* l = _ipc_android_lib;
        if (l == (IPCAndroidLib*)0 || _ipc_android_class == (pointer)0)
            {
            c._fail(IPCError.withC(IPCError.notInstalled(), "IPC: Binder is not available on this device (Android 10 or later)"));
            return;
            }
        IPCAndroidTransport* t = new IPCAndroidTransport();
        t._owner = c;
        t._name = name;
        t._req = worker;
        t._lock = new Mutex();
        t._q = OperationQueue.serial();
        t._wake = Sem.withCount((i32)0);
        _ipc_android_nextId = _ipc_android_nextId + (i32)1;
        t._id = _ipc_android_nextId;
        _ipc_android_conns.set((Hashable*)Number.withI32(t._id), (Object*)t);
        c._transport = (IPCTransport*)t;
        if (!t._bindNow(c))
            return;
        IPCError* bad = t._checkWorker();
        if (bad != (IPCError*)0)
            {
            c._fail(bad);
            return;
            }
        c._handshake();
        t._helloDone = true;
        }

    static void installError(void) throws
        {
        throw IPCError.withC(IPCError.notInstalled(),
            "IPC.install: an Android worker is its APK's <service>; there is nothing to install");
        }

    static void uninstallError(void) throws
        {
        throw IPCError.withC(IPCError.notInstalled(),
            "IPC.uninstall: an Android worker is its APK's <service>; there is nothing to install");
        }
    }

#endif
