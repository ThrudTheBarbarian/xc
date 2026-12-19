// stppub.xc — a library whose public API names a standard-library class it
// provides (std-private.sh, #1674): a client sees Sha512, so a class of its
// own of that name is a redefinition, which names the library.
#import "Sha512.xc"
class StpPub
    {
    static Sha512* hasher(void) { return new Sha512(); }
    }
