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

// IPCUnix.xc — IPC's Linux transport: a Unix-domain stream socket.
//
// The worker listens at $XDG_RUNTIME_DIR/xc-ipc/<name>.sock (the directory
// IPCWin.xc — IPC between processes on Windows (#1792): a worker that is
// its own program, reached over a message-mode named pipe.
//
// The pipe is \\.\pipe\xc-ipc\<user SID>\<name>, so one user's names never
// meet another's. The worker makes it with a security descriptor that
// admits only the user it runs as (and SYSTEM), its first instance with
// FILE_FLAG_FIRST_PIPE_INSTANCE, so it never serves a pipe another process
// made first under that name, and rejects remote clients. Each IPC message
// is one pipe message: the 28-byte header and payload, then one 64-bit
// handle for each SharedBuffer, already duplicated into the reader's
// process.
//
// Each side names the other's process from the pipe
// (GetNamedPipeClientProcessId / GetNamedPipeServerProcessId) and opens it,
// keeping the handle for the connection's life: its user (the token's SID)
// and its image are checked against the requirement, and before each call
// the handle is checked to be the same, live process the pipe names.
//
// The worker serves a name it was started for: XC_IPC_SERVE names it.
// IPC.install records a worker (its path, SHA-256 and arguments) in
// %LOCALAPPDATA%\xc-ipc; a client that finds no worker starts the recorded
// one itself, hidden and detached, once its SHA-256 still matches, with the
// user's default environment and XC_IPC_SERVE.
//
// A system worker (IPCScope.system()) is a service under the Service Control
// Manager, run as its own virtual account (NT SERVICE\xc-ipc.<name>) unless
// installed to run as LocalSystem, reached over \\.\pipe\xc-ipc\system\<name>,
// which it makes owned by its own account. Its record is in
// %ProgramData%\xc-ipc, which only SYSTEM and the Administrators may write.
//
// IPC.xc imports this file on Windows; nothing else should.

#import "IPC.xc"
#import "Sha256.xc"
#import "Memory.xc"
#import "Thread.xc"
#import "Files.xc"

pointer CreateNamedPipeW(u16* name, u32 openMode, u32 pipeMode, u32 maxInstances, u32 outSize, u32 inSize, u32 timeout, pointer sa);
i32 ConnectNamedPipe(pointer pipe, pointer ov);
pointer CreateFileW(u16* name, u32 access, u32 share, pointer sa, u32 disposition, u32 flags, pointer templ);
i32 ReadFile(pointer h, pointer buf, u32 n, u32* got, pointer ov);
i32 WriteFile(pointer h, pointer buf, u32 n, u32* put, pointer ov);
i32 GetOverlappedResult(pointer h, pointer ov, u32* n, i32 wait);
i32 CancelIoEx(pointer h, pointer ov);
pointer CreateEventW(pointer sa, i32 manual, i32 initial, u16* name);
i32 CloseHandle(pointer h);
u32 GetLastError(void);
i32 SetNamedPipeHandleState(pointer pipe, u32* mode, u32* maxCollect, u32* timeout);
i32 GetNamedPipeClientProcessId(pointer pipe, u32* pid);
i32 GetNamedPipeServerProcessId(pointer pipe, u32* pid);
i32 WaitNamedPipeW(u16* name, u32 timeout);
pointer OpenProcess(u32 access, i32 inherit, u32 pid);
pointer GetCurrentProcess(void);
u32 GetCurrentProcessId(void);
i32 OpenProcessToken(pointer process, u32 access, pointer* token);
i32 GetTokenInformation(pointer token, u32 cls, pointer info, u32 n, u32* need);
i32 ConvertSidToStringSidA(pointer sid, u8** text);
i32 ConvertStringSecurityDescriptorToSecurityDescriptorW(u16* text, u32 revision, pointer* sd, u32* size);
i32 ConvertStringSidToSidA(u8* text, pointer* sid);
u32 SetEntriesInAclW(u32 count, pointer entries, pointer oldAcl, pointer* newAcl);
pointer LocalFree(pointer p);
i32 QueryFullProcessImageNameW(pointer process, u32 flags, u16* name, u32* size);
u32 WaitForSingleObject(pointer h, u32 ms);
i32 DuplicateHandle(pointer fromProcess, pointer h, pointer toProcess, pointer* out, u32 access, i32 inherit, u32 options);
i32 GetFileSizeEx(pointer file, i64* size);
i32 MultiByteToWideChar(u32 codePage, u32 flags, u8* s, i32 n, u16* w, i32 wn);
i32 WideCharToMultiByte(u32 codePage, u32 flags, u16* w, i32 wn, u8* s, i32 n, pointer dflt, pointer used);
u32 GetNamedSecurityInfoW(u16* name, u32 type, u32 info, pointer* owner, pointer* group, pointer* dacl, pointer* sacl, pointer* sd);
i32 GetAce(pointer acl, u32 index, pointer* ace);
pointer LoadLibraryA(u8* name);
pointer GetProcAddress(pointer module, u8* name);
i32 CreateProcessW(u16* app, u16* cmd, pointer pa, pointer ta, i32 inherit, u32 flags, pointer env, u16* dir, pointer si, pointer pi);
i32 TerminateProcess(pointer process, u32 code);
void Sleep(u32 ms);
u32 GetWindowsDirectoryW(u16* buf, u32 n);
pointer OpenSCManagerW(u16* machine, u16* db, u32 access);
pointer CreateServiceW(pointer scm, u16* name, u16* display, u32 access, u32 type, u32 start, u32 error, u16* path,
                       u16* group, u32* tag, u16* deps, u16* account, u16* password);
pointer OpenServiceW(pointer scm, u16* name, u32 access);
i32 StartServiceW(pointer svc, u32 argc, pointer argv);
i32 ControlService(pointer svc, u32 control, pointer status);
i32 DeleteService(pointer svc);
i32 CloseServiceHandle(pointer h);
i32 QueryServiceStatus(pointer svc, pointer status);
i32 ChangeServiceConfig2W(pointer svc, u32 level, pointer info);
i32 SetServiceObjectSecurity(pointer svc, u32 info, pointer sd);
i32 StartServiceCtrlDispatcherW(pointer table);
pointer RegisterServiceCtrlHandlerExW(u16* name, pointer proc, pointer ctx);
i32 SetServiceStatus(pointer h, pointer status);
i32 RegSetKeyValueW(pointer key, u16* sub, u16* value, u32 type, pointer data, u32 n);
i32 LookupAccountNameW(u16* system, u16* name, pointer sid, u32* sidLen, u16* domain, u32* domainLen, u32* use);
i32 CreateDirectoryW(u16* name, pointer sa);
i32 SetEvent(pointer h);
void SetLastError(u32 e);
i32 PeekNamedPipe(pointer h, pointer buf, u32 n, u32* read, u32* avail, u32* left);
i32 ImpersonateNamedPipeClient(pointer h);
i32 OpenThreadToken(pointer thread, u32 access, i32 asSelf, pointer* tok);
i32 RevertToSelf();
pointer GetCurrentThread();
void ExitProcess(u32 code);
i32 GetSecurityDescriptorDacl(pointer sd, i32* present, pointer* dacl, i32* defaulted);
u32 SetSecurityInfo(pointer h, u32 type, u32 info, pointer owner, pointer group, pointer dacl, pointer sacl);
u32 GetSecurityInfo(pointer h, u32 type, u32 info, pointer* owner, pointer* group, pointer* dacl, pointer* sacl, pointer* sd);
i32 DeleteFileW(u16* name);
typedef i32 _IPCWinEnv_t(pointer* env, pointer token, i32 inherit);
typedef i32 _IPCWinEnvFree_t(pointer env);

#define _IPCWIN_INVALID ((pointer)(i64)-1)
#define _IPCWIN_PENDING 997             // ERROR_IO_PENDING
#define _IPCWIN_MORE 234                // ERROR_MORE_DATA
#define _IPCWIN_CONNECTED 535           // ERROR_PIPE_CONNECTED
#define _IPCWIN_BUSY 231                // ERROR_PIPE_BUSY
#define _IPCWIN_CHUNK 65536

// ── Strings for the Windows calls ─────────────────────────────────────────

class IPCWinText
    {
    // s as UTF-16, NUL-terminated: the caller deletes it.
    static u16* wide(String* s)
        {
        i32 n = MultiByteToWideChar((u32)65001, (u32)0, s.cString(), (i32)-1, (u16*)0, (i32)0);
        u16* w = new u16[(u32)(n < (i32)1 ? (i32)1 : n)];
        w[0] = (u16)0;
        if (n > (i32)0)
            MultiByteToWideChar((u32)65001, (u32)0, s.cString(), (i32)-1, w, n);
        return w;
        }

    // UTF-16 w (NUL-terminated) as a String.
    static String* narrow(u16* w)
        {
        i32 n = WideCharToMultiByte((u32)65001, (u32)0, w, (i32)-1, (u8*)0, (i32)0, (pointer)0, (pointer)0);
        if (n <= (i32)0)
            return String.withCString("");
        u8* b = new u8[(u32)n];
        WideCharToMultiByte((u32)65001, (u32)0, w, (i32)-1, b, n, (pointer)0, (pointer)0);
        String* s = String.withCString(b);
        delete b;
        return s;
        }

    // A process's user, as a SID string, or null.
    static String* userOf(pointer process)
        {
        pointer tok = (pointer)0;
        if (OpenProcessToken(process, (u32)8, &tok) == (i32)0)    // TOKEN_QUERY
            return (String*)0;
        String* out = IPCWinText.userOfToken(tok);
        CloseHandle(tok);
        return out;
        }

    // A token's user, as a SID string, or null.
    static String* userOfToken(pointer tok)
        {
        u8 info[512];
        u32 need = (u32)0;
        String* out = (String*)0;
        if (GetTokenInformation(tok, (u32)1, (pointer)&info[0], (u32)512, &need) != (i32)0)   // TokenUser
            out = IPCWinText.sid(*(pointer*)(pointer)&info[0]);
        return out;
        }

    // A SID as its string form, or null.
    static String* sid(pointer psid)
        {
        u8* text = (u8*)0;
        if (psid == (pointer)0 || ConvertSidToStringSidA(psid, &text) == (i32)0)
            return (String*)0;
        String* s = String.withCString(text);
        LocalFree((pointer)text);
        return s;
        }
    }

// ── The pipe ──────────────────────────────────────────────────────────────

// One end of a connection, opened for overlapped I/O: a reader thread can
// wait in ReadFile while another thread writes (a handle opened for
// synchronous I/O would run the write only after the read).
class IPCWinPipe
    {
    pointer h;
    pointer rev;        // the reader's event
    pointer wev;        // the writers' event
    Mutex* wl;          // one writer at a time
    bool open;

    // Waits at most `ms` for the other end to have written something;
    // whether it has.
    bool waitData(u32 ms)
        {
        u32 avail = (u32)0;
        for (u32 i = (u32)0; i <= ms / (u32)10; i++)
            {
            if (PeekNamedPipe(h, (pointer)0, (u32)0, (u32*)0, &avail, (u32*)0) == (i32)0)
                return false;
            if (avail > (u32)0)
                return true;
            Sleep((u32)10);
            }
        return false;
        }

    static IPCWinPipe* of(pointer h)
        {
        IPCWinPipe* p = new IPCWinPipe();
        p.h = h;
        p.rev = CreateEventW((pointer)0, (i32)1, (i32)0, (u16*)0);
        p.wev = CreateEventW((pointer)0, (i32)1, (i32)0, (u16*)0);
        p.wl = new Mutex();
        p.open = true;
        return p;
        }

    // One overlapped operation, waited for: the bytes moved, or -1 when it
    // failed; *more is set when a message read did not fit.
    i64 _finish(i32 started, pointer ov, bool* more)
        {
        u32 n = (u32)0;
        *more = false;
        if (started == (i32)0)
            {
            u32 e = GetLastError();
            if (e == (u32)_IPCWIN_MORE)
                {
                *more = true;
                GetOverlappedResult(h, ov, &n, (i32)0);
                return (i64)n;
                }
            if (e != (u32)_IPCWIN_PENDING)
                return (i64)-1;
            }
        if (GetOverlappedResult(h, ov, &n, (i32)1) == (i32)0)
            {
            if (GetLastError() == (u32)_IPCWIN_MORE)
                {
                *more = true;
                return (i64)n;
                }
            return (i64)-1;
            }
        return (i64)n;
        }

    // Up to n bytes of the current message into b: the count, -1 when the
    // pipe has closed; *more when the message goes on.
    i64 readSome(u8* b, u32 n, bool* more)
        {
        u8 ov[32];
        Memory.wipe((pointer)&ov[0], (u64)32);
        *(pointer*)(pointer)&ov[24] = rev;
        u32 got = (u32)0;
        i32 r = ReadFile(h, (pointer)b, n, &got, (pointer)&ov[0]);
        return _finish(r, (pointer)&ov[0], more);
        }

    // A whole message; false when the pipe has closed.
    bool write(u8* b, u32 n)
        {
        if (!open)
            return false;
        wl.lock();
        u8 ov[32];
        Memory.wipe((pointer)&ov[0], (u64)32);
        *(pointer*)(pointer)&ov[24] = wev;
        u32 put = (u32)0;
        i32 r = WriteFile(h, (pointer)b, n, &put, (pointer)&ov[0]);
        bool more = false;
        i64 done = _finish(r, (pointer)&ov[0], &more);
        wl.unlock();
        return done == (i64)n;
        }

    // The process at the other end, as the pipe names it; 0 when unknown.
    u32 peerPid(bool server)
        {
        u32 pid = (u32)0;
        if (server)
            GetNamedPipeServerProcessId(h, &pid);
        else
            GetNamedPipeClientProcessId(h, &pid);
        return pid;
        }

    void close(void)
        {
        if (!open)
            return;
        open = false;
        CancelIoEx(h, (pointer)0);
        CloseHandle(h);
        }

    void dealloc(void)
        {
        close();
        if (rev != (pointer)0)
            CloseHandle(rev);
        if (wev != (pointer)0)
            CloseHandle(wev);
        }
    }

// ── Who the other side is ─────────────────────────────────────────────────

