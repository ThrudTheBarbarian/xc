// UXWorkspace.xc — hand a local file to the system's own app for its type: "Add to Calendar" gives an
// .ics to the calendar, "Open" gives an attachment to whatever views it.  Only a file already on disk;
// never an address, and nothing is fetched.
//
// What each platform does:
//   macOS     the default app for the file's type opens it (NSWorkspace)
//   iOS       the "Open in" menu: iOS has no default app, so the user picks one
//   Android   the app the user chose for the type (a view intent; the file is shared read-only)
//   Linux     the desktop's default app (GTK)
//   Windows   the shell's "open" verb
//   web       the browser downloads the file, under its own name
//   GEM       nothing: false
// openFile answers false when nothing handles the file (or it is missing), so the app can offer Save
// instead.
#import "UXViewDriver.xc"
#import "UXFileIO.xc"

class UXWorkspace
    {
    // Open path with the system's app for mimeType (nil: from the file's extension).  True when an app
    // was started or offered; false when nothing here handles it or there is no such file.
    static bool openFile(u8* path, u8* mimeType)
        {
        if (path == (u8*)0 || path[0] == (u8)0 || !UXWorkspace.exists(path))
            {
            return false;
            }
        callback f i32(u8* p, u8* m) = &gDriver.openFile;
        if (!f)
            {
            return false;
            }
        u8* mime = mimeType;
        if (mime == (u8*)0 || mime[0] == (u8)0)
            {
            mime = UXWorkspace.mimeFor(path);
            }
        return f(path, mime) != (i32)0;
        }

    // The MIME type for a file name's extension; "application/octet-stream" when it is not known.
    static u8* mimeFor(u8* path)
        {
        u8* ext = UXWorkspace.extensionOf(path);
        if (ext == (u8*)0)
            {
            return (u8*)"application/octet-stream";
            }
        if (UXWorkspace.extIs(ext, (u8*)"ics")) { return (u8*)"text/calendar"; }
        if (UXWorkspace.extIs(ext, (u8*)"vcf")) { return (u8*)"text/vcard"; }
        if (UXWorkspace.extIs(ext, (u8*)"txt")) { return (u8*)"text/plain"; }
        if (UXWorkspace.extIs(ext, (u8*)"html") || UXWorkspace.extIs(ext, (u8*)"htm")) { return (u8*)"text/html"; }
        if (UXWorkspace.extIs(ext, (u8*)"csv")) { return (u8*)"text/csv"; }
        if (UXWorkspace.extIs(ext, (u8*)"eml")) { return (u8*)"message/rfc822"; }
        if (UXWorkspace.extIs(ext, (u8*)"pdf")) { return (u8*)"application/pdf"; }
        if (UXWorkspace.extIs(ext, (u8*)"zip")) { return (u8*)"application/zip"; }
        if (UXWorkspace.extIs(ext, (u8*)"json")) { return (u8*)"application/json"; }
        if (UXWorkspace.extIs(ext, (u8*)"png")) { return (u8*)"image/png"; }
        if (UXWorkspace.extIs(ext, (u8*)"jpg") || UXWorkspace.extIs(ext, (u8*)"jpeg")) { return (u8*)"image/jpeg"; }
        if (UXWorkspace.extIs(ext, (u8*)"gif")) { return (u8*)"image/gif"; }
        if (UXWorkspace.extIs(ext, (u8*)"svg")) { return (u8*)"image/svg+xml"; }
        if (UXWorkspace.extIs(ext, (u8*)"mp3")) { return (u8*)"audio/mpeg"; }
        if (UXWorkspace.extIs(ext, (u8*)"mp4")) { return (u8*)"video/mp4"; }
        return (u8*)"application/octet-stream";
        }

    // Whether path names a file that can be read.
    static bool exists(u8* path)
        {
#if ARCH_wasm32
        return _xt_file_size(path) >= (i32)0;
#else
        pointer fh = fopen(path, (u8*)"rb");
        if (fh == (pointer)0)
            {
            return false;
            }
        fclose(fh);
        return true;
#endif
        }

    // The text after the last '.' of the last path component, or null.
    static u8* extensionOf(u8* path)
        {
        if (path == (u8*)0)
            {
            return (u8*)0;
            }
        u8* dot = (u8*)0;
        i32 k = (i32)0;
        while (path[k] != (u8)0)
            {
            if (path[k] == (u8)'.')
                {
                dot = path + k + (i32)1;
                }
            else if (path[k] == (u8)'/' || path[k] == (u8)'\\')
                {
                dot = (u8*)0;
                }
            k = k + (i32)1;
            }
        return dot;
        }

    // ext equals want, ignoring ASCII case.
    static bool extIs(u8* ext, u8* want)
        {
        i32 k = (i32)0;
        while (want[k] != (u8)0)
            {
            u8 c = ext[k];
            if (c >= (u8)'A' && c <= (u8)'Z')
                {
                c = c + (u8)32;
                }
            if (c != want[k])
                {
                return false;
                }
            k = k + (i32)1;
            }
        return ext[k] == (u8)0;
        }
    }
