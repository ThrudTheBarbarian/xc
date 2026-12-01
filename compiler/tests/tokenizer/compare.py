#!/usr/bin/env python3
"""compare.py -- Tokenizer.xc against the Hugging Face tokenizers package.

    compare.py TOKENIZER_JSON TOKRUN [--repeats N] [--files DIR ...] [--seed S]

Not run by the test suite: it needs the tokenizers package (pip install
tokenizers) and a real tokenizer.json, such as a Qwen 3.5 or later model's.
TOKRUN is tests/tokenizer/tokrun.xc, compiled.

It builds a corpus (English, code, numbers, contractions, CJK, Arabic, Hindi,
emoji, combining characters, white space and line breaks, every added token
in context, seeded random Unicode, and the text files under each --files
directory), runs TOKRUN on it, and checks for each text that

  - the ids are the package's encode(text).ids;
  - decode(ids) and decode(ids, true) are the package's
    decode(ids, skip_special_tokens=False / True);
  - decode(encode(text)) == text wherever the package's does.

It prints the counts for each kind of text and exits 1 on any difference.
"""
import argparse, os, random, struct, subprocess, sys, tempfile, time


def corpus(tok, seed, file_dirs, all_cps=False):
    """(kind, text) pairs."""
    out = []

    def add(kind, texts):
        for t in texts:
            out.append((kind, t))

    add("english", [
        "Hello, world!",
        "The quick brown fox jumps over the lazy dog.",
        "It was the best of times, it was the worst of times, it was the age of wisdom.",
        "Tokenizers split text into pieces; BPE then merges bytes by rank.",
        "A sentence with    several   spaces and a trailing space ",
        "UPPER CASE, lower case, MiXeD CaSe and Title Case Words.",
        "e-mail: someone@example.com, web: https://example.org/path?q=1&r=2#frag",
        "Quotes: \"double\", 'single', `back`, “curly”, ‘curly’.",
        "Punctuation!!! ??? ... --- *** ### $$$ %%% ^^^ &&& ((())) [[[]]] {{{}}}",
        "naïve café résumé coöperate façade jalapeño Zürich Øresund Ærø",
    ])
    add("code", [
        "def f(x):\n\treturn x * 2\n",
        "int main(void)\n{\n    printf(\"%d\\n\", 42);\n    return 0;\n}\n",
        "\tif (a && b) {\n\t\tfoo(bar[i], baz->qux);\n\t}\n",
        "for i in range(10):\n    if i % 2 == 0:\n        print(i)\n    else:\n        continue\n",
        "const x = {a: 1, b: [2, 3], c: \"four\"};  // comment\n/* block */",
        "#include <stdio.h>\n#define MAX(a,b) ((a)>(b)?(a):(b))\n",
        "    \t  mixed\t \tindent\n\t    here",
        "SELECT name, COUNT(*) FROM users WHERE age >= 18 GROUP BY name;",
        "x+=1;y-=2;z*=3;w/=4;v%=5;u<<=6;t>>=7;s&=8;r|=9;q^=10;",
        "fn main() -> Result<(), Box<dyn Error>> { Ok(()) }",
    ])
    add("numbers", [
        "0", "7", "42", "12345", "1234567890", "3.14159", "-273.15", "1,000,000",
        "1e-10", "0x1F", "0b1010", "2026-12-01", "12:34:56", "+44 20 7946 0958",
        "٠١٢٣ ०१२ ²³½ Ⅷ ①",
        "version 0.23.3 build 4567",
    ])
    add("contractions", [
        "I'm here, you're there, he's gone, we've won, they'll come, I'd go, don't.",
        "I'M HERE, YOU'RE THERE, HE'S GONE, WE'VE WON, THEY'LL COME, I'D GO, DON'T.",
        "You'Re, We'Ve, They'Ll, it'S, it'D, I'M",
        "'s 't 're 've 'm 'll 'd", "'S'T'RE'VE'M'LL'D", "'ſ ſ's 'x 'll's",
        "rock 'n' roll, 'tis, o'clock, y'all, ma'am", "''s'''t", "'", "'r", "'l",
    ])
    add("scripts", [
        "今天天气很好，我们去公园吧。",
        "日本語の文章とカタカナ、ひらがな。",
        "한국어 문장입니다.",
        "مرحبا بالعالم، كيف حالك؟",
        "नमस्ते दुनिया। यह हिन्दी है।",
        "Здравствуй, мир! Γειά σου κόσμε.",
        "שלום עולם สวัสดีชาวโลก",
        "mixed English 中文 العربية हिंदी text",
    ])
    add("emoji", [
        "\U0001F600\U0001F601\U0001F602", "family \U0001F468‍\U0001F469‍\U0001F467‍\U0001F466 here",
        "flags \U0001F1EC\U0001F1E7\U0001F1EF\U0001F1F5", "thumbs \U0001F44D\U0001F3FD \U0001F44D\U0001F3FF",
        "keycap 1️⃣ #️⃣", "heart ❤️ and ❤", "\U0001F3F3️‍\U0001F308",
        "\U0001F9D1‍\U0001F4BB coding", "text\U0001F525\U0001F525\U0001F525text",
    ])
    add("combining", [
        "é", "É", "å", "Å", "ö", "über", "ñ", "ç",
        "ẛ̣", "ậ", "ậ", "q̣̇", "각",
        "가", "각", "Å", "Ω", "Å", "̈́", "क़",
        "Việt Nam", "café naïve résumé",
        "́ leading mark", "x́̂̃̄̅̆",
        "क़", "ୋ", "ෝ",
    ])
    add("whitespace", [
        " ", "  ", "\n", "\n\n", "\r\n", "\r\n\r\n", "\t", " \t ", " leading", "trailing ",
        "  both  ", "line1\nline2", "line1\r\nline2\r\n", "a \n b", "a  \n\n  b", "\n  indented",
        "end\n", "end \n", "end\n ", "x　y", "x y", "x y", "x   y",
        "    ", "\t\t\tx", "a\r\rb", "a\n\r\nb", "  \n", " \r\n ", "word  ", "word\t",
    ])
    added = [t["content"] for t in tok_added(tok)]
    ctx = []
    for a in added:
        ctx += [a, "x" + a + "y", " " + a + " ", "\n" + a + "\n", a + a, "<" + a + ">",
                a[:-1], a[1:], "Hello " + a + "world", a + "é"]
    ctx += ["<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n<|im_start|>user\nHi!<|im_end|>\n"
            "<|im_start|>assistant\n<think>\nLet me think.\n</think>\n\nHello!<|im_end|>",
            "<tool_call>\n{\"name\": \"f\", \"arguments\": {}}\n</tool_call>",
            "<|fim_prefix|>def f():<|fim_suffix|>\n<|fim_middle|>", "<|im_end|><|im_start|><|endoftext|>"]
    add("added", ctx)

    rng = random.Random(seed)
    pool_all = [c for c in range(0x110000) if not (0xD800 <= c < 0xE000)]
    special = (list(" \t\n\r\x0b\x0c\x85\xa0 　'sStTrReEvVmMlLdDſß")
               + list("aZ09٠²Ⅷ!?.,;-_̣́̀कि一あ")
               + ["\U0001F600", "‍", "️", "ᄀ", "ᅡ", "ᆨ", "가", "é"]
               + added)
    rand = []
    for _ in range(3000):
        n = rng.randint(1, 24)
        rand.append("".join(chr(rng.choice(pool_all)) for _ in range(n)))
    for _ in range(3000):
        n = rng.randint(1, 24)
        rand.append("".join(rng.choice(special) if rng.random() < 0.85 else chr(rng.choice(pool_all))
                            for _ in range(n)))
    for _ in range(1000):
        n = rng.randint(1, 200)
        rand.append("".join(chr(rng.randint(0, 0x2FF)) if rng.random() < 0.7 else chr(rng.choice(pool_all))
                            for _ in range(n)))
    add("random", rand)

    # NFC: characters that decompose or compose, and marks, in short runs.
    import unicodedata
    firsts, seconds = set(), set()
    for c in pool_all:
        d = unicodedata.decomposition(chr(c))
        if unicodedata.combining(chr(c)):
            seconds.add(c)
        if d and not d.startswith("<"):
            p = [int(x, 16) for x in d.split()]
            firsts.add(c)
            firsts.add(p[0])
            if len(p) == 2:
                seconds.add(p[1])
    firsts |= {0x1100, 0x1112, 0xAC00, 0xAC01, 0xD7A3, 0x41, 0x61}
    seconds |= {0x1161, 0x1175, 0x11A7, 0x11A8, 0x11C2, 0x11C3}
    fl, sl = sorted(firsts), sorted(seconds)
    nfc = []
    for _ in range(5000):
        n = rng.randint(1, 8)
        nfc.append("".join(chr(rng.choice(sl if rng.random() < 0.6 else fl)) for _ in range(n)))
    add("nfc", nfc)

    add("long", ["a" * 5000, " " * 3000, "=" * 4000, "\n" * 2000, "ab" * 3000, "\u4e00" * 2000,
                 "x " * 3000, "\t" * 1000 + "x", "1" * 3000, "\U0001F600" * 500, "e\u0301" * 1000,
                 "\u00e9" * 1500, " \n" * 1500, "-" * 999 + ">"])

    if all_cps:
        add("code-points", [chr(c) for c in pool_all])
        add("a+code-point", ["a" + chr(c) + "a" for c in pool_all])
        add("space+code-point", [" " + chr(c) + "\u0301" for c in pool_all])

    files = []
    for d in file_dirs:
        for root, _, names in os.walk(d):
            for nm in sorted(names):
                if nm.endswith((".md", ".mdx", ".xc", ".txt", ".py", ".c", ".h", ".m")):
                    try:
                        files.append(open(os.path.join(root, nm), encoding="utf-8").read())
                    except (UnicodeDecodeError, OSError):
                        pass
    add("files", files)
    return out


