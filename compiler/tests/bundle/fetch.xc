// fetch.xc — Bundle.dataForResourceWithSourceUrl (#1764) against the local
// server fetch_test.py starts: `fetch <base url> <case>`, printing one line
// per answer: the status, the length, and the bytes' first line (or "-").
// Natively url.fetch goes through Http (installed here) and main waits for
// the answers; on wasm32 it is the host's fetch, and main returns while they
// come (the loader keeps the process going until they have).
#use Stdio
#import "Bundle.xc"
#if !ARCH_wasm32
#import "Http.xc"
#import "Sem.xc"
Sem* gDone = (Sem*)0;
#endif
u32 gLeft = (u32)0;

void show(u8* what, u32 status, Data* d)
    {
    if (d == 0)
        {
        Stdio.printf("%s: %u -\n", what, status);
        return;
        }
    u32 n = d.length();
    u32 e = (u32)0;
    u8* b = d.bytes();
    while (e < n && b[e] != (u8)'\n')
        e = e + (u32)1;
    String* first = String.withBytes(b, e);
    Stdio.printf("%s: %u %u %s\n", what, status, n, first.cString());
    }

void ask(Bundle* b, u8* what, u8* name, u8* url, u8* sha)
    {
    String* base = String.withCString(gBase);
    String* u = url == 0 ? (String*)0 : base.appending(String.withCString(url));
    String* w = sha == 0 ? (String*)0 : String.withCString(sha);
    gLeft = gLeft + (u32)1;
    b.dataForResourceWithSourceUrl(String.withCString(name), String.withCString("txt"), u, w,
        block void(u32 status, Data* d) {
            show(what, status, d);
#if !ARCH_wasm32
            gDone.post();
#endif
            });
    }

u8* gBase = (u8*)0;
String* gEnvBase = (String*)0;     // the strings gBase and sha point into,
String* gEnvSha = (String*)0;      // held so that their bytes stay

i32 main(i32 argc, u8** argv)
    {
    // In a page there are no arguments: $XCC_TEST_BASE, $XCC_TEST_CASE and
    // $XCC_TEST_SHA (globalThis.xccEnv) say instead.
    String* c = (String*)0;
    u8* sha = (u8*)0;
    if (argc >= 3)
        {
        gBase = argv[1];
        c = String.withCString(argv[2]);
        if (argc >= 4)
            sha = argv[3];
        }
    else
        {
        gEnvBase = Platform.env(String.withCString("XCC_TEST_BASE"));
        gEnvSha = Platform.env(String.withCString("XCC_TEST_SHA"));
        gBase = gEnvBase.cString();
        sha = gEnvSha.byteLength() > (u32)0 ? gEnvSha.cString() : (u8*)0;
        c = Platform.env(String.withCString("XCC_TEST_CASE"));
        }
#if !ARCH_wasm32
    gDone = new Sem();
    Http.install();
#endif
    Bundle* b = Bundle.main();
    b.setIdentifier(String.withCString("xcc-bundle-test"));
    // words.txt on the server: "alpha\nbeta\n" (11 bytes)
    u8* good = "ae1c6c9c5bd2a5e2a1a7c4c1b3d7e3bd8b1a2f0cbbd0e8e1e1a3d2f6c5a4b3c2";
    if (c.equals(String.withCString("local")))
        ask(b, "local", "here", "/words.txt", 0);
    else if (c.equals(String.withCString("fetch")))
        ask(b, "fetch", "words", "/words.txt", 0);
    else if (c.equals(String.withCString("missing")))
        ask(b, "missing", "nothing", "/nothing.txt", 0);
    else if (c.equals(String.withCString("sha-ok")))
        ask(b, "sha-ok", "words", "/words.txt", sha);
    else if (c.equals(String.withCString("sha-bad")))
        ask(b, "sha-bad", "words", "/words.txt", good);
    else if (c.equals(String.withCString("twice")))
        {
        ask(b, "first", "slow", "/slow.txt", 0);
        ask(b, "second", "slow", "/slow.txt", 0);
        }
    else
        return 2;
#if !ARCH_wasm32
    while (gLeft > (u32)0)
        {
        gDone.wait();
        gLeft = gLeft - (u32)1;
        }
#endif
    return 0;
    }
