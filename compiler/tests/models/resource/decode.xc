// decode.xc — Qwen35.loadResources (#1363): a checkpoint loaded as Bundle
// resources from a base URL (installed, cached, else fetched and kept), then
// four prompt tokens and four greedy steps. Each position prints its argmax
// and a hash of its logits' bits.
//
//     decode <base url>          the resources
//     decode <base url> <dir>    Qwen35.load from the directory: the reference
//
// In a page there are no arguments: $XCC_TEST_BASE says the URL. Natively
// the fetch goes through Http (installed here) and main waits for the
// answer; on wasm32 main returns and the answer's block decodes.
#use Stdio
#import "Qwen35.xc"
#if !ARCH_wasm32
#import "Http.xc"
#import "Sem.xc"
Sem* gDone = (Sem*)0;
#endif
i32 gRc = (i32)0;

u64 bitsHash(tensor<f32, 1> v)
    {
    u64 h = (u64)1469598103934665603;
    for (u64 i = (u64)0; i < v.shape(0); i = i + (u64)1)
        {
        f32 x = v[i];
        u32 b = *(u32*)&x;
        h = (h ^ (u64)b) * (u64)1099511628211;
        }
    return h;
    }

void decode(Qwen35* m, String* err)
    {
    if (m == (Qwen35*)0)
        {
        Stdio.printf("load: %s\n", err.cString());
        gRc = (i32)1;
        return;
        }
    Stdio.printf("loaded: %d layers, hidden %d, vocabulary %d\n", (i32)m.layerCount, (i32)m.hidden, (i32)m.vocab);
    u64 prompt[4] = {7, 42, 3, 60};
    u64 token = prompt[0];
    for (u64 p = (u64)0; p < (u64)8; p = p + (u64)1)
        {
        tensor<f32, 1> logits = m.step(token);
        u64 next = Inference.argmax(logits);
        Stdio.printf("%d: %d %016llx\n", (i32)p, (i32)next, bitsHash(logits));
        token = p + (u64)1 < (u64)4 ? prompt[p + (u64)1] : next;
        }
    }

String* gEnvBase = (String*)0;   // held so that its bytes stay

i32 main(i32 argc, u8** argv)
    {
    String* base = (String*)0;
    if (argc >= 2)
        base = String.withCString(argv[1]);
    else
        {
        gEnvBase = Platform.env(String.withCString("XCC_TEST_BASE"));
        base = gEnvBase;
        }
    if (argc >= 3)
        {
        Qwen35* m = (Qwen35*)0;
        try
            {
            m = Qwen35.load(String.withCString(argv[2]), (u64)8);
            }
        catch (TensorError e)
            {
            Stdio.printf("load: %s\n", e.message().cString());
            return 1;
            }
        decode(m, (String*)0);
        return gRc;
        }
#if !ARCH_wasm32
    gDone = new Sem();
    Http.install();
#endif
    Bundle* b = Bundle.main();
    b.setIdentifier(String.withCString("xcc-model-test"));
    Qwen35.loadResources(b, base, (u64)8, block void(Qwen35* m, String* err) {
        decode(m, err);
#if !ARCH_wasm32
        gDone.post();
#endif
        });
#if !ARCH_wasm32
    gDone.wait();
#endif
    return gRc;
    }
