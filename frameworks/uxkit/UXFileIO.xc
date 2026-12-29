// UXFileIO.xc — read and write a whole file: what a document-based app needs to open and save.
//
// The stdlib's Files.xc exists only on the host archs, which left an app like Rocks unable to save
// anywhere else.  This is libc's stdio, which every native target UXKit runs on has -- macOS, Linux,
// Windows, iOS and Android in their sandboxes, and GEM through its own libc.  The web has no file
// system: wasm32 uses the driver's own file store where it has one (the web driver's: files by path
// where the module runs, a write is the browser's download when it is closed, and a file the user
// opens (UXOpenPanel) is put there by the picker), and otherwise the host file layer (Files.xc's
// on wasm32: real files under node, the Origin Private File System in a browser).
//
// SAVING IS ATOMIC.  The bytes go to `path` + ".uxtmp" first and are renamed over the original only
// once all of them are written and the file is closed, so a full disk or a failed write leaves the
// previous document untouched instead of truncating it.  (Windows' rename will not replace an
// existing file, so there the original is removed first -- still after the new bytes are safely on
// disk.)
#import "Data.xc"
#import "UXString.xc"
#import "UXLibc.xc"
#import "UXViewDriver.xc" // the driver's file store (storeOpen...), where it keeps one

#if ARCH_wasm32
// The host file layer (Files.xc's on wasm32).
i32 _xt_file_open(u8* path, u8* mode);
i32 _xt_file_read(i32 handle, u8* buf, u32 n);
i32 _xt_file_write(i32 handle, u8* buf, u32 n);
void _xt_file_close(i32 handle);
i32 _xt_file_size(u8* path);
// The driver's store where it has one (the web), else the host file layer.
i32 uxFileSysOpen(u8* path, u8* mode)
    {
    if (gDriver != (UXViewDriver*)0)
        {
        callback f i32(u8*, u8*) = &gDriver.storeOpen;
        if (f)
            {
            return f(path, mode);
            }
        }
    return _xt_file_open(path, mode);
    }
i32 uxFileSysRead(i32 handle, u8* buf, u32 n)
    {
    if (gDriver != (UXViewDriver*)0)
        {
        callback f i32(i32, u8*, u32) = &gDriver.storeRead;
        if (f)
            {
            return f(handle, buf, n);
            }
        }
    return _xt_file_read(handle, buf, n);
    }
i32 uxFileSysWrite(i32 handle, u8* buf, u32 n)
    {
    if (gDriver != (UXViewDriver*)0)
        {
        callback f i32(i32, u8*, u32) = &gDriver.storeWrite;
        if (f)
            {
            return f(handle, buf, n);
            }
        }
    return _xt_file_write(handle, buf, n);
    }
void uxFileSysClose(i32 handle)
    {
    if (gDriver != (UXViewDriver*)0)
        {
        callback f void(i32) = &gDriver.storeClose;
        if (f)
            {
            f(handle);
            return;
            }
        }
    _xt_file_close(handle);
    }
i32 uxFileSysSize(u8* path)
    {
    if (gDriver != (UXViewDriver*)0)
        {
        callback f i32(u8*) = &gDriver.storeSize;
        if (f)
            {
            return f(path);
            }
        }
    return _xt_file_size(path);
    }
#else
pointer fopen(u8* path, u8* mode);
i32 fclose(pointer f);
u32 fread(pointer buf, u32 size, u32 n, pointer f);
u32 fwrite(pointer buf, u32 size, u32 n, pointer f);
i32 rename(u8* from, u8* to);
i32 remove(u8* path);
#endif

// WHERE A SAVE REALLY GOES.  On most backends a path is the file.  On a phone, the save panel asks for
// the destination first (another app's folder, a cloud provider) and hands back a path in the app's
// own space that stands for it; the driver installs a sink, and every write that lands is given to it
// to copy the bytes on.  The write succeeds only if that does: the sink copies a piece at a time (a
// file of gigabytes is never held in memory), fails if a write fails halfway (a full disk, a provider
// gone), and then reads the chosen document back and compares it with the app's file.  So true from
// UXFileIO.write on a phone means the chosen document was read back whole.  With no sink, nothing
// more is done.
class UXFileSink
    {
    // The bytes at `path` just landed: copy them on.  True once the destination holds them all.
    bool written(u8* path)
        {
        return true;
        }
    // Whether the destination still holds exactly the bytes at `path` (read back again).
    bool matches(u8* path)
        {
        return UXFileIO.exists(path);
        }
    }
