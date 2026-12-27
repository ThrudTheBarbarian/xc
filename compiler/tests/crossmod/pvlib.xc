// pvlib.xc — libPvLib (lib-private.sh): its API is PvCount, which uses the
// Token and Node of tests/crossmod/pvpriv, kept private with --private.
#import <Node>
class PvCount
    {
    static u32 count(u32 n)
        {
        Node* a = new Node();
        a.init(n);
        return a.total();
        }
    }
