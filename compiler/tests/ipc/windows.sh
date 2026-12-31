#!/bin/bash
# windows.sh — IPC between two processes on Windows, over a named pipe: a
# worker started with XC_IPC_SERVE naming its service and a client that
# connects to it. The programs are built here (-A win64) and run on a
# Windows host (XTC_WIN64_HOST, over ssh: windows.ps1 runs the cases there in
# one session) and under Wine, each checked on its own: Wine's
# WinVerifyTrust differs from Windows'.
#
#   W1  calls: sync and async, a remote error, one-way notes, the hello's version
#   W2  the worker sees the client's process, and is this user's (sameUser)
#   W3  executableHash: the worker's own SHA-256 is accepted, another refused
#   W4  installedAt: another path refuses the worker; its own refuses it too,
#       since a folder this user may write is not an install
#   W5  a requirement Windows has not (team) refuses with the reason
#   W6  onClientGone after a client exits
#   W7  size limits: the worker's and the client's, and the connection carries on
#   W8  a crash mid-call: the call fails, then onInterrupted, then nothing serves
#   W9  an older worker: unsupported and changed methods, the rest still work
#   W10 a worker that refuses the client: the client hears it was refused,
#       the worker's log says why
#   W11 exitWhenIdle: the worker exits once its client has gone
#   W12 a second worker for the name: the pipe is another process's, refused
#       (on Windows: Wine does not enforce FILE_FLAG_FIRST_PIPE_INSTANCE)
#   W13 SharedBuffer: a large buffer arrives whole and read-only, the sender's
#       is empty after the send; a buffer in the reply; a received buffer
#       sent on arrives whole
#   W14 authenticode: an unsigned worker is refused, saying so; on Windows a
#       signed file's (the Python launcher's) signer and certificate SHA-256,
#       as Windows reports them, are accepted, and another subject is not
#   W15 status: running while served, notInstalled once it is not
#   W16 IPC.install: recorded (installed), started by the first call,
#       started again by the next call after a crash and after an idle exit;
#       an executable changed since is reported (workerChanged) and not
#       started; uninstall removes the record (Windows host only)
#   W18 a secret SharedBuffer (#1605): it arrives as secret storage, read-only
#       (a sealed section, locked in memory), and so does the reply's; a copy
#       is secret and writable; a plain buffer stays plain
#
# XC names the compiler (default bin/<platform>/xcc).
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc}
WHOST=${XTC_WIN64_HOST:-}
work=$(mktemp -d /tmp/xc-ipc-win.XXXXXX)
trap 'rm -rf "$work"' EXIT
name="org.compile-xc.test.ipc$$-$RANDOM"
"$XC" -q -A win64 -o "$work/worker.exe" tests/ipc/worker.xc || { echo "== ipc-windows: worker does not build =="; exit 1; }
"$XC" -q -A win64 -o "$work/client.exe" tests/ipc/windows-client.xc || { echo "== ipc-windows: client does not build =="; exit 1; }
cp tests/ipc/windows.ps1 "$work/"

fail=0
section() {  # section <case> <output file>: the lines after "=== case", to the next
    awk -v c="=== $1" '$0 == c {on=1; next} /^=== / {on=0} on' "$2"
}
expect() {   # expect <leg> <case> <expected> <actual>
    if [ "$3" = "$4" ]; then echo "$1 $2 ok"; else
        echo "$1 $2 FAILED"; echo "  expected:"; printf '%s\n' "$3" | sed 's/^/    /'
        echo "  got:"; printf '%s\n' "$4" | sed 's/^/    /'; fail=1
    fi
}
has() {      # has <leg> <case> <text the case's output must contain> <actual>
    case "$4" in *"$3"*) echo "$1 $2 ok" ;; *) echo "$1 $2 FAILED: no \"$3\" in:"; printf '%s\n' "$4" | sed 's/^/    /'; fail=1 ;; esac
}

