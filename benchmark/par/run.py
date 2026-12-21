#!/usr/bin/env python3
"""benchmark/par/run.py — time the par benchmarks on each machine and device.

Each benchmark in this directory prints "<checksum> <best_us> <first_us>": it
runs its par block eight times and reports the best run and the first (which
carries one-off costs, such as building the GPU version). This script builds
each one with the shipped xcc and runs it four ways on each machine:

  serial   one CPU thread (XC_PAR=cpu XC_PAR_THREADS=1)
  cpu      every CPU thread (XC_PAR=cpu)
  gpu      the GPU (XC_PAR=gpu), where the machine has one
  vulkan   the same GPU through Vulkan, on Windows (from 0.72; gpu is CUDA there)
  auto     the default: the block picks its device by measuring

Machines: this Mac (arm64, Metal), the Linux host (x86-64; from 0.72 its
integrated GPU through Vulkan) and the Windows host (x86-64, NVIDIA), and from
0.73 a browser: the wasm32 build in headless Chrome on this Mac, with WebGPU
(Metal underneath). The browser has no threads for wasm, so it runs serial,
gpu and auto; Chrome (and node 22 or later, for the DevTools driver
webgpu-run.js) must be installed. Their ssh names come from build.env
(XTC_LINUX_HOST, XTC_WIN_GPU_HOST, and XTC_LINUX_GPU_HOST for an x86-64 Linux
machine with an NVIDIA card, machine "linuxgpu", CUDA and Vulkan as on
Windows), so none is written into the tree. A run
counts only if every mode's checksum agrees, and the Mac and the Linux host are
timed only when idle (as ../run.py does). The best of three runs is kept.

  python3 benchmark/par/run.py                  # all machines, all benchmarks
  python3 benchmark/par/run.py --bench nbody    # one benchmark
  python3 benchmark/par/run.py --machines mac   # one machine
  python3 benchmark/par/run.py --xcc compiler/bin/osx/xcc-xc   # a build-tree compiler
  python3 benchmark/par/run.py --c --xcc compiler/bin/osx/xcc-xc   # the C forms in c/, against clang

--c measures the programs in c/: each par benchmark as a plain C program,
built by clang -O2 and by xcc --par-style=auto (xcc reads clang's IR and makes par
blocks of its loops), run as clang built it, by xcc on one thread, on all
threads, on the GPU and with `auto`; every checksum must agree. The C path
builds for the machine it runs on, so on the Linux host it builds there:
--linux-xcc names an xcc on that host and --linux-home its compiler tree
(the -H that holds Par.xc). Writes c.json.

Writes benchmark/par/<version>/results.json and prints the markdown table the
performance page uses.
"""
import argparse
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import run as common  # noqa: E402  (../run.py: load waiting, build.env, the shipped xcc)
import settle  # noqa: E402  (how many runs a mode takes, #1726)

BENCHES = ["mandelbrot", "perlin", "nbody", "saxpy", "md5", "md5_mask"]
# GPU-saturation benchmarks (from 0.8x): sized so one GPU is busy for tens of
# milliseconds, long enough that spreading the block across a second GPU pays
# off. That size makes a single CPU thread minutes per run and `auto` would
# never pick the CPU, so these run only the GPU paths — no serial/all-threads/
# all-devices — and the page keeps them in their own section.
GPU_BENCHES = ["mandel_deep"]
REPEATS = 3
XCC = None   # --xcc: a compiler other than the shipped one (development runs)

# Every benchmark lives beside this script, a plain-loop program built with no
# flags (--par-style=auto, the default, makes its par blocks); apps/hashcat
# keeps its own par-block forms of md5 and md5_mask.
SRC_DIRS = {}


def table_auto(results, hand):
    names = {"mac": "Apple silicon, Metal", "linux": "x86-64 Linux, an integrated GPU through Vulkan",
             "windows": "x86-64 Windows, NVIDIA through CUDA"}
    lines = []
    for m in ("mac", "linux", "windows"):
        rows = [(n, r[m]) for n, r in results.items() if m in r]
        if not rows:
            continue
        lines.append("\n**%s** (ms, best of eight runs)\n" % names[m])
        lines.append("| benchmark | as written | --par-style=auto, all threads | --par-style=auto, GPU | --par-style=auto, `auto` "
                     "| hand-written `par`, `auto` |")
        lines.append("|---|---|---|---|---|---|")
        for n, r in rows:
            h = hand.get(n, {}).get(m, {}).get("auto")
            lines.append("| %s | %s | %s | %s | %s | %s |" % (n, ms(r["written"]["best_us"]), ms(r["cpu"]["best_us"]),
                                                          ms(r["gpu"]["best_us"]) if "gpu" in r else "—",
                                                          ms(r["auto"]["best_us"]), ms(h["best_us"]) if h else "—"))
    return "\n".join(lines)


