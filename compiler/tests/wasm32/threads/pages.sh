# pages.sh — sourced by the tests that run a program in a page in headless
# Chrome or Firefox: serve the page, start the browser, and read the page when it is done,
# not after a fixed wait. Under load a fixed wait read pages that were not
# done, or Chrome, or the page's server, was still starting (the page then
# printed nothing).
#
#   . tests/wasm32/threads/pages.sh
#   page_server <port> <isolated 0|1> <dir>      serve <dir>, wait until it answers
#   page_chrome <debug-port> <profile dir> [flag...]
#   page_firefox <bidi-port> <profile dir>       Firefox instead; PAGE_CLIENT is then bidi.js
#
# Give 0 as the port: the system then chooses a free one, and page_server sets
# PAGE_PORT to it, page_chrome and page_firefox PAGE_DPORT. Tests that chose
# a port at random collided when two of them, or two gates, ran on one host at
# once: the second server failed to bind, the first answered for it, and its
# pages came from the other test's directory.
#   page_read <url> <max seconds> <debug-port> <raw out> [<done>]
#   page_close                                   stop the browser started last
#   page_stop                                    stop what page_server and the browsers started
#
# A page prints its lines into <pre id="o">, and when it is done the line
# <done> ("EXIT " by default): globalThis.xccOnExit = (c) => put("EXIT " + c)
# for a page whose program is done when main returns, or the page's own
# text for one whose run loop goes on after main (timers, a plugin loaded
# later). page_read stops waiting as soon as the page shows it, or after
# <max seconds>, and writes everything the page printed to <raw out>, the
# client's own error included (cdp.js for Chrome, bidi.js for Firefox).
PAGE_PIDS=""
PAGE_CLIENT=cdp.js
PAGE_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

page_server() {
    # Ready when THIS server answers: its answers carry a token of its own. A
    # port another test's server already held answered at once, and every page
    # then came from that server's directory; serve.py had failed to bind.
    local port=$1 iso=$2 dir=$3 k tok="pages-$$-$RANDOM" pid log
    log=$(mktemp "${TMPDIR:-/tmp}/pages-serve.XXXXXX")
    python3 "$PAGE_DIR/serve.py" "$port" "$iso" "$dir" "$tok" > "$log" 2>&1 &
    pid=$!; PAGE_PIDS="$PAGE_PIDS $pid"
    PAGE_PORT=$port
    for k in $(seq 1 120); do
        [ "$port" = 0 ] && PAGE_PORT=$(sed -n 's/^PORT //p' "$log" | head -1)
        [ -n "$PAGE_PORT" ] && [ "$PAGE_PORT" != 0 ] \
            && curl -s -D - -o /dev/null "http://127.0.0.1:$PAGE_PORT/" 2>/dev/null | grep -q "X-Page-Server: $tok" \
            && { rm -f "$log"; return 0; }
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "pages.sh: the page server on port $port exited: $(tail -1 "$log")" >&2
            rm -f "$log"; return 1
        fi
        sleep 0.25
    done
    echo "pages.sh: the page server on port $port did not answer" >&2
    rm -f "$log"; return 1
}

page_chrome() {
    local dport=$1 prof=$2; shift 2
    rm -f "$prof/DevToolsActivePort"
    "${CHROME:?}" --headless=new --user-data-dir="$prof" --remote-debugging-port="$dport" "$@" about:blank > /dev/null 2>&1 &
    PAGE_LAST=$!; PAGE_PIDS="$PAGE_PIDS $!"
    PAGE_CLIENT=cdp.js; PAGE_CHROME_PROF=$prof
    page_active_port "$prof/DevToolsActivePort" "$dport" Chrome
}

# page_active_port <file> <port> <name>: PAGE_DPORT is <port>, or, for 0, the
# port the browser wrote to <file> once it listens (up to 60 s; under load a
# browser takes a while to start).
page_active_port() {
    local f=$1 port=$2 k
    PAGE_DPORT=$port
    [ "$port" = 0 ] || return 0
    for k in $(seq 1 240); do
        PAGE_DPORT=$(head -1 "$f" 2>/dev/null)
        [ -n "$PAGE_DPORT" ] && return 0
        sleep 0.25
    done
    echo "pages.sh: $3 wrote no port to $f" >&2
    PAGE_DPORT=0; return 1
}

page_firefox() {
    local bport=$1 prof=$2
    mkdir -p "$prof"; rm -f "$prof/WebDriverBiDiActivePort"
    "${FIREFOX:?}" --headless --remote-debugging-port "$bport" --profile "$prof" about:blank > /dev/null 2>&1 &
    PAGE_LAST=$!; PAGE_PIDS="$PAGE_PIDS $!"
    PAGE_CLIENT=bidi.js
    page_active_port "$prof/WebDriverBiDiActivePort" "$bport" Firefox
}

# What went wrong in a read goes to <raw>.diag (the clients write it): the
# client's exit status, the page's errors, whether <done> came, and a Chrome
# whose debugging port is not the one the test started it on (another test's
# Chrome held the port, and the page ran there).
page_read() {
    local url=$1 secs=$2 dport=$3 raw=$4 done=${5:-EXIT } rc p
    rm -f "$raw.diag"
    PAGE_DIAG="$raw.diag" timeout $((secs + 90)) "${NODE:-node}" "$PAGE_DIR/$PAGE_CLIENT" "$url" "$secs" "$dport" "$done" > "$raw" 2>&1
    rc=$?
    [ $rc = 0 ] || echo "client exited $rc$([ $rc = 124 ] && echo ' (killed after '$((secs + 90))' s)')" >> "$raw.diag"
    if [ "$PAGE_CLIENT" = cdp.js ] && [ -n "${PAGE_CHROME_PROF:-}" ]; then
        p=$(head -1 "$PAGE_CHROME_PROF/DevToolsActivePort" 2>/dev/null)
        [ "$p" = "$dport" ] || echo "the Chrome this test started is not on port $dport (its profile says '${p:-nothing}')" >> "$raw.diag"
    fi
    return $rc
}

page_close() {
    [ -n "${PAGE_LAST:-}" ] || return 0
    { kill "$PAGE_LAST"; wait "$PAGE_LAST"; } 2>/dev/null
    PAGE_PIDS=$(echo " $PAGE_PIDS " | sed "s/ $PAGE_LAST / /")
    PAGE_LAST=""
}

page_stop() {
    [ -n "$PAGE_PIDS" ] && { kill $PAGE_PIDS; wait $PAGE_PIDS; } 2>/dev/null
    PAGE_PIDS=""
}
