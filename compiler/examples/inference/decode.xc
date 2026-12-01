// decode.xc — greedy decoding with a Qwen3.5-architecture checkpoint
// (model_type qwen3_5): the prompt's token ids go through the model one
// position at a time, then each next token is the argmax of the logits.
//
//     xcc -O2 -o decode decode.xc
//     ./decode <model directory> <tokens to generate> <prompt token id>...
//
// The directory holds config.json and the safetensors shards (with
// model.safetensors.index.json when there are several), as downloaded from
// Hugging Face. The weights are mapped, not read: the first pass over them
// reads them from the disk. Prints the generated ids, then the time per
// prompt token and the decoding rate in tokens per second.
#import "Stdio.xc"
#import "Qwen35.xc"
#import "Time.xc"


i64 atol(u8* s);
i32 fflush(pointer stream);

i32 main(i32 argc, u8** argv)
    {
    if (argc < 4)
        {
        Stdio.printf("usage: decode <model directory> <tokens to generate> <prompt token id>...\n");
        return 2;
        }
    u64 count = (u64)atol(argv[2]);
    u64 promptLength = (u64)(argc - 3);
    Time.clearTimer();
    u32 t0 = Time.timerValue();
    Qwen35* m;
    try
        {
        m = Qwen35.load(String.withCString(argv[1]), promptLength + count + 1);
        }
    catch (TensorError e)
        {
        Stdio.printf("%s\n", e.message().cString());
        return 1;
        }
    catch (JSONError e)
        {
        Stdio.printf("config: %s\n", e.message().cString());
        return 1;
        }
    u32 t1 = Time.timerValue();
    Stdio.printf("loaded: %d layers, hidden %d, vocabulary %d (%.2f s)\n", (i32)m.layerCount, (i32)m.hidden, (i32)m.vocab, (f64)(t1 - t0) / 1e6);

    tensor<f32, 1> logits;
    for (u64 i = 0; i < promptLength; i++)
        {
        u64 id = (u64)atol(argv[3 + i]);
        if (id >= m.vocab)
            {
            Stdio.printf("token id %d is outside the vocabulary\n", (i32)id);
            return 1;
            }
        logits = m.step(id);
        }
    u32 t2 = Time.timerValue();
    Stdio.printf("prompt: %d tokens, %.3f s a token\n", (i32)promptLength, (f64)(t2 - t1) / 1e6 / (f64)promptLength);

    Stdio.printf("generated:");
    for (u64 n = 0; n < count; n++)
        {
        u64 next = Inference.argmax(logits);
        Stdio.printf(" %d", (i32)next);
        fflush((pointer)0);
        if (n + 1 < count)
            logits = m.step(next);
        }
    u32 t3 = Time.timerValue();
    Stdio.printf("\n");
    if (count > 1)
        Stdio.printf("decode: %d tokens, %.3f tokens/s\n", (i32)(count - 1), (f64)(count - 1) / ((f64)(t3 - t2) / 1e6));
    return 0;
    }
