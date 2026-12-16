#!/bin/sh
# check_runner_kills.sh -- UXKit's test runners stop only what they started.  The machines they run on
# are shared: a kill by name or command-line pattern (pkill, killall, or pgrep / ps | grep piped to
# kill) can stop another job's browser, server or build.  A runner records each PID it starts and
# stops it with ux_kill_tree (tools/procs.sh), which follows parent PIDs, never names.
# Fails, naming each line, if a runner script or Makefile here or in apps/rocks breaks the rule.
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
hits=$(cd "$root" && find frameworks/uxkit apps/rocks \( -name '*.sh' -o -name 'Makefile' -o -name '*.mk' \) -type f 2>/dev/null \
  | grep -v "/check_runner_kills\.sh$" | sort | while IFS= read -r f; do
      awk -v f="$f" '
        { line = $0; sub(/^[ \t]*/, "", line) }
        line ~ /^#/ { next }
        /(^|[^A-Za-z_])(pkill|killall)([^A-Za-z_]|$)/ { print f ":" FNR ": " line; next }
        /(^|[^A-Za-z_])(pgrep|ps)[ \t][^#]*kill/ && /pgrep|\|[ \t]*grep/ { print f ":" FNR ": " line }
      ' "$f"
    done)
if [ -n "$hits" ]; then
  echo "== runner kills: FAILED (kill only the PIDs a runner started; see tools/procs.sh) =="
  echo "$hits"
  exit 1
fi
echo "== runner kills: OK (no pattern kills in the runners) =="
