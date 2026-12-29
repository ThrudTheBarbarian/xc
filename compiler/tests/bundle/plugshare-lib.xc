// plugshare-lib.xc — the library plugshare-libhost.xc links, carrying
// Deflate.xc (tests/bundle/plugin-share.sh, #1696).
#import "Deflate.xc"
Object* libMake(void) { return new CoderDeflate(); }
i32 libIsCoder(Object* o) { return (CoderDeflate* ?)o != nil ? (i32)1 : (i32)0; }
