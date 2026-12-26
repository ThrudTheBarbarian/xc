#!/usr/bin/env python3
# gen_argon2.py — argon2.json: the RFC 9106 §5 vectors (secret and associated
# data included), then cases generated with the `argon2` tool of the Argon2
# reference implementation (https://github.com/P-H-C/phc-winner-argon2,
# CC0 1.0 or Apache 2.0), version 0x13. The generated cases cover tags
# longer than 64 bytes, memory sizes that are not a multiple of 4 * lanes,
# one to eight lanes, and all three types.
#   python3 gen_argon2.py > argon2.json
import json, subprocess, sys
RFC = [("d", "512b391b6f1162975371d30919734294f868e3be3984f3c1a13a4db9fabe4acb"),
       ("i", "c814d9d1dc7f37aa13f0d77f2494bda1c8de6b016dd388d29952a4c4672b6ce8"),
       ("id", "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659")]
CASES = [  # type, password, salt, t, m (KiB), p, tag length
    ("id", "password", "somesalt", 1, 8, 1, 32), ("id", "password", "somesalt", 2, 65, 3, 32),
    ("id", "password", "somesalt", 3, 256, 4, 16), ("id", "password", "somesalt", 1, 64, 1, 64),
    ("id", "password", "somesalt", 1, 64, 1, 65), ("id", "password", "somesalt", 2, 64, 2, 128),
    ("id", "password", "somesalt", 1, 32, 1, 4), ("id", "p", "saltsalt", 2, 32, 1, 32),
    ("id", "x" * 100, "diffsaltdiffsalt", 4, 96, 2, 40),
    ("id", "correct horse battery staple", "0123456789abcdef0123", 1, 1024, 8, 32),
    ("i", "password", "somesalt", 2, 256, 1, 32), ("i", "password", "somesalt", 3, 48, 3, 72),
    ("d", "password", "somesalt", 2, 256, 1, 32), ("d", "password", "somesalt", 1, 72, 2, 24),
]
tests = [{"type": "argon2" + t, "password": "01" * 32, "salt": "02" * 16, "secret": "03" * 8, "ad": "04" * 12,
          "t": 3, "m": 32, "p": 4, "tag": tag} for t, tag in RFC]
for ty, pw, salt, t, m, p, n in CASES:
    tag = subprocess.run(["argon2", salt, "-" + ty, "-t", str(t), "-k", str(m), "-p", str(p), "-l", str(n), "-r"],
                         input=pw.encode(), capture_output=True, check=True).stdout.decode().strip()
    tests.append({"type": "argon2" + ty, "password": pw.encode().hex(), "salt": salt.encode().hex(),
                  "t": t, "m": m, "p": p, "tag": tag})
json.dump({"source": "RFC 9106 section 5, then the Argon2 reference implementation's argon2 tool (version 0x13)",
           "tests": tests}, sys.stdout, indent=1)
