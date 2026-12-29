// olmoe_tokenizer.xc — Tokenizer on OLMoE's published tokenizer.json, whose
// pre-tokenizer is ByteLevel with use_regex (the GPT-2 layout). Each text
// is encoded and decoded back; prints "ids N: ..." and "dec N: ..." for
// olmoe-tokenizer.sh to compare with the model's published tokenizer.
//
//     olmoe_tokenizer <model directory>

#import "Stdio.xc"
#import "Tokenizer.xc"

// Prints a text with anything outside printable ASCII as \u{…}.
void show(String* t)
    {
    u8* b = t.cString();
    u32 n = t.byteLength();
    u32 i = 0;
    Stdio.printf("\"");
    while (i < n)
        {
        u32 c = (u32)b[i];
        u32 len = 1;
        if (c >= $F0)
            {
            c = ((c & 7) << 18) | (((u32)b[i + 1] & $3F) << 12) | (((u32)b[i + 2] & $3F) << 6) | ((u32)b[i + 3] & $3F);
            len = 4;
            }
        else if (c >= $E0)
            {
            c = ((c & 15) << 12) | (((u32)b[i + 1] & $3F) << 6) | ((u32)b[i + 2] & $3F);
            len = 3;
            }
        else if (c >= $C0)
            {
            c = ((c & 31) << 6) | ((u32)b[i + 1] & $3F);
            len = 2;
            }
        if (c >= 32 && c < 127 && c != '"' && c != '\\')
            Stdio.printf("%c", c);
        else
            Stdio.printf("\\u{%x}", c);
        i = i + len;
        }
    Stdio.printf("\"");
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc < 2)
        {
        Stdio.printf("usage: olmoe_tokenizer <model directory>\n");
        return 2;
        }
    Tokenizer* t;
    try
        {
        t = Tokenizer.load(String.withCString(argv[1]).appending(String.withCString("/tokenizer.json")));
        }
    catch (TokenizerError e)
        {
        Stdio.printf("%s\n", e.message().cString());
        return 1;
        }
    u8* texts[10];
    // The prompt aiathome's olmoe-ref checks (its tokens.txt has the ids).
    texts[0] = "The capital of France is Paris. The capital of Germany is";
    // Contractions, a number, punctuation, a double space, accented letters.
    texts[1] = "It's 2026, isn't it?  Well...  I'd say 3.14 × 2 = 6.28; café, naïve, Zürich — ½ of Ⅷ.";
    // Leading, repeated and trailing spaces.
    texts[2] = "  Leading and   several   spaces, then a trailing space ";
    // Code: tabs, line breaks and a Greek letter.
    texts[3] = "def f(x):\n\treturn x * 2  # π ≈ 3.14159\n";
    // Contractions in upper case, and ones that do not match.
    texts[4] = "IT'S CAN'T 'S 'LL 'Re don't I'll we've I'm he'd";
    // Greek, Cyrillic and Japanese.
    texts[5] = "Ξεσκεπάζω την ψυχοφθόρα βδελυγμία. Жизнь прекрасна! 日本語のテスト";
    // Emoji and punctuation runs.
    texts[6] = "🚀🔥 done!!  (ok?)  [1, 2, 3]";
    // Accented Latin letters in words.
    texts[7] = "naïve café résumé coöperate façade jalapeño Zürich Øresund Ærø";
    // No-break space, em space, tab and a blank line.
    texts[8] = "a\u00a0b\u2003c\td\n\ne";
    // Numeric characters other than digits.
    texts[9] = "½ ² Ⅷ ① 12,345.67 +44 20 7946 0958";
    u32 bad = 0;
    for (u32 k = 0; k < 10; k++)
        {
        String* s = String.withCString(texts[k]);
        tensor<i32, 1> ids = t.encode(s);
        Stdio.printf("ids %u:", k + 1);
        for (u64 i = 0; i < ids.count; i++)
            Stdio.printf(" %d", ids[i]);
        Stdio.printf("\n");
        String* back = t.decode(ids);
        Stdio.printf("dec %u: ", k + 1);
        show(back);
        Stdio.printf("\n");
        if (!back.equals(s))
            bad = bad + 1;
        }
    Stdio.printf("round trips: %u of 10\n", 10 - bad);
    return bad == 0 ? 0 : 1;
    }
