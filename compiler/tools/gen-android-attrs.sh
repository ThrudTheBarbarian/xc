#!/bin/bash
# gen-android-attrs.sh — support/arm64/android-attrs.txt from the Android
# SDK's android.jar: every public framework attribute (android:<name>) as
#
#     <name> <resource id> <formats> [<symbol>=<value> ...]
#
# with the symbols of an enum or flags attribute. `--manifest-fragment`
# (#1671) encodes a fragment's attributes from it: the binary manifest names
# each attribute by its resource id and stores the value typed by its format.
#
#   bash tools/gen-android-attrs.sh [path/to/android.jar]
set -eu
cd "$(dirname "$0")/.." || exit 1
SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
JAR=${1:-$(ls -d "$SDK"/platforms/android-*/android.jar | sort -V | tail -1)}
AAPT2=${AAPT2:-$(ls -d "$SDK"/build-tools/*/aapt2 | sort -V | tail -1)}
api=$(basename "$(dirname "$JAR")")
{
    echo "# Android framework attributes, from $api's android.jar by tools/gen-android-attrs.sh."
    echo "# <name> <resource id> <formats> [<symbol>=<value> ...]"
    "$AAPT2" dump resources "$JAR" | awk '
        function flush() { if (name != "") print line; name = "" }
        /^[ ]+resource 0x0101[0-9a-f]+ attr\// {
            flush(); split($3, n, "/"); name = n[2]; id = $2; line = name " " id; next }
        name != "" && /\(attr\) type=/ {
            t = $0; sub(/.*type=/, "", t); sub(/ .*/, "", t); line = line " " t; next }
        name != "" && /^[ ]+[A-Za-z_][A-Za-z0-9_]*\(0x[0-9a-f]+\)=0x[0-9a-f]+$/ {
            s = $1; sym = s; sub(/\(.*/, "", sym); v = s; sub(/.*=/, "", v); line = line " " sym "=" v; next }
        /^[ ]+resource / { flush() }
        END { flush() }' | sort
} > support/arm64/android-attrs.txt
wc -l support/arm64/android-attrs.txt
