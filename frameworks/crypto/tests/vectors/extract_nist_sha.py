#!/usr/bin/env python3
# extract_nist_sha.py — nist-sha.json from NIST's CAVP byte-oriented SHA test
# vectors (shabytetestvectors.zip, the Secure Hash Standard Validation System,
# https://csrc.nist.gov/projects/cryptographic-algorithm-validation-program;
# a US Government work, public domain): every ShortMsg vector and the first
# four LongMsg vectors of SHA-1, SHA-256 and SHA-512.
#   python3 extract_nist_sha.py shabytetestvectors > nist-sha.json
import json, os, sys
d = sys.argv[1]
out = {}
for alg in ("SHA1", "SHA256", "SHA512"):
    tests = []
    for kind, limit in (("ShortMsg", None), ("LongMsg", 4)):
        n = 0
        cur = {}
        for line in open(os.path.join(d, alg + kind + ".rsp")):
            line = line.strip()
            if " = " not in line:
                continue
            k, v = line.split(" = ", 1)
            cur[k] = v
            if k == "MD":
                bits = int(cur["Len"])
                tests.append({"msg": cur["Msg"][:bits // 4] if bits else "", "md": v})
                cur = {}
                n += 1
                if limit and n >= limit:
                    break
    out[alg.lower()] = tests
json.dump({"source": "NIST CAVP shabytetestvectors (SHAVS): ShortMsg, first four LongMsg", **out}, sys.stdout, indent=0)
