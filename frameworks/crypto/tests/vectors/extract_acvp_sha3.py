#!/usr/bin/env python3
# extract_acvp_sha3.py — acvp-sha3.json from NIST's ACVP FIPS 202 vectors
# (SHA3-256-2.0, SHA3-512-2.0, SHAKE-128-FIPS202 and SHAKE-256-FIPS202 at
# commit 3adf0837732eab0f801b387692b2db2166687208 of
# https://github.com/usnistgov/ACVP-Server, a US Government work, public
# domain): the AFT tests with byte-aligned message and output lengths, every
# message up to 1024 bytes and the first six longer ones of each hash, with
# prompt and expected result joined by tcId.
#
#   python3 extract_acvp_sha3.py DIR > acvp-sha3.json
#
# DIR holds SHA3-256-2.0.{prompt,expectedResults}.json, SHA3-512-2.0.*,
# SHAKE-128-FIPS202.* and SHAKE-256-FIPS202.* as fetched from
# gen-val/json-files/<group>/ of the commit above.
import json, os, sys
d = sys.argv[1]
out = {"source": "NIST ACVP SHA3-256-2.0, SHA3-512-2.0, SHAKE-128-FIPS202, SHAKE-256-FIPS202 (AFT, byte-aligned; messages up to 1024 bytes and the first six longer)"}
total = 0
for field, name in (("sha3_256", "SHA3-256-2.0"), ("sha3_512", "SHA3-512-2.0"),
                    ("shake128", "SHAKE-128-FIPS202"), ("shake256", "SHAKE-256-FIPS202")):
    p = json.load(open(os.path.join(d, name + ".prompt.json")))
    e = json.load(open(os.path.join(d, name + ".expectedResults.json")))
    exp = {t["tcId"]: t["md"] for g in e["testGroups"] for t in g["tests"] if "md" in t}
    rows = []
    long = 0
    for g in p["testGroups"]:
        if g.get("testType") != "AFT":
            continue
        for t in g["tests"]:
            ol = t.get("outLen", 0)
            if t["len"] % 8 or ol % 8:
                continue
            if t["len"] > 8192:
                if long >= 6:
                    continue
                long += 1
            assert len(t["msg"]) * 4 == t["len"], t["tcId"]
            row = {"msg": t["msg"], "md": exp[t["tcId"]]}
            if "outLen" in t:
                row["outLen"] = ol // 8
            rows.append(row)
    out[field] = rows
    total += len(rows)
out["numberOfTests"] = total
json.dump(out, sys.stdout, indent=0)
sys.stdout.write("\n")
