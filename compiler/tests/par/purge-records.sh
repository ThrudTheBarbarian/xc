#!/bin/bash
# purge-records.sh — what par keeps in the program's settings store is
# dropped when it is another compiler version's, and by XC_PAR_FORGET=1:
# every kind of auto's records, the kernel choice's (par.variant) and the
# deferral choice's (par.defer) included. The user's own par keys stay either way.
# tests/par/warmup-exit.xc, built by both compilers, runs its block once
# under auto against a store seeded with another version's records and this
# version's (current: PAR_CACHE_VER in ParDevice.xc):
#   - a plain run drops the other version's records and keeps this one's;
#   - XC_PAR_FORGET=1 drops this version's too.
#
#   bash tests/par/purge-records.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/warmup-exit.xc
V=$(sed -n 's/^#define PAR_CACHE_VER "\(.*\)"/\1/p' support/generic/lib/ParDevice.xc)
[ -n "$V" ] || { echo "FAIL purge-records: no PAR_CACHE_VER in ParDevice.xc"; exit 1; }
KINDS="learned measuring runs resident variant defer"
fail=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    P="$W/warmup-exit"
    "$XC" -q -O2 -H . -o "$P" "$F" > "$W/b" 2>&1 || { echo "FAIL purge-records ($C): no build: $(head -c 300 "$W/b")"; fail=1; continue; }
    S="$W/st.$C"; mkdir -p "$S"
    { echo 'par.q = auto'; for k in $KINDS; do echo "par.$k.v0old.x = 1"; echo "par.$k.v$V.kept = 1"; done; } > "$S/warmup-exit.conf"
    XCC_SETTINGS_DIR="$S" timeout -s KILL 60 "$P" 0 r a b c d > "$W/o" 2>&1 || { echo "FAIL purge-records ($C): the run failed: $(head -c 300 "$W/o")"; fail=1; }
    for k in $KINDS; do
        grep -q "^par\.$k\.v0old\." "$S/warmup-exit.conf" && { echo "FAIL purge-records ($C): another version's par.$k record was kept"; fail=1; }
        grep -q "^par\.$k\.v$V\.kept" "$S/warmup-exit.conf" || { echo "FAIL purge-records ($C): this version's par.$k record was dropped"; fail=1; }
    done
    XCC_SETTINGS_DIR="$S" XC_PAR_FORGET=1 timeout -s KILL 60 "$P" 0 r a b c d > "$W/o" 2>&1 || { echo "FAIL purge-records ($C): the XC_PAR_FORGET run failed: $(head -c 300 "$W/o")"; fail=1; }
    for k in $KINDS; do
        grep -q "^par\.$k\.v$V\.kept" "$S/warmup-exit.conf" && { echo "FAIL purge-records ($C): XC_PAR_FORGET=1 kept par.$k"; fail=1; }
    done
    grep -qx 'par.q = auto' "$S/warmup-exit.conf" || { echo "FAIL purge-records ($C): the user's setting was lost: '$(cat "$S/warmup-exit.conf")'"; fail=1; }
done
[ $fail -eq 0 ] && echo "--- purge-records: ok ---"
exit $fail
