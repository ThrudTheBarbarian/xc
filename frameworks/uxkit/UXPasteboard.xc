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
    void init(void)
        {
        entries = new Array();
        changeCount = (i32)0;
        isGeneral = false;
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
    static bool isPlainText(u8* type)
        {
        return type != (u8*)0 && (UXPasteboard.streq(type, (u8*)"public.utf8-plain-text") || UXPasteboard.streq(type, (u8*)"public.plain-text"));
        }
    // The change count: for the general pasteboard the system clipboard's (another app's copy moves it
    // too), else this pasteboard's own.
    i32 currentChangeCount(void)
        {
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
