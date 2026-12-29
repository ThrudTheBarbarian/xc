// plugshare-d.xc — a plugin carrying Deflate.xc, which its host takes from a
// library it links (plugshare-lib.xc), not from libRuntime: on win64 the
// plugin binds its uses of that file's state to the library's copy when it
// loads (tests/bundle/plugin-share.sh, #1696).
#import "Deflate.xc"
class ShareD
    {
    static Object* make(void) { return new CoderDeflate(); }
    static i32 isCoder(Object* o) { return (CoderDeflate* ?)o != nil ? (i32)1 : (i32)0; }
    }
