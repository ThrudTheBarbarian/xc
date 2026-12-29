#!/usr/bin/env python3
"""toy_check.py -- the tokenizer_bpe fixture's cases, checked with the
Hugging Face tokenizers package.

    toy_check.py FIXTURE_OUTPUT TMP_DIR

FIXTURE_OUTPUT is what tests/fixtures/tokenizer_bpe.xc printed, and TMP_DIR
the tmp/ directory it ran in (it writes the toy tokenizer.json files there).
Every "tN" line's ids and decoded text, every pieces line and every decode
line are recomputed with the package; the script prints each difference and
exits 1 if there is one. Not run by the test suite (it needs the package).
"""
import json, os, re, sys
from tokenizers import Tokenizer


def unshow(s):
    return re.sub(r"\\u\{([0-9a-f]+)\}", lambda m: chr(int(m.group(1), 16)), s)


def main():
    out, tmp = sys.argv[1], sys.argv[2]
    toks = {}
    for k in (1, 2, 3, 4, 5, 6):
        toks[k] = Tokenizer.from_file(os.path.join(tmp, "tok_toy%d" % k, "tokenizer.json"))
    special = Tokenizer.from_file(os.path.join(tmp, "tok_toy1", "tokenizer.json"))
    special.encode_special_tokens = True
    which = {"t1": toks[1], "t1s": special, "t2": toks[2], "t3": toks[3], "t4": toks[4],
             "t5": toks[5], "t6": toks[6]}
    enc_re = re.compile(r'^(t1|t1s|t2|t3|t4|t5|t6) "(.*)" ->([ 0-9]*) \| "(.*)"$')
    piece_re = re.compile(r'^(t1p|t4p|t5p|t6p|split [A-Za-z ]+) "(.*)" ->(.*)$')
    decodes = [([278, 259, 282, 279], False), ([278, 259, 282, 279], True), ([280], False),
               ([195], False), ([195, 169], False), ([9999, 259], False), ([3, 0, 4], False)]
    decode_toks = [1, 1, 1, 1, 1, 1, 2]
    bad = checked = 0
    di = 0
    for line in open(out, encoding="utf-8"):
        line = line.rstrip("\n")
        m = enc_re.match(line)
        if m:
            t = which[m.group(1)]
            text = unshow(m.group(2))
            ids = [int(x) for x in m.group(3).split()]
            want = t.encode(text).ids
            dec = t.decode(want, skip_special_tokens=False)
            checked += 1
            if ids != want or unshow(m.group(4)) != dec:
                bad += 1
                print("DIFF", line, "| package:", want, repr(dec))
            continue
        m = piece_re.match(line)
        if m:
            label, text = m.group(1), unshow(m.group(2))
            got = [unshow(p) for p in re.findall(r'"((?:[^"\\]|\\u\{[0-9a-f]+\})*)"', m.group(3))]
            if label.startswith("split"):
                parts = label.split()
                pre = {"type": "Split", "pattern": {"String": "-"}, "behavior": parts[1],
                       "invert": len(parts) > 2}
                t = Tokenizer.from_str(json.dumps({"pre_tokenizer": pre, "model": {"type": "BPE", "vocab": {},
                                                                                      "merges": []}}))
            else:
                t = {"t1p": toks[1], "t4p": toks[4], "t5p": toks[5], "t6p": toks[6]}[label]
            want = [p for p, _ in t.pre_tokenizer.pre_tokenize_str(t.normalizer.normalize_str(text)
                                                                      if t.normalizer else text)]
            checked += 1
            if got != want:
                bad += 1
                print("DIFF", line, "| package:", want)
            continue
        if line.startswith(("t1d ", "t2d ")):
            ids, skip = decodes[di]
            t = toks[decode_toks[di]]
            di += 1
            got = unshow(line[5:-1])
            want = t.decode(ids, skip_special_tokens=skip)
            checked += 1
            if got != want:
                bad += 1
                print("DIFF", line, "| package:", repr(want))
            continue
        if line.startswith("t1q normalize"):
            got = unshow(line[len('t1q normalize "'):-1])
            want = toks[1].normalizer.normalize_str("e\u0301 \u212b \u1100\u1161\u11a8 a\u0323\u0302")
            checked += 1
            if got != want:
                bad += 1
                print("DIFF", line, "| package:", repr(want))
    t = toks[1]
    for content in ("<|s|>", "<x>", "caf\u00e9", "[L]", "[R]", "tok", "<|s|>x"):
        print("added %r id %d" % (content, t.token_to_id(content)))
    print("vocab size with added tokens %d" % t.get_vocab_size(with_added_tokens=True))
    print("checked %d, differ %d" % (checked, bad))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