typedef i32 _IPCWinTrust_t(pointer hwnd, u8* action, pointer data);
typedef pointer _IPCWinProv_t(pointer state);
typedef pointer _IPCWinSigner_t(pointer prov, u32 signer, i32 counter, u32 index);
typedef u32 _IPCWinCertName_t(pointer cert, u32 type, u32 flags, pointer param, u16* name, u32 n);
typedef i32 _IPCWinCertProp_t(pointer cert, u32 prop, pointer data, u32* n);

// The process at the other end of a connection, opened once and held for
// the connection's life, so a reused process ID is never taken for it.
class IPCWinPeer
    {
    u32 pid;
    pointer proc;       // null for a client whose process a system worker's account may not open
    pointer token;      // then its token, from the pipe (identification only)
    bool canDup;        // proc may take handles: SharedBuffers travel to it
    String* user;       // its token's user, a SID string
    String* image;      // its image's path
    String* pipeOwner;  // the owner of the pipe it made (a worker), as a SID string
    String* _hash;

    // The process `pid`, opened; null when it cannot be.
    static IPCWinPeer* open(u32 pid)
        {
        if (pid == (u32)0)
            return (IPCWinPeer*)0;
        // PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_DUP_HANDLE | SYNCHRONIZE;
        // without PROCESS_DUP_HANDLE for a process of another account that
        // has not let this worker take handles from it (an older client of a
        // system worker, which then receives no SharedBuffer).
        pointer h = OpenProcess((u32)$101040, (i32)0, pid);
        bool dup = h != (pointer)0;
        if (h == (pointer)0)
            h = OpenProcess((u32)$101000, (i32)0, pid);
        if (h == (pointer)0)
            return (IPCWinPeer*)0;
        IPCWinPeer* p = new IPCWinPeer();
        p.canDup = dup;
        p.pid = pid;
        p.proc = h;
        p.user = IPCWinText.userOf(h);
        u16 name[1024];
        u32 n = (u32)1024;
        if (QueryFullProcessImageNameW(h, (u32)0, &name[0], &n) != (i32)0)
            p.image = IPCWinText.narrow(&name[0]);
        return p;
        }

    // A client of a system worker: its process when the worker's account
    // may open it, and its user and groups from its token, which the pipe
    // gives once the client has written (at identification level only, as
    // the client asks; the worker cannot act as it). A process of another
    // account that has let the worker open it (IPCWinPeer.grantDup) still
    // does not give up its token: the token has its own protection. Then the
    // process stays open (for SharedBuffers) and the token comes from the
    // pipe.
    static IPCWinPeer* fromPipe(IPCWinPipe* pipe, u32 pid)
        {
        if (pid == (u32)0)
            return (IPCWinPeer*)0;
        IPCWinPeer* p = IPCWinPeer.open(pid);
        if (p != (IPCWinPeer*)0 && p.user != (String*)0)
            return p;
        // A client of a system worker lets that worker's account take handles
        // from its process (IPCWinPeer.grantDup) before its hello, which is
        // the pipe's first data.
        if (!pipe.waitData((u32)5000))
            return p;
        if (p == (IPCWinPeer*)0)
            p = IPCWinPeer.open(pid);
        if (ImpersonateNamedPipeClient(pipe.h) == (i32)0)
            return p;
        pointer tok = (pointer)0;
        i32 ok = OpenThreadToken(GetCurrentThread(), (u32)8, (i32)1, &tok);   // TOKEN_QUERY, as this process
        if (RevertToSelf() == (i32)0)
            ExitProcess((u32)1);                                   // never go on as the client
        if (ok == (i32)0)
            return p;
        if (p == (IPCWinPeer*)0)
            {
            p = new IPCWinPeer();
            p.pid = pid;
            }
        p.token = tok;
        if (p.user == (String*)0)
            p.user = IPCWinText.userOfToken(tok);
        return p;
        }

    // Still the live process the pipe names at its other end: checked
    // before each call, not only when the connection was made.
    bool same(IPCWinPipe* pipe, bool server)
        {
        if (proc == (pointer)0)
            return pipe.peerPid(server) == pid;
        if (WaitForSingleObject(proc, (u32)0) != (u32)258)        // WAIT_TIMEOUT: still running
            return false;
        return pipe.peerPid(server) == pid;
        }

    // The process SharedBuffers are handed to, or null when it may not take
    // them (a system worker and an older client of one).
    pointer target(void) { return canDup ? proc : (pointer)0; }

    // Lets the worker whose account `sid` names (a system worker's pipe
    // owner) take handles from this process: PROCESS_DUP_HANDLE, and what
    // its OpenProcess asks beside it, added to this process's own DACL. A
    // client of a system worker calls this once the worker's requirement is
    // checked, so the worker can open this process and pass SharedBuffer
    // sections both ways. Its token is not opened this way: a token has its
    // own protection, so the worker reads who the client is from the pipe.
    // False when the DACL cannot be changed.
    static bool grantDup(String* sid)
        {
        if (sid == (String*)0 || sid.byteLength() == (u32)0)
            return false;
        pointer psid = (pointer)0;
        if (ConvertStringSidToSidA(sid.cString(), &psid) == (i32)0 || psid == (pointer)0)
            return false;
        pointer old = (pointer)0;
        pointer sd = (pointer)0;
        if (GetSecurityInfo(GetCurrentProcess(), (u32)6, (u32)4, (pointer*)0, (pointer*)0, &old, (pointer*)0, &sd) != (u32)0)
            {
            LocalFree(psid);
            return false;
            }
        // EXPLICIT_ACCESS_W, 48 bytes: access, mode, inheritance, padding;
        // TRUSTEE_W: multiple trustee, its operation, form, type, padding, SID.
        u8 ea[48];
        Memory.wipe((pointer)&ea[0], (u64)48);
        *(u32*)(pointer)(ea + 0) = (u32)$101040;    // PROCESS_DUP_HANDLE | QUERY_LIMITED_INFORMATION | SYNCHRONIZE
        *(u32*)(pointer)(ea + 4) = (u32)1;          // GRANT_ACCESS
        *(u32*)(pointer)(ea + 8) = (u32)0;          // NO_INHERITANCE
        *(u32*)(pointer)(ea + 28) = (u32)0;         // TRUSTEE_IS_SID
        *(pointer*)(pointer)(ea + 40) = psid;       // ptstrName: the SID
        pointer dacl = (pointer)0;
        u32 rc = SetEntriesInAclW((u32)1, (pointer)&ea[0], old, &dacl);
        bool ok = false;
        if (rc == (u32)0 && dacl != (pointer)0)
            ok = SetSecurityInfo(GetCurrentProcess(), (u32)6, (u32)4, (pointer)0, (pointer)0, dacl, (pointer)0) == (u32)0;
        if (dacl != (pointer)0)
            LocalFree(dacl);
        LocalFree(sd);
        LocalFree(psid);            // ConvertStringSidToSidA allocates it with LocalAlloc
        return ok;
        }

    // The SHA-256 of its image, lowercase hex; null when it cannot be read.
    // The file is opened denying writers for as long as it is read.
    String* hash(void)
        {
        if (_hash != (String*)0 || image == (String*)0)
            return _hash;
        u16* w = IPCWinText.wide(image);
        // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING
        pointer f = CreateFileW(w, (u32)$80000000, (u32)1, (pointer)0, (u32)3, (u32)0, (pointer)0);
        delete w;
        if (f == _IPCWIN_INVALID)
            return (String*)0;
        i64 size = (i64)0;
        if (GetFileSizeEx(f, &size) == (i32)0 || size < (i64)0 || size > (i64)$7FFFFFFF)
            {
            CloseHandle(f);
            return (String*)0;
            }
        u32 n = (u32)size;
        Data* d = Data.withLength(n);
        u32 at = (u32)0;
        while (at < n)
            {
            u32 got = (u32)0;
            if (ReadFile(f, (pointer)(d.bytes() + at), n - at, &got, (pointer)0) == (i32)0 || got == (u32)0)
                break;
            at = at + got;
            }
        CloseHandle(f);
        if (at != n)
            return (String*)0;
        _hash = Sha256.hex(d.bytes(), n);
        return _hash;
        }

    // Why `path` (the file, then each folder above it) may be written by
    // someone other than SYSTEM, the Administrators or TrustedInstaller, or
    // null when it may not.
    static String* _writable(String* path)
        {
        String* at = path;
        while (at.byteLength() > (u32)3)
            {
            String* why = IPCWinPeer._writableOne(at);
            if (why != (String*)0)
                return why;
            u32 cut = at.byteLength();
            while (cut > (u32)0 && at.byteAt(cut - (u32)1) != (u8)'\\' && at.byteAt(cut - (u32)1) != (u8)'/')
                cut = cut - (u32)1;
            if (cut <= (u32)1)
                break;
            at = at.substringBytes((u32)0, cut - (u32)1);
            }
        return (String*)0;
        }

    static bool _trusted(String* sid)
        {
        return sid != (String*)0 && (sid.equals(String.withCString("S-1-5-18"))              // SYSTEM
            || sid.equals(String.withCString("S-1-5-32-544"))                               // Administrators
            || sid.equals(String.withCString("S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464")));   // TrustedInstaller
        }

    static String* _writableOne(String* path)
        {
        pointer owner = (pointer)0;
        pointer dacl = (pointer)0;
        pointer sd = (pointer)0;
        u16* w = IPCWinText.wide(path);
        // SE_FILE_OBJECT; OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION
        u32 rc = GetNamedSecurityInfoW(w, (u32)1, (u32)5, &owner, (pointer*)0, &dacl, (pointer*)0, &sd);
        delete w;
        if (rc != (u32)0)
            return String.withFormat("%s cannot be read for who may write it", path.cString());
        String* why = (String*)0;
        String* own = IPCWinText.sid(owner);
        if (!IPCWinPeer._trusted(own))
            why = String.withFormat("%s belongs to %s", path.cString(), own == (String*)0 ? "an unknown owner" : own.cString());
        else if (dacl == (pointer)0)
            why = String.withFormat("%s may be written by anyone (no access list)", path.cString());
        else
            {
            u32 count = (u32)*(u16*)(pointer)((u8*)dacl + 4);
            for (u32 i = (u32)0; i < count && why == (String*)0; i++)
                {
                pointer ace = (pointer)0;
                if (GetAce(dacl, i, &ace) == (i32)0)
                    continue;
                u8* a = (u8*)ace;
                // An allowing entry that applies to this object (not inherit
                // only) and grants a write, append, delete, ownership or
                // access-list change.
                u32 mask = *(u32*)(pointer)(a + 4);
                if (a[0] != (u8)0 || (a[1] & (u8)8) != (u8)0 || (mask & (u32)$500D0046) == (u32)0)
                    continue;
                String* who = IPCWinText.sid((pointer)(a + 8));
                if (!IPCWinPeer._trusted(who))
                    why = String.withFormat("%s may be written by %s", path.cString(), who == (String*)0 ? "an unknown user" : who.cString());
                }
            }
        LocalFree(sd);
        return why;
        }

    // The image's Authenticode signer, verified by WinVerifyTrust: its
    // subject in *subject and its certificate's SHA-256 (hex) in *certHash;
    // the reason when the image is not validly signed.
    String* _signer(String** subject, String** certHash)
        {
        *subject = (String*)0;
        *certHash = (String*)0;
        if (image == (String*)0)
            return String.withCString("its image cannot be named");
        pointer wt = LoadLibraryA("wintrust.dll");
        pointer c32 = LoadLibraryA("crypt32.dll");
        if (wt == (pointer)0 || c32 == (pointer)0)
            return String.withCString("WinVerifyTrust is not available here");
        _IPCWinTrust_t* verify = (_IPCWinTrust_t*)GetProcAddress(wt, "WinVerifyTrust");
        _IPCWinProv_t* prov = (_IPCWinProv_t*)GetProcAddress(wt, "WTHelperProvDataFromStateData");
        _IPCWinSigner_t* signer = (_IPCWinSigner_t*)GetProcAddress(wt, "WTHelperGetProvSignerFromChain");
        _IPCWinCertName_t* certName = (_IPCWinCertName_t*)GetProcAddress(c32, "CertGetNameStringW");
        _IPCWinCertProp_t* certProp = (_IPCWinCertProp_t*)GetProcAddress(c32, "CertGetCertificateContextProperty");
        if (verify == (_IPCWinTrust_t*)0 || prov == (_IPCWinProv_t*)0 || signer == (_IPCWinSigner_t*)0
            || certName == (_IPCWinCertName_t*)0 || certProp == (_IPCWinCertProp_t*)0)
            return String.withCString("WinVerifyTrust is not available here");
        // WINTRUST_ACTION_GENERIC_VERIFY_V2 {00AAC56B-CD44-11d0-8CC2-00C04FC295EE}
        u8 action[16] = { $6B, $C5, $AA, $00, $44, $CD, $D0, $11, $8C, $C2, $00, $C0, $4F, $C2, $95, $EE };
        u16* path = IPCWinText.wide(image);
        u8 file[32];                    // WINTRUST_FILE_INFO
        Memory.wipe((pointer)&file[0], (u64)32);
        *(u32*)(pointer)&file[0] = (u32)32;
        *(pointer*)(pointer)&file[8] = (pointer)path;
        u8 data[88];                    // WINTRUST_DATA
        Memory.wipe((pointer)&data[0], (u64)88);
        *(u32*)(pointer)&data[0] = (u32)88;
        *(u32*)(pointer)&data[24] = (u32)2;                 // WTD_UI_NONE
        *(u32*)(pointer)&data[32] = (u32)1;                 // WTD_CHOICE_FILE
        *(pointer*)(pointer)&data[40] = (pointer)&file[0];
        *(u32*)(pointer)&data[48] = (u32)1;                 // WTD_STATEACTION_VERIFY
        i32 rc = verify((pointer)(i64)-1, &action[0], (pointer)&data[0]);
        String* why = (String*)0;
        if (rc != (i32)0)
            why = String.withFormat("its image is not validly signed (WinVerifyTrust: 0x%08x)", (u32)rc);
        else
            {
            pointer pd = prov(*(pointer*)(pointer)&data[56]);
            pointer sg = pd == (pointer)0 ? (pointer)0 : signer(pd, (u32)0, (i32)0, (u32)0);
            // CRYPT_PROVIDER_SGNR: its certificate chain at 16, whose first
            // CRYPT_PROVIDER_CERT holds the signer's certificate at 8.
            pointer chain = sg == (pointer)0 ? (pointer)0 : *(pointer*)(pointer)((u8*)sg + 16);
            pointer cert = chain == (pointer)0 ? (pointer)0 : *(pointer*)(pointer)((u8*)chain + 8);
            if (cert == (pointer)0)
                why = String.withCString("its signature names no signer");
            else
                {
                u16 nm[512];
                nm[0] = (u16)0;
                certName(cert, (u32)4, (u32)0, (pointer)0, &nm[0], (u32)512);   // CERT_NAME_SIMPLE_DISPLAY_TYPE
                *subject = IPCWinText.narrow(&nm[0]);
                u8 h[32];
                u32 hn = (u32)32;
                if (certProp(cert, (u32)107, (pointer)&h[0], &hn) != (i32)0 && hn == (u32)32)   // CERT_SHA256_HASH_PROP_ID
                    {
                    String* hex = new String();
                    for (u32 i = (u32)0; i < (u32)32; i++)
                        hex.appendFormat("%02x", (u32)h[i]);
                    *certHash = hex;
                    }
                }
            }
        *(u32*)(pointer)&data[48] = (u32)2;                 // WTD_STATEACTION_CLOSE
        verify((pointer)(i64)-1, &action[0], (pointer)&data[0]);
        delete path;
        return why;
        }

    // Why the peer does not meet `r`, or null when it does.
    String* why(IPCRequirement* r)
        {
        String* what = r.kind();
        if (what.equals(String.withCString("none")))
            return (String*)0;
        if (what.equals(String.withCString("sameUser")))
            {
            String* me = IPCWinText.userOf(GetCurrentProcess());
            return user != (String*)0 && me != (String*)0 && user.equals(me) ? (String*)0
                 : String.withCString("it runs as another user");
            }
        if (what.equals(String.withCString("executableHash")))
            {
            String* h = hash();
            if (h == (String*)0)
                return String.withCString("its executable cannot be read");
            return h.equals(r.value().lowercased()) ? (String*)0
                 : String.withFormat("its executable's SHA-256 is %s, not %s", h.cString(), r.value().cString());
            }
        if (what.equals(String.withCString("installedAt")))
            {
            if (image == (String*)0 || !image.lowercased().equals(r.value().lowercased()))
                return String.withFormat("its executable is %s, not %s", image == (String*)0 ? "unknown" : image.cString(), r.value().cString());
            return IPCWinPeer._writable(r.value());
            }
        if (what.equals(String.withCString("authenticode")) || what.equals(String.withCString("signingCertificate")))
            {
            String* subject = (String*)0;
            String* certHash = (String*)0;
            String* bad = _signer(&subject, &certHash);
            if (bad != (String*)0)
                return bad;
            if (what.equals(String.withCString("authenticode")))
                return subject != (String*)0 && subject.equals(r.value()) ? (String*)0
                     : String.withFormat("it is signed by %s, not %s", subject == (String*)0 ? "an unnamed signer" : subject.cString(), r.value().cString());
            return certHash != (String*)0 && certHash.equals(r.value().lowercased()) ? (String*)0
                 : String.withFormat("its signing certificate's SHA-256 is %s, not %s", certHash == (String*)0 ? "unknown" : certHash.cString(), r.value().cString());
            }
        if (what.equals(String.withCString("windowsUser")))
            {
            // A worker's account: the owner it gave the pipe (only that
            // account can name itself owner), or its token's user.
            if ((pipeOwner != (String*)0 && pipeOwner.equals(r.value())) || (user != (String*)0 && user.equals(r.value())))
                return (String*)0;
            return String.withFormat("it runs as %s, not %s", pipeOwner != (String*)0 ? pipeOwner.cString()
                                     : user != (String*)0 ? user.cString() : "an unknown account", r.value().cString());
            }
        if (what.equals(String.withCString("interactiveUsers")))
            return _inGroup("S-1-5-4", false) ? (String*)0 : String.withCString("it is not a process of a user logged on here");
        if (what.equals(String.withCString("administrators")))
            return _inGroup("S-1-5-32-544", true) ? (String*)0 : String.withCString("it does not run as an administrator");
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
        return String.withFormat("IPCRequirement.%s is not available on Windows", what.cString());
        }

    // Whether the process's token holds group `sid` (enabled, when asked:
    // an administrator's elevated token).
    bool _inGroup(string sid, bool enabled)
        {
        pointer tok = token;
        if (tok == (pointer)0 && OpenProcessToken(proc, (u32)8, &tok) == (i32)0)   // TOKEN_QUERY
            return false;
        u32 need = (u32)0;
        GetTokenInformation(tok, (u32)2, (pointer)0, (u32)0, &need);    // TokenGroups
        bool found = false;
        if (need > (u32)0 && need < (u32)1048576)
            {
            u8* g = new u8[need];
            if (GetTokenInformation(tok, (u32)2, (pointer)g, need, &need) != (i32)0)
                {
                // TOKEN_GROUPS: a count, then (SID, attributes) pairs of 16 bytes from 8.
                u32 n = *(u32*)(pointer)g;
                for (u32 i = (u32)0; i < n && !found; i++)
                    {
                    u8* e = g + (u32)8 + i * (u32)16;
                    String* t = IPCWinText.sid(*(pointer*)(pointer)e);
                    u32 attrs = *(u32*)(pointer)(e + 8);
                    if (t != (String*)0 && t.equals(String.withCString(sid)) && (!enabled || (attrs & (u32)4) != (u32)0))   // SE_GROUP_ENABLED
                        found = true;
                    }
                }
            delete g;
            }
        if (tok != token)
            CloseHandle(tok);
        return found;
        }

    void dealloc(void)
        {
        if (proc != (pointer)0)
            CloseHandle(proc);
        proc = (pointer)0;
        if (token != (pointer)0)
            CloseHandle(token);
        token = (pointer)0;
        }
    }