def tok_added(tok):
    import json
    return json.loads(tok.to_str())["added_tokens"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tokenizer")
    ap.add_argument("tokrun")
    ap.add_argument("--repeats", type=int, default=1)
    ap.add_argument("--files", action="append", default=[])
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--all-code-points", action="store_true",
                    help="also every code point alone, and after 'a' and a space")
    ap.add_argument("--save", help="keep corpus.bin and out.bin in this directory (for runs on other hosts)")
    a = ap.parse_args()

    from tokenizers import Tokenizer
    t0 = time.time()
    tok = Tokenizer.from_file(a.tokenizer)
    print("tokenizers load %.3f s" % (time.time() - t0))
    items = corpus(tok, a.seed, a.files, a.all_code_points)

    with tempfile.TemporaryDirectory() as tmp:
        cpath = os.path.join(tmp, "corpus.bin")
        opath = os.path.join(tmp, "out.bin")
        with open(cpath, "wb") as f:
            for _, t in items:
                b = t.encode("utf-8")
                f.write(struct.pack("<I", len(b)) + b)
        r = subprocess.run([a.tokrun, a.tokenizer, cpath, opath, str(a.repeats)],
                           capture_output=True, text=True)
        sys.stdout.write(r.stdout)
        if r.returncode != 0:
            sys.stdout.write(r.stderr)
            sys.exit("tokrun failed")
        data = open(opath, "rb").read()
        if a.save:
            import shutil
            os.makedirs(a.save, exist_ok=True)
            shutil.copy(cpath, a.save)
            shutil.copy(opath, a.save)

    texts = [t for _, t in items]
    t0 = time.time()
    hf = tok.encode_batch(texts) if False else [tok.encode(t) for t in texts]
    el = time.time() - t0
    nbytes = sum(len(t.encode("utf-8")) for t in texts)
    print("tokenizers encode (one thread, one at a time) %.3f s: %.2f MB/s" % (el, nbytes / 1e6 / el))

    at = 0

    def u32():
        nonlocal at
        v = struct.unpack_from("<I", data, at)[0]
        at += 4
        return v

    def sbytes():
        nonlocal at
        n = u32()
        b = data[at:at + n]
        at += n
        return b.decode("utf-8")

    stats = {}
    bad = 0
    for (kind, text), enc in zip(items, hf):
        n = u32()
        ids = list(struct.unpack_from("<%di" % n, data, at))
        at += 4 * n
        d0 = sbytes()
        d1 = sbytes()
        s = stats.setdefault(kind, [0, 0, 0, 0, 0, 0])
        s[0] += 1
        want = enc.ids
        ok_ids = ids == want
        ok_dec = d0 == tok.decode(want, skip_special_tokens=False) and d1 == tok.decode(want, skip_special_tokens=True)
        hf_rt = tok.decode(want, skip_special_tokens=False) == text
        s[1] += ok_ids
        s[2] += ok_dec
        s[3] += hf_rt
        s[4] += hf_rt and d0 == text
        if not (ok_ids and ok_dec):
            bad += 1
            if bad <= 10:
                print("DIFF", kind, repr(text)[:200])
                print("  xc ", ids[:40])
                print("  hf ", want[:40])
                if not ok_dec:
                    print("  dec", repr(d0)[:100], repr(tok.decode(want, skip_special_tokens=False))[:100])
    print("%-14s %7s %7s %7s %9s %9s" % ("kind", "texts", "ids=", "decode=", "hf-rtrip", "xc-rtrip"))
    tot = [0] * 6
    for k, s in stats.items():
        print("%-14s %7d %7d %7d %9d %9d" % (k, s[0], s[1], s[2], s[3], s[4]))
        tot = [x + y for x, y in zip(tot, s)]
    print("%-14s %7d %7d %7d %9d %9d" % ("total", tot[0], tot[1], tot[2], tot[3], tot[4]))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
