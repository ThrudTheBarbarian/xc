// The library half of tests/crossmod/one-runtime.sh (#1642): weak references
// and a singleton that cross the library boundary.
#import "NotificationCenter.xc"

// A library object that holds a weak reference to whatever the client gives it.
class OrHolder
    {
    weak : Object* target;
    callback method void(i64 x);

    // The library itself stores the weak reference.
    void watch(Object* o, callback m void(i64 x))
        {
        target = o;
        method = m;
        }

    // Calls the target back if it is still alive; says so if it is not.
    void fire(i64 x)
        {
        callback m void(i64 x) = method;
        if (!m || target == (Object*)0)
            {
            Stdio.printf("lib: target gone\n");
            return;
            }
        m(x);
        }
    }

// A library-made object the library alone keeps alive.
class OrThing
    {
    i64 tag;
    }

OrThing* _gOrThing;
OrCounter* _gOrCounter;

// A singleton both halves reach.
class OrCounter
    {
    i64 n;

    static OrCounter* shared(void)
        {
        if (_gOrCounter == (OrCounter*)0)
            _gOrCounter = new OrCounter();
        return _gOrCounter;
        }
    }

class OrLib
    {
    static OrThing* thing(void)
        {
        if (_gOrThing == (OrThing*)0)
            {
            _gOrThing = new OrThing();
            _gOrThing.tag = 5;
            }
        return _gOrThing;
        }

    static void dropThing(void)
        {
        _gOrThing = (OrThing*)0;
        }

    static i64 bump(void)
        {
        OrCounter* c = OrCounter.shared();
        c.n = c.n + 1;
        return c.n;
        }

    static void post(void)
        {
        NotificationCenter.shared().post(String.withCString("or.ping"), (Object*)0);
        }
    }
