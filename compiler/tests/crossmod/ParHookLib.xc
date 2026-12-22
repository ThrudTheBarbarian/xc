// ParHookLib.xc — a library whose API names one class of the par runtime:
// Hook.take takes a ParChunk*, and gHook is public. It keeps the rest of
// Par.xc, Par among them, to itself (#1823). Built by par-lift-scope.sh.
#import "Par.xc"

class Hook : Object
    {
    u32 seen;
    void take(ParChunk* c)
        {
        if (c != (ParChunk*)0)
            seen = seen + (u32)1;
        }
    }

Hook* gHook;

u32 hookTotal(u32 n)
    {
    u32 s = (u32)0;
    par :reduce(+ s) { for (u32 i in 0..n) s += i; }
    return s;
    }
