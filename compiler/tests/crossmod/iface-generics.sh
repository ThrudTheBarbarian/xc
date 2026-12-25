#!/bin/bash
# iface-generics.sh — a library's interface keeps its typed collections'
# arguments (#1668). Beside the erased `type` it writes the full spelling
# (`generic`, `genericReturns`) where they differ, so a client sees the types a
# build from source sees:
#
#   - genclient.xc uses libGenLib's typed results with no cast: a result's
#     element in a for-in and through get(), a protocol method's, a free
#     function's, a field's, a Map's value; and passes a collection;
#   - genbad.xc adds a String to libGenLib's Array<Item> field and takes an
#     element of its Array<String> result as an Item, and is refused both
#     times, with the errors a build from source gives;
#   - libGenUse names libGenWid's Widget only inside Array<Widget>*, so that
#     spelling stays erased (a client that does not import libGenWid must not
#     meet the name), where its Array<String>* is written in full;
#     genuseonly.xc imports libGenUse alone and builds.
#
# Every pairing of the two compilers in XCCS builds the libraries and the
# clients (arm64 macOS).
#
#   bash tests/crossmod/iface-generics.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"
T="$ROOT/tests/crossmod"
XCCS=${XCCS:-"xcc xcc-xc"}
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "iface-generics: skipped (runs on arm64 macOS)"; exit 0; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
WANT=$'name first\nname second\nlen 5\nlist second\nfree free\nitem 7\nmap 7\nput 1'
WANTUSE=$'widgets 1\nlabel 5'
fail=0
lib() { ( cd "$1" && "$BIN/$2" --emit-lib -A arm64 -H "$ROOT" -q -L . -o "lib$3.dylib" "$T/$4.xc" ) > "$1/out.txt" 2>&1; }
app() { ( cd "$1" && "$BIN/$2" -A arm64 -H "$ROOT" -q -L . -o "$3" "$T/$3.xc" ) > "$1/out.txt" 2>&1; }
for lc in $XCCS; do
    for cc in $XCCS; do
        d="$TMP/$lc-$cc"; mkdir -p "$d"
        if ! lib "$d" "$lc" GenLib genlib || ! lib "$d" "$lc" GenWid genwid || ! lib "$d" "$lc" GenUse genuse; then
            echo "FAIL  libraries by $lc: $(head -c 300 "$d/out.txt")"; fail=1; continue
        fi
        # The interfaces: GenLib's full spellings; GenUse's Array<Widget>
        # erased and its Array<String> in full.
        s=$(strings -n 6 "$d/libGenLib.dylib")
        for want in '"generic":"Array<Item>*"' '"generic":"Map<String,Item>*"' '"genericReturns":["Array<String>*"]'; do
            case "$s" in *"$want"*) ;; *) echo "FAIL  library $lc: no $want in libGenLib's interface"; fail=1 ;; esac
        done
        u=$(strings -n 6 "$d/libGenUse.dylib")
        case "$u" in *'Array<Widget>'*) echo "FAIL  library $lc: libGenUse's interface names Array<Widget>"; fail=1 ;; esac
        case "$u" in *'"genericReturns":["Array<String>*"]'*) ;; *) echo "FAIL  library $lc: libGenUse's interface lacks Array<String>"; fail=1 ;; esac
        if ! app "$d" "$cc" genclient; then
            echo "FAIL  client by $cc (library $lc): $(head -c 400 "$d/out.txt")"; fail=1
        else
            got=$(cd "$d" && ./genclient 2>&1); rc=$?
            if [ "$got" = "$WANT" ] && [ $rc = 0 ]; then echo "ok    library $lc, client $cc"
            else echo "FAIL  library $lc, client $cc: exit $rc, printed '$got'"; fail=1; fi
        fi
        if app "$d" "$cc" genbad; then
            echo "FAIL  library $lc, client $cc: the wrong elements were taken"; fail=1
        else
            n=$(sed 's/\x1b\[[0-9;]*m//g' "$d/out.txt" | grep -cE "genbad.xc:(11:17|12:5): error: .*'String' is not a subclass of 'Item'")
            if [ "$n" = 2 ]; then echo "ok    library $lc, client $cc refuses the wrong elements"
            else echo "FAIL  library $lc, client $cc: genbad's errors: $(head -c 400 "$d/out.txt")"; fail=1; fi
        fi
        if ! app "$d" "$cc" genuseonly; then
            echo "FAIL  client genuseonly by $cc (library $lc): $(head -c 400 "$d/out.txt")"; fail=1
        else
            got=$(cd "$d" && ./genuseonly 2>&1); rc=$?
            if [ "$got" = "$WANTUSE" ] && [ $rc = 0 ]; then echo "ok    library $lc, client $cc (libGenUse alone)"
            else echo "FAIL  library $lc, client $cc (libGenUse alone): exit $rc, printed '$got'"; fail=1; fi
        fi
    done
done
[ "$fail" = 0 ] && echo "iface-generics: ok" || echo "iface-generics: FAILED"
exit $fail
