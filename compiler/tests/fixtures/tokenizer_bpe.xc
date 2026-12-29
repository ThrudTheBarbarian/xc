// tokenizer_bpe.xc — Tokenizer.xc on small tokenizer.json files built here.
//
// Each toy exercises a part of the format: toy 1 the Qwen layout (NFC, the
// Split expression, ByteLevel, BPE ranks, added tokens with every flag,
// tokenizer_config.json), toy 2 a character-level BPE with byte_fallback,
// unk and ignore_merges, toy 3 the subword prefix and suffix with fused
// unknowns, toy 4 add_prefix_space, and the Split behaviours on a literal
// pattern. The expected ids were worked out by hand (the comments give the
// steps); tests/tokenizer/toy_check.py checks the same cases against the
// tokenizers package, from the files this writes to tmp/tok_toy*/.

#import "Tokenizer.xc"

// The GPT-2 byte-level character of byte b.
u32 b2u(u32 b)
    {
    if ((b >= 33 && b <= 126) || (b >= 161 && b <= 172) || b >= 174)
        return b;
    u32 n = 0;
    for (u32 c = 0; c < b; c++)
        if (!((c >= 33 && c <= 126) || (c >= 161 && c <= 172) || c >= 174))
            n = n + 1;
    return 256 + n;
    }

void putCp(String* s, u32 cp)
    {
    if (cp < $80)
        s.appendByte((u8)cp);
    else if (cp < $800)
        {
        s.appendByte((u8)($C0 | (cp >> 6)));
        s.appendByte((u8)($80 | (cp & $3F)));
        }
    else
        {
        s.appendByte((u8)($E0 | (cp >> 12)));
        s.appendByte((u8)($80 | ((cp >> 6) & $3F)));
        s.appendByte((u8)($80 | (cp & $3F)));
        }
    }

// A JSON string literal of the bytes of t.
void putJson(String* s, String* t)
    {
    s.appendByte('"');
    u8* b = t.cString();
    for (u32 i = 0; i < t.byteLength(); i++)
        {
        u8 c = b[i];
        if (c == '"' || c == '\\')
            {
            s.appendByte('\\');
            s.appendByte(c);
            }
        else if (c < 32)
            s.appendFormat("\\u%04x", (u32)c);
        else
            s.appendByte(c);
        }
    s.appendByte('"');
    }

String* bl(u8* text)
    {
    // A token written in the byte-level alphabet.
    String* s = new String();
    for (u32 i = 0; text[i] != 0; i++)
        putCp(s, b2u((u32)text[i]));
    return s;
    }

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

u32 failures;

// Encodes text and checks the ids against the n expected.
void check(Tokenizer* t, u8* label, String* text, i32* want, u32 n)
    {
    tensor<i32, 1> ids = t.encode(text);
    bool ok = ids.count == (u64)n;
    for (u32 i = 0; i < n && ok; i++)
        ok = ids[i] == want[i];
    Stdio.printf("%s ", label);
    show(text);
    Stdio.printf(" ->");
    for (u64 i = 0; i < ids.count; i++)
        Stdio.printf(" %d", ids[i]);
    String* back = t.decode(ids);
    Stdio.printf(" | ");
    show(back);
    if (!ok)
        {
        Stdio.printf("  MISMATCH, expected");
        for (u32 i = 0; i < n; i++)
            Stdio.printf(" %d", want[i]);
        failures = failures + 1;
        }
    Stdio.printf("\n");
    }

void checkC(Tokenizer* t, u8* label, u8* text, i32* want, u32 n)
    {
    check(t, label, String.withCString(text), want, n);
    }

tensor<i32, 1> ids(i32* v, u32 n)
    {
    tensor<i32, 1> t = new tensor<i32, 1>(n);
    for (u32 i = 0; i < n; i++)
        t[i] = v[i];
    return t;
    }

void checkDecode(Tokenizer* t, u8* label, i32* v, u32 n, bool skip, String* want)
    {
    String* got = t.decode(ids(v, n), skip);
    Stdio.printf("%s ", label);
    show(got);
    if (!got.equals(want))
        {
        Stdio.printf("  MISMATCH, expected ");
        show(want);
        failures = failures + 1;
        }
    Stdio.printf("\n");
    }

void pieces(Tokenizer* t, u8* label, u8* text)
    {
    Array* p = t.preTokenize(String.withCString(text));
    Stdio.printf("%s ", label);
    show(String.withCString(text));
    Stdio.printf(" ->");
    for (u32 i = 0; i < p.count(); i++)
        {
        Stdio.printf(" ");
        show((String*)p.get(i));
        }
    Stdio.printf("\n");
    }

void writeFile(u8* path, String* text)
    {
    if (!Files.writeText(String.withCString(path), text))
        Stdio.printf("cannot write %s\n", path);
    }

