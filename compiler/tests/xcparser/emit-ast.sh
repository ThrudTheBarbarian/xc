#!/bin/bash
# emit-ast.sh — `xcc --emit-ast` and libXcParser give the same tree (#1728).
#
# For each fixture, one run of `xcc --emit-ast -E <pp>` writes the tree the
# compile parses, as JSON, and the preprocessed text it was parsed from;
# astjson.xc, built against libXcParser, parses that text with the library and
# writes its JSON. The two must be the same file. Fixtures for other targets
# (xt6502, m68k, arm9, the Atari) are left out, and so are fixtures --emit-ast
# refuses before parsing (a missing import, a bad directive): they print their
# error and give no tree.
#
#   bash tests/xcparser/emit-ast.sh [fixture.xc ...]
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
XCC=${XCC:-$BIN/xcc-xc}
T="$ROOT/tests/xcparser"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ROW=arm64-macos; EXT=dylib ;;
    Linux-x86_64) ROW=x86_64-linux; EXT=so ;;
    Linux-aarch64) ROW=arm64-linux; EXT=so ;;
    *) echo "SKIP  emit-ast: no libXcParser row for this host"; exit 0 ;;
esac
LIB="$ROOT/support/runtime-lib/$ROW/libXcParser.$EXT"
[ -f "$LIB" ] || { echo "emit-ast: $LIB is not built (make xcparser-libs)" >&2; exit 2; }
( cd "$TMP" && "$XCC" -q -H "$ROOT" -L "$ROOT/support/runtime-lib/$ROW" -o astjson "$T/astjson.xc" ) \
    || { echo "FAIL  astjson did not build"; exit 1; }

if [ $# -gt 0 ]; then FILES=("$@"); else
    FILES=($(ls "$ROOT"/tests/fixtures/*.xc | grep -v 'xt6502\|m68k\|arm9\|atari'))
fi
n=0; same=0; fail=0; skipped=0; refused=0
for f in "${FILES[@]}"; do
    b=$(basename "$f" .xc)
    perl -e 'alarm 120; exec @ARGV' "$XCC" -q -H "$ROOT" --emit-ast -E "$TMP/$b.pp" -o "$TMP/$b.cc.json" "$f" \
        >/dev/null 2>"$TMP/$b.err"
    rc=$?
    if [ ! -s "$TMP/$b.cc.json" ]; then skipped=$((skipped+1)); continue; fi
    # A fixture the compile's parse refuses (a 'par' block without Par.xc, a
    # cblock without CBlock.xc): the library parses some of these, as it
    # documents, so only the JSON is checked.
    if [ $rc != 0 ]; then
        python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$TMP/$b.cc.json" 2>/dev/null \
            || { fail=$((fail+1)); echo "FAIL  $b: --emit-ast wrote invalid JSON"; }
        refused=$((refused+1)); continue
    fi
    n=$((n+1))
    ( cd "$TMP" && DYLD_LIBRARY_PATH="$ROOT/support/runtime-lib/$ROW" LD_LIBRARY_PATH="$ROOT/support/runtime-lib/$ROW" \
        perl -e 'alarm 120; exec @ARGV' ./astjson "$TMP/$b.pp" "$f" > "$TMP/$b.lib.json" 2>/dev/null )
    # A name the parser makes for a par block carries a hash of the compile's
    # par settings (its device, fusion and goal options, which the library's
    # parser does not take), and a kernel's tag names the goal (MSL, FAST):
    # the same tree, a different spelling of those generated names.
    for j in cc lib; do sed -E -e 's/__XC_PAR_[A-Z]+_u[0-9a-f]{12}\$/__XC_PAR_…_u…$/g' \
                               -e 's/\$u[0-9a-f]{12}\$/$u…$/g' "$TMP/$b.$j.json" > "$TMP/$b.$j.n"; done
    if cmp -s "$TMP/$b.cc.n" "$TMP/$b.lib.n"; then same=$((same+1)); else
        fail=$((fail+1)); echo "FAIL  $b: the library's tree differs from --emit-ast's"
        python3 - "$TMP/$b.cc.n" "$TMP/$b.lib.n" <<'PY' 2>/dev/null | head -3 | sed 's/^/        /'
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:3])
def walk(x, y, path):
    if type(x) != type(y): print(path, x if not isinstance(x,(dict,list)) else type(x).__name__, '|', y if not isinstance(y,(dict,list)) else type(y).__name__); return True
    if isinstance(x, dict):
        for k in sorted(set(x) | set(y)):
            if k not in x or k not in y: print(path + '.' + k, 'only in', 'compile' if k in x else 'library'); return True
            if walk(x[k], y[k], path + '.' + k): return True
    elif isinstance(x, list):
        if len(x) != len(y): print(path, 'lengths', len(x), len(y)); return True
        for i, (p, q) in enumerate(zip(x, y)):
            if walk(p, q, path + '[%d]' % i): return True
    elif x != y: print(path, x, '|', y); return True
    return False
walk(a, b, '')
PY
    fi
done
echo "emit-ast: $same of $n fixtures the same ($refused refused by the parse, JSON checked; $skipped refused before parsing)"
[ $fail = 0 ]
