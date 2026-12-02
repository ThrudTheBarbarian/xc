#!/bin/bash
# qwen35-decode.sh — a real checkpoint end to end: Tokenizer and Qwen35 on
# Qwen/Qwen3.5-0.8B (fetch.sh downloads it), greedy decoding of two prompts,
# compared token for token with the Hugging Face reference's ids
# (qwen35_decode.expected, written by gen_expected.py).
#
#   bash tests/models/qwen35-decode.sh [model directory]
#
# The model directory defaults to $XC_MODELS/Qwen3.5-0.8B ($XC_MODELS defaults
# to ~/.cache/xc-models). Without the model the test is skipped (status 0).
set -u
cd "$(dirname "$0")/../.." || exit 1
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCC=${XCC:-bin/$XC_PLAT/xcc-xc}
DIR=${1:-${XC_MODELS:-$HOME/.cache/xc-models}/Qwen3.5-0.8B}
if [ ! -f "$DIR/model.safetensors-00001-of-00001.safetensors" ] || [ ! -f "$DIR/tokenizer.json" ]; then
    echo "qwen35-decode: skip (no model at $DIR; bash tests/models/fetch.sh)"
    exit 0
fi
W=$(mktemp -d "${TMPDIR:-/tmp}/qwen35.XXXX")
trap 'rm -rf "${W:?}"' EXIT
if ! "$XCC" -q -O2 -H . -o "$W/qd" tests/models/qwen35_decode.xc > "$W/build.log" 2>&1; then
    echo "FAIL qwen35-decode: build"; sed 's/^/    /' "$W/build.log" | head -20; exit 1
fi
if ! "$W/qd" "$DIR" > "$W/out" 2>&1; then
    echo "FAIL qwen35-decode: run"; sed 's/^/    /' "$W/out" | head -20; exit 1
fi
if grep -E '^(prompt|generated):' "$W/out" | diff - tests/models/qwen35_decode.expected > "$W/diff"; then
    echo "PASS qwen35-decode"
else
    echo "FAIL qwen35-decode: ids differ from the reference"; sed 's/^/    /' "$W/diff" | head -10; exit 1
fi