// ── Messages on the pipe ──────────────────────────────────────────────────

// A section handle this process still holds open for a message sent to a
// system worker: the worker duplicates it from this process when it reads
// the message (IPCWinWire.putLocal).
class IPCWinHandle : Object
    {
    u64 h;
    }

class IPCWinWire
    {
    // Writes one message, its SharedBuffers as read-only section handles
    // duplicated into the reader's process `peer` (SharedBuffer._takeSection;
    // each sender's buffer is emptied). 0 when it went, 1 when the
    // connection has gone, 2 when there are more buffers than a message
    // carries, 3 when no section could be made for one, 4 when the reader's
    // process may not take handles (peer null): nothing is sent then.
    static i32 put(IPCWinPipe* pipe, pointer peer, u16 kind, u64 id, u32 method, Data* payload)
        {
        IPCMessage* m = IPCMessage.make(kind, id, method, payload);
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            return (i32)2;
        if (nb > (u32)0 && peer == (pointer)0)
            return (i32)4;
        u64 hs[64];                     // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            {
            hs[i] = ((SharedBuffer*)bs.get(i))._takeSection(peer);
            if (hs[i] == (u64)0)
                {
                for (u32 j = (u32)0; j < i; j++)
                    CloseHandle((pointer)hs[j]);
                return (i32)3;
                }
            }
        m.descriptors = nb;
        Data* framed = m.encode();      // a secret payload's frame is secret storage too
        if (nb > (u32)0)
            for (u32 i = (u32)0; i < nb; i++)
                for (u32 k = (u32)0; k < (u32)8; k++)
                    framed.appendByte((u8)(hs[i] >> ((u64)8 * (u64)k)));
        return pipe.write(framed.bytes(), framed.length()) ? (i32)0 : (i32)1;
        }

    // Writes one message to a system worker, its SharedBuffers as section
    // handles in this process (SharedBuffer._takeSectionLocal; each buffer
    // emptied); the handles are added to `keep` for the caller to close once
    // the worker has read the message (the worker duplicates each from this
    // process). 0 when it went, 1 when the connection has gone, 2 when there
    // are more buffers than a message carries, 3 when no section could be
    // made for one.
    static i32 putLocal(IPCWinPipe* pipe, u16 kind, u64 id, u32 method, Data* payload, Array* keep)
        {
        IPCMessage* m = IPCMessage.make(kind, id, method, payload);
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (nb > IPCMessage.maxDescriptors())
            return (i32)2;
        u64 hs[64];                     // IPCMessage.maxDescriptors()
        for (u32 i = (u32)0; i < nb; i++)
            {
            hs[i] = ((SharedBuffer*)bs.get(i))._takeSectionLocal();
            if (hs[i] == (u64)0)
                {
                for (u32 j = (u32)0; j < i; j++)
                    CloseHandle((pointer)hs[j]);
                return (i32)3;
                }
            }
        m.descriptors = nb;
        Data* framed = m.encode();
        if (nb > (u32)0)
            for (u32 i = (u32)0; i < nb; i++)
                for (u32 k = (u32)0; k < (u32)8; k++)
                    framed.appendByte((u8)(hs[i] >> ((u64)8 * (u64)k)));
        bool ok = pipe.write(framed.bytes(), framed.length());
        if (!ok)
            {
            for (u32 i = (u32)0; i < nb; i++)
                CloseHandle((pointer)hs[i]);
            return (i32)1;
            }
        for (u32 i = (u32)0; i < nb; i++)
            {
            IPCWinHandle* kh = new IPCWinHandle();
            kh.h = hs[i];
            keep.add((Object*)kh);
            }
        return (i32)0;
        }

    // Closes the section handles of a message sent with putLocal, once the
    // worker has read it, and empties the list.
    static void _closeHandles(Array* a)
        {
        if (a == (Array*)0)
            return;
        for (u32 i = (u32)0; i < a.count(); i++)
            CloseHandle((pointer)((IPCWinHandle*)a.get(i)).h);
        a.removeAll();
        }

    // Why put returned 2 or 3.
    static IPCError* _cannotSend(i32 rc)
        {
        if (rc == (i32)4)
            return IPCError.withC(IPCError.tooLarge(), "IPC: a SharedBuffer does not travel to or from a system worker on Windows");
        return IPCError.withC(IPCError.tooLarge(), rc == (i32)3
            ? "IPC: a SharedBuffer could not be sent: no section could be made for it"
            : "IPC: a message carries at most 64 SharedBuffers on Windows");
        }

    // Exactly n bytes of the current message into b; false when the
    // message ends first or the pipe has closed. *more says whether the
    // message goes on past them.
    static bool _exact(IPCWinPipe* pipe, u8* b, u32 n, bool* more)
        {
        u32 have = (u32)0;
        *more = true;
        while (have < n)
            {
            if (!*more)
                return false;
            u32 want = n - have > (u32)_IPCWIN_CHUNK ? (u32)_IPCWIN_CHUNK : n - have;
            i64 got = pipe.readSome(b + have, want, more);
            if (got < (i64)0 || (got == (i64)0 && !*more))
                return false;
            have = have + (u32)got;
            }
        return true;
        }

    // The next message, waiting as long as it takes. Null when the
    // connection has closed (`why` null) or what came is not a message
    // (`why` says so, and the connection is closed). A message over the
    // limit is read and dropped: it comes back without its payload, `why`
    // saying it was too large, and the connection carries on.
    // `raw`: the descriptors are handles in the sender's process, to be
    // duplicated into this one from `fromProc` (a system worker reading a
    // client's message, putLocal); a message with descriptors and no
    // `fromProc` is refused without touching them. Otherwise each is already
    // a handle in this process. Null `fromProc` with `raw` false on the
    // client side.
    static IPCMessage* take(IPCWinPipe* pipe, CoderLimits* limits, IPCError** why, pointer fromProc, bool raw)
        {
        why[0] = (IPCError*)0;
        u8 h[28];
        bool more = false;
        if (!IPCWinWire._exact(pipe, &h[0], IPCMessage.headerBytes(), &more))
            return (IPCMessage*)0;
        u64 n = IPCMessage._get(&h[0], (u32)20, (u32)4);
        u32 nf = (u32)IPCMessage._get(&h[0], (u32)24, (u32)4);
        u32 cap = limits != (CoderLimits*)0 ? limits.maxBytes : (u32)16777216;
        if (n > (u64)$10000000 || nf > IPCMessage.maxDescriptors() || h[0] != (u8)'x' || h[1] != (u8)'I' || h[2] != (u8)'P' || h[3] != (u8)'C')
            {
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: not an IPC message, or one past any limit");
            pipe.close();
            return (IPCMessage*)0;
            }
        // The archive and the header: what a message within the limit needs.
        bool drop = n > (u64)cap + (u64)65536;
        Data* f = Data.withLength(drop ? IPCMessage.headerBytes() : IPCMessage.headerBytes() + (u32)n);
        u8* b = f.bytes();
        for (u32 i = (u32)0; i < IPCMessage.headerBytes(); i++)
            b[i] = h[i];
        if (drop)
            {
            u8 junk[4096];
            u64 left = n;
            while (left > (u64)0)
                {
                u32 k = left > (u64)4096 ? (u32)4096 : (u32)left;
                if (!IPCWinWire._exact(pipe, &junk[0], k, &more))
                    return (IPCMessage*)0;
                left = left - (u64)k;
                }
            }
        else if (n > (u64)0 && !IPCWinWire._exact(pipe, b + IPCMessage.headerBytes(), (u32)n, &more))
            return (IPCMessage*)0;
        u64 hs[64];
        bool noPull = raw && fromProc == (pointer)0 && nf > (u32)0;
        u32 got = (u32)0;
        for (u32 i = (u32)0; i < nf; i++)
            {
            u8 v[8];
            if (!IPCWinWire._exact(pipe, &v[0], (u32)8, &more))
                {
                for (u32 j = (u32)0; j < got; j++)
                    CloseHandle((pointer)hs[j]);
                return (IPCMessage*)0;
                }
            u64 x = (u64)0;
            for (u32 k = (u32)0; k < (u32)8; k++)
                x = x | ((u64)v[k] << ((u64)8 * (u64)k));
            if (raw)
                {
                pointer dup = (pointer)0;
                x = (!noPull && DuplicateHandle(fromProc, (pointer)x, GetCurrentProcess(), &dup,
                                                (u32)4, (i32)0, (u32)0) != (i32)0)
                    ? (u64)dup : (u64)0;
                }
            hs[i] = x;
            got = i + (u32)1;
            }
        if (more)
            {
            for (u32 j = (u32)0; j < got; j++)
                CloseHandle((pointer)hs[j]);
            why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a message longer than its header says");
            pipe.close();
            return (IPCMessage*)0;
            }
        if (noPull)
            {
            why[0] = IPCError.withC(IPCError.decodeFailed(),
                   "IPC: a SharedBuffer from a client whose process this worker cannot open");
            pipe.close();
            return (IPCMessage*)0;
            }
        if (drop)
            {
            for (u32 i = (u32)0; i < nf; i++)
                CloseHandle((pointer)hs[i]);
            why[0] = IPCError.with(IPCError.tooLarge(), String.withFormat("IPC: the message is %lu bytes, more than the limit of %u", n, cap));
            return IPCMessage.make((u16)IPCMessage._get(&h[0], (u32)6, (u32)2), IPCMessage._get(&h[0], (u32)8, (u32)8),
                                   (u32)IPCMessage._get(&h[0], (u32)16, (u32)4), (Data*)0);
            }
        u32 len = IPCMessage.headerBytes() + (u32)n;
        IPCMessage* m = IPCMessage.decode(b, (u64)len, nf, why);
        // decode copied a secret payload into secret storage; these bytes
        // are this transport's own.
        if (IPCMessage.holdsSecret(b + IPCMessage.headerBytes(), (u32)n))
            Memory.wipe((pointer)b, (u64)len);
        if (m == (IPCMessage*)0)
            {
            for (u32 i = (u32)0; i < nf; i++)
                CloseHandle((pointer)hs[i]);
            pipe.close();
            return m;
            }
        if (nf > (u32)0)
            {
            Array* regions = new Array();
            for (u32 i = (u32)0; i < nf; i++)
                {
                SharedBuffer* sb = SharedBuffer._fromSection((pointer)hs[i]);
                if (sb == (SharedBuffer*)0)
                    {
                    for (u32 j = i + (u32)1; j < nf; j++)
                        CloseHandle((pointer)hs[j]);
                    why[0] = IPCError.withC(IPCError.decodeFailed(), "IPC: a SharedBuffer whose section cannot be mapped");
                    pipe.close();
                    return (IPCMessage*)0;
                    }
                regions.add((Object*)sb);
                }
            m.payload = (Data*)IPCPayload.with(m.payload, regions);
            }
        return m;
        }
    }

