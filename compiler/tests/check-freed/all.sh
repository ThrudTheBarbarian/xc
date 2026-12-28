#!/bin/bash
# all.sh — every fixture under -fcheck-freed (#2000), a weekly job rather than
# a gate section (owner, 2026-12-27). Each fixture that applies to this host
# and has an expected output is built with -fcheck-freed and run:
#
#   ok       the build runs and prints what it should
#   TRAP     it stopped at a use of a freed object (exit 70 and "use of a
#            freed" or "release of"): a memory-safety bug to look at
#   WRONG    another difference (exit status or output)
#   NOBUILD  the flag was refused or the build failed
#
# Then the repros in tests/check-freed/repros: each is a memory-safety bug
# found in real code, which should trap until its fix lands:
#
#   caught   it trapped, as it should while the bug is open
#   fixed    it ran and printed its expected output: the bug is fixed, so
#            move the repro to tests/fixtures (it then runs as one)
#   MISSED   neither: the tool did not catch a bug it is meant to catch
#
# Fixtures that cannot take the flag (they expect a compile error, test a
# different target, or need input this runner does not give) are skipped
# and listed with the reason. A summary line ends the run; the exit status
# is nonzero when a fixture trapped or a repro was missed.
#
#   bash tests/check-freed/all.sh [pattern]     (XC= another driver, JOBS=4)
set -u
cd "$(dirname "$0")/../.." || exit 2
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) PLAT=osx; HOST=arm64 ;;
    Linux-x86_64) PLAT=linux; HOST=x86_64 ;;
    *) echo "check-freed/all: skipped (host)"; exit 0 ;;
esac
XC=${XC:-bin/$PLAT/xcc-xc}
JOBS=${JOBS:-4}
PAT=${1:-}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
export XC W HOST

# Fixtures whose answer depends on a freed block going back at once, which
# the quarantine holds instead: the name, then the reason.
NOFLAG="secret_fields: counts the pinned secret memory left, which the quarantine keeps
"
export NOFLAG

one() {
    f=$1; n=$(basename "$f" .xc); e="${f%.xc}.expected.out"
    why=$(printf '%s' "$NOFLAG" | sed -n "s/^$n: //p")
    if [ -n "$why" ]; then echo "SKIP $n: $why"; return; fi
    if grep -qE '^//xtc-flags:.*(expect=sema-error|skip)' "$f"; then echo "SKIP $n: expects a compile error or is skipped"; return; fi
    if grep -qE '^//xtc-flags:.*target=' "$f" && ! grep -qE "^//xtc-flags:.*target=$HOST" "$f"; then echo "SKIP $n: another target"; return; fi
    if grep -qE "^//xtc-na:.*\b$HOST\b" "$f"; then echo "SKIP $n: not applicable on $HOST"; return; fi
    if grep -qE '^//xtc-(stdin|args|link):' "$f"; then echo "SKIP $n: needs input, arguments or a companion"; return; fi
    if ! perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -fcheck-freed -o "$W/$n" "$f" > "$W/$n.b" 2>&1; then
        echo "NOBUILD $n: $(grep -m1 -i error "$W/$n.b" | cut -c1-160)"; return
    fi
    perl -e 'alarm 120; exec @ARGV' "$W/$n" > "$W/$n.out" 2> "$W/$n.err"; rc=$?
    if [ $rc = 70 ] && grep -qE 'use of a freed|release of' "$W/$n.err"; then
        echo "TRAP $n: $(grep -m1 -E 'use of a freed|release of' "$W/$n.err")"
    elif [ $rc = 0 ] && cmp -s "$W/$n.out" "$e"; then
        echo "ok $n"
    else
        echo "WRONG $n: exit $rc"
    fi
    rm -f "$W/$n" "$W/$n.out" "$W/$n.err" "$W/$n.b"
}
export -f one
ls tests/fixtures/*.xc | while read f; do [ -f "${f%.xc}.expected.out" ] && case "$f" in *"$PAT"*) echo "$f";; esac; done \
    | xargs -P "$JOBS" -I{} bash -c 'one {}' > "$W/res.txt"
LC_ALL=C sort -o "$W/res.txt" "$W/res.txt"
grep -v '^ok ' "$W/res.txt"

: > "$W/rep.txt"
for f in tests/check-freed/repros/*.xc; do
    [ -f "$f" ] || continue     # none left: every bug they stood for is fixed
    n=$(basename "$f" .xc); bug=$(grep -m1 -o '#[0-9][0-9]*' "$f")
    if ! perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -fcheck-freed -o "$W/$n" "$f" > "$W/$n.b" 2>&1; then
        echo "MISSED $n ($bug): not built: $(grep -m1 -i error "$W/$n.b" | cut -c1-160)"
        continue
    fi
    perl -e 'alarm 120; exec @ARGV' "$W/$n" > "$W/$n.out" 2> "$W/$n.err"; rc=$?
    if [ $rc = 70 ] && grep -qE 'use of a freed|release of' "$W/$n.err"; then
        echo "caught $n ($bug): $(grep -m1 -E 'use of a freed|release of' "$W/$n.err")"
    elif [ $rc = 0 ] && cmp -s "$W/$n.out" "${f%.xc}.expected.out"; then
        echo "fixed $n ($bug): it runs clean now; move it to tests/fixtures"
    else
        echo "MISSED $n ($bug): exit $rc, no trap"
    fi
done | tee "$W/rep.txt"
echo "check-freed/all: $(grep -c '^ok ' "$W/res.txt") ok, $(grep -c '^TRAP ' "$W/res.txt") trapped, $(grep -c '^WRONG ' "$W/res.txt") wrong, $(grep -c '^NOBUILD ' "$W/res.txt") not built, $(grep -c '^SKIP ' "$W/res.txt") skipped; repros: $(grep -c '^caught ' "$W/rep.txt") caught, $(grep -c '^fixed ' "$W/rep.txt") fixed, $(grep -c '^MISSED ' "$W/rep.txt") missed"
! grep -q '^TRAP ' "$W/res.txt" && ! grep -q '^MISSED ' "$W/rep.txt"
