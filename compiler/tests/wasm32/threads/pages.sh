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
    local port=$1 iso=$2 dir=$3 k
    python3 "$PAGE_DIR/serve.py" "$port" "$iso" "$dir" > /dev/null 2>&1 &
    PAGE_PIDS="$PAGE_PIDS $!"
    for k in $(seq 1 120); do
        curl -s -o /dev/null "http://127.0.0.1:$port/" && return 0
        sleep 0.25
    done
    echo "pages.sh: the page server on port $port did not answer" >&2
    return 1
}

page_chrome() {
    local dport=$1 prof=$2; shift 2
    "${CHROME:?}" --headless=new --user-data-dir="$prof" --remote-debugging-port="$dport" "$@" about:blank > /dev/null 2>&1 &
    PAGE_LAST=$!; PAGE_PIDS="$PAGE_PIDS $!"
    PAGE_CLIENT=cdp.js
}

page_firefox() {
    local bport=$1 prof=$2
    mkdir -p "$prof"
    "${FIREFOX:?}" --headless --remote-debugging-port "$bport" --profile "$prof" about:blank > /dev/null 2>&1 &
    PAGE_LAST=$!; PAGE_PIDS="$PAGE_PIDS $!"
    PAGE_CLIENT=bidi.js
}

page_read() {
    local url=$1 secs=$2 dport=$3 raw=$4 done=${5:-EXIT }
    timeout $((secs + 90)) "${NODE:-node}" "$PAGE_DIR/$PAGE_CLIENT" "$url" "$secs" "$dport" "$done" > "$raw" 2>&1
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
