#!/usr/bin/env python3
# extract_acvp_mlkem.py — acvp-mlkem.json from NIST's ACVP ML-KEM FIPS 203
# vectors (ML-KEM-keyGen-FIPS203 and ML-KEM-encapDecap-FIPS203 at commit
# 3adf0837732eab0f801b387692b2db2166687208 of
# https://github.com/usnistgov/ACVP-Server, a US Government work, public
# domain): every ML-KEM-768 test group's cases, with prompt and expected
# result joined by tcId.
#
#   python3 extract_acvp_mlkem.py DIR > acvp-mlkem.json
#
# DIR holds ML-KEM-keyGen-FIPS203.{prompt,expectedResults}.json and
# ML-KEM-encapDecap-FIPS203.{prompt,expectedResults}.json as fetched from
# gen-val/json-files/<group>/ of the commit above.
import json, os, sys
d = sys.argv[1]
out = {"source": "NIST ACVP ML-KEM-keyGen-FIPS203 and ML-KEM-encapDecap-FIPS203, parameterSet ML-KEM-768",
       "keyGen": [], "encapsulation": [], "decapsulation": [],
       "decapsulationKeyCheck": [], "encapsulationKeyCheck": []}
for mode, name in (("keyGen", "ML-KEM-keyGen-FIPS203"), ("encapDecap", "ML-KEM-encapDecap-FIPS203")):
    p = json.load(open(os.path.join(d, name + ".prompt.json")))
    e = json.load(open(os.path.join(d, name + ".expectedResults.json")))
    exp = {t["tcId"]: t for g in e["testGroups"] for t in g["tests"]}
    for g in p["testGroups"]:
        if g.get("parameterSet") != "ML-KEM-768":
            continue
        fn = g.get("function", "keyGen")
        key = {"keyGen": "keyGen", "encapsulation": "encapsulation", "decapsulation": "decapsulation",
               "decapsulationKeyCheck": "decapsulationKeyCheck",
               "encapsulationKeyCheck": "encapsulationKeyCheck"}[fn]
        for t in g["tests"]:
            r = exp[t["tcId"]]
            row = {"tcId": t["tcId"]}
            for k in ("d", "z", "ek", "dk", "m", "c", "k"):
                if k in t:
                    row[k] = t[k]
                if k in r:
                    row[k] = r[k]
            if "testPassed" in r:
                row["valid"] = 1 if r["testPassed"] else 0
            out[key].append(row)
out["numberOfTests"] = sum(len(out[k]) for k in ("keyGen", "encapsulation", "decapsulation", "decapsulationKeyCheck", "encapsulationKeyCheck"))
json.dump(out, sys.stdout, indent=0)
sys.stdout.write("\n")
