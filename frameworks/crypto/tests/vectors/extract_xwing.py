#!/usr/bin/env python3
# extract_xwing.py — xwing-draft-10.json from the three Appendix C test
# vectors of draft-connolly-cfrg-xwing-kem-10 (March 2026), the IETF X-Wing
# hybrid KEM draft (ML-KEM-768 + X25519).
#
#   python3 extract_xwing.py draft-connolly-cfrg-xwing-kem-10.txt > xwing-draft-10.json
#
# The text is fetched from https://www.ietf.org/archive/id/draft-connolly-cfrg-xwing-kem-10.txt.
# Page headers and footers are dropped; the fields (seed, sk, pk, eseed, ct,
# ss) are joined into lower-case hex strings.
import json, re, sys

text = open(sys.argv[1]).read()
start = text.rindex("Appendix C.")
text = text[start:text.index("Appendix D.", start)]
fields = ("seed", "sk", "pk", "eseed", "ct", "ss")
tests = []
cur = None
field = None
for raw in text.splitlines():
    if "\f" in raw or "Connolly, et al." in raw or "Internet-Draft" in raw or "[Page " in raw:
        continue
    line = raw.strip()
    if not line:
        continue
    m = re.match(r"^(seed|sk|pk|eseed|ct|ss)(?:\s+([0-9a-fA-F]+))?\s*$", line)
    if m:
        if m.group(1) == "seed":
            cur = {}
            tests.append(cur)
        field = m.group(1)
        if cur is None:
            continue
        cur[field] = m.group(2).lower() if m.group(2) else ""
        continue
    if field and re.fullmatch(r"[0-9a-fA-F]+", line):
        cur[field] += line.lower()
for t in tests:
    assert len(t["seed"]) == 64 and len(t["pk"]) == 2432 and len(t["eseed"]) == 128
    assert len(t["ct"]) == 2240 and len(t["ss"]) == 64, t["ss"]
json.dump({"source": "draft-connolly-cfrg-xwing-kem-10, Appendix C", "numberOfTests": len(tests), "tests": tests}, sys.stdout, indent=1)
sys.stdout.write("\n")
