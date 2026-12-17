#!/bin/sh
# elf-run.sh — proves the self-hosted Linux last stage end to end: a Mac builds a
# runnable Linux binary using only in-house code (XAX86_64Assembler encodes the
# instructions, XTElfWriter writes the ELF). No clang, no ld, no libc, no musl —
# the binaries talk to the kernel through raw syscalls.
#
# Needs an x86-64 Linux host to run the output on; set XTC_LINUX_HOST in
# build.env. Skips cleanly if it is unset or unreachable.
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
cd "$(dirname "$0")/../.."

HOST="${XTC_LINUX_HOST:-}"
SMOKE=bin/$XC_PLAT/elf-smoke
# Its tool is built here when the tree has not made it (a gate tree builds
# only the compiler).
[ -x "$SMOKE" ] || make -s elf-smoke > /dev/null 2>&1 || { echo "FAIL elf-run: make elf-smoke"; exit 1; }

# Run on $XTC_LINUX_HOST over ssh, or here on an x86-64 Linux host that names
# none (a gate's Linux leg).
. tests/linux-host.sh
linux_host_ok || { echo "elf-run: SKIP (no Linux host '$HOST')"; exit 0; }

TMP=$(mktemp -d)
trap 'rm -f "$TMP"/elf-exit42 "$TMP"/elf-hello; rmdir "$TMP" 2>/dev/null' EXIT
fail=0
check() {   # check <name> <expected-status> <expected-stdout>
    printf '  %-28s' "$1"
    if [ "$got_status" = "$2" ] && [ "$got_out" = "$3" ]; then echo "ok"
    else echo "FAIL (status=$got_status out='$got_out')"; fail=1; fi
}

"$SMOKE" "$TMP/elf-exit42"           >/dev/null
"$SMOKE" "$TMP/elf-hello"  --hello   >/dev/null
# A private directory on the host, removed after: a binary run from /tmp
# itself would load whatever libRuntime another run left there.
RD=$(on 'mktemp -d /tmp/xc-elfrun.XXXXXX') || { echo "elf-run: no scratch dir on $HOST"; exit 1; }
put "$RD" "$TMP/elf-exit42" "$TMP/elf-hello" || { echo "elf-run: scp failed"; exit 1; }

got_out=$(on "chmod +x $RD/elf-exit42; $RD/elf-exit42" 2>/dev/null) || true
got_status=$(on "chmod +x $RD/elf-exit42; $RD/elf-exit42 >/dev/null 2>&1; echo \$?")
check "exit status passthrough" 42 ""

got_out=$(on "chmod +x $RD/elf-hello; $RD/elf-hello" 2>/dev/null) || true
got_status=$(on "chmod +x $RD/elf-hello; $RD/elf-hello >/dev/null 2>&1; echo \$?")
check "write(2) + absolute data" 0 "hello from xtc"

on "rm -rf $RD" 2>/dev/null || true
[ $fail = 0 ] && echo "elf-run: all ok" || echo "elf-run: FAILURES"
exit $fail
