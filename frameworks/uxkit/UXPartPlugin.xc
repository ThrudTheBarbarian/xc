// UXPartPlugin.xc — the protocol a bundle provides to offer a kind of part (UXPartBundle.load): the one
// file a part bundle and UXKit share, importing nothing, so a bundle needs no UXKit of its own.
//
// Calls cross the plugin boundary as plain values and buffers (on the web the bundle has a memory of its
// own, and buffers are copied across), so the kind is told in bytes: its source, the words it writes, and
// a picture it draws into an RGBA buffer the host shows.  A view of the part is a number the host gives
// (view): the bundle keeps whatever it keeps per view under it, and forgets it on close.
//
// Every call that fills a buffer returns the length it needed: more than cap means it was cut, and the
// host calls again with room enough.  0 means none: an empty string, or the host's default.  Every
// pointer is followed by its count, as a call between web modules needs.
//
// abi() is the first method and stays first in every version, so a host can always ask a bundle what it
// was built against before calling anything else: the bundle answers
//     return (UXPartPlugin.versionMajor() << (u32)16) | UXPartPlugin.versionMinor();
// A host refuses a bundle of a newer major; a newer minor only adds methods at the end.
//
// A bundle's class:
//     #import "UXPartPlugin.xc"
//     class DotsKind : Object <UXPartPlugin> { static u32 abi(void) { ... } static u32 info(...) { ... } ... }
// built with  xcc --bundle <dir> --bundle-key <key> -o dots.dylib dots.xc

// What info() is asked for.
#define UX_PLUGIN_TYPE 0        // the MIME type, "application/x-dots"; required
#define UX_PLUGIN_NAME 1        // "Dots": the Insert menu's word, a part's alt text; required
#define UX_PLUGIN_VERSION 2     // the version written, "major.minor"; 0: "1.0"
#define UX_PLUGIN_GRAMMAR 3     // the language and its version, "dots 1.0"
#define UX_PLUGIN_GRAMMAR_URL 4 // where its grammar is published
#define UX_PLUGIN_ICON 5        // a UXIcon name
#define UX_PLUGIN_SUMMARY 6     // one line saying what inserting it does

protocol UXPartPlugin :version(1.0)
    {
    // (major << 16) | minor of the UXPartPlugin the bundle was built with.  Always first.
    static u32 abi(void);
    // One of the UX_PLUGIN_ words into out.
    static u32 info(u32 what, u8* out, u32 cap);
    // A new part's source.
    static u32 newSource(u8* out, u32 cap);
    // The height a part takes at a width; 0: two thirds of the width.
    static i32 height(u8* src, u32 n, i32 width);
    // The part's view, view, now shows src (its source, as made or as edited).
    static void open(u32 view, u8* src, u32 n);
    // The view is gone: forget it.
    static void close(u32 view);
    // Draw the view at w x h into rgba (n = w * h * 4 bytes: R, G, B, A each pixel, rows top first); 0:
    // nothing drawn.
    static u32 render(u32 view, i32 w, i32 h, u8* rgba, u32 n);
    // The part as words, for a message's plain text; 0: its source when that is text.
    static u32 text(u8* src, u32 n, u8* out, u32 cap);
    // The ports src declares, as standard port lines (UXPartPort); 0: the host reads src's own lines.
    static u32 ports(u8* src, u32 n, u8* out, u32 cap);
    // An output port's value now, in the bytes the app and the bundle agree on; 0: none.
    static u32 output(u32 view, u8* port, u32 pn, u8* out, u32 cap);
    // A wired value arriving at an input port (n == 0 and value 0: the wire is gone).
    static void input(u32 view, u8* port, u32 pn, u8* value, u32 n);
    }