// ── Toy 1: the Qwen layout ───────────────────────────────────────────────────
//
// Ids 0..255 are the bytes (the token of byte b is its byte-level character),
// then one id per merge, in rank order:
//
//    0 h e -> 256      6 Ġw or -> 262      12 Ã © -> 268 (é)    18 a b -> 274
//    1 l l -> 257      7 Ġwor l -> 263     13 c a -> 269        19 Ċ Ċ -> 275
//    2 he ll -> 258    8 Ġworl d -> 264    14 ca f -> 270       20 ä ¸ -> 276
//    3 hell o -> 259   9 Ġ Ġ -> 265        15 caf Ã© -> 271     21 ä¸ Ģ -> 277 (一)
//    4 Ġ w -> 260     10 ĠĠ ĠĠ -> 266      16 a a -> 272
//    5 o r -> 261     11 ' s -> 267        17 b c -> 273
//
// Added tokens, from 278: <|s|> (special), <x>, café (normalized), [L]
// (lstrip), [R] (rstrip, special), tok (single_word), <|s|>x.

u8* toy1Merges(void)
    {
    return "h e|l l|he ll|hell o|\u0120 w|o r|\u0120w or|\u0120wor l|\u0120worl d|"
           "\u0120 \u0120|\u0120\u0120 \u0120\u0120|' s|\u00C3 \u00A9|c a|ca f|"
           "caf \u00C3\u00A9|a a|b c|a b|\u010A \u010A|\u00E4 \u00B8|\u00E4\u00B8 \u0122";
    }

String* toy1(bool prefixSpace)
    {
    String* s = String.withCString("{\"version\":\"1.0\",\"truncation\":null,\"padding\":null,\"added_tokens\":[");
    u8* added = "<|s|>,<x>,café,[L],[R],tok,<|s|>x";
    u8* flags = "SNnLRWN";
    u32 i = 0;
    u32 k = 0;
    while (true)
        {
        String* c = new String();
        while (added[i] != 0 && added[i] != ',')
            {
            c.appendByte(added[i]);
            i = i + 1;
            }
        u8 f = flags[k];
        if (k > 0)
            s.appendCString(",");
        s.appendFormat("{\"id\":%u,\"content\":", 278 + k);
        putJson(s, c);
        s.appendFormat(",\"single_word\":%s,\"lstrip\":%s,\"rstrip\":%s,\"normalized\":%s,\"special\":%s}",
                       f == 'W' ? "true" : "false", f == 'L' ? "true" : "false", f == 'R' ? "true" : "false",
                       f == 'n' ? "true" : "false", (f == 'S' || f == 'R') ? "true" : "false");
        k = k + 1;
        if (added[i] == 0)
            break;
        i = i + 1;
        }
    s.appendCString("],\"normalizer\":{\"type\":\"NFC\"},\"pre_tokenizer\":{\"type\":\"Sequence\",\"pretokenizers\":["
                    "{\"type\":\"Split\",\"pattern\":{\"Regex\":");
    putJson(s, String.withCString(_tok_qwen_pattern()));
    s.appendCString("},\"behavior\":\"Isolated\",\"invert\":false},");
    s.appendFormat("{\"type\":\"ByteLevel\",\"add_prefix_space\":%s,\"trim_offsets\":false,\"use_regex\":false}]},",
                   prefixSpace ? "true" : "false");
    s.appendCString("\"post_processor\":{\"type\":\"ByteLevel\",\"add_prefix_space\":false,\"trim_offsets\":false,\"use_regex\":false},"
                    "\"decoder\":{\"type\":\"ByteLevel\",\"add_prefix_space\":false,\"trim_offsets\":false,\"use_regex\":false},");
    toy1Model(s);
    s.appendCString("}");
    return s;
    }

// The BPE model toy 1, toy 4 and toy 5 share: ids 0..255 the bytes, then one
// id per merge of toy1Merges, as a "model" member ending short of the
// closing brace of the whole file.
void toy1Model(String* s)
    {
    s.appendCString("\"model\":{\"type\":\"BPE\",\"dropout\":null,\"unk_token\":null,\"continuing_subword_prefix\":\"\","
                    "\"end_of_word_suffix\":\"\",\"fuse_unk\":false,\"byte_fallback\":false,\"ignore_merges\":false,\"vocab\":{");
    for (u32 b = 0; b < 256; b++)
        {
        String* t = new String();
        putCp(t, b2u(b));
        if (b > 0)
            s.appendCString(",");
        putJson(s, t);
        s.appendFormat(":%u", b);
        }
    // The merged tokens, and the merges as "a b" strings.
    Array* merges = String.withCString(toy1Merges()).splitOnByte('|');
    String* ms = new String();
    for (u32 m = 0; m < merges.count(); m++)
        {
        String* pair = (String*)merges.get(m);
        String* joined = pair.replacing(String.withCString(" "), String.withCString(""));
        s.appendCString(",");
        putJson(s, joined);
        s.appendFormat(":%u", 256 + m);
        if (m > 0)
            ms.appendCString(",");
        putJson(ms, pair);
        }
    s.appendCString("},\"merges\":[");
    s.append(ms);
    s.appendCString("]}");
    }