C_BENCHES = ["mandelbrot", "perlin", "nbody", "saxpy", "md5", "md5_mask", "mandel_deep"]
# A GPU computes a par block at :goal(speed), with the fast-math rounding that
# allows, and mandel_deep's escape counts are sensitive enough that it shows in
# the last digit of its checksum (2739 against 2738). The CPU modes must still
# agree exactly; the GPU modes' checksum is recorded and shown.
C_FASTMATH = {"mandel_deep"}
C_DIR = os.path.join(HERE, "c")


def build_c_mac(name, work):
    """c/<name>.c by clang -O2 and by xcc --par-style=auto, here."""
    src = os.path.join(C_DIR, name + ".c")
    ref, xc = os.path.join(work, name + ".clang"), os.path.join(work, name + ".xcc")
    r = subprocess.run(["clang", "-O2", "-w", "-o", ref, src], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("par/run.py: c/%s.c: clang does not build it:\n%s" % (name, r.stderr))
    if XCC:
        cmd = [XCC, "-H", os.path.join(common.REPO, "compiler")]
    else:
        cmd = [common.xcc_path()] + common.xcc_home_args()
    r = subprocess.run(cmd + ["-q", "-O3", "--par-style=auto", "-o", xc, src], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("par/run.py: c/%s.c: xcc does not build it:\n%s" % (name, r.stderr))
    return ref, xc


def build_c_linux(host, name, xcc, home):
    """The same on the Linux host, from a copy of c/ there."""
    d = "/tmp/par-c"
    subprocess.run(["ssh", host, "mkdir -p " + d], check=True)
    subprocess.run(["scp", "-q", os.path.join(C_DIR, name + ".c"), os.path.join(C_DIR, "bench_time.h"),
                    "%s:%s/" % (host, d)], check=True)
    cmd = ("cd %s && clang -O2 -w -o %s.clang %s.c && %s -H %s -q -O3 --par-style=auto -o %s.xcc %s.c"
           % (d, name, name, xcc, home, name, name))
    r = subprocess.run(["ssh", host, cmd], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("par/run.py: c/%s.c does not build on the Linux host:\n%s%s" % (name, r.stdout, r.stderr))
    return "%s/%s.clang" % (d, name), "%s/%s.xcc" % (d, name)


def measure_c(runner, ref, xc, gpu_only, fastmath=False):
    """clang's build, then xcc's: one thread, all threads, the GPU, auto. A
    GPU-saturation benchmark skips the one-thread run (minutes a run)."""
    out, sums, gsums = {}, set(), set()
    runs = [("clang", ref, {})]
    if not gpu_only:
        runs.append(("serial", xc, {"XC_PAR": "cpu", "XC_PAR_THREADS": "1"}))
    runs += [("cpu", xc, {"XC_PAR": "cpu"}), ("gpu", xc, {"XC_PAR": "gpu"}), ("auto", xc, {})]
    for mode, binary, env in runs:
        def once():
            got = runner(binary, env)
            if got is None:
                sys.exit("par/run.py: %s (%s) printed nothing usable" % (binary, mode))
            (gsums if fastmath and mode in ("gpu", "auto") else sums).add(got[0])
            return got
        least = 1 if mode in ("clang", "serial") and gpu_only else REPEATS
        out[mode] = settle.figure(settle.runs(once, least))
    if len(sums) != 1:
        sys.exit("par/run.py: %s: the checksums differ: %s" % (xc, sorted(sums)))
    out["checksum"] = sums.pop()
    if gsums - {out["checksum"]}:
        out["gpu_checksum"] = "/".join(sorted(gsums))
    return out


def c_mode(a, machines, env, work):
    results = {}
    for name in a.bench or C_BENCHES:
        results[name] = {}
        gpu_only = name in GPU_BENCHES
        if "mac" in machines:
            ref, xc = build_c_mac(name, work)
            results[name]["mac"] = measure_c(run_mac, ref, xc, gpu_only, name in C_FASTMATH)
        if "linux" in machines and env.get("XTC_LINUX_HOST") and a.linux_xcc:
            host = env["XTC_LINUX_HOST"]
            ref, xc = build_c_linux(host, name, a.linux_xcc, a.linux_home)
            results[name]["linux"] = measure_c(lambda b, e: run_linux(host, b, e), ref, xc, gpu_only,
                                               name in C_FASTMATH)
        print(name, json.dumps(results[name]), flush=True)
    outdir = os.path.join(HERE, "v" + a.version)
    os.makedirs(outdir, exist_ok=True)
    # A run of some benchmarks (--bench) adds to the file's others.
    path = os.path.join(outdir, "c.json")
    if a.bench and os.path.isfile(path):
        with open(path) as fh:
            old = json.load(fh)
        old.update(results)
        results = old
    with open(path, "w") as fh:
        json.dump(results, fh, indent=1, sort_keys=True)
    print(table_c(results))


def table_c(results):
    names = {"mac": "Apple silicon, Metal", "linux": "x86-64 Linux, an integrated GPU through Vulkan"}
    lines = []
    for m in ("mac", "linux"):
        rows = [(n, r[m]) for n, r in results.items() if m in r]
        if not rows:
            continue
        lines.append("\n**%s** (ms, best of eight runs)\n" % names[m])
        lines.append("| benchmark | clang -O2 | xcc, one thread | xcc --par-style=auto, all threads | xcc --par-style=auto, GPU "
                     "| xcc --par-style=auto, `auto` | `auto` against clang |")
        lines.append("|---|---|---|---|---|---|---|")
        for n, r in rows:
            sp = r["clang"]["best_us"] / max(1, r["auto"]["best_us"])
            gpu = ms(r["gpu"]["best_us"]) + ("*" if "gpu_checksum" in r else "")
            lines.append("| %s | %s | %s | %s | %s | %s | %.1fx |" % (
                n, ms(r["clang"]["best_us"]), ms(r["serial"]["best_us"]) if "serial" in r else "—",
                ms(r["cpu"]["best_us"]), gpu, ms(r["auto"]["best_us"]), sp))
        if any("gpu_checksum" in r for _, r in rows):
            lines.append("\n\\* the GPU's fast-math rounding moves the checksum's last digit (%s against %s)"
                         % tuple(next((r["gpu_checksum"], r["checksum"]) for _, r in rows if "gpu_checksum" in r)))
    return "\n".join(lines)


def own_home(xcc):
    """-H for a compiler: an installed one (/opt/xcc) knows its own; one in a
    source tree (<tree>/compiler/bin/<os>/xcc-xc) gets that tree's compiler
    directory. Not this checkout's: --compare's old compiler took this tree's
    runtime with it, and measured the new runtime twice."""
    if xcc.startswith("/opt/xcc/"):
        return []
    return ["-H", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(xcc))))]


