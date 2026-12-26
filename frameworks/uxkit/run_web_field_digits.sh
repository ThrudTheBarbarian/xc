#!/bin/sh
# run_web_field_digits.sh -- the page's <input> over a UXTextField (ux_web_page.js): a field marked
# setDigits (flag 8) asks for the numeric on-screen keyboard and no correction; a plain one does not.
# Headless Chrome, page side only (the driver passes the flag, UXWebDriver.fieldShow).  Skips without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || CHROME=$(command -v chromium || command -v google-chrome || true)
[ -n "$CHROME" ] && [ -x "$CHROME" ] || { echo "== web-field-digits: skipped (no Chrome) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp "$here/ux_web_page.js" "$work/"
cat > "$work/t.html" <<'HTML'
<!DOCTYPE html><html><body><canvas id="ux-canvas" width="300" height="200"></canvas>
<script src="ux_web_page.js"></script>
<script>
const show = (secure) => { xccOnMessage({ uxField: { token: 1, x: 10, y: 10, w: 200, h: 24, text: '', secure, cap: 64 } });
                           return document.querySelector('input.ux-field'); };
const d = show(8), out = [];
out.push(d && d.inputMode === 'numeric' && d.getAttribute('autocorrect') === 'off' && !d.spellcheck ? 'digits ok' : 'digits FAIL');
const p = show(0);
out.push(p && p.inputMode === '' && !p.hasAttribute('autocorrect') ? 'plain ok' : 'plain FAIL');
const s = show(9);
out.push(s && s.type === 'password' && s.inputMode === 'numeric' ? 'secure digits ok' : 'secure digits FAIL');
document.title = out.join(', ');
</script></body></html>
HTML
got=$("$CHROME" --headless=new --disable-gpu --user-data-dir="$work/chrome" --allow-file-access-from-files --dump-dom "file://$work/t.html" 2>/dev/null | sed -n 's:.*<title>\(.*\)</title>.*:\1:p')
echo "  $got"
case "$got" in *FAIL*|"") echo "== web-field-digits: FAILED =="; exit 1 ;; esac
echo "== web-field-digits: OK =="
