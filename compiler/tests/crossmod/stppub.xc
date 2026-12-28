// stppub.xc — a library whose public API names a standard-library class it
// provides (std-private.sh, #1674): a client sees Sort, so a class of its
// own of that name is a redefinition, which names the library.
#import "Sort.xc"
class StpPub
    {
    static Sort* sorter(void) { return new Sort(); }
    }
