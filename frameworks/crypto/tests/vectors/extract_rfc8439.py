# extract_rfc8439.py — RFC 8439 Appendix A's test vectors as JSON.
#
#     python3 extract_rfc8439.py rfc8439.txt > rfc8439-appendix-a.json
#
# One object per test: {"section": "A.1", "number": 1, <field>: ...}. Hex dumps
# (with or without offsets) become lower-case hex strings; "Name = N" lines
# become integers. A.5 is one test, number 1.
import json, re, sys

text = open(sys.argv[1]).read()
text = text[text.index("\nAppendix A.  Additional Test Vectors\n"):]
text = text[:text.index("\nAppendix B.")]
dump = re.compile(r'^\s*[0-9]{3}  ((?:[0-9a-f]{2} ){0,15}[0-9a-f]{2})(?:  |$)')
bare = re.compile(r'^\s*((?:[0-9A-Fa-f]{2} )*[0-9A-Fa-f]{2})\s*$')
state = re.compile(r'^\s+[0-9a-f]{8}(  [0-9a-f]{8}){3}$')
tests, cur, field, section = [], None, None, None
for raw in text.splitlines():
    line = raw.rstrip()
    if not line.strip() or line.startswith("Nir & Langley") or line.startswith("RFC 8439 ") or "\f" in line:
        continue
    m = re.match(r'^(A\.\d)\.\s', line)
    if m:
        section = m.group(1); field = None
        cur = None
        if section == "A.5":
            cur = {"section": section, "number": 1}; tests.append(cur)
        continue
    m = re.match(r'^\s*Test Vector #(\d+):', line)
    if m:
        cur = {"section": section, "number": int(m.group(1))}; tests.append(cur); field = None; continue
    if cur is None:
        continue
    m = dump.match(line) or (bare.match(line) if field else None)
    if m and field:
        cur[field] = cur.get(field, "") + m.group(1).replace(" ", "").lower(); continue
    m = re.match(r'^\s*([A-Za-z][A-Za-z0-9 \-]*?)\s*=\s*([0-9]+)\s*$', line)
    if m:
        cur[m.group(1)] = int(m.group(2)); field = None; continue
    m = re.match(r'^\s*([A-Za-z][A-Za-z0-9 \-()]*?):*\s*$', line)
    if m and len(m.group(1)) < 40 and not state.match(line):
        field = m.group(1); continue
    if state.match(line) or line.strip().startswith("="):
        continue
    field = None
json.dump(tests, sys.stdout, indent=1)
sys.stdout.write("\n")
