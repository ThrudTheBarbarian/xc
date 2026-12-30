// gptoss_tokenizer.xc — Tokenizer on gpt-oss's published tokenizer.json,
// whose pre-tokenizer is the o200k Split expression followed by ByteLevel.
// Each text is encoded and decoded back; prints "ids N: ..." and
// "dec N: ..." for gptoss-tokenizer.sh to compare with the model's
// published tokenizer.
//
//     gptoss_tokenizer <model directory>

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
        Stdio.printf("usage: gptoss_tokenizer <model directory>\n");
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
    u8* texts[12];
    // The prompt aiathome's gptoss-ref checks (its tokens.txt has the ids).
    texts[0] = "The capital of France is Paris. The capital of Germany is";
    // Mixed case, contractions in either case, a number, punctuation.
    texts[1] = "It's 2026, ISN'T it? Well... I'D say 3.14 × 2 = 6.28; café, naïve, Zürich — ½ of Ⅷ.";
    // Contractions in upper case, and ones that do not match.
    texts[2] = "IT'S CAN'T 'S 'LL 'Re don't I'll we've I'm he'd a's A'S ab's A'b";
    // Title-case, caseless and cased letters, and combining marks.
    texts[3] = "ǅungla Ǆ ǆ ǈ ǉ 日本語 中文 한국어 ー 々 Σίσυφος ΜΆΙΟΣ a\u0301 b\u0301c \u0301A \u0301a A\u0301";
    // Digit runs of one to five, and numbers that are not digits.
    texts[4] = "1234 12345 123 1 ½² Ⅷ① ١٢٣٤ 12,345.67 +44 20 7946 0958";
    // Punctuation, slashes and line breaks.
    texts[5] = "a/b a//b a.\n/b .\r\n/ a+/\n x/y\n\nz\t\tw  end ";
    // Leading, repeated and trailing spaces.
    texts[6] = "  Leading and   several   spaces, then a trailing space ";
    // Punctuation runs between words and spaces.
    texts[7] = "Hello, world!  (ok?)  [1, 2, 3] — “…”; «fin». 'x' \"q\"";
    // Emoji and marks.
    texts[8] = "🚀🔥 done!! e\u0301\u0302x \u1100\u1161\u11a8";
    // Greek, Cyrillic and accented Latin letters.
    texts[9] = "Ξεσκεπάζω την ψυχοφθόρα βδελυγμία. Жизнь прекрасна! naïve café résumé coöperate façade jalapeño Øresund Ærø";
    // Code: tabs, line breaks and a Greek letter.
    texts[10] = "def f(x):\n\treturn x * 2  # π ≈ 3.14159\n";
    // No-break space, em space, a blank line and a long s.
    texts[11] = "a\u00a0b\u2003c\td\n\ne \u017f's a'\u017f";
    u32 bad = 0;
    for (u32 k = 0; k < 12; k++)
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
    Stdio.printf("round trips: %u of 12\n", 12 - bad);
    return bad == 0 ? 0 : 1;
    }