check() {    # check <leg> <output file>
    local L=$1 out=$2 h img
    h=$(section HASH "$out"); img=$(section IMAGE "$out")
    expect $L W1 "add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
async add 42 (none)
peer 1.4" "$(section W1 "$out")"
    expect $L W2 "caller: the worker sees this process: yes (none)" "$(section W2 "$out")"
    expect $L W3 "hash: add 3 (none)" "$(section W3 "$out")"
    expect $L W3 "hash: add 0 (IPC: the worker fails the requirement: its executable's SHA-256 is $h, not 1111111111111111111111111111111111111111111111111111111111111111)" "$(section W3b "$out")"
    expect $L W4 "at: add 0 (IPC: the worker fails the requirement: its executable is $img, not C:\\Windows\\System32\\cmd.exe)" "$(section W4 "$out")"
    has $L W4 "at: add 0 (IPC: the worker fails the requirement: $img " "$(section W4b "$out")"
    expect $L W5 "none: IPC: the worker fails the requirement: IPCRequirement.team is not available on Windows" "$(section W5 "$out")"
    expect $L W6 "gone: the worker saw a client go: yes (none)" "$(section W6 "$out")"
    expect $L W7 "limits: worker's tooLarge: IPC: the message is 2000135 bytes, more than the limit of 1048576
limits: client's: IPC: the call is 2000135 bytes, more than the limit of 1000000
limits: then add 3 (none)" "$(section W7 "$out")"
    expect $L W8 "events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add (IPC: nothing serves '$name')" "$(section W8 "$out")"
    expect $L W9 "older: IPC: the worker's Calc is 1.1 and has no 'notes'
older: IPC: 'echo' has a different signature in the worker
older: add 11; peer 1.1" "$(section W9 "$out")"
    expect $L W10 "refused: IPC: the worker refused this program: it does not meet the worker's requirement" "$(section W10 "$out")"
    has $L W10 "refused a client (pid " "$(section W10log "$out")"
    has $L W10 "its executable's SHA-256 is " "$(section W10log "$out")"
    expect $L W11 "caller: the worker sees this process: yes (none)" "$(section W11 "$out")"
    has $L W11 "exited True" "$(section W11idle "$out")"
    # Wine does not refuse a second FILE_FLAG_FIRST_PIPE_INSTANCE: Windows only.
    if [ $L = wine ]; then echo "SKIP-IPC-WINDOWS wine W12: Wine does not enforce FILE_FLAG_FIRST_PIPE_INSTANCE"
    else has $L W12 "another process holds" "$(section W12 "$out")"; fi
    expect $L W13 "shm: sum right, 67108864 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)
shm: a received buffer sent on: kept 300000 bytes, first 5 (none)" "$(section W13 "$out")"
    has $L W14 "signed: add 0 (IPC: the worker fails the requirement: its image is not validly signed" "$(section W14 "$out")"
    # A signed file's signer, accepted: on Windows, where one is at hand.
    if [ $L = host ]; then
        has $L W14 "signerof: subject accepted; certificate accepted; another subject: it is signed by " "$(section W14b "$out")"
    fi
    expect $L W15 "status running" "$(section W15 "$out")"
    expect $L W15 "status notInstalled" "$(section W15b "$out")"
    # A secret SharedBuffer arrives as secret storage, read-only (a sealed
    # section, locked in memory); the reply's too; a copy is secret and
    # writable; a plain buffer stays plain.
    expect $L W18 "seal: worker's argument secret 1, read-only 1; reply secret 1, read-only 1 (none)
seal: reply 4 bytes, plaintext ABC!
seal: sender's now 0 bytes, bytes null
seal: copy secret 1, writable 1
seal: plain parameter stays plain: worker secret 0, sender's now 0 bytes, bytes null (none)" "$(section W18 "$out")"
    [ $L = host ] || return 0
    expect $L W16 "installed" "$(section W16 "$out")"
    expect $L W16 "status installed" "$(section W16s "$out")"
    expect $L W16 "add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
async add 42 (none)
peer 1.4" "$(section W16c "$out")"
    expect $L W16 "status running" "$(section W16r "$out")"
    expect $L W16 "crash: IPC: the worker exited or crashed during the call
after: add 7 (none), new process yes" "$(section W16x "$out")"
    expect $L W16 "installed" "$(section W16i "$out")"
    expect $L W16 "status installed" "$(section W16idle "$out")"
    expect $L W16 "started again True" "$(section W16again "$out")"
    expect $L W16 "status workerChanged" "$(section W16w "$out")"
    has $L W16 "IPC: nothing serves '$name'" "$(section W16z "$out")"
    expect $L W16 "uninstalled" "$(section W16u "$out")"
    expect $L W16 "status notInstalled" "$(section W16n "$out")"
    expect $L W16 "left False" "$(section W16rec "$out")"
    if [ "$(section W17admin "$out")" != "admin True" ]; then
        echo "SKIP-IPC-WINDOWS $L W17: a system worker is installed only from an administrator's session"
        return 0
    fi
    has $L W17 "say which clients it accepts with clients()" "$(section W17unsaid "$out")"
    has $L W17 "a system worker's executable must be one only administrators can change" "$(section W17open "$out")"
    expect $L W17 "installed" "$(section W17 "$out")"
    expect $L W17 "SERVICE_START_NAME : NT SERVICE\\xc-ipc.$name.sys" "$(section W17acct "$out")"
    expect $L W17 "status installed" "$(section W17s "$out")"
    expect $L W17 "add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
async add 42 (none)
peer 1.4" "$(section W17c "$out")"
    # SharedBuffers cross a system worker's pipe both ways: the worker
    # duplicates them from and into the client's process, which lets the
    # worker's account open it once the worker's requirement is checked.
    expect $L W17 "shm: sum right, 67108864 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)
shm: a received buffer sent on: kept 300000 bytes, first 5 (none)" "$(section W17shm "$out")"
    # secret SharedBuffers cross it too, locked at both ends as for any worker.
    expect $L W17 "seal: worker's argument secret 1, read-only 1; reply secret 1, read-only 1 (none)
seal: reply 4 bytes, plaintext ABC!
seal: sender's now 0 bytes, bytes null
seal: copy secret 1, writable 1
seal: plain parameter stays plain: worker secret 0, sender's now 0 bytes, bytes null (none)" "$(section W17seal "$out")"
    expect $L W17 "crash: IPC: the worker exited or crashed during the call
after: add 7 (none), new process yes" "$(section W17x "$out")"
    expect $L W17 "status installed" "$(section W17idle "$out")"
    expect $L W17 "WIN32_EXIT_CODE    : 0  (0x0)" "$(section W17stop "$out")"
    has $L W17 " none" "$(section W17again "$out")"
    has $L W17 "IPC: the worker fails the requirement: it runs as S-1-5-21-" "$(section W17sq "$out")"
    expect $L W17 "installed" "$(section W17u "$out")"
    expect $L W17 "SERVICE_START_NAME : LocalSystem" "$(section W17uacct "$out")"
    has $L W17 "IPC: the worker refused this program" "$(section W17uc "$out")"
    expect $L W17 "status workerChanged" "$(section W17w "$out")"
    has $L W17 "its executable is not the one installed" "$(section W17z "$out")"
    expect $L W17 "uninstalled" "$(section W17d "$out")"
    expect $L W17 "status notInstalled" "$(section W17n "$out")"
    expect $L W17 "left False" "$(section W17svc "$out")"
    expect $L W17 "left False" "$(section W17rec "$out")"
}

