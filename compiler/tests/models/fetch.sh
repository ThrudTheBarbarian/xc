#!/bin/bash
# fetch.sh — the small checkpoint the model tests use: Qwen/Qwen3.5-0.8B (the
# Qwen3.5 architecture: gated DeltaNet and gated attention layers, bf16, tied
# embeddings), downloaded once at a pinned revision and checked by sha256.
#
#   bash tests/models/fetch.sh [directory]
#
# The directory defaults to $XC_MODELS/Qwen3.5-0.8B, $XC_MODELS defaulting to
# ~/.cache/xc-models. A file already present with the right sha256 is kept, so
# a second run downloads nothing. About 2 GB.
set -eu
REV=2fc06364715b967f1860aea9cf38778875588b17
DIR=${1:-${XC_MODELS:-$HOME/.cache/xc-models}/Qwen3.5-0.8B}
URL=https://huggingface.co/Qwen/Qwen3.5-0.8B/resolve/$REV
mkdir -p "$DIR"
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -c1-64; else shasum -a 256 "$1" | cut -c1-64; fi; }
get() {  # <file> [sha256]
    local f=$1 want=${2:-}
    if [ -f "$DIR/$f" ] && { [ -z "$want" ] || [ "$(sha "$DIR/$f")" = "$want" ]; }; then return; fi
    curl -s -L --fail --retry 3 -o "$DIR/$f.part" "$URL/$f"
    if [ -n "$want" ] && [ "$(sha "$DIR/$f.part")" != "$want" ]; then
        echo "fetch.sh: $f: sha256 mismatch" >&2; rm -f "$DIR/$f.part"; exit 1
    fi
    mv "$DIR/$f.part" "$DIR/$f"
}
get config.json
get model.safetensors.index.json
get tokenizer_config.json
get tokenizer.json 5f9e4d4901a92b997e463c1f46055088b6cca5ca61a6522d1b9f64c4bb81cb42
get model.safetensors-00001-of-00001.safetensors 04b1c301231dd422b8860db31311ab2721511346a32cb1e079c4c4e5f1fe4696
echo "$DIR"