void testToy1(void)
    {
    Files.createDirectory(String.withCString("tmp"));
    Files.createDirectory(String.withCString("tmp/tok_toy1"));
    writeFile("tmp/tok_toy1/tokenizer.json", toy1(false));
    writeFile("tmp/tok_toy1/tokenizer_config.json",
              String.withCString("{\"bos_token\":\"<|s|>\",\"eos_token\":{\"content\":\"[R]\",\"lstrip\":false},"
                                 "\"pad_token\":null,\"add_bos_token\":false}"));
    Tokenizer* t = (Tokenizer*)0;
    try
        {
        t = Tokenizer.load("tmp/tok_toy1/tokenizer.json");
        }
    catch (TokenizerError e)
        {
        Stdio.printf("toy1: %s\n", e.message().cString());
        failures = failures + 1;
        return;
        }
    Stdio.printf("toy1 vocab %u merges %u added %u bos %lld eos %lld pad %lld unk %lld\n", t.vocabSize(),
                 t.mergeCount(), t.addedTokenCount(), t.bosId(), t.eosId(), t.padId(), t.unkId());

    // "hello": h e (0) -> he, l l (1), he ll (2), hell o (3). " world": Ġ w (4),
    // o r (5), Ġw or (6), then l (7) and d (8).
    i32 e1[2] = {259, 264};
    checkC(t, "t1", "hello world", &e1[0], 2);
    // The split gives "it" and "'s".
    i32 e2[3] = {105, 116, 267};
    checkC(t, "t1", "it's", &e2[0], 3);
    // Contractions match in either case; 'S has no merge.
    i32 e3[4] = {73, 84, 39, 83};
    checkC(t, "t1", "IT'S", &e3[0], 4);
    // a a (16) twice: the leftmost first, leaving one a.
    i32 e4[2] = {272, 97};
    checkC(t, "t1", "aaa", &e4[0], 2);
    // b c (17) ranks before a b (18).
    i32 e5[2] = {97, 273};
    checkC(t, "t1", "abc", &e5[0], 2);
    // Four spaces and x: "   " (the last space goes with x), then " x".
    // "   ": Ġ Ġ (9) at the left, leaving Ġ.
    i32 e6[4] = {265, 32, 32, 120};
    checkC(t, "t1", "    x", &e6[0], 4);
    // Line breaks: one piece; Ċ Ċ (19) at the left.
    i32 e7[2] = {275, 10};
    checkC(t, "t1", "\n\n\n", &e7[0], 2);
    // 一 is E4 B8 80: ä ¸ Ģ, merged by 20 then 21.
    i32 e8[1] = {277};
    checkC(t, "t1", "一", &e8[0], 1);
    // café is a normalized added token: matched in the NFC text, whichever
    // form the input has.
    i32 e9[1] = {280};
    checkC(t, "t1", "café", &e9[0], 1);
    checkC(t, "t1", "café", &e9[0], 1);
    i32 e10[1] = {270};
    checkC(t, "t1", "caf", &e10[0], 1);
    // e + U+0301 composes to é (C3 A9), merged by 12.
    i32 e11[1] = {268};
    checkC(t, "t1", "é", &e11[0], 1);
    // lstrip takes the spaces before [L]; rstrip those after [R].
    i32 e12[3] = {120, 281, 121};
    checkC(t, "t1", "x[L]y", &e12[0], 3);
    checkC(t, "t1", "x  [L]y", &e12[0], 3);
    i32 e13[3] = {120, 282, 121};
    checkC(t, "t1", "x[R]  y", &e13[0], 3);
    // The longest added token at a position wins.
    i32 e14[1] = {284};
    checkC(t, "t1", "<|s|>x", &e14[0], 1);
    i32 e15[2] = {278, 121};
    checkC(t, "t1", "<|s|>y", &e15[0], 2);
    // tok is single_word: matched between spaces, not inside a word, not
    // before '_' (a word character), and after '²' (a number but not a
    // decimal digit, so not one).
    i32 e16[5] = {97, 32, 283, 32, 98};
    checkC(t, "t1", "a tok b", &e16[0], 5);
    i32 e17[4] = {97, 116, 111, 107};
    checkC(t, "t1", "atok", &e17[0], 4);
    i32 e18[4] = {116, 111, 107, 95};
    checkC(t, "t1", "tok_", &e18[0], 4);
    i32 e19[3] = {194, 178, 283};
    checkC(t, "t1", "²tok", &e19[0], 3);
    i32 e20[2] = {279, 279};
    checkC(t, "t1", "<x><x>", &e20[0], 2);
    // Digits are split one by one.
    i32 e21[2] = {49, 50};
    checkC(t, "t1", "12", &e21[0], 2);
    // "world" without its space: only o r (5) applies.
    i32 e22[6] = {259, 278, 119, 261, 108, 100};
    checkC(t, "t1", "hello<|s|>world", &e22[0], 6);
    checkC(t, "t1", "", &e22[0], 0);

    // Special tokens read as text: "<|s|>x" is not special and still
    // matches; "<|s|>" in "<|s|>y" is text, split as "<|" "s" "|>" "y";
    // "[R]" splits as "[R" (one character, then letters) and "]".
    t.setEncodeSpecialTokens(true);
    checkC(t, "t1s", "<|s|>x", &e14[0], 1);
    i32 e23[6] = {60, 124, 115, 124, 62, 121};
    checkC(t, "t1s", "<|s|>y", &e23[0], 6);
    i32 e24[3] = {91, 82, 93};
    checkC(t, "t1s", "[R]", &e24[0], 3);
    t.setEncodeSpecialTokens(false);

    // Decoding.
    i32 d1[4] = {278, 259, 282, 279};
    checkDecode(t, "t1d", &d1[0], 4, false, String.withCString("<|s|>hello[R]<x>"));
    checkDecode(t, "t1d", &d1[0], 4, true, String.withCString("hello<x>"));
    // café's é is in the byte-level alphabet, so the token decodes to the
    // byte E9, which is not UTF-8 on its own.
    i32 d2[1] = {280};
    checkDecode(t, "t1d", &d2[0], 1, false, String.withCString("caf�"));
    i32 d3[2] = {195, 169};
    checkDecode(t, "t1d", &d3[0], 1, false, String.withCString("�"));
    checkDecode(t, "t1d", &d3[0], 2, false, String.withCString("é"));
    i32 d4[3] = {9999, -1, 259};
    checkDecode(t, "t1d", &d4[0], 3, false, String.withCString("hello"));

    // Queries.
    String* w = t.idToToken(264);
    Stdio.printf("t1q idToToken(264) ");
    show(w);
    Stdio.printf(" tokenToId %lld, <x> %lld, nope %lld, idToToken(9999) %s\n", t.tokenToId(w),
                 t.tokenToId(String.withCString("<x>")), t.tokenToId(String.withCString("nope")),
                 t.idToToken(9999) == (String*)0 ? "null" : "?");
    Stdio.printf("t1q special 278 %d 279 %d 282 %d 5 %d\n", t.isSpecial(278), t.isSpecial(279), t.isSpecial(282),
                 t.isSpecial(5));
    Stdio.printf("t1q normalize ");
    show(t.normalize(String.withCString("é Å 각 ậ")));
    Stdio.printf("\n");
    pieces(t, "t1p", "hello  world\n");
    pieces(t, "t1p", "it's 12 一二!? x");

    // Toy 1 with add_prefix_space: each piece gets a space first, unless it
    // has one. " hello" is Ġ then hello (Ġ h has no merge).
    Tokenizer* p = (Tokenizer*)0;
    Files.createDirectory(String.withCString("tmp/tok_toy4"));
    writeFile("tmp/tok_toy4/tokenizer.json", toy1(true));
    try
        {
        p = Tokenizer.withJSON(toy1(true));
        }
    catch (TokenizerError e)
        {
        Stdio.printf("toy4: %s\n", e.message().cString());
        failures = failures + 1;
        return;
        }
    i32 e25[3] = {32, 259, 264};
    checkC(p, "t4", "hello world", &e25[0], 3);
    pieces(p, "t4p", "hello world");
    Stdio.printf("t4q bos %lld (no config)\n", p.bosId());
    }