// A call sent and not yet answered.
class IPCWinWait
    {
    u64 id;
    u64 seq;            // the send's place in the connection's order
    IPCPending* p;
    bool hello;
    Array* raw;         // section handles the worker has yet to duplicate (putLocal)
    }

// A one-way call whose section handles the worker has not yet duplicated
// (putLocal): closed once a later call is answered.
class IPCWinRaw : Object
    {
    u64 seq;
    Array* hs;
    }

class IPCWinTransport : IPCTransport
    {
    IPCConnection* _owner;
    String* _name;
    IPCRequirement* _req;
    IPCWinPipe* _pipe;
    IPCWinPeer* _peer;
    bool _system;       // a system worker's pipe, started by the Service Control Manager
    Array* _waits;      // IPCWinWait, under the connection's lock
    u64 _nextId;
    bool _closed;       // this side closed it
    bool _stale;        // the worker went away: the next call connects again
    bool _helloDone;
    IPCError* _refused;
    bool _rawOk;        // this process let the system worker open it (grantDup)
    Array* _rawSends;   // IPCWinRaw: one-way sends with local handles, under the connection's lock
    u64 _sendSeq;       // the order of this connection's sends, under the connection's lock

    // Connects and checks the worker; null with c failed when it cannot.
    static IPCWinTransport* open(IPCConnection* c, String* name, IPCRequirement* req, bool system)
        {
        IPCWinTransport* t = new IPCWinTransport();
        t._owner = c;
        t._name = name;
        t._req = req;
        t._system = system;
        t._waits = new Array();
        t._rawSends = new Array();
        IPCError* e = t._connect();
        if (e != (IPCError*)0)
            {
            c._fail(e);
            return (IPCWinTransport*)0;
            }
        return t;
        }

    // A connection to the worker, checked before anything is sent; the
    // reason when there is none.
    IPCError* _connect(void)
        {
        String* full = _system ? IPCWin.systemPipeName(_name) : IPCWin.pipeName(_name);
        pointer h = IPCWin.openPipeNamed(full);
        // An installed worker that is not running: started by this call (a
        // system worker by the Service Control Manager).
        String* unstarted = (String*)0;
        if (h == (pointer)0 && (_system || IPCWin.recorded(_name, "path") != (String*)0))
            {
            unstarted = _system ? IPCWin.startService(_name) : IPCWin.launch(_name);
            if (unstarted == (String*)0)
                h = IPCWin.openPipeNamed(full);
            }
        if (h == (pointer)0)
            {
            if (unstarted == (String*)0)
                return IPC._nothingServes(_name);
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC: nothing serves '%s' (its installed worker was not started: %s)",
                                                                           _name.cString(), unstarted.cString()));
            }
        IPCWinPipe* p = IPCWinPipe.of(h);
        IPCWinPeer* who = IPCWinPeer.open(p.peerPid(true));
        if (who == (IPCWinPeer*)0)
            {
            p.close();
            return IPCError.withC(IPCError.authenticationFailed(), "IPC: the system does not say who the worker is");
            }
        // The account the worker made the pipe as (it names itself owner).
        pointer owner = (pointer)0;
        pointer sd = (pointer)0;
        if (GetSecurityInfo(h, (u32)6, (u32)1, &owner, (pointer*)0, (pointer*)0, (pointer*)0, &sd) == (u32)0)   // SE_KERNEL_OBJECT, OWNER
            {
            who.pipeOwner = IPCWinText.sid(owner);
            LocalFree(sd);
            }
        String* why = who.why(_req);
        if (why != (String*)0)
            {
            p.close();
            return IPCError.with(IPCError.authenticationFailed(), String.withFormat("IPC: the worker fails the requirement: %s", why.cString()));
            }
        // A system worker's account may not open this process: grant it
        // taking handles from here, now that it is the worker checked above
        // (before the hello, which the worker waits for before opening us).
        _rawOk = _system && IPCWinPeer.grantDup(who.pipeOwner);
        _pipe = p;
        _peer = who;
        _stale = false;
        _refused = (IPCError*)0;
        Thread* th = Thread.spawn(&self.run);
        th.detach();
        return (IPCError*)0;
        }

    void send(IPCConnection* c, IPCPending* p, u16 kind, Data* payload)
        {
        if (kind == IPCMessage.call() && _stale)
            {
            IPCError* e = _connect();
            if (e != (IPCError*)0)
                {
                c._replied(p, (Data*)0, (Error*)e);
                return;
                }
            if (!_rehello(c))
                {
                c._replied(p, (Data*)0, (Error*)c._why);
                return;
                }
            IPCError* bad = c._check(p.method);
            if (bad != (IPCError*)0)
                {
                c._replied(p, (Data*)0, (Error*)bad);
                return;
                }
            }
        // The worker is still the process that was checked, at each call.
        if (kind == IPCMessage.call() && !_peer.same(_pipe, true))
            {
            c._replied(p, (Data*)0, (Error*)IPCError.withC(IPCError.interrupted(), "IPC: the worker exited or crashed during the call"));
            return;
            }
        _put(c, p, kind, payload, kind == IPCMessage.hello());
        }

    // A new worker's hello, before the call that found the old one gone.
    bool _rehello(IPCConnection* c)
        {
        IPCPending* h = new IPCPending();
        h.hasDone = true;
        h.wake = Sem.withCount((i32)0);
        IPCTimer* tm = IPCTimer.shared();
        tm.add(h, c._defaultTimeout);
        _put(c, h, IPCMessage.hello(), IPC._helloRecord(c._iface), true);
        h.wake.wait();
        tm.remove(h);
        if (!h.finished || h.error != (Error*)0)
            {
            c._fail(h.error != (Error*)0 ? IPCError.from(h.error)
                    : IPCError.withC(IPCError.timedOut(), "IPC: the worker did not answer the hello"));
            return false;
            }
        IPCHello* hello = IPCWin.helloFrom(h.result);
        if (hello == (IPCHello*)0)
            {
            c._fail(IPCError.withC(IPCError.decodeFailed(), "IPC: the worker's hello is not one"));
            return false;
            }
        c._accept(hello);
        return !c._invalid;
        }

    void _put(IPCConnection* c, IPCPending* p, u16 kind, Data* payload, bool hello)
        {
        u64 id = (u64)0;
        u64 seq = (u64)0;
        IPCWinWait* w = (IPCWinWait*)0;
        c._lock.lock();
        _sendSeq = _sendSeq + (u64)1;
        seq = _sendSeq;
        if (p.hasDone || p.wake != (Sem*)0)
            {
            _nextId = _nextId + (u64)1;
            id = _nextId;
            w = new IPCWinWait();
            w.id = id;
            w.seq = seq;
            w.p = p;
            w.hello = hello;
            _waits.add((Object*)w);
            }
        c._lock.unlock();
        Array* bs = IPCPayload.of(payload);
        u32 nb = bs == (Array*)0 ? (u32)0 : bs.count();
        if (_system && nb > (u32)0)
            {
            // To a system worker this process's section handles go as they
            // are: the worker duplicates each from here. It says in its
            // hello that it can, and this process let it open us.
            if (!_rawOk || (c._peerCaps & IPCHello.capRawBuffers()) == (u32)0)
                {
                if (w != (IPCWinWait*)0)
                    _drop(w);
                c._replied(p, (Data*)0, (Error*)IPCWinWire._cannotSend((i32)4));
                return;
                }
            Array* keep = new Array();
            i32 rc = IPCWinWire.putLocal(_pipe, kind, id, p.method, payload, keep);
            if (rc != (i32)0)
                {
                IPCWinWire._closeHandles(keep);
                if (w != (IPCWinWait*)0)
                    _drop(w);
                c._replied(p, (Data*)0, (Error*)(rc >= (i32)2 ? IPCWinWire._cannotSend(rc)
                                                             : IPCError.withC(IPCError.interrupted(), "IPC: the worker went away")));
                return;
                }
            if (w != (IPCWinWait*)0)
                w.raw = keep;
            else
                {
                IPCWinRaw* r = new IPCWinRaw();
                r.seq = seq;
                r.hs = keep;
                c._lock.lock();
                _rawSends.add((Object*)r);
                c._lock.unlock();
                }
            return;
            }
        i32 rc = IPCWinWire.put(_pipe, _system ? (pointer)0 : _peer.target(), kind, id, p.method, payload);
        if (rc != (i32)0)
            {
            if (w != (IPCWinWait*)0)
                _drop(w);
            c._replied(p, (Data*)0, (Error*)(rc >= (i32)2 ? IPCWinWire._cannotSend(rc)
                                                         : IPCError.withC(IPCError.interrupted(), "IPC: the worker went away")));
            }
        }

    // Releases the one-way calls' section handles sent before `seq`: the
    // answer to the call at `seq` means the worker read them all (it reads
    // its pipe in order).
    void _releaseBefore(u64 seq)
        {
        Array* done = new Array();
        _owner._lock.lock();
        Array* keep = new Array();
        for (u32 i = (u32)0; i < _rawSends.count(); i++)
            {
            IPCWinRaw* r = (IPCWinRaw*)_rawSends.get(i);
            if (r.seq < seq)
                done.add((Object*)r);
            else
                keep.add((Object*)r);
            }
        _rawSends = keep;
        _owner._lock.unlock();
        for (u32 i = (u32)0; i < done.count(); i++)
            IPCWinWire._closeHandles(((IPCWinRaw*)done.get(i)).hs);
        }

    void _drop(IPCWinWait* w)
        {
        if (w.raw != (Array*)0)
            {
            IPCWinWire._closeHandles(w.raw);
            w.raw = (Array*)0;
            }
        _owner._lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            if (_waits.get(i) == (Object*)w)
                {
                _waits.removeAt(i);
                break;
                }
        _owner._lock.unlock();
        }

    IPCWinWait* _take(u64 id)
        {
        IPCWinWait* found = (IPCWinWait*)0;
        _owner._lock.lock();
        for (u32 i = (u32)0; i < _waits.count(); i++)
            {
            IPCWinWait* w = (IPCWinWait*)_waits.get(i);
            if (w.id == id)
                {
                found = w;
                _waits.removeAt(i);
                break;
                }
            }
        _owner._lock.unlock();
        return found;
        }

    // The replies, until the connection closes.
    void run(void)
        {
        IPCWinPipe* pipe = _pipe;
        while (true)
            {
            IPCError* why = (IPCError*)0;
            IPCMessage* m = IPCWinWire.take(pipe, _owner._limits, &why, (pointer)0, false);
            if (m == (IPCMessage*)0)
                break;
            if (m.callId == (u64)0)
                {
                // The worker's only unasked message: it refused this program.
                if (m.kind == IPCMessage.error())
                    _refused = IPCError.from((Error*)_ipc_errorFrom(m.payload));
                continue;
                }
            IPCWinWait* w = _take(m.callId);
            if (w == (IPCWinWait*)0)
                continue;                       // a call that timed out
            if (w.raw != (Array*)0)
                {
                IPCWinWire._closeHandles(w.raw);
                w.raw = (Array*)0;
                }
            _releaseBefore(w.seq);
            if (why != (IPCError*)0)
                _owner._replied(w.p, (Data*)0, (Error*)why);
            else if (m.kind == IPCMessage.error())
                _owner._replied(w.p, (Data*)0, (Error*)_ipc_errorFrom(m.payload));
            else if (m.kind != (w.hello ? IPCMessage.helloAck() : IPCMessage.reply()))
                _owner._replied(w.p, (Data*)0, (Error*)IPCError.withC(IPCError.decodeFailed(), "IPC: the worker answered with the wrong kind of message"));
            else
                _owner._replied(w.p, m.payload, (Error*)0);
            }
        // The connection is gone: the section handles the worker never
        // duplicated are closed, and the calls in flight collected.
        _owner._lock.lock();
        Array* left = _waits;
        _waits = new Array();
        Array* raws = _rawSends;
        _rawSends = new Array();
        _owner._lock.unlock();
        for (u32 i = (u32)0; i < left.count(); i++)
            {
            IPCWinWait* w = (IPCWinWait*)left.get(i);
            if (w.raw != (Array*)0)
                {
                IPCWinWire._closeHandles(w.raw);
                w.raw = (Array*)0;
                }
            }
        for (u32 i = (u32)0; i < raws.count(); i++)
            IPCWinWire._closeHandles(((IPCWinRaw*)raws.get(i)).hs);
        if (pipe != _pipe || _closed)
            return;
        // The worker went away: what was in flight fails first, then
        // onInterrupted, and the next call connects again.
        _stale = true;
        IPCError* e = _refused != (IPCError*)0 ? _refused
                    : IPCError.withC(IPCError.interrupted(), "IPC: the worker exited or crashed during the call");
        for (u32 i = (u32)0; i < left.count(); i++)
            _owner._replied(((IPCWinWait*)left.get(i)).p, (Data*)0, (Error*)e);
        if (_refused != (IPCError*)0)
            _owner._fail(_refused);
        else if (_helloDone)
            _owner._interrupted();
        }

    void close(void)
        {
        _closed = true;
        if (_pipe != (IPCWinPipe*)0)
            _pipe.close();
        }
    }

