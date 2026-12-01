#!/bin/bash
# c-volatile.sh — a C volatile access stays exactly as written (#901). The C
# reader read `load volatile` and `store volatile` as plain accesses, so a
# loop over a volatile array was vectorised into 16-byte accesses. Builds
# tests/c/volatile_access.c at -O3 for this host and checks, in each
# function's code, the 32-bit (8-bit for byte_stores) memory accesses:
#   vec_loop     no vector access (vectorise)
#   two_reads    two reads of one volatile (load CSE)
#   two_stores   both stores (dead store)
#   byte_stores  two byte stores (store merging)
#   unused_read  the read whose value is unused (dead code)
#   local        a volatile local's two stores and two reads (mem2reg)
# and runs it: spin() waits on a flag a signal handler sets, which ends only
# if the flag is read every trip (LICM). Every answer is clang -O0's.
#
#   bash tests/driver/c-volatile.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-volatile: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
SRC=tests/c/volatile_access.c
fail=0
clang -O0 -o "$W/ref" "$SRC" || { echo "FAIL c-volatile: clang does not build it"; exit 1; }
want=$("$W/ref")
"$XC" -q -O3 -o "$W/x" "$SRC" || { echo "FAIL c-volatile: does not build"; exit 1; }
# Run with a watchdog: a hoisted flag read spins for ever.
"$W/x" > "$W/out" 2>&1 & pid=$!
for _ in $(seq 1 100); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null
    echo "FAIL c-volatile: spin() never saw the flag the signal handler set (its read was hoisted)"
    fail=1
else
    got=$(cat "$W/out")
    [ "$got" = "$want" ] || { echo "FAIL c-volatile: printed '$got', clang's '$want'"; fail=1; }
fi
"$XC" -q -O3 -S -o "$W/x.s" "$SRC" || { echo "FAIL c-volatile: -S does not build"; exit 1; }
python3 - "$W/x.s" << 'PY' || fail=1
import re, sys
want = {"vec_loop": None, "two_reads": (2, 0), "two_stores": (0, 2), "byte_stores": (0, 2),
        "unused_read": (1, 0), "local": (2, 2)}
fn = None; cnt = {}
text = open(sys.argv[1]).read().splitlines()
# Functions start at their global labels (local labels name blocks).
glob = set(re.findall(r'^\s*\.globl\s+(\S+)', "\n".join(text), re.M))
for line in text:
    m = re.match(r'^(\S+):\s*$', line)
    if m and m.group(1) in glob:
        name = re.sub(r'\$m[0-9a-f]+$', '', m.group(1)).lstrip('_')
        fn = name; cnt.setdefault(fn, [0, 0, 0]); continue
    s = line.strip()
    if fn not in want or not s or s.startswith(('.', '//', ';')):
        continue
    # Spills and the frame: a slot addressed from the frame or stack pointer
    # (a volatile local is reached through its computed address).
    if re.search(r'\[(rbp|rsp|sp|x29)\b', s):
        continue
    narrow = r'(w\d+|wzr|e[a-d]x|e[sd]i|r\d+d|[a-d]l|r\d+b|sil|dil)'
    if re.search(r'\bq\d+\b|\bld1\b|\bst1\b|[xyz]mm\d+.*\[|\[.*[xyz]mm\d+', s):
        cnt[fn][2] += 1
    if re.match(r'ldr[bhs]?\s+w\d+, \[', s) or re.match(r'ldrs?[bh]\s+w\d+, \[', s):
        cnt[fn][0] += 1
    elif re.match(r'str[bh]?\s+(w\d+|wzr), \[', s):
        cnt[fn][1] += 1
    elif re.match(r'mov(zx|sx|)\s+' + narrow + r', (dword ptr |byte ptr |word ptr )?\[', s):
        cnt[fn][0] += 1
    elif re.match(r'mov\s+(dword ptr |byte ptr |word ptr )?\[[^\]]*\], ' , s) and not re.search(r'\], r([abcd]x|[sd]i|[sb]p|\d+)$', s):
        cnt[fn][1] += 1
bad = 0
for f, w in want.items():
    ld, st, vec = cnt.get(f, [0, 0, 0])
    if f == "vec_loop":
        if vec or ld == 0:
            print("FAIL c-volatile: vec_loop has %d vector accesses and %d element reads (vectorised)" % (vec, ld)); bad = 1
    elif (ld, st) != w:
        print("FAIL c-volatile: %s has %d reads and %d writes, want %d and %d" % (f, ld, st, w[0], w[1])); bad = 1
sys.exit(bad)
PY
[ "$fail" = 0 ] && echo "c-volatile: ok"
exit $fail