// ── Toys 5 and 6: the GPT-2 layout ───────────────────────────────────────────
//
// Toy 1's vocabulary and merges, with the GPT-2 pre-tokenizer instead: one
// ByteLevel with use_regex true, which splits with the GPT-2 expression
//   's|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+
// (contractions in lower case only, an ASCII space joining the run after
// it, a run of white space leaving its last character unless it ends the
// text), then maps each piece's bytes. Toy 5 has add_prefix_space false,
// toy 6 true (a space before the whole text, split with it). Both have the
// TemplateProcessing post-processor that adds no ids.

String* toyGpt2(bool prefixSpace)
    {
    String* s = String.withCString("{\"version\":\"1.0\",\"truncation\":null,\"padding\":null,\"added_tokens\":[],"
                                   "\"normalizer\":{\"type\":\"NFC\"},"
                                   "\"pre_tokenizer\":{\"type\":\"ByteLevel\",\"add_prefix_space\":");
    s.appendCString(prefixSpace ? "true" : "false");
    s.appendCString(",\"trim_offsets\":false,\"use_regex\":true},"
                    "\"post_processor\":{\"type\":\"TemplateProcessing\","
                    "\"single\":[{\"Sequence\":{\"id\":\"A\",\"type_id\":0}}],"
                    "\"pair\":[{\"Sequence\":{\"id\":\"A\",\"type_id\":0}},{\"Sequence\":{\"id\":\"B\",\"type_id\":1}}],"
                    "\"special_tokens\":{}},"
                    "\"decoder\":{\"type\":\"ByteLevel\",\"add_prefix_space\":false,\"trim_offsets\":false,\"use_regex\":true},");
    toy1Model(s);
    s.appendCString("}");
    return s;
    }

