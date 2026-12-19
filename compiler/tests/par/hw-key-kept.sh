#!/bin/bash
# hw-key-kept.sh — auto's hardware key from the identities the last started
# pool had (par.workers.last, #1616): a run with a kept list does not start
# the tile pool, yet still counts the kept list's GPU and remote workers, so
# auto still tries the GPUs together, every device and a remote GPU; one of
# those trials starts the pool, and a kept list that no longer holds is then
# corrected and the key built again in the same run.
#
# A kept list with a card that is not there (or a remote worker that is not
# named): the next learning run (XC_PAR_FORGET) must re-key to the first run's
# key and drop the entry. With the counts at zero (a kept list read but not
# counted), no such trial ran, the pool never started, and the entry stayed.
#
#   XC=bin/osx/xcc-xc bash tests/par/hw-key-kept.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$XC" in /*) ;; *) XC="$ROOT/$XC" ;; esac
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
"$XC" -q -O2 -H "$ROOT" -o "$W/a" tests/fixtures/par_simd_buffers.xc > "$W/build" 2>&1 \
    || { echo "FAIL hw-key-kept: does not build"; head -3 "$W/build"; exit 1; }
fail=0
keys() { grep -o 'hardware key [0-9a-f]*' "$1" | awk '{print $3}' | tr '\n' ' '; }
kept() { grep -rh '^par.workers.last' "$1" 2>/dev/null | sed 's/^par.workers.last = //'; }
for extra in "cuda:Absent Card" "remote:absent-host:1"; do
    S="$W/store-$(echo "$extra" | tr -c 'a-z0-9' _)"; mkdir -p "$S"
    XCC_SETTINGS_DIR=$S XC_PAR_REPORT=1 "$W/a" > "$W/first" 2>&1
    k0=$(keys "$W/first" | awk '{print $1}')
    list=$(kept "$S")
    if [ -z "$k0" ] || [ -z "$list" ]; then
        echo "--- hw-key-kept: skipped (no GPU block keyed here) ---"; exit 0
    fi
    f=$(grep -rl '^par.workers.last' "$S" | head -1)
    # The kept list gains a worker the machine does not have.
    python3 - "$f" "$extra" <<'EOF'
import sys
p, extra = sys.argv[1], sys.argv[2]
s = open(p).read().split('\n')
s = [l + ',' + extra if l.startswith('par.workers.last = ') else l for l in s]
open(p, 'w').write('\n'.join(s))
EOF
    XCC_SETTINGS_DIR=$S XC_PAR_REPORT=1 XC_PAR_FORGET=1 "$W/a" > "$W/second" 2>&1
    ks=$(keys "$W/second")
    last=$(echo "$ks" | awk '{print $NF}')
    after=$(kept "$S")
    if [ "$last" != "$k0" ] || [ "$(echo "$ks" | wc -w | tr -d ' ')" -lt 2 ]; then
        echo "FAIL hw-key-kept ($extra): keys '$ks', want a re-key back to $k0 in the run"; fail=1
    elif [ "$after" != "$list" ]; then
        echo "FAIL hw-key-kept ($extra): kept list '$after', want '$list'"; fail=1
    fi
done
[ $fail = 0 ] && echo "--- hw-key-kept: ok (a kept GPU and a kept remote worker each led to a trial that re-keyed) ---"
exit $fail
