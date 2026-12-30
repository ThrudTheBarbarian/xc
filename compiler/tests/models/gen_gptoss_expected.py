# gen_gptoss_expected.py -- writes gptoss_tokenizer.expected: the token ids
# and decodings the Hugging Face tokenizers package gives for the texts
# gptoss_tokenizer.xc encodes (gen_expected.py is for the qwen35 decode test).
#
#   python3 gen_gptoss_expected.py <model directory> > gptoss_tokenizer.expected
#
# Reads the texts from gptoss_tokenizer.xc beside this script. Needs the
# tokenizers package (a scratch virtual environment is enough).
import os, re, sys
from tokenizers import Tokenizer

here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "gptoss_tokenizer.xc"), encoding="utf-8").read()
texts = {}
for m in re.finditer(r'^    texts\[(\d+)\] = "(.*)";$', src, re.M):
    texts[int(m.group(1))] = m.group(2)

def unescape(s):
    out = []
    i = 0
    while i < len(s):
        c = s[i]
        if c != "\\":
            out.append(c)
            i += 1
            continue
        d = s[i + 1]
        if d == "n": out.append("\n"); i += 2
        elif d == "r": out.append("\r"); i += 2
        elif d == "t": out.append("\t"); i += 2
        elif d == "\\": out.append("\\"); i += 2
        elif d == '"': out.append('"'); i += 2
        elif d == "u":
            out.append(chr(int(s[i + 2:i + 6], 16)))
            i += 6
        else:
            raise ValueError("escape " + d)
    return "".join(out)

def show(t):
    out = ['"']
    for ch in t:
        c = ord(ch)
        if 32 <= c < 127 and ch not in '"\\':
            out.append(ch)
        else:
            out.append("\\u{%x}" % c)
    out.append('"')
    return "".join(out)

tok = Tokenizer.from_file(os.path.join(sys.argv[1], "tokenizer.json"))
for k in sorted(texts):
    s = unescape(texts[k])
    ids = tok.encode(s).ids
    print("ids %d: %s" % (k + 1, " ".join(map(str, ids))))
    print("dec %d: %s" % (k + 1, show(tok.decode(ids))))