class IPCWin
    {
    // A name is letters, digits, '.', '-' and '_', at most 200 bytes.
    static bool nameOK(String* n)
        {
        if (n == (String*)0 || n.byteLength() == (u32)0 || n.byteLength() > (u32)200)
            return false;
        for (u32 i = (u32)0; i < n.byteLength(); i++)
            {
            u8 c = n.byteAt(i);
            bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z')
                   || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'.' || c == (u8)'-' || c == (u8)'_';
            if (!ok)
                return false;
            }
        return true;
        }

    // This user's pipe for `name`: \\.\pipe\xc-ipc\<user SID>\<name>.
    static String* pipeName(String* name)
        {
        String* me = IPCWinText.userOf(GetCurrentProcess());
        String* p = String.withCString("\\\\.\\pipe\\xc-ipc\\");
        p.append(me != (String*)0 ? me : String.withCString("unknown"));
        p.appendCString("\\");
        p.append(name);
        return p;
        }

    // The client's end of `name`'s pipe, in message mode, or null when no
    // worker serves it. A busy pipe (every instance taken) is waited for.
    static pointer openPipe(String* name)
        {
        return IPCWin.openPipeNamed(IPCWin.pipeName(name));
        }

    static pointer openPipeNamed(String* full)
        {
        u16* w = IPCWinText.wide(full);
        pointer h = _IPCWIN_INVALID;
        for (u32 tries = (u32)0; tries < (u32)3; tries++)
            {
            // GENERIC_READ | GENERIC_WRITE, OPEN_EXISTING; FILE_FLAG_OVERLAPPED,
            // SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION: the worker may
            // learn who this is, not act as it.
            h = CreateFileW(w, (u32)$C0000000, (u32)0, (pointer)0, (u32)3, (u32)$40110000, (pointer)0);
            if (h != _IPCWIN_INVALID || GetLastError() != (u32)_IPCWIN_BUSY)
                break;
            WaitNamedPipeW(w, (u32)2000);
            }
        delete w;
        if (h == _IPCWIN_INVALID)
            return (pointer)0;
        u32 mode = (u32)2;                                  // PIPE_READMODE_MESSAGE
        SetNamedPipeHandleState(h, &mode, (u32*)0, (u32*)0);
        return h;
        }

    // Whether a worker serves `name`, asked without connecting (a connection
    // would count as a client, and keep an idle worker from exiting): the
    // pipe exists when a wait for an instance succeeds or times out.
    static bool serves(String* name)
        {
        return IPCWin.servesNamed(IPCWin.pipeName(name));
        }

    static bool servesNamed(String* full)
        {
        u16* w = IPCWinText.wide(full);
        bool yes = WaitNamedPipeW(w, (u32)1) != (i32)0 || GetLastError() == (u32)121;   // ERROR_SEM_TIMEOUT: every instance busy
        delete w;
        return yes;
        }

    static IPCHello* helloFrom(Data* d)
        {
        Set* allowed = new Set();
        allowed.add((Hashable*)String.withCString("IPCHello"));
        try
            {
            return (IPCHello* ?)Coder.unarchiveStrict(d, allowed, (CoderLimits*)0);
            }
        catch (CoderError e)
            {
            }
        return (IPCHello*)0;
        }

    // `running` while a worker answers at the pipe; else `installed` while
    // a worker is recorded and its executable is the one recorded,
    // `workerChanged` when it is not; else `notInstalled`.
    static i32 status(String* name)
        {
        if (!IPCWin.nameOK(name))
            return IPCStatus.notInstalled();
        if (IPCWin.serves(name))
            return IPCStatus.running();
        String* path = IPCWin.recorded(name, "path");
        if (path == (String*)0)
            return IPCWin.systemStatus(name);
        String* hash = (String*)0;
        pointer f = IPCWin.openImage(path, &hash);
        if (f != (pointer)0)
            CloseHandle(f);
        String* want = IPCWin.recorded(name, "sha256");
        return hash != (String*)0 && want != (String*)0 && hash.equals(want) ? IPCStatus.installed() : IPCStatus.workerChanged();
        }

    // ── Install ─────────────────────────────────────────────────────────

    // Where installs are recorded: %LOCALAPPDATA%\xc-ipc.
    static String* recordDir(void)
        {
        String* base = Platform.env(String.withCString("LOCALAPPDATA"));
        if (base.byteLength() == (u32)0)
            base = String.withFormat("%s\\AppData\\Local", Platform.env(String.withCString("USERPROFILE")).cString());
        String* d = String.withString(base);
        d.appendCString("\\xc-ipc");
        return d;
        }

    static String* _recordPath(String* name, string ext)
        {
        String* p = IPCWin.recordDir();
        p.appendCString("\\");
        p.append(name);
        p.appendCString(".");
        p.appendCString(ext);
        return p;
        }

    // What the install of `name` recorded under `ext` (path, sha256, args),
    // or null.
    static String* recorded(String* name, string ext)
        {
        String* p = IPCWin._recordPath(name, ext);
        if (!Files.exists(p))
            return (String*)0;
        return Files.readText(p);
        }

    // A client's default requirement of the worker: the executable
    // IPC.install recorded, else a program of this user's.
    static IPCRequirement* workerDefault(String* name)
        {
        String* h = IPCWin.recorded(name, "sha256");
        return h != (String*)0 ? IPCRequirement.executableHash(h) : IPCRequirement.sameUser();
        }

    // The file at `path` opened so that no one may write, rename or delete
    // it while the handle is open, and its SHA-256 through that handle in
    // *hash; null (and *hash null) when it cannot be.
    static pointer openImage(String* path, String** hash)
        {
        *hash = (String*)0;
        u16* w = IPCWinText.wide(path);
        // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING
        pointer f = CreateFileW(w, (u32)$80000000, (u32)1, (pointer)0, (u32)3, (u32)0, (pointer)0);
        delete w;
        if (f == _IPCWIN_INVALID)
            return (pointer)0;
        i64 size = (i64)0;
        if (GetFileSizeEx(f, &size) == (i32)0 || size < (i64)0 || size > (i64)$7FFFFFFF)
            {
            CloseHandle(f);
            return (pointer)0;
            }
        u32 n = (u32)size;
        Data* d = Data.withLength(n);
        u32 at = (u32)0;
        while (at < n)
            {
            u32 got = (u32)0;
            if (ReadFile(f, (pointer)(d.bytes() + at), n - at, &got, (pointer)0) == (i32)0 || got == (u32)0)
                break;
            at = at + got;
            }
        if (at != n)
            {
            CloseHandle(f);
            return (pointer)0;
            }
        *hash = Sha256.hex(d.bytes(), n);
        return f;
        }

    // One argument as CreateProcessW's command line spells it, for a
    // program that reads its arguments as the C runtime does.
    static String* _quote(String* a)
        {
        bool plain = a.byteLength() > (u32)0;
        for (u32 i = (u32)0; i < a.byteLength() && plain; i++)
            {
            u8 c = a.byteAt(i);
            if (c == (u8)' ' || c == (u8)'\t' || c == (u8)'"')
                plain = false;
            }
        if (plain)
            return a;
        String* q = String.withCString("\"");
        u32 slashes = (u32)0;
        for (u32 i = (u32)0; i < a.byteLength(); i++)
            {
            u8 c = a.byteAt(i);
            if (c == (u8)'\\')
                {
                slashes++;
                continue;
                }
            for (u32 k = (u32)0; k < (c == (u8)'"' ? slashes * (u32)2 + (u32)1 : slashes); k++)
                q.appendByte((u8)'\\');
            slashes = (u32)0;
            q.appendByte(c);
            }
        for (u32 k = (u32)0; k < slashes * (u32)2; k++)
            q.appendByte((u8)'\\');
        q.appendByte((u8)'"');
        return q;
        }

    // The recorded worker for `name` started, hidden and detached, and its
    // pipe waited for (ten seconds at most): null when it answers, else why. Only an
    // executable whose SHA-256 is the one recorded is started, through the
    // handle it was hashed by, held so the file cannot change in between. It
    // gets the user's default environment (as a new logon has it, nothing
    // of this program's) and XC_IPC_SERVE.
    static String* launch(String* name)
        {
        String* path = IPCWin.recorded(name, "path");
        String* want = IPCWin.recorded(name, "sha256");
        if (path == (String*)0 || want == (String*)0)
            return String.withCString("its record is incomplete");
        String* hash = (String*)0;
        pointer f = IPCWin.openImage(path, &hash);
        if (f == (pointer)0)
            return String.withFormat("%s cannot be opened (error %u)", path.cString(), GetLastError());
        if (hash == (String*)0 || !hash.equals(want))
            {
            CloseHandle(f);
            return String.withFormat("%s is not the executable installed: its SHA-256 has changed", path.cString());
            }
        String* cmd = IPCWin._quote(path);
        String* args = IPCWin.recorded(name, "args");
        if (args != (String*)0)
            {
            Array* lines = args.splitOnByte((u8)'\n');
            for (u32 i = (u32)0; i < lines.count(); i++)
                {
                String* l = (String*)lines.get(i);
                if (l.byteLength() == (u32)0 && i == lines.count() - (u32)1)
                    continue;
                cmd.appendCString(" ");
                cmd.append(IPCWin._quote(IPCWin._unescape(l)));
                }
            }
        pointer env = IPCWin._environment(name);
        u16* wcmd = IPCWinText.wide(cmd);
        String* dir = path;
        u32 cut = dir.byteLength();
        while (cut > (u32)0 && dir.byteAt(cut - (u32)1) != (u8)'\\')
            cut--;
        u16* wdir = IPCWinText.wide(cut > (u32)1 ? dir.substringBytes((u32)0, cut - (u32)1) : dir);
        u8 si[104];                     // STARTUPINFOW
        Memory.wipe((pointer)&si[0], (u64)104);
        *(u32*)(pointer)&si[0] = (u32)104;
        u8 pi[24];                      // PROCESS_INFORMATION
        Memory.wipe((pointer)&pi[0], (u64)24);
        // The program is the command line's first word, quoted when it has a
        // space (_quote), so no shorter path is taken for it.
        // DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT | CREATE_NO_WINDOW
        i32 ok = CreateProcessW((u16*)0, wcmd, (pointer)0, (pointer)0, (i32)0, (u32)$08000608, env, wdir,
                                (pointer)&si[0], (pointer)&pi[0]);
        u32 err = ok == (i32)0 ? GetLastError() : (u32)0;
        CloseHandle(f);
        delete wcmd;
        delete wdir;
        if (env != (pointer)0)
            delete (u16*)env;
        if (ok == (i32)0)
            return String.withFormat("CreateProcessW failed (error %u)", err);
        pointer proc = *(pointer*)(pointer)&pi[0];
        CloseHandle(*(pointer*)(pointer)&pi[8]);
        for (u32 i = (u32)0; i < (u32)100; i++)
            {
            if (IPCWin.serves(name))
                {
                CloseHandle(proc);
                return (String*)0;
                }
            if (WaitForSingleObject(proc, (u32)0) == (u32)0)
                {
                CloseHandle(proc);
                return String.withCString("it exited before it served");
                }
            Sleep((u32)100);
            }
        CloseHandle(proc);
        return String.withCString("it did not serve within ten seconds");
        }

    // The user's default environment (CreateEnvironmentBlock, not this
    // program's) and XC_IPC_SERVE=name, as a UTF-16 block the caller deletes;
    // null for none (then only XC_IPC_SERVE is lost, so this never fails).
    static pointer _environment(String* name)
        {
        pointer ue = LoadLibraryA("userenv.dll");
        _IPCWinEnv_t* make = ue == (pointer)0 ? (_IPCWinEnv_t*)0 : (_IPCWinEnv_t*)GetProcAddress(ue, "CreateEnvironmentBlock");
        _IPCWinEnvFree_t* free = ue == (pointer)0 ? (_IPCWinEnvFree_t*)0 : (_IPCWinEnvFree_t*)GetProcAddress(ue, "DestroyEnvironmentBlock");
        pointer tok = (pointer)0;
        pointer base = (pointer)0;
        if (make != (_IPCWinEnv_t*)0 && OpenProcessToken(GetCurrentProcess(), (u32)$000A, &tok) != (i32)0)   // TOKEN_QUERY | TOKEN_DUPLICATE
            {
            make(&base, tok, (i32)0);
            CloseHandle(tok);
            }
        // SystemRoot, which a process cannot start without, from the system
        // when the default block has none (as in a session with no profile).
        bool hasRoot = false;
        u16* bb = (u16*)base;
        for (u32 q = (u32)0; bb != (u16*)0 && !(bb[q] == (u16)0 && bb[q + (u32)1] == (u16)0); q++)
            if ((q == (u32)0 || bb[q - (u32)1] == (u16)0) && (bb[q] == (u16)'S' || bb[q] == (u16)'s')
                && (bb[q + (u32)6] == (u16)'R' || bb[q + (u32)6] == (u16)'r') && bb[q + (u32)10] == (u16)'=')
                hasRoot = true;
        // The entries added: SystemRoot when it is missing, then XC_IPC_SERVE.
        Array* adds = new Array();
        if (!hasRoot)
            {
            u16 wd[512];
            u32 wn = GetWindowsDirectoryW(&wd[0], (u32)512);
            if (wn > (u32)0 && wn < (u32)512)
                {
                wd[wn] = (u16)0;
                adds.add((Object*)String.withFormat("SystemRoot=%s", IPCWinText.narrow(&wd[0]).cString()));
                }
            }
        adds.add((Object*)String.withFormat("XC_IPC_SERVE=%s", name.cString()));
        u32 addn = (u32)0;
        for (u32 q = (u32)0; q < adds.count(); q++)
            addn = addn + ((String*)adds.get(q)).byteLength() * (u32)2 + (u32)1;
        // The block's length, to its final NUL (two in a row).
        u32 n = (u32)0;
        u16* b = (u16*)base;
        if (b != (u16*)0)
            while (!(b[n] == (u16)0 && b[n + (u32)1] == (u16)0))
                n++;
        u16* out = new u16[n + addn + (u32)3];
        u32 at = (u32)0;
        // The default block's entries, an XC_IPC_SERVE among them left out.
        u32 i = (u32)0;
        while (b != (u16*)0 && i < n + (u32)1)
            {
            u32 j = i;
            while (b[j] != (u16)0)
                j++;
            bool ours = j - i >= (u32)13 && b[i] == (u16)'X' && b[i + (u32)1] == (u16)'C' && b[i + (u32)2] == (u16)'_'
                     && b[i + (u32)3] == (u16)'I' && b[i + (u32)4] == (u16)'P' && b[i + (u32)5] == (u16)'C' && b[i + (u32)12] == (u16)'=';
            if (!ours && j > i)
                {
                for (u32 k = i; k <= j; k++)
                    out[at++] = b[k];
                }
            i = j + (u32)1;
            }
        for (u32 q = (u32)0; q < adds.count(); q++)
            {
            u16* w = IPCWinText.wide((String*)adds.get(q));
            for (u32 k = (u32)0; w[k] != (u16)0; k++)
                out[at++] = w[k];
            out[at++] = (u16)0;
            delete w;
            }
        out[at++] = (u16)0;
        if (base != (pointer)0 && free != (_IPCWinEnvFree_t*)0)
            free(base);
        return (pointer)out;
        }

    static void _delete(String* path)
        {
        u16* w = IPCWinText.wide(path);
        DeleteFileW(w);
        delete w;
        }

    // A recorded argument back from its line ("\\" and "\n" escaped).
    static String* _unescape(String* l)
        {
        String* s = new String();
        for (u32 i = (u32)0; i < l.byteLength(); i++)
            {
            u8 c = l.byteAt(i);
            if (c == (u8)'\\' && i + (u32)1 < l.byteLength())
                {
                i++;
                s.appendByte(l.byteAt(i) == (u8)'n' ? (u8)'\n' : l.byteAt(i));
                continue;
                }
            s.appendByte(c);
            }
        return s;
        }

    // A worker serving `name` stopped, if it is the recorded executable.
    static void _stopWorker(String* name)
        {
        String* path = IPCWin.recorded(name, "path");
        pointer h = IPCWin.openPipe(name);
        if (h == (pointer)0 || path == (String*)0)
            {
            if (h != (pointer)0)
                CloseHandle(h);
            return;
            }
        u32 pid = (u32)0;
        GetNamedPipeServerProcessId(h, &pid);
        CloseHandle(h);
        IPCWinPeer* p = IPCWinPeer.open(pid);
        if (p == (IPCWinPeer*)0 || p.image == (String*)0 || !p.image.lowercased().equals(path.lowercased()))
            return;
        pointer t = OpenProcess((u32)$100001, (i32)0, pid);          // PROCESS_TERMINATE | SYNCHRONIZE
        if (t == (pointer)0)
            return;
        TerminateProcess(t, (u32)1);
        WaitForSingleObject(t, (u32)5000);
        CloseHandle(t);
        }

    // Records `a` for this user: its executable's path and SHA-256 and its
    // arguments. An earlier install of the name is replaced, and its worker
    // stopped. The first client to find no worker starts it.
    static IPCError* install(IPCService* a)
        {
        if (a.isSystem())
            return IPCWin.installSystem(a);
        if (!IPCWin.nameOK(a.name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a name is letters, digits, '.', '-' and '_'");
        String* exe = a.executable;
        if (exe == (String*)0 || exe.byteLength() < (u32)3 || exe.byteAt((u32)1) != (u8)':' || !Files.exists(exe))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: the executable must be a whole path to a file: %s",
                                                                           exe == (String*)0 ? "none" : exe.cString()));
        String* hash = (String*)0;
        pointer f = IPCWin.openImage(exe, &hash);
        if (f == (pointer)0)
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: %s cannot be read", exe.cString()));
        CloseHandle(f);
        IPCWin._stopWorker(a.name);
        Files.createDirectory(IPCWin.recordDir());
        String* args = new String();
        for (u32 i = (u32)0; a.arguments != (Array*)0 && i < a.arguments.count(); i++)
            {
            String* v = (String*)a.arguments.get(i);
            for (u32 k = (u32)0; k < v.byteLength(); k++)
                {
                u8 c = v.byteAt(k);
                if (c == (u8)'\\')
                    args.appendCString("\\\\");
                else if (c == (u8)'\n')
                    args.appendCString("\\n");
                else
                    args.appendByte(c);
                }
            args.appendCString("\n");
            }
        if (!Files.writeText(IPCWin._recordPath(a.name, "path"), exe) || !Files.writeText(IPCWin._recordPath(a.name, "sha256"), hash)
            || !Files.writeText(IPCWin._recordPath(a.name, "args"), args))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: %s cannot be written", IPCWin.recordDir().cString()));
        return (IPCError*)0;
        }

    // The worker exits idle: a service tells the system it stopped.
    static void leaving(void)
        {
        IPCWinService.stopped();
        }

    // ── A system worker: a service ──────────────────────────────────────

    static String* systemPipeName(String* name)
        {
        String* p = String.withCString("\\\\.\\pipe\\xc-ipc\\system\\");
        p.append(name);
        return p;
        }

    static String* serviceName(String* name)
        {
        String* p = String.withCString("xc-ipc.");
        p.append(name);
        return p;
        }

    // Where system installs are recorded: %ProgramData%\xc-ipc, which only
    // SYSTEM and the Administrators may write.
    static String* systemDir(void)
        {
        String* base = Platform.env(String.withCString("ProgramData"));
        if (base.byteLength() == (u32)0)
            base = String.withCString("C:\\ProgramData");
        String* d = String.withString(base);
        d.appendCString("\\xc-ipc");
        return d;
        }

    static String* _systemPath(String* name, string ext)
        {
        String* p = IPCWin.systemDir();
        p.appendCString("\\");
        p.append(name);
        p.appendCString(".");
        p.appendCString(ext);
        return p;
        }

    // What the system install of `name` recorded under `ext`, or null: also
    // null when the record or its folder may be written by anyone but
    // SYSTEM and the Administrators, so no user can plant one.
    static String* systemRecorded(String* name, string ext)
        {
        String* p = IPCWin._systemPath(name, ext);
        if (!Files.exists(p) || IPCWinPeer._writableOne(IPCWin.systemDir()) != (String*)0 || IPCWinPeer._writableOne(p) != (String*)0)
            return (String*)0;
        return Files.readText(p);
        }

    static pointer _openService(String* name, u32 access)
        {
        pointer scm = OpenSCManagerW((u16*)0, (u16*)0, (u32)1);         // SC_MANAGER_CONNECT
        if (scm == (pointer)0)
            return (pointer)0;
        u16* w = IPCWinText.wide(IPCWin.serviceName(name));
        pointer svc = OpenServiceW(scm, w, access);
        u32 err = GetLastError();
        delete w;
        CloseServiceHandle(scm);
        if (svc == (pointer)0)
            SetLastError(err);
        return svc;
        }

    // Whether a service for `name` is installed.
    static bool serviceExists(String* name)
        {
        pointer svc = IPCWin._openService(name, (u32)4);                // SERVICE_QUERY_STATUS
        if (svc != (pointer)0)
            {
            CloseServiceHandle(svc);
            return true;
            }
        return GetLastError() == (u32)5;                                // ERROR_ACCESS_DENIED: it exists
        }

    // The service's SID: SYSTEM, or its own virtual account's.
    static String* serviceAccount(String* name)
        {
        String* a = IPCWin.systemRecorded(name, "account");
        if (a == (String*)0)
            return (String*)0;
        if (a.equals(String.withCString("LocalSystem")))
            return String.withCString("S-1-5-18");
        u8 sid[68];
        u32 sidLen = (u32)68;
        u16 dom[256];
        u32 domLen = (u32)256;
        u32 use = (u32)0;
        u16* w = IPCWinText.wide(String.withFormat("NT SERVICE\\%s", IPCWin.serviceName(name).cString()));
        i32 ok = LookupAccountNameW((u16*)0, w, (pointer)&sid[0], &sidLen, &dom[0], &domLen, &use);
        delete w;
        return ok != (i32)0 ? IPCWinText.sid((pointer)&sid[0]) : (String*)0;
        }

    // A client's default requirement of a system worker: running as the
    // service's account (it names itself the pipe's owner) and the
    // executable installed; null when there is no trustworthy record.
    static IPCRequirement* systemWorkerDefault(String* name)
        {
        String* h = IPCWin.systemRecorded(name, "sha256");
        String* who = IPCWin.serviceAccount(name);
        if (h == (String*)0 || who == (String*)0)
            return (IPCRequirement*)0;
        return IPCRequirement.make("windowsUser", who).and(IPCRequirement.executableHash(h));
        }

    // Starts the service for `name` and waits for its pipe; null, or why not.
    static String* startService(String* name)
        {
        if (IPCWin.systemStatus(name) == IPCStatus.workerChanged())
            return String.withCString("its executable is not the one installed");
        pointer svc = IPCWin._openService(name, (u32)$14);              // SERVICE_START | SERVICE_QUERY_STATUS
        if (svc == (pointer)0)
            return String.withFormat("its service cannot be opened (error %u)", GetLastError());
        if (StartServiceW(svc, (u32)0, (pointer)0) == (i32)0 && GetLastError() != (u32)1056)   // ERROR_SERVICE_ALREADY_RUNNING
            {
            u32 err = GetLastError();
            CloseServiceHandle(svc);
            return String.withFormat("its service did not start (error %u)", err);
            }
        String* full = IPCWin.systemPipeName(name);
        for (u32 i = (u32)0; i < (u32)100; i++)
            {
            if (IPCWin.servesNamed(full))
                {
                CloseServiceHandle(svc);
                return (String*)0;
                }
            // Still stopped: just after a crash the system may restart it
            // itself (its failure action, after a second), or start it now
            // a moment late; asked again once, given up after three seconds.
            u32 st[7];
            if (QueryServiceStatus(svc, (pointer)&st[0]) != (i32)0 && st[1] == (u32)1)          // SERVICE_STOPPED
                {
                if (i == (u32)15)
                    StartServiceW(svc, (u32)0, (pointer)0);
                if (i >= (u32)30)
                    {
                    CloseServiceHandle(svc);
                    return String.withFormat("its service stopped (exit %u, %u)", st[3], st[4]);
                    }
                }
            Sleep((u32)100);
            }
        CloseServiceHandle(svc);
        return String.withCString("its service did not open its pipe within 10 seconds");
        }

    static i32 systemStatus(String* name)
        {
        if (IPCWin.servesNamed(IPCWin.systemPipeName(name)))
            return IPCStatus.running();
        if (!IPCWin.serviceExists(name))
            return IPCStatus.notInstalled();
        String* path = IPCWin.systemRecorded(name, "path");
        String* want = IPCWin.systemRecorded(name, "sha256");
        String* now = (String*)0;
        pointer f = path != (String*)0 ? IPCWin.openImage(path, &now) : (pointer)0;
        if (f != (pointer)0)
            CloseHandle(f);
        if (want == (String*)0 || now == (String*)0 || !now.equals(want))
            return IPCStatus.workerChanged();
        return IPCStatus.installed();
        }

    static void _stopService(pointer svc)
        {
        u32 st[7];
        ControlService(svc, (u32)1, (pointer)&st[0]);                   // SERVICE_CONTROL_STOP
        for (u32 i = (u32)0; i < (u32)100; i++)
            {
            if (QueryServiceStatus(svc, (pointer)&st[0]) == (i32)0 || st[1] == (u32)1)
                return;
            Sleep((u32)100);
            }
        }

    // Installs `a` as a service, run as its own virtual account or as
    // LocalSystem, started on demand by its first client; needs an
    // administrator.
    static IPCError* installSystem(IPCService* a)
        {
        if (!IPCWin.nameOK(a.name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a name is letters, digits, '.', '-' and '_'");
        if (a.clientRequirement() == (IPCRequirement*)0)
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a system worker serves every user of the machine: say which clients it accepts "
                                  "with clients(), for example IPCRequirement.interactiveUsers(), IPCRequirement.administrators() or a signer");
        String* exe = a.executable;
        if (exe == (String*)0 || exe.byteLength() < (u32)3 || exe.byteAt((u32)1) != (u8)':' || !Files.exists(exe))
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: the executable must be a whole path to a file: %s",
                                                                           exe == (String*)0 ? "none" : exe.cString()));
        String* open = IPCWinPeer._writable(exe);
        if (open != (String*)0)
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: a system worker's executable must be one only "
                                                                           "administrators can change, and %s", open.cString()));
        String* hash = (String*)0;
        pointer f = IPCWin.openImage(exe, &hash);
        if (f == (pointer)0)
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: %s cannot be read", exe.cString()));
        CloseHandle(f);
        pointer scm = OpenSCManagerW((u16*)0, (u16*)0, (u32)3);         // SC_MANAGER_CONNECT | SC_MANAGER_CREATE_SERVICE
        if (scm == (pointer)0)
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: a system worker is installed by an administrator (an elevated process)");
        // An earlier install replaced.
        pointer old = IPCWin._openService(a.name, (u32)$10024);         // DELETE | SERVICE_STOP | SERVICE_QUERY_STATUS
        if (old != (pointer)0)
            {
            IPCWin._stopService(old);
            DeleteService(old);
            CloseServiceHandle(old);
            for (u32 i = (u32)0; i < (u32)50 && IPCWin.serviceExists(a.name); i++)
                Sleep((u32)100);
            }
        // The record's folder, made with SYSTEM and the Administrators alone
        // able to write it; one found that others may write is refused.
        String* dir = IPCWin.systemDir();
        if (!Files.exists(dir))
            {
            pointer sd = (pointer)0;
            u16* t = IPCWinText.wide(String.withCString("D:P(A;OICI;GA;;;SY)(A;OICI;GA;;;BA)(A;OICI;GR;;;BU)"));
            ConvertStringSecurityDescriptorToSecurityDescriptorW(t, (u32)1, &sd, (u32*)0);
            delete t;
            u64 sa[3];
            sa[0] = (u64)24;
            sa[1] = (u64)sd;
            sa[2] = (u64)0;
            u16* w = IPCWinText.wide(dir);
            CreateDirectoryW(w, (pointer)&sa[0]);
            delete w;
            LocalFree(sd);
            }
        String* bad = IPCWinPeer._writableOne(dir);
        if (bad != (String*)0)
            {
            CloseServiceHandle(scm);
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: %s", bad.cString()));
            }
        String* cmd = IPCWin._quote(exe);
        for (u32 i = (u32)0; a.arguments != (Array*)0 && i < a.arguments.count(); i++)
            {
            cmd.appendCString(" ");
            cmd.append(IPCWin._quote((String*)a.arguments.get(i)));
            }
        String* account = a.isLocalSystem() ? String.withCString("LocalSystem") : String.withCString("virtual");
        if (!Files.writeText(IPCWin._systemPath(a.name, "path"), exe) || !Files.writeText(IPCWin._systemPath(a.name, "sha256"), hash)
            || !Files.writeText(IPCWin._systemPath(a.name, "account"), account)
            || !Files.writeText(IPCWin._systemPath(a.name, "clients"), IPCWin.encode(a.clientRequirement())))
            {
            CloseServiceHandle(scm);
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: %s cannot be written", dir.cString()));
            }
        String* svcName = IPCWin.serviceName(a.name);
        u16* wn = IPCWinText.wide(svcName);
        u16* wd = IPCWinText.wide(String.withFormat("xc IPC: %s", a.name.cString()));
        u16* wc = IPCWinText.wide(cmd);
        u16* wa = IPCWinText.wide(a.isLocalSystem() ? String.withCString("LocalSystem") : String.withFormat("NT SERVICE\\%s", svcName.cString()));
        // SERVICE_ALL_ACCESS, SERVICE_WIN32_OWN_PROCESS, SERVICE_DEMAND_START, SERVICE_ERROR_NORMAL
        pointer svc = CreateServiceW(scm, wn, wd, (u32)$F01FF, (u32)$10, (u32)3, (u32)1, wc, (u16*)0, (u32*)0, (u16*)0, wa, (u16*)0);
        u32 err = GetLastError();
        delete wd;
        delete wc;
        delete wa;
        CloseServiceHandle(scm);
        if (svc == (pointer)0)
            {
            delete wn;
            return IPCError.with(IPCError.notInstalled(), String.withFormat("IPC.install: the service cannot be made (error %u)", err));
            }
        u32 sidType = (u32)1;                                           // SERVICE_SID_TYPE_UNRESTRICTED
        ChangeServiceConfig2W(svc, (u32)5, (pointer)&sidType);          // SERVICE_CONFIG_SERVICE_SID_INFO
        if (a.restartOnCrash)
            {
            // Restarted a second after a crash, three times a day at most.
            u32 acts[6];
            for (u32 i = (u32)0; i < (u32)3; i++)
                {
                acts[i * (u32)2] = (u32)1;                              // SC_ACTION_RESTART
                acts[i * (u32)2 + (u32)1] = (u32)1000;
                }
            u64 fa[5];
            fa[0] = (u64)86400;
            fa[1] = (u64)0;
            fa[2] = (u64)0;
            fa[3] = (u64)3;
            fa[4] = (u64)&acts[0];
            ChangeServiceConfig2W(svc, (u32)2, (pointer)&fa[0]);        // SERVICE_CONFIG_FAILURE_ACTIONS
            }
        // Its environment, from the service's own registry key: the name it
        // serves, and that it is a service.
        String* env = String.withFormat("XC_IPC_SERVE=%s", a.name.cString());
        u16* we = IPCWinText.wide(env);
        u32 en = (u32)0;
        while (we[en] != (u16)0)
            en++;
        u16* block = new u16[en + (u32)20];
        for (u32 i = (u32)0; i < en; i++)
            block[i] = we[i];
        u16* tail = IPCWinText.wide(String.withCString("XC_IPC_SERVICE=1"));
        u32 at = en + (u32)1;
        block[en] = (u16)0;
        for (u32 i = (u32)0; tail[i] != (u16)0; i++)
            block[at++] = tail[i];
        block[at++] = (u16)0;
        block[at++] = (u16)0;
        u16* key = IPCWinText.wide(String.withFormat("SYSTEM\\CurrentControlSet\\Services\\%s", svcName.cString()));
        u16* val = IPCWinText.wide(String.withCString("Environment"));
        i32 rc = RegSetKeyValueW((pointer)(u64)$80000002, key, val, (u32)7, (pointer)block, at * (u32)2);   // HKEY_LOCAL_MACHINE, REG_MULTI_SZ
        delete key;
        delete val;
        delete we;
        delete tail;
        delete block;
        // Who may start it: the system's default, and the logged-on users too.
        pointer sd = (pointer)0;
        u16* t = IPCWinText.wide(String.withCString("D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)"
                                                    "(A;;CCLCSWRPLOCRRC;;;IU)(A;;CCLCSWLOCRRC;;;SU)"));
        ConvertStringSecurityDescriptorToSecurityDescriptorW(t, (u32)1, &sd, (u32*)0);
        delete t;
        i32 secured = SetServiceObjectSecurity(svc, (u32)4, sd);        // DACL_SECURITY_INFORMATION
        LocalFree(sd);
        delete wn;
        if (rc != (i32)0 || secured == (i32)0)
            {
            DeleteService(svc);
            CloseServiceHandle(svc);
            return IPCError.withC(IPCError.notInstalled(), "IPC.install: the service's environment or access list cannot be set");
            }
        CloseServiceHandle(svc);
        return (IPCError*)0;
        }

    static IPCError* uninstallSystem(String* name)
        {
        pointer svc = IPCWin._openService(name, (u32)$10024);           // DELETE | SERVICE_STOP | SERVICE_QUERY_STATUS
        if (svc == (pointer)0)
            return IPCError.withC(IPCError.notInstalled(), "IPC.uninstall: a system worker is removed by an administrator (an elevated process)");
        IPCWin._stopService(svc);
        DeleteService(svc);
        CloseServiceHandle(svc);
        IPCWin._delete(IPCWin._systemPath(name, "path"));
        IPCWin._delete(IPCWin._systemPath(name, "sha256"));
        IPCWin._delete(IPCWin._systemPath(name, "account"));
        IPCWin._delete(IPCWin._systemPath(name, "clients"));
        return (IPCError*)0;
        }

    // A requirement as text, for the record: kind, ':' and its value, or
    // and(a,b) / or(a,b); '%', '(', ')', ',' and ':' in a value as %XX.
    static String* encode(IPCRequirement* r)
        {
        String* o = String.withString(r.kind());
        if (r._a != (IPCRequirement*)0)
            {
            o.appendCString("(");
            o.append(IPCWin.encode(r._a));
            o.appendCString(",");
            o.append(IPCWin.encode(r._b));
            o.appendCString(")");
            return o;
            }
        if (r.value() != (String*)0)
            {
            o.appendCString(":");
            String* v = r.value();
            for (u32 i = (u32)0; i < v.byteLength(); i++)
                {
                u8 c = v.byteAt(i);
                if (c == (u8)'%' || c == (u8)'(' || c == (u8)')' || c == (u8)',' || c == (u8)':' || c < (u8)32)
                    o.append(String.withFormat("%%%02X", (u32)c));
                else
                    o.appendByte(c);
                }
            }
        return o;
        }

    static u32 _hex(u8 c)
        {
        if (c >= (u8)'0' && c <= (u8)'9')
            return (u32)(c - (u8)'0');
        if (c >= (u8)'A' && c <= (u8)'F')
            return (u32)(c - (u8)'A') + (u32)10;
        return (u32)0;
        }

    // The requirement encode wrote, from *at in t; null when it is not one.
    static IPCRequirement* decode(String* t, u32* at)
        {
        u32 k = *at;
        while (k < t.byteLength() && t.byteAt(k) != (u8)'(' && t.byteAt(k) != (u8)')' && t.byteAt(k) != (u8)',' && t.byteAt(k) != (u8)':')
            k++;
        String* kind = t.substringBytes(*at, k - *at);
        if (kind.byteLength() == (u32)0)
            return (IPCRequirement*)0;
        IPCRequirement* r = IPCRequirement.make("none", (String*)0);
        r._kind = kind;
        if (k < t.byteLength() && t.byteAt(k) == (u8)'(')
            {
            k++;
            r._a = IPCWin.decode(t, &k);
            if (r._a == (IPCRequirement*)0 || k >= t.byteLength() || t.byteAt(k) != (u8)',')
                return (IPCRequirement*)0;
            k++;
            r._b = IPCWin.decode(t, &k);
            if (r._b == (IPCRequirement*)0 || k >= t.byteLength() || t.byteAt(k) != (u8)')')
                return (IPCRequirement*)0;
            k++;
            }
        else if (k < t.byteLength() && t.byteAt(k) == (u8)':')
            {
            k++;
            String* v = new String();
            while (k < t.byteLength() && t.byteAt(k) != (u8)')' && t.byteAt(k) != (u8)',')
                {
                u8 c = t.byteAt(k);
                if (c == (u8)'%' && k + (u32)2 < t.byteLength())
                    {
                    v.appendByte((u8)(IPCWin._hex(t.byteAt(k + (u32)1)) * (u32)16 + IPCWin._hex(t.byteAt(k + (u32)2))));
                    k = k + (u32)3;
                    }
                else
                    {
                    v.appendByte(c);
                    k++;
                    }
                }
            r._value = v;
            }
        *at = k;
        return r;
        }

    // Removes what install recorded for `name`, and stops its worker.
    static IPCError* uninstall(String* name)
        {
        if (!IPCWin.nameOK(name))
            return IPCError.withC(IPCError.notInstalled(), "IPC.uninstall: a name is letters, digits, '.', '-' and '_'");
        if (IPCWin.recorded(name, "path") == (String*)0 && IPCWin.serviceExists(name))
            return IPCWin.uninstallSystem(name);
        IPCWin._stopWorker(name);
        IPCWin._delete(IPCWin._recordPath(name, "path"));
        IPCWin._delete(IPCWin._recordPath(name, "sha256"));
        IPCWin._delete(IPCWin._recordPath(name, "args"));
        return (IPCError*)0;
        }

    static void connect(IPCConnection* c, String* name, IPCRequirement* worker)
        {
        if (!IPCWin.nameOK(name))
            {
            c._fail(IPCError.withC(IPCError.notInstalled(), "IPC: a name is letters, digits, '.', '-' and '_'"));
            return;
            }
        // This user's worker, else the machine's (a system worker).
        bool system = !IPCWin.serves(name) && IPCWin.recorded(name, "path") == (String*)0
                   && (IPCWin.servesNamed(IPCWin.systemPipeName(name)) || IPCWin.serviceExists(name));
        IPCRequirement* q = worker;
        if (q == (IPCRequirement*)0)
            {
            q = system ? IPCWin.systemWorkerDefault(name) : IPCWin.workerDefault(name);
            if (q == (IPCRequirement*)0)
                {
                c._fail(IPCError.with(IPCError.authenticationFailed(), String.withFormat(
                    "IPC: the system worker for '%s' has no record only administrators can write, in %s: state a requirement",
                    name.cString(), IPCWin.systemDir().cString())));
                return;
                }
            }
        IPCWinTransport* t = IPCWinTransport.open(c, name, q, system);
        if (t == (IPCWinTransport*)0)
            return;
        c._transport = (IPCTransport*)t;
        c._handshake();
        t._helloDone = true;
        }

    // ── The worker ──────────────────────────────────────────────────────

    // An instance of `name`'s pipe: the first with FILE_FLAG_FIRST_PIPE_INSTANCE,
    // so a pipe another process made first is refused, not shared. Null
    // when it cannot be made.
    static pointer makeInstance(String* full, pointer sa, bool first)
        {
        u16* w = IPCWinText.wide(full);
        // PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED [| FILE_FLAG_FIRST_PIPE_INSTANCE];
        // PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_REJECT_REMOTE_CLIENTS
        u32 mode = first ? (u32)$40080003 : (u32)$40000003;
        pointer h = CreateNamedPipeW(w, mode, (u32)14, (u32)255, (u32)_IPCWIN_CHUNK, (u32)_IPCWIN_CHUNK, (u32)0, sa);
        delete w;
        return h == _IPCWIN_INVALID ? (pointer)0 : h;
        }

    // The security attributes the pipe is made with: only this user (and
    // SYSTEM) may open it. Null when they cannot be made.
    static pointer securityFor(bool system)
        {
        String* me = IPCWinText.userOf(GetCurrentProcess());
        if (me == (String*)0)
            return (pointer)0;
        // A system worker's pipe: owned by its account (so a client can tell
        // it from one another user made), and open to the logged-on users.
        String* sddl = system ? String.withFormat("O:%sD:P(A;;GA;;;%s)(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;IU)", me.cString(), me.cString())
                              : String.withFormat("D:P(A;;GA;;;%s)(A;;GA;;;SY)", me.cString());
        u16* w = IPCWinText.wide(sddl);
        pointer sd = (pointer)0;
        i32 ok = ConvertStringSecurityDescriptorToSecurityDescriptorW(w, (u32)1, &sd, (u32*)0);
        delete w;
        if (ok == (i32)0)
            return (pointer)0;
        u8* sa = new u8[24];            // SECURITY_ATTRIBUTES, kept for the worker's life
        Memory.wipe((pointer)sa, (u64)24);
        *(u32*)(pointer)sa = (u32)24;
        *(pointer*)(pointer)(sa + 8) = sd;
        return (pointer)sa;
        }

    static void serve(IPCServed* s, IPCRequirement* clients)
        {
        bool asked = Platform.env(String.withCString("XC_IPC_SERVE")).equals(s.name);
        if (!IPCWin.nameOK(s.name))
            {
            if (asked)
                Stdio.error(String.withFormat("IPC.serve('%s'): a name is letters, digits, '.', '-' and '_'; serving no one\n", s.name.cString()));
            return;
            }
        if (!asked)
            return;
        bool system = Platform.env(String.withCString("XC_IPC_SERVICE")).equals(String.withCString("1"));
        if (system)
            {
            // A service: the system is told it runs (it waits for that), and
            // that it stopped when it cannot serve.
            IPCWinService.start(s.name);
            if (clients == (IPCRequirement*)0)
                IPCWinService.refuse(String.withFormat("IPC.serve('%s'): a system worker serves every user of the machine: say which clients "
                                     "it accepts, for example IPCRequirement.interactiveUsers(), IPCRequirement.administrators() or a signer\n",
                                     s.name.cString()));
            // The clients the install admitted, as well as the worker's own.
            String* rec = IPCWin.systemRecorded(s.name, "clients");
            u32 at = (u32)0;
            IPCRequirement* installed = rec != (String*)0 ? IPCWin.decode(rec, &at) : (IPCRequirement*)0;
            if (installed == (IPCRequirement*)0)
                IPCWinService.refuse(String.withFormat("IPC.serve('%s'): no record of its install in %s\n", s.name.cString(),
                                                       IPCWin.systemDir().cString()));
            clients = clients.and(installed);
            IPCWinService.openProcess();
            }
        String* full = system ? IPCWin.systemPipeName(s.name) : IPCWin.pipeName(s.name);
        pointer sa = IPCWin.securityFor(system);
        if (sa == (pointer)0)
            {
            if (system)
                IPCWinService.refuse(String.withFormat("IPC.serve('%s'): the pipe's access list cannot be made\n", s.name.cString()));
            Stdio.error(String.withFormat("IPC.serve('%s'): the pipe's access list cannot be made; serving no one\n", s.name.cString()));
            return;
            }
        pointer first = IPCWin.makeInstance(full, sa, true);
        if (first == (pointer)0)
            {
            if (system)
                IPCWinService.refuse(String.withFormat("IPC.serve('%s'): another process holds %s\n", s.name.cString(), full.cString()));
            Stdio.error(String.withFormat("IPC.serve('%s'): another process holds %s; serving no one\n", s.name.cString(), full.cString()));
            return;
            }
        IPCWinServer* srv = new IPCWinServer();
        srv.svc = s;
        srv.full = full;
        srv.sa = sa;
        srv.next = first;
        srv.req = clients != (IPCRequirement*)0 ? clients : IPCRequirement.sameUser();
        srv.system = system;
        Thread* th = Thread.spawn(&srv.run);
        th.detach();
        IPCIdle.shared().serving();
        }
    }

