#!/bin/bash
# build.sh — rebuild xc-ipc.dex from its Java sources (maintainer tool).
#
# Run once after editing XcIPC.java or XcIPCService.java; the result is
# checked in, so building an APK needs neither javac nor d8.
#
#   ANDROID_HOME=~/Library/Android/sdk bash support/android/ipc/build.sh
set -eu
cd "$(dirname "$0")"
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT=$(ls -d "$A"/build-tools/* | sort -V | tail -1)
JAR=$(ls -d "$A"/platforms/android-* | sort -V | tail -1)/android.jar
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
javac --release 8 -cp "$JAR" -d "$W" src/org/compile_xc/*.java
"$BT/d8" --release --min-api 29 --lib "$JAR" --output "$W" "$W"/org/compile_xc/*.class
cp "$W/classes.dex" xc-ipc.dex
echo "xc-ipc.dex: $(wc -c < xc-ipc.dex) bytes"
