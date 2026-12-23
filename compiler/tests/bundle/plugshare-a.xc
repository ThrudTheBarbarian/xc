// plugshare-a.xc — a plugin carrying Map and NotificationCenter, which its
// host carries too: all three share libRuntime's copy (tests/bundle/plugin-share.sh, #1696).
#import "NotificationCenter.xc"
class ShareA
    {
    static Object* make(void) { return new Map(); }
    static i32 isMap(Object* o) { return (Map* ?)o != nil ? (i32)1 : (i32)0; }
    static Object* center(void) { return NotificationCenter.shared(); }
    }