// A worker's listener: each client checked, then read on a thread of its own.
class IPCWinServer
    {
    IPCServed* svc;
    String* full;       // the pipe's name
    pointer sa;
    pointer next;       // the instance waiting for the next client
    IPCRequirement* req;
    bool system;        // a service under the Service Control Manager

    void run(void)
        {
        pointer ev = CreateEventW((pointer)0, (i32)1, (i32)0, (u16*)0);
        while (next != (pointer)0)
            {
            pointer h = next;
            u8 ov[32];
            Memory.wipe((pointer)&ov[0], (u64)32);
            *(pointer*)(pointer)&ov[24] = ev;
            bool ok = ConnectNamedPipe(h, (pointer)&ov[0]) != (i32)0;
            if (!ok)
                {
                u32 e = GetLastError();
                u32 n = (u32)0;
                ok = e == (u32)_IPCWIN_CONNECTED
                  || (e == (u32)_IPCWIN_PENDING && GetOverlappedResult(h, (pointer)&ov[0], &n, (i32)1) != (i32)0);
                }
            // The next instance waits before this one is served.
            next = IPCWin.makeInstance(full, sa, false);
            if (!ok)
                {
                CloseHandle(h);
                continue;
                }
            IPCWinClient* k = new IPCWinClient();
            k.svc = svc;
            k.pipe = IPCWinPipe.of(h);
            k.req = req;
            k.system = system;
            Thread* th = Thread.spawn(&k.run);
            th.detach();
            }
        Stdio.error(String.withFormat("IPC.serve('%s'): no more instances of the pipe can be made; serving no one more\n", svc.name.cString()));
        }
    }

