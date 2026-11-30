// The MODULE half of use-byvalue.xc: functions and methods that return a class
// by value, as a local stack instance, a parameter taken by value and a static
// method's local. A bare class return is a reference unless the body returns
// an instance, and a client sees no body: the interface says which.
i32 boxObjs;

class Tag
    {
    i32 id;
    Tag* init(i32 n) { id = n; boxObjs = boxObjs + 1; return self; }
    void dealloc(void) { boxObjs = boxObjs - 1; }
    }

class Box
    {
    i32 n;
    i32 m;
    Tag* t;
    i32 sum(void) { return n * 100 + m; }
    static Box of(i32 n)
        {
        Box b;
        b.n = n;
        b.m = n * 2;
        return b;
        }
    Box doubled(void)
        {
        Box b;
        b.n = n * 2;
        b.m = m * 2;
        return b;
        }
    }

Box makeBox(i32 n)
    {
    Box b;
    b.n = n;
    b.m = n + 1;
    b.t = new Tag().init(n);
    return b;
    }

Box same(Box b)
    {
    return b;
    }

Box bumped(Box b)
    {
    b.n = b.n + 1;
    return b;
    }

i32 liveTags(void)
    {
    return boxObjs;
    }
