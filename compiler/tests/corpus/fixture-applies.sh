# fixture-applies.sh — which fixtures a compile-only pass over a target takes,
# and how each is compiled. Sourced (tests/asm-arm32/run.sh, ios-compile.sh).
#
#   fixture_applies <target> <file>   0 when the fixture applies to <target>
#   fixture_flags <file>              its compile flags (-farc=off)
#   fixture_source <file> <dir>       the file to compile: itself, or itself
#                                     merged with its //xtc-link: companion
#
# A fixture that applies must compile: a compile-only pass fails on any other
# (#1829). One that does not apply says so, with the reason after the dash:
#
#   //xtc-na: arm9, wasm32 — no threads there
#
# It is also left out when it must fail to compile (`expect=sema`), when it is
# skipped everywhere (`skip`), or when its `target=` names neither <target>
# nor arm64 (an arm64 fixture runs on arm9 too, as in arm9-quick.sh).
# <target> is the name in //xtc-na: (arm9, ios); `ios` also honours arm64,
# since it is the arm64 back end.

fixture_applies() {  # <target> <file>
    local t=$1 f=$2 na tgt names
    case $t in
        ios) names='arm64|ios' ;;
        *)   names=$t ;;
    esac
    # The n/a targets are the list before the dash; after it is the reason,
    # which may name a target without meaning it.
    # A fixture may have several such lines: every one counts.
    na=$(grep -hE '^//[[:space:]]?xtc-na:' "$f" | sed -e 's/.*xtc-na://' -e 's/—.*//' | tr '\n' ' ')
    [ -n "$na" ] && echo ",$na," | tr ' ' ',' | grep -qE ",($names)," && return 1
    grep -qiE '//[ ]*xtc-flags:.*\bskip\b' "$f" && return 1
    grep -qiE '//[ ]*xtc-flags:.*expect=' "$f" && return 1
    if grep -qE '//[ ]*xtc-flags:.*target=' "$f"; then
        tgt=$(grep -hE '//[ ]*xtc-flags:.*target=' "$f" | head -1)
        echo "$tgt" | grep -qE "target=[^ ]*($names|arm64)" || return 1
    fi
    return 0
}

fixture_flags() {  # <file>
    grep -qiE '//[ ]*xtc-flags:.*farc=off' "$1" && echo "-farc=off"
}

# //xtc-link: a single-unit compile merges the pair (the caller's prototypes
# dropped, the companion's definitions appended), as the corpus sweeps do.
fixture_source() {  # <file> <dir>
    local f=$1 d=$2 comp
    comp=$(grep -hoE '//[ ]*xtc-link:[ ]*[A-Za-z0-9_]+' "$f" | head -1 | grep -oE '[A-Za-z0-9_]+$')
    if [ -n "$comp" ] && [ -f "$(dirname "$f")/$comp.xc" ]; then
        { grep -vE '^[A-Za-z_][A-Za-z0-9_@]*[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\([^){}]*\)[[:space:]]*;' "$f"
          echo; cat "$(dirname "$f")/$comp.xc"; } > "$d/$(basename "$f")"
        echo "$d/$(basename "$f")"
    else
        echo "$f"
    fi
}