# On the Windows host.
if [ -n "$WHOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$WHOST" "echo ok" > /dev/null 2>&1; then
    rd="xcipc-$$"
    ssh "$WHOST" "New-Item -ItemType Directory -Force \$env:TEMP\\$rd | Out-Null" < /dev/null > /dev/null
    scp -q "$work/worker.exe" "$work/client.exe" "$work/windows.ps1" "$WHOST:AppData/Local/Temp/$rd/"
    ssh "$WHOST" "cd \$env:TEMP\\$rd; powershell -NoProfile -ExecutionPolicy Bypass -File windows.ps1 $name; cd ..; Remove-Item -Recurse -Force $rd" \
        < /dev/null 2>&1 | tr -d '\r' > "$work/host.out"
    check host "$work/host.out"
else
    echo "SKIP-IPC-WINDOWS host: no XTC_WIN64_HOST reachable"
fi

# Under Wine, the same cases from here.
if command -v wine > /dev/null 2>&1; then
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all
    cd "$work" || exit 1
    W() { wine "$@" 2>/dev/null | tr -d '\r'; }
    wpid=""
    startw() {
        XC_IPC_SERVE="$name" wine worker.exe "$name" "$@" > w.out 2> w.log &
        wpid=$!
        for i in $(seq 1 200); do [ "$(W client.exe status "$name")" = "status running" ] && return 0; sleep 0.05; done
    }
    stopw() { [ -n "$wpid" ] && kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null; wpid=""; }
    c() { echo "=== $1"; shift; perl -e 'alarm 60; exec @ARGV' wine client.exe "$@" 2>/dev/null | tr -d '\r'; }
    {
        startw
        c W1 calls "$name"; c W2 caller "$name"
        if command -v sha256sum > /dev/null 2>&1; then h=$(sha256sum worker.exe | cut -d' ' -f1)
        else h=$(shasum -a 256 worker.exe | cut -d' ' -f1); fi
        echo "=== HASH"; echo "$h"
        c W3 hash "$name" "$h"; c W3b hash "$name" 1111111111111111111111111111111111111111111111111111111111111111
        img=$(winepath -w "$work/worker.exe" 2>/dev/null | tr -d '\r')
        echo "=== IMAGE"; echo "$img"
        c W4 at "$name" 'C:\Windows\System32\cmd.exe'; c W4b at "$name" "$img"
        c W5 none "$name"; c W6 gonecount "$name"; c W7 limits "$name"; c W13 shm "$name"; c W18 seal "$name"
        c W14 signed "$name" "Microsoft Windows"; c W15 status "$name"
        XC_IPC_SERVE="$name" wine worker.exe "$name" > w2.out 2> w2.log & w2=$!
        sleep 2; kill $w2 2>/dev/null; wait $w2 2>/dev/null
        echo "=== W12"; cat w2.log
        c W8 events "$name"; wait "$wpid" 2>/dev/null; wpid=""
        c W15b status "$name"
        startw old; c W9 older "$name"; stopw
        startw deny; c W10 refused "$name"; sleep 0.3; stopw; echo "=== W10log"; cat w.log
        startw idle; c W11 caller "$name"
        gone=False; for i in $(seq 1 120); do kill -0 "$wpid" 2>/dev/null || { gone=True; break; }; sleep 0.25; done
        echo "=== W11idle"; echo "exited $gone"; stopw
        echo "=== END"
    } > wine.out 2>&1
    cd - > /dev/null
    check wine "$work/wine.out"
else
    echo "SKIP-IPC-WINDOWS wine: no wine"
fi

if [ $fail = 0 ]; then echo "== ipc-windows: all passed =="; else echo "== ipc-windows: FAILED =="; fi
exit $fail
