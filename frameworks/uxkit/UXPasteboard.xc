// UXPasteboard.xc — a typed pasteboard (NSPasteboard in shape); the basis of copy/paste and drag.
//
// A pasteboard holds one payload per TYPE ("public.utf8-plain-text", "public.file-url", an app's own
// UTI) so a copy can offer the same thing several ways and a paste picks the richest it understands.
// A changeCount ticks on every write, the way NSPasteboard lets you notice someone else wrote.  The
// general pasteboard is the clipboard; a fresh one is what a drag session carries.  Data is string-
// typed for now (text, serialized/url payloads); raw bytes are a later addition.
#import "Array.xc"
#import "UXString.xc" // UXStr.keep: the strings it is given are its own copies
#import "UXViewDriver.xc" // the system clipboard, through the driver

class UXPasteboardEntry : Object
    {
    u8* ownType; // the copy of type this object keeps (freed with it)
    u8* ownData; // the copy of data this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownType);
        UXStr.drop(ownData);
        }
    u8* type;
    u8* data;
    void init(void)
        {
        type = (u8*)"";
        data = (u8*)"";
        }
    }

    UXPasteboard* gUXGeneralPasteboard;

class UXPasteboard
    {
    Array<UXPasteboardEntry>* entries;
    i32 changeCount;
    bool isGeneral; // the clipboard: its plain text is the system's, where the driver reaches it
    bool viaDriver; // a private board in the clipboard's place: its plain text is the driver's private
                    // store, which native text controls copy into and paste from too (setGeneral)
    void init(void)
        {
        entries = new Array();
        changeCount = (i32)0;
        isGeneral = false;
        viaDriver = false;
        }

    static UXPasteboard* general(void)
        {
        if (gUXGeneralPasteboard == (UXPasteboard*)0)
            {
            gUXGeneralPasteboard = new UXPasteboard();
            gUXGeneralPasteboard.isGeneral = true;
            }
        return gUXGeneralPasteboard;
        }
    // Put pb in the clipboard's place: general() returns it from now on, so UXKit's own copy and paste
    // (drawn text views, documents, the app's own calls) use it.  A board made with new UXPasteboard()
    // is private: what is copied into it never reaches the system clipboard, and a paste reads only it,
    // for tests, tours and sandboxed runs.  The native text controls' own Cut, Copy and Paste use it too,
    // where the backend can route them (AppKit, Win32, GTK, the web, iOS, Android): their plain text
    // lives in the driver's private store while pb is in place, and comes back into pb when it is
    // replaced.  nil puts the system clipboard back (made afresh by the next general()).
    static void setGeneral(UXPasteboard* pb)
        {
        UXPasteboard* old = gUXGeneralPasteboard;
        if (old == pb)
            {
            return;
            }
        if (old != (UXPasteboard*)0 && old.viaDriver)
            {
            // its text comes home from the driver's store, what a native control copied last included
            u8* t = old.text();
            u8* keep = t != (u8*)0 ? UXStr.keep(t) : (u8*)0;
            old.viaDriver = false;
            if (keep != (u8*)0)
                {
                old.setString(keep, (u8*)"public.utf8-plain-text");
                UXStr.drop(keep);
                }
            }
        gUXGeneralPasteboard = pb;
        bool priv = pb != (UXPasteboard*)0 && !pb.isGeneral;
        if (gDriver == (UXViewDriver*)0)
            {
            return;
            }
        callback setPriv bool(bool on) = &gDriver.clipboardSetPrivate;
        if (!setPriv)
            {
            return; // no store: native controls keep the system's clipboard
            }
        if (!setPriv(priv) || !priv)
            {
            return;
            }
        pb.viaDriver = true;
        // the store starts with what pb holds, so a native paste reads it
        UXPasteboardEntry* e = pb.entryForType((u8*)"public.utf8-plain-text");
        if (e == (UXPasteboardEntry*)0)
            {
            e = pb.entryForType((u8*)"public.plain-text");
            }
        callback put void(u8* s) = &gDriver.clipboardPrivateSetText;
        if (e != (UXPasteboardEntry*)0 && put)
            {
            put(e.data);
            }
        }
    static bool isPlainText(u8* type)
        {
        return type != (u8*)0 && (UXPasteboard.streq(type, (u8*)"public.utf8-plain-text") || UXPasteboard.streq(type, (u8*)"public.plain-text"));
        }
    // The change count: for the general pasteboard the system clipboard's (another app's copy moves it
    // too), else this pasteboard's own.
    i32 currentChangeCount(void)
        {
        if (viaDriver && gDriver != (UXViewDriver*)0)
            {
            callback p i32(void) = &gDriver.clipboardPrivateChangeCount;
            if (p)
                {
                return p();
                }
            }
        if (isGeneral && gDriver != (UXViewDriver*)0)
            {
            callback f i32(void) = &gDriver.clipboardChangeCount;
            if (f)
                {
                return f();
                }
            }
        return changeCount;
        }
    static bool streq(u8* a, u8* b)
        {
        i32 i = (i32)0;
        while (a[i] != (u8)0 && b[i] != (u8)0)
            {
            if (a[i] != b[i])
                {
                return false;
                }
            i = i + (i32)1;
            }
        return a[i] == b[i];
        }

    // Clearing is a write: it bumps the change count and drops every type (NSPasteboard semantics).
    void clearContents(void)
        {
        entries.removeAll();
        changeCount = changeCount + (i32)1;
        }

    UXPasteboardEntry* entryForType(u8* type)
        {
        for (u16 i = (u16)0; i < entries.count(); i = i + (u16)1)
            {
            UXPasteboardEntry* e = (UXPasteboardEntry* ?)entries.get(i);
            if (UXPasteboard.streq(e.type, type))
                {
                return e;
                }
            }
        return (UXPasteboardEntry*)0;
        }

    // Write (or overwrite) the payload for a type: the pasteboard keeps its own copy.  Bumps the
    // change count.
    void setString(u8* s, u8* type)
        {
        UXPasteboardEntry* e = self.entryForType(type);
        if (e == (UXPasteboardEntry*)0)
            {
            e = new UXPasteboardEntry();
            e.ownType = UXStr.keep(type);
            e.type = e.ownType;
            entries.add(e);
            }
        // a write replaces the type's string: what stringForType returned is good until then
        u8* old = e.ownData;
        e.ownData = UXStr.keep(s);
        e.data = e.ownData;
        UXStr.drop(old);
        changeCount = changeCount + (i32)1;
        // a private board in the clipboard's place: its text goes to the driver's store, for a native paste
        if (viaDriver && UXPasteboard.isPlainText(type) && gDriver != (UXViewDriver*)0)
            {
            callback p void(u8* s) = &gDriver.clipboardPrivateSetText;
            if (p)
                {
                p(s);
                }
            }
        // the general pasteboard's text goes to the system clipboard, for other apps
        if (isGeneral && UXPasteboard.isPlainText(type) && gDriver != (UXViewDriver*)0)
            {
            callback f bool(u8* s) = &gDriver.clipboardSetText;
            if (f)
                {
                f(s);
                }
            }
        }
    // Convenience: the plain-text type.
    void writeText(u8* s)
        {
        self.setString(s, (u8*)"public.utf8-plain-text");
        }

    u8* stringForType(u8* type)
        {
        // a private board in the clipboard's place: what the driver's store has (a native copy too)
        if (viaDriver && UXPasteboard.isPlainText(type) && gDriver != (UXViewDriver*)0)
            {
            callback p u8*(void) = &gDriver.clipboardPrivateText;
            if (p)
                {
                return p();
                }
            }
        // the general pasteboard's text is what the system clipboard has now (another app's copy too)
        if (isGeneral && UXPasteboard.isPlainText(type) && gDriver != (UXViewDriver*)0)
            {
            callback f u8*(void) = &gDriver.clipboardText;
            if (f)
                {
                return f();
                }
            }
        UXPasteboardEntry* e = self.entryForType(type);
        return e == (UXPasteboardEntry*)0 ? (u8*)0 : e.data;
        }
    u8* text(void)
        {
        return self.stringForType((u8*)"public.utf8-plain-text");
        }
    bool hasType(u8* type)
        {
        if (viaDriver && UXPasteboard.isPlainText(type) && gDriver != (UXViewDriver*)0)
            {
            callback p u8*(void) = &gDriver.clipboardPrivateText;
            if (p)
                {
                return p() != (u8*)0;
                }
            }
        if (isGeneral && UXPasteboard.isPlainText(type) && gDriver != (UXViewDriver*)0)
            {
            callback f u8*(void) = &gDriver.clipboardText;
            if (f)
                {
                return f() != (u8*)0;
                }
            }
        return self.entryForType(type) != (UXPasteboardEntry*)0;
        }
    i32 typeCount(void)
        {
        return (i32)entries.count();
        }
    u8* typeAt(i32 i)
        { return ((UXPasteboardEntry* ?)entries.get((u16)i)).type;
        }

    // A file's path as a file:// URL, the form a dropped file takes on a pasteboard (bytes that a URL
    // path cannot hold as they are -- space, %, #, ?, and anything outside printable ASCII -- written
    // %XX).  A new string, which the caller frees with UXStr.drop.
    static u8* fileURLOf(u8* path)
        {
        i32 n = (i32)0;
        while (path[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        u8* o = (u8*)malloc((u32)(n * (i32)3 + (i32)8));
        u8* hex = (u8*)"0123456789ABCDEF";
        i32 k = (i32)0;
        o[k] = (u8)'f'; o[k + (i32)1] = (u8)'i'; o[k + (i32)2] = (u8)'l'; o[k + (i32)3] = (u8)'e';
        o[k + (i32)4] = (u8)':'; o[k + (i32)5] = (u8)'/'; o[k + (i32)6] = (u8)'/';
        k = (i32)7;
        if (n > (i32)0 && path[0] != (u8)'/' && path[0] != (u8)'\\')
            {
            o[k] = (u8)'/'; // a path that starts with a drive (C:\...): file:///C:/...
            k = k + (i32)1;
            }
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            u8 c = path[i];
            if (c == (u8)'\\')
                {
                c = (u8)'/'; // a Windows path's separators
                }
            bool plain = c > (u8)' ' && c < (u8)127 && c != (u8)'%' && c != (u8)'#' && c != (u8)'?';
            if (plain)
                {
                o[k] = c;
                k = k + (i32)1;
                }
            else
                {
                o[k] = (u8)'%';
                o[k + (i32)1] = hex[(i32)(c >> (u8)4)];
                o[k + (i32)2] = hex[(i32)(c & (u8)15)];
                k = k + (i32)3;
                }
            }
        o[k] = (u8)0;
        return o;
        }
    static i32 hexVal(u8 c)
        {
        if (c >= (u8)'0' && c <= (u8)'9')
            {
            return (i32)(c - (u8)'0');
            }
        if (c >= (u8)'a' && c <= (u8)'f')
            {
            return (i32)(c - (u8)'a') + (i32)10;
            }
        if (c >= (u8)'A' && c <= (u8)'F')
            {
            return (i32)(c - (u8)'A') + (i32)10;
            }
        return (i32)-1;
        }
    // The path a file:// URL names (%XX decoded; a host part, file://host/..., is dropped), or 0 when it
    // is not a file URL.  A new string, which the caller frees with UXStr.drop.
    static u8* pathOfFileURL(u8* url)
        {
        if (url == (u8*)0 || url[0] != (u8)'f' || url[1] != (u8)'i' || url[2] != (u8)'l' || url[3] != (u8)'e' ||
            url[4] != (u8)':' || url[5] != (u8)'/' || url[6] != (u8)'/')
            {
            return (u8*)0;
            }
        i32 i = (i32)7;
        while (url[i] != (u8)0 && url[i] != (u8)'/')
            {
            i = i + (i32)1; // the host, usually empty
            }
        i32 n = (i32)0;
        while (url[i + n] != (u8)0)
            {
            n = n + (i32)1;
            }
        u8* o = (u8*)malloc((u32)(n + (i32)1));
        i32 k = (i32)0;
        while (url[i] != (u8)0)
            {
            i32 h1 = url[i] == (u8)'%' ? UXPasteboard.hexVal(url[i + (i32)1]) : (i32)-1;
            i32 h2 = h1 >= (i32)0 ? UXPasteboard.hexVal(url[i + (i32)2]) : (i32)-1;
            if (h1 >= (i32)0 && h2 >= (i32)0)
                {
                o[k] = (u8)(h1 * (i32)16 + h2);
                i = i + (i32)3;
                }
            else
                {
                o[k] = url[i];
                i = i + (i32)1;
                }
            k = k + (i32)1;
            }
        o[k] = (u8)0;
        // a Windows path written /C:/dir/file: the drive back at the start
        if (k > (i32)3 && o[0] == (u8)'/' && o[2] == (u8)':' && ((o[1] >= (u8)'A' && o[1] <= (u8)'Z') || (o[1] >= (u8)'a' && o[1] <= (u8)'z')))
            {
            for (i32 j = (i32)0; j < k; j = j + (i32)1)
                {
                o[j] = o[j + (i32)1];
                }
            }
        return o;
        }

    // The richer of two types, preferring `a` — richest-first paste in the common two-way case.
    u8* preferredType(u8* a, u8* b)
        {
        if (self.hasType(a))
            {
            return a;
            }
        if (self.hasType(b))
            {
            return b;
            }
        return (u8*)0;
        }
    }
