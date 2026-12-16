// The client half of tests/crossmod/one-runtime.sh (#1642).
#use "OrLib"
#import "NotificationCenter.xc"

class OrView
    {
    i64 tag;
    void got(i64 x) { Stdio.printf("view %ld got %ld\n", tag, x); }
    void ping(Notification* n) { Stdio.printf("view %ld pinged\n", tag); }
    }

class OrKeep
    {
    weak : OrThing* thing;
    }

// The library holds a weak reference to a client object, which then dies.
void libraryWeakToClient(OrHolder* h)
    {
    OrView* v = new OrView();
    v.tag = 7;
    h.watch(v, &v.got);
    h.fire(1);
    }

// The client holds a weak reference to a library object, which the library frees.
void clientWeakToLibrary(void)
    {
    OrKeep* k = new OrKeep();
    k.thing = OrLib.thing();
    Stdio.printf("client: thing %ld\n", k.thing.tag);
    OrLib.dropThing();
    Stdio.printf("client: thing %s\n", k.thing == (OrThing*)0 ? "gone" : "still set");
    }

// A client observer of the library's notification, which then dies.
void observer(void)
    {
    OrView* v = new OrView();
    v.tag = 9;
    NotificationCenter.shared().addObserver((Object*)v, &v.ping, String.withCString("or.ping"), (Object*)0);
    OrLib.post();
    }

i32 main()
    {
    OrHolder* h = new OrHolder();
    libraryWeakToClient(h);
    h.fire(2);
    clientWeakToLibrary();
    observer();
    OrLib.post();
    Stdio.printf("observers %u\n", NotificationCenter.shared().observerCount());
    OrCounter.shared().n = 40;
    Stdio.printf("counter %ld\n", OrLib.bump());
    return 0;
    }
