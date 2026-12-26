#!/usr/bin/env python3
# extract_blake2b.py — blake2b-kat.json from the BLAKE2 authors' blake2-kat.json
# (https://github.com/BLAKE2/BLAKE2, testvectors/, CC0 1.0): the blake2b entries.
#   python3 extract_blake2b.py blake2-kat.json > blake2b-kat.json
import json, sys
COMMIT = "ed1974ea83433eba7b2d95c5dcd9ac33cb847913"
d = json.load(open(sys.argv[1]))
b = [{"in": x["in"], "key": x["key"], "out": x["out"]} for x in d if x["hash"] == "blake2b"]
json.dump({"source": "BLAKE2/BLAKE2 testvectors/blake2-kat.json, blake2b entries, commit " + COMMIT + " (CC0 1.0)",
           "tests": b}, sys.stdout, indent=0)