UXFileSink* gUXFileSink;

class UXFileIO
    {
    // Whether there is a file at `path` that can be opened for reading.
    static bool exists(u8* path)
        {
        if (path == (u8*)0)
            {
            return false;
            }
#if ARCH_wasm32
        return uxFileSysSize(path) >= (i32)0;
#else
        pointer f = fopen(path, (u8*)"rb");
        if (f == (pointer)0)
            {
            return false;
            }
        fclose(f);
        return true;
#endif
        }
    // After a save: whether the document it went to holds exactly the bytes at `path`.  On a phone
    // (a path a save panel gave back) the chosen document is read back again and compared, a piece
    // at a time; an app that removes its own copy afterwards asks this first.  Elsewhere the path is
    // the document: whether it is there.
    static bool verifySaved(u8* path)
        {
        if (gUXFileSink == (UXFileSink*)0)
            {
            return UXFileIO.exists(path);
            }
        return gUXFileSink.matches(path);
        }
    // The whole file, or null if it cannot be read.
    static Data* read(u8* path)
        {
#if ARCH_wasm32
        if (path == (u8*)0)
            {
            return (Data*)0;
            }
        i32 size = uxFileSysSize(path);
        if (size < (i32)0)
            {
            return (Data*)0;
            }
        i32 h = uxFileSysOpen(path, (u8*)"rb");
        if (h < (i32)0)
            {
            return (Data*)0;
            }
        Data* wd = Data.withCapacity(size > (i32)0 ? size : (i32)1);
        if (size > (i32)0)
            {
            u8* buf = (u8*)malloc((u32)size);
            i32 got = uxFileSysRead(h, buf, (u32)size);
            if (got > (i32)0)
                {
                wd.appendBytes(buf, got);
                }
            free((pointer)buf);
            }
        uxFileSysClose(h);
        return wd;
#else
        if (path == (u8*)0)
            {
            return (Data*)0;
            }
        pointer f = fopen(path, (u8*)"rb");
        if (f == (pointer)0)
            {
            return (Data*)0;
            }
        Data* d = Data.withCapacity((u32)((i32)4096));
        u8* chunk = (u8*)malloc((u32)4096);
        u32 n = fread((pointer)chunk, (u32)1, (u32)4096, f);
        while (n > (u32)0)
            {
            d.appendBytes(chunk, (i32)n);
            n = fread((pointer)chunk, (u32)1, (u32)4096, f);
            }
        free((pointer)chunk);
        fclose(f);
        return d;
#endif
        }

    // Write `d` to `path`, replacing it only if every byte made it to disk.  True on success.
    static bool write(u8* path, Data* d)
        {
#if ARCH_wasm32
        if (path == (u8*)0 || d == (Data*)0)
            {
            return false;
            }
        i32 h = uxFileSysOpen(path, (u8*)"wb");
        if (h < (i32)0)
            {
            return false;
            }
        i32 want = d.length();
        i32 put = want > (i32)0 ? uxFileSysWrite(h, d.bytes(), (u32)want) : (i32)0;
        uxFileSysClose(h);
        return put == want;
#else
        if (path == (u8*)0 || d == (Data*)0)
            {
            return false;
            }
        Data* tn = UXStr.toData(path);
        tn.appendBytes((u8*)".uxtmp", (i32)6);
        tn.appendByte((u8)0);
        u8* tmp = tn.bytes();
        pointer f = fopen(tmp, (u8*)"wb");
        if (f == (pointer)0)
            {
            return false;
            }
        u32 want = (u32)d.length();
        u32 put = want > (u32)0 ? fwrite((pointer)d.bytes(), (u32)1, want, f) : (u32)0;
        bool closed = fclose(f) == (i32)0;
        if (put != want || !closed)
            {
            remove(tmp);
            return false;
            }
        if (rename(tmp, path) != (i32)0)
            {
            // Windows: rename does not replace.  The new bytes are safe in tmp, so clear the way.
            remove(path);
            if (rename(tmp, path) != (i32)0)
                {
                remove(tmp);
                return false;
                }
            }
        return gUXFileSink == (UXFileSink*)0 || gUXFileSink.written(path);
#endif
        }
    }
