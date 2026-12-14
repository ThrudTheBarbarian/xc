// UXDragSession.xc — a drag-and-drop session (NSDraggingSession / NSDraggingInfo in shape).
//
// A drag carries a PASTEBOARD (the data, offered in several types) from a source, and each drop
// candidate the pointer passes over negotiates an OPERATION (copy / move / link) limited to what the
// source allows.  The negotiation and delivery are backend-neutral and testable; the mouse tracking,
// drag image and OS handoff are the driver's job — it drives this same session object.
#import "Array.xc"
#import "String.xc"
#import "UXPasteboard.xc"

#define UX_DRAG_NONE 0
#define UX_DRAG_COPY 1
#define UX_DRAG_MOVE 2
#define UX_DRAG_LINK 4

// The types a drag offers that every receiver understands: the dragged thing as plain text, and a
// file as a file:// URL (one per dropped file; UXPasteboard.pathOfFileURL turns it back into a path).
#define UX_DRAG_TYPE_TEXT "public.utf8-plain-text"
#define UX_DRAG_TYPE_FILE_URL "public.file-url"

// Where a drag's data comes from, asked only when it is needed: its types while the drag is over a
// receiver (to decide whether to take it), the data of a type when it is dropped.  A table row being
// dragged is one (UXTableView: rowDragTypes / rowDragData).
// How far (in points) a press must move before it is a drag, not a click: the same on every backend.
#define UX_DRAG_THRESHOLD 3

// What a drag offers: its types now, the data of a type when it is dropped (as a string: an id, a
// path, the text itself), and, if it wants to know, how the drag ended (the operation the drop took,
// UX_DRAG_NONE when it was let go where nothing took it).
protocol UXDragSource
    {
    Array<String>* dragTypes(void);
    u8* dragData(u8* type);
    optional void dragEnded(i32 op);
    }

// Anything that can receive a drop.  dragEntered returns the operation it WOULD perform (the session
// masks it to the allowed set); dragPerform consumes the drop and returns whether it was accepted.
protocol UXDragDestination
    {
    i32 dragEntered(UXDragSession * s);
    bool dragPerform(UXDragSession * s);
    }

class UXDragSession
    {
    Object* source;
    UXPasteboard* pasteboard;
    i32 allowedOps; // bitmask the source permits
    i32 operation;  // last negotiated op (masked)
    i16 hotX;
    i16 hotY;
    Array<String>* types;  // what the drag offers (a receiver decides from these before the drop)
    UXDragSource* provider; // where the data comes from when it is dropped (0: the pasteboard as given)
    i32 windowX;           // the pointer in the window's content, as it shows on screen
    i32 windowY;

    void init()
        {
        types = new Array();
        provider = (UXDragSource*)0;
        windowX = (i32)0;
        windowY = (i32)0;
        source = (Object*)0;
        pasteboard = (UXPasteboard*)0;
        allowedOps = (i32)UX_DRAG_COPY;
        operation = (i32)UX_DRAG_NONE;
        hotX = (i16)0;
        hotY = (i16)0;
        }

    static UXDragSession* begin(Object* source, UXPasteboard* pb, i32 allowedOps)
        {
        UXDragSession* s = new UXDragSession();
        s.source = source;
        s.pasteboard = pb;
        s.allowedOps = allowedOps;
        return s;
        }

    // The pointer entered a candidate: ask it, mask to the allowed set, remember the result.
    i32 enter(UXDragDestination* target)
        {
        i32 want = target.dragEntered(self);
        operation = want & allowedOps;
        return operation;
        }
    bool canDrop(void)
        {
        return operation != (i32)UX_DRAG_NONE;
        }

    // Deliver the drop if the negotiated op is non-empty; returns whether the target accepted it.
    bool deliver(UXDragDestination* target)
        {
        if (operation == (i32)UX_DRAG_NONE)
            {
            return false;
            }
        return target.dragPerform(self);
        }

    // A drag whose data a source gives on demand: its types now, the data when it is dropped.
    static UXDragSession* withSource(UXDragSource* src, i32 allowedOps)
        {
        UXDragSession* s = UXDragSession.begin((Object*)0, new UXPasteboard(), allowedOps);
        s.provider = src;
        Array<String>* t = src.dragTypes();
        for (u32 i = (u32)0; t != (Array<String>*)0 && i < t.count(); i = i + (u32)1)
            {
            s.addType(t.get(i).cString());
            }
        return s;
        }
    // A drag whose pasteboard is already filled: one string of each type it is given.
    void offer(u8* type, u8* data)
        {
        if (pasteboard == (UXPasteboard*)0)
            {
            pasteboard = new UXPasteboard();
            }
        pasteboard.setString(data, type);
        self.addType(type);
        }
    void addType(u8* type)
        {
        if (!self.offers(type))
            {
            types.add(String.withCString(type));
            }
        }
    // Whether the drag offers a type (known before it is dropped).
    bool offers(u8* type)
        {
        for (u32 i = (u32)0; i < types.count(); i = i + (u32)1)
            {
            if (UXPasteboard.streq(types.get(i).cString(), type))
                {
                return true;
                }
            }
        return false;
        }
    // The drag's pasteboard as the drop delivers it: a source's data fetched now, every type it offers.
    UXPasteboard* pasteboardForDrop(void)
        {
        if (pasteboard == (UXPasteboard*)0)
            {
            pasteboard = new UXPasteboard();
            }
        if (provider != (UXDragSource*)0)
            {
            for (u32 i = (u32)0; i < types.count(); i = i + (u32)1)
                {
                u8* ty = types.get(i).cString();
                if (!pasteboard.hasType(ty))
                    {
                    u8* d = provider.dragData(ty);
                    if (d != (u8*)0)
                        {
                        pasteboard.setString(d, ty);
                        }
                    }
                }
            provider = (UXDragSource*)0; // fetched once
            }
        return pasteboard;
        }

    // Convenience passthroughs to the carried pasteboard.
    bool hasType(u8* type)
        {
        return self.offers(type) || (pasteboard != (UXPasteboard*)0 && pasteboard.hasType(type));
        }
    u8* stringForType(u8* type)
        {
        return pasteboard == (UXPasteboard*)0 ? (u8*)0 : pasteboard.stringForType(type);
        }
    void setHotSpot(i16 x, i16 y)
        {
        hotX = x;
        hotY = y;
        }
    }

// The table row being dragged out of this app right now (UXTableView sets it when a drag of one of its
// rows begins, on every backend), so a drop in the same app gets the row's own types, not only its
// text.  Cleared when the drag is dropped.
UXDragSource* gUXDragSource;
// The drag being followed over the app's windows, from its first hover to its drop.
UXDragSession* gUXDragSession;
String* gUXDragItem; // the text of the row gUXDragSession is the drag of
// Tests: the window (and content point) a followed drag is over, in place of the pointer, which a test
// cannot move on every backend.  0: ask the driver (UXViewDriver.pointerWindow).
i32 gUXDragPointerWin;
i32 gUXDragPointerX;
i32 gUXDragPointerY;

// A drag of a row begins (on any backend): what it offers comes from src, and any session left from an
// earlier drag that was never dropped is dropped.
void uxBeginRowDrag(UXDragSource* src)
    {
    gUXDragSource = src;
    gUXDragSession = (UXDragSession*)0;
    gUXDragItem = (String*)0;
    }