void testToy5(void)
    {
    Files.createDirectory(String.withCString("tmp/tok_toy5"));
    writeFile("tmp/tok_toy5/tokenizer.json", toyGpt2(false));
    Tokenizer* t = (Tokenizer*)0;
    try
        {
        t = Tokenizer.load("tmp/tok_toy5/tokenizer.json");
        }
    catch (TokenizerError e)
        {
        Stdio.printf("toy5: %s\n", e.message().cString());
        failures = failures + 1;
        return;
        }
    // "hello" and " world", as toy 1.
    i32 e1[2] = {259, 264};
    checkC(t, "t5", "hello world", &e1[0], 2);
    // Contractions: 's merges with the byte-level space ' after it.
    i32 e2[3] = {105, 116, 267};
    checkC(t, "t5", "it's", &e2[0], 3);
    // Upper-case 'S is not a contraction: "IT", "'", "S".
    i32 e3[4] = {73, 84, 39, 83};
    checkC(t, "t5", "IT'S", &e3[0], 4);
    pieces(t, "t5p", "IT'S");
    // All seven contractions of one line: "don", "'t", " I", "'ll", " we",
    // "'ve", " I", "'m", " he", "'d". (ĠI is 260 and 259 is "hello" but
    // " he" is Ġ h e: h e merges, so 32 256; l l merges, so "'ll" is ' + 257.)
    i32 e4[22] = {100, 111, 110, 39, 116, 32, 73, 39, 257, 260, 101, 39, 118, 101, 32, 73, 39, 109,
                  32, 256, 39, 100};
    checkC(t, "t5", "don't I'll we've I'm he'd", &e4[0], 22);
    // Digits: " 2026" is one piece, after the space.
    i32 e5[5] = {32, 50, 48, 50, 54};
    checkC(t, "t5", " 2026", &e5[0], 5);
    // A run of spaces before a word: all but the last space, then the last
    // with the word; before "hello" that is ĠĠ (265) and 32 259.
    i32 e6[4] = {120, 32, 32, 257};
    checkC(t, "t5", "x  ll", &e6[0], 4);
    i32 e7[3] = {259, 32, 264};
    checkC(t, "t5", "hello  world", &e7[0], 3);
    pieces(t, "t5p", "hello  world");
    i32 e8[4] = {97, 32, 32, 98};
    checkC(t, "t5", "a  b", &e8[0], 4);
    pieces(t, "t5p", "a  b");
    i32 e9[3] = {32, 32, 259};
    checkC(t, "t5", "  hello", &e9[0], 3);
    // White space at the end stays whole: "x  " is x and ĠĠ (merge 9).
    i32 e10[2] = {120, 265};
    checkC(t, "t5", "x  ", &e10[0], 2);
    i32 e11[2] = {259, 32};
    checkC(t, "t5", "hello ", &e11[0], 2);
    // Non-ASCII letters: café is one piece (c a, ca f, caf Ã© -> 271); naïve
    // is one piece too, and ï (Ã¯) has no merge; " café" is Ġ and 271.
    i32 e12[1] = {271};
    checkC(t, "t5", "café", &e12[0], 1);
    i32 e13[8] = {110, 97, 195, 175, 118, 101, 32, 271};
    checkC(t, "t5", "naïve café", &e13[0], 8);
    // Punctuation: "(", "hello", ")", " 42", "!". "Well", "...", " ok", "!?".
    i32 e14[7] = {40, 259, 41, 32, 52, 50, 33};
    checkC(t, "t5", "(hello) 42!", &e14[0], 7);
    i32 e15[11] = {87, 101, 257, 46, 46, 46, 32, 111, 107, 33, 63};
    checkC(t, "t5", "Well... ok!?", &e15[0], 11);
    pieces(t, "t5p", "Well... ok!?");
    // A tab is white space, but only " " joins the run after it: "a", tab, "b".
    i32 e16[3] = {97, 9, 98};
    checkC(t, "t5", "a\tb", &e16[0], 3);
    // CJK: 一 is two bytes joined by merges to 277; 二 (ä º Į) and 二 are
    // bytes, not in the merges.
    i32 e17[13] = {105, 116, 267, 32, 49, 50, 32, 277, 228, 186, 140, 33, 63};
    checkC(t, "t5", "it's 12 一二!?", &e17[0], 13);
    pieces(t, "t5p", "it's 12 一二!?");
    // Mixed: contractions, a number, punctuation, a run of spaces, accented
    // letters. é is Ã © merged (268) wherever it is, and  à is Ã and byte
    // 160 (not merged).
    i32 e18[32] = {117, 110, 101, 32, 97, 110, 110, 268, 101, 32, 50, 48, 50, 54, 58, 32, 108, 39, 268, 116,
                   268, 32, 32, 195, 160, 32, 80, 97, 114, 105, 115, 33};
    checkC(t, "t5", "une année 2026: l'été  à Paris!", &e18[0], 32);
    pieces(t, "t5p", "une année 2026: l'été  à Paris!");

    // Toy 6: add_prefix_space adds a space before the whole text, which is
    // then split: " hello" is one piece (Ġ then 259).
    Files.createDirectory(String.withCString("tmp/tok_toy6"));
    writeFile("tmp/tok_toy6/tokenizer.json", toyGpt2(true));
    Tokenizer* u = (Tokenizer*)0;
    try
        {
        u = Tokenizer.load("tmp/tok_toy6/tokenizer.json");
        }
    catch (TokenizerError e)
        {
        Stdio.printf("toy6: %s\n", e.message().cString());
        failures = failures + 1;
        return;
        }
    i32 f1[3] = {32, 259, 264};
    checkC(u, "t6", "hello world", &f1[0], 3);
    pieces(u, "t6p", "hello world");
    i32 f2[5] = {32, 97, 32, 32, 98};
    checkC(u, "t6", "a  b", &f2[0], 5);
    i32 f3[3] = {32, 259, 32};
    checkC(u, "t6", "hello ", &f3[0], 3);
    i32 f4[4] = {32, 105, 116, 267};
    checkC(u, "t6", "it's", &f4[0], 4);
    i32 f5[8] = {32, 40, 259, 41, 32, 52, 50, 33};
    checkC(u, "t6", "(hello) 42!", &f5[0], 8);
    pieces(u, "t6p", "(hello) 42!");
    }

