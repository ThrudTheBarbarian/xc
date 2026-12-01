// tokrun.xc — encodes and decodes a corpus with Tokenizer.xc, for
// compare.py, and times loading and encoding.
//
//     tokrun tokenizer.json corpus.bin out.bin [repeats]
//
// corpus.bin holds records of a little-endian u32 length and that many
// bytes of UTF-8. out.bin gets, for each record: u32 count and the ids
// (i32), then decode(ids) and decode(ids, true), each as u32 length and
// bytes. The timings go to stdout.

#import "Tokenizer.xc"

#if OS_windows
i32 QueryPerformanceCounter(i64* count);
i32 QueryPerformanceFrequency(i64* perSecond);
#else
struct _TokrunTimespec { i64 sec; i64 nsec; }
i32 clock_gettime(i32 clock, pointer ts);
#endif

f64 seconds(void)
    {
#if OS_windows
    i64 c = 0;
    i64 f = 1;
    QueryPerformanceCounter(&c);
    QueryPerformanceFrequency(&f);
    return (f64)c / (f64)f;
#else
    _TokrunTimespec ts;
#if OS_linux || OS_android
    clock_gettime(1, (pointer)&ts);
#else
    clock_gettime(6, (pointer)&ts);
#endif
    return (f64)ts.sec + (f64)ts.nsec * 1e-9;
#endif
    }

void put32(Data* d, u32 v)
    {
    d.appendByte((u8)(v & 255));
    d.appendByte((u8)((v >> 8) & 255));
    d.appendByte((u8)((v >> 16) & 255));
    d.appendByte((u8)(v >> 24));
    }

void putString(Data* d, String* s)
    {
    put32(d, s.byteLength());
    d.appendBytes(s.cString(), s.byteLength());
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc < 4)
        {
        Stdio.printf("usage: tokrun tokenizer.json corpus.bin out.bin [repeats]\n");
        return 2;
        }
    u32 repeats = 1;
    if (argc > 4)
        {
        repeats = 0;
        for (u32 i = 0; argv[4][i] >= '0' && argv[4][i] <= '9'; i++)
            repeats = repeats * 10 + (u32)(argv[4][i] - '0');
        }
    f64 t0 = seconds();
    Tokenizer* tok = (Tokenizer*)0;
    try
        {
        tok = Tokenizer.load(argv[1]);
        }
    catch (TokenizerError e)
        {
        Stdio.printf("%s\n", e.message().cString());
        return 1;
        }
    f64 t1 = seconds();
    Stdio.printf("load %.3f s\n", t1 - t0);
    Data* corpus = Files.readData(String.withCString(argv[2]));
    if (corpus == (Data*)0)
        {
        Stdio.printf("cannot read %s\n", argv[2]);
        return 1;
        }
    // The records as Strings.
    Array* texts = new Array();
    u8* b = corpus.bytes();
    u32 n = corpus.length();
    u32 at = 0;
    u64 totalBytes = 0;
    while (at + 4 <= n)
        {
        u32 len = (u32)b[at] | ((u32)b[at + 1] << 8) | ((u32)b[at + 2] << 16) | ((u32)b[at + 3] << 24);
        at = at + 4;
        texts.add(String.withBytes(b + at, len));
        totalBytes = totalBytes + (u64)len;
        at = at + len;
        }
    Data* out = Data.withCapacity(1 << 20);
    u64 totalIds = 0;
    for (u32 k = 0; k < texts.count(); k++)
        {
        String* s = (String*)texts.get(k);
        tensor<i32, 1> ids = tok.encode(s);
        put32(out, (u32)ids.count);
        for (u64 i = 0; i < ids.count; i++)
            put32(out, (u32)ids[i]);
        totalIds = totalIds + ids.count;
        putString(out, tok.decode(ids));
        putString(out, tok.decode(ids, true));
        }
    Files.writeData(String.withCString(argv[3]), out);
    // Throughput: encode the whole corpus `repeats` times.
    f64 t2 = seconds();
    for (u32 r = 0; r < repeats; r++)
        for (u32 k = 0; k < texts.count(); k++)
            tok.encode((String*)texts.get(k));
    f64 t3 = seconds();
    f64 mb = (f64)totalBytes * (f64)repeats / 1e6;
    Stdio.printf("records %u bytes %llu ids %llu\n", texts.count(), totalBytes, totalIds);
    Stdio.printf("encode %.3f s for %.2f MB: %.2f MB/s, %.0f ids/s\n", t3 - t2, mb, mb / (t3 - t2),
                 (f64)totalIds * (f64)repeats / (t3 - t2));
    return 0;
    }