def build(name, arch, out, xcc=None):
    """Build a benchmark with xcc (--compare's old compiler), else --xcc's,
    else the shipped one."""
    if xcc:
        cmd = [xcc] + own_home(xcc) + ["-O3"] + common.bench_flags(xcc)
    elif XCC:
        cmd = [XCC] + own_home(XCC) + ["-O3"] + common.bench_flags(XCC)
    else:
        cmd = [common.xcc_path()] + common.xcc_home_args() + ["-O3"] + common.bench_flags()
    if arch:
        cmd += ["-A", arch]
    cmd += ["-o", out, os.path.join(SRC_DIRS.get(name, HERE), name + ".xc")]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("par/run.py: %s (%s) does not build:\n%s" % (name, arch or "arm64", r.stderr))


def parse(out):
    parts = out.split()
    if len(parts) != 3:
        return None
    return parts[0], int(parts[1]), int(parts[2])


def run_mac(binary, env):
    common.wait_quiet()
    if "XCC_SETTINGS_DIR" in env:
        os.makedirs(env["XCC_SETTINGS_DIR"], exist_ok=True)
    e = dict(os.environ)
    e.update(env)
    r = subprocess.run([binary], capture_output=True, text=True, env=e)
    return parse(r.stdout)


def copy_runtime(exe, host):
    """A program that links libRuntime (0.9.2) finds it beside itself, in
    /tmp on the host, as one a user copies to another machine does."""
    lib = common.runtime_lib_for(exe)
    if lib is not None:
        subprocess.run(["scp", "-q", lib, "%s:/tmp/" % host], check=True)