// ── Toy 2: characters, byte_fallback, unk, ignore_merges ─────────────────────
//
// No normaliser; Split on " " (Removed); no decoder (tokens joined by spaces).
//
//   <unk> 0  <0xC3> 1  <0xA9> 2  a 3  b 4  c 5  ab 6  abc 7  bc 8  xyz 9
//   x 10  y 11  z 12  <0xE2> 13  xy 14
//   merges: a b -> ab (0), b c -> bc (1), ab c -> abc (2), x y -> xy (3)

void testToy2(void)
    {
    String* json = String.withCString(
        "{\"added_tokens\":[],\"normalizer\":null,"
        "\"pre_tokenizer\":{\"type\":\"Split\",\"pattern\":{\"String\":\" \"},\"behavior\":\"Removed\",\"invert\":false},"
        "\"post_processor\":null,\"decoder\":null,"
        "\"model\":{\"type\":\"BPE\",\"dropout\":null,\"unk_token\":\"<unk>\",\"continuing_subword_prefix\":null,"
        "\"end_of_word_suffix\":null,\"fuse_unk\":false,\"byte_fallback\":true,\"ignore_merges\":true,"
        "\"vocab\":{\"<unk>\":0,\"<0xC3>\":1,\"<0xA9>\":2,\"a\":3,\"b\":4,\"c\":5,\"ab\":6,\"abc\":7,\"bc\":8,"
        "\"xyz\":9,\"x\":10,\"y\":11,\"z\":12,\"<0xE2>\":13,\"xy\":14},"
        "\"merges\":[[\"a\",\"b\"],[\"b\",\"c\"],[\"ab\",\"c\"],[\"x\",\"y\"]]}}");
    Files.createDirectory(String.withCString("tmp/tok_toy2"));
    writeFile("tmp/tok_toy2/tokenizer.json", json);
    Tokenizer* t = (Tokenizer*)0;
    try
        {
        t = Tokenizer.withJSON(json);
        }
    catch (TokenizerError e)
        {
        Stdio.printf("toy2: %s\n", e.message().cString());
        failures = failures + 1;
        return;
        }
    // ignore_merges: a word in the vocabulary is its id.
    i32 e1[1] = {7};
    checkC(t, "t2", "abc", &e1[0], 1);
    // a b at 0 and 3 (rank 0) first, then ab c twice (rank 2).
    i32 e2[2] = {7, 7};
    checkC(t, "t2", "abcabc", &e2[0], 2);
    i32 e3[2] = {8, 3};
    checkC(t, "t2", "bca", &e3[0], 2);
    i32 e4[1] = {9};
    checkC(t, "t2", "xyz", &e4[0], 1);
    i32 e5[3] = {14, 12, 10};
    checkC(t, "t2", "xyzx", &e5[0], 3);
    // é is not in the vocabulary: its bytes C3 A9 are.
    i32 e6[2] = {1, 2};
    checkC(t, "t2", "é", &e6[0], 2);
    // € is E2 82 AC, and <0x82> is missing: the unknown token.
    i32 e7[3] = {3, 0, 4};
    checkC(t, "t2", "a€b", &e7[0], 3);
    // Not fused: one unknown token each.
    i32 e8[2] = {0, 0};
    checkC(t, "t2", "€€", &e8[0], 2);
    // Split on spaces, which are removed.
    i32 e9[3] = {6, 6, 5};
    checkC(t, "t2", "ab ab  c", &e9[0], 3);
    i32 d1[3] = {3, 0, 4};
    checkDecode(t, "t2d", &d1[0], 3, false, String.withCString("a <unk> b"));
    }

