// qwen35_decode.xc — a real checkpoint end to end: each prompt is encoded
// with Tokenizer, run through Qwen35 one token at a time, and greedy-decoded;
// prints the prompt's ids, the generated ids and their text. qwen35-decode.sh
// compares the ids with ids the Hugging Face reference produced.
//
//     qwen35_decode <model directory>
#import "Stdio.xc"
#import "Qwen35.xc"
#import "Tokenizer.xc"

void run(Qwen35* m, Tokenizer* t, u8* prompt, u64 count)
    {
    tensor<i32, 1> ids = t.encode(String.withCString(prompt));
    Stdio.printf("prompt:");
    for (u64 i = 0; i < ids.shape(0); i++)
        Stdio.printf(" %d", ids[i]);
    Stdio.printf("\n");
    m.reset();
    tensor<f32, 1> logits;
    for (u64 i = 0; i < ids.shape(0); i++)
        logits = m.step((u64)ids[i]);
    tensor<i32, 1> out = new tensor<i32, 1>(count);
    Stdio.printf("generated:");
    for (u64 n = 0; n < count; n++)
        {
        u64 next = Inference.argmax(logits);
        out[n] = (i32)next;
        Stdio.printf(" %d", (i32)next);
        if (n + 1 < count)
            logits = m.step(next);
        }
    Stdio.printf("\ntext: %s\n", t.decode(out).cString());
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc < 2)
        {
        Stdio.printf("usage: qwen35_decode <model directory>\n");
        return 2;
        }
    String* dir = String.withCString(argv[1]);
    Qwen35* m;
    Tokenizer* t;
    try
        {
        m = Qwen35.load(dir, 128);
        t = Tokenizer.load(dir.appending(String.withCString("/tokenizer.json")));
        }
    catch (e)
        {
        Stdio.printf("load failed\n");
        return 1;
        }
    run(m, t, "The capital of France is", 24);
    run(m, t, "Here are three facts about octopuses:\n1.", 40);
    return 0;
    }