def run_linux(host, binary, env):
    common.wait_quiet(host)
    pre = " ".join("%s=%s" % kv for kv in env.items())
    mk = "mkdir -p %s && " % env["XCC_SETTINGS_DIR"] if "XCC_SETTINGS_DIR" in env else ""
    r = subprocess.run(["ssh", host, "%s%s %s" % (mk, pre, binary)], capture_output=True, text=True)
    return parse(r.stdout)


class Browser:
    """Headless Chrome and a page server on this Mac, for the wasm32 builds:
    each run is a page that sets globalThis.xccEnv and loads the program."""
    CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

    def __init__(self, work):
        import random
        import time
        self.work = work
        self.http = random.randint(20000, 29999)
        self.devtools = random.randint(30000, 39999)
        self.node = "/opt/homebrew/bin/node" if os.path.exists("/opt/homebrew/bin/node") else "node"
        self.server = subprocess.Popen([sys.executable, "-m", "http.server", str(self.http), "--bind", "127.0.0.1"],
                                       cwd=work, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.chrome = subprocess.Popen([self.CHROME, "--headless=new", "--enable-unsafe-webgpu",
                                        "--remote-debugging-port=%d" % self.devtools,
                                        "--user-data-dir=" + os.path.join(work, "chrome-profile"),
                                        "--disk-cache-size=1", "about:blank"],
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        # Wait for the debugging port to answer rather than a fixed time: a
        # newer Chrome took longer than the 4 s this used to sleep, and the
        # first page (the serial run) then found nothing to talk to.
        import urllib.request
        for _ in range(60):
            try:
                urllib.request.urlopen("http://127.0.0.1:%d/json/version" % self.devtools, timeout=1).read()
                break
            except OSError:
                time.sleep(0.5)
        self.pages = 0
        # A run that stops early (sys.exit on a checksum mismatch) must not
        # leave Chrome holding the profile: the next run's Chrome cannot open
        # it, and every page then prints nothing.
        import atexit
        atexit.register(self.close)

    def run(self, name, env):
        common.wait_quiet()
        env = {k: v for k, v in env.items() if k != "XCC_SETTINGS_DIR"}   # a page has no such directory
        self.pages += 1
        page = "run_%s_%d.html" % (name, self.pages)
        sets = ", ".join('%s: "%s"' % kv for kv in env.items())
        with open(os.path.join(self.work, page), "w") as fh:
            fh.write('<!doctype html><html><body><pre id=o></pre><script>\n'
                     'globalThis.xccEnv = { %s };\n'
                     'const o = document.getElementById("o");\n'
                     'globalThis.xccOut = (s) => { o.textContent += s + "\\n"; };\n'
                     '</script><script src="%s.js"></script></body></html>\n' % (sets, name))
        r = subprocess.run([self.node, os.path.join(HERE, "webgpu-run.js"), str(self.devtools),
                            "http://127.0.0.1:%d/%s" % (self.http, page), "1"],
                           capture_output=True, text=True)
        return parse(r.stdout)

    def close(self):
        if self.chrome.poll() is None:
            self.chrome.terminate()
        if self.server.poll() is None:
            self.server.terminate()


def run_windows(host, binary, env):
    sets = "".join("$env:%s='%s'; " % kv for kv in env.items())
    if "XCC_SETTINGS_DIR" in env:
        sets = "New-Item -ItemType Directory -Force '%s' | Out-Null; %s" % (env["XCC_SETTINGS_DIR"], sets)
    r = subprocess.run(["ssh", host, "%s& '%s'" % (sets, binary)], capture_output=True, text=True)
    return parse(r.stdout.replace("\r", ""))


# A fresh settings directory for each auto measurement (measure()).
AUTO_STORE_BASE = "/tmp/xcpar-auto"
_AUTO_STORES = 0

MODES = [("serial", {"XC_PAR": "cpu", "XC_PAR_THREADS": "1"}),
         ("cpu", {"XC_PAR": "cpu"}),
         ("gpu", {"XC_PAR": "gpu"}),
         ("gpus", {"XC_PAR": "gpus"}),      # every GPU, tiled (from 0.8)
         ("vulkan", {"XC_PAR": "gpu", "XC_PAR_GPU": "vulkan"}),
         ("all", {"XC_PAR": "all"}),        # every GPU and the CPU (from 0.8)
         ("auto", {})]


def measure(runner, binary, gpus, threads=True, multi=True, gpu_only=False):
    """Best of REPEATS for each mode, more for a sub-millisecond one (settle.py) (gpus: the GPU modes this machine has;
    threads false where there are none, as in a browser's wasm); the checksums
    must all agree. gpu_only drops the CPU-bound modes for a GPU-saturation
    benchmark (serial/all-threads/all-devices), leaving the GPU paths and auto."""
    out, sums = {}, set()
    for mode, env in MODES:
        if gpu_only and mode in ("serial", "cpu", "all"):
            continue
        if mode in ("gpu", "vulkan") and mode not in gpus:
            continue
        # every-GPU needs a GPU; every-device needs a GPU and the CPU threads
        # (from 0.8). On a machine with one GPU they equal "gpu" / "gpu+cpu".
        if mode == "gpus" and (not multi or "gpu" not in gpus):
            continue
        if mode == "all" and (not multi or "gpu" not in gpus or not threads):
            continue
        if mode == "cpu" and not threads:
            continue
        # auto starts from an empty settings store for each benchmark on each
        # machine, shared by its repeats: a choice it learned in an earlier
        # run (another build, another day) is not carried into these figures.
        if mode == "auto":
            global _AUTO_STORES
            _AUTO_STORES += 1
            env = dict(env, XCC_SETTINGS_DIR="%s-%d-%d" % (AUTO_STORE_BASE, os.getpid(), _AUTO_STORES))
        def once():
            got = runner(binary, env)
            if got is None:
                sys.exit("par/run.py: %s (%s) printed nothing usable" % (binary, mode))
            sums.add(got[0])
            return got
        out[mode] = settle.figure(settle.runs(once, REPEATS))
    if len(sums) != 1:
        sys.exit("par/run.py: %s: the checksums differ between modes: %s" % (binary, sorted(sums)))
    out["checksum"] = sums.pop()
    return out


def compare(runner, old, new, gpus, threads=True, multi=True, gpu_only=False):
    """--compare: each mode measure() would run, the old build and the new
    alternately until the ratio settles (settle.pairs); the entry per mode is
    settle.ratio's. auto gives each build a fresh settings store of its own."""
    global _AUTO_STORES
    out = {}
    for mode, env in MODES:
        if gpu_only and mode in ("serial", "cpu", "all"):
            continue
        if mode in ("gpu", "vulkan") and mode not in gpus:
            continue
        if mode == "gpus" and (not multi or "gpu" not in gpus):
            continue
        if mode == "all" and (not multi or "gpu" not in gpus or not threads):
            continue
        if mode == "cpu" and not threads:
            continue
        envs = {}
        for which in ("old", "new"):
            envs[which] = env
            if mode == "auto":
                _AUTO_STORES += 1
                envs[which] = dict(env, XCC_SETTINGS_DIR="%s-%d-%d" % (AUTO_STORE_BASE, os.getpid(), _AUTO_STORES))
        sums = {"old": set(), "new": set()}

        def one(which, binary):
            def run():
                got = runner(binary, envs[which])
                if got is None:
                    sys.exit("par/run.py: %s (%s) printed nothing usable" % (binary, mode))
                sums[which].add(got[0])
                return got
            return run
        out[mode] = settle.ratio(settle.pairs(one("old", old), one("new", new)))
        if sums["old"] != sums["new"]:
            out[mode]["checksums"] = "old %s, new %s" % ("/".join(sorted(sums["old"])), "/".join(sorted(sums["new"])))
    return out


def stage(host, exe, name, which, xcc):
    """Copy a build to <host>:/tmp/par-cmp-<which>/par-<name>, with the
    libRuntime of the xcc that built it beside it (each build finds its own)."""
    d = "/tmp/par-cmp-%s" % which
    subprocess.run(["ssh", host, "mkdir -p %s" % d], check=True)
    subprocess.run(["scp", "-q", exe, "%s:%s/par-%s" % (host, d, name)], check=True)
    lib = common.runtime_lib_for(exe, xcc)
    if lib is not None:
        subprocess.run(["scp", "-q", lib, "%s:%s/" % (host, d)], check=True)
    return "%s/par-%s" % (d, name)


def compare_main(a, benches, machines, env, work):
    """--compare OLD_XCC: every benchmark built by the old compiler and the new
    (the shipped one, or --xcc), both before the first run, then compared mode
    by mode. Writes v<version>/compare-<label>.json and prints the ratios, the
    rows whose whole interquartile range lies past 3% marked."""
    old_xcc = os.path.abspath(a.compare)
    label = a.compare_label or (old_xcc.split("/")[3] if old_xcc.startswith("/opt/xcc/") else "old")
    new_xcc = XCC or common.xcc_path()
    results = {}
    browser = None
    for name in benches:
        results[name] = {}
        gpu_only = name in GPU_BENCHES
        if "mac" in machines:
            o, n = os.path.join(work, name + ".old"), os.path.join(work, name)
            build(name, None, o, old_xcc)
            build(name, None, n)
            results[name]["mac"] = compare(run_mac, o, n, ["gpu"], gpu_only=gpu_only)
        for m, key, arch, gpus in (("linux", "XTC_LINUX_HOST", "x86_64", ["gpu"]),
                                   ("linuxgpu", "XTC_LINUX_GPU_HOST", "x86_64", ["gpu", "vulkan"]),
                                   ("pi", "XTC_LINUX_ARM64_HOST", "arm64-linux", ["gpu"])):
            if m not in machines or not env.get(key) or (m == "linux" and gpu_only):
                continue
            host = env[key]
            o, n = os.path.join(work, "%s.%s.old" % (name, m)), os.path.join(work, "%s.%s" % (name, m))
            build(name, arch, o, old_xcc)
            build(name, arch, n)
            ro, rn = stage(host, o, name, "old", old_xcc), stage(host, n, name, "new", new_xcc)
            results[name][m] = compare(lambda b, e, h=host: run_linux(h, b, e), ro, rn, gpus,
                                       gpu_only=gpu_only and m != "pi")
        if "windows" in machines and env.get("XTC_WIN_GPU_HOST"):
            host = env["XTC_WIN_GPU_HOST"]
            o, n = os.path.join(work, name + ".old.exe"), os.path.join(work, name + ".exe")
            build(name, "win64", o, old_xcc)
            build(name, "win64", n)
            subprocess.run(["scp", "-q", o, "%s:par-old-%s.exe" % (host, name)], check=True)
            subprocess.run(["scp", "-q", n, "%s:par-%s.exe" % (host, name)], check=True)
            results[name]["windows"] = compare(lambda b, e: run_windows(host, b, e), ".\\par-old-%s.exe" % name,
                                               ".\\par-%s.exe" % name, ["gpu", "vulkan"], gpu_only=gpu_only)
        if "browser" in machines and not gpu_only and os.path.exists(Browser.CHROME):
            web = os.path.join(work, "web")
            os.makedirs(web, exist_ok=True)
            build(name, "wasm32", os.path.join(web, "old_" + name), old_xcc)
            build(name, "wasm32", os.path.join(web, name))
            if browser is None:
                browser = Browser(web)
            results[name]["browser"] = compare(lambda b, e: browser.run(b, e), "old_" + name, name, ["gpu"],
                                               threads=False, multi=False)
        print(name, json.dumps(results[name]), flush=True)
    if browser:
        browser.close()
    outdir = os.path.join(HERE, "v" + a.version)
    os.makedirs(outdir, exist_ok=True)
    with open(os.path.join(outdir, "compare-%s.json" % label), "w") as fh:
        json.dump(results, fh, indent=1, sort_keys=True)
    print(compare_table(results, label, a.version))


def compare_table(results, label, version):
    """The comparison as markdown: every mode's ratio, the 95% interval of
    that median, the ratios' quartiles, and below it the rows a release would
    call slower or faster (the whole interval past 3%), then those the pairs
    could not decide."""
    lines = ["| benchmark | machine | mode | %s / %s | 95%% interval | quartiles | pairs | |" % (version, label),
             "|---|---|---|---|---|---|---|---|"]
    decided, unsettled = [], []
    for b in sorted(results):
        for m in sorted(results[b]):
            for mode, r in sorted(results[b][m].items()):
                mark = {"slower": "**slower**", "faster": "faster", "unsettled": "unsettled"}.get(r["verdict"], "")
                lines.append("| %s | %s | %s | %.3f | %.3f–%.3f | %.3f–%.3f | %d | %s%s |" % (
                    b, m, mode, r["ratio"], r["ci_lo"], r["ci_hi"], r["q1"], r["q3"], r["pairs"], mark,
                    " (checksums: %s)" % r["checksums"] if "checksums" in r else ""))
                line = "%s on %s, %s: %+.1f%% (95%% interval %+.1f%% to %+.1f%%, %d pairs)" % (
                    b, m, mode, 100 * (r["ratio"] - 1), 100 * (r["ci_lo"] - 1), 100 * (r["ci_hi"] - 1), r["pairs"])
                if r["verdict"] in ("slower", "faster"):
                    decided.append("%s: %s" % (r["verdict"], line))
                elif r["verdict"] == "unsettled":
                    unsettled.append(line)
    lines.append("")
    lines.append("Slower or faster, the whole interval past 3%%: %s" % ("none" if not decided else ""))
    lines += ["- " + d for d in decided]
    if unsettled:
        lines.append("")
        lines.append("Not decided (the interval spans 3%; an A/B of its own, or a quieter machine):")
        lines += ["- " + u for u in unsettled]
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bench", action="append")
    ap.add_argument("--machines", default="mac,linux,windows,browser",
                    help="any of mac, linux, linuxgpu, pi, windows, browser")
    ap.add_argument("--version", default=common.COMPILER_VERSION)
    ap.add_argument("--xcc", help="measure this compiler instead of the shipped one")
    ap.add_argument("--c", action="store_true", help="the C programs in c/: clang -O2 against xcc --par-style=auto")
    ap.add_argument("--linux-xcc", help="with --c: an xcc on the Linux host that has the C path")
    ap.add_argument("--linux-home", help="with --c: that xcc's compiler tree on the host (its -H)")
    ap.add_argument("--compare", metavar="OLD_XCC",
                    help="compare this (older) xcc's builds with the new one's, alternating runs; "
                         "writes v<version>/compare-<label>.json (the release's Slower check)")
    ap.add_argument("--compare-label", help="the old compiler's name in the output (default: its /opt/xcc version)")
    a = ap.parse_args()
    global XCC
    XCC = a.xcc
    # The libRuntime copied beside a Linux program comes from the measured
    # compiler's tree too (common.runtime_lib_for), not the installed release.
    if XCC:
        XCC = os.path.abspath(XCC)
        common.XCC_OVERRIDE = XCC
    benches = a.bench or (BENCHES + GPU_BENCHES)
    machines = a.machines.split(",")
    env = common.build_env()
    work = os.path.join(HERE, "build")
    os.makedirs(work, exist_ok=True)
    if a.c:
        c_mode(a, [m for m in machines if m in ("mac", "linux")], env, work)
        return
    if a.compare:
        compare_main(a, benches, machines, env, work)
        return
    results = {}
    browser = None
    for name in benches:
        results[name] = {}
        gpu_only = name in GPU_BENCHES
        if "mac" in machines:
            exe = os.path.join(work, name)
            build(name, None, exe)
            results[name]["mac"] = measure(run_mac, exe, ["gpu"], gpu_only=gpu_only)
        # The GPU-saturation benchmarks target a discrete GPU kept busy for tens
        # of milliseconds; the Linux host's integrated Radeon takes seconds on
        # one, which does not fit the premise and makes the suite slow, so they
        # skip it (its CPU would be measured as "—" anyway for a GPU-only bench).
        if "linux" in machines and env.get("XTC_LINUX_HOST") and not gpu_only:
            host = env["XTC_LINUX_HOST"]
            exe = os.path.join(work, name + ".x86")
            build(name, "x86_64", exe)
            subprocess.run(["scp", "-q", exe, "%s:/tmp/par-%s" % (host, name)], check=True)
            copy_runtime(exe, host)
            results[name]["linux"] = measure(lambda b, e: run_linux(host, b, e), "/tmp/par-" + name,
                                             ["gpu"] if a.version >= "0.72" else [], gpu_only=gpu_only)
        if "linuxgpu" in machines and env.get("XTC_LINUX_GPU_HOST"):
            host = env["XTC_LINUX_GPU_HOST"]
            exe = os.path.join(work, name + ".x86gpu")
            build(name, "x86_64", exe)
            subprocess.run(["scp", "-q", exe, "%s:/tmp/par-%s" % (host, name)], check=True)
            copy_runtime(exe, host)
            results[name]["linuxgpu"] = measure(lambda b, e: run_linux(host, b, e), "/tmp/par-" + name,
                                                ["gpu", "vulkan"], gpu_only=gpu_only)
        # A Raspberry Pi 5 (arm64 Linux): its four A76 cores and the V3D
        # through Vulkan. mandel_deep runs there in every mode, as a long
        # piece of work rather than a GPU-saturation test (owner, 2026-10-30).
        if "pi" in machines and env.get("XTC_LINUX_ARM64_HOST"):
            host = env["XTC_LINUX_ARM64_HOST"]
            exe = os.path.join(work, name + ".pi")
            build(name, "arm64-linux", exe)
            subprocess.run(["scp", "-q", exe, "%s:/tmp/par-%s" % (host, name)], check=True)
            copy_runtime(exe, host)
            results[name]["pi"] = measure(lambda b, e: run_linux(host, b, e), "/tmp/par-" + name,
                                          ["gpu"], gpu_only=False)
        if "windows" in machines and env.get("XTC_WIN_GPU_HOST"):
            host = env["XTC_WIN_GPU_HOST"]
            exe = os.path.join(work, name + ".exe")
            build(name, "win64", exe)
            subprocess.run(["scp", "-q", exe, "%s:par-%s.exe" % (host, name)], check=True)
            results[name]["windows"] = measure(lambda b, e: run_windows(host, b, e), ".\\par-%s.exe" % name,
                                               ["gpu", "vulkan"] if a.version >= "0.72" else ["gpu"], gpu_only=gpu_only)
        # The GPU-saturation blocks are a two-GPU story; the browser has one
        # WebGPU device and a long kernel there is only harness flakiness, so
        # they skip it.
        if "browser" in machines and not gpu_only and a.version >= "0.73" and os.path.exists(Browser.CHROME):
            web = os.path.join(work, "web")
            os.makedirs(web, exist_ok=True)
            build(name, "wasm32", os.path.join(web, name))
            if browser is None:
                browser = Browser(web)
            results[name]["browser"] = measure(lambda b, e: browser.run(b, e), name, ["gpu"], threads=False, multi=False)
        print(name, json.dumps(results[name]), flush=True)
    if browser:
        browser.close()
    outdir = os.path.join(HERE, "v" + a.version)
    os.makedirs(outdir, exist_ok=True)
    # A run restricted with --machines or --bench adds to the results already
    # in this version's directory instead of replacing them, so one machine
    # can be measured later without re-timing the others (the language suite's
    # run.py does the same). A full run still replaces the file.
    out_path = os.path.join(outdir, "results.json")
    if (a.bench or a.machines != "mac,linux,windows,browser") and os.path.isfile(out_path):
        with open(out_path) as fh:
            prev = json.load(fh)
        for name, by_machine in results.items():
            prev.setdefault(name, {}).update(by_machine)
        results = prev
    with open(out_path, "w") as fh:
        json.dump(results, fh, indent=1, sort_keys=True)
    print(table(results))


def ms(us):
    return "%.1f" % (us / 1000.0) if us < 100000 else "%.0f" % (us / 1000.0)


def table(results):
    """Milliseconds for the best run, per machine and mode, for the performance page."""
    names = {"mac": "Apple silicon, Metal", "linux": "x86-64 Linux, an integrated GPU through Vulkan",
             "linuxgpu": "x86-64 Linux, NVIDIA through CUDA and Vulkan",
             "pi": "Raspberry Pi 5, its V3D GPU through Vulkan",
             "windows": "x86-64 Windows, NVIDIA through CUDA and Vulkan",
             "browser": "Chrome on Apple silicon, wasm32 and WebGPU"}
    lines = []
    for m in ("mac", "linux", "linuxgpu", "pi", "windows", "browser"):
        rows = [(n, r[m]) for n, r in results.items() if m in r]
        if not rows:
            continue
        lines.append("\n**%s** (ms, best of eight runs)\n" % names[m])
        vk = any("vulkan" in r for _, r in rows)
        lines.append("| benchmark | one thread | all threads | GPU |%s auto |" % (" Vulkan |" if vk else ""))
        lines.append("|---|---|---|---|%s---|" % ("---|" if vk else ""))
        for n, r in rows:
            gpu = ms(r["gpu"]["best_us"]) if "gpu" in r else "—"
            v = (" %s |" % ms(r["vulkan"]["best_us"])) if vk else ""
            # GPU-saturation benchmarks have no serial/all-threads figures.
            serial = ms(r["serial"]["best_us"]) if "serial" in r else "—"
            lines.append("| %s | %s | %s | %s |%s %s |" % (n, serial,
                                                       ms(r["cpu"]["best_us"]) if "cpu" in r else "—",
                                                       gpu, v, ms(r["auto"]["best_us"])))
    return "\n".join(lines)


if __name__ == "__main__":
    main()