// ── Toy 3: subword prefix and suffix, fused unknowns ─────────────────────────
//
// The first symbol of a word has no prefix, the others "##"; the last has the
// suffix "</w>". A merge a + b makes a then b without its prefix.
//
//   <unk> 0  a 1  ##b 2  ##c</w> 3  ab 4  abc</w> 5  a</w> 6  ##b</w> 7
//   ab</w> 8  x 9
//   merges: a ##b -> ab (0), ab ##c</w> -> abc</w> (1), a ##b</w> -> ab</w> (2)

void testToy3(void)
    {
    String* json = String.withCString(
        "{\"added_tokens\":[],\"normalizer\":null,"
        "\"pre_tokenizer\":{\"type\":\"Split\",\"pattern\":{\"String\":\" \"},\"behavior\":\"Removed\",\"invert\":false},"
        "\"post_processor\":null,\"decoder\":null,"
        "\"model\":{\"type\":\"BPE\",\"dropout\":null,\"unk_token\":\"<unk>\",\"continuing_subword_prefix\":\"##\","
        "\"end_of_word_suffix\":\"</w>\",\"fuse_unk\":true,\"byte_fallback\":false,\"ignore_merges\":false,"
        "\"vocab\":{\"<unk>\":0,\"a\":1,\"##b\":2,\"##c</w>\":3,\"ab\":4,\"abc</w>\":5,\"a</w>\":6,\"##b</w>\":7,"
        "\"ab</w>\":8,\"x\":9},"
        "\"merges\":[\"a ##b\",\"ab ##c</w>\",\"a ##b</w>\"]}}");
    Files.createDirectory(String.withCString("tmp/tok_toy3"));
    writeFile("tmp/tok_toy3/tokenizer.json", json);
    Tokenizer* t = (Tokenizer*)0;
    try
        {
        t = Tokenizer.withJSON(json);
        }
    catch (TokenizerError e)
        {
        Stdio.printf("toy3: %s\n", e.message().cString());
        failures = failures + 1;
        return;
        }
    // a ##b ##c</w>: a ##b (0) -> ab, then ab ##c</w> (1).
    i32 e1[1] = {5};
    checkC(t, "t3", "abc", &e1[0], 1);
    // a ##b</w>: merge 2.
    i32 e2[1] = {8};
    checkC(t, "t3", "ab", &e2[0], 1);
    i32 e3[1] = {6};
    checkC(t, "t3", "a", &e3[0], 1);
    // a, then ##q ##q unknown (fused into one), then ##b</w>.
    i32 e4[3] = {1, 0, 7};
    checkC(t, "t3", "aqqb", &e4[0], 3);
    i32 e5[1] = {0};
    checkC(t, "t3", "qq", &e5[0], 1);
    i32 e6[2] = {9, 0};
    checkC(t, "t3", "xq", &e6[0], 2);
    }

// ── Split behaviours on a literal "-" ────────────────────────────────────────
//
// "a--b-c-" is a - - b - c - (the dashes are the matches; invert swaps).

