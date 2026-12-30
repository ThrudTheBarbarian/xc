#!/bin/bash
# gptoss-tokenizer.sh — Tokenizer on gpt-oss's published tokenizer.json (the
# o200k Split pre-tokenizer followed by ByteLevel), compared token for token
# with the ids and decodings the Hugging Face tokenizers package gives for
# the same texts (gptoss_tokenizer.expected, written with the package by
# gen_gptoss_expected.py).
#
#   bash tests/models/gptoss-tokenizer.sh [model directory]
#
# The model directory defaults to $XC_GPTOSS, then ~/models/gpt-oss-20b.
# Only tokenizer.json is read. Without it the test is skipped (status 0).
set -u
cd "$(dirname "$0")/../.." || exit 1
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCC=${XCC:-bin/$XC_PLAT/xcc-xc}
DIR=${1:-${XC_GPTOSS:-$HOME/models/gpt-oss-20b}}
if [ ! -f "$DIR/tokenizer.json" ]; then
    echo "gptoss-tokenizer: skip (no tokenizer.json at $DIR)"
    exit 0
fi
W=$(mktemp -d "${TMPDIR:-/tmp}/gptoss-tok.XXXX")
trap 'rm -rf "${W:?}"' EXIT
if ! "$XCC" -q -O2 -H . -o "$W/gt" tests/models/gptoss_tokenizer.xc > "$W/build.log" 2>&1; then
    echo "FAIL gptoss-tokenizer: build"; sed 's/^/    /' "$W/build.log" | head -20; exit 1
fi
if ! "$W/gt" "$DIR" > "$W/out" 2>&1; then
    echo "FAIL gptoss-tokenizer: run"; sed 's/^/    /' "$W/out" | head -20; exit 1
fi
if grep -E '^(ids|dec) ' "$W/out" | diff - tests/models/gptoss_tokenizer.expected > "$W/diff"; then
    echo "PASS gptoss-tokenizer"
else
    echo "FAIL gptoss-tokenizer: ids differ from the package's"; sed 's/^/    /' "$W/diff" | head -20; exit 1
fi
