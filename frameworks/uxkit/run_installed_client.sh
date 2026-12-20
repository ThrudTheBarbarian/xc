#!/bin/sh
# run_installed_client.sh -- the `installed-client` gate: a program outside this tree, built against
# the INSTALLED UXKit (install.sh) the way an external project builds it: `#use <UXKit>` and
# `xcc -A <target> app.xc`, with no -I, no shim and no link flags.  It opens a window through
# UXPlatform and prints PASS.  arm64 runs here (headless); win64 builds UXKit from its sources
# (-I, #import "UXKit.xc"), since a win64 program cannot share its runtime with an xc DLL yet and
# there is no installed win64 library, and runs under Wine (hidden); wasm32 in headless Chrome (with libUXKit.wasm and the page scripts
# beside app.js), x86_64 on the Linux host (UX_LINUX_HOST) under Xvfb, with libUXKit.so and
# libUXGtk.so beside it.  ios-sim, android and arm64-linux are built against their libraries, not
# run.  A target whose library is not installed, or whose runner is absent, is skipped.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh"; CHR=
_root=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
lhost=${UX_LINUX_HOST:-${XTC_LINUX_HOST:-}}
xcc=${XCC:-xcc}
home=$(cd "$(dirname "$(command -v "$xcc")")/.." && pwd)
# The compiler's own third-party tree: XCC_3P, else what `xcc --print-3p-dir` names (0.90 on:
# <prefix>/3p), else the shared tree beside the install (0.89 and earlier, which lack the option).
tp=${XCC_3P:-}
[ -n "$tp" ] || tp=$("$xcc" --print-3p-dir 2>/dev/null) || tp=$home/../3p
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/app.xc" <<'XC'
#import <Stdio.xc>
#if OS_windows
#import "UXKit.xc"
#else
#use <UXKit>
#endif
// The file classes are in the library too: a client saves and opens files with them.  Compiled and
// linked, never called (a save panel is modal, and the web reads files through its page).
void saveAs(void)
    {
    u8* path = UXSavePanel.run((u8*)"Save", (u8*)0, (u8*)"out.txt");
    UXFileIO.write(path, UXFileIO.read(path));
    }
class App : Object<UXApplicationDelegate>
    {
    // So are the classes a platform's driver uses, on every target: sign-in, notifications, background
    // refresh and PDF pages.  Compiled and linked, never called; where the platform has none, the
    // answer is UX_AUTH_UNAVAILABLE, UX_NOTIFY_UNAVAILABLE, 0 or false.
    void signedIn(UXAuthSession* s)
        {
        if (s.status() == (i32)UX_AUTH_OK || s.status() == (i32)UX_AUTH_CANCELLED)
            {
            Stdio.printf("%s\n", s.callbackURL().cString());
            }
        }
    void refresh(UXBackgroundRefresh* r)
        {
        }
    void platformFeatures(void)
        {
        String* redirect = UXAuthLoopback.redirect((u8*)"/oauth");
        UXAuthSession.start((UXWindow*)0, redirect.cString(), (u8*)"net.example.app", false, &self.signedIn);
        if (UXNotifier.permission() == (i32)UX_NOTIFY_GRANTED)
            {
            UXNotifier.post((u8*)"n", (u8*)"Title", (u8*)"Body");
            }
        UXBackgroundRefresh.start((u8*)"net.example.app.refresh", (i32)900, &self.refresh);
        u8 px[4];
        UXPDF.writeImage(&px[0], (i32)1, (i32)1, (u8*)"Page", (u8*)"out.pdf");
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Installed", UXGeom.make((i16)100, (i16)100, (i16)240, (i16)120), content);
        app.addWindow(win);
        UXButton* b = new UXButton();
        b.setTitle((u8*)"OK");
        content.addSubview(b, UXGeom.make((i16)16, (i16)16, (i16)80, (i16)24));
        win.tree.finalise();
        win.displayAll();
        Stdio.printf("PASS: a window from the installed UXKit on %s\n", UXPlatform.displayName());
        app.stop();
        return (i32)0;
        }
    }
void main(void)
    {
    UXApplication* app = new UXApplication();
    app.setHeadless(true);
    app.setDelegate(new App());
    app.run();
    }