void testBehaviours(void)
    {
    u8* names = "Removed,Isolated,MergedWithPrevious,MergedWithNext,Contiguous";
    Array* list = String.withCString(names).splitOnByte(',');
    for (u32 inv = 0; inv < 2; inv++)
        for (u32 k = 0; k < list.count(); k++)
            {
            String* json = String.withCString("{\"pre_tokenizer\":{\"type\":\"Split\",\"pattern\":{\"String\":\"-\"},\"behavior\":\"");
            json.append((String*)list.get(k));
            json.appendFormat("\",\"invert\":%s},\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}",
                              inv == 1 ? "true" : "false");
            try
                {
                Tokenizer* t = Tokenizer.withJSON(json);
                String* label = String.withCString("split ");
                label.append((String*)list.get(k));
                label.appendCString(inv == 1 ? " invert" : "");
                pieces(t, label.cString(), "a--b-c-");
                }
            catch (TokenizerError e)
                {
                Stdio.printf("split: %s\n", e.message().cString());
                failures = failures + 1;
                }
            }
    }

// ── Files load refuses ───────────────────────────────────────────────────────

void refuse(u8* label, u8* json)
    {
    try
        {
        Tokenizer.withJSON(String.withCString(json));
        Stdio.printf("%s: loaded\n", label);
        failures = failures + 1;
        }
    catch (TokenizerError e)
        {
        Stdio.printf("%s: %s\n", label, e.message().cString());
        }
    }

void testRefusals(void)
    {
    refuse("r1", "not json");
    refuse("r2", "{}");
    refuse("r3", "{\"model\":{\"type\":\"WordPiece\",\"vocab\":{}}}");
    refuse("r4", "{\"model\":{\"type\":\"BPE\",\"vocab\":{\"a\":0},\"merges\":[\"a q\"]}}");
    refuse("r5", "{\"normalizer\":{\"type\":\"Lowercase\"},\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    refuse("r6", "{\"post_processor\":{\"type\":\"TemplateProcessing\","
                 "\"single\":[{\"Sequence\":{\"id\":\"A\",\"type_id\":0}}],"
                 "\"special_tokens\":{\"<s>\":{\"id\":\"<s>\",\"ids\":[1],\"tokens\":[\"<s>\"]}}},"
                 "\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    refuse("r7", "{\"pre_tokenizer\":{\"type\":\"Split\",\"pattern\":{\"Regex\":\"\\\\s+\"},\"behavior\":\"Isolated\"},"
                 "\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    refuse("r8", "{\"model\":{\"type\":\"BPE\",\"dropout\":0.1,\"vocab\":{},\"merges\":[]}}");
    refuse("r9", "{\"decoder\":{\"type\":\"WordPiece\"},\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    refuse("r10", "{\"model\":{\"type\":\"BPE\",\"vocab\":{\"a\":0,},\"merges\":[]}}");
    refuse("r11", "{\"model\":{\"type\":\"BPE\",\"vocab\":{\"a\":0},\"merges\":[\"aa\"]}}");
    refuse("r12", "{\"model\":{\"type\":\"BPE\",\"vocab\":{\"a\\ud800\":0},\"merges\":[]}}");
    refuse("r13", "{\"pre_tokenizer\":{\"type\":\"Sequence\",\"pretokenizers\":[{\"type\":\"ByteLevel\",\"use_regex\":false},"
                  "{\"type\":\"Split\",\"pattern\":{\"String\":\"x\"},\"behavior\":\"Isolated\"}]},"
                  "\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    refuse("r14", "{\"model\":{\"type\":\"BPE\",\"unk_token\":\"<unk>\",\"vocab\":{},\"merges\":[]}} x");
    refuse("r16", "{\"post_processor\":{\"type\":\"TemplateProcessing\","
                  "\"single\":[{\"SpecialToken\":{\"id\":\"<s>\",\"type_id\":0}},{\"Sequence\":{\"id\":\"A\",\"type_id\":0}}],"
                  "\"special_tokens\":{}},"
                  "\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    refuse("r17", "{\"post_processor\":{\"type\":\"TemplateProcessing\","
                  "\"single\":[{\"Sequence\":{\"id\":\"B\",\"type_id\":0}}],\"special_tokens\":{}},"
                  "\"model\":{\"type\":\"BPE\",\"vocab\":{},\"merges\":[]}}");
    try
        {
        Tokenizer.load("tmp/tok_missing/tokenizer.json");
        Stdio.printf("r15: loaded\n");
        failures = failures + 1;
        }
    catch (TokenizerError e)
        {
        Stdio.printf("r15: %s\n", e.message().cString());
        }
    }

i32 main(void)
    {
    testToy1();
    testToy5();
    testToy2();
    testToy3();
    testBehaviours();
    testRefusals();
    Stdio.printf("failures %u\n", failures);
    return 0;
    }