// One client of a worker.
class IPCWinClient
    {
    IPCServed* svc;
    IPCWinPipe* pipe;
    IPCWinPeer* peer;
    IPCRequirement* req;
    bool system;        // a system worker's client: raw section handles from the client's process

    void run(void)
        {
        peer = IPCWinPeer.fromPipe(pipe, pipe.peerPid(false));
        if (peer == (IPCWinPeer*)0)
            {
            pipe.close();
            return;
            }
        String* why = peer.why(req);
        if (why != (String*)0)
            {
            // The client hears only that it was refused; why goes to this
            // worker's log.
            Stdio.error(String.withFormat("IPC.serve('%s'): refused a client (pid %u): %s\n", svc.name.cString(), peer.pid, why.cString()));
            IPCError* e = IPCError.withC(IPCError.authenticationFailed(),
                                         "IPC: the worker refused this program: it does not meet the worker's requirement");
            // After the client's first message, so that it is not writing
            // into a pipe already closed when the refusal comes.
            pipe.waitData((u32)5000);
            IPCWinWire.put(pipe, peer.target(), IPCMessage.error(), (u64)0, (u32)0, Coder.archive((Object*)e, (u8)0));
            pipe.close();
            return;
            }
        IPCClient* who = IPCClient.make((i32)peer.pid, (u32)0);
        who._sid = peer.user;
        IPCIdle* idle = IPCIdle.shared();
        idle.clientIn();
        while (true)
            {
            IPCError* bad = (IPCError*)0;
            IPCMessage* m = IPCWinWire.take(pipe, svc.limits, &bad,
                                            system && peer.canDup ? peer.proc : (pointer)0, system);
            if (m == (IPCMessage*)0)
                break;
            // The client is still the process that was checked, at each call.
            if (!peer.same(pipe, false))
                break;
            if (bad != (IPCError*)0)
                {
                if (m.callId != (u64)0)
                    IPCWinWire.put(pipe, peer.target(), IPCMessage.error(), m.callId, (u32)0, Coder.archive((Object*)bad, (u8)0));
                continue;
                }
            _received(m, who, idle);
            }
        pipe.close();
        idle.enter();
        svc._gone(who);
        svc.queue.addBlock(block void(void) { idle.leave(); });
        idle.clientOut();
        }

    void _received(IPCMessage* m, IPCClient* who, IPCIdle* idle)
        {
        IPCWinPipe* p = pipe;
        pointer proc = peer.target();
        u64 id = m.callId;
        if (m.kind == IPCMessage.hello())
            {
            // A system worker says it takes section handles from its
            // clients' processes (IPCHello.capRawBuffers).
            IPCWinWire.put(p, proc, IPCMessage.helloAck(), id, (u32)0,
                           IPC._helloRecordCaps(svc.iface, system ? IPCHello.capRawBuffers() : (u32)0));
            return;
            }
        if (m.kind != IPCMessage.call())
            {
            IPCError* e = IPCError.withC(IPCError.decodeFailed(), "IPC: a client sent a message that is not a call");
            if (id != (u64)0)
                IPCWinWire.put(p, proc, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)e, (u8)0));
            return;
            }
        IPCReplier* r = new IPCReplier();
        r._wantsReply = id != (u64)0;
        r._limits = svc.limits;
        r._out = block void(Data* d, Error* e) {
            if (e != (Error*)0)
                IPCWinWire.put(p, proc, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCError.from(e), (u8)0));
            else
                {
                i32 rc = IPCWinWire.put(p, proc, IPCMessage.reply(), id, (u32)0, d);
                if (rc >= (i32)2)
                    IPCWinWire.put(p, proc, IPCMessage.error(), id, (u32)0, Coder.archive((Object*)IPCWinWire._cannotSend(rc), (u8)0));
                }
        };
        u32 method = m.method;
        Data* payload = IPCPayload.limited(m.payload, svc.limits);
        IPCServed* sv = svc;
        idle.enter();
        sv.queue.addBlock(block void(void) {
            IPCDispatch_t^ d = sv.iface.dispatch;
            if (d)
                IPC._dispatch(d, sv.impl, method, payload, r, who);
            idle.leave();
        });
        }
    }