XC
fail=0
for t in arm64 win64 x86_64 wasm32; do
  # The library is installed under its versioned name only (the web keeps the unversioned one too).
  case $t in arm64) ext=dylib; out=app ;; win64) ext=; out=app.exe ;;
             x86_64) ext=so; out=app.lin ;; wasm32) ext=wasm; out=app ;; esac
  inc=
  if [ $t = win64 ]; then
    inc="-I $here"
  else
    lib=$(cd "$tp/uxkit/$t" 2>/dev/null && ls libUXKit-*."$ext" 2>/dev/null | head -1)
    if [ -z "$lib" ]; then echo "  $t: skipped (no $tp/uxkit/$t/libUXKit-*.$ext)"; continue; fi
  fi
  ( cd "$work" && "$xcc" -A $t $inc app.xc -o "$out" -q ) || { echo "  $t: FAIL (build)"; fail=1; continue; }
  case $t in
    arm64) got=$(cd "$work" && timeout 60 "./$out" 2>&1) || true ;;
    win64)
      command -v wine >/dev/null 2>&1 || { echo "  $t: skipped (no wine)"; continue; }
      got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" timeout 120 wine "$out" 2>/dev/null) || true ;;
    x86_64)
      [ -n "$lhost" ] || { echo "  $t: skipped (no UX_LINUX_HOST)"; continue; }
      rdir=$(ssh -o BatchMode=yes "$lhost" 'mktemp -d')
      # From 0.9.2 a Linux program (and libUXKit.so) needs xcc's libRuntime.so beside it, as a user ships it.
      # The support tree is <prefix>/lib/xc in an installed xcc, XCC_HOME/support (or <home>/compiler/support)
      # in an SDK: look beside --print-3p-dir's directory in each of those places.
      rt=
      rtbase=$(dirname "$("$xcc" --print-3p-dir 2>/dev/null)")
      for cand in "$rtbase/lib/xc/runtime-lib/x86_64-linux/libRuntime.so" \
                  "$rtbase/support/runtime-lib/x86_64-linux/libRuntime.so" \
                  "$rtbase/compiler/support/runtime-lib/x86_64-linux/libRuntime.so"; do
        if [ -f "$cand" ]; then rt=$cand; break; fi
      done
      scp -q "$work/$out" "$tp/uxkit/$t/$lib" "$tp/uxkit/$t/libUXGtk.so" $rt "$lhost:$rdir/"
      got=$(timeout 120 ssh -o BatchMode=yes "$lhost" "cd $rdir && xvfb-run -a ./$out 2>&1; rm -rf $rdir") || true ;;
    wasm32)
      chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
      [ -x "$chrome" ] || { echo "  $t: skipped (no Chrome)"; continue; }
      cp "$tp/uxkit/$t/libUXKit.wasm" "$tp/uxkit/$t/libUXKit.json" "$tp/uxkit/$t/ux_web_browser.js" \
         "$tp/uxkit/$t/ux_web_page.js" "$work/"
      cat > "$work/index.html" <<'HTML'
<!doctype html>
<meta charset="utf-8">
<canvas id="ux-canvas" width="400" height="260"></canvas>
<script>
  globalThis.xccConfig = { runLoop: 'worker', workerScript: 'ux_web_browser.js', canvas: '#ux-canvas' };
  const out = [];
  globalThis.xccOut = (s) => { out.push(s); if (/^(PASS|FAIL)/.test(s)) fetch('/result', { method: 'POST', body: out.join('\n') }); };
  setTimeout(() => fetch('/result', { method: 'POST', body: 'TIMEOUT\n' + out.join('\n') }), 20000);
</script>
<script src="ux_web_page.js"></script>
<script src="app.js"></script>
HTML
      port=8983
      ( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
      srv=$!
      sleep 1
      ( "$chrome" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/index.html" >/dev/null 2>&1 & )
      for i in $(seq 1 30); do [ -f "$work/result.txt" ] && break; sleep 1; done
      got=$(cat "$work/result.txt" 2>/dev/null)
      kill $srv 2>/dev/null; wait $srv 2>/dev/null || true; ux_kill_tree $CHR ;;
  esac
  if printf '%s\n' "$got" | grep -q '^PASS'; then echo "  $t: $(printf '%s\n' "$got" | grep '^PASS')"; else echo "  $t: FAIL"; printf '%s\n' "$got" | tail -3; fail=1; fi
done
# The rows with no runner here are built: the client must compile and link against each one's library.
for t in ios-sim android arm64-linux; do
  d=$t; ext=so; env=
  [ $t = arm64-linux ] && d=linux-arm64
  if [ $t = ios-sim ]; then
    ext=dylib
    sdk=$(xcrun --sdk iphonesimulator --show-sdk-path 2>/dev/null) || { echo "  $t: skipped (no iOS simulator SDK)"; continue; }
    env="SDKROOT=$sdk"
  fi
  lib=$(cd "$tp/uxkit/$d" 2>/dev/null && ls libUXKit-*."$ext" 2>/dev/null | head -1)
  if [ -z "$lib" ]; then echo "  $t: skipped (no $tp/uxkit/$d/libUXKit-*.$ext)"; continue; fi
  if ( cd "$work" && env $env "$xcc" -A $t app.xc -o "app-$t" -q ); then
    echo "  $t: built against $lib (not run here)"
  else
    echo "  $t: FAIL (build)"; fail=1
  fi
done
[ $fail = 0 ] || { echo "== installed-client: FAILED =="; exit 1; }
echo "== installed-client: OK =="
