#!/bin/bash
# olmoe-tokenizer.sh — Tokenizer on OLMoE's published tokenizer.json (the
# GPT-2 ByteLevel pre-tokenizer with use_regex), compared token for token
# with the ids and decodings the Hugging Face tokenizers package gives for
# the same texts (olmoe_tokenizer.expected, written with the package).
#
#   bash tests/models/olmoe-tokenizer.sh [model directory]
#
# The model directory defaults to $XC_OLMOE, then ~/models/OLMoE-1B-7B-0924.
# Only tokenizer.json is read. Without it the test is skipped (status 0).
set -u
cd "$(dirname "$0")/../.." || exit 1
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCC=${XCC:-bin/$XC_PLAT/xcc-xc}
DIR=${1:-${XC_OLMOE:-$HOME/models/OLMoE-1B-7B-0924}}
if [ ! -f "$DIR/tokenizer.json" ]; then
    echo "olmoe-tokenizer: skip (no tokenizer.json at $DIR)"
    exit 0
fi
W=$(mktemp -d "${TMPDIR:-/tmp}/olmoe-tok.XXXX")
trap 'rm -rf "${W:?}"' EXIT
if ! "$XCC" -q -O2 -H . -o "$W/ot" tests/models/olmoe_tokenizer.xc > "$W/build.log" 2>&1; then
    echo "FAIL olmoe-tokenizer: build"; sed 's/^/    /' "$W/build.log" | head -20; exit 1
fi
if ! "$W/ot" "$DIR" > "$W/out" 2>&1; then
    echo "FAIL olmoe-tokenizer: run"; sed 's/^/    /' "$W/out" | head -20; exit 1
fi
if grep -E '^(ids|dec) ' "$W/out" | diff - tests/models/olmoe_tokenizer.expected > "$W/diff"; then
    echo "PASS olmoe-tokenizer"
else
    echo "FAIL olmoe-tokenizer: ids differ from the package's"; sed 's/^/    /' "$W/diff" | head -20; exit 1
fi