// ── The service side of a system worker ───────────────────────────────
// The Service Control Manager's callbacks run on threads of its own; they
// touch only these.
u16* _ipcWinSvcName;
pointer _ipcWinSvcStatus;
pointer _ipcWinSvcStop;     // set once the system says it runs
pointer _ipcWinSvcQuit;     // set when the system asks it to stop
u32 _ipcWinSvcState;

void _ipcWinSvcReport(u32 state, u32 exitCode, u32 specific)
    {
    if (_ipcWinSvcStatus == (pointer)0)
        return;
    u32 st[7];
    st[0] = (u32)$10;                                       // SERVICE_WIN32_OWN_PROCESS
    st[1] = state;
    st[2] = state == (u32)4 ? (u32)5 : (u32)0;              // RUNNING: STOP | SHUTDOWN accepted
    st[3] = exitCode;
    st[4] = specific;
    st[5] = (u32)0;
    st[6] = state == (u32)3 ? (u32)5000 : (u32)0;           // STOP_PENDING: a wait hint
    _ipcWinSvcState = state;
    SetServiceStatus(_ipcWinSvcStatus, (pointer)&st[0]);
    }

u32 _ipcWinSvcControl(u32 control, u32 type, pointer data, pointer ctx)
    {
    if (control == (u32)1 || control == (u32)5)             // STOP, SHUTDOWN
        {
        // Answered at once; the service's main thread ends the process.
        _ipcWinSvcReport((u32)3, (u32)0, (u32)0);
        SetEvent(_ipcWinSvcQuit);
        return (u32)0;
        }
    if (control == (u32)4)                                  // INTERROGATE
        return (u32)0;
    return (u32)120;                                        // ERROR_CALL_NOT_IMPLEMENTED
    }

void _ipcWinSvcMain(u32 argc, pointer argv)
    {
    _ipcWinSvcStatus = RegisterServiceCtrlHandlerExW(_ipcWinSvcName, (pointer)&_ipcWinSvcControl, (pointer)0);
    _ipcWinSvcReport((u32)4, (u32)0, (u32)0);              // SERVICE_RUNNING
    SetEvent(_ipcWinSvcStop);
    // The process ends with the worker (IPCWinService.stopped) or here,
    // when the system asks it to stop.
    WaitForSingleObject(_ipcWinSvcQuit, (u32)$FFFFFFFF);
    _ipcWinSvcReport((u32)1, (u32)0, (u32)0);
    ExitProcess((u32)0);
    }

class IPCWinService
    {
    // Connects to the Service Control Manager, on a thread of its own, and
    // waits until it says the service runs (at most 30 seconds).
    static void start(String* name)
        {
        if (_ipcWinSvcName != (u16*)0)
            return;
        _ipcWinSvcName = IPCWinText.wide(IPCWin.serviceName(name));
        _ipcWinSvcStop = CreateEventW((pointer)0, (i32)1, (i32)0, (u16*)0);
        _ipcWinSvcQuit = CreateEventW((pointer)0, (i32)1, (i32)0, (u16*)0);
        Thread* th = Thread.spawn(&IPCWinService.dispatch);
        th.detach();
        WaitForSingleObject(_ipcWinSvcStop, (u32)30000);
        }

    static void dispatch(void)
        {
        pointer table[4];
        table[0] = (pointer)_ipcWinSvcName;
        table[1] = (pointer)&_ipcWinSvcMain;
        table[2] = (pointer)0;
        table[3] = (pointer)0;
        if (StartServiceCtrlDispatcherW((pointer)&table[0]) == (i32)0)
            SetEvent(_ipcWinSvcStop);                      // not started as a service
        }

    // Tells the system the service stopped, as the worker exits idle.
    static void stopped(void)
        {
        _ipcWinSvcReport((u32)1, (u32)0, (u32)0);
        }

    // The worker cannot serve: says why, tells the system it stopped with
    // an error (which no failure action restarts), and exits.
    static void refuse(String* why)
        {
        Stdio.error(why);
        _ipcWinSvcReport((u32)1, (u32)1066, (u32)1);       // ERROR_SERVICE_SPECIFIC_ERROR
        Process.exit((i32)1);
        }

    // Lets the logged-on users see who this process is (its image, to check
    // its hash) and wait for it, which a service's account otherwise denies.
    static void openProcess(void)
        {
        String* me = IPCWinText.userOf(GetCurrentProcess());
        if (me == (String*)0)
            return;
        pointer sd = (pointer)0;
        u16* t = IPCWinText.wide(String.withFormat("D:(A;;GA;;;SY)(A;;GA;;;%s)(A;;GA;;;BA)(A;;0x101000;;;IU)", me.cString()));
        ConvertStringSecurityDescriptorToSecurityDescriptorW(t, (u32)1, &sd, (u32*)0);
        delete t;
        if (sd == (pointer)0)
            return;
        i32 present = (i32)0;
        i32 defaulted = (i32)0;
        pointer dacl = (pointer)0;
        GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted);
        SetSecurityInfo(GetCurrentProcess(), (u32)6, (u32)4, (pointer)0, (pointer)0, dacl, (pointer)0);   // SE_KERNEL_OBJECT, DACL
        LocalFree(sd);
        }
    }
