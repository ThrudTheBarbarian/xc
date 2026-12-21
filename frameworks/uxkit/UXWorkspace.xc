// UXWorkspace.xc — hand a local file to the system's own app for its type, and open an http/https
// address in the system's browser: "Add to Calendar" gives an .ics to the calendar, "Open" gives an
// attachment to whatever views it, and a link opens in the user's browser.  openFile takes only a file
// already on disk; openURL takes only http/https (never file:, javascript:, data: or another scheme).
//
// What each platform does:
//   macOS     the default app for the file's type opens it, and URLs open in the default browser (NSWorkspace)
//   iOS       the "Open in" menu: iOS has no default app, so the user picks one; URLs open in UIApplication's browser
//   Android   the app the user chose for the type (a view intent; the file is shared read-only)
//   Linux     the desktop's default app (GTK)
//   Windows   the shell's "open" verb / ShellExecuteW
//   web       the browser downloads the file; a URL opens in a new window with no opener
//   GEM       nothing: false
// openFile answers false when nothing handles the file (or it is missing), so the app can offer Save
// instead.  openURL answers false when the address is not http/https or nothing opened it.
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

    // Open an http/https URL in the system's browser (nil/malformed or any other scheme is false).
    // The URL is checked here, so every backend receives only an http/https address.
    static bool openURL(u8* url)
        {
        if (!UXWorkspace.isHttpURL(url))
            {
            return false;
            }
        callback f i32(u8* u) = &gDriver.openURL;
        if (!f)
            {
            return false;
            }
        return f(url) != (i32)0;
        }

    // Whether url is an absolute http:// or https:// URL: case-insensitive scheme, a non-empty
    // host, and no space or control characters.
    static bool isHttpURL(u8* url)
        {
        if (url == (u8*)0 || url[0] == (u8)0)
            {
            return false;
            }
        i32 i = (i32)0;
        while (url[i] != (u8)0)
            {
            u8 c = url[i];
            if (c <= (u8)32 || c == (u8)127)
                {
                return false;
                }
            i = i + (i32)1;
            }
        i32 n = (i32)0;
        while (url[n] != (u8)0 && url[n] != (u8)':' && n <= (i32)6)
            {
            n = n + (i32)1;
            }
        if (url[n] != (u8)':' || n < (i32)4 || n > (i32)5)
            {
            return false;
            }
        if (UXWorkspace.lowerAt(url, (i32)0) != (u8)'h' || UXWorkspace.lowerAt(url, (i32)1) != (u8)'t'
            || UXWorkspace.lowerAt(url, (i32)2) != (u8)'t' || UXWorkspace.lowerAt(url, (i32)3) != (u8)'p')
            {
            return false;
            }
        if (n == (i32)5 && UXWorkspace.lowerAt(url, (i32)4) != (u8)'s')
            {
            return false;
            }
        if (url[n + (i32)1] != (u8)'/' || url[n + (i32)2] != (u8)'/' || url[n + (i32)3] == (u8)0)
            {
            return false;
            }
        u8 h = url[n + (i32)3];
        if (h == (u8)'/' || h == (u8)'?' || h == (u8)'#' || h == (u8)':')
            {
            return false;
            }
        return true;
        }

    static u8 lowerAt(u8* s, i32 i)
        {
        u8 c = s[i];
        if (c >= (u8)'A' && c <= (u8)'Z')
            {
            c = (u8)(c + (u8)32);
            }
        return c;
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
